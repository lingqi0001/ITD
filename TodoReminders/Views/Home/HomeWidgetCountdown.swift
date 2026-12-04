import SwiftUI
import UIKit

// Countdown widgets on the home grid (Android HomeWidgetCountdown.kt): one countdown (own or imported) in any of
// the eight footprints, and the upcoming-countdowns list. Pastel list-card gradient from the countdown's color
// (HomeWidgetSurface), cover photo on the large sizes; foreground ink flips to dark on light backgrounds.

// MARK: - Phrases

private enum CountdownWidgetText {
    /// "23 days" / "5 days ago" / "Today" / "3 hr", like the row / detail phrase (Android countdownWidgetPhrase).
    /// `compact` uses a one-letter unit for the tight list cells.
    static func phrase(_ item: CountdownItem, now: Date, compact: Bool = false) -> CountdownPhrase {
        let ended = item.isEnded(now: now)
        guard let target = item.displayDate(now: now) else { return CountdownPhrase(value: "—", unit: "") }
        let days = CountdownStore.daysUntil(target, now: now)
        func dayUnit(_ n: Int, future: Bool) -> String {
            if compact { return String(localized: "widget.unit.d", defaultValue: "d") }
            if future {
                return n == 1
                    ? String(localized: "widget.unit.dayLeft", defaultValue: "day")
                    : String(localized: "widget.unit.daysLeft", defaultValue: "days")
            }
            return n == 1 ? String(localized: "day ago") : String(localized: "days ago")
        }
        if ended && days < 0 { return CountdownPhrase(value: String(-days), unit: dayUnit(-days, future: false)) }
        if ended || (days == 0 && !item.reminder.timeEnabled) {
            return CountdownPhrase(value: String(localized: "Today"), unit: "")
        }
        if days > 0 { return CountdownPhrase(value: String(days), unit: dayUnit(days, future: true)) }
        let minutes = max(0, Int(target.timeIntervalSince(now) / 60))
        if minutes >= 60 {
            return CountdownPhrase(
                value: String(minutes / 60),
                unit: compact
                    ? String(localized: "widget.unit.h", defaultValue: "h")
                    : String(localized: "widget.unit.hr", defaultValue: "hr")
            )
        }
        return CountdownPhrase(
            value: String(minutes),
            unit: compact
                ? String(localized: "widget.unit.m", defaultValue: "m")
                : String(localized: "widget.unit.min", defaultValue: "min")
        )
    }

    static func title(_ item: CountdownItem) -> String {
        let t = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? String(localized: "Countdown") : item.title
    }

    /// Progress toward the target: from the previous repeat (or creation) to the next occurrence.
    static func progress(_ item: CountdownItem, now: Date) -> Double {
        if item.isEnded(now: now) { return 1 }
        guard let target = item.targetDate(now: now) else { return 0 }
        let day: TimeInterval = 86_400
        var start = item.reminder.createdAt
        if item.isRepeating {
            let cal = Calendar.current
            let targetDay = cal.startOfDay(for: target)
            let prev = CountdownStore.occurrenceDays(
                of: item,
                from: targetDay.addingTimeInterval(-400 * day),
                to: targetDay.addingTimeInterval(-day)
            ).max()
            if let prev { start = max(start, prev) }
        }
        if start >= target { start = target.addingTimeInterval(-30 * day) }
        let total = target.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(start) / total))
    }

    /// Shrinks the big number as it gets longer so it never overflows its slot (3+ digits get smaller).
    static func numberSize(_ value: String, base: CGFloat) -> CGFloat {
        switch value.count {
        case ...2: return base
        case 3: return base * 0.9
        case 4: return base * 0.78
        case 5: return base * 0.66
        default: return base * 0.56
        }
    }
}

// MARK: - Pieces

