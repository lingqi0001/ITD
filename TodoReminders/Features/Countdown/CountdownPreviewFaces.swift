import SwiftUI
import UIKit

// Faces of the countdown preview card, same order, layout, colors and materials as Android CountdownPreviewStyles.kt.
// Every face is laid out on a 270 × 470 grid scaled to the real card, and draws on the shared material system
// (CountdownFaceMaterial.swift): one OKLCH palette engine, one set of textures, one global texture weight.

enum CountdownPreviewStyle: String, CaseIterable, Identifiable {
    /// `editorial` is the magazine poster (EditorialPosterView), always the last page.
    case cover, postcard, sentence, month, vinyl, polaroid, grid, ticket, cutout, progress, poster, flip, calendar, editorial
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

/// Every color a face needs, derived from the countdown's one color through the shared OKLCH material engine
/// (FaceMaterialEngine / VinylMaterialEngine), so every face and the journal use one color logic (Android
/// CountdownStylePalette).
struct CountdownStylePalette {
    let base: FaceRGB
    /// Strong mark that reads on the light paper faces (contrast-checked against the letter paper).
    let accent: Color
    let onAccent: Color
    /// Mark that reads on the dark faces.
    let accentOnDark: Color
    let paper: Color
    let ink: Color
    let inkSecondary: Color
    let track: Color
    let perforation: Color
    let night: Color
    let nightTile: FaceRGB
    /// The poster face uses the vinyl palette: the color itself, with its depth.
    let poster: Color
    let onPoster: Color
    let deep: Color
    let highlight: Color
    let polaroidPaper: Color
    let highlightOnPhoto: Color

    init(argb: UInt32) {
        let base = FaceRGB(argb: argb)
        self.base = base
        let letterP = FaceMaterialEngine.material(.letterPaper, base).palette
        let nightP = FaceMaterialEngine.material(.night, base).palette
        let deepP = FaceMaterialEngine.material(.deep, base).palette
        let vinylP = FaceMaterialEngine.material(.vinyl, base).palette
        let photoP = FaceMaterialEngine.material(.photoPaper, base).palette
        accent = letterP.accent.color
        onAccent = letterP.accent.luminance > 0.42 ? FaceRGB(argb: 0xFF111114).color : .white
        accentOnDark = nightP.accent.color
        paper = letterP.paper.color
        ink = letterP.primaryText.color
        inkSecondary = letterP.secondaryText.color
        track = letterP.edge.color
        perforation = letterP.dash.color
        night = nightP.paper.color
        nightTile = VinylMaterialEngine.deriveColor(nightP.paper, 0.09, 1)
        poster = vinylP.paper.color
        onPoster = vinylP.primaryText.color
        deep = deepP.paper.color
        highlight = deepP.accent.color
        polaroidPaper = photoP.paper.color
        highlightOnPhoto = FaceMaterialEngine.extrapolate(nightP.accent, .white, 0.25).color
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
    /// Start of the span the faces measure: the event day once it is past, otherwise creation (never after today).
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
        let days = targetDay.map { cal.dateComponents([.day], from: todayDay, to: $0).day ?? 0 } ?? 0
        // Past: the span runs from the event day to today. Future: from creation (clamped to today) to the event.
        let startDay: Date
        if let targetDay {
            startDay = days < 0 ? targetDay : min(createdDay, todayDay)
        } else {
            startDay = todayDay
        }
        let ended = item.isEnded(now: now)
        let progress: Double
        if let targetInstant {
            if ended || days <= 0 { progress = 1 }
            else {
                let from = min(item.reminder.createdAt, now)
                let span = max(targetInstant.timeIntervalSince(from), 1)
                progress = min(max(now.timeIntervalSince(from) / span, 0), 1)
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

    /// A past event: show "N days ago" style counts.
    var isPast: Bool { target != nil && days < 0 && !isToday }

    /// Days from `start` to the end of the span (today once past, otherwise the target), at least 1.
    var totalDays: Int {
        guard let target else { return 0 }
        var cal = Calendar.current
        cal.timeZone = timeZone
        let end = isPast ? today : target
        return max(cal.dateComponents([.day], from: start, to: end).day ?? 1, 1)
    }

    var dateLines: String { [dateLine, yearLine].filter { !$0.isEmpty }.joined(separator: " · ") }
}

// MARK: - Shared helpers

/// Sizes are laid out for a 270-wide card; `u` scales them to the real card. `w` is the global texture weight.
private struct FaceScale {
    let u: CGFloat
    let w: CGFloat
    func v(_ x: CGFloat) -> CGFloat { x * u }
    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size * u, weight: weight) }
    /// A material alpha scaled by the texture weight, clamped to 0...1.
    func a(_ x: Double) -> Double { min(max(x * Double(w), 0), 1) }
}

/// A face: the shared lit + textured material surface, then the face's own content.
private struct Face<Content: View>: View {
    let material: FaceMaterial
    @ViewBuilder let content: (FaceScale, CGSize) -> Content

