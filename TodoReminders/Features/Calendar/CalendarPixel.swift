import SwiftUI

// Pixel calendar (port of Android CalendarPixel.kt).
//
// With the Pixel skin only the calendar's own drawing changes: day numbers become 5 x 7 bitmap digits, the
// today / selection circles become notched square tiles, headers use the bitmap font and hairlines become
// dotted cell rules. Dates, colours and every tap target stay exactly where they were.

// MARK: - Canvas helpers

private func calendarSnap(_ value: CGFloat, _ scale: CGFloat) -> CGFloat {
    (value * scale).rounded() / max(scale, 1)
}

extension GraphicsContext {
    /// `text` (digits) in the 5 x 7 font centred on `center`, snapped to whole device pixels (Android `drawPixelDigitsCentered`).
    func calendarPixelDigits(_ text: String, color: Color, center: CGPoint, u: CGFloat, scale: CGFloat) {
        let w = CGFloat(pixelDigitsUnits(text)) * u
        let h = 7 * u
        let left = calendarSnap(center.x - w / 2, scale)
        let top = calendarSnap(center.y - h / 2, scale)
        var path = Path()
        var x = 0
        for ch in text {
            guard let glyph = PixelDigitGlyphs[ch] else { x += 4; continue }
            for (r, row) in glyph.enumerated() {
                for (c, bit) in row.enumerated() where bit == "#" {
                    path.addRect(CGRect(x: left + CGFloat(x + c) * u, y: top + CGFloat(r) * u, width: u, height: u))
                }
            }
            x += (glyph.first?.count ?? 3) + 1
        }
        fill(path, with: .color(color))
    }

    /// A flat square with its four corner cells cut off, centred on `center` (Android `drawPixelNotchedSquare`).
    func calendarPixelNotchedSquare(center: CGPoint, half: CGFloat, u: CGFloat, scale: CGFloat, color: Color) {
        let n = max(3, Int(floor(half * 2 / u)))
        let x0 = calendarSnap(center.x - CGFloat(n) * u / 2, scale)
        let y0 = calendarSnap(center.y - CGFloat(n) * u / 2, scale)
        drawPixelNotchedRect(u: u, x0: x0, y0: y0, w: n, h: n, color: color)
    }

    /// The raised "today" tile: a bevelled panel in `fill` with the skin's outline (Android `drawPixelTodayTile`).
    func calendarPixelTodayTile(center: CGPoint, half: CGFloat, u: CGFloat, scale: CGFloat,
                                fill: Color, outline: Color, alpha: Double = 1) {
        let n = max(3, Int(floor(half * 2 / u)))
        let x0 = calendarSnap(center.x - CGFloat(n) * u / 2, scale)
        let y0 = calendarSnap(center.y - CGFloat(n) * u / 2, scale)
        drawPixelPanel(u: u, x0: x0, y0: y0, w: n, h: n,
                       fill: fill.opacity(alpha), hi: fill.pixelHi.opacity(alpha),
                       shade: fill.pixelShade.opacity(alpha), outline: outline.opacity(alpha))
    }
}

/// Cell size (points) for digits that must fit a `colW` x `rowH` slot, two digits wide (Android `pixelDayCell`).
func calendarPixelDayCell(colW: CGFloat, rowH: CGFloat, scale: CGFloat, fill: CGFloat = 0.62) -> CGFloat {
    let s = max(scale, 1)
    let px = max(1, floor(min(colW * s * 0.78 / 11, rowH * s * fill / 7)))
    return px / s
}

// MARK: - Day cell

/// Month / week day cell in the pixel skin: a notched tile for the selection (stepped, grows with the spring), a raised
/// red tile for today, 5 x 7 digits for the number. `progress` is the selection scale and is animatable.
struct CalendarPixelDayCanvas: View, Animatable {
    var progress: Double
    let number: String
    let isToday: Bool
    let hasItems: Bool

