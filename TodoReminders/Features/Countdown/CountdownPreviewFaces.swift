import SwiftUI
import UIKit

// Faces of the countdown preview card, same order, layout and colors as Android CountdownPreviewStyles.kt
// and the web countdown preview. Every face is laid out on a 270 × 470 grid scaled to the real card.

enum CountdownPreviewStyle: String, CaseIterable, Identifiable {
    case cover, postcard, sentence, month, vinyl, polaroid, grid, ticket, cutout, progress, poster, flip, calendar
    var id: String { rawValue }
}

/// Which face each countdown was last left on (local to the device, like Android).
enum CountdownPreviewStyleStore {
    private static func key(_ id: String) -> String { "countdown.previewFace.\(id)" }

    static func get(_ id: String) -> CountdownPreviewStyle {
        UserDefaults.standard.string(forKey: key(id)).flatMap(CountdownPreviewStyle.init(rawValue:)) ?? .cover
    }

    static func set(_ id: String, _ style: CountdownPreviewStyle) {
        if style == .cover { UserDefaults.standard.removeObject(forKey: key(id)) }
        else { UserDefaults.standard.set(style.rawValue, forKey: key(id)) }
    }
}

// MARK: - Palette

/// Every color a face needs, derived from the countdown's one color (picked, or the cover photo's dominant
/// color) so pastel, neon, near-black and gray picks all land on readable, calm tones.
struct CountdownStylePalette {
    let accent: Color
    let onAccent: Color
    let accentOnDark: Color
    let paper: Color
    let ink = Color(argb: 0xFF1C1C1E)
    let inkSecondary = Color(argb: 0xFF6E6E73)
    let track = Color(argb: 0xFF3C3C43).opacity(0.12)
    let perforation = Color(argb: 0xFF3C3C43).opacity(0.22)
    let night: Color
    let nightTile: Color
    let poster: Color
    let onPoster: Color
    let deep: Color
    let highlight: Color
    let highlightOnPhoto: Color
    /// Instant-film paper: warm off-white (#F7F3E9) with a whisper of the hue, always reading as paper.
    let polaroidPaper: Color

    init(argb: UInt32) {
        let (h, s0, l) = Self.hsl(argb)
        let gray = s0 < 0.08 || l < 0.06 || l > 0.96
        let s = gray ? 0 : s0
        func c(_ sat: Double, _ light: Double) -> UInt32 { Self.argb(h: h, s: sat, l: light) }
        func clamp(_ v: Double, _ a: Double, _ b: Double) -> Double { min(max(v, a), b) }

        let accentArgb: UInt32 = gray ? 0xFF3A3A3C : c(clamp(s, 0.42, 0.85), clamp(l, 0.40, 0.54))
        accent = Color(argb: accentArgb)
        onAccent = Self.luminance(accentArgb) > 0.42 ? Color(argb: 0xFF111114) : .white
        accentOnDark = Color(argb: gray ? 0xFFE5E5EA : c(clamp(s, 0.45, 0.9), clamp(l, 0.58, 0.70)))
        paper = Color(argb: gray ? 0xFFFBFAF7 : c(min(s * 0.35, 0.30), 0.965))
        night = Color(argb: gray ? 0xFF161618 : c(min(s, 0.16), 0.085))
        nightTile = Color(argb: gray ? 0xFF2C2C2E : c(min(s, 0.12), 0.17))
        let posterArgb: UInt32 = gray ? c(0, clamp(l, 0.12, 0.92)) : c(min(s, 0.92), clamp(l, 0.30, 0.78))
        poster = Color(argb: posterArgb)
        onPoster = Self.luminance(posterArgb) > 0.40 ? Color(argb: 0xFF111114) : .white
        deep = Color(argb: gray ? 0xFF1C1C1E : c(min(s * 0.7, 0.55), 0.17))
        highlight = Color(argb: gray ? 0xFFD1D1D6 : c(min(max(s, 0.5), 0.9), 0.72))
        highlightOnPhoto = gray ? .white : Color(argb: c(min(max(s, 0.5), 0.9), 0.80))
        polaroidPaper = gray ? Color(argb: 0xFFF7F3E9) : Self.mix(0xFFF7F3E9, c(0.35, 0.70), 0.06)
    }

    /// Glow under the floating card for this face.
    func glow(_ style: CountdownPreviewStyle) -> Color {
        switch style {
        case .poster: return poster
        // A real print casts a plain, soft shadow rather than a colored glow.
        case .polaroid: return Color(argb: 0xFF1A1714)
        case .flip, .grid, .sentence, .vinyl: return accentOnDark
        default: return accent
        }
    }

    // Standard HSL, the same math as AndroidX ColorUtils.colorToHSL / HSLToColor.
    private static func hsl(_ argb: UInt32) -> (Double, Double, Double) {
        let r = Double((argb >> 16) & 0xFF) / 255, g = Double((argb >> 8) & 0xFF) / 255, b = Double(argb & 0xFF) / 255
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        let l = (mx + mn) / 2
        guard d > 0 else { return (0, 0, l) }
        let s = d / (1 - abs(2 * l - 1))
        var h: Double
        if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
        else if mx == g { h = (b - r) / d + 2 }
        else { h = (r - g) / d + 4 }
        h *= 60
        if h < 0 { h += 360 }
        return (h, min(max(s, 0), 1), min(max(l, 0), 1))
    }