    var body: some View {
        let weight = faceTextureWeight
        GeometryReader { geo in
            let s = FaceScale(u: min(geo.size.width / 270, geo.size.height / 470), w: weight)
            ZStack(alignment: .topLeading) {
                FaceMaterialSurface(material: material)
                content(s, geo.size)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }
}

/// A block of the theme color itself (vinyl preset: thick, lit, textured), for headers and photo-less stamps.
private struct AccentBlock: View {
    let base: FaceRGB
    var body: some View { FaceMaterialSurface(material: FaceMaterialEngine.material(.vinyl, base)) }
    static func ink(_ base: FaceRGB) -> Color { FaceMaterialEngine.material(.vinyl, base).palette.primaryText.color }
}

private struct FacePhoto: View {
    let image: UIImage
    var body: some View {
        Color.clear
            .overlay { Image(uiImage: image).resizable().scaledToFill() }
            .clipped()
    }
}

private struct StampShape: Shape {
    func path(in rect: CGRect) -> Path {
        FaceDraw.perforatedStampPath(rect.width, rect.height).offsetBy(dx: rect.minX, dy: rect.minY)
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

    /// Double (ambient + contact) shadow of an object on the face, in the material's shadow tint.
    func objectShadow<S: Shape>(_ m: FaceMaterial, _ s: FaceScale, shape: S, strength: Double = 1) -> some View {
        background {
            GeometryReader { geo in
                let k = min(geo.size.width, geo.size.height)
                let tint = m.palette.shadow
                ZStack {
                    shape.fill(tint.opacity(m.params.ambientShadow * Double(s.w) * strength))
                        .offset(x: k * 0.018, y: k * 0.035).blur(radius: k * 0.038)
                    shape.fill(tint.opacity(m.params.contactShadow * Double(s.w) * strength))
                        .offset(x: k * 0.008, y: k * 0.012).blur(radius: k * 0.009)
                }
            }
            .allowsHitTesting(false)
        }
    }

    /// Photo edge depth: soft inner shadow so the photo sits in the paper rather than on top of it.
    func photoInset(_ s: FaceScale, alpha: Double = 0.12, depth: CGFloat = 3) -> some View {
        overlay {
            Canvas { ctx, size in FaceDraw.rectInnerShadow(ctx, size, alpha: alpha * Double(s.w), depth: s.v(depth)) }
                .allowsHitTesting(false)
        }
    }

    /// Vinyl-style text shadow: at most a 0.5–1pt soft shadow.
    func subtleTextShadow(_ isLightText: Bool, _ s: FaceScale) -> some View {
        shadow(color: isLightText ? .black.opacity(0.16) : .white.opacity(0.16),
               radius: s.v(isLightText ? 1.1 : 0.9) / 2, x: 0, y: s.v(isLightText ? 0.65 : 0.5))
    }
}

private func circle(_ center: CGPoint, _ r: CGFloat) -> CGRect {
    CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
}

private func arc(_ center: CGPoint, _ r: CGFloat, _ start: Double, _ sweep: Double) -> Path {
    var p = Path()
    p.addArc(center: center, radius: r, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
    return p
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

private func languageCode(_ locale: Locale) -> String? { locale.language.languageCode?.identifier }

/// "Jun 3 Tue": the date line with the short weekday.
private func dateWithWeekday(_ d: CountdownStyleData, _ locale: Locale) -> String {
    guard let target = d.target else { return "" }
    return String(localized: "CountdownFace.dateWeekday \(d.dateLine) \(weekday(target, .short, locale, d.timeZone))")
}

/// The unit next to the number: past counts always read "N days ago", never a bare "N days".
private func faceUnit(_ d: CountdownStyleData) -> String {
    guard d.isPast, !d.unit.isEmpty else { return d.unit }
    return String(localized: "CountdownFace.unitAgo \(-d.days)")
}

/// "1 day ago" / "21 days" / "Today" as one line of text.
private func countText(_ d: CountdownStyleData, _ locale: Locale) -> String {
    let unit = faceUnit(d)
    if unit.isEmpty { return d.value }
    let tight = ["ja", "ko"].contains(languageCode(locale) ?? "")
    return d.value + (tight ? "" : " ") + unit
}

/// The headline that leads into the count, without the count itself ("First met was" / "Exam is in"), so the
/// number is never glued after "was" and never shown twice. Nil on the day itself.
private func leadText(_ d: CountdownStyleData, _ locale: Locale) -> String? {
    if d.target == nil || d.isToday || (d.days == 0 && d.unit.isEmpty) { return nil }
    let marker = "\u{0002}"
    let pattern = d.isPast ? String(localized: "CountdownFace.leadPast \(marker)") : String(localized: "CountdownFace.leadFuture \(marker)")
    if languageCode(locale) == "zh" { return padZhTitleBoundaries(pattern, marker: marker, title: d.title) }
    return pattern.replacingOccurrences(of: marker, with: d.title)
}

private func remainingText(_ d: CountdownStyleData, _ locale: Locale) -> String {
    if d.target == nil { return "—" }
    if d.isToday { return String(localized: "CountdownFace.today") }
    if d.days < 0 { return String(localized: "CountdownFace.daysAgo \(-d.days)") }
    if d.days == 0 { return countText(d, locale) }
    return String(localized: "CountdownFace.daysLeft \(d.days)")
}

private func highlighted(_ text: String, _ title: String, _ color: Color) -> AttributedString {
    var a = AttributedString(text)
    if !title.isEmpty, let r = a.range(of: title) { a[r].foregroundColor = color }
    return a
}

private func isAsciiWordOrDigit(_ c: Character?) -> Bool {
    guard let scalar = c?.unicodeScalars.first, c?.unicodeScalars.count == 1 else { return false }
    return (0x30...0x39).contains(scalar.value) || (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value)
}

private func isCjkIdeograph(_ c: Character?) -> Bool {
    guard let scalar = c?.unicodeScalars.first else { return false }
    return (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
}

func needsZhBoundarySpace(_ left: Character?, _ right: Character?) -> Bool {
    (isCjkIdeograph(left) && isAsciiWordOrDigit(right)) || (isAsciiWordOrDigit(left) && isCjkIdeograph(right))
}

private func padZhTitleBoundaries(_ pattern: String, marker: String, title: String) -> String {
    guard let range = pattern.range(of: marker), !title.isEmpty else {
        return pattern.replacingOccurrences(of: marker, with: title)
    }
    let before = range.lowerBound > pattern.startIndex ? pattern[pattern.index(before: range.lowerBound)] : nil
    let after = range.upperBound < pattern.endIndex ? pattern[range.upperBound] : nil
    let lead = needsZhBoundarySpace(before, title.first) ? " " : ""
    let trail = needsZhBoundarySpace(title.last, after) ? " " : ""
    return String(pattern[..<range.lowerBound]) + lead + title + trail + String(pattern[range.upperBound...])
}

private func countdownSentence(_ d: CountdownStyleData, locale: Locale) -> String {
    if d.target == nil { return d.title }
    let marker = "\u{0002}"
    let langId = languageCode(locale)
    let pattern: String
    if d.isToday || d.days == 0 {
        pattern = String(localized: "CountdownFace.sentenceToday \(marker)")
    } else if d.days < 0 {
        pattern = String(localized: "CountdownFace.sentencePast \(marker) \(-d.days)")
    } else if (langId == "zh" || langId == "ja" || langId == "ko") && d.days == 1 {
        pattern = String(localized: "CountdownFace.sentenceTomorrow \(marker)")
    } else if (langId == "zh" || langId == "ja" || langId == "ko") && d.days == 2 {
        pattern = String(localized: "CountdownFace.sentenceDayAfter \(marker)")
    } else {
        pattern = String(localized: "CountdownFace.sentenceFuture \(marker) \(d.days)")
    }
    if langId == "zh" {
        return padZhTitleBoundaries(pattern, marker: marker, title: d.title)
    }
    return pattern.replacingOccurrences(of: marker, with: d.title)
}

/// The big number with its unit on the same baseline ("189 days", "1 day ago"), never wrapped apart. `maxWidth`
/// is in grid units; the number shrinks until both fit on one line.
private struct NumberWithUnit: View {
    let d: CountdownStyleData
    let s: FaceScale
    let color: Color
    let maxSize: CGFloat
    let maxWidth: CGFloat
    var unitColor: Color? = nil
    var unitRatio: CGFloat = 0.16
    var tight = false
    /// Vinyl / poster text shadow: whether the text is light (nil = no shadow).
    var shadowLightText: Bool? = nil

    var body: some View {
        let unit = faceUnit(d)
        let numberEms = max(ems(d.value), 0.6) * (tight ? 0.94 : 1)
        let unitEms = unit.isEmpty ? 0 : ems(unit) * unitRatio + 0.06
        let size = min(maxSize, maxWidth / (numberEms + unitEms))
        let row = HStack(alignment: .lastTextBaseline, spacing: s.v(size * 0.05)) {
            Text(d.value)
                .font(s.font(size, .heavy))
                .tracking(tight ? -s.v(size * 0.04) : 0)
                .foregroundStyle(color)
            if !unit.isEmpty {
                Text(unit)
                    .font(s.font(max(13, size * unitRatio), .bold))
                    .foregroundStyle(unitColor ?? color)
            }
        }
        .lineLimit(1)
        .fixedSize()
        if let shadowLightText { row.subtleTextShadow(shadowLightText, s) } else { row }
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
        case .cover, .editorial: EmptyView()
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

// MARK: - Postcard: letter paper, the photo is a perforated stamp

private struct PostcardFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        let m = FaceMaterialEngine.material(.letterPaper, p.base)
        let pal = m.palette
        Face(material: m) { s, size in
            // Headline leads into the count ("First met was"); the count itself only lives lower-left ("1 day ago").
            let message = leadText(d, locale) ?? d.title
            ZStack(alignment: .topLeading) {
                if let target = d.target {
                    let date = dateText(target, String(localized: "CountdownFace.fullDatePattern"), locale, d.timeZone)
                    Text(String(localized: "CountdownFace.postcardTo \(date)"))
                        .font(s.font(13))
                        .foregroundStyle(pal.secondaryText.color)
                        .padding(.leading, s.v(20)).padding(.top, s.v(24))
                }
                stamp(m, s)
                    .padding(.top, s.v(20)).padding(.trailing, s.v(18))
                    .frame(width: size.width, alignment: .topTrailing)
                Text(highlighted(message, d.title, pal.accent.color))
                    .font(s.font(25, .semibold))
                    .lineSpacing(s.v(10))
                    .foregroundStyle(pal.primaryText.color)
                    .lineLimit(4)
                    .padding(.horizontal, s.v(20))
                    .padding(.top, s.v(30))
                    .frame(width: size.width, height: size.height, alignment: .leading)
                NumberWithUnit(d: d, s: s, color: pal.primaryText.color, maxSize: 48, maxWidth: 230,
                               unitColor: pal.secondaryText.color, unitRatio: 0.34)
                    .padding(.leading, s.v(20)).padding(.bottom, s.v(22))
                    .frame(width: size.width, height: size.height, alignment: .bottomLeading)
            }
        }
    }

    private func stamp(_ m: FaceMaterial, _ s: FaceScale) -> some View {
        let stampW: CGFloat = 74, stampH: CGFloat = 92
        let pal = m.palette
        return ZStack {
            // Stamp paper: perforations are real holes in the outline, textured like the card but weaker.
            Canvas { ctx, size in
                let outline = FaceDraw.perforatedStampPath(size.width, size.height)
                var c = ctx
                c.clip(to: outline)
                c.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                    Gradient(colors: [.white, pal.stamp.color]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                FaceDraw.texture(c, m.params, s.w, scale: 0.6, rect: CGRect(origin: .zero, size: size))
            }
            ZStack {
                if let photo { FacePhoto(image: photo) }
                else {
                    AccentBlock(base: p.base)
                    AppSymbol(d.icon, size: s.v(30) / 1.15).foregroundStyle(AccentBlock.ink(p.base))
                }
                // Very light inner shadow between the picture and the white border.
                Canvas { ctx, size in
                    let a = s.a(0.12)
                    ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: s.v(1.4))), with: .linearGradient(
                        Gradient(colors: [.black.opacity(a), .clear]), startPoint: .zero, endPoint: CGPoint(x: 0, y: s.v(1.4))))
                    ctx.fill(Path(CGRect(x: 0, y: 0, width: s.v(0.6), height: size.height)), with: .color(.black.opacity(a * 0.6)))
                    ctx.fill(Path(CGRect(x: size.width - s.v(0.6), y: 0, width: s.v(0.6), height: size.height)), with: .color(.black.opacity(a * 0.6)))
                }
            }
            .clipped()
            .padding(s.v(stampW * 0.065 + stampW * 0.024))
        }
        .frame(width: s.v(stampW), height: s.v(stampH))
        // Double shadow following the perforated outline (palette.shadow, not black).
        .objectShadow(m, s, shape: StampShape())
        .rotationEffect(.degrees(3))
    }
}

// MARK: - Sentence: one quiet sentence on deep tinted paper, the count on its own line

private struct SentenceFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        let m = FaceMaterialEngine.material(.deep, p.base)
        Face(material: m) { s, size in
            let lead = leadText(d, locale)
            let sentence = lead.map { $0 + "\n" + countText(d, locale) } ?? countdownSentence(d, locale: locale)
            let fontSize: CGFloat = sentence.count <= 18 ? 30 : sentence.count <= 36 ? 26 : 22
            let highlight = photo != nil ? p.highlightOnPhoto : m.palette.accent.color
            let ink = photo != nil ? Color.white : m.palette.primaryText.color
            let sub = photo != nil ? Color.white.opacity(0.65) : m.palette.secondaryText.color
            ZStack {
                if let photo {
                    FacePhoto(image: photo)
                    LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.72), location: 1)], startPoint: .top, endPoint: .bottom)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(highlighted(sentence, d.title, highlight))
                        .font(s.font(fontSize, .semibold))
                        .lineSpacing(s.v(fontSize * 0.36))
                        .foregroundStyle(ink)
                        .lineLimit(8)
                    Text(d.dateLines)
                        .font(s.font(13))
                        .foregroundStyle(sub)
                        .padding(.top, s.v(16))
                }
                .padding(.horizontal, s.v(24)).padding(.vertical, s.v(28))
                .frame(width: size.width, height: size.height, alignment: photo != nil ? .bottomLeading : .leading)
            }
        }
    }
}

