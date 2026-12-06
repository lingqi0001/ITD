import SwiftUI
import UIKit

/// A card's cell on the 4-column home grid.
struct HomeGridCell: Hashable {
    var col: Int
    var row: Int
}

/// Per-device card positions (same rules and storage shape as Android's `home_cards/anchors`).
enum HomeCardAnchorStore {
    static let defaultsKey = "home.cardAnchors"
    static let hiddenKey = "home.hiddenSmartLists"

    static func decode(_ raw: String) -> [String: HomeGridCell] {
        guard let data = raw.data(using: .utf8),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map.compactMapValues { value in
            let parts = value.split(separator: ",").compactMap { Int($0) }
            guard parts.count == 2, parts[0] >= 0, parts[1] >= 0 else { return nil }
            return HomeGridCell(col: parts[0], row: parts[1])
        }
    }

    static func encode(_ anchors: [String: HomeGridCell]) -> String {
        guard let data = try? JSONEncoder().encode(anchors.mapValues { "\($0.col),\($0.row)" }) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func decodeHidden(_ raw: String) -> [String] {
        raw.split(separator: ",").map(String.init).filter { SmartListKind(rawValue: $0) != nil }
    }

    static func encodeHidden(_ ids: [String]) -> String { ids.joined(separator: ",") }
}

/// Anchored layout: every card keeps its own cell. `first` (the card being dragged or resized) is placed before
/// the others; the rest go in row-major order of their anchors, each at its anchor or the next free cell after
/// it. Cards without an anchor follow the last placed card. Rows left completely empty are removed. Nothing
/// moves up into a partly filled row by itself: that only happens by dragging. With no anchors at all it falls
/// back to the dense packing used before. Same algorithm as Android's `layoutHomeCards`.
func layoutHomeCards(
    _ ids: [String],
    size: (String) -> HomeCardSize,
    anchors: [String: HomeGridCell],
    first: String? = nil,
    columns: Int = 4
) -> [String: HomeGridCell] {
    guard !ids.isEmpty else { return [:] }
    if !ids.contains(where: { anchors[$0] != nil }) {
        let cells = packHomeCards(ids.map(size), columns: columns)
        return Dictionary(uniqueKeysWithValues: zip(ids, cells.map { HomeGridCell(col: $0.col, row: $0.row) }))
    }
    var occupied: [[Bool]] = []
    func free(_ r: Int, _ c: Int, _ w: Int, _ h: Int) -> Bool {
        for y in r..<(r + h) where y < occupied.count {
            for x in c..<(c + w) where occupied[y][x] { return false }
        }
        return true
    }
    func place(_ id: String, _ start: HomeGridCell) -> HomeGridCell {
        let s = size(id)
        let w = min(max(s.w, 1), columns), h = min(max(s.h, 1), 2)
        var r = max(start.row, 0)
        var c0 = min(max(start.col, 0), columns - w)
        while true {
            if let c = (c0...(columns - w)).first(where: { free(r, $0, w, h) }) {
                for y in r..<(r + h) {
                    while occupied.count <= y { occupied.append(Array(repeating: false, count: columns)) }
                    for x in c..<(c + w) { occupied[y][x] = true }
                }
                return HomeGridCell(col: c, row: r)
            }
            r += 1; c0 = 0
        }
    }
    var result: [String: HomeGridCell] = [:]
    var cursor = HomeGridCell(col: 0, row: 0)
    func track(_ cell: HomeGridCell) {
        if cell.row > cursor.row || (cell.row == cursor.row && cell.col >= cursor.col) { cursor = cell }
    }
    let index = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
    if let first, index[first] != nil {
        let cell = place(first, anchors[first] ?? HomeGridCell(col: 0, row: 0)); result[first] = cell; track(cell)
    }
    let anchored = ids.filter { anchors[$0] != nil && $0 != first }.sorted { a, b in
        let ca = anchors[a]!, cb = anchors[b]!
        return (ca.row, ca.col, index[a]!) < (cb.row, cb.col, index[b]!)
    }
    for id in anchored { let cell = place(id, anchors[id]!); result[id] = cell; track(cell) }
    for id in ids where result[id] == nil { let cell = place(id, cursor); result[id] = cell; track(cell) }
    // Drop rows nobody occupies so removing a card never leaves a blank band.
    var shift = Array(repeating: 0, count: occupied.count)
    var empty = 0
    for y in occupied.indices { shift[y] = empty; if !occupied[y].contains(true) { empty += 1 } }
    return result.mapValues { HomeGridCell(col: $0.col, row: $0.row - shift[$0.row]) }
}

func rowMajor(_ cells: [String: HomeGridCell]) -> [String] {
    cells.sorted { ($0.value.row, $0.value.col) < ($1.value.row, $1.value.col) }.map(\.key)
}

/// Draft of the home card grid while it is adjusted. Nothing is saved until Done; Cancel drops it.
@MainActor
final class HomeAdjustModel: ObservableObject {
    @Published private(set) var active = false
    /// Cards in row-major order of `anchors`.
    @Published private(set) var order: [String] = []
    @Published private(set) var sizes: [String: HomeCardSize] = [:]
    @Published private(set) var anchors: [String: HomeGridCell] = [:]
    @Published private(set) var hidden: [String] = []
    @Published private(set) var dragId: String?
    /// Where the dragged card's top-left was when the drag began, plus the finger's travel since.
    @Published var dragOrigin: CGPoint = .zero
    @Published var dragTranslation: CGSize = .zero
    /// Card whose long-press menu (popover) is open.
    @Published var menuId: String?