    private static func argb(h: Double, s: Double, l: Double) -> UInt32 {
        let s = min(max(s, 0), 1), l = min(max(l, 0), 1)
        let c = (1 - abs(2 * l - 1)) * s
        let m = l - 0.5 * c
        let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, b): (Double, Double, Double)
        switch Int(h / 60) {
        case 0: (r, g, b) = (c, x, 0)
        case 1: (r, g, b) = (x, c, 0)
        case 2: (r, g, b) = (0, c, x)
        case 3: (r, g, b) = (0, x, c)
        case 4: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        func byte(_ v: Double) -> UInt32 { UInt32(min(max((v + m) * 255, 0), 255).rounded()) }
        return 0xFF00_0000 | byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    private static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> Color {
        func ch(_ v: UInt32, _ shift: UInt32) -> Double { Double((v >> shift) & 0xFF) }
        func m(_ shift: UInt32) -> UInt32 { UInt32((ch(a, shift) + (ch(b, shift) - ch(a, shift)) * t).rounded()) }
        return Color(argb: 0xFF00_0000 | m(16) << 16 | m(8) << 8 | m(0))
    }

    private static func luminance(_ argb: UInt32) -> Double {
        func lin(_ v: UInt32) -> Double {
            let c = Double(v) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin((argb >> 16) & 0xFF) + 0.7152 * lin((argb >> 8) & 0xFF) + 0.0722 * lin(argb & 0xFF)
    }
}

// MARK: - Data

/// What every face shows, computed once per tick (Android countdownStyleData).
struct CountdownStyleData {
    let title: String
    let icon: String
    let value: String
    let unit: String
    /// Start of the target day in the countdown's zone; nil when it has no date.
    let target: Date?
    let start: Date
    let today: Date
    /// Whole days from today to the target (negative once past).
    let days: Int
    let ended: Bool
    let isToday: Bool
    let progress: Double
    let dateLine: String
    let yearLine: String
    let timeZone: TimeZone

    init(item: CountdownItem, now: Date) {
        var cal = Calendar.current
        cal.timeZone = item.reminder.timeZone
        let targetInstant = item.targetDate(now: now) ?? (item.reminder.dateEnabled ? item.reminder.dueAt : nil)
        let phrase = CountdownFormat.detailPhrase(for: item, now: now)
        let lines = CountdownFormat.dateLines(for: item, now: now)
        let todayDay = cal.startOfDay(for: now)
        let targetDay = targetInstant.map { cal.startOfDay(for: $0) }
        let createdDay = cal.startOfDay(for: item.reminder.createdAt)
        let startDay: Date
        if let targetDay, createdDay >= targetDay { startDay = cal.date(byAdding: .day, value: -1, to: targetDay) ?? createdDay }
        else { startDay = createdDay }
        let days = targetDay.map { cal.dateComponents([.day], from: todayDay, to: $0).day ?? 0 } ?? 0
        let ended = item.isEnded(now: now)
        let progress: Double
        if let targetInstant {
            if ended || days <= 0 { progress = 1 }
            else {
                let span = max(targetInstant.timeIntervalSince(item.reminder.createdAt), 1)
                progress = min(max(now.timeIntervalSince(item.reminder.createdAt) / span, 0), 1)
            }
        } else { progress = 0 }

        title = item.title
        icon = item.icon
        value = phrase.value
        unit = phrase.unit
        target = targetDay
        start = startDay
        today = todayDay
        self.days = days
        self.ended = ended
        isToday = targetDay != nil && phrase.unit.isEmpty
        self.progress = progress
        dateLine = lines.0
        yearLine = lines.1
        timeZone = item.reminder.timeZone
    }

    var totalDays: Int {
        guard let target else { return 0 }
        var cal = Calendar.current
        cal.timeZone = timeZone
        return max(cal.dateComponents([.day], from: start, to: target).day ?? 1, 1)
    }
}

// MARK: - Shared helpers

/// Sizes are laid out for a 270-wide card; `u` scales them to the real card.
private struct FaceScale {
    let u: CGFloat
    func v(_ x: CGFloat) -> CGFloat { x * u }
    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size * u, weight: weight) }
}

private struct Face<Content: View>: View {
    let background: Color
    @ViewBuilder let content: (FaceScale, CGSize) -> Content

    var body: some View {
        GeometryReader { geo in
            let s = FaceScale(u: min(geo.size.width / 270, geo.size.height / 470))
            ZStack(alignment: .topLeading) {
                background
                content(s, geo.size)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }
}

private struct FacePhoto: View {
    let image: UIImage
    var body: some View {
        Color.clear
            .overlay { Image(uiImage: image).resizable().scaledToFill() }
            .clipped()
    }
}

private extension View {
    /// Cuts `holes` clean through the view, so the page behind the card shows through.
    func punched(_ holes: @escaping (CGSize) -> [CGRect]) -> some View {
        mask {
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                ctx.blendMode = .clear
                for r in holes(size) { ctx.fill(Path(ellipseIn: r), with: .color(.black)) }
            }
        }
    }
}

private func circle(_ center: CGPoint, _ r: CGFloat) -> CGRect {
    CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
}

/// Width of `text` in ems (digits ≈ 0.6em, CJK ≈ 1em).
private func ems(_ text: String) -> CGFloat {
    text.unicodeScalars.reduce(0) { sum, c in
        if CharacterSet.decimalDigits.contains(c) { return sum + 0.6 }
        if c.value > 0x2E80 { return sum + 1.0 }
        if c == " " { return sum + 0.3 }
        return sum + 0.62
    }
}

private func dateText(_ date: Date, _ pattern: String, _ locale: Locale, _ tz: TimeZone) -> String {
    let f = DateFormatter()
    f.locale = locale
    f.timeZone = tz
    f.dateFormat = pattern
    return f.string(from: date)
}

private func weekday(_ date: Date, _ style: WeekdayStyle, _ locale: Locale, _ tz: TimeZone) -> String {
    var cal = Calendar.current
    cal.timeZone = tz
    cal.locale = locale
    let i = cal.component(.weekday, from: date) - 1
    switch style {
    case .full: return cal.weekdaySymbols[i]
    case .short: return cal.shortWeekdaySymbols[i]
    case .narrow: return cal.veryShortStandaloneWeekdaySymbols[i]
    }
}

private enum WeekdayStyle { case full, short, narrow }

private func remainingText(_ d: CountdownStyleData) -> String {
    if d.target == nil { return "—" }
    if d.isToday { return String(localized: "CountdownFace.today") }
    if d.days < 0 { return String(localized: "CountdownFace.daysAgo \(-d.days)") }
    if d.days == 0 { return [d.value, d.unit].filter { !$0.isEmpty }.joined(separator: " ") }
    return String(localized: "CountdownFace.daysLeft \(d.days)")
}

private func highlighted(_ text: String, _ title: String, _ color: Color) -> AttributedString {
    var a = AttributedString(text)
    if !title.isEmpty, let r = a.range(of: title) { a[r].foregroundColor = color }
    return a
}

/// The big number with its unit on the same baseline ("189 天后"), never wrapped apart. `maxWidth` is in
/// grid units; the number shrinks until both fit on one line.
private struct NumberWithUnit: View {
    let d: CountdownStyleData
    let s: FaceScale
    let color: Color
    let maxSize: CGFloat
    let maxWidth: CGFloat
    var unitColor: Color? = nil
    var unitRatio: CGFloat = 0.16
    var tight = false