// MARK: - Month: the whole target month filling the page, the day circled by hand

private struct MonthFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        let m = FaceMaterialEngine.material(.letterPaper, p.base)
        Face(material: m) { s, size in
            VStack(spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    if let photo {
                        FacePhoto(image: photo).photoInset(s)
                        LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.55), location: 1)], startPoint: .top, endPoint: .bottom)
                    } else {
                        AccentBlock(base: p.base)
                    }
                    let ink = photo != nil ? Color.white : AccentBlock.ink(p.base)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(d.title).font(s.font(19, .semibold)).foregroundStyle(ink).lineLimit(2)
                        NumberWithUnit(d: d, s: s, color: ink, maxSize: 64, maxWidth: 230, unitRatio: 0.28)
                    }
                    .padding(.horizontal, s.v(18)).padding(.vertical, s.v(16))
                }
                .frame(width: size.width, height: size.height * 0.40)
                .clipped()
                if let target = d.target {
                    month(target, m.palette, s)
                        .frame(maxHeight: .infinity)
                } else {
                    Spacer(minLength: 0)
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }

    private func month(_ target: Date, _ pal: FacePalette, _ s: FaceScale) -> some View {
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
                .font(s.font(14, .semibold)).foregroundStyle(pal.primaryText.color)
                .padding(.bottom, s.v(8))
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(narrow[(firstWeekday - 1 + i) % 7])
                        .font(s.font(11)).foregroundStyle(pal.secondaryText.color)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, s.v(2))
            // Rows share the remaining height, so the grid fills the page down to the bottom margin.
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { col in
                        let day = row * 7 + col - lead + 1
                        dayCell(day, hit: day == hitDay, count: count, pal, s)
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(.horizontal, s.v(16)).padding(.top, s.v(14)).padding(.bottom, s.v(18))
    }

    private func dayCell(_ day: Int, hit: Bool, count: Int, _ pal: FacePalette, _ s: FaceScale) -> some View {
        GeometryReader { geo in
            ZStack {
                if hit {
                    // A hand-drawn ring: slightly oval, tilted, not quite centered.
                    Ellipse()
                        .stroke(pal.accent.color, lineWidth: s.v(2))
                        .frame(width: min(s.v(32), geo.size.width * 0.95), height: min(s.v(27), geo.size.height * 0.92))
                        .rotationEffect(.degrees(-8))
                        .offset(x: s.v(0.6), y: -s.v(0.6))
                }
                if (1...count).contains(day) {
                    Text("\(day)")
                        .font(s.font(13, hit ? .bold : .regular))
                        .foregroundStyle(hit ? pal.accent.color : pal.primaryText.color)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Vinyl: a slowly turning record, the photo is its label (Android VinylMaterialCard)

private struct VinylFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    private let lightAngle: Double = 225

    var body: some View {
        let weight = faceTextureWeight
        let palette = VinylMaterialEngine.derivePalette(p.base)
        let light = VinylMaterialEngine.lightCenterForAngle(lightAngle)
        let text = VinylMaterialEngine.computeTextColors(palette, light)
        GeometryReader { geo in
            let s = FaceScale(u: min(geo.size.width / 270, geo.size.height / 470), w: weight)
            ZStack {
                surface(palette, light, s)
                if text.scrimAlpha > 0 {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0.48),
                        .init(color: text.scrimColor.opacity(text.scrimAlpha * 0.62), location: 0.66),
                        .init(color: text.scrimColor.opacity(text.scrimAlpha), location: 0.90),
                    ], startPoint: .top, endPoint: .bottom)
                }
                VStack(spacing: 0) {
                    record(palette, s)
                    Spacer(minLength: 0)
                    Text(d.title).font(s.font(19, .semibold)).foregroundStyle(text.titleText.color)
                        .multilineTextAlignment(.center).lineLimit(2)
                        .subtleTextShadow(text.isLight, s)
                    NumberWithUnit(d: d, s: s, color: text.primaryText.color, maxSize: 52, maxWidth: 230, unitRatio: 0.32, shadowLightText: text.isLight)
                        .padding(.top, s.v(2))
                    if !d.dateLines.isEmpty {
                        Text(d.dateLines)
                            .font(s.font(12.5)).foregroundStyle(text.secondaryText.color)
                            .subtleTextShadow(text.isLight, s)
                            .padding(.top, s.v(4))
                    }
                }
                .padding(.horizontal, s.v(18)).padding(.vertical, s.v(26))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// Layers 1–3: area light (extrapolated by the weight), 6% vignette, 512px paper texture in soft light.
    private func surface(_ palette: VinylPalette, _ light: CGPoint, _ s: FaceScale) -> some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            let w = Double(s.w)
            ctx.fill(Path(rect), with: .color(palette.base.color))
            ctx.fill(Path(rect), with: .radialGradient(
                Gradient(stops: [
                    .init(color: FaceMaterialEngine.extrapolate(palette.base, palette.lit, w).color, location: 0),
                    .init(color: FaceMaterialEngine.extrapolate(palette.base, palette.mid, w).color, location: 0.40),
                    .init(color: palette.base.color, location: 0.72),
                    .init(color: FaceMaterialEngine.extrapolate(palette.base, palette.shadow, w).color, location: 1),
                ]),
                center: CGPoint(x: size.width * light.x, y: size.height * light.y), startRadius: 0,
                endRadius: max(hypot(size.width, size.height) * 0.85, 1)))
            FaceDraw.vignette(ctx, rect, alpha: 0.06 * w)
            FaceDraw.tile(ctx, FaceTextures.paper, rect, alpha: 0.15 * w, texel: 0.65)
        }
        .allowsHitTesting(false)
    }

    private func record(_ palette: VinylPalette, _ s: FaceScale) -> some View {
        let side = s.v(206)
        let contactTint = VinylMaterialEngine.mixLinearRGB(FaceRGB(argb: 0xFF080808), palette.contactShadow, 0.55)
        let labelL = VinylMaterialEngine.colorToOKLCH(p.base).L
        let labelBg = VinylMaterialEngine.deriveColor(p.base, labelL < 0.48 ? 0.20 : 0, 1)
        return ZStack {
            // Layer 4: still double shadow (ambient + contact).
            Circle().fill(FaceRGB(argb: 0xFF08080A).opacity(0.30 * Double(s.w)))
                .offset(x: side * 0.012, y: side * 0.025).blur(radius: side * 0.04)
            Circle().fill(contactTint.opacity(0.45 * Double(s.w)))
                .offset(x: side * 0.003, y: side * 0.005).blur(radius: side * 0.006)
            // Layer 5: the disc body and grooves (rotationally symmetric, so it needn't turn), the turning label.
            VinylDisc(lit: palette.lit)
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                let angle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 12) / 12 * 360
                ZStack {
                    ZStack {
                        labelBg.color
                        if let photo { FacePhoto(image: photo) }
                        Circle().stroke(.black.opacity(0.35), lineWidth: s.v(0.8))
                    }
                    .frame(width: side * 0.38, height: side * 0.38)
                    .clipShape(Circle())
                    Circle().fill(FaceRGB(argb: 0xFF0A0A0C).color)
                        .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: s.v(0.5)))
                        .frame(width: s.v(7.5), height: s.v(7.5))
                }
                .rotationEffect(.degrees(angle))
            }
            // Layers 6 & 7: still fan reflections and the lit rim.
            VinylReflection(highlight: palette.highlight, lightAngle: lightAngle, strength: 1)
        }
        .frame(width: side, height: side)
    }
}

