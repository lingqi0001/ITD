import SwiftUI

/// Home card footprint in grid units: `w` of 4 columns, `h` of 2 rows. Same keys as Android ("2x1").
struct HomeCardSize: Hashable, Identifiable {
    let w: Int
    let h: Int

    var id: String { key }
    var key: String { "\(w)x\(h)" }
    var label: String { "\(w)×\(h)" }

    static let `default` = HomeCardSize(w: 2, h: 1)
    static let all: [HomeCardSize] = [
        .init(w: 1, h: 1), .init(w: 2, h: 1), .init(w: 3, h: 1), .init(w: 4, h: 1),
        .init(w: 1, h: 2), .init(w: 2, h: 2), .init(w: 3, h: 2), .init(w: 4, h: 2),
    ]

    init(w: Int, h: Int) { self.w = w; self.h = h }

    init?(key: String) {
        let parts = key.split(separator: "x").compactMap { Int($0) }
        guard parts.count == 2, (1...4).contains(parts[0]), (1...2).contains(parts[1]) else { return nil }
        self.init(w: parts[0], h: parts[1])
    }

    var name: LocalizedStringKey {
        switch key {
        case "1x1": "Small"
        case "2x1": "Medium"
        case "3x1": "Wide"
        case "4x1": "Banner"
        case "1x2": "Tall"
        case "2x2": "Large"
        case "3x2": "Wide Large"
        default: "Extra Large"
        }
    }
}

/// Card width / height driven frame by frame, like Android animating the card box's size: SwiftUI re-runs this
/// for every animation frame, so the face inside is laid out at the in-between size each frame and the card
/// grows from its top-left corner (instead of jumping to the final layout or cross-fading two layouts).
struct HomeCardAnimatedFrame: ViewModifier, Animatable {
    var width: CGFloat
    var height: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(width, height) }
        set { width = newValue.first; height = newValue.second }
    }

    func body(content: Content) -> some View {
        let _ = DiagLog.shared.count("HomeCardAnimatedFrame.body")
        content.frame(width: max(width, 0), height: max(height, 0), alignment: .topLeading)
    }
}

/// Card sizes are a per-device layout choice, stored outside the synced smart list preferences.
enum HomeCardSizeStore {
    static let defaultsKey = "home.cardSizes"

    static func decode(_ raw: String) -> [String: HomeCardSize] {
        guard let data = raw.data(using: .utf8),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map.compactMapValues { HomeCardSize(key: $0) }
    }

    static func encode(_ sizes: [String: HomeCardSize]) -> String {
        let map = sizes.filter { $0.value != homeCardDefaultSize($0.key) || isHomeWidgetId($0.key) }.mapValues(\.key)
        guard let data = try? JSONEncoder().encode(map) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// One reminder line shown inside wide or tall cards.
struct HomeCardPreview: Hashable {
    let title: String
    let detail: String?

    init(_ reminder: Reminder) {
        title = reminder.title
        if let due = reminder.effectiveDueAt {
            detail = Calendar.current.isDateInToday(due) && reminder.timeEnabled
                ? due.formatted(date: .omitted, time: .shortened)
                : due.formatted(.dateTime.month(.defaultDigits).day())
        } else {
            detail = nil
        }
    }
}

private struct HomeCardFootprintKey: LayoutValueKey {
    static let defaultValue = HomeCardSize.default
}

extension View {
    func homeCardFootprint(_ size: HomeCardSize) -> some View {
        layoutValue(key: HomeCardFootprintKey.self, value: size)
    }
}

/// Rect of a card inside the home grid (top-left origin), read by `HomeCardCanvasLayout`.
struct HomeCardRectKey: LayoutValueKey {
    static let defaultValue = CGRect.zero
}

/// Places every card at its explicit rect, anchored at the top-left. When a rect changes inside an animation the
/// card's frame is interpolated as one rect: a resize keeps the top-left edge fixed and grows right / down, and a
/// move slides the whole card. (A ZStack with frame + offset animated size and position separately.)
struct HomeCardCanvasLayout: Layout {
    var height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            let r = subview[HomeCardRectKey.self]
            subview.place(
                at: CGPoint(x: bounds.minX + r.minX, y: bounds.minY + r.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: r.width, height: r.height)
            )
        }
    }
}