    var body: some View {
        let numberEms = max(ems(d.value), 0.6) * (tight ? 0.94 : 1)
        let unitEms = d.unit.isEmpty ? 0 : ems(d.unit) * unitRatio + 0.06
        let size = min(maxSize, maxWidth / (numberEms + unitEms))
        HStack(alignment: .lastTextBaseline, spacing: s.v(size * 0.05)) {
            Text(d.value)
                .font(s.font(size, .heavy))
                .tracking(tight ? -s.v(size * 0.04) : 0)
                .foregroundStyle(color)
            if !d.unit.isEmpty {
                Text(d.unit)
                    .font(s.font(max(13, size * unitRatio), .bold))
                    .foregroundStyle(unitColor ?? color)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

// MARK: - Face switch

struct CountdownStyleFace: View {
    let style: CountdownPreviewStyle
    let data: CountdownStyleData
    let palette: CountdownStylePalette
    let photo: UIImage?

    var body: some View {
        switch style {
        case .cover: EmptyView()
        case .postcard: PostcardFace(d: data, p: palette, photo: photo)
        case .sentence: SentenceFace(d: data, p: palette, photo: photo)
        case .month: MonthFace(d: data, p: palette, photo: photo)
        case .vinyl: VinylFace(d: data, p: palette, photo: photo)
        case .grid: GridFace(d: data, p: palette, photo: photo)
        case .ticket: TicketFace(d: data, p: palette, photo: photo)
        case .cutout: CutoutFace(d: data, p: palette, photo: photo)
        case .progress: ProgressFace(d: data, p: palette, photo: photo)
        case .polaroid: PolaroidFace(d: data, p: palette, photo: photo)
        case .poster: PosterFace(d: data, p: palette, photo: photo)
        case .flip: FlipFace(d: data, p: palette, photo: photo)
        case .calendar: CalendarFace(d: data, p: palette, photo: photo)
        }
    }
}

// MARK: - Postcard: the back of a postcard, the photo is the stamp

private struct PostcardFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        Face(background: p.paper) { s, size in
            let message: String = {
                if d.target == nil { return d.title }
                if d.isToday || d.days == 0 { return String(localized: "CountdownFace.sentenceToday \(d.title)") }
                if d.days < 0 { return String(localized: "CountdownFace.sentencePast \(d.title) \(-d.days)") }
                return String(localized: "CountdownFace.postcardFuture \(d.title) \(d.days)")
            }()
            ZStack(alignment: .topLeading) {
                if let target = d.target {
                    let date = dateText(target, String(localized: "CountdownFace.fullDatePattern"), locale, d.timeZone)
                    Text(String(localized: "CountdownFace.postcardTo \(date)"))
                        .font(s.font(13))
                        .foregroundStyle(p.ink.opacity(0.55))
                        .padding(.leading, s.v(20)).padding(.top, s.v(24))
                }
                stamp(s)
                    .frame(maxWidth: .infinity, alignment: .topTrailing)
                    .padding(.top, s.v(20)).padding(.trailing, s.v(18))
                Text(highlighted(message, d.title, p.accent))
                    .font(s.font(23, .semibold))
                    .lineSpacing(s.v(8))
                    .foregroundStyle(p.ink)
                    .lineLimit(5)
                    .padding(.horizontal, s.v(20))
                    .padding(.top, s.v(40))
                    .frame(width: size.width, height: size.height, alignment: .leading)
                NumberWithUnit(d: d, s: s, color: p.ink, maxSize: 48, maxWidth: 230, unitRatio: 0.34)
                    .padding(.leading, s.v(20)).padding(.bottom, s.v(22))
                    .frame(width: size.width, height: size.height, alignment: .bottomLeading)
            }
        }
    }

    private func stamp(_ s: FaceScale) -> some View {
        ZStack {
            Color.white
            Group {
                if let photo { FacePhoto(image: photo) }
                else { p.accent.overlay { AppSymbol(d.icon).frame(width: s.v(34), height: s.v(34)).foregroundStyle(p.onAccent) } }
            }
            .padding(s.v(6))
        }
        .frame(width: s.v(74), height: s.v(92))
        .punched { size in
            var holes: [CGRect] = []
            let step = s.v(8), r = s.v(2.6)
            var x: CGFloat = 0
            while x <= size.width + 0.5 {
                holes.append(circle(CGPoint(x: x, y: 0), r)); holes.append(circle(CGPoint(x: x, y: size.height), r)); x += step
            }
            var y: CGFloat = 0
            while y <= size.height + 0.5 {
                holes.append(circle(CGPoint(x: 0, y: y), r)); holes.append(circle(CGPoint(x: size.width, y: y), r)); y += step
            }
            return holes
        }
        .rotationEffect(.degrees(3))
    }
}

// MARK: - Sentence: one quiet line, no big number

private struct SentenceFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?

    var body: some View {
        Face(background: p.deep) { s, size in
            let sentence: String = {
                if d.target == nil { return d.title }
                if d.isToday || d.days == 0 { return String(localized: "CountdownFace.sentenceToday \(d.title)") }
                if d.days < 0 { return String(localized: "CountdownFace.sentencePast \(d.title) \(-d.days)") }
                return String(localized: "CountdownFace.sentenceFuture \(d.title) \(d.days)")
            }()
            let fontSize: CGFloat = sentence.count <= 18 ? 30 : sentence.count <= 36 ? 26 : 22
            ZStack {
                if let photo {
                    FacePhoto(image: photo)
                    LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.72), location: 1)], startPoint: .top, endPoint: .bottom)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(highlighted(sentence, d.title, photo != nil ? p.highlightOnPhoto : p.highlight))
                        .font(s.font(fontSize, .semibold))
                        .lineSpacing(s.v(fontSize * 0.36))
                        .foregroundStyle(.white)
                        .lineLimit(8)
                    Text([d.dateLine, d.yearLine].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(s.font(13))
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(.top, s.v(16))
                }
                .padding(.horizontal, s.v(24)).padding(.vertical, s.v(28))
                .frame(width: size.width, height: size.height, alignment: photo != nil ? .bottomLeading : .leading)
            }
        }
    }
}

