import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case reminders, calendar, countdown, timer, quadrant, courses

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .reminders: "Reminders"
        case .calendar: "Calendar"
        case .countdown: "Countdown"
        case .timer: "Timer"
        case .quadrant: "Quadrant"
        case .courses: "Timetable"
        }
    }

    var symbol: String {
        switch self {
        case .reminders: "checklist"
        // SF Symbols' dated page ("4.calendar"), like the system Calendar app icon.
        case .calendar: "\(Calendar.current.component(.day, from: Date())).calendar"
        case .countdown: "clock"
        case .timer: "stopwatch"
        case .quadrant: "square.grid.2x2"
        case .courses: "book"
        }
    }

    static let defaultOrder: [AppTab] = allCases

    static func ordered(from stored: String) -> [AppTab] {
        let parsed = stored.split(separator: ",").compactMap { AppTab(rawValue: String($0)) }
        var seen = Set<AppTab>()
        let unique = parsed.filter { seen.insert($0).inserted }
        let missing = defaultOrder.filter { !seen.contains($0) }
        return unique + missing
    }

    static func encodeOrder(_ tabs: [AppTab]) -> String {
        tabs.map(\.rawValue).joined(separator: ",")
    }
}
