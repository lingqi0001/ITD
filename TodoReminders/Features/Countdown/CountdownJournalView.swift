import SwiftUI
import UIKit

/// How the countdown page lays out its rows: the grouped list, or handwritten-looking notes on paper.
enum CountdownListStyle: String, CaseIterable {
    case list
    case journal

    static let storageKey = "countdown.listStyle"

    static func load() -> CountdownListStyle {
        UserDefaults.standard.string(forKey: storageKey).flatMap(CountdownListStyle.init(rawValue:)) ?? .list
    }

    static func save(_ style: CountdownListStyle) {
        UserDefaults.standard.set(style.rawValue, forKey: storageKey)
    }
}

/// Journal page colors: warm paper, slightly whiter notes, brown-black ink (Android CountdownJournalColors).
enum CountdownJournalColors {
    static func page(isDark: Bool) -> Color {
        Color(argb: isDark ? 0xFF1A1816 : 0xFFF6F2EA)
    }

    static func ink(isDark: Bool) -> Color {
        Color(argb: isDark ? 0xFFEDE6DC : 0xFF2B2623)
    }

    static func note(isDark: Bool) -> Color {
        Color(argb: isDark ? 0xFF2A2622 : 0xFFFFFDF8)
    }

    static func paperShadow(isDark: Bool) -> Color {
        Color(argb: 0xFF503C1E).opacity(isDark ? 0.55 : 0.20)
    }

    static func polaroidPaper(isDark: Bool) -> Color {
        isDark ? Color(argb: 0xFFEEE9E0) : Color.white
    }

    static func tape(isDark: Bool) -> Color {
        Color(argb: 0xFFFFD678).opacity(isDark ? 0.30 : 0.55)
    }
}

enum CountdownJournalMetrics {
    static let noteShape = UnevenRoundedRectangle(
        topLeadingRadius: 16, bottomLeadingRadius: 17,
        bottomTrailingRadius: 15, topTrailingRadius: 18, style: .continuous
    )
    static let printOverTop: CGFloat = 24
    static let printOverEnd: CGFloat = 14
    static let tapeOverTop: CGFloat = 10
    static let printSize = CGSize(width: 92, height: 108)
    static let printOffset = CGSize(width: 6, height: -14)
    static let printAngle = Angle.degrees(6)
    static let tapeSize = CGSize(width: 56, height: 16)
    static let tapeY: CGFloat = -7
    static let tapeAngle = Angle.degrees(-3)

    /// Each note sits a little differently: its own tilt and its own side margins, like notes stuck by hand.
    static let tilts: [Double] = [-0.8, 0.6, -0.4, 0.9, -0.6]
    static let startInsets: [CGFloat] = [6, 24, 2, 18, 10]
    static let endInsets: [CGFloat] = [14, 2, 20, 6, 12]

    static func tilt(for slot: Int) -> Double {
        let count = tilts.count
        let normalized = ((slot % count) + count) % count
        return tilts[normalized]
    }
}

struct CountdownJournalTone {
    let chip: Color
    let onChip: Color
    let number: Color
    let palette: CountdownStylePalette

    init(item: CountdownItem, isDark: Bool) {
        let palette = CountdownStylePalette(argb: item.resolvedArgb)
        self.palette = palette
        self.chip = palette.accent
        self.onChip = palette.onAccent
        self.number = isDark ? palette.accentOnDark : palette.accent
    }
}

func journalSortKey(_ item: CountdownItem, now: Date) -> TimeInterval {
    (item.targetDate(now: now) ?? Date.distantFuture).timeIntervalSince1970
}

/// Space above a note: a longer wait since the previous one leaves a bigger gap, up to 28 pt.
func journalSpaceAbove(previous: CountdownItem?, item: CountdownItem, now: Date) -> CGFloat {
    guard let previous,
          let a = previous.targetDate(now: now),
          let b = item.targetDate(now: now) else { return 0 }
    let days = b.timeIntervalSince(a) / 86_400
    return min(max(days / 6, 0), 28)
}

/// Opening line: how many things are coming within a month (Android CountdownJournalGreeting).
struct CountdownJournalGreeting: View {
    let upcoming: [CountdownItem]
    let now: Date

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let ink = CountdownJournalColors.ink(isDark: dark)
        let near = upcoming.filter { item in
            guard let target = item.targetDate(now: now) else { return false }
            return target.timeIntervalSince(now) <= 31 * 86_400
        }.count
        let accent = upcoming.first.map { CountdownJournalTone(item: $0, isDark: dark).number } ?? ink

        let attributed: AttributedString = {
            if near > 0 {
                let raw = String(localized: "CountdownJournal.greeting \(near)")
                var attr = AttributedString(raw)
                if let range = raw.range(of: #"\p{Nd}+"#, options: .regularExpression),
                   let attrRange = Range(range, in: attr) {
                    attr[attrRange].foregroundColor = accent
                }
                return attr
            } else {
                return AttributedString(String(localized: "CountdownJournal.quiet"))
            }
        }()

        Text(attributed)
            .font(.system(size: 27, weight: .bold))
            .lineSpacing(5)
            .tracking(-0.27)
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
            .padding(.bottom, 6)
            .padding(.horizontal, 10)
    }
}