/// The record body: dark radial body faintly tinted by the theme, 1.5-unit grooves, a lip around the label.
private struct VinylDisc: View {
    let lit: FaceRGB

    var body: some View {
        Canvas { ctx, size in
            let d = min(size.width, size.height)
            let k = d / 206
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let R = d / 2, rLabel = 0.38 * R, rEnd = 0.97 * R
            let bodyBase = VinylMaterialEngine.mixLinearRGB(FaceRGB(argb: 0xFF141414), lit, 0.04).color
            let bodyBright = VinylMaterialEngine.mixLinearRGB(FaceRGB(argb: 0xFF242424), lit, 0.045).color
            let edge = FaceRGB(argb: 0xFF080808).color
            ctx.fill(Path(ellipseIn: circle(c, R)), with: .radialGradient(
                Gradient(stops: [
                    .init(color: FaceRGB(argb: 0xFF0C0C0C).color, location: 0), .init(color: bodyBase, location: 0.39),
                    .init(color: bodyBright, location: 0.64), .init(color: bodyBase, location: 0.86),
                    .init(color: bodyBase, location: 0.968), .init(color: edge, location: 0.985), .init(color: edge, location: 1),
                ]), center: c, startRadius: 0, endRadius: R))
            let dark = FaceRGB(argb: 0xFF0C0C0C).opacity(0x80 / 255.0)
            let light = FaceRGB(argb: 0xFF333333).opacity(0x26 / 255.0)
            var r = rLabel + 1.5 * k
            while r <= rEnd {
                ctx.stroke(Path(ellipseIn: circle(c, r)), with: .color(dark), lineWidth: 0.5 * k)
                ctx.stroke(Path(ellipseIn: circle(c, r + 0.5 * k)), with: .color(light), lineWidth: 0.3 * k)
                r += 1.5 * k
            }
            ctx.stroke(Path(ellipseIn: circle(c, rLabel + 0.6 * k)), with: .color(.black.opacity(0xA6 / 255.0)), lineWidth: 1.4 * k)
        }
    }
}

/// Still two-fan reflection (Gaussian lobes at the light angle and opposite) and the thin lit rim of the disc.
private struct VinylReflection: View {
    let highlight: FaceRGB
    let lightAngle: Double
    let strength: Double

    private static let lock = NSLock()
    private static var cache: [String: Image] = [:]

