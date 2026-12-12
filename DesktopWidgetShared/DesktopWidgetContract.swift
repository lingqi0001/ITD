import Foundation

// Shared by the app and extension. Keep this file independent of app stores and SwiftUI.
enum DesktopWidgetKind: String, Codable, CaseIterable {
    case countdown, countdownList, agenda, course, timerShortcut, interval, quadrant, reminders

    var widgetKind: String { "com.todo.app.desktop.\(rawValue)" }
    var takesSelection: Bool { [.countdown, .timerShortcut, .interval, .reminders].contains(self) }
    var singletonID: String {
        switch self {
        case .countdownList: "w:countdowns"
        case .agenda: "w:agenda"
        case .course: "w:course"
        case .quadrant: "w:quadrant"
        default: ""
        }
    }
    var prefix: String {
        switch self {
        case .countdown: "w:countdown:"
        case .timerShortcut: "w:timer:"
        case .interval: "w:interval:"
        case .reminders: "w:reminders:"
        default: singletonID
        }
    }
    func cardID(_ selection: String? = nil) -> String {
        takesSelection ? prefix + (selection ?? "") : singletonID
    }
    /// The kind's own in-app card colors, used whenever no user card is available (never plain grey).
    var defaultBackground: DesktopWidgetBackground {
        switch self {
        case .countdown, .countdownList: DesktopWidgetBackground(colors: [0xFFF8D174, 0xFFF2BF5C, 0xFFE8AA44])
        case .agenda: DesktopWidgetBackground(colors: [0xFFF59C9C, 0xFFEE8486, 0xFFE36C6E])
        case .course: DesktopWidgetBackground(colors: [0xFF9FE3B3, 0xFF8CD8A1, 0xFF71C789], centerX: 0.25)
        case .timerShortcut, .interval: DesktopWidgetBackground(colors: [0xFF7AC6FC, 0xFF65B6F2, 0xFF4E9FE7])
        // The matrix is a plain white sheet, like the in-app quadrant cards.
        case .quadrant: DesktopWidgetBackground(colors: [0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF])
        // A plain sheet too: the list color only marks the title and the check rings.
        case .reminders: DesktopWidgetBackground(colors: [0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF])
        }
    }
}

struct DesktopWidgetBackground: Codable, Equatable {
    var colors: [UInt32]
    var centerX: Double = 0.28
    /// Relative filename in the App Group, never an app-sandbox absolute path.
    var coverFile: String? = nil
}

struct DesktopWidgetRow: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var subtitle: String = ""
    var symbol: String = ""
    var argb: UInt32 = 0xFF0A84FF
    var start: Date? = nil
    var end: Date? = nil
    var allDay: Bool = false
    var value: String = ""
    var unit: String = ""
    var progress: Double? = nil
    var durationSeconds: Double? = nil
    var round: Int? = nil
    var rounds: Int? = nil
    var stage: Int? = nil
    var stages: Int? = nil
    var dateText: String? = nil
    var isPinned: Bool? = nil
    var isRepeating: Bool? = nil
    var completionToken: String? = nil
    var checked: Bool? = nil
    var isReadOnly: Bool? = nil

    // A second tap on a stale timeline must never advance the next occurrence.
    static func occurrence(created: Date, due: Date?) -> String {
        func millis(_ date: Date) -> String { String(Int64((date.timeIntervalSince1970 * 1000).rounded())) }
        return millis(created) + "/" + (due.map(millis) ?? "-")
    }

    func isCurrent(at date: Date) -> Bool {
        guard !allDay, let start, let end else { return false }
        return start <= date && date < end
    }
}

/// Domain decisions and localized phrases are projected by the app's existing builders.
/// Feature views consume these values; they must not invent a second recurrence or timer engine.
struct DesktopWidgetState: Codable, Equatable {
    var date: Date
    var status: String = "empty"
    var title: String = ""
    var subtitle: String = ""
    var value: String = ""
    var unit: String = ""
    var progress: Double? = nil
    var start: Date? = nil
    var end: Date? = nil
    var remainingSeconds: Double? = nil
    var rows: [DesktopWidgetRow] = []
    var background: DesktopWidgetBackground? = nil
    var currentRowIndex: Int? = nil
    var phaseProgress: Double? = nil
    var totalSeconds: Double? = nil
    /// App-formatted date retains the selected item's time zone and time-enabled rules.
    var dateText: String? = nil
    var isRepeating: Bool? = nil
    /// The selected list's own color (reminders widget title).
    var accent: UInt32? = nil
}

