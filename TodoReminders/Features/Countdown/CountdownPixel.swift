import SwiftUI
import UIKit

// Pixel skin for the Countdown tab (Android CountdownPixel.kt): bevelled section cards, bitmap type,
// dotted separators. Row content (photo, badge, text) stays smooth; only the card is pixel.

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

/// Badge, title, date line and remaining value of one row in a pixel card. Only the card is pixel:
/// the badge, text and digits stay smooth (ink colours follow the pixel palette).
struct PixelCountdownRowContent: View {
    let item: CountdownItem
    let now: Date
    let onPhoto: Bool
    @PixelTheme private var px

    var body: some View {
        let ink = onPhoto ? Color.white : px.ink
        let dim = onPhoto ? Color.white.opacity(0.82) : px.inkDim
        HStack(spacing: 0) {
            CountdownBadgeView(color: item.badgeColor, systemName: item.icon)
                .padding(.trailing, 10)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.body)
                    .foregroundStyle(ink)
                    .lineLimit(1)
                if item.hasDescription {
                    Text(item.descriptionText)
                        .font(.system(size: 13))
                        .foregroundStyle(dim.opacity(0.85))
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text(CountdownFormat.rowDate(for: item, now: now))
                        .font(.system(size: 14))
                        .lineLimit(1)
                    if item.isRepeating {
                        Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold))
                    }
                    if item.hasEarlyReminder {
                        Image(systemName: "bell").font(.system(size: 11, weight: .semibold))
                    }
                }
                .foregroundStyle(dim)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer().frame(width: 8)
            remaining(ink: ink, dim: dim)
        }
        .fontDesign(.default)
    }

    private func remaining(ink: Color, dim: Color) -> some View {
        let phrase = CountdownFormat.rowPhrase(for: item, now: now)
        return VStack(alignment: .trailing, spacing: 0) {
            Text(phrase.value)
                .font(.title2.weight(.heavy))
                .foregroundStyle(ink)
                .shadow(color: onPhoto ? Color.black.opacity(0.45) : Color.clear, radius: 3, x: 0, y: 1)
                .lineLimit(1)
            if !phrase.unit.isEmpty {
                Text(phrase.unit)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(dim)
                    .lineLimit(1)
                    .offset(y: -3)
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

/// One countdown row inside a pixel card (pressed tint; photo and text stay smooth).
struct PixelCountdownRow: View {
    let item: CountdownItem
    let now: Date
    let ended: Bool
    let hidden: Bool
    let height: CGFloat
    let showTopRule: Bool
    let action: () -> Void

    var body: some View {
        let cover = CountdownCoverStore.image(for: item.imagePath, maxPixel: 500)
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