    private static func image(_ color: FaceRGB, _ lightAngle: Double, _ strength: Double) -> Image? {
        let key = "\(color.r),\(color.g),\(color.b)|\(lightAngle)|\(strength)"
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()
        let size = 512
        let c = Double(size) * 0.5, R = c
        let rInner = 0.38 * R, rOuter = 0.982 * R
        let lut = (0..<3600).map { VinylMaterialEngine.reflectionIntensity(Double($0) * 0.1, lightAngle, strength) }
        func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
            let t = min(max((x - e0) / (e1 - e0), 0), 1)
            return t * t * (3 - 2 * t)
        }
        var px = [UInt8](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            let dy = Double(y) + 0.5 - c
            for x in 0..<size {
                let dx = Double(x) + 0.5 - c
                let r = hypot(dx, dy)
                if r < rInner || r > rOuter { continue }
                var deg = atan2(dy, dx) * 180 / .pi
                if deg < 0 { deg += 360 }
                let intensity = lut[min(max(Int(deg * 10), 0), 3599)]
                let rNorm = (r - rInner) / (rOuter - rInner)
                let fade = smoothstep(0, 0.05, rNorm) * (1 - smoothstep(0.92, 1, rNorm))
                let gain = 0.92 + 0.12 * sin(rNorm * .pi)
                let a = min(max(intensity * fade * gain, 0), 1)
                guard a > 0.002 else { continue }
                let i = (y * size + x) * 4
                px[i] = UInt8((color.r * a * 255).rounded())
                px[i + 1] = UInt8((color.g * a * 255).rounded())
                px[i + 2] = UInt8((color.b * a * 255).rounded())
                px[i + 3] = UInt8((a * 255).rounded())
            }
        }
        guard let provider = CGDataProvider(data: Data(px) as CFData),
              let cg = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        let image = Image(decorative: cg, scale: 1)
        lock.lock()
        if cache.count > 16 { cache.removeAll() }
        cache[key] = image
        lock.unlock()
        return image
    }

    var body: some View {
        let color = VinylMaterialEngine.mixLinearRGB(FaceRGB(argb: 0xFFFFF8E9), highlight, 0.15)
        ZStack {
            if let image = Self.image(color, lightAngle, strength) {
                image.resizable().clipShape(Circle())
            }
            Canvas { ctx, size in
                let d = min(size.width, size.height)
                let R = d / 2
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let thick = d * 0.004
                let rad = lightAngle * .pi / 180
                let strongA = min(max(0.40 * strength, 0), 0.65)
                let midA = min(max(0.12 * strength, 0), 0.25)
                ctx.stroke(arc(c, R - thick / 2, lightAngle - 55, 120), with: .linearGradient(
                    Gradient(stops: [.init(color: color.opacity(strongA), location: 0), .init(color: color.opacity(midA), location: 0.38),
                                     .init(color: .clear, location: 0.62)]),
                    startPoint: CGPoint(x: c.x + cos(rad) * R, y: c.y + sin(rad) * R),
                    endPoint: CGPoint(x: c.x - cos(rad) * R, y: c.y - sin(rad) * R)),
                    style: StrokeStyle(lineWidth: max(0.5, thick), lineCap: .round))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Grid: one dot per day (or week / month); with a photo the passed dots light it up

private struct GridFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?

    var body: some View {
        let m = FaceMaterialEngine.material(.night, p.base)
        let pal = m.palette
        Face(material: m) { s, size in
            // Past: every day from the event to today is lit. Future: creation → event, lit up to today.
            let total = d.totalDays
            let elapsed = d.target == nil ? 0 : (d.isPast ? total : total - min(max(d.days, 0), total))
            let (step, cols): (Int, Int) = {
                if total <= 120 { return (1, total > 63 ? 10 : 7) }
                if total <= 7 * 156 { return (7, 13) }
                return (30, 12)
            }()
            let cells = min(max(Int(ceil(Double(total) / Double(step))), 0), 180)
            let lit = (d.ended || d.days <= 0) ? cells : min(elapsed / step, cells)
            let veil = photo != nil ? Color.black.opacity(0.66) : Color.clear
            let ink = photo != nil ? Color.white : pal.primaryText.color
            ZStack {
                if let photo { FacePhoto(image: photo) }
                VStack(spacing: 0) {
                    Text(d.title).font(s.font(19, .semibold)).foregroundStyle(ink).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, s.v(18)).padding(.top, s.v(22))
                        .background(veil)
                    dots(cells: cells, cols: cols, lit: lit, pal, s)
                    NumberWithUnit(d: d, s: s, color: ink, maxSize: 46, maxWidth: 230,
                                   unitColor: photo != nil ? Color.white.opacity(0.6) : pal.secondaryText.color, unitRatio: 0.32)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, s.v(18)).padding(.bottom, s.v(22))
                        .background(veil)
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }

    private func dots(cells: Int, cols: Int, lit: Int, _ pal: FacePalette, _ s: FaceScale) -> some View {
        let dotLit = pal.accent
        let dotLitHi = FaceMaterialEngine.extrapolate(dotLit, .white, 0.35)
        let dotEmpty = VinylMaterialEngine.deriveColor(pal.paper, -0.04, 1)
        let hasPhoto = photo != nil
        return Canvas { ctx, area in
            let padX = s.v(18), padY = s.v(20)
            if hasPhoto { ctx.fill(Path(CGRect(origin: .zero, size: area)), with: .color(.black.opacity(0.66))) }
            guard cells > 0 else { return }
            let w = area.width - padX * 2, h = area.height - padY * 2
            let rows = Int(ceil(Double(cells) / Double(cols)))
            let pitch = min(w / CGFloat(cols), h / CGFloat(rows))
            let r = pitch * 0.36
            let ox = padX + (w - pitch * CGFloat(cols)) / 2
            for i in 0..<cells {
                let c = CGPoint(x: ox + CGFloat(i % cols) * pitch + pitch / 2, y: padY + CGFloat(i / cols) * pitch + pitch / 2)
                let dot = Path(ellipseIn: circle(c, r))
                if hasPhoto && i < lit {
                    var clear = ctx
                    clear.blendMode = .clear
                    clear.fill(dot, with: .color(.black))
                    ctx.stroke(dot, with: .color(.white.opacity(0.85)), lineWidth: 1.2)
                } else if i < lit {
                    // Raised bead: contact shadow, lit dome, top-left glint.
                    ctx.fill(Path(ellipseIn: circle(CGPoint(x: c.x, y: c.y + r * 0.16), r)), with: .color(pal.shadow.opacity(s.a(0.55))))
                    ctx.fill(dot, with: .radialGradient(
                        Gradient(colors: [dotLitHi.color, dotLit.color]),
                        center: CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.4), startRadius: 0, endRadius: r * 1.5))
                } else {
                    // Pressed well: darker floor, shadowed top wall, lit bottom lip.
                    ctx.fill(dot, with: .color(hasPhoto ? .white.opacity(0.12) : dotEmpty.color))
                    ctx.stroke(arc(c, r, 180, 180), with: .color(.black.opacity(s.a(0.35))), lineWidth: r * 0.22)
                    ctx.stroke(arc(c, r, 20, 140), with: .color(.white.opacity(s.a(0.10))), lineWidth: r * 0.14)
                }
            }
        }
    }
}

// MARK: - Ticket: printed paper, image + title 60%, tear line at 66%, the count below

/// Ticket geometry shared with the card glow (CountdownTicketCardShape): tear line at 66% height, notch radius
/// 14 × clamp(w / 270, 0.8, 1.4).
enum CountdownTicketGeometry {
    static let perforationAt: CGFloat = 0.66
    static let imageShare: CGFloat = 0.60
    static func notchRadius(width: CGFloat) -> CGFloat { 14 * min(max(width / 270, 0.8), 1.4) }
}

private struct TicketFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        let m = FaceMaterialEngine.material(.printedPaper, p.base)
        let pal = m.palette
        let perforationAt = CountdownTicketGeometry.perforationAt
        let imageShare = CountdownTicketGeometry.imageShare
        Face(material: m) { s, size in
            let date: String = {
                guard let target = d.target else { return "" }
                var cal = Calendar.current
                cal.timeZone = d.timeZone
                let year = d.yearLine.isEmpty ? "" : " · \(cal.component(.year, from: target))"
                return dateWithWeekday(d, locale) + year
            }()
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    header(s)
                        .frame(width: size.width, height: size.height * imageShare)
                        .clipped()
                    ZStack(alignment: .leading) {
                        if !date.isEmpty {
                            Text(date).font(s.font(12.5, .medium)).foregroundStyle(pal.secondaryText.color)
                                .lineLimit(1).padding(.horizontal, s.v(16))
                        }
                    }
                    .frame(width: size.width, height: size.height * (perforationAt - imageShare), alignment: .leading)
                    NumberWithUnit(d: d, s: s, color: pal.primaryText.color, maxSize: 62, maxWidth: 210,
                                   unitColor: pal.secondaryText.color, unitRatio: 0.26)
                        .frame(width: size.width, height: size.height * (1 - perforationAt))
                }
                tearLine(pal, s)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        // Half-circle notches cut clean through the paper (real transparency).
        .punched { size in
            let r = CountdownTicketGeometry.notchRadius(width: size.width)
            let y = size.height * perforationAt
            return [circle(CGPoint(x: 0, y: y), r), circle(CGPoint(x: size.width, y: y), r)]
        }
    }

    private func header(_ s: FaceScale) -> some View {
        ZStack(alignment: .bottomLeading) {
            if let photo {
                FacePhoto(image: photo)
            } else {
                AccentBlock(base: p.base)
                AppSymbol(d.icon, size: s.v(56) / 1.15)
                    .foregroundStyle(AccentBlock.ink(p.base).opacity(0.85))
                    .padding(.bottom, s.v(30))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // Three independent image layers: inner shadow, bottom title gradient, light corner vignette.
            Canvas { ctx, size in
                FaceDraw.rectInnerShadow(ctx, size, alpha: 0.12 * Double(s.w), depth: s.v(4.5), topBias: 1)
                if photo != nil {
                    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                        Gradient(stops: [.init(color: .clear, location: 0.55), .init(color: .black.opacity(0.40), location: 1)]),
                        startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                }
                FaceDraw.cornerVignette(ctx, size, alpha: 0.08 * Double(s.w))
            }
            .allowsHitTesting(false)
            Text(d.title)
                .font(s.font(22, .bold)).lineSpacing(s.v(5))
                .foregroundStyle(photo != nil ? Color.white : AccentBlock.ink(p.base))
                .lineLimit(2)
                .padding(s.v(16))
        }
    }

    private func tearLine(_ pal: FacePalette, _ s: FaceScale) -> some View {
        Canvas { ctx, size in
            let y = size.height * CountdownTicketGeometry.perforationAt
            let r = CountdownTicketGeometry.notchRadius(width: size.width)
            let inset = r + 6
            let dash = StrokeStyle(lineWidth: 1.2, dash: [5, 5])
            func line(_ yy: CGFloat) -> Path {
                var p = Path()
                p.move(to: CGPoint(x: inset, y: yy))
                p.addLine(to: CGPoint(x: size.width - inset, y: yy))
                return p
            }
            // Pre-tear line: dark dashes with a 0.6pt white highlight just below.
            ctx.stroke(line(y + 0.6), with: .color(.white.opacity(s.a(0.60))), style: dash)
            ctx.stroke(line(y), with: .color(pal.dash.color), style: dash)
            // Notch walls: shadowed upper wall (1.5pt), 0.8pt highlight on the lower lip.
            let ring = r + 0.7
            let shadowC = pal.shadow.opacity(s.a(0.28))
            let hiC = Color.white.opacity(s.a(0.75))
            ctx.stroke(arc(CGPoint(x: 0, y: y), ring, 270, 90), with: .color(shadowC), lineWidth: 1.5)
            ctx.stroke(arc(CGPoint(x: 0, y: y), ring, 0, 90), with: .color(hiC), lineWidth: 0.8)
            ctx.stroke(arc(CGPoint(x: size.width, y: y), ring, 180, 90), with: .color(shadowC), lineWidth: 1.5)
            ctx.stroke(arc(CGPoint(x: size.width, y: y), ring, 90, 90), with: .color(hiC), lineWidth: 0.8)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Cutout: the number cut through the letter paper, color / photo underneath

private struct CutoutFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        let m = FaceMaterialEngine.material(.letterPaper, p.base)
        let under = FaceMaterialEngine.material(.vinyl, p.base)
        let pal = m.palette
        Face(material: m) { s, size in
            let date = dateWithWeekday(d, locale)
            let unit = faceUnit(d)
            let numberSize = min(150, 232 / (max(ems(d.value), 0.6) * 0.96))
            VStack(alignment: .leading, spacing: 0) {
                Text(d.title).font(s.font(20, .semibold)).foregroundStyle(pal.primaryText.color).lineLimit(2)
                if !date.isEmpty {
                    Text(date).font(s.font(13)).foregroundStyle(pal.secondaryText.color).padding(.top, s.v(4))
                }
                Spacer(minLength: 0)
                hole(numberSize, under, pal, s)
                if !unit.isEmpty {
                    Text(unit).font(s.font(20, .bold)).foregroundStyle(pal.primaryText.color)
                        .lineLimit(1)
                        .padding(.top, s.v(6)).padding(.leading, s.v(4))
                }
            }
            .padding(.horizontal, s.v(20)).padding(.vertical, s.v(22))
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
    }

    private func glyphs(_ size: CGFloat, _ s: FaceScale) -> some View {
        Text(d.value).font(s.font(size, .black)).tracking(-s.v(size * 0.05))
            .lineLimit(1).fixedSize()
    }

    private func hole(_ size: CGFloat, _ under: FaceMaterial, _ pal: FacePalette, _ s: FaceScale) -> some View {
        let glyph = glyphs(size, s)
        return glyph
            .foregroundStyle(.clear)
            .overlay {
                ZStack {
                    // What lies beneath the paper: the photo, or the thick lit theme color.
                    if let photo {
                        FacePhoto(image: photo)
                    } else {
                        Canvas { ctx, area in
                            let up = under.palette
                            let w = Double(s.w)
                            let rect = CGRect(origin: .zero, size: area)
                            ctx.fill(Path(rect), with: .radialGradient(
                                Gradient(stops: [
                                    .init(color: FaceMaterialEngine.extrapolate(up.paper, up.lit, w).color, location: 0),
                                    .init(color: up.paper.color, location: 0.6),
                                    .init(color: FaceMaterialEngine.extrapolate(up.paper, up.shade, w).color, location: 1),
                                ]),
                                center: CGPoint(x: area.width * 0.12, y: area.height * 0.10), startRadius: 0,
                                endRadius: max(hypot(area.width, area.height), 1)))
                            FaceDraw.texture(ctx, under.params, s.w, rect: rect)
                        }
                    }
                    // Depth of the cut: the paper's upper-left wall throws a shadow into the hole,
                    // the lower-right wall catches the light.
                    pal.shadow.opacity(s.a(0.55))
                        .mask {
                            glyph.foregroundStyle(.black)
                                .overlay { glyph.foregroundStyle(.black).offset(x: s.v(1.6), y: s.v(2.4)).blendMode(.destinationOut) }
                                .compositingGroup()
                        }
                    Color.white.opacity(s.a(0.45))
                        .mask {
                            glyph.foregroundStyle(.black)
                                .overlay { glyph.foregroundStyle(.black).offset(x: -s.v(0.8), y: -s.v(1.1)).blendMode(.destinationOut) }
                                .compositingGroup()
                        }
                }
                .mask { glyph.foregroundStyle(.black) }
            }
    }
}

// MARK: - Progress: an inset ring groove with a lit fill

private struct ProgressFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        let m = FaceMaterialEngine.material(.letterPaper, p.base)
        let pal = m.palette
        Face(material: m) { s, size in
            let stroke = s.v(14)
            VStack(spacing: 0) {
                Text(d.title).font(s.font(19, .semibold)).foregroundStyle(pal.primaryText.color)
                    .multilineTextAlignment(.center).lineLimit(2)
                Spacer(minLength: 0)
                ZStack {
                    if let photo {
                        FacePhoto(image: photo)
                            .overlay(Color.black.opacity(0.35))
                            .clipShape(Circle())
                            .padding(stroke + s.v(8))
                    }
                    ring(pal, s, stroke: stroke)
                    center(pal, s)
                }
                .frame(width: s.v(196), height: s.v(196))
                Spacer(minLength: 0)
                Text(caption)
                    .font(s.font(14)).lineSpacing(s.v(8))
                    .foregroundStyle(pal.secondaryText.color).multilineTextAlignment(.center)
            }
            .padding(.horizontal, s.v(22)).padding(.vertical, s.v(26))
            .frame(width: size.width, height: size.height)
        }
    }

    private var caption: String {
        guard let target = d.target else { return remainingText(d, locale) }
        let date = dateText(target, String(localized: "CountdownFace.monthDayPattern"), locale, d.timeZone)
        if d.isPast { return String(localized: "CountdownFace.progressSince \(date)") }
        if d.days > 0 { return String(localized: "CountdownFace.progressUntil \(date) \(d.days)") }
        return remainingText(d, locale)
    }

    @ViewBuilder
    private func center(_ pal: FacePalette, _ s: FaceScale) -> some View {
        let ink = photo != nil ? Color.white : pal.primaryText.color
        VStack(spacing: 0) {
            if d.isPast {
                let n = -d.days
                Text("\(n)").font(s.font(46, .bold)).foregroundStyle(ink)
                Text(String(localized: "CountdownFace.progressBehind \(n)")).font(s.font(13)).foregroundStyle(ink.opacity(0.7))
                    .multilineTextAlignment(.center)
            } else {
                Text(d.target == nil ? "—" : "\(Int(d.progress * 100))%").font(s.font(46, .bold)).foregroundStyle(ink)
                Text(String(localized: "CountdownFace.elapsed")).font(s.font(13)).foregroundStyle(ink.opacity(0.7))
            }
        }
    }

    private func ring(_ pal: FacePalette, _ s: FaceScale, stroke: CGFloat) -> some View {
        let fill = pal.accent
        let fillLit = FaceMaterialEngine.extrapolate(fill, .white, 0.28)
        let fillDeep = FaceMaterialEngine.extrapolate(fill, .black, 0.12)
        let progress = d.target == nil ? 0 : d.progress
        return Canvas { ctx, size in
            let w = stroke
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let rOut = min(size.width, size.height) / 2
            let rIn = rOut - w
            let rMid = rOut - w / 2
            // Groove: darker floor + inner shadow on the far wall + light on the near lip.
            ctx.stroke(Path(ellipseIn: circle(c, rMid)), with: .color(pal.edge.color), lineWidth: w)
            var groove = Path(ellipseIn: circle(c, rOut))
            groove.addEllipse(in: circle(c, rIn))
            FaceDraw.innerShadow(ctx, groove, pal.shadow, alpha: 0.30 * Double(s.w), dx: s.v(0.9), dy: s.v(1.6), blur: s.v(2.2), eoFill: true)
            FaceDraw.innerShadow(ctx, groove, .white, alpha: 0.55 * Double(s.w), dx: -s.v(0.6), dy: -s.v(1), blur: s.v(1.2), eoFill: true)
            let sweep = 360 * progress
            guard sweep > 0 else { return }
            let inner = w * 0.72
            let round = StrokeStyle(lineWidth: inner, lineCap: .round)
            // Contact shadow under the fill, then the lit fill, then a highlight on its upper edge.
            ctx.stroke(arc(CGPoint(x: c.x, y: c.y + s.v(1.2)), rMid, -90, sweep), with: .color(pal.shadow.opacity(s.a(0.22))), style: round)
            ctx.stroke(arc(c, rMid, -90, sweep), with: .linearGradient(
                Gradient(colors: [fillLit.color, fill.color, fillDeep.color]),
                startPoint: CGPoint(x: c.x - rOut, y: c.y - rOut), endPoint: CGPoint(x: c.x + rOut, y: c.y + rOut)), style: round)
            ctx.stroke(arc(c, rMid + inner * 0.28, -90, sweep), with: .color(.white.opacity(s.a(0.38))),
                       style: StrokeStyle(lineWidth: s.v(1), lineCap: .round))
        }
    }
}

// MARK: - Polaroid: the card is the instant photo, caption on the wide bottom border

private struct PolaroidFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        let m = FaceMaterialEngine.material(.photoPaper, p.base)
        let pal = m.palette
        Face(material: m) { s, size in
            let date = dateWithWeekday(d, locale)
            VStack(spacing: 0) {
                ZStack {
                    if let photo { FacePhoto(image: photo) }
                    else {
                        AccentBlock(base: p.base)
                        AppSymbol(d.icon, size: s.v(96) / 1.15).foregroundStyle(AccentBlock.ink(p.base))
                    }
                    PrintInset(s: s)
                }
                .frame(height: (size.height - s.v(18)) * 0.64)
                .clipShape(RoundedRectangle(cornerRadius: s.v(2)))
                VStack(spacing: 0) {
                    Text(d.title).font(s.font(19, .medium)).foregroundStyle(pal.primaryText.color).lineLimit(1)
                    NumberWithUnit(d: d, s: s, color: pal.primaryText.color, maxSize: 50, maxWidth: 220, unitRatio: 0.34)
                    if !date.isEmpty {
                        Text(date).font(s.font(13)).foregroundStyle(pal.secondaryText.color).padding(.top, s.v(4))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, s.v(4))
            }
            .padding(.horizontal, s.v(18)).padding(.top, s.v(18))
            .frame(width: size.width, height: size.height)
        }
    }
}