    @PixelTheme private var px
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var colorScheme

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let colors = px
        let s = scale
        let u = PixelMetrics.cell(2, scale: scale)
        let progress = self.progress
        let number = self.number
        let isToday = self.isToday
        let hasItems = self.hasItems
        let dark = colorScheme == .dark
        let radius = CalendarMetrics.circle / 2
        Canvas { ctx, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let alpha = min(max(progress, 0), 1)
            let radiusScale = max(progress, 0)
            if isToday {
                if radiusScale > 0.005 && alpha > 0.005 {
                    ctx.calendarPixelNotchedSquare(center: center, half: radius + 3 * radiusScale, u: u, scale: s,
                                                   color: CalendarColors.todayRed.opacity(0.22 * alpha))
                }
                ctx.calendarPixelTodayTile(center: center, half: radius, u: u, scale: s,
                                           fill: CalendarColors.todayRed, outline: colors.outline)
                ctx.calendarPixelDigits(number, color: .white, center: center, u: u, scale: s)
            } else {
                if radiusScale > 0.005 && alpha > 0.005 {
                    let gray = Color.primary.opacity((dark ? 0.22 : 0.12) * alpha)
                    let half = floor(radius * radiusScale / u) * u
                    if half >= u * 1.5 {
                        ctx.calendarPixelNotchedSquare(center: center, half: half, u: u, scale: s, color: gray)
                    }
                }
                ctx.calendarPixelDigits(number, color: hasItems ? CalendarColors.taskBlue : Color.primary,
                                        center: center, u: u, scale: s)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Mini month grid (Year layer) in the pixel skin: 5 x 7 digits, a raised red tile for today.
struct CalendarPixelMiniGrid: View {
    let slots: [Date?]
    let itemDays: Set<Date>

    @PixelTheme private var px
    @Environment(\.displayScale) private var scale

    var body: some View {
        let colors = px
        let s = scale
        let slots = self.slots
        let itemDays = self.itemDays
        Canvas { ctx, size in
            let colW = size.width / 7
            let rowH = size.height / 6
            let u = calendarPixelDayCell(colW: colW, rowH: rowH, scale: s)
            let radius = min(colW, rowH) * 0.44
            for (index, slot) in slots.enumerated() {
                guard let day = slot else { continue }
                let center = CGPoint(x: (CGFloat(index % 7) + 0.5) * colW, y: (CGFloat(index / 7) + 0.5) * rowH)
                let number = String(Calendar.current.component(.day, from: day))
                if Calendar.current.isDateInToday(day) {
                    ctx.calendarPixelTodayTile(center: center, half: radius, u: u, scale: s,
                                               fill: CalendarColors.todayRed, outline: colors.outline)
                    ctx.calendarPixelDigits(number, color: .white, center: center, u: u, scale: s)
                } else {
                    ctx.calendarPixelDigits(number, color: itemDays.contains(day) ? CalendarColors.taskBlue : Color.primary,
                                            center: center, u: u, scale: s)
                }
            }
        }
    }
}

// MARK: - Labels

/// A label in the bitmap font sized to roughly match `fontSize`; ends with an ellipsis when `fit` and it is too long
/// (Android `CalendarPixelLabel`).
struct CalendarPixelLabel: View {
    let text: String
    var color: Color = .primary
    var fontSize: CGFloat
    var fit = false

    init(_ text: String, color: Color = .primary, fontSize: CGFloat, fit: Bool = false) {
        self.text = text
        self.color = color
        self.fontSize = fontSize
        self.fit = fit
    }

    var body: some View {
        let cell: CGFloat = fontSize >= 24 ? 2 : (fontSize >= 15 ? 1.5 : 1.25)
        let cjk = PixelRaster.hasCJK(text)
        let rows = max(cjk ? 10 : 8, Int((fontSize / cell).rounded()))
        if fit {
            PixelTextFit(text, color: color, rows: rows, cell: cell)
        } else {
            PixelText(text, color: color, rows: rows, cell: cell)
        }
    }
}

/// Multi-line bitmap text that wraps to the width it is given like normal text, ending with an ellipsis past `maxLines`
/// (Android `PixelTextWrap` / `CalendarText`). Nothing a user wrote is cut unless `maxLines` is set.
struct CalendarPixelWrapText: View {
    let text: String
    var color: Color = .primary
    var fontSize: CGFloat
    var maxLines: Int? = nil

    @State private var width: CGFloat = 0
    @Environment(\.displayScale) private var scale

    init(_ text: String, color: Color = .primary, fontSize: CGFloat, maxLines: Int? = nil) {
        self.text = text
        self.color = color
        self.fontSize = fontSize
        self.maxLines = maxLines
    }

    var body: some View {
        let cell: CGFloat = fontSize >= 15 ? 1.25 : 1
        let rows = max(10, Int((fontSize / cell).rounded()))
        let u = PixelMetrics.cell(cell, scale: scale)
        let maxCells = width > 0 ? max(1, Int(width / u)) : 4096
        let lines = wrap(rows: rows, maxCells: maxCells)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                PixelText(line, color: color, rows: rows, cell: cell)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { width = geo.size.width }
                    .onChange(of: geo.size.width) { _, value in width = value }
            }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }

    private func wrap(rows: Int, maxCells: Int) -> [String] {
        var result: [String] = []
        var line: [Character] = []
        var lastBreak: Int?

        func push(_ chars: ArraySlice<Character>) {
            result.append(String(chars).trimmingCharacters(in: .whitespaces))
        }

        for ch in text {
            if ch == "\n" {
                push(line[...])
                line = []
                lastBreak = nil
                continue
            }
            let candidate = String(line + [ch])
            if !line.isEmpty && PixelRaster.widthCells(candidate, rows: rows) > maxCells {
                if ch == " " {
                    push(line[...])
                    line = []
                    lastBreak = nil
                    continue
                }
                if let b = lastBreak, b < line.count {
                    push(line[..<b])
                    line = Array(line[b...]) + [ch]
                } else {
                    push(line[...])
                    line = [ch]
                }
                lastBreak = nil
            } else {
                line.append(ch)
            }
            if ch == " " || PixelRaster.isCJK(ch) { lastBreak = line.count }
        }
        push(line[...])
        if result.isEmpty { result = [""] }

        if let limit = maxLines, limit > 0, result.count > limit {
            let kept = Array(result.prefix(limit))
            var last = kept[limit - 1]
            last = PixelTextFit.fitted(last + "…", rows: rows, maxCells: maxCells)
            return Array(kept.dropLast()) + [last]
        }
        return result
    }
}

/// `Text` normally; bitmap text inside the pixel calendar (Android `CalendarText`). `lines` 0 means unlimited.
struct CalendarSkinText: View {
    let text: String
    var color: Color = .primary
    var size: CGFloat = 17
    var weight: Font.Weight = .regular
    var lines: Int = 0

    @Environment(\.isPixel) private var isPixel

    init(_ text: String, color: Color = .primary, size: CGFloat = 17, weight: Font.Weight = .regular, lines: Int = 0) {
        self.text = text
        self.color = color
        self.size = size
        self.weight = weight
        self.lines = lines
    }

    var body: some View {
        if isPixel {
            CalendarPixelWrapText(text, color: color, fontSize: size, maxLines: lines > 0 ? lines : nil)
        } else {
            Text(text)
                .font(.system(size: size, weight: weight))
                .foregroundStyle(color)
                .lineLimit(lines > 0 ? lines : nil)
        }
    }
}

// MARK: - Background, rules, blocks

/// Page colour of the calendar: the skin's track colour in Pixel, the system background otherwise.
private struct CalendarPageBackground: ViewModifier {
    var pixelOnly: Bool
    var ignoresSafeArea: Bool = false
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    func body(content: Content) -> some View {
        if isPixel {
            if ignoresSafeArea {
                content.background(px.track.ignoresSafeArea())
            } else {
                content.background(px.track)
            }
        } else if pixelOnly {
            content
        } else {
            if ignoresSafeArea {
                content.background(Color(.systemBackground).ignoresSafeArea())
            } else {
                content.background(Color(.systemBackground))
            }
        }
    }
}

/// Hairline normally; a dotted cell rule in the pixel calendar.
struct CalendarDivider: View {
    var opacity: Double = 1
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            PixelDottedRule(color: Color.secondary.opacity(0.35))
        } else {
            Divider().opacity(opacity)
        }
    }
}

