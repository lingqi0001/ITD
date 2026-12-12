import AppIntents
import SwiftUI
import WidgetKit

protocol DesktopSelectionIntent: WidgetConfigurationIntent {
    static var desktopKind: DesktopWidgetKind { get }
    var selectedCardID: String? { get }
    var showsCover: Bool { get }
    var showsUpcoming: Bool { get }
    var showsTitle: Bool { get }
    var showsTitleIcon: Bool { get }
    var showsItemIcons: Bool { get }
    var usesCenteredLayout: Bool { get }
}

extension DesktopSelectionIntent {
    /// Only widgets whose items can carry a photo expose a switch for this.
    var showsCover: Bool { true }
    /// Only the course widget lets its small size opt into a list of later classes.
    var showsUpcoming: Bool { false }
    /// The top-left title; widgets that draw one expose a switch for it.
    var showsTitle: Bool { true }
    /// The icon beside the top-left title; widgets that draw one expose a switch for it.
    var showsTitleIcon: Bool { false }
    /// Per-row icons in list widgets (countdown list); separate from the title icon.
    var showsItemIcons: Bool { true }
    /// Only the countdown widget lets the user switch between standard and centered layouts.
    var usesCenteredLayout: Bool { false }
}

enum DesktopEntryStatus: Equatable { case ready, selectItem, deleted, openApp, expired, unavailable }

struct DesktopWidgetEntry: TimelineEntry {
    var date: Date
    var kind: DesktopWidgetKind
    var card: DesktopWidgetCard?
    var status: DesktopEntryStatus
    var route: DesktopWidgetRoute
    var showsCover = true
    var showsUpcoming = false
    var showsTitle = true
    var showsTitleIcon = false
    var showsItemIcons = true
    var usesCenteredLayout = false
    var state: DesktopWidgetState? { card?.state(at: date) }
}

struct DesktopWidgetProvider<Intent: DesktopSelectionIntent>: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DesktopWidgetEntry { Self.example(at: Date()) }

    func snapshot(for configuration: Intent, in context: Context) async -> DesktopWidgetEntry {
        if context.isPreview { return Self.example(at: Date()) }
        return entry(configuration, now: Date()).entry
    }

    func timeline(for configuration: Intent, in context: Context) async -> Timeline<DesktopWidgetEntry> {
        let now = Date()
        let (first, expires) = entry(configuration, now: now)
        guard first.status == .ready, let expires else {
            // Nothing to project: look again later in case the app has exported since.
            return Timeline(entries: [first], policy: .after(now.addingTimeInterval(30 * 60)))
        }
        let entries = DesktopWidgetSchedule.timelineDates(card: first.card, now: now, validUntil: expires).map { date in
            var next = first
            next.date = date
            if date >= expires { next.status = .expired }
            return next
        }
        // The projection already covers every change until expiry; the app reloads on edits.
        return Timeline(entries: entries,
                        policy: .after(DesktopWidgetSchedule.reloadDate(card: first.card, now: now, validUntil: expires)))
    }

    /// Reads only the small index and the single selected card file.
    private func entry(_ configuration: Intent, now: Date) -> (entry: DesktopWidgetEntry, expires: Date?) {
        let kind = Intent.desktopKind
        let selected = kind.takesSelection ? configuration.selectedCardID : kind.singletonID
        var result = DesktopWidgetEntry(date: now, kind: kind, card: nil, status: .openApp,
                                        route: DesktopWidgetRoute(kind: kind, cardID: selected))
        result.showsCover = configuration.showsCover
        result.showsUpcoming = configuration.showsUpcoming
        result.showsTitle = configuration.showsTitle
        result.showsTitleIcon = configuration.showsTitleIcon
        result.showsItemIcons = configuration.showsItemIcons
        result.usesCenteredLayout = configuration.usesCenteredLayout
        let storage = DesktopWidgetStorage.shared
        switch storage.loadIndex() {
        case .ready(let index):
            if kind.takesSelection && selected == nil {
                result.status = .selectItem
                return (result, nil)
            }
            guard let indexEntry = index.entry(kind: kind, selectedID: selected) else {
                result.status = .deleted
                return (result, nil)
            }
            guard let card = storage.loadCard(indexEntry) else {
                result.status = .openApp
                return (result, nil)
            }
            result.card = card
            let expires = min(index.validUntil, card.validUntil ?? index.validUntil)
            if expires <= now || index.timeZoneIdentifier != TimeZone.current.identifier {
                result.status = .expired
                return (result, nil)
            }
            result.status = .ready
            return (result, expires)
        case .unavailable: result.status = .unavailable
        case .missing, .incompatible, .corrupt: result.status = .openApp
        }
        return (result, nil)
    }

    /// Gallery / placeholder examples only. Real entries always come from the shared export.
    static func example(at date: Date) -> DesktopWidgetEntry {
        let kind = Intent.desktopKind
        let id = kind.cardID(kind.takesSelection ? "preview" : nil)
        let card = DesktopWidgetExamples.card(kind: kind, id: id, at: date)
        return DesktopWidgetEntry(date: date, kind: kind, card: card, status: .ready,
                                  route: DesktopWidgetRoute(kind: kind, cardID: id))
    }
}

