import ImageIO
import SwiftUI

// Countdown detail faces on the Watch: the same 13 faces, order and structure as Android
// CountdownPreviewStyles.kt, laid out for the Watch screen (design grid 198 × 242, scaled to the real screen).
// Every face shares the Face Material in WatchFaceMaterial.swift.

enum WatchCountdownFaceStyle: String, CaseIterable, Identifiable, Hashable {
    case cover, postcard, sentence, month, vinyl, polaroid, grid, ticket, cutout, progress, poster, flip, calendar
    var id: String { rawValue }
}

/// Which face each countdown was last left on (local to the Watch).
enum WatchCountdownFaceStore {
    private static func key(_ id: String) -> String { "watch.countdown.face.\(id)" }

    static func get(_ id: String) -> WatchCountdownFaceStyle {
        UserDefaults.standard.string(forKey: key(id)).flatMap(WatchCountdownFaceStyle.init(rawValue:)) ?? .cover
    }

    static func set(_ id: String, _ style: WatchCountdownFaceStyle) {
        if style == .cover { UserDefaults.standard.removeObject(forKey: key(id)) }
        else { UserDefaults.standard.set(style.rawValue, forKey: key(id)) }
    }
}

/// The payload carries no creation date, so the span the progress / grid faces measure starts on the day the
/// Watch first showed this countdown.
private enum WatchCountdownFirstSeen {
    static func date(for id: String, now: Date) -> Date {
        let key = "watch.countdown.firstSeen.\(id)"
        let stored = UserDefaults.standard.double(forKey: key)
        if stored > 0 { return Date(timeIntervalSince1970: stored) }
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: key)
        return now
    }
}

// MARK: - Data

/// What every face shows, computed once per tick (Android countdownStyleData).
struct WatchFaceData {
    let id: String
    let title: String
    let icon: String
    let argb: UInt32
    let input: WFRGB
    let value: String
    /// Unit next to the number; past counts read "天前" / "days ago".
    let unit: String
    /// Start of the target day in the countdown's zone; nil without a date.
    let target: Date?
    let today: Date
    /// Start of the measured span: the event day once past, otherwise the first-seen day (never after today).
    let start: Date
    /// Whole days from today to the target (negative once past).
    let days: Int
    let isToday: Bool
    let ended: Bool
    let progress: Double
    let isChinese: Bool
    let locale: Locale
    let calendar: Calendar
    let coverDateLine: String

    var isPast: Bool { target != nil && days < 0 && !isToday }

    init(item: WatchCountdown, now: Date, isChinese: Bool, locale: Locale) {
        let display = WatchCountdownDisplay(item: item, now: now, isChinese: isChinese)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: item.timeZoneIdentifier) ?? .current
        cal.locale = isChinese ? Locale(identifier: "zh_Hans_CN") : locale
        cal.firstWeekday = 2

        let todayDay = cal.startOfDay(for: now)
        let targetDay = item.targetDate.map { cal.startOfDay(for: $0) }
        let days = targetDay.map { cal.dateComponents([.day], from: todayDay, to: $0).day ?? 0 } ?? 0
        let rawUnit = display.unitText ?? ""
        let isToday = targetDay != nil && rawUnit.isEmpty
        let past = targetDay != nil && days < 0 && !isToday

        let seen = WatchCountdownFirstSeen.date(for: item.id, now: now)
        let seenDay = min(cal.startOfDay(for: seen), todayDay)
        let start: Date
        if let targetDay, days < 0 { start = targetDay } else { start = seenDay }

        let progress: Double
        if let target = item.targetDate {
            if item.ended || days <= 0 {
                progress = 1
            } else {
                let from = min(seen, now)
                let span = max(target.timeIntervalSince(from), 1)
                progress = min(max(now.timeIntervalSince(from) / span, 0), 1)
            }
        } else {
            progress = 0
        }

        id = item.id
        title = item.title
        icon = item.icon
        argb = item.colorArgb
        input = WFRGB(argb: item.colorArgb)
        value = display.valueText
        if past && !rawUnit.isEmpty {
            unit = isChinese ? "天前" : (abs(days) == 1 ? "day ago" : "days ago")
        } else {
            unit = rawUnit
        }
        target = targetDay
        today = todayDay
        self.start = start
        self.days = days
        self.isToday = isToday
        ended = item.ended
        self.progress = progress
        self.isChinese = isChinese
        self.locale = cal.locale ?? locale
        calendar = cal
        coverDateLine = item.yearWeekdayLabel
    }

    func dayCount(from a: Date, to b: Date) -> Int {
        calendar.dateComponents([.day], from: a, to: b).day ?? 0
    }

    // MARK: Text

    private static var formatters: [String: DateFormatter] = [:]

    private func format(_ date: Date, zh: String, enTemplate: String) -> String {
        let key = "\(isChinese)|\(zh)|\(enTemplate)|\(calendar.timeZone.identifier)|\(locale.identifier)"
        let formatter: DateFormatter
        if let hit = Self.formatters[key] {
            formatter = hit
        } else {
            formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = calendar.timeZone
            formatter.calendar = calendar
            formatter.dateFormat = isChinese ? zh : (DateFormatter.dateFormat(fromTemplate: enTemplate, options: 0, locale: locale) ?? enTemplate)
            Self.formatters[key] = formatter
        }
        return formatter.string(from: date)
    }

    func fullDate(_ date: Date) -> String { format(date, zh: "yyyy年M月d日", enTemplate: "yMMMMd") }
    func monthDay(_ date: Date) -> String { format(date, zh: "M月d日", enTemplate: "MMMMd") }
    func yearMonth(_ date: Date) -> String { format(date, zh: "yyyy年M月", enTemplate: "yMMMM") }
    func yearText(_ date: Date) -> String { format(date, zh: "yyyy年", enTemplate: "y") }
    func monthText(_ date: Date) -> String { format(date, zh: "M月", enTemplate: "MMMM") }
    func weekdayShort(_ date: Date) -> String { format(date, zh: "EEE", enTemplate: "EEE") }
    func weekdayFull(_ date: Date) -> String { format(date, zh: "EEEE", enTemplate: "EEEE") }

    /// "2027年3月28日 周日"; empty without a date.
    var dateWeekday: String {
        guard let target else { return "" }
        return fullDate(target) + " " + weekdayShort(target)
    }

    /// "106 天" / "1 day ago" / "今天".
    var countText: String { unit.isEmpty ? value : value + " " + unit }

    var remainingText: String {
        if target == nil { return "—" }
        if isToday { return isChinese ? "今天" : "Today" }
        if days < 0 { return isChinese ? "已经 \(-days) 天" : (-days == 1 ? "1 day ago" : "\(-days) days ago") }
        if days == 0 { return countText }
        return isChinese ? "还有 \(days) 天" : (days == 1 ? "1 day to go" : "\(days) days to go")
    }

    /// Headline that leads into the count ("考试就在" / "Exam is in"); nil on the day itself.
    var leadText: String? {
        if target == nil || isToday || (days == 0 && unit.isEmpty) { return nil }
        let marker = "\u{0002}"
        let pattern: String
        if isPast { pattern = isChinese ? "\(marker)是在" : "\(marker) was" }
        else { pattern = isChinese ? "\(marker)就在" : "\(marker) is in" }
        return isChinese ? Self.padZh(pattern, marker: marker, title: title) : pattern.replacingOccurrences(of: marker, with: title)
    }

    /// Android countdownSentenceText, only reached when there is no lead (no date, or today).
    var sentenceText: String {
        guard target != nil else { return title }
        let marker = "\u{0002}"
        let pattern = isChinese ? "今天是\(marker)" : "Today is \(marker)"
        return isChinese ? Self.padZh(pattern, marker: marker, title: title) : pattern.replacingOccurrences(of: marker, with: title)
    }

    private static func isAsciiWordOrDigit(_ c: Character?) -> Bool {
        guard let c, let v = c.unicodeScalars.first?.value, c.unicodeScalars.count == 1 else { return false }
        return (0x30...0x39).contains(v) || (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v)
    }

    private static func isCjk(_ c: Character?) -> Bool {
        guard let v = c?.unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
    }

    private static func padZh(_ pattern: String, marker: String, title: String) -> String {
        guard let range = pattern.range(of: marker), !title.isEmpty else {
            return pattern.replacingOccurrences(of: marker, with: title)
        }
        let before: Character? = range.lowerBound > pattern.startIndex ? pattern[pattern.index(before: range.lowerBound)] : nil
        let after: Character? = range.upperBound < pattern.endIndex ? pattern[range.upperBound] : nil
        func gap(_ l: Character?, _ r: Character?) -> Bool { (isCjk(l) && isAsciiWordOrDigit(r)) || (isAsciiWordOrDigit(l) && isCjk(r)) }
        let lead = gap(before, title.first) ? " " : ""
        let trail = gap(title.last, after) ? " " : ""
        return String(pattern[..<range.lowerBound]) + lead + title + trail + String(pattern[range.upperBound...])
    }
}