struct CountdownJournalSectionTitle: View {
    let title: LocalizedStringKey

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let ink = CountdownJournalColors.ink(isDark: colorScheme == .dark)
        Text(title)
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(ink.opacity(0.75))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 10)
            .padding(.top, 22)
            .padding(.bottom, 2)
    }
}

/// Cache rendered 32×26 pt inline circle chip images so scrolling journal notes stays smooth.
@MainActor
private enum JournalChipImageCache {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(icon: String, chip: Color, onChip: Color, argbKey: UInt32, isDark: Bool, scale: CGFloat) -> UIImage? {
        let key = "\(icon)|\(argbKey)|\(isDark)|\(scale)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let content = ZStack {
            Circle()
                .fill(chip)
                .frame(width: 26, height: 26)
            AppSymbol(icon, size: 15)
                .foregroundStyle(onChip)
        }
        .frame(width: 26, height: 26)
        .padding(.trailing, 6)
        let renderer = ImageRenderer(content: content)
        renderer.scale = scale
        guard let rendered = renderer.uiImage else { return nil }
        cache.setObject(rendered, forKey: key)
        return rendered
    }
}

/// One countdown as a note on the journal page (Android CountdownJournalNote).
/// Used identically by list rows, the flying zoom snapshot, and the long-press lifted preview.
struct CountdownJournalNote: View {
    enum CoverSource {
        case automatic
        case fixed(UIImage?)
    }

    let item: CountdownItem
    let index: Int
    let now: Date
    var spaceAbove: CGFloat = 0
    var onPaperHeight: ((CGFloat) -> Void)? = nil
    var coverSource: CoverSource = .automatic

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let dark = colorScheme == .dark
        let ink = CountdownJournalColors.ink(isDark: dark)
        let tone = CountdownJournalTone(item: item, isDark: dark)
        let cover: UIImage? = switch coverSource {
        case .automatic:
            CountdownCoverStore.image(for: item.imagePath, maxPixel: 300)
        case .fixed(let image):
            image
        }
        let data = CountdownStyleData(item: item, now: now)
        let count = abs(data.days)

        let overTop: CGFloat = cover != nil ? CountdownJournalMetrics.printOverTop : (item.pinned ? CountdownJournalMetrics.tapeOverTop : 0)
        let overEnd: CGFloat = cover != nil ? CountdownJournalMetrics.printOverEnd : 0