    private var dragBase: [String: HomeGridCell] = [:]
    private var dragTranslationBaseline: CGSize = .zero
    private var initialOrder: [String] = []
    private var initialSizes: [String: HomeCardSize] = [:]
    private var initialAnchors: [String: HomeGridCell] = [:]
    private var initialHidden: [String] = []

    var dirty: Bool {
        order != initialOrder
            || order.contains { size($0) != (initialSizes[$0] ?? homeCardDefaultSize($0)) }
            || anchors != initialAnchors
            || Set(hidden) != Set(initialHidden)
    }

    func size(_ id: String) -> HomeCardSize { sizes[id] ?? homeCardDefaultSize(id) }

    func begin(ids: [String], sizes cardSizes: [String: HomeCardSize], anchors cardAnchors: [String: HomeGridCell], hidden hiddenIds: [String]) {
        sizes = cardSizes
        let cells = DiagLog.shared.measure("HomeAdjust.begin.layoutHomeCards", "ids=\(ids.count)", alwaysLog: true) {
            layoutHomeCards(ids, size: { cardSizes[$0] ?? homeCardDefaultSize($0) }, anchors: cardAnchors)
        }
        anchors = cells
        order = rowMajor(cells)
        hidden = hiddenIds
        initialOrder = order; initialSizes = cardSizes; initialAnchors = cells; initialHidden = hiddenIds
        dragId = nil; menuId = nil; dragTranslationBaseline = .zero; dragTranslation = .zero
        active = true
        DiagLog.shared.log("HomeAdjust.begin order=\(order.count) hidden=\(hidden.count)")
    }

    func end() {
        DiagLog.shared.log("HomeAdjust.end wasActive=\(active) dirty=\(dirty)")
        active = false; dragId = nil; menuId = nil; dragTranslationBaseline = .zero; dragTranslation = .zero
    }

    private func resolve(_ base: [String: HomeGridCell], first: String?, reorder: Bool = true) {
        let cells = DiagLog.shared.measure("HomeAdjust.resolve.layoutHomeCards", "first=\(first ?? "nil")", alwaysLog: true) {
            layoutHomeCards(order, size: size, anchors: base, first: first)
        }
        anchors = cells
        if reorder {
            let next = rowMajor(cells)
            if next != order { order = next }
        }
    }

    /// Resize in place: the card keeps its cell and pushes whatever it now overlaps.
    func resize(_ id: String, to newSize: HomeCardSize) {
        let oldSize = size(id)
        guard oldSize != newSize else { return }
        let oldAnchors = anchors
        sizes[id] = newSize
        // Keep `ForEach(ids, id: \.self)` order stable during live resizing so SwiftUI never tears down
        // or interrupts the active card / resize gesture; `commitAdjust` persists row-major order.
        resolve(anchors, first: id, reorder: false)
        let rows = order.map { (anchors[$0]?.row ?? 0) + size($0).h }.max() ?? 0
        DiagLog.shared.log("HomeAdjust.resize id=\(id) \(oldSize.key)->\(newSize.key) rows=\(rows) anchorsChanged=\(anchors != oldAnchors)")
    }

    func moveToMyLists(_ id: String) {
        DiagLog.shared.log("HomeAdjust.moveToMyLists id=\(id)")
        order.removeAll { $0 == id }
        anchors[id] = nil
        resolve(anchors, first: nil)
    }

    func hide(_ id: String) {
        DiagLog.shared.log("HomeAdjust.hide id=\(id)")
        moveToMyLists(id)
        if !hidden.contains(id) { hidden.append(id) }
    }

    func restore(_ id: String) {
        DiagLog.shared.log("HomeAdjust.restore id=\(id)")
        hidden.removeAll { $0 == id }
        guard !order.contains(id) else { return }
        order.append(id)
        resolve(anchors, first: nil)
    }

    /// Adds a widget at the end of the grid with its default size (no-op if it is already there).
    func addWidget(_ id: String) {
        guard !order.contains(id) else {
            DiagLog.shared.log("HomeAdjust.addWidget skipped alreadyPresent id=\(id)")
            return
        }
        if sizes[id] == nil { sizes[id] = homeCardDefaultSize(id) }
        order.append(id)
        resolve(anchors, first: nil)
        DiagLog.shared.log("HomeAdjust.addWidget id=\(id) size=\(size(id).key)")
    }