/// Decoded, downsampled cover photos, kept per countdown so paging doesn't decode again.
private enum WatchFacePhotoCache {
    private static var cache: [String: (Int, Image)] = [:]

    static func photo(for item: WatchCountdown) -> Image? {
        if let data = item.coverData {
            let stamp = data.hashValue
            if let hit = cache[item.id], hit.0 == stamp { return hit.1 }
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 480,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            let image = Image(decorative: cg, scale: 1, orientation: .up)
            if cache.count > 8 { cache.removeAll() }
            cache[item.id] = (stamp, image)
            return image
        }
        return WatchDemoData.coverImageName(for: item.id).map { Image($0) }
    }
}

// MARK: - Shared helpers

/// Sizes are laid out for a 198 × 242 screen and scaled to the real one.
struct WFScale {
    let u: CGFloat
    func v(_ x: CGFloat) -> CGFloat { x * u }
    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size * u, weight: weight) }
}

struct WFFrame {
    let size: CGSize
    /// Top safe area (back button + clock); content starts below it, backgrounds fill behind it.
    let top: CGFloat
    let s: WFScale
    /// The page is the one on screen (drives the record's spin).
    let active: Bool

    var w: CGFloat { size.width }
    var h: CGFloat { size.height }
}

/// Width of `text` in ems (digits ≈ 0.6em, CJK ≈ 1em).
private func wfEms(_ text: String) -> CGFloat {
    text.unicodeScalars.reduce(0) { sum, c in
        if CharacterSet.decimalDigits.contains(c) { return sum + 0.6 }
        if c.value > 0x2E80 { return sum + 1.0 }
        if c == " " { return sum + 0.3 }
        return sum + 0.62
    }
}

private func wfHighlighted(_ text: String, _ title: String, _ color: Color) -> AttributedString {
    var a = AttributedString(text)
    if !title.isEmpty, let r = a.range(of: title) { a[r].foregroundColor = color }
    return a
}

private struct WFPhotoFill: View {
    let image: Image
    var body: some View {
        Color.clear
            .overlay { image.resizable().scaledToFill() }
            .clipped()
    }
}

/// The theme color itself as a thick, lit, textured block (vinyl preset); text on it uses `ink`.
private struct WFAccentBlock: View {
    let d: WatchFaceData
    var body: some View { WFSurface(material: WFMaterial.get(.vinyl, d.input)) }
    static func ink(_ d: WatchFaceData) -> Color { WFMaterial.get(.vinyl, d.input).palette.primaryText.color }
}

/// Faint text shadow allowed on vinyl / deep surfaces.
private struct WFTextShadow: ViewModifier {
    let palette: WFPalette
    let enabled: Bool
    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled, let t = palette.vinylText {
            content.shadow(color: t.shadowColor, radius: t.isLight ? 0.55 : 0.45, x: 0, y: t.isLight ? 0.65 : 0.5)
        } else {
            content
        }
    }
}

/// The big number with its unit on the same baseline, never wrapped apart; the number shrinks to fit `maxWidth`.
private struct WFNumberWithUnit: View {
    let d: WatchFaceData
    let s: WFScale
    let color: Color
    let maxSize: CGFloat
    let maxWidth: CGFloat
    var unitColor: Color? = nil
    var unitRatio: CGFloat = 0.16
    var tight = false

    var body: some View {
        let numberEms = max(wfEms(d.value), 0.6) * (tight ? 0.94 : 1)
        let unitEms = d.unit.isEmpty ? 0 : wfEms(d.unit) * unitRatio + 0.06
        let size = min(maxSize, maxWidth / (numberEms + unitEms))
        HStack(alignment: .lastTextBaseline, spacing: s.v(size * 0.05)) {
            Text(d.value)
                .font(s.font(size, .heavy))
                .tracking(tight ? -s.v(size * 0.04) : 0)
                .foregroundStyle(color)
            if !d.unit.isEmpty {
                Text(d.unit)
                    .font(s.font(max(10, size * unitRatio), .bold))
                    .foregroundStyle(unitColor ?? color)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

// MARK: - Punched shapes (holes cut clean through the face)

private struct WFTicketShape: Shape {
    let at: CGFloat
    let radius: CGFloat
    func path(in rect: CGRect) -> Path {
        let y = rect.minY + rect.height * at
        var holes = Path()
        holes.addEllipse(in: WFDraw.circle(CGPoint(x: rect.minX, y: y), radius))
        holes.addEllipse(in: WFDraw.circle(CGPoint(x: rect.maxX, y: y), radius))
        return Path(rect).subtracting(holes)
    }
}

private struct WFBinderShape: Shape {
    let y: CGFloat
    let dx: CGFloat
    let radius: CGFloat
    func path(in rect: CGRect) -> Path {
        var holes = Path()
        holes.addEllipse(in: WFDraw.circle(CGPoint(x: rect.midX - dx, y: rect.minY + y), radius))
        holes.addEllipse(in: WFDraw.circle(CGPoint(x: rect.midX + dx, y: rect.minY + y), radius))
        return Path(rect).subtracting(holes)
    }
}

/// Stamp outline: hole radius = short side × 0.024, spacing × 0.10, centers on the edge (Android perforatedStampPath).
private struct WFStampShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let short = min(w, h)
        let r = short * 0.024
        let spacing = short * 0.10
        var holes = Path()
        func along(_ len: CGFloat, skipEnds: Bool, _ place: (CGFloat) -> CGPoint) {
            let n = max(2, Int((len / spacing).rounded()))
            let step = len / CGFloat(n)
            for i in 0...n where !(skipEnds && (i == 0 || i == n)) {
                holes.addEllipse(in: WFDraw.circle(place(CGFloat(i) * step), r))
            }
        }
        along(w, skipEnds: false) { CGPoint(x: rect.minX + $0, y: rect.minY) }
        along(w, skipEnds: false) { CGPoint(x: rect.minX + $0, y: rect.maxY) }
        along(h, skipEnds: true) { CGPoint(x: rect.minX, y: rect.minY + $0) }
        along(h, skipEnds: true) { CGPoint(x: rect.maxX, y: rect.minY + $0) }
        return Path(rect).subtracting(holes)
    }
}

private struct WFAnnulus: Shape {
    let thickness: CGFloat
    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) / 2
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path()
        p.addEllipse(in: WFDraw.circle(c, r))
        p.addEllipse(in: WFDraw.circle(c, max(r - thickness, 0)))
        return p
    }
}

// MARK: - Pager

/// Vertical pages, one per face, turned with the Digital Crown. The page on screen is remembered per countdown.
struct WatchCountdownFacePager: View {
    let item: WatchCountdown
    let now: Date
    let isChinese: Bool
    @Binding var selection: WatchCountdownFaceStyle

    @Environment(\.locale) private var locale