        let sentenceText = buildSentence(data: data, count: count, tone: tone, ink: ink, hasCover: cover != nil, dark: dark)
        let meta = buildMeta(data: data)

        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                sentenceText
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !meta.isEmpty {
                    Text(meta)
                        .font(.system(size: 12.5))
                        .foregroundStyle(ink.opacity(0.55))
                        .padding(.top, 6)
                }
            }
            .padding(.leading, 18)
            .padding(.top, 16)
            .padding(.bottom, 16)
            .padding(.trailing, cover != nil ? 104 : 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CountdownJournalColors.note(isDark: dark), in: CountdownJournalMetrics.noteShape)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onPaperHeight?($0) }
            .shadow(color: CountdownJournalColors.paperShadow(isDark: dark), radius: 8, x: 0, y: 3)

            if let cover {
                // Small polaroid clipped over the top-trailing corner (drawn before tape).
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: CountdownJournalMetrics.printSize.height - 24)
                        .overlay {
                            Image(uiImage: cover)
                                .resizable()
                                .scaledToFill()
                        }
                        .clipped()
                }
                .padding(.top, 6)
                .padding(.horizontal, 6)
                .padding(.bottom, 18)
                .frame(width: CountdownJournalMetrics.printSize.width)
                .background(
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(CountdownJournalColors.polaroidPaper(isDark: dark))
                        .shadow(color: Color.black.opacity(0.22), radius: 5, x: 0, y: 2)
                )
                .rotationEffect(CountdownJournalMetrics.printAngle)
                .offset(x: (layoutDirection == .rightToLeft ? -1 : 1) * CountdownJournalMetrics.printOffset.width,
                        y: CountdownJournalMetrics.printOffset.height)
                .frame(maxWidth: .infinity, alignment: .topTrailing)
            }

            if item.pinned {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(CountdownJournalColors.tape(isDark: dark))
                    .frame(width: CountdownJournalMetrics.tapeSize.width, height: CountdownJournalMetrics.tapeSize.height)
                    .rotationEffect(CountdownJournalMetrics.tapeAngle)
                    .offset(y: CountdownJournalMetrics.tapeY)
                    .frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .padding(.top, overTop)
        .padding(.trailing, overEnd)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buildSentence(
        data: CountdownStyleData,
        count: Int,
        tone: CountdownJournalTone,
        ink: Color,
        hasCover: Bool,
        dark: Bool
    ) -> Text {
        let titleMarker = "\u{0002}"
        let langId = locale.language.languageCode?.identifier
        let useRelativeDayPhrase = langId == "zh" || langId == "ja" || langId == "ko"
        let isRelativeTomorrowOrDayAfter = useRelativeDayPhrase && !data.isToday && !data.ended && (data.days == 1 || data.days == 2)
        let pattern: String = {
            if data.target == nil {
                return titleMarker
            } else if data.isToday || data.days == 0 {
                return String(localized: "CountdownJournal.today \(titleMarker)")
            } else if data.ended || data.days < 0 {
                // "First met was" / "2 days ago": break before the count when the title leads, never "was 2" on
                // one line (Android CountdownJournal.kt).
                var p = String(localized: "CountdownJournal.past \(count) \(titleMarker)")
                if let t = p.range(of: titleMarker),
                   let n = p.range(of: #"\p{Nd}+"#, options: .regularExpression),
                   t.lowerBound < n.lowerBound, n.lowerBound > p.startIndex {
                    let space = p.index(before: n.lowerBound)
                    if p[space] == " " { p.replaceSubrange(space..<n.lowerBound, with: "\n") }
                }
                return p
            } else if useRelativeDayPhrase && count == 1 {
                return String(localized: "CountdownFace.sentenceTomorrow \(titleMarker)")
            } else if useRelativeDayPhrase && count == 2 {
                return String(localized: "CountdownFace.sentenceDayAfter \(titleMarker)")
            } else {
                return String(localized: "CountdownJournal.future \(count) \(titleMarker)")
            }
        }()

        // Find the title marker and the localized number run before substituting the title text,
        // so digits inside `item.title` can never collide with `count`.
        let titleRange = pattern.range(of: titleMarker)
        let numberRange: Range<String.Index>? = (data.target != nil && !data.isToday && data.days != 0 && !isRelativeTomorrowOrDayAfter)
            ? pattern.range(of: #"\p{Nd}+"#, options: .regularExpression)
            : nil

        enum Segment {
            case plain(String)
            case number(String)
            case title
        }

        var tokens: [(Range<String.Index>, Segment)] = []
        if let titleRange { tokens.append((titleRange, .title)) }
        if let numberRange { tokens.append((numberRange, .number(String(pattern[numberRange])))) }
        tokens.sort { $0.0.lowerBound < $1.0.lowerBound }

        var parts: [Segment] = []
        var cursor = pattern.startIndex
        for (range, segment) in tokens {
            if cursor < range.lowerBound {
                parts.append(.plain(String(pattern[cursor..<range.lowerBound])))
            }
            parts.append(segment)
            cursor = range.upperBound
        }
        if cursor < pattern.endIndex {
            parts.append(.plain(String(pattern[cursor..<pattern.endIndex])))
        }

        var result = Text("")
        if !hasCover,
           let chipImage = JournalChipImageCache.image(
               icon: item.icon,
               chip: tone.chip,
               onChip: tone.onChip,
               argbKey: item.resolvedArgb,
               isDark: dark,
               scale: displayScale
           ) {
            result = result + Text(Image(uiImage: chipImage).renderingMode(.original)).baselineOffset(-5.5)
        }

        for (idx, part) in parts.enumerated() {
            switch part {
            case .plain(let s):
                result = result + Text(s)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(ink)
            case .number(let s):
                result = result + Text(s)
                    .font(.system(size: 34, weight: .heavy))
                    .tracking(-0.68)
                    .foregroundColor(tone.number)
            case .title:
                let isZh = langId == "zh"
                let prevChar: Character? = idx > 0 ? {
                    if case .plain(let s) = parts[idx - 1] { return s.last }
                    return nil
                }() : nil
                let nextChar: Character? = idx + 1 < parts.count ? {
                    if case .plain(let s) = parts[idx + 1] { return s.first }
                    return nil
                }() : nil
                let lead = (isZh && needsZhBoundarySpace(prevChar, item.title.first)) ? " " : ""
                let trail = (isZh && needsZhBoundarySpace(item.title.last, nextChar)) ? " " : ""
                if !lead.isEmpty {
                    result = result + Text(lead).font(.system(size: 17, weight: .medium)).foregroundColor(ink)
                }
                result = result + Text(item.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(ink)
                if !trail.isEmpty {
                    result = result + Text(trail).font(.system(size: 17, weight: .medium)).foregroundColor(ink)
                }
            }
        }
        return result
    }

    private func buildMeta(data: CountdownStyleData) -> String {
        guard let target = data.target else { return "" }
        let formatted = target.formatted(Date.FormatStyle(date: .complete, time: .omitted, timeZone: data.timeZone).locale(locale))
        if !data.isToday && (data.ended || data.days < 0) {
            return String(localized: "Since \(formatted)")
        }
        return formatted
    }
}