// MARK: - Month: the whole target month with the day circled by hand

private struct MonthFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        Face(background: p.paper) { s, size in
            VStack(spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    p.accent
                    if let photo {
                        FacePhoto(image: photo)
                        LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.55), location: 1)], startPoint: .top, endPoint: .bottom)
                    }
                    let ink = photo != nil ? Color.white : p.onAccent
                    VStack(alignment: .leading, spacing: 0) {
                        Text(d.title).font(s.font(19, .semibold)).foregroundStyle(ink).lineLimit(2)
                        NumberWithUnit(d: d, s: s, color: ink, maxSize: 64, maxWidth: 230, unitRatio: 0.28)
                    }
                    .padding(.horizontal, s.v(18)).padding(.vertical, s.v(16))
                }
                .frame(height: size.height * 0.44)
                .clipped()
                if let target = d.target { month(target, s) }
                Spacer(minLength: 0)
            }
        }
    }

    private func month(_ target: Date, _ s: FaceScale) -> some View {
        var cal = Calendar.current
        cal.timeZone = d.timeZone
        cal.locale = locale
        let first = cal.date(from: cal.dateComponents([.year, .month], from: target)) ?? target
        let firstWeekday = cal.firstWeekday // 1 = Sunday
        let lead = (cal.component(.weekday, from: first) - firstWeekday + 7) % 7
        let count = cal.range(of: .day, in: .month, for: target)?.count ?? 30
        let hitDay = cal.component(.day, from: target)
        let rows = Int(ceil(Double(lead + count) / 7))
        let narrow = cal.veryShortStandaloneWeekdaySymbols
        return VStack(alignment: .leading, spacing: 0) {
            Text(dateText(target, String(localized: "CountdownFace.yearMonthPattern"), locale, d.timeZone))
                .font(s.font(14, .semibold)).foregroundStyle(p.ink)
                .padding(.bottom, s.v(8))
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(narrow[(firstWeekday - 1 + i) % 7])
                        .font(s.font(11)).foregroundStyle(p.ink.opacity(0.45))
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, s.v(2))
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { col in
                        let day = row * 7 + col - lead + 1
                        let hit = day == hitDay
                        ZStack {
                            if hit {
                                // A hand-drawn ring: slightly oval, tilted, not quite centered.
                                Ellipse()
                                    .stroke(p.accent, lineWidth: s.v(2))
                                    .frame(width: s.v(30), height: s.v(25))
                                    .rotationEffect(.degrees(-8))
                                    .offset(x: s.v(0.6), y: -s.v(0.6))
                            }
                            if (1...count).contains(day) {
                                Text("\(day)")
                                    .font(s.font(12.5, hit ? .bold : .regular))
                                    .foregroundStyle(hit ? p.accent : p.ink)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: s.v(26))
                    }
                }
            }
        }
        .padding(.horizontal, s.v(16)).padding(.vertical, s.v(14))
    }
}

// MARK: - Vinyl: a slowly turning record, the photo is its label

private struct VinylFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?

    var body: some View {
        Face(background: p.deep) { s, size in
            VStack(spacing: 0) {
                record(s)
                Spacer(minLength: 0)
                Text(d.title).font(s.font(19, .semibold)).foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2)
                NumberWithUnit(d: d, s: s, color: .white, maxSize: 52, maxWidth: 230, unitRatio: 0.32)
                    .padding(.top, s.v(2))
                Text([d.dateLine, d.yearLine].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(s.font(12.5)).foregroundStyle(.white.opacity(0.55))
                    .padding(.top, s.v(4))
            }
            .padding(.horizontal, s.v(18)).padding(.vertical, s.v(26))
            .frame(width: size.width, height: size.height)
        }
    }

    private func record(_ s: FaceScale) -> some View {
        let side = s.v(206)
        return ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                let angle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 12) / 12 * 360
                ZStack {
                    Canvas { ctx, size in
                        let r = min(size.width, size.height) / 2
                        let c = CGPoint(x: size.width / 2, y: size.height / 2)
                        ctx.fill(Path(ellipseIn: circle(c, r)), with: .color(Color(argb: 0xFF151517)))
                        var g = r * 0.36
                        while g < r - 2 {
                            ctx.stroke(Path(ellipseIn: circle(c, g)), with: .color(.white.opacity(0.045)), lineWidth: 0.8)
                            g += s.v(3)
                        }
                    }
                    ZStack {
                        p.accent
                        if let photo { FacePhoto(image: photo) }
                        else {
                            Text(d.title).font(s.font(9, .bold)).foregroundStyle(p.onAccent)
                                .multilineTextAlignment(.center).lineLimit(2).padding(.horizontal, s.v(8))
                        }
                    }
                    .frame(width: side * 0.38, height: side * 0.38)
                    .clipShape(Circle())
                    Circle().fill(Color(argb: 0xFF111111)).frame(width: s.v(7), height: s.v(7))
                }
                .rotationEffect(.degrees(angle))
            }
            // Fixed sheen: the light stays put while the record turns underneath it.
            Circle().fill(AngularGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .white.opacity(0.07), location: 0.10), .init(color: .clear, location: 0.18),
                .init(color: .clear, location: 0.60), .init(color: .white.opacity(0.05), location: 0.66), .init(color: .clear, location: 0.72),
            ], center: .center, angle: .degrees(0)))
        }
        .frame(width: side, height: side)
    }
}