struct DesktopWidgetCard: Codable, Equatable, Identifiable {
    /// Exactly the existing HomeWidgetKind id, including an imported countdown's full id.
    var id: String
    var kind: DesktopWidgetKind
    var title: String
    var symbol: String
    var background: DesktopWidgetBackground
    var states: [DesktopWidgetState]
    var validUntil: Date? = nil

    func state(at date: Date) -> DesktopWidgetState? {
        states.last { $0.date <= date } ?? states.first
    }
}

struct DesktopWidgetSnapshot: Codable, Equatable {
    static let currentVersion = 1
    var schemaVersion: Int = DesktopWidgetSnapshot.currentVersion
    var generatedAt: Date
    var validUntil: Date
    var timeZoneIdentifier: String
    var localeIdentifier: String
    var cards: [DesktopWidgetCard]

    func card(kind: DesktopWidgetKind, selectedID: String?) -> DesktopWidgetCard? {
        // A deleted or wrong-kind selection stays missing; never silently choose another user's item.
        let id = kind.takesSelection ? selectedID : kind.singletonID
        guard let id else { return nil }
        return cards.first { $0.id == id && $0.kind == kind }
    }
}

enum DesktopWidgetLoadResult {
    case ready(DesktopWidgetSnapshot)
    case unavailable, missing, incompatible, corrupt
}

enum DesktopWidgetSchedule {
    /// Calendar arithmetic preserves local midnights across DST changes.
    static func projectionDates(now: Date, calendar: Calendar, days: Int = 7) -> [Date] {
        var dates = [now]
        // Timed phrases get regular projections for the first day, subject to WidgetKit scheduling.
        let firstQuarter = (floor(now.timeIntervalSince1970 / 900) + 1) * 900
        for index in 0..<96 { dates.append(Date(timeIntervalSince1970: firstQuarter + Double(index) * 900)) }
        let start = calendar.startOfDay(for: now)
        for offset in 1...max(days, 1) {
            if let date = calendar.date(byAdding: .day, value: offset, to: start) { dates.append(date) }
        }
        return Array(Set(dates)).sorted()
    }

    static let maxTimelineStates = 118

    static func timelineDates(card: DesktopWidgetCard?, now: Date, validUntil: Date) -> [Date] {
        let candidates = (card?.states.map(\.date) ?? []) + [validUntil]
        // Keep the complete projection in the entry but bound each delivered timeline.
        return [now] + Array(Array(Set(candidates.filter { $0 > now && $0 < validUntil })).sorted().prefix(maxTimelineStates)) + [validUntil]
    }

    /// When WidgetKit should ask for the next timeline: at expiry, or — if the projection was capped —
    /// at the last delivered state so the remaining projection is picked up instead of freezing.
    static func reloadDate(card: DesktopWidgetCard?, now: Date, validUntil: Date) -> Date {
        let future = Array(Set((card?.states.map(\.date) ?? []).filter { $0 > now && $0 < validUntil })).sorted()
        guard future.count > maxTimelineStates else { return validUntil }
        return future[maxTimelineStates - 1]
    }
}

struct DesktopWidgetRoute: Equatable, Identifiable {
    static let scheme = "todo-widget"
    var kind: DesktopWidgetKind
    /// Full card id, not a raw reminder id. URLComponents preserves colons and non-ASCII ids.
    var cardID: String?
    var id: String { kind.rawValue + ":" + (cardID ?? "") }

    var selection: String? {
        guard kind.takesSelection, let cardID, cardID.hasPrefix(kind.prefix) else { return nil }
        let value = String(cardID.dropFirst(kind.prefix.count))
        return value.isEmpty ? nil : value
    }

    var url: URL? {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = kind.rawValue
        if let cardID { components.queryItems = [URLQueryItem(name: "id", value: cardID)] }
        return components.url
    }

    init(kind: DesktopWidgetKind, cardID: String? = nil) { self.kind = kind; self.cardID = cardID }

    init?(url: URL) {
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              c.scheme?.lowercased() == Self.scheme, c.user == nil, c.password == nil, c.port == nil,
              c.path.isEmpty, c.fragment == nil,
              let host = c.host, let kind = DesktopWidgetKind.allCases.first(where: { $0.rawValue.lowercased() == host.lowercased() }),
              (c.queryItems ?? []).allSatisfy({ $0.name == "id" }),
              (c.queryItems ?? []).count <= 1 else { return nil }
        let cardID = c.queryItems?.first?.value
        self.init(kind: kind, cardID: cardID)
        if kind.takesSelection && selection == nil { return nil }
        if !kind.takesSelection && cardID != nil && cardID != kind.singletonID { return nil }
    }
}