    var body: some View {
        let data = WatchFaceData(item: item, now: now, isChinese: isChinese, locale: locale)
        let photo = WatchFacePhotoCache.photo(for: item)
        let styles = WatchCountdownFaceStyle.allCases
        let selectedIndex = styles.firstIndex(of: selection) ?? 0
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let full = CGSize(width: geo.size.width + insets.leading + insets.trailing,
                              height: geo.size.height + insets.top + insets.bottom)
            let scale = WFScale(u: max(min(full.width / 198, full.height / 242), 0.7))
            let top = max(insets.top, 26)
            TabView(selection: $selection) {
                ForEach(Array(styles.enumerated()), id: \.element) { index, style in
                    let frame = WFFrame(size: full, top: top, s: scale, active: index == selectedIndex)
                    page(style, data: data, photo: photo, frame: frame, near: abs(index - selectedIndex) <= 1)
                        .frame(width: full.width, height: full.height)
                        .clipped()
                        .ignoresSafeArea()
                        .tag(style)
                }
            }
            .tabViewStyle(.verticalPage)
            .ignoresSafeArea()
        }
        .background(Color.black.ignoresSafeArea())
    }

    @ViewBuilder
    private func page(_ style: WatchCountdownFaceStyle, data: WatchFaceData, photo: Image?, frame: WFFrame, near: Bool) -> some View {
        if !near {
            // Pages far from the one on screen stay a plain sheet until the crown brings them close.
            Color.black
        } else {
            switch style {
            case .cover: WFCoverFace(d: data, photo: photo, f: frame)
            case .postcard: WFPostcardFace(d: data, photo: photo, f: frame)
            case .sentence: WFSentenceFace(d: data, photo: photo, f: frame)
            case .month: WFMonthFace(d: data, photo: photo, f: frame)
            case .vinyl: WFVinylFace(d: data, photo: photo, f: frame)
            case .polaroid: WFPolaroidFace(d: data, photo: photo, f: frame)
            case .grid: WFGridFace(d: data, photo: photo, f: frame)
            case .ticket: WFTicketFace(d: data, photo: photo, f: frame)
            case .cutout: WFCutoutFace(d: data, photo: photo, f: frame)
            case .progress: WFProgressFace(d: data, photo: photo, f: frame)
            case .poster: WFPosterFace(d: data, photo: photo, f: frame)
            case .flip: WFFlipFace(d: data, photo: photo, f: frame)
            case .calendar: WFCalendarFace(d: data, photo: photo, f: frame)
            }
        }
    }
}

// MARK: - Cover: photo full-bleed, title / big count / date at the bottom

private struct WFCoverFace: View {
    let d: WatchFaceData
    let photo: Image?
    let f: WFFrame

    var body: some View {
        let s = f.s
        let lightBg = photo == nil && HomeCardPalette.forList(d.argb).isLight
        let ink: Color = lightBg ? HomeCardPalette.darkInk : .white
        ZStack {
            backdrop
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(d.title)
                    .font(s.font(15, .bold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(alignment: .firstTextBaseline, spacing: s.v(4)) {
                    if d.isPast {
                        Text(d.isChinese ? "已经" : "Since")
                            .font(s.font(13, .semibold))
                            .opacity(0.9)
                    }
                    Text(d.value)
                        .font(s.font(d.isToday ? 36 : 48, .heavy))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    if !d.unit.isEmpty && !d.isPast {
                        Text(d.unit).font(s.font(14, .semibold)).opacity(0.9)
                    } else if d.isPast {
                        Text(d.isChinese ? "天" : (abs(d.days) == 1 ? "day" : "days")).font(s.font(14, .semibold)).opacity(0.9)
                    }
                }
                if !d.coverDateLine.isEmpty {
                    Text(d.coverDateLine)
                        .font(s.font(12, .medium))
                        .opacity(0.78)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.top, s.v(2))
                }
            }
            .foregroundStyle(ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, s.v(12))
            .padding(.bottom, s.v(16))
            .frame(width: f.w, height: f.h)
        }
        .frame(width: f.w, height: f.h)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var backdrop: some View {
        if let photo {
            WFPhotoFill(image: photo)
                .overlay {
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.15), location: 0),
                        .init(color: .black.opacity(0.05), location: 0.40),
                        .init(color: .black.opacity(0.60), location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                }
        } else {
            let colors = HomeCardPalette.forList(d.argb).colors
            let compact = f.h < 220
            ZStack(alignment: .top) {
                LinearGradient(stops: [
                    .init(color: colors[0], location: 0),
                    .init(color: colors[1], location: 0.55),
                    .init(color: colors[2], location: 1),
                ], startPoint: .top, endPoint: .bottom)
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [Color.white.opacity(0.28), .clear], center: .center,
                                             startRadius: 0, endRadius: (compact ? 104 : 130) / 2))
                        .frame(width: compact ? 104 : 130, height: compact ? 104 : 130)
                    AppSymbol(d.icon)
                        .frame(width: compact ? 58 : 76, height: compact ? 58 : 76)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.22), radius: 3, x: 0, y: 6)
                }
                .padding(.top, f.top - (compact ? 14 : 10))
                .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - Postcard: letter paper, the photo is a perforated stamp

private struct WFPostcardFace: View {
    let d: WatchFaceData
    let photo: Image?
    let f: WFFrame

    var body: some View {
        let m = WFMaterial.get(.letterPaper, d.input)
        let pal = m.palette
        let s = f.s
        let message = d.leadText ?? d.title
        ZStack(alignment: .topLeading) {
            WFSurface(material: m)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: s.v(6)) {
                    if let target = d.target {
                        Text(d.isChinese ? "致 \(d.fullDate(target))" : "To \(d.fullDate(target))")
                            .font(s.font(10.5))
                            .foregroundStyle(pal.secondaryText.color)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                            .padding(.top, s.v(4))
                    }
                    Spacer(minLength: 0)
                    WFStamp(d: d, photo: photo, m: m, s: s)
                        .frame(width: s.v(46), height: s.v(57))
                }
                Spacer(minLength: s.v(4))
                Text(wfHighlighted(message, d.title, pal.accent.color))
                    .font(s.font(17, .semibold))
                    .foregroundStyle(pal.primaryText.color)
                    .lineSpacing(s.v(3))
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: s.v(4))
                WFNumberWithUnit(d: d, s: s, color: pal.primaryText.color, maxSize: 36, maxWidth: 165,
                                 unitColor: pal.secondaryText.color, unitRatio: 0.34)
            }
            .padding(.top, f.top + s.v(2))
            .padding(.leading, s.v(16))
            .padding(.trailing, s.v(12))
            .padding(.bottom, s.v(13))
            .frame(width: f.w, height: f.h, alignment: .topLeading)
        }
        .frame(width: f.w, height: f.h)
    }
}

private struct WFStamp: View {
    let d: WatchFaceData
    let photo: Image?
    let m: WFMaterial
    let s: WFScale

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let weight = WFSkin.weight
            ZStack {
                // Stamp paper, textured like the card but weaker; perforations are real holes.
                Canvas { ctx, size in
                    let rect = CGRect(origin: .zero, size: size)
                    ctx.fill(Path(rect), with: .linearGradient(
                        Gradient(colors: [.white, m.palette.stamp.color]),
                        startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                    WFDraw.texture(ctx, rect, m.params, weight, scale: 0.6)
                }
                .clipShape(WFStampShape())
                picture
                    .overlay(alignment: .top) {
                        LinearGradient(colors: [Color.black.opacity(0.12 * weight), .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: s.v(1.4))
                    }
                    .clipped()
                    .padding(w * 0.089)
            }
            .wfObjectShadow(WFStampShape(), material: m, extent: w)
        }
        .rotationEffect(.degrees(3))
    }

    @ViewBuilder
    private var picture: some View {
        if let photo {
            WFPhotoFill(image: photo)
        } else {
            ZStack {
                WFAccentBlock(d: d)
                AppSymbol(d.icon, size: s.v(18))
                    .foregroundStyle(WFAccentBlock.ink(d))
            }
        }
    }
}

// MARK: - Sentence: one quiet sentence on deep tinted paper

private struct WFSentenceFace: View {
    let d: WatchFaceData
    let photo: Image?
    let f: WFFrame