// MARK: - Grid: one dot per day (or week / month); with a photo the passed dots light it up

private struct GridFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?

    var body: some View {
        Face(background: p.night) { s, size in
            let total = d.totalDays
            let elapsed = d.target == nil ? 0 : total - min(max(d.days, 0), total)
            let (step, label, cols): (Int, String, Int) = {
                if total <= 120 { return (1, String(localized: "CountdownFace.cellDay"), total > 63 ? 10 : 7) }
                if total <= 7 * 156 { return (7, String(localized: "CountdownFace.cellWeek"), 13) }
                return (30, String(localized: "CountdownFace.cellMonth"), 12)
            }()
            let cells = min(max(Int(ceil(Double(total) / Double(step))), 0), 180)
            let lit = (d.ended || d.days <= 0) ? cells : min(elapsed / step, cells)
            let veil = photo != nil ? Color.black.opacity(0.66) : Color.clear
            ZStack {
                if let photo { FacePhoto(image: photo) }
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(d.title).font(s.font(19, .semibold)).foregroundStyle(.white).lineLimit(2)
                        if cells > 0 { Text(label).font(s.font(13)).foregroundStyle(.white.opacity(0.55)).padding(.top, s.v(3)) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, s.v(18)).padding(.top, s.v(22))
                    .background(veil)
                    // Dark veil with the passed cells cut out of it, so they show the photo underneath.
                    Canvas { ctx, area in
                        let padX = s.v(18), padY = s.v(20)
                        if photo != nil { ctx.fill(Path(CGRect(origin: .zero, size: area)), with: .color(.black.opacity(0.66))) }
                        guard cells > 0 else { return }
                        let w = area.width - padX * 2, h = area.height - padY * 2
                        let rows = Int(ceil(Double(cells) / Double(cols)))
                        let pitch = min(w / CGFloat(cols), h / CGFloat(rows))
                        let r = pitch * 0.36
                        for i in 0..<cells {
                            let c = CGPoint(x: padX + CGFloat(i % cols) * pitch + pitch / 2, y: padY + CGFloat(i / cols) * pitch + pitch / 2)
                            if i >= lit {
                                ctx.fill(Path(ellipseIn: circle(c, r)), with: .color(.white.opacity(0.12)))
                            } else if photo != nil {
                                var clear = ctx
                                clear.blendMode = .clear
                                clear.fill(Path(ellipseIn: circle(c, r)), with: .color(.black))
                                ctx.stroke(Path(ellipseIn: circle(c, r)), with: .color(.white.opacity(0.85)), lineWidth: 1.2)
                            } else {
                                ctx.fill(Path(ellipseIn: circle(c, r)), with: .color(p.accentOnDark))
                            }
                        }
                    }
                    NumberWithUnit(d: d, s: s, color: .white, maxSize: 46, maxWidth: 230, unitColor: .white.opacity(0.6), unitRatio: 0.32)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, s.v(18)).padding(.bottom, s.v(22))
                        .background(veil)
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }
}

// MARK: - Ticket: the card is the ticket, notches cut through

private struct TicketFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale
    private let perforationAt: CGFloat = 0.64

    var body: some View {
        Face(background: p.paper) { s, size in
            let route: String = {
                guard let target = d.target else { return "" }
                let pattern = String(localized: "CountdownFace.monthDayPattern")
                func label(_ date: Date) -> String { dateText(date, pattern, locale, d.timeZone) + " " + weekday(date, .short, locale, d.timeZone) }
                // Past countdowns run the other way: from the day itself to today.
                let (from, to) = d.days < 0 ? (target, d.today) : (d.today, target)
                return String(localized: "CountdownFace.ticketRoute \(label(from)) \(label(to))")
            }()
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .bottomLeading) {
                        p.accent
                        if let photo {
                            FacePhoto(image: photo)
                            LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0), .init(color: .clear, location: 0.45), .init(color: .black.opacity(0.55), location: 1)], startPoint: .top, endPoint: .bottom)
                        }
                        Text(d.title)
                            .font(s.font(22, .bold)).lineSpacing(s.v(5))
                            .foregroundStyle(photo != nil ? .white : p.onAccent)
                            .lineLimit(2)
                            .padding(s.v(16))
                    }
                    .frame(width: size.width, height: size.height * 0.34)
                    .clipped()
                    Text(route)
                        .font(s.font(16, .medium)).lineSpacing(s.v(7))
                        .foregroundStyle(p.ink)
                        .padding(.horizontal, s.v(16)).padding(.top, s.v(18))
                }
                Path { path in
                    let y = size.height * perforationAt
                    path.move(to: CGPoint(x: s.v(22), y: y))
                    path.addLine(to: CGPoint(x: size.width - s.v(22), y: y))
                }
                .stroke(p.perforation, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                NumberWithUnit(d: d, s: s, color: p.ink, maxSize: 58, maxWidth: 220, unitColor: p.inkSecondary, unitRatio: 0.26)
                    .frame(width: size.width, height: size.height * (1 - perforationAt))
                    .offset(y: size.height * perforationAt)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .punched { size in
            let r = 11 * max(size.width / 270, 0.8)
            let y = size.height * perforationAt
            return [circle(CGPoint(x: 0, y: y), r), circle(CGPoint(x: size.width, y: y), r)]
        }
    }
}

