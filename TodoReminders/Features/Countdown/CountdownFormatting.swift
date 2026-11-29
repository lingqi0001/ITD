import Foundation

/// Big number + unit shown on rows and on the detail card ("12" / "days", "Today" / "").
struct CountdownPhrase: Equatable {
    let value: String
    let unit: String
}

/// Countdown strings, same rules as Android CountdownRemaining(), countdownPhrase() and countdownDateLines().
enum CountdownFormat {
    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    private static func dayUnit(_ n: Int) -> String {
        n == 1 ? String(localized: "day") : String(localized: "days")
    }

    /// Trailing value of a list row. `target` is the row's display date (original date once ended).
    static func rowPhrase(target: Date?, ended: Bool, timeEnabled: Bool, now: Date = Date()) -> CountdownPhrase {
        guard let target else { return CountdownPhrase(value: "—", unit: "") }
        let days = CountdownStore.daysUntil(target, now: now)
        if ended && days < 0 { return CountdownPhrase(value: String(-days), unit: dayUnit(-days)) }
        if ended { return CountdownPhrase(value: String(localized: "Today"), unit: "") }
        if days > 0 { return CountdownPhrase(value: String(days), unit: dayUnit(days)) }
        if timeEnabled { return minutesPhrase(target: target, now: now) }
        return CountdownPhrase(value: String(localized: "Today"), unit: "")
    }

    static func rowPhrase(for item: CountdownItem, now: Date = Date()) -> CountdownPhrase {
        let ended = item.isEnded(now: now)
        return rowPhrase(target: item.displayDate(now: now), ended: ended, timeEnabled: item.reminder.timeEnabled, now: now)
    }

    /// Big value on the detail card.
    static func detailPhrase(for item: CountdownItem, now: Date = Date()) -> CountdownPhrase {
        guard let target = item.targetDate(now: now) ?? item.reminder.dueAt else { return CountdownPhrase(value: "—", unit: "") }
        let ended = item.isEnded(now: now)
        let days = CountdownStore.daysUntil(target, now: now)
        if ended && days < 0 { return CountdownPhrase(value: String(-days), unit: dayUnit(-days)) }
        if ended || (days == 0 && !item.reminder.timeEnabled) { return CountdownPhrase(value: String(localized: "Today"), unit: "") }
        if days > 0 { return CountdownPhrase(value: String(days), unit: dayUnit(days)) }
        return minutesPhrase(target: target, now: now)
    }

    private static func minutesPhrase(target: Date, now: Date) -> CountdownPhrase {
        let minutes = max(0, Int(target.timeIntervalSince(now) / 60))
        if minutes >= 60 { return CountdownPhrase(value: String(minutes / 60), unit: String(localized: "hr")) }
        return CountdownPhrase(value: String(minutes), unit: String(localized: "min"))
    }

    /// "December 31" or "15:00 · December 31" in the countdown's own time zone.
    static func shortDate(_ date: Date, withTime: Bool, timeZone: TimeZone) -> String {
        let day = date.formatted(Date.FormatStyle(timeZone: timeZone).month(.wide).day())
        guard withTime else { return day }
        return "\(clock(date, timeZone: timeZone)) · \(day)"
    }

    /// Row subtitle: the display date, or "No date".
    static func rowDate(for item: CountdownItem, now: Date = Date()) -> String {
        guard let d = item.displayDate(now: now) else { return String(localized: "No date") }
        return shortDate(d, withTime: item.reminder.timeEnabled, timeZone: item.reminder.timeZone)
    }

    /// Two balanced lines: "15:00 · December 31" / "2026 · Friday" (time omitted when unset).
    static func dateLines(for item: CountdownItem, now: Date = Date()) -> (String, String) {
        guard let target = item.targetDate(now: now) ?? item.reminder.dueAt else { return ("", "") }
        let tz = item.reminder.timeZone
        let first = shortDate(target, withTime: item.reminder.timeEnabled, timeZone: tz)
        let year = target.formatted(Date.FormatStyle(timeZone: tz).year())
        let weekday = target.formatted(Date.FormatStyle(timeZone: tz).weekday(.wide))
        return (first, "\(year) · \(weekday)")
    }

    /// Plain-text share: "Trip · 12 days\nDecember 31\n2026 · Friday".
    static func shareText(for item: CountdownItem, now: Date = Date()) -> String {
        let phrase = detailPhrase(for: item, now: now)
        let lines = dateLines(for: item, now: now)
        let head = phrase.unit.isEmpty ? "\(item.title) · \(phrase.value)" : "\(item.title) · \(phrase.value) \(phrase.unit)"
        return "\(head)\n\(lines.0)\n\(lines.1)"
    }

    /// Long target label for the details sheet ("Friday, December 31, 2026" / "Dec 31, 2026 at 15:00").
    static func targetLabel(for item: CountdownItem, now: Date = Date()) -> String {
        guard item.reminder.dateEnabled, let due = item.targetDate(now: now) ?? item.reminder.dueAt else {
            return String(localized: "No date")
        }
        let tz = item.reminder.timeZone
        if item.reminder.timeEnabled {
            return due.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: tz))
        }
        return due.formatted(Date.FormatStyle(date: .complete, time: .omitted, timeZone: tz))
    }

    static func repeatLabel(_ rule: ReminderRepeatRule?) -> String {
        guard let rule, rule.isActive else { return String(localized: "Never") }
        return rule.preset == .custom ? RepeatEngine.summary(rule) : rule.preset.title
    }

    private static func clock(_ date: Date, timeZone: TimeZone) -> String {
        clockFormatter.timeZone = timeZone
        return clockFormatter.string(from: date)
    }
}
