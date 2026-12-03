import SwiftUI
import UIKit

// Pixel skin for the Countdown tab (Android CountdownPixel.kt): bevelled section cards, bitmap type,
// square badges, dotted separators, pixelated cover photos.

/// Nearest-neighbour downscale of a cover photo to a small bitmap (Android pixelateCover).
enum CountdownPixelCover {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(for path: String?, longSide: Int = 96) -> UIImage? {
        guard let path, !path.isEmpty,
              let full = CountdownCoverStore.image(for: path, maxPixel: 500) else { return nil }
        let key = "\(path)@\(longSide)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let scale = CGFloat(longSide) / max(full.size.width * full.scale, full.size.height * full.scale)
        let w = max(1, Int((full.size.width * full.scale * scale).rounded()))
        let h = max(1, Int((full.size.height * full.scale * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { _ in
            full.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        cache.setObject(small, forKey: key)
        return small
    }
}

/// Square bevelled badge with a rasterised symbol (Android PixelBadge).
struct PixelCountdownBadge: View {
    let color: Color
    let systemName: String
    @PixelTheme private var px
    @Environment(\.displayScale) private var scale

    var body: some View {
        let u = PixelMetrics.cell(2, scale: scale)
        let n = Int(floor(32 / u))
        let fill = color
        let outline = px.outline
        Canvas { ctx, _ in
            ctx.drawPixelPanel(u: u, w: n, h: n, fill: fill, hi: fill.pixelHi, shade: fill.pixelShade, outline: outline)
        }
        .frame(width: 32, height: 32)
        .overlay { PixelSymbol(systemName, color: .white, rows: 8, cell: 2) }
        .padding(.trailing, 4)
        .accessibilityHidden(true)
    }
}

/// Badge, title, date line and remaining value of one pixel row.
struct PixelCountdownRowContent: View {
    let item: CountdownItem
    let now: Date
    let onPhoto: Bool
    @PixelTheme private var px

    var body: some View {
        let ink = onPhoto ? Color.white : px.ink
        let dim = onPhoto ? Color.white.opacity(0.82) : px.inkDim
        HStack(spacing: 0) {
            PixelCountdownBadge(color: item.badgeColor, systemName: item.icon)
            Spacer().frame(width: 10)
            VStack(alignment: .leading, spacing: 2) {
                PixelTextFit(item.title, color: ink, rows: 13, cell: 1.5)
                HStack(spacing: 6) {
                    PixelText(CountdownFormat.rowDate(for: item, now: now), color: dim, rows: 11, cell: 1.5)
                    if item.isRepeating { PixelSymbol("arrow.clockwise", color: dim, rows: 7, cell: 1.5) }
                    if item.hasEarlyReminder { PixelSymbol("bell", color: dim, rows: 7, cell: 1.5) }
                }
                if item.hasDescription {
                    PixelTextFit(item.descriptionText, color: dim.opacity(0.8), rows: 11, cell: 1.5)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer().frame(width: 8)
            remaining(ink: ink, dim: dim)
        }
    }

    @ViewBuilder
    private func remaining(ink: Color, dim: Color) -> some View {
        let phrase = CountdownFormat.rowPhrase(for: item, now: now)
        VStack(alignment: .trailing, spacing: 4) {
            if phrase.value.allSatisfy(\.isNumber) {
                PixelDigits(phrase.value, color: ink, cell: 2.5)
            } else {
                PixelText(phrase.value, color: ink, rows: 13, cell: 1.5)
            }
            if !phrase.unit.isEmpty {
                PixelText(phrase.unit, color: dim, rows: 10, cell: 1.5)
            }
        }
        .fixedSize()
    }
}

private struct PixelRowPressStyle: ButtonStyle {
    @PixelTheme private var px
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? px.panelShade.opacity(0.6) : Color.clear)
    }
}

/// One countdown row on the pixel grid (pressed tint, pixelated photo).
struct PixelCountdownRow: View {
    let item: CountdownItem
    let now: Date
    let ended: Bool
    let hidden: Bool
    let height: CGFloat
    let showTopRule: Bool
    let action: () -> Void

    var body: some View {
        let cover = CountdownPixelCover.image(for: item.imagePath)
        VStack(spacing: 0) {
            if showTopRule { PixelDottedRule().padding(.horizontal, 12) }
            Button(action: action) {
                PixelCountdownRowContent(item: item, now: now, onPhoto: cover != nil)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PixelRowPressStyle())
            .background {
                if let cover {
                    Color.clear
                        .overlay {
                            Image(uiImage: cover)
                                .resizable()
                                .interpolation(.none)
                                .antialiased(false)
                                .scaledToFill()
                                .opacity(ended ? 0.7 : 1)
                        }
                        .overlay { Color.black.opacity(0.40) }
                        .clipped()
                }
            }
        }
        .frame(height: height)
        .opacity(hidden ? 0.5 : 1)
    }
}

/// One tappable entry of the pixel list (own or imported countdown).
struct PixelCountdownEntry: Identifiable {
    let id: String
    let item: CountdownItem
    let ended: Bool
    let hidden: Bool
    let open: () -> Void
    let menu: AnyView
}

struct PixelCountdownSection: Identifiable {
    let id: String
    let title: String
    let entries: [PixelCountdownEntry]
}

/// Section cards on the track-colour page; wide windows deal rows into up to three columns of one shared card.
struct PixelCountdownList: View {
    let sections: [PixelCountdownSection]
    let columns: Int
    let now: Date
    @ObservedObject var reorder: ListRowReorder
    let dragActions: (String) -> ListRowDragActions?
    var editing: Bool = false
    var canMove: (String) -> Bool = { _ in false }
    var onMoveStep: (([String], Int, Int) -> Void)? = nil
    @PixelTheme private var px
    @Environment(\.displayScale) private var scale

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(sections) { section in
                    if !section.entries.isEmpty {
                        PixelSectionHeader(section.title)
                        card(section.entries)
                            .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 24)
        }
        .background(px.track.ignoresSafeArea())
    }

    private func rowHeight(_ entries: [PixelCountdownEntry]) -> CGFloat {
        entries.contains(where: { $0.item.hasDescription }) ? 92 : 68
    }

    @ViewBuilder
    private func card(_ entries: [PixelCountdownEntry]) -> some View {
        let u = PixelMetrics.cell(2, scale: scale)
        let inset = u * 2
        Group {
            if columns <= 1 {
                let movableIds = entries.map(\.id).filter(canMove)
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, e in
                        rowView(e, height: rowHeight([e]), top: index > 0, movableIds: movableIds)
                    }
                }
            } else {
                let rows = stride(from: 0, to: entries.count, by: columns).map { Array(entries[$0..<min($0 + columns, entries.count)]) }
                let heights = rows.map(rowHeight)
                HStack(alignment: .top, spacing: 0) {
                    ForEach(0..<columns, id: \.self) { c in
                        if c > 0 { PixelDottedColumnRule().padding(.vertical, 8) }
                        VStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                                if c < row.count {
                                    rowView(row[c], height: heights[r], top: r > 0, movableIds: [])
                                } else {
                                    Color.clear.frame(height: heights[r])
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .padding(inset)
        .padding(.bottom, u)
        .background(PixelPanelBackground(style: .raised, shadow: true, shadowOpacity: 0.25))
    }

    private func rowView(_ e: PixelCountdownEntry, height: CGFloat, top: Bool, movableIds: [String]) -> some View {
        let moveIdx = movableIds.firstIndex(of: e.id)
        return HStack(spacing: 0) {
            PixelCountdownRow(item: e.item, now: now, ended: e.ended, hidden: e.hidden,
                              height: height, showTopRule: top, action: e.open)
            if editing, columns <= 1, let moveIdx, let onMoveStep {
                HStack(spacing: 4) {
                    Button {
                        onMoveStep(movableIds, moveIdx, -1)
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .disabled(moveIdx == 0)
                    .opacity(moveIdx == 0 ? 0.3 : 1)

                    Button {
                        onMoveStep(movableIds, moveIdx, 1)
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .disabled(moveIdx >= movableIds.count - 1)
                    .opacity(moveIdx >= movableIds.count - 1 ? 0.3 : 1)
                }
                .foregroundStyle(px.ink)
                .padding(.trailing, 8)
            }
        }
        .listRowDrag(reorder, id: e.id, actions: dragActions(e.id))
        .opacity(reorder.source == e.id ? 0 : 1)
        .appContextMenu { e.menu }
    }
}