// MARK: - Cutout: the number cut out of the paper, the photo shows through it

private struct CutoutFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        Face(background: p.paper) { s, size in
            let unitEms = d.unit.isEmpty ? 0 : ems(d.unit) * 0.13 + 0.08
            let numberSize = min(160, 232 / (max(ems(d.value), 0.6) * 0.96 + unitEms))
            VStack(alignment: .leading, spacing: 0) {
                Text(d.title).font(s.font(20, .semibold)).foregroundStyle(p.ink).lineLimit(2)
                if let target = d.target {
                    Text(String(localized: "CountdownFace.dateWeekday \(d.dateLine) \(weekday(target, .short, locale, d.timeZone))"))
                        .font(s.font(13)).foregroundStyle(p.ink.opacity(0.55))
                        .padding(.top, s.v(4))
                }
                Spacer(minLength: 0)
                HStack(alignment: .lastTextBaseline, spacing: s.v(4)) {
                    let number = Text(d.value).font(s.font(numberSize, .black)).tracking(-s.v(numberSize * 0.05))
                    if let photo {
                        number.foregroundStyle(.clear)
                            .overlay {
                                // The photo only where the glyphs are.
                                FacePhoto(image: photo).mask { number }
                            }
                    } else {
                        number.foregroundStyle(p.accent)
                    }
                    if !d.unit.isEmpty {
                        Text(d.unit).font(s.font(max(16, numberSize * 0.13), .bold)).foregroundStyle(p.ink)
                    }
                }
                .lineLimit(1)
                .fixedSize()
            }
            .padding(.horizontal, s.v(20)).padding(.vertical, s.v(22))
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
    }
}

// MARK: - Progress: ring from creation to target; a photo sits inside the ring

private struct ProgressFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        Face(background: p.paper) { s, size in
            let total = d.totalDays
            let walked = max(total - min(max(d.days, 0), total), 0)
            let stroke = s.v(12)
            VStack(spacing: 0) {
                Text(d.title).font(s.font(19, .semibold)).foregroundStyle(p.ink).multilineTextAlignment(.center).lineLimit(2)
                Spacer(minLength: 0)
                ZStack {
                    if let photo {
                        FacePhoto(image: photo)
                            .overlay(Color.black.opacity(0.35))
                            .clipShape(Circle())
                            .padding(stroke + s.v(8))
                    }
                    Circle().stroke(p.track, lineWidth: stroke).padding(stroke / 2)
                    if d.progress > 0 {
                        Circle().trim(from: 0, to: d.progress)
                            .stroke(p.accent, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .padding(stroke / 2)
                    }
                    let center = photo != nil ? Color.white : p.ink
                    VStack(spacing: 0) {
                        Text(d.target == nil ? "—" : "\(Int(d.progress * 100))%").font(s.font(46, .bold)).foregroundStyle(center)
                        Text(String(localized: "CountdownFace.elapsed")).font(s.font(13)).foregroundStyle(center.opacity(0.7))
                    }
                }
                .frame(width: s.v(196), height: s.v(196))
                Spacer(minLength: 0)
                Group {
                    if let target = d.target {
                        let pattern = String(localized: "CountdownFace.monthDayPattern")
                        Text(String(localized: "CountdownFace.progressStory \(dateText(d.start, pattern, locale, d.timeZone)) \(dateText(target, pattern, locale, d.timeZone)) \(total) \(walked)"))
                    } else {
                        Text(remainingText(d))
                    }
                }
                .font(s.font(14)).lineSpacing(s.v(5))
                .foregroundStyle(p.inkSecondary).multilineTextAlignment(.center)
            }
            .padding(.horizontal, s.v(22)).padding(.vertical, s.v(26))
            .frame(width: size.width, height: size.height)
        }
    }
}

// MARK: - Polaroid: a real instant print — paper grain, lit edge, soft shadow, the photo set into the paper

private struct PolaroidFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        Face(background: p.polaroidPaper) { s, size in
            let ink = Color(argb: 0xFF2C2A26)
            ZStack(alignment: .top) {
                PaperGrain().blendMode(.multiply)
                // Paper edge: a lit top rim, a slightly darker bottom rim.
                VStack(spacing: 0) {
                    Color.white.opacity(0.9).frame(height: 1)
                    Spacer(minLength: 0)
                    Color.black.opacity(0.07).frame(height: 1)
                }
                VStack(spacing: 0) {
                    ZStack {
                        p.accent
                        if let photo { FacePhoto(image: photo) }
                        else {
                            RadialGradient(colors: [.white.opacity(0.22), .clear], center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: s.v(170))
                            AppSymbol(d.icon).frame(width: s.v(96), height: s.v(96)).foregroundStyle(p.onAccent)
                        }
                        PrintInset(s: s)
                    }
                    .frame(height: (size.height - s.v(18)) * 0.64)
                    .clipShape(RoundedRectangle(cornerRadius: s.v(2)))
                    VStack(spacing: 0) {
                        Text(d.title).font(s.font(19, .medium)).foregroundStyle(ink).lineLimit(1)
                        NumberWithUnit(d: d, s: s, color: ink, maxSize: 50, maxWidth: 220, unitRatio: 0.34)
                        if let target = d.target {
                            Text(String(localized: "CountdownFace.dateWeekday \(d.dateLine) \(weekday(target, .short, locale, d.timeZone))"))
                                .font(s.font(13)).foregroundStyle(ink.opacity(0.45))
                                .padding(.top, s.v(4))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.bottom, s.v(4))
                }
                .padding(.horizontal, s.v(18)).padding(.top, s.v(18))
            }
            .frame(width: size.width, height: size.height)
        }
    }
}

