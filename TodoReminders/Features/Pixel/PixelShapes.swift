import SwiftUI

// Pixel design kit: stepped shapes, bevelled panels, borders, shadows, dotted rules.
// Port of drawPixelPanel / drawPixelCard / drawPixelNotchedRect / pixelChip from Android.

// MARK: - Low-level drawing

extension GraphicsContext {
    /// Fills a rectangle given in cell units: origin (`x0`, `y0`) in points, then cell (`x`, `y`) and size (`cw`, `ch`).
    func pixelCells(_ u: CGFloat, x0: CGFloat = 0, y0: CGFloat = 0, x: Int, y: Int, w: Int, h: Int, color: Color) {
        guard w > 0, h > 0 else { return }
        let rect = CGRect(x: x0 + CGFloat(x) * u, y: y0 + CGFloat(y) * u, width: CGFloat(w) * u, height: CGFloat(h) * u)
        fill(Path(rect), with: .color(color))
    }

    /// A bevelled 8-bit panel `w` x `h` cells at (`x0`, `y0`): one-cell outline with notched corners,
    /// highlight along the top-left inside edge, shade along the bottom-right one (Android `drawPixelPanel`).
    func drawPixelPanel(u: CGFloat, x0: CGFloat = 0, y0: CGFloat = 0, w: Int, h: Int,
                        fill: Color, hi: Color, shade: Color, outline: Color) {
        guard w >= 3, h >= 3 else { return }
        pixelCells(u, x0: x0, y0: y0, x: 1, y: 1, w: w - 2, h: h - 2, color: fill)
        pixelCells(u, x0: x0, y0: y0, x: 1, y: 1, w: w - 3, h: 1, color: hi)
        pixelCells(u, x0: x0, y0: y0, x: 1, y: 2, w: 1, h: h - 4, color: hi)
        pixelCells(u, x0: x0, y0: y0, x: 2, y: h - 2, w: w - 3, h: 1, color: shade)
        pixelCells(u, x0: x0, y0: y0, x: w - 2, y: 2, w: 1, h: h - 4, color: shade)
        pixelCells(u, x0: x0, y0: y0, x: 1, y: 0, w: w - 2, h: 1, color: outline)
        pixelCells(u, x0: x0, y0: y0, x: 1, y: h - 1, w: w - 2, h: 1, color: outline)
        pixelCells(u, x0: x0, y0: y0, x: 0, y: 1, w: 1, h: h - 2, color: outline)
        pixelCells(u, x0: x0, y0: y0, x: w - 1, y: 1, w: 1, h: h - 2, color: outline)
    }

    /// A flat rectangle with its four corner cells cut off (Android `drawPixelNotchedRect`).
    func drawPixelNotchedRect(u: CGFloat, x0: CGFloat = 0, y0: CGFloat = 0, w: Int, h: Int, color: Color) {
        guard w >= 3, h >= 3 else { return }
        pixelCells(u, x0: x0, y0: y0, x: 1, y: 0, w: w - 2, h: h, color: color)
        pixelCells(u, x0: x0, y0: y0, x: 0, y: 1, w: 1, h: h - 2, color: color)
        pixelCells(u, x0: x0, y0: y0, x: w - 1, y: 1, w: 1, h: h - 2, color: color)
    }

    /// Outline-shaped one-cell hard shadow under a panel (Android `drawPixelShadow`).
    func drawPixelShadow(u: CGFloat, x0: CGFloat = 0, y0: CGFloat = 0, w: Int, h: Int, color: Color) {
        pixelCells(u, x0: x0, y0: y0, x: 1, y: 1, w: w - 2, h: h - 1, color: color)
        pixelCells(u, x0: x0, y0: y0, x: 0, y: 2, w: w, h: h - 3, color: color)
    }
}

// MARK: - Shape

/// A rectangle whose corners are cut in `steps` whole cells (a stepped / notched pixel corner). Usable for clip, fill, stroke.
struct PixelNotchedRect: Shape {
    /// Cell size in points.
    var cell: CGFloat = 2
    /// Number of cells cut off each corner staircase (1 = single notch).
    var steps: Int = 1

    func path(in rect: CGRect) -> Path {
        let u = cell
        let s = max(steps, 1)
        guard rect.width >= CGFloat(2 * s) * u, rect.height >= CGFloat(2 * s) * u else { return Path(rect) }
        // Top-left staircase, from the left edge up to the top edge.
        var tl: [CGPoint] = [CGPoint(x: 0, y: CGFloat(s) * u)]
        for i in stride(from: s - 1, through: 0, by: -1) {
            let inset = CGFloat(s - i) * u
            tl.append(CGPoint(x: inset, y: CGFloat(i + 1) * u))
            tl.append(CGPoint(x: inset, y: CGFloat(i) * u))
        }
        var pts: [CGPoint] = []
        pts += tl.map { CGPoint(x: rect.minX + $0.x, y: rect.minY + $0.y) }
        pts += tl.reversed().map { CGPoint(x: rect.maxX - $0.x, y: rect.minY + $0.y) }
        pts += tl.map { CGPoint(x: rect.maxX - $0.x, y: rect.maxY - $0.y) }
        pts += tl.reversed().map { CGPoint(x: rect.minX + $0.x, y: rect.maxY - $0.y) }
        var path = Path()
        path.move(to: pts[0])
        for p in pts.dropFirst() { path.addLine(to: p) }
        path.closeSubpath()
        return path
    }
}

