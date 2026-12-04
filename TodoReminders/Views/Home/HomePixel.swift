import SwiftUI

// Pixel skin pieces for the home page (Android: SmartCardContent / drawPixelSmartCard, reminderGroupedCard,
// pixelTopRule, ReminderPixelTitle, TagPillChip). Built on the shared Pixel kit; nothing here redefines kit primitives.

// MARK: - Smart card surface

/// One cell of hard drop shadow, then a bevelled notched panel in the card colour (light top-left, dark bottom-right edge).
/// `selected` doubles the outline with a ring (Android `drawPixelSmartCard`).
struct HomePixelCardSurface: View {
    let colors: [Color]
    var selected = false

    @PixelTheme private var px
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let u = PixelMetrics.cell(2, scale: scale)
        let palette = colors
        let outline = px.outline
        let ring: Color? = selected ? (scheme == .dark ? Color.white : Color(argb: 0xFF1C1B19)) : nil
        Canvas { ctx, size in
            let w = Int(floor(size.width / u))
            let h = Int(floor(size.height / u))
            guard w >= 4, h >= 4, palette.count >= 3 else { return }
            ctx.pixelCells(u, x: 1, y: 2, w: w - 1, h: h - 3, color: Color.black.opacity(0.22))
            ctx.drawPixelPanel(u: u, w: w, h: h, fill: palette[1], hi: palette[0], shade: palette[2], outline: ring ?? outline)
            if let ring {
                ctx.pixelCells(u, x: 2, y: 1, w: w - 4, h: 1, color: ring)
                ctx.pixelCells(u, x: 2, y: h - 2, w: w - 4, h: 1, color: ring)
                ctx.pixelCells(u, x: 1, y: 2, w: 1, h: h - 4, color: ring)
                ctx.pixelCells(u, x: w - 2, y: 2, w: 1, h: h - 4, color: ring)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Card count: 5x7 bitmap digits in the pixel skin, the usual 28pt number otherwise. On one-column cards
/// (`compact`) longer numbers step down so 3–4 digits still fit (Android: 28 / 23 / 19 / 16 sp, 2 dp pixel cells).
struct HomeCountLabel: View {
    let count: Int
    var compact = false
    var color: Color = .white
    @Environment(\.isPixel) private var isPixel

    private var digits: Int { String(count).count }

    private var fontSize: CGFloat {
        guard compact else { return 28 }
        switch digits {
        case ...2: return 28
        case 3: return 23
        case 4: return 19
        default: return 16
        }
    }

    var body: some View {
        if isPixel {
            PixelDigits(String(count), color: color, cell: compact && digits >= 3 ? 2 : 3)
                .padding(.top, 2)
                .accessibilityHidden(true)
        } else {
            Text(count, format: .number)
                .font(.system(size: fontSize, weight: .semibold))
                .contentTransition(.numericText())
                .lineLimit(1)
        }
    }
}

/// Smart / pinned card press feedback: the pixel card drops one cell, other skins dim slightly like `.plain`.
struct HomeCardPressStyle: ButtonStyle {
    var pixel: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(y: pixel && configuration.isPressed ? 2 : 0)
            .opacity(!pixel && configuration.isPressed ? 0.85 : 1)
            .animation(.linear(duration: 0.06), value: configuration.isPressed)
    }
}

// MARK: - Section headers

/// Bitmap section title row (My Lists / Tags). With `chevronExpanded` it becomes a collapse button.
struct HomePixelHeader: View {
    var title: String
    var chevronExpanded: Bool? = nil
    var action: (() -> Void)? = nil
    @PixelTheme private var px

    var body: some View {
        let row = HStack(spacing: 8) {
            PixelText(title, rows: 14, cell: 1.5)
            Spacer(minLength: 0)
            if let expanded = chevronExpanded {
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(px.inkDim)
                    .rotationEffect(.degrees(expanded ? 0 : -90))
                    .animation(.spring(response: 0.35, dampingFraction: 0.86), value: expanded)
            }
        }
        .frame(minHeight: 32)
        .contentShape(Rectangle())
        if let action {
            Button(action: action) { row }.buttonStyle(.plain)
        } else {
            row
        }
    }
}

// MARK: - Grouped card rows (List based)

/// One row of a pixel grouped card: panel fill with outline columns, caps on the first / last row.
struct HomePixelRowBackground: View {
    var first: Bool
    var last: Bool
    @PixelTheme private var px
    @Environment(\.displayScale) private var scale

    var body: some View {
        let c = px
        let u = PixelMetrics.cell(2, scale: scale)
        let first = self.first, last = self.last
        Canvas { ctx, size in
            let w = Int((size.width / u).rounded())
            let h = Int((size.height / u).rounded(.up))
            guard w >= 4, h >= 2 else { return }
            let top = first ? 1 : 0
            let bottom = last ? h - 1 : h
            let body = max(bottom - top, 0)
            ctx.pixelCells(u, x: 1, y: top, w: w - 2, h: body, color: c.panel)
            ctx.pixelCells(u, x: 1, y: top, w: 1, h: last ? max(body - 1, 0) : body, color: c.panelHi)
            ctx.pixelCells(u, x: w - 2, y: first ? 2 : 0, w: 1, h: max(bottom - (first ? 2 : 0), 0), color: c.panelShade)
            ctx.pixelCells(u, x: 0, y: top, w: 1, h: body, color: c.outline)
            ctx.pixelCells(u, x: w - 1, y: top, w: 1, h: body, color: c.outline)
            if first {
                ctx.pixelCells(u, x: 1, y: 1, w: w - 3, h: 1, color: c.panelHi)
                ctx.pixelCells(u, x: 1, y: 0, w: w - 2, h: 1, color: c.outline)
            }
            if last {
                ctx.pixelCells(u, x: 2, y: h - 2, w: w - 3, h: 1, color: c.panelShade)
                ctx.pixelCells(u, x: 1, y: h - 1, w: w - 2, h: 1, color: c.outline)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Turns a List row into a segment of a pixel grouped card (no-op outside the pixel skin).
private struct HomePixelRowModifier: ViewModifier {
    var first: Bool
    var last: Bool
    var ruleInset: CGFloat
    @Environment(\.isPixel) private var isPixel

    func body(content: Content) -> some View {
        if isPixel {
            content
                .padding(.horizontal, 16)
                .overlay(alignment: .top) {
                    if !first {
                        PixelDottedRule().padding(.leading, ruleInset).padding(.trailing, 6)
                    }
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                .listRowSeparator(.hidden)
                .listRowBackground(HomePixelRowBackground(first: first, last: last))
        } else {
            content
        }
    }
}

private struct HomeHeaderRowStyle: ViewModifier {
    var top: CGFloat
    func body(content: Content) -> some View {
        content
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: top, leading: 36, bottom: 10, trailing: 28))
    }
}

private struct HomePixelListChrome: ViewModifier {
    @Environment(\.isPixel) private var isPixel
    func body(content: Content) -> some View {
        if isPixel {
            content.scrollContentBackground(.hidden).background(HomePixelTrack())
        } else {
            content
        }
    }
}

/// Plain panel row background for simple lists (drawer, sidebar) in the pixel skin.
private struct HomePixelPlainRow: ViewModifier {
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    func body(content: Content) -> some View {
        if isPixel {
            content
                .listRowBackground(px.panel)
                .listRowSeparatorTint(px.panelShade)
        } else {
            content
        }
    }
}

struct HomePixelTrack: View {
    @PixelTheme private var px
    var body: some View { px.track.ignoresSafeArea() }
}

extension View {
    func homePixelRow(first: Bool, last: Bool, ruleInset: CGFloat = 60) -> some View {
        modifier(HomePixelRowModifier(first: first, last: last, ruleInset: ruleInset))
    }

    func homeHeaderRowStyle(top: CGFloat = 24) -> some View { modifier(HomeHeaderRowStyle(top: top)) }

    /// Track-coloured page behind a List (pixel skin only).
    func homePixelListChrome() -> some View { modifier(HomePixelListChrome()) }

    func homePixelPlainRow() -> some View { modifier(HomePixelPlainRow()) }

    @ViewBuilder func homeListStyle(pixel: Bool) -> some View {
        if pixel { listStyle(.plain) } else { listStyle(.insetGrouped) }
    }
}