/// Big number plus a small unit; digits switch to bitmap digits in the pixel skin. If the pair is still too wide
/// for its slot, the number (never the unit) steps down until it fits.
private struct CountdownWidgetNumber: View {
    let phrase: CountdownPhrase
    let base: CGFloat
    var unitSize: CGFloat = 12
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        let fs = CountdownWidgetText.numberSize(phrase.value, base: base)
        ViewThatFits(in: .horizontal) {
            row(fs)
            row(fs * 0.84)
            row(fs * 0.7)
            row(fs * 0.58)
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ fs: CGFloat) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 3) {
            Text(phrase.value)
                .font(.system(size: fs, weight: .bold))
                .foregroundStyle(ink.primary)
                .lineLimit(1)
                .fixedSize()
            if !phrase.unit.isEmpty {
                Text(phrase.unit)
                    .font(.system(size: unitSize, weight: .semibold))
                    .foregroundStyle(ink.unit)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

/// Symbol on a translucent circle.
private struct CountdownWidgetBadge: View {
    let systemName: String
    let diameter: CGFloat
    let iconSize: CGFloat
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: iconSize, weight: .semibold))
            .foregroundStyle(ink.primary)
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(ink.badgeBg))
            .accessibilityHidden(true)
    }
}

private struct CountdownWidgetTitle: View {
    let text: String
    var size: CGFloat = 15
    var lines: Int = 1
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(ink.primary)
            .lineLimit(lines)
            .truncationMode(.tail)
    }
}

private struct CountdownWidgetCaption: View {
    let text: String
    var dim: Bool = false
    var size: CGFloat = 12
    var lines: Int = 1
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(dim ? ink.dim : ink.sub)
            .lineLimit(lines)
            .truncationMode(.tail)
    }
}

private struct CountdownWidgetProgressBar: View {
    let progress: Double
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(ink.track)
                Capsule().fill(ink.primary)
                    .frame(width: geo.size.width * min(1, max(0, progress)))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

// MARK: - Single countdown

/// One countdown (own or imported) on the home grid, for any of the 8 footprints.
struct CountdownHomeWidget: View {
    let item: CountdownItem
    let size: HomeCardSize
    let now: Date
    @Environment(\.homeCardInk) private var ink

    private var large: Bool { size.h >= 2 && size.w >= 2 }