    func startDrag(_ id: String, origin: CGPoint, baseline: CGSize = .zero) {
        DiagLog.shared.log("HomeAdjust.startDrag id=\(id) origin=(\(Int(origin.x)),\(Int(origin.y)))")
        dragBase = anchors
        dragOrigin = origin
        dragTranslationBaseline = baseline
        dragTranslation = .zero
        dragId = id
    }

    /// Updates drag travel relative to the slop-crossing baseline so starting a drag never jumps.
    func updateDragTranslation(_ raw: CGSize) {
        dragTranslation = CGSize(
            width: raw.width - dragTranslationBaseline.width,
            height: raw.height - dragTranslationBaseline.height
        )
    }

    /// Puts the dragged card on `cell`; the others are laid out from where they were when the drag began.
    @discardableResult
    func dragTo(_ id: String, cell: HomeGridCell) -> Bool {
        guard anchors[id] != cell else { return false }
        let before = anchors
        var base = dragBase
        base[id] = cell
        resolve(base, first: id, reorder: false)
        let moved = anchors != before
        if moved {
            DiagLog.shared.log("HomeAdjust.dragTo id=\(id) cell=(\(cell.col),\(cell.row))")
        }
        return moved
    }

    func endDrag() {
        DiagLog.shared.log("HomeAdjust.endDrag id=\(dragId ?? "nil")")
        dragId = nil; dragBase = [:]; dragTranslationBaseline = .zero; dragTranslation = .zero
    }
}

/// Corner control on an adjusting card: native Liquid Glass on iOS 26, a material circle before.
struct HomeCornerGlass: ViewModifier {
    @Environment(\.isPixel) private var isPixel
    @AppStorage(MacGlass.storageKey) private var macGlassStyle = MacGlass.liquid

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPixel {
            // The pixel panel ignores touches; keep the whole circle tappable like the glass was.
            content.pixelPanel(.raised).contentShape(Circle())
        } else {
            glass(content)
        }
    }

    @ViewBuilder
    private func glass(_ content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), MacGlass.usesLiquid(macGlassStyle) {
            content.glassEffect(.regular.interactive(MacGlass.interactive), in: Circle())
        } else {
            content.background(.ultraThinMaterial, in: Circle())
        }
        #else
        content.background(.ultraThinMaterial, in: Circle())
        #endif
    }
}

/// Capsule button in the "Hidden" tray: native glass on iOS 26, material before.
struct HomeTrayGlass: ViewModifier {
    @Environment(\.isPixel) private var isPixel
    @AppStorage(MacGlass.storageKey) private var macGlassStyle = MacGlass.liquid

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPixel {
            // The pixel panel ignores touches; keep the whole capsule tappable like the glass was.
            content.pixelPanel(.raised).contentShape(Capsule())
        } else {
            glass(content)
        }
    }

    @ViewBuilder
    private func glass(_ content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), MacGlass.usesLiquid(macGlassStyle) {
            content.glassEffect(.regular.interactive(MacGlass.interactive), in: Capsule())
        } else {
            content.pixelAwareBackground(.regularMaterial, in: Capsule())
        }
        #else
        content.pixelAwareBackground(.regularMaterial, in: Capsule())
        #endif
    }
}

/// Wrapping row layout for the hidden-card tray.
struct HomeFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 390
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for subview in subviews {
            let s = subview.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += line + spacing; line = 0 }
            x += s.width + spacing; line = max(line, s.height)
        }
        return CGSize(width: width, height: subviews.isEmpty ? 0 : y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for subview in subviews {
            let s = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += line + spacing; line = 0 }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; line = max(line, s.height)
        }
    }
}

/// Resize handle glyph: a rounded corner bracket echoing the card's own bottom-right corner (24-unit grid).
struct HomeResizeCornerGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let u = min(rect.width, rect.height) / 13
        let o = CGPoint(x: rect.midX - 6.5 * u, y: rect.midY - 6.5 * u)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * u, y: o.y + y * u) }
        var path = Path()
        path.move(to: p(13, 0))
        path.addLine(to: p(13, 6))
        path.addArc(center: p(6, 6), radius: 7 * u, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: p(0, 13))
        return path
    }
}

enum HomeHaptics {
    static func tick() { UISelectionFeedbackGenerator().selectionChanged() }
    static func lift() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
}

/// Shared toolbar confirmation: white symbols/text on the fixed blue prominent glass surface.
struct HomeDoneButtonStyle: ViewModifier {
    static let blue = Color(argb: 0xFF0A84FF)

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .foregroundStyle(.white)
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .tint(Self.blue)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .foregroundStyle(.white)
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(Self.blue)
    }
}

extension View {
    func appConfirmationButton() -> some View {
        modifier(HomeDoneButtonStyle())
    }
}