    var body: some View {
        let m = WFMaterial.get(.deep, d.input)
        let pal = m.palette
        let s = f.s
        let sentence = d.leadText.map { $0 + "\n" + d.countText } ?? d.sentenceText
        let highlight: Color = photo != nil
            ? WFColorMath.extrapolate(WFMaterial.get(.night, d.input).palette.accent, .white, 0.25).color
            : pal.accent.color
        let ink: Color = photo != nil ? .white : pal.primaryText.color
        let sub: Color = photo != nil ? Color.white.opacity(0.65) : pal.secondaryText.color
        let size: CGFloat = sentence.count <= 18 ? 21 : (sentence.count <= 36 ? 18 : 15)
        ZStack {
            WFSurface(material: m)
            if let photo {
                WFPhotoFill(image: photo)
                LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.72), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            VStack(alignment: .leading, spacing: s.v(8)) {
                Text(wfHighlighted(sentence, d.title, highlight))
                    .font(s.font(size, .semibold))
                    .lineSpacing(s.v(size * 0.3))
                    .foregroundStyle(ink)
                    .lineLimit(5)
                    .minimumScaleFactor(0.6)
                    .modifier(WFTextShadow(palette: pal, enabled: photo == nil))
                if !d.dateWeekday.isEmpty {
                    Text(d.dateWeekday)
                        .font(s.font(10.5))
                        .foregroundStyle(sub)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .padding(.horizontal, s.v(16))
            .padding(.top, f.top)
            .padding(.bottom, s.v(16))
            .frame(width: f.w, height: f.h, alignment: photo != nil ? .bottomLeading : .leading)
        }
        .frame(width: f.w, height: f.h)
    }
}

// MARK: - Month: accent block with the count, the target month below with the day circled by hand

private struct WFMonthFace: View {
    let d: WatchFaceData
    let photo: Image?
    let f: WFFrame

    var body: some View {
        let m = WFMaterial.get(.letterPaper, d.input)
        let s = f.s
        let blockH = f.h * 0.42
        ZStack(alignment: .top) {
            WFSurface(material: m)
            VStack(spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    header
                    VStack(alignment: .leading, spacing: 0) {
                        Text(d.title)
                            .font(s.font(14, .semibold))
                            .lineLimit(1)
                            .foregroundStyle(headInk)
                        WFNumberWithUnit(d: d, s: s, color: headInk, maxSize: 34, maxWidth: 170, unitRatio: 0.28)
                    }
                    .padding(.horizontal, s.v(14))
                    .padding(.bottom, s.v(6))
                }
                .frame(width: f.w, height: blockH)
                .clipped()
                if let target = d.target {
                    WFMonthGrid(d: d, target: target, pal: m.palette, s: s)
                        .padding(.horizontal, s.v(14))
                        .padding(.top, s.v(6))
                        .padding(.bottom, s.v(12))
                        .frame(maxHeight: .infinity)
                } else {
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(width: f.w, height: f.h)
    }

    private var headInk: Color { photo != nil ? .white : WFAccentBlock.ink(d) }

    @ViewBuilder
    private var header: some View {
        if let photo {
            WFPhotoFill(image: photo)
            LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.55), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        } else {
            WFAccentBlock(d: d)
        }
    }
}

private struct WFMonthGrid: View {
    let d: WatchFaceData
    let target: Date
    let pal: WFPalette
    let s: WFScale

    var body: some View {
        let cal = d.calendar
        let first = cal.date(from: cal.dateComponents([.year, .month], from: target)) ?? target
        let lead = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        let count = cal.range(of: .day, in: .month, for: target)?.count ?? 30
        let hitDay = cal.component(.day, from: target)
        let rows = Int(ceil(Double(lead + count) / 7))
        let narrow = cal.veryShortStandaloneWeekdaySymbols
        VStack(alignment: .leading, spacing: 0) {
            Text(d.yearMonth(target))
                .font(s.font(11, .semibold))
                .foregroundStyle(pal.primaryText.color)
                .padding(.bottom, s.v(3))
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(narrow.isEmpty ? "" : narrow[(cal.firstWeekday - 1 + i) % narrow.count])
                        .font(s.font(8.5))
                        .foregroundStyle(pal.secondaryText.color)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, s.v(1))
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { col in
                        cell(row * 7 + col - lead + 1, count: count, hit: hitDay)
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    private func cell(_ day: Int, count: Int, hit: Int) -> some View {
        let isHit = day == hit
        return ZStack {
            if isHit {
                // A hand-drawn ring: slightly oval, tilted, not quite centered.
                Ellipse()
                    .stroke(pal.accent.color, lineWidth: s.v(1.5))
                    .frame(width: s.v(21), height: s.v(16))
                    .rotationEffect(.degrees(-8))
                    .offset(x: s.v(0.4), y: -s.v(0.4))
            }
            if day >= 1 && day <= count {
                Text("\(day)")
                    .font(s.font(10, isHit ? .bold : .regular))
                    .foregroundStyle(isHit ? pal.accent.color : pal.primaryText.color)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Vinyl: a slowly turning record on the theme color, the photo is its label

private struct WFVinylFace: View {
    let d: WatchFaceData
    let photo: Image?
    let f: WFFrame

    var body: some View {
        let m = WFMaterial.get(.vinyl, d.input)
        let text = WFVinylEngine.textColors(WFVinylPalette(d.input))
        let s = f.s
        let diameter = min(s.v(112), f.h - f.top - s.v(76), f.w * 0.62)
        ZStack {
            WFSurface(material: m)
            if text.scrimAlpha > 0 {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0.48),
                    .init(color: text.scrimColor.color(text.scrimAlpha * 0.62), location: 0.66),
                    .init(color: text.scrimColor.color(text.scrimAlpha), location: 0.90),
                ], startPoint: .top, endPoint: .bottom)
            }
            VStack(spacing: 0) {
                WFRecord(d: d, photo: photo, m: m, diameter: max(diameter, s.v(60)), s: s, spinning: f.active)
                    .padding(.top, f.top + s.v(2))
                Spacer(minLength: s.v(2))
                Text(d.title)
                    .font(s.font(14, .semibold))
                    .foregroundStyle(text.title.color)
                    .lineLimit(1)
                    .shadow(color: text.shadowColor, radius: 0.55, x: 0, y: 0.6)
                WFNumberWithUnit(d: d, s: s, color: text.primary.color, maxSize: 34, maxWidth: 170, unitRatio: 0.32)
                    .shadow(color: text.shadowColor, radius: 0.55, x: 0, y: 0.6)
            }
            .padding(.horizontal, s.v(14))
            .padding(.bottom, s.v(12))
            .frame(width: f.w, height: f.h)
        }
        .frame(width: f.w, height: f.h)
    }
}

private struct WFRecord: View {
    let d: WatchFaceData
    let photo: Image?
    let m: WFMaterial
    let diameter: CGFloat
    let s: WFScale
    let spinning: Bool

    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        let vinyl = WFVinylPalette(d.input)
        let weight = WFSkin.weight
        let labelL = WFColorMath.oklch(d.input).l
        let labelBg = WFColorMath.deriveColor(d.input, labelL < 0.48 ? 0.20 : 0, 1)
        let disc = WFVinylBitmaps.disc(lit: vinyl.lit, points: diameter)
        let reflection = WFVinylBitmaps.reflection(highlight: vinyl.highlight)
        ZStack {
            // Two-layer static shadow: ambient + contact.
            Circle()
                .fill(Color(argb: 0xFF08080A).opacity(min(0.30 * weight, 1)))
                .offset(x: diameter * 0.012, y: diameter * 0.025)
                .blur(radius: diameter * 0.04 * 0.7)
            Circle()
                .fill(m.palette.shadow.color(0.45 * weight))
                .offset(x: diameter * 0.003, y: diameter * 0.005)
                .blur(radius: max(diameter * 0.006, 0.4))
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: dimmed || !spinning)) { context in
                let angle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 12) / 12 * 360
                platter(disc: disc, labelBg: labelBg)
                    .rotationEffect(.degrees(angle))
            }
            // The sheen stays put while the record turns underneath it.
            if let reflection {
                Image(decorative: reflection, scale: 1)
                    .resizable()
                    .clipShape(Circle())
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }

    private func platter(disc: CGImage?, labelBg: WFRGB) -> some View {
        ZStack {
            if let disc {
                Image(decorative: disc, scale: 1).resizable()
            } else {
                Circle().fill(Color(argb: 0xFF141414))
            }
            ZStack {
                labelBg.color
                if let photo { WFPhotoFill(image: photo) }
                Circle().stroke(Color.black.opacity(0.35), lineWidth: s.v(0.8))
            }
            .frame(width: diameter * 0.38, height: diameter * 0.38)
            .clipShape(Circle())
            Circle()
                .fill(Color(argb: 0xFF0A0A0C))
                .overlay { Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.5) }
                .frame(width: s.v(4.5), height: s.v(4.5))
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
    }
}

// MARK: - Polaroid: instant-film paper, the photo set into it, caption below

private struct WFPolaroidFace: View {
    let d: WatchFaceData
    let photo: Image?
    let f: WFFrame

    var body: some View {
        let m = WFMaterial.get(.photoPaper, d.input)
        let pal = m.palette
        let s = f.s
        let photoH = max(f.h * 0.62 - f.top - s.v(2), s.v(60))
        ZStack(alignment: .top) {
            WFSurface(material: m, rim: true)
            VStack(spacing: 0) {
                picture
                    .frame(height: photoH)
                    .clipShape(RoundedRectangle(cornerRadius: s.v(1.5)))
                    .overlay { WFPrintInset(s: s) }
                VStack(spacing: 0) {
                    Text(d.title)
                        .font(s.font(13, .medium))
                        .foregroundStyle(pal.primaryText.color)
                        .lineLimit(1)
                    WFNumberWithUnit(d: d, s: s, color: pal.primaryText.color, maxSize: 32, maxWidth: 165, unitRatio: 0.34)
                    if !d.dateWeekday.isEmpty {
                        Text(d.dateWeekday)
                            .font(s.font(10))
                            .foregroundStyle(pal.secondaryText.color)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.top, s.v(1))
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, s.v(8))
            }
            .padding(.horizontal, s.v(11))
            .padding(.top, f.top + s.v(2))
            .frame(width: f.w, height: f.h, alignment: .top)
        }
        .frame(width: f.w, height: f.h)
    }

    @ViewBuilder
    private var picture: some View {
        if let photo {
            WFPhotoFill(image: photo)
        } else {
            ZStack {
                WFAccentBlock(d: d)
                AppSymbol(d.icon, size: f.s.v(40))
                    .foregroundStyle(WFAccentBlock.ink(d))
            }
        }
    }
}

/// The photo sits a touch below the paper: inner shadow heaviest at the top, light at the sides,
/// a hairline of light along the bottom edge.
private struct WFPrintInset: View {
    let s: WFScale
    var body: some View {
        let k = WFSkin.weight
        ZStack {
            LinearGradient(colors: [.black.opacity(min(0.30 * k, 1)), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: s.v(4.5)).frame(maxHeight: .infinity, alignment: .top)
            LinearGradient(colors: [.black.opacity(min(0.13 * k, 1)), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: s.v(2.5)).frame(maxWidth: .infinity, alignment: .leading)
            LinearGradient(colors: [.clear, .black.opacity(min(0.13 * k, 1))], startPoint: .leading, endPoint: .trailing)
                .frame(width: s.v(2.5)).frame(maxWidth: .infinity, alignment: .trailing)
            Color.white.opacity(min(0.55 * k, 1)).frame(height: 1).frame(maxHeight: .infinity, alignment: .bottom)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Grid: one dot per day (or week / month), passed days are raised beads, the rest pressed wells

private struct WFGridFace: View {
    let d: WatchFaceData
    let photo: Image?
    let f: WFFrame

    var body: some View {
        let m = WFMaterial.get(.night, d.input)
        let pal = m.palette
        let s = f.s
        let ink: Color = photo != nil ? .white : pal.primaryText.color
        let gridRect = CGRect(x: s.v(14), y: f.top + s.v(22), width: f.w - s.v(28), height: max(f.h - f.top - s.v(22) - s.v(54), s.v(30)))
        ZStack(alignment: .topLeading) {
            WFSurface(material: m)
            if let photo { WFPhotoFill(image: photo) }
            WFGridDots(d: d, pal: pal, rect: gridRect, hasPhoto: photo != nil)
            Text(d.title)
                .font(s.font(14, .semibold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .modifier(WFTextShadow(palette: pal, enabled: photo == nil))
                .padding(.leading, s.v(14))
                .padding(.trailing, s.v(10))
                .padding(.top, f.top)
                .frame(width: f.w, alignment: .leading)
            WFNumberWithUnit(d: d, s: s, color: ink, maxSize: 32, maxWidth: 165,
                             unitColor: photo != nil ? Color.white.opacity(0.6) : pal.secondaryText.color, unitRatio: 0.32)
                .padding(.leading, s.v(16))
                .padding(.bottom, s.v(13))
                .frame(width: f.w, height: f.h, alignment: .bottomLeading)
        }
        .frame(width: f.w, height: f.h)
    }
}

private struct WFGridDots: View {
    let d: WatchFaceData
    let pal: WFPalette
    let rect: CGRect
    let hasPhoto: Bool

    var body: some View {
        // Past: every day from the event to today is lit. Future: first-seen → event, lit up to today.
        let end: Date? = d.isPast ? d.today : d.target
        let total = end.map { max(d.dayCount(from: d.start, to: $0), 1) } ?? 0
        let elapsed = d.target == nil ? 0 : (d.isPast ? total : total - min(max(d.days, 0), total))
        let step: Int = total <= 120 ? 1 : (total <= 7 * 156 ? 7 : 30)
        let cols: Int = total <= 120 ? (total > 63 ? 10 : 7) : (total <= 7 * 156 ? 13 : 12)
        let cells = min(max(Int(ceil(Double(total) / Double(step))), 0), 180)
        let lit = (d.ended || d.days <= 0) ? cells : min(elapsed / step, cells)
        let weight = WFSkin.weight
        let dotLit = pal.accent
        let dotLitHi = WFColorMath.extrapolate(dotLit, .white, 0.35)
        let dotEmpty = WFColorMath.deriveColor(pal.paper, -0.04, 1)
        Canvas { ctx, size in
            if hasPhoto { ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.66))) }
            guard cells > 0 else { return }
            let rows = Int(ceil(Double(cells) / Double(cols)))
            let pitch = min(rect.width / CGFloat(cols), rect.height / CGFloat(rows))
            let r = pitch * 0.36
            let ox = rect.minX + (rect.width - pitch * CGFloat(cols)) / 2
            for i in 0..<cells {
                let c = CGPoint(x: ox + CGFloat(i % cols) * pitch + pitch / 2,
                                y: rect.minY + CGFloat(i / cols) * pitch + pitch / 2)
                let dot = Path(ellipseIn: WFDraw.circle(c, r))
                if hasPhoto && i < lit {
                    // The passed cells cut through the veil and show the photo.
                    var clear = ctx
                    clear.blendMode = .clear
                    clear.fill(dot, with: .color(.black))
                    ctx.stroke(dot, with: .color(.white.opacity(0.85)), lineWidth: 1)
                } else if i < lit {
                    // Raised bead: contact shadow, lit dome, top-left glint.
                    ctx.fill(Path(ellipseIn: WFDraw.circle(CGPoint(x: c.x, y: c.y + r * 0.16), r)),
                             with: .color(pal.shadow.color(0.55 * weight)))
                    ctx.fill(dot, with: .radialGradient(
                        Gradient(colors: [dotLitHi.color, dotLit.color]),
                        center: CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.4), startRadius: 0, endRadius: r * 1.5))
                } else {
                    // Pressed well: darker floor, shadowed top wall, lit bottom lip.
                    ctx.fill(dot, with: .color(hasPhoto ? Color.white.opacity(0.12) : dotEmpty.color))
                    ctx.stroke(WFDraw.arc(center: c, radius: r, start: 180, sweep: 180),
                               with: .color(.black.opacity(min(0.35 * weight, 1))), lineWidth: r * 0.22)
                    ctx.stroke(WFDraw.arc(center: c, radius: r, start: 20, sweep: 140),
                               with: .color(.white.opacity(min(0.10 * weight, 1))), lineWidth: r * 0.14)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Ticket: printed paper, picture + title on top, tear line with real notches, the count below

private struct WFTicketFace: View {
    let d: WatchFaceData
    let photo: Image?
    let f: WFFrame

    let perforationAt: CGFloat = 0.66
    let imageShare: CGFloat = 0.60

    var body: some View {
        let m = WFMaterial.get(.printedPaper, d.input)
        let pal = m.palette
        let s = f.s
        let notch = s.v(9)
        let titleInk: Color = photo != nil ? .white : WFAccentBlock.ink(d)
        ZStack(alignment: .topLeading) {
            WFSurface(material: m, rim: true)
            VStack(spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    picture(s)
                    WFTicketImageShading(hasPhoto: photo != nil, s: s)
                    Text(d.title)
                        .font(s.font(16, .bold))
                        .foregroundStyle(titleInk)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, s.v(14))
                        .padding(.bottom, s.v(7))
                }
                .frame(width: f.w, height: f.h * imageShare)
                .clipped()
                Text(d.dateWeekday)
                    .font(s.font(9.5, .medium))
                    .foregroundStyle(pal.secondaryText.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, s.v(14))
                    .frame(width: f.w, height: f.h * (perforationAt - imageShare), alignment: .leading)
                WFNumberWithUnit(d: d, s: s, color: pal.primaryText.color, maxSize: 40, maxWidth: 150,
                                 unitColor: pal.secondaryText.color, unitRatio: 0.26)
                    .frame(width: f.w, height: f.h * (1 - perforationAt))
            }
            Canvas { ctx, size in
                let y = size.height * perforationAt
                let weight = WFSkin.weight
                let inset = notch + s.v(5)
                let dash = StrokeStyle(lineWidth: s.v(1), dash: [s.v(4), s.v(4)])
                var line = Path()
                line.move(to: CGPoint(x: inset, y: y + 0.6))
                line.addLine(to: CGPoint(x: size.width - inset, y: y + 0.6))
                ctx.stroke(line, with: .color(.white.opacity(min(0.60 * weight, 1))), style: dash)
                var dark = Path()
                dark.move(to: CGPoint(x: inset, y: y))
                dark.addLine(to: CGPoint(x: size.width - inset, y: y))
                ctx.stroke(dark, with: .color(pal.dash.color), style: dash)
                // Notch walls: shadowed upper wall, a highlight on the lower lip.
                let ring = notch + 0.7
                let shadow = GraphicsContext.Shading.color(pal.shadow.color(0.28 * weight))
                let hi = GraphicsContext.Shading.color(.white.opacity(min(0.75 * weight, 1)))
                ctx.stroke(WFDraw.arc(center: CGPoint(x: 0, y: y), radius: ring, start: 270, sweep: 90), with: shadow, lineWidth: 1.5)
                ctx.stroke(WFDraw.arc(center: CGPoint(x: 0, y: y), radius: ring, start: 0, sweep: 90), with: hi, lineWidth: 0.8)
                ctx.stroke(WFDraw.arc(center: CGPoint(x: size.width, y: y), radius: ring, start: 180, sweep: 90), with: shadow, lineWidth: 1.5)
                ctx.stroke(WFDraw.arc(center: CGPoint(x: size.width, y: y), radius: ring, start: 90, sweep: 90), with: hi, lineWidth: 0.8)
            }
            .allowsHitTesting(false)
        }
        .frame(width: f.w, height: f.h)
        .clipShape(WFTicketShape(at: perforationAt, radius: notch))
    }

    @ViewBuilder
    private func picture(_ s: WFScale) -> some View {
        if let photo {
            WFPhotoFill(image: photo)
        } else {
            ZStack {
                WFAccentBlock(d: d)
                AppSymbol(d.icon, size: s.v(30))
                    .foregroundStyle(WFAccentBlock.ink(d).opacity(0.85))
                    .padding(.top, f.top * 0.6)
                    .padding(.bottom, s.v(22))
            }
        }
    }
}

/// Inner shadow, bottom title gradient (photo only) and a light corner vignette over the ticket picture.
private struct WFTicketImageShading: View {
    let hasPhoto: Bool
    let s: WFScale
    var body: some View {
        let k = WFSkin.weight
        let a = min(0.12 * k, 1)
        let depth = s.v(3.5)
        ZStack {
            if hasPhoto {
                LinearGradient(stops: [.init(color: .clear, location: 0.55), .init(color: .black.opacity(0.40), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            LinearGradient(colors: [.black.opacity(a), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: depth).frame(maxHeight: .infinity, alignment: .top)
            LinearGradient(colors: [.clear, .black.opacity(a * 0.7)], startPoint: .top, endPoint: .bottom)
                .frame(height: depth).frame(maxHeight: .infinity, alignment: .bottom)
            LinearGradient(colors: [.black.opacity(a), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: depth).frame(maxWidth: .infinity, alignment: .leading)
            LinearGradient(colors: [.clear, .black.opacity(a)], startPoint: .leading, endPoint: .trailing)
                .frame(width: depth).frame(maxWidth: .infinity, alignment: .trailing)
            GeometryReader { geo in
                RadialGradient(stops: [.init(color: .clear, location: 0.55), .init(color: .black.opacity(min(0.08 * k, 1)), location: 1)],
                               center: .center, startRadius: 0, endRadius: hypot(geo.size.width, geo.size.height) * 0.5)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Cutout: the number cut through the letter paper, the theme color / photo underneath

private struct WFCutoutFace: View {
    let d: WatchFaceData
    let photo: Image?
    let f: WFFrame

    var body: some View {
        let m = WFMaterial.get(.letterPaper, d.input)
        let pal = m.palette
        let s = f.s
        let available = f.h - f.top - s.v(30) - s.v(18) - s.v(16)
        let byWidth = 170 / (max(wfEms(d.value), 0.6) * 0.96)
        let numberSize = min(100, byWidth, available / s.u / 1.05)
        ZStack(alignment: .topLeading) {
            WFSurface(material: m)
            VStack(alignment: .leading, spacing: 0) {
                Text(d.title)
                    .font(s.font(15, .semibold))
                    .foregroundStyle(pal.primaryText.color)
                    .lineLimit(1)
                if !d.dateWeekday.isEmpty {
                    Text(d.dateWeekday)
                        .font(s.font(10))
                        .foregroundStyle(pal.secondaryText.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.top, s.v(2))
                }
                Spacer(minLength: 0)
                WFCutoutNumber(text: d.value, size: s.v(max(numberSize, 24)), s: s, paper: m,
                               under: WFMaterial.get(.vinyl, d.input), photo: photo)
                if !d.unit.isEmpty {
                    Text(d.unit)
                        .font(s.font(14, .bold))
                        .foregroundStyle(pal.primaryText.color)
                        .lineLimit(1)
                        .padding(.leading, s.v(3))
                }
            }
            .padding(.top, f.top)
            .padding(.leading, s.v(16))
            .padding(.trailing, s.v(12))
            .padding(.bottom, s.v(13))
            .frame(width: f.w, height: f.h, alignment: .topLeading)
        }
        .frame(width: f.w, height: f.h)
    }
}

private struct WFCutoutNumber: View {
    let text: String
    let size: CGFloat
    let s: WFScale
    let paper: WFMaterial
    let under: WFMaterial
    let photo: Image?

    private func glyph(_ color: Color) -> some View {
        Text(text)
            .font(.system(size: size, weight: .black))
            .tracking(-size * 0.05)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(color)
    }

    var body: some View {
        let weight = WFSkin.weight
        glyph(.clear)
            .overlay {
                ZStack {
                    beneath
                    // Depth of the cut: the paper's upper-left wall throws a shadow into the hole…
                    paper.palette.shadow.color(0.55 * weight)
                        .mask {
                            ZStack {
                                Rectangle()
                                glyph(.black).offset(x: s.v(1.6), y: s.v(2.4)).blendMode(.destinationOut)
                            }
                            .compositingGroup()
                        }
                    // …the lower-right wall catches the light.
                    Color.white.opacity(min(0.45 * weight, 1))
                        .mask {
                            ZStack {
                                Rectangle()
                                glyph(.black).offset(x: -s.v(0.8), y: -s.v(1.1)).blendMode(.destinationOut)
                            }
                            .compositingGroup()
                        }
                }
                .mask { glyph(.black) }
            }
            .accessibilityLabel(Text(text))
    }

    @ViewBuilder
    private var beneath: some View {
        if let photo {
            WFPhotoFill(image: photo)
        } else {
            Canvas { ctx, size in
                let rect = CGRect(origin: .zero, size: size)
                let up = under.palette
                let weight = WFSkin.weight
                ctx.fill(Path(rect), with: .radialGradient(
                    Gradient(stops: [
                        .init(color: WFColorMath.extrapolate(up.paper, up.lit, weight).color, location: 0),
                        .init(color: up.paper.color, location: 0.6),
                        .init(color: WFColorMath.extrapolate(up.paper, up.shade, weight).color, location: 1),
                    ]),
                    center: CGPoint(x: size.width * 0.12, y: size.height * 0.10),
                    startRadius: 0, endRadius: max(hypot(size.width, size.height), 1)))
                WFDraw.texture(ctx, rect, under.params, weight)
            }
        }
    }
}

// MARK: - Progress: an inset ring groove with a lit fill

private struct WFProgressFace: View {
    let d: WatchFaceData
    let photo: Image?
    let f: WFFrame

    var body: some View {
        let m = WFMaterial.get(.letterPaper, d.input)
        let pal = m.palette
        let s = f.s
        let ring = min(s.v(104), f.h - f.top - s.v(78), f.w * 0.58)
        ZStack {
            WFSurface(material: m)
            VStack(spacing: 0) {
                Text(d.title)
                    .font(s.font(14, .semibold))
                    .foregroundStyle(pal.primaryText.color)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                Spacer(minLength: s.v(4))
                WFProgressRing(d: d, photo: photo, pal: pal, s: s)
                    .frame(width: max(ring, s.v(64)), height: max(ring, s.v(64)))
                Spacer(minLength: s.v(4))
                Text(story)
                    .font(s.font(10.5))
                    .lineSpacing(s.v(2))
                    .foregroundStyle(pal.secondaryText.color)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
            }
            .padding(.horizontal, s.v(16))
            .padding(.top, f.top)
            .padding(.bottom, s.v(12))
            .frame(width: f.w, height: f.h)
        }
        .frame(width: f.w, height: f.h)
    }

    private var story: String {
        guard let target = d.target else { return d.remainingText }
        let md = d.monthDay(target)
        if d.isPast { return d.isChinese ? "从 \(md) 到今天" : "From \(md) to today" }
        if d.days > 0 {
            return d.isChinese ? "从今天到 \(md)\n还有 \(d.days) 天"
                : "From today to \(md)\n\(d.days) \(d.days == 1 ? "day" : "days") to go"
        }
        return d.remainingText
    }
}

private struct WFProgressRing: View {
    let d: WatchFaceData
    let photo: Image?
    let pal: WFPalette
    let s: WFScale

    var body: some View {
        let weight = WFSkin.weight
        let groove = s.v(10)
        let inner = groove * 0.72
        let progress = d.target == nil ? 0 : d.progress
        let fill = pal.accent
        let fillLit = WFColorMath.extrapolate(fill, .white, 0.28)
        let fillDeep = WFColorMath.extrapolate(fill, .black, 0.12)
        let center: Color = photo != nil ? .white : pal.primaryText.color
        ZStack {
            if let photo {
                WFPhotoFill(image: photo)
                    .overlay(Color.black.opacity(0.35))
                    .clipShape(Circle())
                    .padding(groove + s.v(5))
            }
            // Groove: darker floor, inner shadow on the far wall, light on the near lip.
            WFAnnulus(thickness: groove)
                .fill(pal.edge.color
                        .shadow(.inner(color: pal.shadow.color(0.30 * weight), radius: s.v(1.1), x: s.v(0.9), y: s.v(1.6)))
                        .shadow(.inner(color: Color.white.opacity(min(0.55 * weight, 1)), radius: s.v(0.6), x: -s.v(0.6), y: -s.v(1.0))),
                      style: FillStyle(eoFill: true))
            if progress > 0 {
                let arc = Circle().inset(by: groove / 2).trim(from: 0, to: progress).rotation(.degrees(-90))
                arc.stroke(pal.shadow.color(0.22 * weight), style: StrokeStyle(lineWidth: inner, lineCap: .round))
                    .offset(y: s.v(1.2))
                arc.stroke(LinearGradient(colors: [fillLit.color, fill.color, fillDeep.color],
                                          startPoint: .topLeading, endPoint: .bottomTrailing),
                           style: StrokeStyle(lineWidth: inner, lineCap: .round))
                Circle().inset(by: groove / 2 - inner * 0.28).trim(from: 0, to: progress).rotation(.degrees(-90))
                    .stroke(Color.white.opacity(min(0.38 * weight, 1)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            }
            VStack(spacing: 0) {
                if d.isPast {
                    Text("\(-d.days)")
                        .font(s.font(28, .bold))
                        .foregroundStyle(center)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(d.isChinese ? "天已经过去" : (-d.days == 1 ? "day behind you" : "days behind you"))
                        .font(s.font(9.5))
                        .foregroundStyle(center.opacity(0.7))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                } else {
                    Text(d.target == nil ? "—" : "\(Int(progress * 100))%")
                        .font(s.font(28, .bold))
                        .foregroundStyle(center)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(d.isChinese ? "已走过" : "elapsed")
                        .font(s.font(9.5))
                        .foregroundStyle(center.opacity(0.7))
                }
            }
            .padding(.horizontal, groove + s.v(4))
        }
    }
}

// MARK: - Poster: the theme color itself, big type

private struct WFPosterFace: View {
    let d: WatchFaceData
    let photo: Image?
    let f: WFFrame

    var body: some View {
        let m = WFMaterial.get(.vinyl, d.input)
        let s = f.s
        let text = WFVinylEngine.textColors(WFVinylPalette(d.input),
                                            ys: photo != nil ? [0.55, 0.72, 0.90] : [0.18, 0.55, 0.88])
        let ink = text.primary.color
        let photoH = f.h * 0.42
        ZStack(alignment: .topLeading) {
            WFSurface(material: m)
            if text.scrimAlpha > 0 {
                LinearGradient(stops: [
                    .init(color: .clear, location: photo != nil ? 0.46 : 0.12),
                    .init(color: text.scrimColor.color(text.scrimAlpha * 0.68), location: 0.68),
                    .init(color: text.scrimColor.color(text.scrimAlpha), location: 0.92),
                ], startPoint: .top, endPoint: .bottom)
            }
            VStack(spacing: 0) {
                if let photo {
                    WFPhotoFill(image: photo)
                        .overlay { WFTicketImageShading(hasPhoto: false, s: s) }
                        .frame(width: f.w, height: photoH)
                        .wfObjectShadow(Rectangle(), material: m, extent: min(f.w, photoH), strength: 0.6)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(d.title)
                        .font(s.font(photo != nil ? 17 : 22, .bold))
                        .lineSpacing(s.v(2))
                        .foregroundStyle(ink)
                        .lineLimit(photo != nil ? 1 : 2)
                        .minimumScaleFactor(0.8)
                    if !d.dateWeekday.isEmpty {
                        Text(d.dateWeekday)
                            .font(s.font(10.5))
                            .foregroundStyle(text.secondary.color)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.top, s.v(3))
                    }
                    Spacer(minLength: 0)
                    WFNumberWithUnit(d: d, s: s, color: ink, maxSize: photo != nil ? 52 : 92, maxWidth: 168,
                                     unitRatio: 0.13, tight: true)
                }
                .shadow(color: text.shadowColor, radius: 0.55, x: 0, y: 0.6)
                .padding(.top, photo != nil ? s.v(8) : f.top + s.v(2))
                .padding(.leading, s.v(16))
                .padding(.trailing, s.v(12))
                .padding(.bottom, s.v(10))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: f.w, height: f.h)
        }
        .frame(width: f.w, height: f.h)
    }
}

// MARK: - Flip: split-flap board with real card leaves

private struct WFFlipFace: View {
    let d: WatchFaceData
    let photo: Image?
    let f: WFFrame

    var body: some View {
        let m = WFMaterial.get(.night, d.input)
        let pal = m.palette
        let tileM = WFMaterial.get(.vinyl, WFColorMath.deriveColor(pal.paper, 0.09, 1))
        let s = f.s
        let chars = Array(d.value.prefix(6))
        let nominal: CGFloat = chars.count <= 3 ? 40 : (chars.count == 4 ? 32 : 25)
        let gap: CGFloat = 4
        let unitW = d.unit.isEmpty ? 0 : wfEms(d.unit) * 12 + 4
        let fit = (170 - unitW - gap * CGFloat(max(chars.count - 1, 0))) / CGFloat(max(chars.count, 1))
        let tileW = max(min(nominal, fit), 16)
        let tileH = min(tileW * 1.5, 66)
        ZStack {
            WFSurface(material: m)
            if let photo {
                WFPhotoFill(image: photo)
                Color.black.opacity(0.5)
            }
            VStack(spacing: 0) {
                Text(d.title)
                    .font(s.font(14, .semibold))
                    .foregroundStyle(photo != nil ? Color.white : pal.primaryText.color)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .modifier(WFTextShadow(palette: pal, enabled: photo == nil))
                Spacer(minLength: s.v(4))
                HStack(alignment: .bottom, spacing: s.v(gap)) {
                    ForEach(Array(chars.enumerated()), id: \.offset) { i, ch in
                        WFFlipTile(ch: ch, index: i, width: s.v(tileW), height: s.v(tileH), s: s, m: m, tileM: tileM)
                    }
                    if !d.unit.isEmpty {
                        Text(d.unit)
                            .font(s.font(12, .semibold))
                            .foregroundStyle(photo != nil ? Color(argb: 0xFFD1D1D6) : pal.secondaryText.color)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.leading, s.v(2))
                            .padding(.bottom, s.v(3))
                    }
                }
                Spacer(minLength: s.v(4))
                if !d.dateWeekday.isEmpty {
                    Text(d.dateWeekday)
                        .font(s.font(10))
                        .foregroundStyle(photo != nil ? Color.white.opacity(0.55) : pal.secondaryText.color)
                        .multilineTextAlignment(.center)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .padding(.horizontal, s.v(12))
            .padding(.top, f.top + s.v(2))
            .padding(.bottom, s.v(14))
            .frame(width: f.w, height: f.h)
        }
        .frame(width: f.w, height: f.h)
    }
}

private struct WFFlipTile: View {
    let ch: Character
    let index: Int
    let width: CGFloat
    let height: CGFloat
    let s: WFScale
    let m: WFMaterial
    let tileM: WFMaterial

    var body: some View {
        let weight = WFSkin.weight
        let base = tileM.palette.paper
        let top = WFColorMath.extrapolate(base, tileM.palette.lit, 0.55 * weight)
        let low = WFColorMath.extrapolate(base, tileM.palette.shade, 0.9 * weight)
        let corner = s.v(6)
        let isCJK = (ch.unicodeScalars.first?.value ?? 0) > 0x2E80
        ZStack {
            Canvas { ctx, size in
                let half = size.height / 2
                // Upper leaf lit from above, lower leaf falling into shade.
                ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: half)),
                         with: .linearGradient(Gradient(colors: [top.color, base.color]),
                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: half)))
                ctx.fill(Path(CGRect(x: 0, y: half, width: size.width, height: half)),
                         with: .linearGradient(Gradient(colors: [base.color, low.color]),
                                               startPoint: CGPoint(x: 0, y: half), endPoint: CGPoint(x: 0, y: size.height)))
                WFDraw.texture(ctx, CGRect(origin: .zero, size: size), tileM.params, weight)
                ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 1)), with: .color(.white.opacity(min(0.16 * weight, 1))))
                ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(.black.opacity(min(0.30 * weight, 1))))
            }
            Text(String(ch))
                .font(.system(size: width * (isCJK ? 0.78 : 1.08), weight: .bold))
                .foregroundStyle(Color(argb: 0xFFF2F2F7))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .id(ch)
                .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity),
                                        removal: .move(edge: .bottom).combined(with: .opacity)))
            Canvas { ctx, size in
                let half = size.height / 2
                let band = s.v(4)
                // Hinge: shadow cast by the upper leaf, the split line, the highlight below it, pins at the edges.
                ctx.fill(Path(CGRect(x: 0, y: half - band, width: size.width, height: band)),
                         with: .linearGradient(Gradient(colors: [.clear, .black.opacity(min(0.22 * weight, 1))]),
                                               startPoint: CGPoint(x: 0, y: half - band), endPoint: CGPoint(x: 0, y: half)))
                ctx.fill(Path(CGRect(x: 0, y: half - 0.75, width: size.width, height: 1.5)), with: .color(.black.opacity(0.6)))
                ctx.fill(Path(CGRect(x: 0, y: half + 0.75, width: size.width, height: 0.6)), with: .color(.white.opacity(min(0.14 * weight, 1))))
                let pin = s.v(1.5)
                ctx.fill(Path(ellipseIn: WFDraw.circle(CGPoint(x: 0, y: half), pin)), with: .color(.black.opacity(0.55)))
                ctx.fill(Path(ellipseIn: WFDraw.circle(CGPoint(x: size.width, y: half), pin)), with: .color(.black.opacity(0.55)))
            }
            .allowsHitTesting(false)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .animation(.easeOut(duration: 0.26).delay(Double(index) * 0.06), value: ch)
        .wfObjectShadow(RoundedRectangle(cornerRadius: corner, style: .continuous), material: m, extent: min(width, height))
    }
}

// MARK: - Calendar: a tear-off sheet, binder holes punched through

private struct WFCalendarFace: View {
    let d: WatchFaceData
    let photo: Image?
    let f: WFFrame

    var body: some View {
        let m = WFMaterial.get(.letterPaper, d.input)
        let pal = m.palette
        let s = f.s
        let holeR = s.v(4)
        let holeY = s.v(10)
        let holeDX = s.v(28)
        let headInk: Color = photo != nil ? .white : WFAccentBlock.ink(d)
        let dayText = d.target.map { "\(d.calendar.component(.day, from: $0))" } ?? "—"
        ZStack(alignment: .top) {
            WFSurface(material: m)
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    header
                    HStack {
                        Text(d.target.map { d.yearText($0) } ?? "")
                        Spacer(minLength: 4)
                        Text(d.target.map { d.monthText($0) } ?? "")
                    }
                    .font(s.font(12, .semibold))
                    .foregroundStyle(headInk)
                    .lineLimit(1)
                    .padding(.horizontal, s.v(14))
                    .padding(.bottom, s.v(7))
                }
                .frame(width: f.w, height: f.h * 0.3)
                .clipped()
                Spacer(minLength: 0)
                Text(dayText)
                    .font(s.font(62, .bold))
                    .foregroundStyle(pal.primaryText.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(d.target.map { d.weekdayFull($0) } ?? "")
                    .font(s.font(11))
                    .foregroundStyle(pal.secondaryText.color)
                Spacer(minLength: 0)
                Text(d.title)
                    .font(s.font(13, .semibold))
                    .foregroundStyle(pal.primaryText.color)
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .padding(.horizontal, s.v(16))
                Text(d.remainingText)
                    .font(s.font(10.5))
                    .foregroundStyle(pal.secondaryText.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.top, s.v(2))
                    .padding(.bottom, s.v(12))
            }
            .frame(width: f.w, height: f.h)
            // Hole walls: the upper wall in shadow, the lower lip catching light.
            Canvas { ctx, size in
                let weight = WFSkin.weight
                for x in [size.width / 2 - holeDX, size.width / 2 + holeDX] {
                    let c = CGPoint(x: x, y: holeY)
                    let r = holeR + 0.6
                    ctx.stroke(WFDraw.arc(center: c, radius: r, start: 180, sweep: 180), with: .color(pal.shadow.color(0.30 * weight)), lineWidth: 1.6)
                    ctx.stroke(WFDraw.arc(center: c, radius: r, start: 0, sweep: 180), with: .color(.white.opacity(min(0.70 * weight, 1))), lineWidth: 0.8)
                }
            }
            .allowsHitTesting(false)
        }
        .frame(width: f.w, height: f.h)
        .clipShape(WFBinderShape(y: holeY, dx: holeDX, radius: holeR))
    }

    @ViewBuilder
    private var header: some View {
        if let photo {
            WFPhotoFill(image: photo)
            LinearGradient(stops: [.init(color: .clear, location: 0.4), .init(color: .black.opacity(0.45), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        } else {
            WFAccentBlock(d: d)
        }
    }
}