    var body: some View {
        let cover = CountdownCoverStore.image(for: item.imagePath, maxPixel: large ? 900 : 500)
        HomeWidgetSurface(argb: item.resolvedArgb, cover: cover, transparent: item.isTransparent) {
            CountdownHomeWidgetContent(item: item, size: size, now: now)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CountdownHomeWidgetContent: View {
    let item: CountdownItem
    let size: HomeCardSize
    let now: Date
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        let phrase = CountdownWidgetText.phrase(item, now: now)
        let date = CountdownFormat.rowDate(for: item, now: now)
        let title = CountdownWidgetText.title(item)
        if size.w == 1 && size.h == 1 {
            // 1×1: icon in the corner, big day count at the bottom.
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: item.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ink.primary)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                CountdownWidgetNumber(phrase: phrase, base: 30, unitSize: 11)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(10)
        } else if size.w == 1 {
            // 1×2: icon, title, number, date stacked.
            VStack(alignment: .leading, spacing: 0) {
                CountdownWidgetBadge(systemName: item.icon, diameter: 28, iconSize: 14)
                CountdownWidgetTitle(text: title, size: 13, lines: 3)
                    .padding(.top, 8)
                Spacer(minLength: 0)
                CountdownWidgetNumber(phrase: phrase, base: 30, unitSize: 11)
                CountdownWidgetCaption(text: date, dim: true, size: 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(10)
        } else if size.h == 1 && size.w >= 4 {
            // 4×1: badge, title + progress + date, number.
            HStack(spacing: 0) {
                CountdownWidgetBadge(systemName: item.icon, diameter: 34, iconSize: 16)
                VStack(alignment: .leading, spacing: 5) {
                    CountdownWidgetTitle(text: title)
                    CountdownWidgetProgressBar(progress: CountdownWidgetText.progress(item, now: now))
                    CountdownWidgetCaption(text: date)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 10)
                .padding(.trailing, 12)
                CountdownWidgetNumber(phrase: phrase, base: 34)
                    .layoutPriority(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        } else if size.h == 1 {
            // 2×1 / 3×1: title and date on the left, big number on the right.
            let wide = size.w >= 3
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        if wide {
                            Image(systemName: item.icon)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(ink.primary)
                                .accessibilityHidden(true)
                        }
                        CountdownWidgetTitle(text: title, size: wide ? 15 : 14, lines: wide ? 1 : 2)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 4) {
                        if !wide {
                            Image(systemName: item.icon)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(ink.sub)
                                .accessibilityHidden(true)
                        }
                        CountdownWidgetCaption(text: date, size: wide ? 12 : 11)
                        if item.isRepeating {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(ink.sub)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                CountdownWidgetNumber(phrase: phrase, base: wide ? 34 : 30, unitSize: 11)
                    .layoutPriority(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        } else {
            // 2×2 / 3×2 / 4×2: photo (or gradient) card with title, large number, date and description.
            let wide = size.w >= 3
            let lines = CountdownFormat.dateLines(for: item, now: now)
            let dateText = wide && !lines.0.isEmpty ? "\(lines.0) · \(lines.1)" : (lines.0.isEmpty ? date : lines.0)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    CountdownWidgetBadge(systemName: item.icon, diameter: 26, iconSize: 13)
                    CountdownWidgetTitle(text: title, size: 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if item.hasDescription {
                    CountdownWidgetCaption(text: item.descriptionText, dim: true, size: 12, lines: wide ? 2 : 1)
                        .padding(.top, 4)
                }
                Spacer(minLength: 0)
                CountdownWidgetNumber(phrase: phrase, base: wide ? 54 : 46, unitSize: 14)
                if size.w >= 4 {
                    CountdownWidgetProgressBar(progress: CountdownWidgetText.progress(item, now: now))
                        .padding(.top, 4)
                        .padding(.bottom, 6)
                }
                CountdownWidgetCaption(text: dateText, size: 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(14)
        }
    }
}

// MARK: - Upcoming list

/// Small dot in the countdown's own color, ringed in white so it reads on the card.
private struct CountdownWidgetDot: View {
    let item: CountdownItem
    var diameter: CGFloat = 10
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        Circle()
            .fill(item.badgeColor)
            .overlay { Circle().strokeBorder(ink.primary, lineWidth: 1.5) }
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }
}

private struct CountdownWidgetListRow: View {
    let item: CountdownItem
    let now: Date
    let showDate: Bool
    let height: CGFloat

    var body: some View {
        HStack(spacing: 8) {
            CountdownWidgetDot(item: item)
            CountdownWidgetTitle(text: CountdownWidgetText.title(item), size: 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showDate {
                CountdownWidgetCaption(text: CountdownFormat.rowDate(for: item, now: now), dim: true, size: 12)
            }
            CountdownWidgetNumber(phrase: CountdownWidgetText.phrase(item, now: now, compact: true), base: 17, unitSize: 11)
                .layoutPriority(1)
        }
        .frame(height: height)
        .accessibilityElement(children: .combine)
    }
}

private struct CountdownWidgetListEmpty: View {
    let compact: Bool
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "timer")
                .font(.system(size: compact ? 18 : 24, weight: .semibold))
                .foregroundStyle(ink.sub)
            Text(compact ? String(localized: "None") : String(localized: "No upcoming countdowns"))
                .font(.system(size: compact ? 12 : 13, weight: .medium))
                .foregroundStyle(ink.sub)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(8)
    }
}

/// Upcoming countdowns (pinned first, then soonest), as many as fit the footprint. Own countdowns that are not
/// hidden, plus imported rows the user pinned (the Countdown tab's Pinned section).
struct CountdownListHomeWidget: View {
    let size: HomeCardSize
    let now: Date

    @Environment(\.homeWidgetData) private var data
    @EnvironmentObject private var countdownStore: CountdownStore

    private var upcoming: [CountdownItem] {
        let own = data.countdowns.filter { countdownStore.showHidden || !countdownStore.isHidden($0.id) }
        let pinnedImported = data.imported.map(\.item).filter(\.pinned)
        return (own + pinnedImported)
            .compactMap { c -> (CountdownItem, Date)? in
                guard !c.isEnded(now: now), let target = c.targetDate(now: now) else { return nil }
                return (c, target)
            }
            .sorted { a, b in
                if a.0.pinned != b.0.pinned { return a.0.pinned }
                return a.1 < b.1
            }
            .map(\.0)
    }

    var body: some View {
        HomeWidgetSurface(argb: CountdownPalette.orangeArgb) {
            CountdownListWidgetContent(upcoming: upcoming, size: size, now: now)
        }
    }
}

private struct CountdownListWidgetContent: View {
    let upcoming: [CountdownItem]
    let size: HomeCardSize
    let now: Date
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        if size.w == 1 && size.h == 1 {
            // 1×1: the nearest countdown.
            if let first = upcoming.first {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 5) {
                        CountdownWidgetDot(item: first, diameter: 8)
                        CountdownWidgetTitle(text: CountdownWidgetText.title(first), size: 12)
                    }
                    Spacer(minLength: 0)
                    CountdownWidgetNumber(phrase: CountdownWidgetText.phrase(first, now: now), base: 30, unitSize: 11)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(10)
            } else {
                CountdownWidgetListEmpty(compact: true)
            }
        } else if upcoming.isEmpty {
            if size.h == 1 {
                CountdownWidgetListEmpty(compact: false)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    header(count: 0)
                    CountdownWidgetListEmpty(compact: false)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        } else if size.h == 1 && size.w >= 4 {
            // 4×1: up to four cells side by side.
            let shown = Array(upcoming.prefix(4))
            HStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { i in
                    if i > 0 {
                        Rectangle()
                            .fill(i < shown.count ? ink.divider : Color.clear)
                            .frame(width: 0.5)
                    }
                    Group {
                        if i < shown.count {
                            let item = shown[i]
                            VStack(alignment: .leading, spacing: 0) {
                                HStack(spacing: 5) {
                                    CountdownWidgetDot(item: item, diameter: 8)
                                    CountdownWidgetTitle(text: CountdownWidgetText.title(item), size: 12)
                                }
                                Spacer(minLength: 0)
                                CountdownWidgetNumber(
                                    phrase: CountdownWidgetText.phrase(item, now: now, compact: true),
                                    base: 24, unitSize: 11
                                )
                            }
                        } else {
                            Color.clear
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
        } else if size.h == 1 {
            // 2×1 (3×1): two rows.
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                ForEach(Array(upcoming.prefix(2))) { item in
                    CountdownWidgetListRow(item: item, now: now, showDate: size.w >= 3, height: 28)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        } else {
            // Tall sizes: header and as many rows as fit.
            VStack(alignment: .leading, spacing: 4) {
                header(count: upcoming.count)
                GeometryReader { geo in
                    let rowH: CGFloat = 28
                    let count = max(1, Int(geo.size.height / rowH))
                    VStack(spacing: 0) {
                        ForEach(Array(upcoming.prefix(count))) { item in
                            CountdownWidgetListRow(item: item, now: now, showDate: size.w >= 3, height: rowH)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "timer")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(ink.primary)
                .accessibilityHidden(true)
            CountdownWidgetTitle(text: String(localized: "Countdowns"), size: 15)
                .frame(maxWidth: .infinity, alignment: .leading)
            if count > 0 {
                CountdownWidgetCaption(text: String(count), size: 13)
            }
        }
    }
}

// MARK: - "Add to Reminders Home"

/// Adds a countdown to the Reminders home grid. A calendar event row is pinned into Countdowns first, so the
/// widget keeps working whatever its calendar filter or the 180-day horizon.
@MainActor
enum CountdownHomeWidgetAdd {
    static func request(itemId: String, eventId: String? = nil, countdowns: CountdownStore) {
        if let eventId {
            HomeWidgetBridge.requestAddEvent(eventId, countdowns: countdowns)
        } else {
            HomeWidgetBridge.requestAdd(HomeWidgetKind.countdown.id(itemId))
        }
    }
}

/// Menu / toolbar button: "Add to Reminders Home".
struct CountdownAddToHomeButton: View {
    let itemId: String
    var eventId: String? = nil
    @EnvironmentObject private var countdownStore: CountdownStore

    var body: some View {
        Button {
            CountdownHomeWidgetAdd.request(itemId: itemId, eventId: eventId, countdowns: countdownStore)
        } label: {
            Label(HomeWidgetStrings.addToHome, systemImage: HomeWidgetStrings.addToHomeSymbol)
        }
    }
}