/// The photo sits a touch below the paper: inner shadow heaviest at the top, light at the sides, and a hairline
/// of light along the bottom edge (Android PolaroidFace).
private struct PrintInset: View {
    let s: FaceScale
    var body: some View {
        Canvas { ctx, size in
            let top = s.v(6), side = s.v(3.5)
            ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: top)), with: .linearGradient(
                Gradient(colors: [.black.opacity(s.a(0.30)), .clear]), startPoint: .zero, endPoint: CGPoint(x: 0, y: top)))
            ctx.fill(Path(CGRect(x: 0, y: 0, width: side, height: size.height)), with: .linearGradient(
                Gradient(colors: [.black.opacity(s.a(0.13)), .clear]), startPoint: .zero, endPoint: CGPoint(x: side, y: 0)))
            ctx.fill(Path(CGRect(x: size.width - side, y: 0, width: side, height: size.height)), with: .linearGradient(
                Gradient(colors: [.clear, .black.opacity(s.a(0.13))]), startPoint: CGPoint(x: size.width - side, y: 0), endPoint: CGPoint(x: size.width, y: 0)))
            ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(.white.opacity(s.a(0.55))))
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Poster: the vinyl color itself (thick, lit, textured), big type

private struct PosterFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        let m = FaceMaterialEngine.material(.vinyl, p.base)
        let vinyl = VinylMaterialEngine.derivePalette(p.base)
        let text = VinylMaterialEngine.computeTextColors(vinyl, VinylMaterialEngine.lightCenterForAngle(225),
                                                         ys: photo != nil ? [0.55, 0.72, 0.90] : [0.18, 0.55, 0.88])
        Face(material: m) { s, size in
            let ink = text.primaryText.color
            let date = d.target.map { String(localized: "CountdownFace.dateWeekday \(d.dateLine) \(weekday($0, .short, locale, d.timeZone))") } ?? ""
            ZStack {
                if text.scrimAlpha > 0 {
                    LinearGradient(stops: [
                        .init(color: .clear, location: photo != nil ? 0.46 : 0.12),
                        .init(color: text.scrimColor.opacity(text.scrimAlpha * 0.68), location: 0.68),
                        .init(color: text.scrimColor.opacity(text.scrimAlpha), location: 0.92),
                    ], startPoint: .top, endPoint: .bottom)
                }
                VStack(spacing: 0) {
                    if let photo {
                        FacePhoto(image: photo).photoInset(s, alpha: 0.10, depth: 3)
                            .frame(height: size.height * 0.46)
                            .objectShadow(m, s, shape: Rectangle(), strength: 0.6)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(d.title).font(s.font(28, .bold)).lineSpacing(s.v(5)).foregroundStyle(ink)
                            .lineLimit(photo != nil ? 2 : 3)
                            .subtleTextShadow(text.isLight, s)
                        if !date.isEmpty {
                            Text(date).font(s.font(14)).foregroundStyle(text.secondaryText.color)
                                .subtleTextShadow(text.isLight, s)
                                .padding(.top, s.v(6))
                        }
                        Spacer(minLength: 0)
                        NumberWithUnit(d: d, s: s, color: ink, maxSize: photo != nil ? 110 : 160, maxWidth: 230,
                                       unitRatio: 0.13, tight: true, shadowLightText: text.isLight)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.horizontal, s.v(20)).padding(.vertical, s.v(22))
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }
}

// MARK: - Flip: split-flap board with real card leaves

private struct FlipFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?

    var body: some View {
        let m = FaceMaterialEngine.material(.night, p.base)
        let tileM = FaceMaterialEngine.material(.vinyl, p.nightTile)
        let pal = m.palette
        Face(material: m) { s, size in
            let chars = Array(d.value.prefix(6))
            let tileW: CGFloat = chars.count <= 3 ? 58 : chars.count == 4 ? 48 : 38
            let tileH = tileW * 1.5
            let unit = faceUnit(d)
            ZStack {
                if let photo { FacePhoto(image: photo); Color.black.opacity(0.5) }
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Text(d.title).font(s.font(18, .semibold)).foregroundStyle(photo != nil ? Color.white : pal.primaryText.color)
                        .multilineTextAlignment(.center).lineLimit(2)
                        .padding(.bottom, s.v(46))
                    HStack(alignment: .bottom, spacing: s.v(6)) {
                        ForEach(Array(chars.enumerated()), id: \.offset) { i, ch in
                            tile(ch, tileM, s, w: tileW, h: tileH)
                                .objectShadow(m, s, shape: RoundedRectangle(cornerRadius: s.v(8)))
                                .animation(.easeOut(duration: 0.26).delay(Double(i) * 0.06), value: ch)
                        }
                        if !unit.isEmpty {
                            Text(unit).font(s.font(16, .semibold))
                                .foregroundStyle(photo != nil ? Color(argb: 0xFFD1D1D6) : pal.secondaryText.color)
                                .lineLimit(1).fixedSize()
                                .padding(.leading, s.v(4)).padding(.bottom, s.v(4))
                        }
                    }
                    Spacer(minLength: 0)
                    Text(d.dateLines)
                        .font(s.font(13)).foregroundStyle(photo != nil ? Color.white.opacity(0.55) : pal.secondaryText.color)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, s.v(24))
                }
                .padding(.horizontal, s.v(14))
            }
            .frame(width: size.width, height: size.height)
        }
    }

    private func tile(_ ch: Character, _ tileM: FaceMaterial, _ s: FaceScale, w: CGFloat, h: CGFloat) -> some View {
        let weight = Double(s.w)
        let tileBase = tileM.palette.paper
        let tileTop = FaceMaterialEngine.extrapolate(tileBase, tileM.palette.lit, 0.55 * weight)
        let tileLow = FaceMaterialEngine.extrapolate(tileBase, tileM.palette.shade, 0.9 * weight)
        let cjk = ch.unicodeScalars.first.map { $0.value > 0x2E80 } == true
        return ZStack {
            // Upper leaf lit from above, lower leaf falling into shade; texture; top light and bottom dark edges.
            Canvas { ctx, size in
                let half = size.height / 2
                ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: half)), with: .linearGradient(
                    Gradient(colors: [tileTop.color, tileBase.color]), startPoint: .zero, endPoint: CGPoint(x: 0, y: half)))
                ctx.fill(Path(CGRect(x: 0, y: half, width: size.width, height: size.height - half)), with: .linearGradient(
                    Gradient(colors: [tileBase.color, tileLow.color]), startPoint: CGPoint(x: 0, y: half), endPoint: CGPoint(x: 0, y: size.height)))
                FaceDraw.texture(ctx, tileM.params, s.w, rect: CGRect(origin: .zero, size: size))
                ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 1)), with: .color(.white.opacity(s.a(0.16))))
                ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(.black.opacity(s.a(0.30))))
            }
            Text(String(ch))
                .font(s.font(w * (cjk ? 0.78 : 1.08), .bold))
                .foregroundStyle(Color(argb: 0xFFF2F2F7))
                .id(ch)
                .transition(.push(from: .top))
            // Hinge: a soft shadow cast by the upper leaf, the split line, the highlight below, pins at the edges.
            Canvas { ctx, size in
                let half = size.height / 2
                let fall = s.v(5)
                ctx.fill(Path(CGRect(x: 0, y: half - fall, width: size.width, height: fall)), with: .linearGradient(
                    Gradient(colors: [.clear, .black.opacity(s.a(0.22))]), startPoint: CGPoint(x: 0, y: half - fall), endPoint: CGPoint(x: 0, y: half)))
                ctx.fill(Path(CGRect(x: 0, y: half - 0.75, width: size.width, height: 1.5)), with: .color(.black.opacity(0.6)))
                ctx.fill(Path(CGRect(x: 0, y: half + 0.75, width: size.width, height: 0.6)), with: .color(.white.opacity(s.a(0.14))))
                let pin = s.v(1.8)
                ctx.fill(Path(ellipseIn: circle(CGPoint(x: 0, y: half), pin)), with: .color(.black.opacity(0.55)))
                ctx.fill(Path(ellipseIn: circle(CGPoint(x: size.width, y: half), pin)), with: .color(.black.opacity(0.55)))
            }
            .allowsHitTesting(false)
        }
        .frame(width: s.v(w), height: s.v(h))
        .clipShape(RoundedRectangle(cornerRadius: s.v(8)))
    }
}