// MARK: - Panel background

/// Panel flavours of the kit.
enum PixelPanelStyle {
    /// Raised bevelled panel (cards, buttons, bars).
    case raised
    /// Sunken track: shade and highlight swapped.
    case sunken
    /// Raised panel in the accent colour (selected blocks, primary buttons).
    case accent
}

/// Canvas that paints a bevelled pixel panel filling its frame. Reserves the last cell row for the hard shadow when `shadow` is on.
struct PixelPanelBackground: View {
    var style: PixelPanelStyle = .raised
    /// Overrides the style's fill (hi / shade are derived from it).
    var fill: Color? = nil
    var shadow: Bool = true
    var shadowOpacity: Double = 0.30
    /// Cell size in points (snapped to device pixels).
    var cell: CGFloat = 2

    @PixelTheme private var px
    @Environment(\.displayScale) private var scale

    var body: some View {
        let colors = px
        let u = PixelMetrics.cell(cell, scale: scale)
        let style = self.style
        let overrideFill = fill
        let withShadow = shadow
        let shadowAlpha = shadowOpacity
        Canvas { ctx, size in
            let w = Int(floor(size.width / u))
            let rows = Int(floor(size.height / u))
            let h = withShadow ? rows - 1 : rows
            guard w >= 3, h >= 3 else { return }
            let f: Color, hi: Color, sh: Color
            if let o = overrideFill {
                f = o; hi = o.pixelHi; sh = o.pixelShade
            } else {
                switch style {
                case .raised: f = colors.panel; hi = colors.panelHi; sh = colors.panelShade
                case .sunken: f = colors.track; hi = colors.panelShade; sh = colors.panelHi
                case .accent: f = colors.accent; hi = colors.accentHi; sh = colors.accentShade
                }
            }
            if withShadow {
                ctx.pixelCells(u, x: 1, y: 2, w: w - 1, h: h - 1, color: colors.shadow.opacity(shadowAlpha))
            }
            ctx.drawPixelPanel(u: u, w: w, h: h, fill: f, hi: hi, shade: sh, outline: colors.outline)
        }
        .allowsHitTesting(false)
    }
}

/// Flat notched chip fill with an optional one-cell bar down the left edge (Android `pixelChip`).
struct PixelChipBackground: View {
    var fill: Color
    var bar: Color? = nil
    var cell: CGFloat = 2
    @Environment(\.displayScale) private var scale

    var body: some View {
        let u = PixelMetrics.cell(cell, scale: scale)
        let fill = self.fill
        let bar = self.bar
        Canvas { ctx, size in
            let w = Int(floor(size.width / u))
            let h = Int(floor(size.height / u))
            ctx.drawPixelNotchedRect(u: u, w: w, h: h, color: fill)
            if let bar, h > 2 { ctx.pixelCells(u, x: 1, y: 1, w: 1, h: h - 2, color: bar) }
        }
        .allowsHitTesting(false)
    }
}

/// One-cell notched outline only (no fill).
struct PixelBorderOverlay: View {
    var color: Color? = nil
    var cell: CGFloat = 2
    @PixelTheme private var px
    @Environment(\.displayScale) private var scale

    var body: some View {
        let u = PixelMetrics.cell(cell, scale: scale)
        let c = color ?? px.outline
        Canvas { ctx, size in
            let w = Int(floor(size.width / u))
            let h = Int(floor(size.height / u))
            guard w >= 3, h >= 3 else { return }
            ctx.pixelCells(u, x: 1, y: 0, w: w - 2, h: 1, color: c)
            ctx.pixelCells(u, x: 1, y: h - 1, w: w - 2, h: 1, color: c)
            ctx.pixelCells(u, x: 0, y: 1, w: 1, h: h - 2, color: c)
            ctx.pixelCells(u, x: w - 1, y: 1, w: 1, h: h - 2, color: c)
        }
        .allowsHitTesting(false)
    }
}

private struct PixelCardModifier: ViewModifier {
    @PixelCell(2) private var u

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, u * 2)
            .padding(.top, u * 2)
            .padding(.bottom, u * 3)
            .background(PixelPanelBackground(style: .raised, shadow: true, shadowOpacity: 0.25))
    }
}

private struct PixelDropShadowModifier: ViewModifier {
    var color: Color?
    var opacity: Double
    var cells: Int
    @PixelTheme private var px
    @PixelCell(2) private var u

    func body(content: Content) -> some View {
        content.background {
            PixelNotchedRect(cell: u)
                .fill((color ?? px.shadow).opacity(opacity))
                .offset(x: u * CGFloat(cells), y: u * CGFloat(cells))
                .allowsHitTesting(false)
        }
    }
}

