import Foundation

struct WatchListsSnapshot: Codable, Sendable {
    var version: UInt64
    var lists: [WatchReminderList]
    /// Optional so snapshots cached by earlier Watch builds remain readable.
    var countdowns: [WatchCountdown]? = nil
    var calendarEntries: [WatchCalendarEntry]? = nil
    var calendarWindow: WatchCalendarWindow? = nil
    var courses: [WatchCourseOccurrence]? = nil
    var timerState: WatchTimerSyncState? = nil
    var tabOrder: [String]? = nil
}

struct WatchTimerPresetPayload: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id: String
    var title: String
    var seconds: Int
    var icon: String
    var paletteID: String? = nil
    var dialStyleID: String? = nil
}

struct WatchIntervalSegmentPayload: Codable, Equatable, Hashable, Sendable {
    var title: String
    var seconds: Int
    var kindRaw: String
}

struct WatchIntervalPresetPayload: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id: String
    var title: String
    var segments: [WatchIntervalSegmentPayload]
}

struct WatchTimerSyncState: Codable, Equatable, Sendable {
    var updatedAtMs: Int64
    var styleID: String
    var paletteID: String
    var countdownPresets: [WatchTimerPresetPayload]? = nil
    var intervalPresets: [WatchIntervalPresetPayload]? = nil

    var countdownPhase: String
    var countdownTitle: String
    var countdownConfiguredSeconds: Int
    var countdownRemainingMs: Int64
    var countdownEndAtMs: Int64

    var stopwatchRunning: Bool
    var stopwatchBaseMs: Int64
    var stopwatchStartedAtMs: Int64? = nil
    var stopwatchLapsMs: [Int64] = []

    var intervalStatus: String
    var intervalTitle: String
    var intervalSegments: [WatchIntervalSegmentPayload] = []
    var intervalIndex: Int = 0
    var intervalRemainingMs: Int64 = 0
    var intervalEndAtMs: Int64 = 0
}

struct WatchCourseOccurrence: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var courseId: String
    var name: String
    var teacher: String
    var room: String
    var colorArgb: UInt32
    var startAt: Date
    var endAt: Date
    var day: Date
    var isPastelColor: Bool? = nil
}

struct WatchCalendarWindow: Codable, Equatable, Sendable {
    var start: Date
    var end: Date
}

struct WatchCountdown: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id: String
    var title: String
    var targetDate: Date?
    var ended: Bool
    var timeEnabled: Bool
    var timeZoneIdentifier: String
    var colorArgb: UInt32
    var icon: String
    var dateLabel: String
    var yearWeekdayLabel: String
    var coverData: Data?
    var pinned: Bool? = nil
}

enum WatchCalendarEntryKind: String, Codable, Equatable, Hashable, Sendable {
    case event, reminder, countdown
}

struct WatchCalendarEntry: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id: String
    /// Start of the local day on which this entry appears.
    var day: Date
    var kind: WatchCalendarEntryKind
    var title: String
    var meta: String
    var isCompleted: Bool = false
    var calendarColorArgb: UInt32 = 0xFF65B6F2
    var countdownID: String? = nil
}

struct WatchListSection: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id: String
    var title: String
}

struct WatchReminderList: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id: String
    var name: String
    var colorArgb: UInt32
    var icon: String
    var showCompleted: Bool
    var rows: [WatchReminderRow]
    /// Built-in smart-list kind; nil for a regular reminder list.
    var smartListKind: String? = nil
    /// Non-nil when this list mirrors an external Apple Reminders account (e.g. "iCloud", "Exchange").
    var externalAccountID: String? = nil
    var externalAccountTitle: String? = nil
    var isAppleReadOnly: Bool? = nil
    var sections: [WatchListSection]? = nil

    var isSmartList: Bool { smartListKind != nil }
    var isCompletedSmartList: Bool { smartListKind == "completed" }
    var isExternal: Bool { externalAccountTitle != nil }
    var isReadOnly: Bool { isAppleReadOnly == true }

    var incompleteCount: Int { rows.filter { $0.parentID == nil && !$0.completed }.count }
    var displayedCount: Int { isCompletedSmartList ? rows.filter { $0.completed }.count : incompleteCount }

    var firstIncompleteTitle: String? {
        if isCompletedSmartList { return rows.first(where: { $0.completed })?.title }
        return rows.first { $0.parentID == nil && !$0.completed }?.title
    }

    var latestItemTitle: String? {
        if isCompletedSmartList { return rows.last(where: { $0.completed })?.title }
        return rows.last { $0.parentID == nil && !$0.completed }?.title
    }

    func visibleRows(showingCompleted: Bool) -> [WatchReminderRow] {
        guard !showingCompleted else { return rows }
        let completedParents = Set(rows.filter { $0.parentID == nil && $0.completed }.map(\.id))
        return rows.filter { row in
            !row.completed && !completedParents.contains(row.parentID ?? "")
        }
    }
}

struct WatchReminderRow: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id: String
    var parentID: String? = nil
    /// The real iPhone list that owns this reminder when shown in a smart list.
    var sourceListID: String? = nil
    var title: String
    var completed: Bool
    var dueAt: Date? = nil
    /// `Quadrant.rawValue` on the iPhone (importantUrgent, importantNotUrgent, urgentNotImportant, neither).
    /// Optional so snapshots cached by earlier Watch builds remain readable.
    var quadrant: String? = nil
    var notes: String? = nil
    var url: String? = nil
    var dateEnabled: Bool? = nil
    var timeEnabled: Bool? = nil
    var flagged: Bool? = nil
    var urgent: Bool? = nil
    var priority: Int? = nil
    var sectionID: String? = nil
    var tags: [String]? = nil
}

struct WatchListRequest: Codable, Sendable {
    enum Action: String, Codable, Sendable { case refresh, add, toggle, update, addSubtask, delete, indent, outdent, timerSync }

    var action: Action
    var calendarMonth: Date? = nil
    var listID: String? = nil
    var targetListID: String? = nil
    var targetParentID: String? = nil
    var row: WatchReminderRow? = nil
    var timerState: WatchTimerSyncState? = nil
}

enum WatchListsMessage {
    static let snapshot = "chrono.watch.lists.snapshot"
    static let request = "chrono.watch.lists.request"
    static let accepted = "chrono.watch.lists.accepted"
}