// MARK: - Calendar: the card is a tear-off sheet, binder holes punched through

private struct CalendarFace: View {
    let d: CountdownStyleData, p: CountdownStylePalette, photo: UIImage?
    @Environment(\.locale) private var locale

    var body: some View {
        let m = FaceMaterialEngine.material(.letterPaper, p.base)
        let pal = m.palette
        Face(material: m) { s, size in
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    if let photo {
                        FacePhoto(image: photo).photoInset(s)
                        LinearGradient(stops: [.init(color: .clear, location: 0.4), .init(color: .black.opacity(0.45), location: 1)], startPoint: .top, endPoint: .bottom)
                    } else {
                        AccentBlock(base: p.base)
                    }
                    let headInk = photo != nil ? Color.white : AccentBlock.ink(p.base)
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
                    .font(s.font(124, .bold)).foregroundStyle(pal.primaryText.color)
                Text(d.target.map { weekday($0, .full, locale, d.timeZone) } ?? "")
                    .font(s.font(16)).foregroundStyle(pal.secondaryText.color)
                    .padding(.top, s.v(2))
                Spacer(minLength: 0)
                Text(d.title).font(s.font(17, .semibold)).foregroundStyle(pal.primaryText.color)
                    .multilineTextAlignment(.center).lineLimit(2).padding(.horizontal, s.v(18))
                Text(remainingText(d, locale)).font(s.font(14)).foregroundStyle(pal.secondaryText.color)
                    .padding(.top, s.v(4)).padding(.bottom, s.v(26))
            }
            .frame(width: size.width, height: size.height)
            .overlay {
                // Shading around the punched holes: the far (upper) wall in shadow, the near (lower) lip catching light.
                Canvas { ctx, area in
                    for c in Self.holeCenters(area) {
                        let r = Self.holeRadius(area) + 0.6
                        ctx.stroke(arc(c, r, 180, 180), with: .color(pal.shadow.opacity(s.a(0.30))), lineWidth: 1.6)
                        ctx.stroke(arc(c, r, 0, 180), with: .color(.white.opacity(s.a(0.70))), lineWidth: 0.8)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .punched { size in Self.holeCenters(size).map { circle($0, Self.holeRadius(size)) } }
    }

    private static func holeRadius(_ size: CGSize) -> CGFloat { 5 * max(size.width / 270, 0.8) }

    private static func holeCenters(_ size: CGSize) -> [CGPoint] {
        let k = max(size.width / 270, 0.8)
        let y = 16 * k
        return [CGPoint(x: size.width / 2 - 44 * k, y: y), CGPoint(x: size.width / 2 + 44 * k, y: y)]
    }
}

// MARK: - Pager controls

/// Page dots under the card, after Juan Di Nella's "Worm dots" (microinteractions.dev, MIT): a white worm over the
/// dots stretches from dot to dot; tap a dot to travel there, or press and drag along the dots to scrub, then let go
/// to settle on the nearest one. Same behavior as Android and the web.
struct CountdownPreviewPagerControls: View {
    let pager: CountdownPreviewPager

    private let count = CountdownPreviewStyle.allCases.count
    private let gap: CGFloat = 24
    private let reach: CGFloat = 12
    @GestureState private var touching = false
    @State private var scrubbing = false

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
                        .accessibilityAddTraits(i == pager.selectedPage ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { pager.travel(to: i) }
                }
            }
            WormShape(position: pager.position, gap: gap, last: CGFloat(count - 1))
                .fill(Color.white.opacity(0.95))
                .frame(width: gap * CGFloat(count), height: 44)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, reach)
        .frame(height: 44)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($touching) { _, active, _ in active = true }
                .onChanged { value in
                    if !scrubbing {
                        guard abs(value.translation.width) >= 10 else { return }
                        pager.stop()
                        scrubbing = true
                    }
                    pager.scrub(to: position(at: value.location.x))
                }
                .onEnded { value in
                    if scrubbing {
                        scrubbing = false
                        pager.settle(near: position(at: value.location.x))
                    } else {
                        pager.travel(to: Int(position(at: value.startLocation.x).rounded()))
                    }
                }
        )
        .onChange(of: touching) { _, active in
            guard !active else { return }
            Task { @MainActor in
                guard !touching, scrubbing else { return }
                scrubbing = false
                pager.settle(near: pager.position)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    /// Finger x (in the padded strip) to a position in pages, measured from the first dot.
    private func position(at x: CGFloat) -> CGFloat {
        min(max((x - reach - gap / 2) / gap, 0), CGFloat(max(count - 1, 0)))
    }
}

/// The worm: a 6pt pill whose leading edge reaches the next dot in the first half of a move and whose trailing edge
/// follows in the second half, so halfway it spans both dots.
private struct WormShape: Shape {
    var position: CGFloat
    let gap: CGFloat
    let last: CGFloat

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