/// Dense packing on a 4-column grid: in order, each card takes the first free cell (row-major) where its
/// whole footprint fits, so a later small card fills a hole left before it. Same rule as Android.
func packHomeCards(_ sizes: [HomeCardSize], columns: Int = 4) -> [(col: Int, row: Int)] {
    var occupied: [[Bool]] = []
    func free(_ r: Int, _ c: Int, _ w: Int, _ h: Int) -> Bool {
        for y in r..<(r + h) where y < occupied.count {
            for x in c..<(c + w) where occupied[y][x] { return false }
        }
        return true
    }
    return sizes.map { raw in
        let w = min(max(raw.w, 1), columns), h = min(max(raw.h, 1), 2)
        var r = 0
        while true {
            if let c = (0...(columns - w)).first(where: { free(r, $0, w, h) }) {
                for y in r..<(r + h) {
                    while occupied.count <= y { occupied.append(Array(repeating: false, count: columns)) }
                    for x in c..<(c + w) { occupied[y][x] = true }
                }
                return (c, r)
            }
            r += 1
        }
    }
}

struct HomeCardGridLayout: Layout {
    var rowHeight: CGFloat = 80
    var spacing: CGFloat = 8

    private func metrics(_ width: CGFloat, _ subviews: Subviews) -> (unit: CGFloat, sizes: [HomeCardSize], cells: [(col: Int, row: Int)]) {
        let sizes = subviews.map { $0[HomeCardFootprintKey.self] }
        return (max(0, (width - spacing * 3) / 4), sizes, packHomeCards(sizes))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 390
        let m = metrics(width, subviews)
        let rows = zip(m.cells, m.sizes).map { $0.row + $1.h }.max() ?? 0
        return CGSize(width: width, height: rows == 0 ? 0 : CGFloat(rows) * rowHeight + CGFloat(rows - 1) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let m = metrics(bounds.width, subviews)
        for (index, subview) in subviews.enumerated() {
            let size = m.sizes[index], cell = m.cells[index]
            let w = m.unit * CGFloat(size.w) + spacing * CGFloat(size.w - 1)
            let h = rowHeight * CGFloat(size.h) + spacing * CGFloat(size.h - 1)
            subview.place(
                at: CGPoint(x: bounds.minX + CGFloat(cell.col) * (m.unit + spacing), y: bounds.minY + CGFloat(cell.row) * (rowHeight + spacing)),
                proposal: ProposedViewSize(width: w, height: h)
            )
        }
    }
}

/// Single-tree layout for `HomeCardBody` so resizing across footprints repositions the icon, count, title and
/// previews in place without switching `if / else` branches (which triggered SwiftUI cross-fades).
private struct HomeCardBodyLayout: Layout {
    var size: HomeCardSize
    var hasCount: Bool
    var hasPreviews: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 160, height: proposal.height ?? 56)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let _ = DiagLog.shared.count("HomeCardBodyLayout.place")
        guard subviews.count == 5 else { return }
        let icon = subviews[0]
        let count = subviews[1]
        let title = subviews[2]
        let inlinePreview = subviews[3]
        let blockPreviews = subviews[4]

        let iconSize = icon.sizeThatFits(.unspecified)
        icon.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(iconSize))

        let countSize = hasCount ? count.sizeThatFits(.unspecified) : .zero
        if hasCount {
            if size.w == 1 {
                count.place(
                    at: CGPoint(x: bounds.maxX, y: bounds.maxY),
                    anchor: .bottomTrailing,
                    proposal: ProposedViewSize(width: min(countSize.width, max(0, bounds.width)), height: countSize.height)
                )
            } else {
                let maxCountW = max(0, bounds.width - iconSize.width - 4)
                count.place(
                    at: CGPoint(x: bounds.maxX, y: bounds.minY),
                    anchor: .topTrailing,
                    proposal: ProposedViewSize(width: min(countSize.width, maxCountW), height: countSize.height)
                )
            }
        } else {
            count.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
        }

        if size.w == 1 {
            if size.h == 2 || !hasCount {
                let titleMaxY = bounds.maxY - (hasCount ? countSize.height + 2 : 0)
                let titleSize = title.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                title.place(
                    at: CGPoint(x: bounds.minX, y: titleMaxY),
                    anchor: .bottomLeading,
                    proposal: ProposedViewSize(width: bounds.width, height: titleSize.height)
                )
            } else {
                title.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
            }
            inlinePreview.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
            blockPreviews.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
        } else if size.h == 1 && size.w == 4 && hasPreviews {
            let gap: CGFloat = 12
            let countReserve = hasCount ? countSize.width + gap : 0
            let colW = max(0, (bounds.width - countReserve - gap) / 2)
            let titleSize = title.sizeThatFits(ProposedViewSize(width: colW, height: nil))
            title.place(
                at: CGPoint(x: bounds.minX, y: bounds.maxY),
                anchor: .bottomLeading,
                proposal: ProposedViewSize(width: colW, height: titleSize.height)
            )
            inlinePreview.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
            blockPreviews.place(
                at: CGPoint(x: bounds.minX + colW + gap, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: colW, height: bounds.height)
            )
        } else if size.h == 1 {
            let titleSize = title.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            let titleW = min(titleSize.width, max(0, bounds.width))
            if size.w >= 3 && hasPreviews {
                let titleDims = title.dimensions(in: ProposedViewSize(width: titleW, height: titleSize.height))
                let inlineMaxW = max(0, bounds.width - titleW - 10)
                let inlineSize = inlinePreview.sizeThatFits(ProposedViewSize(width: inlineMaxW, height: nil))
                let inlineW = min(inlineSize.width, inlineMaxW)
                let inlineDims = inlinePreview.dimensions(in: ProposedViewSize(width: inlineW, height: inlineSize.height))
                let baselineY = bounds.maxY - max(
                    titleSize.height - titleDims[.lastTextBaseline],
                    inlineSize.height - inlineDims[.lastTextBaseline]
                )
                title.place(
                    at: CGPoint(x: bounds.minX, y: baselineY - titleDims[.lastTextBaseline]),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: titleW, height: titleSize.height)
                )
                inlinePreview.place(
                    at: CGPoint(x: bounds.minX + titleW + 10, y: baselineY - inlineDims[.lastTextBaseline]),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: inlineW, height: inlineSize.height)
                )
            } else {
                title.place(
                    at: CGPoint(x: bounds.minX, y: bounds.maxY),
                    anchor: .bottomLeading,
                    proposal: ProposedViewSize(width: titleW, height: titleSize.height)
                )
                inlinePreview.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
            }
            blockPreviews.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
        } else {
            if hasPreviews {
                let previewsSize = blockPreviews.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                let titleSize = title.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                blockPreviews.place(
                    at: CGPoint(x: bounds.minX, y: bounds.maxY),
                    anchor: .bottomLeading,
                    proposal: ProposedViewSize(width: bounds.width, height: previewsSize.height)
                )
                title.place(
                    at: CGPoint(x: bounds.minX, y: bounds.maxY - previewsSize.height - 4),
                    anchor: .bottomLeading,
                    proposal: ProposedViewSize(width: bounds.width, height: titleSize.height)
                )
            } else {
                let titleSize = title.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                title.place(
                    at: CGPoint(x: bounds.minX, y: bounds.maxY),
                    anchor: .bottomLeading,
                    proposal: ProposedViewSize(width: bounds.width, height: titleSize.height)
                )
                blockPreviews.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
            }
            inlinePreview.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
        }
    }
}