/// Timeline block fill: rounded tint (with a selection ring) normally; a flat notched chip with a left bar in pixel.
private struct CalendarBlockBackground: ViewModifier {
    let color: Color
    let selected: Bool
    @Environment(\.isPixel) private var isPixel

    func body(content: Content) -> some View {
        if isPixel {
            content
                .pixelChip(fill: color.opacity(selected ? 0.42 : 0.20), bar: color)
                .contentShape(Rectangle())
        } else {
            let shape = RoundedRectangle(cornerRadius: 8)
            content
                .background(color.opacity(selected ? 0.42 : 0.20), in: shape)
                .overlay {
                    if selected { shape.strokeBorder(color, lineWidth: 2).allowsHitTesting(false) }
                }
                .contentShape(shape)
        }
    }
}

/// Small chip fill for all-day items: rounded tint normally; flat notched chip with a left bar in pixel.
private struct CalendarChipBackground: ViewModifier {
    let color: Color
    let opacity: Double
    @Environment(\.isPixel) private var isPixel

    func body(content: Content) -> some View {
        if isPixel {
            content.pixelChip(fill: color.opacity(opacity), bar: color)
        } else {
            content.pixelAwareBackground(color.opacity(opacity), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

extension View {
    /// System background, or the pixel track colour (Android pixel page background).
    func calendarPageBackground(ignoresSafeArea: Bool = false) -> some View {
        modifier(CalendarPageBackground(pixelOnly: false, ignoresSafeArea: ignoresSafeArea))
    }

    /// Pixel track colour only; no background in the other skins.
    func calendarPixelBackground(ignoresSafeArea: Bool = false) -> some View {
        modifier(CalendarPageBackground(pixelOnly: true, ignoresSafeArea: ignoresSafeArea))
    }

    func calendarBlockBackground(color: Color, selected: Bool) -> some View {
        modifier(CalendarBlockBackground(color: color, selected: selected))
    }

    func calendarChipBackground(color: Color, opacity: Double) -> some View {
        modifier(CalendarChipBackground(color: color, opacity: opacity))
    }
}

// MARK: - Toolbar

/// The calendar / search / more group drawn as one raised pixel panel (Android `PixelCalendarToolbar`).
struct CalendarPixelToolbarBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            .padding(.horizontal, 6)
            .frame(height: 44)
            .background(PixelPanelBackground(style: .raised, shadow: true, shadowOpacity: 0.35))
    }
}

/// One 36 pt cell of the pixel toolbar.
struct CalendarPixelToolbarCell: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: 36, height: 36)
            .contentShape(Rectangle())
    }
}

/// Pressed shade for toolbar cells.
struct CalendarPixelCellButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CalendarPixelCellBody(configuration: configuration)
    }
}

private struct CalendarPixelCellBody: View {
    let configuration: ButtonStyleConfiguration
    @PixelTheme private var px

    var body: some View {
        configuration.label
            .background(configuration.isPressed ? px.panelShade.opacity(0.6) : Color.clear)
    }
}

/// "Today" as a raised pixel button with the label in the calendar red (Android `CalendarTodayGlassButton`).
struct CalendarPixelTodayButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PixelText(title, color: CalendarColors.todayRed, rows: 13, cell: 1.75)
                .padding(.horizontal, 14)
                .frame(height: 44)
        }
        .buttonStyle(PixelButtonStyle(tone: .panel, padded: false))
        .accessibilityLabel(Text(title))
    }
}
