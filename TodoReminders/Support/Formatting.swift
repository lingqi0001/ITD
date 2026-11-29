import Foundation

/// Apple Reminders style date strings used by rows and section headers.
enum ReminderFormatting {
    /// "Today", "Tomorrow, 9:00 AM", "Friday", "12/3/26, 8:30 PM"… in the reminder's own time zone.
    /// Returns nil when the reminder has no date.
    static func dueText(_ r: Reminder, now: Date = Date()) -> String? {
        guard let due = r.effectiveDueAt else { return nil }
        let tz = r.timeZone
        let day = relativeDay(due, timeZone: tz, now: now)
        guard r.timeEnabled else { return day }
        let clock = time(due, timeZone: tz)
        return String(localized: "\(day), \(clock)")
    }

    /// "Today, 3:41 PM" / "Yesterday, 9:02 AM" / "11/20/26, 6:00 PM" in the current time zone.
    static func completedText(_ date: Date) -> String {
        let day = relativeDay(date, timeZone: .current)
        let clock = time(date, timeZone: .current)
        return String(localized: "\(day), \(clock)")
    }

    /// Relative day name: Today / Tomorrow / Yesterday, weekday name within the next six days,
    /// otherwise a short numeric date.
    static func relativeDay(_ date: Date, timeZone: TimeZone = .current, now: Date = Date()) -> String {
        var cal = Calendar.current
        cal.timeZone = timeZone
        let diff = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: date)).day ?? 0
        switch diff {
        case 0: return String(localized: "Today")
        case 1: return String(localized: "Tomorrow")
        case -1: return String(localized: "Yesterday")
        case 2...6: return date.formatted(Date.FormatStyle(timeZone: timeZone).weekday(.wide))
        default: return date.formatted(Date.FormatStyle(date: .numeric, time: .omitted, timeZone: timeZone))
        }
    }

    /// Section header for a calendar day (Scheduled list): "Today", "Tomorrow", "Mon, Dec 1", "Jan 4, 2027".
    static func dayHeader(_ day: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        let diff = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: day)).day ?? 0
        switch diff {
        case 0: return String(localized: "Today")
        case 1: return String(localized: "Tomorrow")
        case -1: return String(localized: "Yesterday")
        default:
            if cal.component(.year, from: day) == cal.component(.year, from: now) {
                return day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            }
            return day.formatted(date: .abbreviated, time: .omitted)
        }
    }

    static func time(_ date: Date, timeZone: TimeZone = .current) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone))
    }
}