enum DesktopWidgetExamples {
    static func card(kind: DesktopWidgetKind, id: String, at date: Date) -> DesktopWidgetCard {
        let cal = Calendar.current
        func at(_ minutes: Int) -> Date { date.addingTimeInterval(Double(minutes) * 60) }
        var state = DesktopWidgetState(date: date, title: kind.displayTitle)
        var symbol = kind.symbol
        var title = kind.displayTitle
        switch kind {
        case .countdown:
            let target = cal.date(byAdding: .day, value: 12, to: date) ?? date
            title = String(localized: "Vacation"); symbol = "sun.max"
            state.status = "countdown.active"; state.title = title
            state.value = "12"; state.unit = String(localized: "days"); state.progress = 0.38
            state.end = target; state.dateText = target.formatted(date: .abbreviated, time: .omitted)
            state.isRepeating = false
        case .countdownList:
            let examples: [(String, String, Int, Bool)] = [
                (String(localized: "Vacation"), "sun.max", 12, true),
                (String(localized: "Birthday"), "gift", 24, false),
                (String(localized: "Anniversary"), "heart", 36, false)
            ]
            state.status = "countdownList.ready"; state.value = "3"
            state.rows = examples.enumerated().map { index, example in
                let end = cal.date(byAdding: .day, value: example.2, to: date) ?? date
                return DesktopWidgetRow(id: "w:countdown:preview-\(index)", title: example.0,
                                        symbol: example.1, argb: 0xFFFF9500, end: end,
                                        value: String(example.2), unit: String(localized: "days"),
                                        progress: 0.38, dateText: end.formatted(date: .abbreviated, time: .omitted),
                                        isPinned: example.3, isRepeating: false)
            }
        case .agenda:
            let rows = [
                DesktopWidgetRow(id: "a1", title: String(localized: "Team meeting"), subtitle: at(30).formatted(date: .omitted, time: .shortened),
                                 symbol: "calendar", argb: 0xFFFF3B30, start: at(30), end: at(90)),
                DesktopWidgetRow(id: "a2", title: String(localized: "Buy groceries"), subtitle: at(180).formatted(date: .omitted, time: .shortened),
                                 symbol: "checklist", argb: 0xFF007AFF, start: at(180), end: at(180)),
                DesktopWidgetRow(id: "a3", title: String(localized: "Dinner with friends"), subtitle: at(300).formatted(date: .omitted, time: .shortened),
                                 symbol: "calendar", argb: 0xFF34C759, start: at(300), end: at(420))
            ]
            state.status = "agenda.ready"; state.title = rows[0].title; state.value = "3"
            state.start = rows[0].start; state.end = rows[0].end; state.rows = rows
        case .course:
            let rows = [
                DesktopWidgetRow(id: "c1", title: String(localized: "Mathematics"), subtitle: "A201", symbol: "book",
                                 argb: 0xFF34C759, start: at(-20), end: at(25), value: "1", unit: "2"),
                DesktopWidgetRow(id: "c2", title: String(localized: "English"), subtitle: "B105", symbol: "book",
                                 argb: 0xFF007AFF, start: at(35), end: at(80), value: "3", unit: "4"),
                DesktopWidgetRow(id: "c3", title: String(localized: "Physics"), subtitle: "Lab 3", symbol: "book",
                                 argb: 0xFFAF52DE, start: at(140), end: at(185), value: "5", unit: "6")
            ]
            state.status = "course.inClass"; state.title = rows[0].title; state.subtitle = rows[0].subtitle
            state.value = "25"; state.progress = 0.45; state.start = rows[0].start; state.end = rows[0].end
            state.rows = rows
        case .timerShortcut:
            title = String(localized: "Focus"); symbol = "timer"
            state.status = "timer.setup"; state.title = title; state.value = "25:00"
            state.progress = 0; state.remainingSeconds = 1500; state.totalSeconds = 1500
        case .interval:
            title = String(localized: "Workout"); symbol = "figure.run"
            let rows = (0..<6).map { index in
                let work = index % 2 == 0
                return DesktopWidgetRow(id: "\(index)", title: work ? String(localized: "Work") : String(localized: "Rest"),
                                        symbol: work ? "flame" : "pause", argb: work ? 0xFFFF9500 : 0xFF34C759,
                                        value: work ? "0:40" : "0:20", unit: String(index / 2 + 1),
                                        durationSeconds: work ? 40 : 20, round: index / 2 + 1, rounds: 3, stage: 1, stages: 1)
            }
            state.status = "interval.running"; state.title = String(localized: "Work")
            state.subtitle = String(localized: "3 rounds"); state.value = "0:28"
            state.progress = 0.4; state.start = date.addingTimeInterval(-12); state.end = date.addingTimeInterval(28)
            state.remainingSeconds = 28; state.rows = rows; state.currentRowIndex = 2
            state.phaseProgress = 0.3; state.totalSeconds = 180
        case .quadrant:
            let examples: [(Int, String)] = [
                (1, String(localized: "Plan the trip")), (2, String(localized: "Reply to emails")),
                (3, String(localized: "Buy groceries")), (3, String(localized: "Water the plants"))
            ]
            state.status = "quadrant.ready"
            state.rows = examples.enumerated().map { index, example in
                DesktopWidgetRow(id: "q\(index)", title: example.1, argb: QuadrantDesktopStyle.accent(example.0), stage: example.0)
            }
        case .reminders:
            title = String(localized: "Today"); symbol = "sun.max.fill"
            let examples: [(String, Int?)] = [
                (String(localized: "Reply to emails"), -90), (String(localized: "Buy groceries"), 120),
                (String(localized: "Water the plants"), 300), (String(localized: "Plan the trip"), nil)
            ]
            state.status = "reminders.ready"; state.title = title; state.value = "4"; state.accent = 0xFF0A84FF
            state.rows = examples.enumerated().map { index, example in
                DesktopWidgetRow(id: "r\(index)", title: example.0, argb: 0xFF0A84FF,
                                 start: example.1.map { at($0) }, allDay: example.1 == nil)
            }
        }
        return DesktopWidgetCard(id: id, kind: kind, title: title, symbol: symbol,
                                 background: kind.defaultBackground, states: [state])
    }
}

extension DesktopWidgetKind {
    var displayTitle: String {
        switch self {
        case .countdown: String(localized: "Countdown")
        case .countdownList: String(localized: "Countdowns")
        case .agenda: String(localized: "Today's Agenda")
        case .course: String(localized: "Course Table")
        case .timerShortcut: String(localized: "Timer Shortcut")
        case .interval: String(localized: "Interval Timer")
        case .quadrant: String(localized: "Matrix")
        case .reminders: String(localized: "Reminders")
        }
    }
    var symbol: String {
        switch self {
        case .countdown: "clock"
        case .countdownList: "calendar.badge.clock"
        case .agenda: "calendar"
        case .course: "book"
        case .timerShortcut: "timer"
        case .interval: "repeat"
        case .quadrant: "square.grid.2x2"
        case .reminders: "checklist"
        }
    }
}