extension View {
    /// Draws a bevelled pixel panel behind the view (`.raised`, `.sunken`, `.accent`).
    func pixelPanel(_ style: PixelPanelStyle = .raised, fill: Color? = nil, shadow: Bool = true) -> some View {
        background(PixelPanelBackground(style: style, fill: fill, shadow: shadow))
    }

    /// Raised card: content inset by two cells inside a bevelled panel with a soft hard-shadow (Android `reminderGroupedCard` / `drawPixelCard`).
    func pixelCard() -> some View { modifier(PixelCardModifier()) }

    /// Flat notched chip background, optionally with a left bar (Android `Modifier.pixelChip`).
    func pixelChip(fill: Color, bar: Color? = nil) -> some View {
        background(PixelChipBackground(fill: fill, bar: bar))
    }

    /// One-cell notched outline drawn over the view (defaults to the skin outline colour).
    func pixelBorder(_ color: Color? = nil, cell: CGFloat = 2) -> some View {
        overlay(PixelBorderOverlay(color: color, cell: cell))
    }

    /// Hard (un-blurred) notched drop shadow offset by `cells` cells.
    func pixelShadow(_ color: Color? = nil, opacity: Double = 0.35, cells: Int = 1) -> some View {
        modifier(PixelDropShadowModifier(color: color, opacity: opacity, cells: cells))
    }

    /// Clips to the notched pixel silhouette (corners cut by `steps` cells).
    func pixelClip(cell: CGFloat = 2, steps: Int = 1) -> some View {
        clipShape(PixelNotchedRect(cell: cell, steps: steps))
    }

    /// Fills the whole page with the skin's track colour (Android pixel page background).
    func pixelPageBackground() -> some View { background(PixelPageBackground()) }
}

private struct PixelPageBackground: View {
    @PixelTheme private var px
    var body: some View { px.track.ignoresSafeArea() }
}

// MARK: - Rules

/// Horizontal one-cell dotted rule: every other cell inked (Android `PixelDottedRule`).
struct PixelDottedRule: View {
    var color: Color? = nil
    var cell: CGFloat = 2
    @PixelTheme private var px
    @Environment(\.displayScale) private var scale

    var body: some View {
        let u = PixelMetrics.cell(cell, scale: scale)
        let c = color ?? px.panelShade
        Canvas { ctx, size in
            let n = Int(floor(size.width / u))
            var i = 0
            while i < n {
                ctx.pixelCells(u, x: i, y: 0, w: 1, h: 1, color: c)
                i += 2
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: u)
        .accessibilityHidden(true)
    }
}

/// Vertical counterpart of `PixelDottedRule`, between columns of a multi-column card.
struct PixelDottedColumnRule: View {
    var color: Color? = nil
    var cell: CGFloat = 2
    @PixelTheme private var px
    @Environment(\.displayScale) private var scale

    var body: some View {
        let u = PixelMetrics.cell(cell, scale: scale)
        let c = color ?? px.panelShade
        Canvas { ctx, size in
            let n = Int(floor(size.height / u))
            var i = 0
            while i < n {
                ctx.pixelCells(u, x: 0, y: i, w: 1, h: 1, color: c)
                i += 2
            }
        }
        .frame(maxHeight: .infinity)
        .frame(width: u)
        .accessibilityHidden(true)
    }
}

// MARK: - Bloom

/// Colour bloom behind a pixel page, quantised into square blocks and four alpha steps (Android `drawPixelBloom`).
struct PixelBloom: View {
    var left: Color
    var right: Color
    var strength: Double = 1
    /// Block size in points.
    var block: CGFloat = 12

    var body: some View {
        let left = self.left, right = self.right, strength = self.strength, block = self.block
        Canvas { ctx, size in
            guard size.width > 0, size.height > 0, block > 0 else { return }
            let cols = Int(ceil(size.width / block))
            let rows = Int(ceil(size.height / block))
            let lc = CGPoint(x: size.width * 0.08, y: size.height * 0.45)
            let lr = size.width * 0.95
            let rc = CGPoint(x: size.width * 0.98, y: size.height * 0.38)
            let rr = size.width * 0.55
            func step(_ v: CGFloat) -> CGFloat { floor(min(max(v, 0), 1) * 4) / 4 }
            for j in 0..<rows {
                let y = CGFloat(j) * block
                let cy = y + block / 2
                for i in 0..<cols {
                    let cx = CGFloat(i) * block + block / 2
                    let a = step(1 - hypot(cx - lc.x, cy - lc.y) / lr) * 0.55 * strength
                    let b = step(1 - hypot(cx - rc.x, cy - rc.y) / rr) * 0.30 * strength
                    let r = CGRect(x: CGFloat(i) * block, y: y, width: block, height: block)
                    if a > 0 { ctx.fill(Path(r), with: .color(left.opacity(Double(a)))) }
                    if b > 0 { ctx.fill(Path(r), with: .color(right.opacity(Double(b)))) }
                }
            }
        }
        .allowsHitTesting(false)
    }
}