/// Card body shared by smart list and pinned list cards; the layout follows the footprint.
struct HomeCardBody<Icon: View>: View {
    let title: Text
    let count: Int?
    let size: HomeCardSize
    let previews: [HomeCardPreview]
    var isLight: Bool = false
    @ViewBuilder let icon: () -> Icon

    private var showsTitle: Bool { size.w > 1 || size.h == 2 || count == nil }
    private var showsInlinePreview: Bool { size.h == 1 && size.w == 3 && !previews.isEmpty }
    // One-column tall cards have no room: the layout parks the previews at the icon, so they must stay hidden.
    private var showsBlockPreviews: Bool { ((size.h == 1 && size.w == 4) || (size.h == 2 && size.w > 1)) && !previews.isEmpty }

    private var titleFontSize: CGFloat {
        size.w == 1 ? (size.h == 2 ? 13 : (count == nil ? 16 : 12)) : 16
    }

    private var ink: HomeCardInk { HomeCardInk(isLight: isLight) }

    var body: some View {
        HomeCardBodyLayout(size: size, hasCount: count != nil, hasPreviews: !previews.isEmpty) {
            icon()
            Group {
                if let count {
                    HomeCountLabel(count: count, compact: size.w == 1, color: ink.primary)
                } else {
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            title
                .font(.system(size: titleFontSize, weight: .semibold))
                .lineLimit(size.w == 1 && size.h == 2 ? 2 : 1)
                .minimumScaleFactor(size.w == 1 ? 0.7 : 1)
                .opacity(showsTitle ? 1 : 0)
            Text(previews.first?.title ?? "")
                .font(.system(size: 13))
                .opacity(showsInlinePreview ? 0.85 : 0)
                .lineLimit(1)
            previewLines(previews.prefix(size.h == 1 ? 2 : 3), detail: size.w >= 3)
                .opacity(showsBlockPreviews ? 1 : 0)
        }
        .padding(12)
        // min 0: the card is always exactly its grid cell; taller content is clipped, never grows the card.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(ink.primary)
    }

    private func previewLines(_ items: ArraySlice<HomeCardPreview>, detail: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                // Full-width rows so every trailing date lines up at the card's right edge.
                HStack(spacing: 6) {
                    Circle().strokeBorder(ink.primary.opacity(0.85), lineWidth: 1.5).frame(width: 10, height: 10)
                    Text(item.title).font(.system(size: 13)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if detail, let d = item.detail {
                        Text(d).font(.system(size: 12)).opacity(0.75).lineLimit(1).fixedSize()
                    }
                }
            }
        }
    }
}
