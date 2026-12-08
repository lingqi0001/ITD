import SwiftUI

/// Built-in smart lists, same ids and match rules as Android smartListMatches().
enum SmartListKind: String, CaseIterable, Identifiable, Hashable {
    case today, scheduled, all, flagged, urgent, completed

    var id: String { rawValue }

    static let defaultOrder: [SmartListKind] = [.today, .scheduled, .all, .flagged, .urgent, .completed]

    var title: String {
        switch self {
        case .today: String(localized: "Today")
        case .scheduled: String(localized: "SmartList.Upcoming")
        case .all: String(localized: "All")
        case .flagged: String(localized: "Starred")
        case .urgent: String(localized: "Urgent")
        case .completed: String(localized: "Completed")
        }
    }

    var englishTitle: String {
        switch self {
        case .today: "Today"
        case .scheduled: "Upcoming"
        case .all: "All"
        case .flagged: "Starred"
        case .urgent: "Urgent"
        case .completed: "Completed"
        }
    }

    var cardColors: [Color] {
        let values: [UInt32]
        switch self {
        case .today: values = [0xFF7AC6FC, 0xFF65B6F2, 0xFF4E9FE7]
        case .scheduled: values = [0xFFF59C9C, 0xFFEE8486, 0xFFE36C6E]
        case .all: values = [0xFF686D73, 0xFF575C62, 0xFF44484E]
        case .flagged: values = [0xFFF8CA97, 0xFFF2BA81, 0xFFEAA56A]
        case .urgent: values = [0xFFF193B4, 0xFFEB7EA3, 0xFFE1658C]
        case .completed: values = [0xFFA8B0B7, 0xFF969EA6, 0xFF818991]
        }
        return values.map { Color(argb: $0) }
    }

    var cardArgb: UInt32 {
        switch self {
        case .today: 0xFF7AC6FC
        case .scheduled: 0xFFF59C9C
        case .all: 0xFF686D73
        case .flagged: 0xFFF8CA97
        case .urgent: 0xFFF193B4
        case .completed: 0xFFA8B0B7
        }
    }

    /// Closest SF Symbol to SmartListGlyph, for places that need a symbol name
    /// (pixel skin, empty states). The home cards and list icons draw SmartListGlyph instead.
    var systemImage: String {
        switch self {
        case .today: "sun.max.fill"
        case .scheduled: "clock.fill"
        case .all: "square.stack.fill"
        case .flagged: "star.fill"
        case .urgent: "bell.fill"
        case .completed: "checkmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .today: Color(argb: 0xFF0A84FF)
        case .scheduled: Color(argb: 0xFFFF3B30)
        case .all: Color(argb: 0xFF5B626A)
        case .flagged: Color(argb: 0xFFFF9500)
        case .urgent: Color(argb: 0xFFFF2D55)
        case .completed: Color(argb: 0xFF5C6B73)
        }
    }

    /// Completed shows no count on the home card.
    var showsCount: Bool { self != .completed }

    func matches(_ r: Reminder, now: Date = Date()) -> Bool {
        // Deleted in Apple Reminders: shown only in its own list until the user decides.
        if r.externalRemoved { return false }
        switch self {
        case .today:
            guard !r.completed, r.dateEnabled, let due = r.dueAt else { return false }
            var cal = Calendar.current
            cal.timeZone = r.timeZone
            return cal.startOfDay(for: due) <= Calendar.current.startOfDay(for: now)
        case .scheduled: return !r.completed && r.dateEnabled && r.dueAt != nil
        case .all: return !r.completed
        case .flagged: return !r.completed && r.flagged
        case .urgent: return !r.completed && r.urgent
        case .completed: return r.completed
        }
    }
}

/// Visibility preference stored by Android's smart_lists_prefs.
struct SmartListPreference: Codable, Equatable, Hashable, Identifiable {
    var id: String
    var isVisible: Bool
}

/// A reminder plus the list it lives in (used by smart lists and search).
struct ReminderRef: Identifiable, Hashable {
    let listId: String
    let reminder: Reminder
    var id: String { reminder.id }
}
