import SwiftUI

/// Built-in smart lists, same ids and match rules as Android smartListMatches().
enum SmartListKind: String, CaseIterable, Identifiable, Hashable {
    case today, scheduled, all, flagged, urgent, completed

    var id: String { rawValue }

    static let defaultOrder: [SmartListKind] = [.today, .scheduled, .all, .flagged, .urgent, .completed]

    var title: String {
        switch self {
        case .today: String(localized: "Today")
        case .scheduled: String(localized: "Scheduled")
        case .all: String(localized: "All")
        case .flagged: String(localized: "Flagged")
        case .urgent: String(localized: "Urgent")
        case .completed: String(localized: "Completed")
        }
    }

    var systemImage: String {
        switch self {
        case .today: "calendar"
        case .scheduled: "calendar"
        case .all: "tray.fill"
        case .flagged: "flag.fill"
        case .urgent: "alarm.fill"
        case .completed: "checkmark"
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