/// The photo sits a touch below the paper: inner shadow heaviest at the top, light at the sides,
/// and a hairline of light along the bottom edge.
private struct PrintInset: View {
    let s: FaceScale
    var body: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.30), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: s.v(6)).frame(maxHeight: .infinity, alignment: .top)
            LinearGradient(colors: [.black.opacity(0.13), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: s.v(3.5)).frame(maxWidth: .infinity, alignment: .leading)
            LinearGradient(colors: [.clear, .black.opacity(0.13)], startPoint: .leading, endPoint: .trailing)
                .frame(width: s.v(3.5)).frame(maxWidth: .infinity, alignment: .trailing)
            Color.white.opacity(0.55).frame(height: 1).frame(maxHeight: .infinity, alignment: .bottom)
        }
        .allowsHitTesting(false)
    }
}

/// Warm paper grain with faint horizontal fibres, made once and tiled across the print.
private struct PaperGrain: View {
    private static let tile: UIImage = {
        let w = 128, h = 128
        var rng = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            // Fibres: a slow random walk along each row, so neighbouring pixels share a tone.
            var fibre = Double.random(in: 0...1, using: &rng)
            for x in 0..<w {
                fibre = fibre * 0.92 + Double.random(in: 0...1, using: &rng) * 0.08
                let dark = fibre * 0.55 + Double.random(in: 0...1, using: &rng) * 0.45
                let a = min(max(dark * dark * 46 / 255, 0), 1)
                let i = (y * w + x) * 4
                // Premultiplied RGBA of #8C806B.
                bytes[i] = UInt8(0x8C * a); bytes[i + 1] = UInt8(0x80 * a); bytes[i + 2] = UInt8(0x6B * a); bytes[i + 3] = UInt8(a * 255)
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return UIImage(cgImage: image, scale: 2, orientation: .up)
    }()

    var body: some View {
        Image(uiImage: Self.tile).resizable(resizingMode: .tile)
    }
}

// MARK: - Poster: flat color, big type; a photo takes the top half

private struct PosterFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        Face(background: p.poster) { s, size in
            VStack(spacing: 0) {
                if let photo { FacePhoto(image: photo).frame(height: size.height * 0.46) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(d.title).font(s.font(28, .bold)).lineSpacing(s.v(5)).foregroundStyle(p.onPoster)
                        .lineLimit(photo != nil ? 2 : 3)
                    if let target = d.target {
                        Text(String(localized: "CountdownFace.dateWeekday \(d.dateLine) \(weekday(target, .short, locale, d.timeZone))"))
                            .font(s.font(14)).foregroundStyle(p.onPoster.opacity(0.75))
                            .padding(.top, s.v(6))
                    }
                    Spacer(minLength: 0)
                    NumberWithUnit(d: d, s: s, color: p.onPoster, maxSize: photo != nil ? 110 : 160, maxWidth: 230, unitRatio: 0.13, tight: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, s.v(20)).padding(.vertical, s.v(22))
            }
            .frame(width: size.width, height: size.height)
        }
    }
}

// MARK: - Flip: split-flap board

private struct FlipFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?

    var body: some View {
        Face(background: p.night) { s, size in
            let chars = Array(d.value.prefix(6))
            let tileW: CGFloat = chars.count <= 3 ? 58 : chars.count == 4 ? 48 : 38
            let tileH = tileW * 1.5
            let tileColor = photo != nil ? Color(argb: 0xFF1C1C1E).opacity(0.82) : p.nightTile
            ZStack {
                if let photo { FacePhoto(image: photo); Color.black.opacity(0.5) }
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Text(d.title).font(s.font(18, .semibold)).foregroundStyle(Color(argb: 0xFFEBEBF0))
                        .multilineTextAlignment(.center).lineLimit(2)
                    Circle().fill(p.accentOnDark).frame(width: s.v(6), height: s.v(6))
                        .padding(.top, s.v(12)).padding(.bottom, s.v(28))
                    HStack(alignment: .bottom, spacing: s.v(6)) {
                        ForEach(Array(chars.enumerated()), id: \.offset) { i, ch in
                            ZStack {
                                tileColor
                                Color.black.opacity(0.16).frame(height: s.v(tileH) / 2).frame(maxHeight: .infinity, alignment: .bottom)
                                Text(String(ch))
                                    .font(s.font(tileW * (ch.unicodeScalars.first.map { $0.value > 0x2E80 } == true ? 0.78 : 1.08), .bold))
                                    .foregroundStyle(Color(argb: 0xFFF2F2F7))
                                    .id(ch)
                                    .transition(.push(from: .top))
                                // The split between the two flaps.
                                Color.black.opacity(0.55).frame(height: 1.5)
                            }
                            .frame(width: s.v(tileW), height: s.v(tileH))
                            .clipShape(RoundedRectangle(cornerRadius: s.v(8)))
                            .animation(.easeOut(duration: 0.26).delay(Double(i) * 0.06), value: ch)
                        }
                        if !d.unit.isEmpty {
                            Text(d.unit).font(s.font(16, .semibold)).foregroundStyle(Color(argb: 0xFFD1D1D6))
                                .lineLimit(1).fixedSize()
                                .padding(.leading, s.v(4)).padding(.bottom, s.v(4))
                        }
                    }
                    Spacer(minLength: 0)
                    Text([d.dateLine, d.yearLine].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(s.font(13)).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center)
                        .padding(.bottom, s.v(24))
                }
                .padding(.horizontal, s.v(14))
            }
            .frame(width: size.width, height: size.height)
        }
    }
}

// MARK: - Calendar: the card is a tear-off sheet, binder holes punched through

private struct CalendarFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        Face(background: p.paper) { s, size in
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    p.accent
                    if let photo {
                        FacePhoto(image: photo)
                        LinearGradient(stops: [.init(color: .clear, location: 0.4), .init(color: .black.opacity(0.45), location: 1)], startPoint: .top, endPoint: .bottom)
                    }
                    let headInk = photo != nil ? Color.white : p.onAccent
                    HStack {
                        Text(d.target.map { dateText($0, String(localized: "CountdownFace.yearPattern"), locale, d.timeZone) } ?? "")
                        Spacer()
                        Text(d.target.map { dateText($0, String(localized: "CountdownFace.monthPattern"), locale, d.timeZone) } ?? "")
                    }
                    .font(s.font(15, .semibold)).foregroundStyle(headInk)
                    .padding(.horizontal, s.v(18)).padding(.vertical, s.v(14))
                }
                .frame(height: size.height * 0.3)
                .clipped()
                Spacer(minLength: 0).frame(maxHeight: .infinity).layoutPriority(-1)
                Text(d.target.map { "\(Calendar.current.dateComponents(in: d.timeZone, from: $0).day ?? 0)" } ?? "—")
                    .font(s.font(124, .bold)).foregroundStyle(p.ink)
                Text(d.target.map { weekday($0, .full, locale, d.timeZone) } ?? "")
                    .font(s.font(16)).foregroundStyle(p.inkSecondary)
                    .padding(.top, s.v(2))
                Spacer(minLength: 0)
                Text(d.title).font(s.font(17, .semibold)).foregroundStyle(p.ink)
                    .multilineTextAlignment(.center).lineLimit(2).padding(.horizontal, s.v(18))
                Text(remainingText(d)).font(s.font(14)).foregroundStyle(p.inkSecondary)
                    .padding(.top, s.v(4)).padding(.bottom, s.v(26))
            }
            .frame(width: size.width, height: size.height)
        }
        .punched { size in
            let k = max(size.width / 270, 0.8)
            let r = 5 * k, y = 16 * k
            return [circle(CGPoint(x: size.width / 2 - 44 * k, y: y), r), circle(CGPoint(x: size.width / 2 + 44 * k, y: y), r)]
        }
    }
}

// MARK: - Pager controls

/// Under the card: ‹  • • • • •  ›  — tap a dot to jump, the chevrons step one face.
/// Page dots under the card, after Juan Di Nella's "Worm dots" (microinteractions.dev, MIT): a white worm over the
/// dots stretches from dot to dot; tap a dot to travel there, or press and drag along the dots to scrub, then let go
/// to settle on the nearest one. Same behavior as Android and the web.
struct CountdownPreviewPagerControls: View {
    let count: Int
    let current: Int
    let select: (Int) -> Void

    private let gap: CGFloat = 24
    private let reach: CGFloat = 12
    /// Where the finger is while scrubbing, in pages; nil otherwise.
    @State private var scrub: CGFloat?
    @State private var settled: CGFloat = 0

    var body: some View {
        ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { i in
                    Circle()
                        .fill(Color.white.opacity(0.38))
                        .frame(width: 6, height: 6)
                        .frame(width: gap, height: 44)
                        .accessibilityElement()
                        .accessibilityLabel(Text(verbatim: "\(i + 1) / \(count)"))
                        .accessibilityAddTraits(i == current ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { select(i) }
                }
            }
            WormShape(position: scrub ?? settled, gap: gap, last: CGFloat(max(count - 1, 0)))
                .fill(Color.white.opacity(0.95))
                .frame(width: gap * CGFloat(count), height: 44)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, reach)
        .frame(height: 44)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    // Past a 10pt slop it is a scrub: the worm follows the finger and the pages follow the nearest dot.
                    guard abs(value.translation.width) >= 10 || scrub != nil else { return }
                    let p = position(at: value.location.x)
                    scrub = p
                    let nearest = Int(p.rounded())
                    if nearest != current { select(nearest) }
                }
                .onEnded { value in
                    // A tap travels to the dot it went down on; a scrub settles on the dot it let go near.
                    let target = Int((scrub ?? position(at: value.startLocation.x)).rounded())
                    let distance = abs(CGFloat(target) - (scrub ?? settled))
                    withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: scrub != nil ? 0.18 : 0.28 + 0.02 * max(distance - 1, 0))) {
                        scrub = nil
                        settled = CGFloat(target)
                    }
                    if target != current { select(target) }
                }
        )
        .onAppear { settled = CGFloat(current) }
        .onChange(of: current) { _, page in
            guard scrub == nil, CGFloat(page) != settled else { return }
            let distance = abs(CGFloat(page) - settled)
            withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.28 + 0.02 * max(distance - 1, 0))) {
                settled = CGFloat(page)
            }
        }
    }

    /// Finger x (in the padded strip) to a position in pages, measured from the first dot.
    private func position(at x: CGFloat) -> CGFloat {
        min(max((x - reach - gap / 2) / gap, 0), CGFloat(max(count - 1, 0)))
    }
}

/// The worm: a 6pt pill whose leading edge reaches the next dot in the first half of a move and whose trailing edge
/// follows in the second half, so halfway it spans both dots. Animatable, so it stretches through every frame.
private struct WormShape: Shape {
    var position: CGFloat
    let gap: CGFloat
    let last: CGFloat

    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    func path(in rect: CGRect) -> Path {
        func smooth(_ t: CGFloat) -> CGFloat { t * t * (3 - 2 * t) }
        func clamp(_ v: CGFloat) -> CGFloat { min(max(v, 0), 1) }
        let p = min(max(position, 0), last)
        let i = min(floor(p), last)
        let f = p - i
        let lead = smooth(clamp(f / 0.5))
        let trail = smooth(clamp((f - 0.5) / 0.5))
        let pill: CGFloat = 12, dot: CGFloat = 6
        let left = i * gap + gap / 2 - pill / 2 + gap * trail
        let right = i * gap + gap / 2 + pill / 2 + gap * lead
        return Path(roundedRect: CGRect(x: left, y: rect.midY - dot / 2, width: right - left, height: dot), cornerRadius: dot / 2)
    }
}
