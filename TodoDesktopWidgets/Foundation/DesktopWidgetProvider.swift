import AppIntents
import SwiftUI
import WidgetKit

protocol DesktopSelectionIntent: WidgetConfigurationIntent {
    static var desktopKind: DesktopWidgetKind { get }
    var selectedCardID: String? { get }
}

enum DesktopEntryStatus: Equatable { case ready, selectItem, deleted, openApp, expired, unavailable }

struct DesktopWidgetEntry: TimelineEntry {
    var date: Date
    var kind: DesktopWidgetKind
    var card: DesktopWidgetCard?
    var status: DesktopEntryStatus
    var route: DesktopWidgetRoute
    var state: DesktopWidgetState? { card?.state(at: date) }
}

struct DesktopWidgetProvider<Intent: DesktopSelectionIntent>: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DesktopWidgetEntry { Self.example(at: Date()) }

    func snapshot(for configuration: Intent, in context: Context) async -> DesktopWidgetEntry {
        if context.isPreview { return Self.example(at: Date()) }
        return entry(configuration, now: Date()).0
    }

    func timeline(for configuration: Intent, in context: Context) async -> Timeline<DesktopWidgetEntry> {
        let now = Date()
        let (first, snapshot) = entry(configuration, now: now)
        guard first.status == .ready, let snapshot else {
            return Timeline(entries: [first], policy: .after(now.addingTimeInterval(30 * 60)))
        }
        let expires = min(snapshot.validUntil, first.card?.validUntil ?? snapshot.validUntil)
        let entries = DesktopWidgetSchedule.timelineDates(card: first.card, now: now, validUntil: expires).map { date in
            var next = first
            next.date = date
            if date >= expires { next.status = .expired }
            return next
        }
        return Timeline(entries: entries, policy: .after(min(expires, now.addingTimeInterval(30 * 60))))
    }

    private func entry(_ configuration: Intent, now: Date) -> (DesktopWidgetEntry, DesktopWidgetSnapshot?) {
        let kind = Intent.desktopKind
        let selected = kind.takesSelection ? configuration.selectedCardID : kind.singletonID
        var result = DesktopWidgetEntry(date: now, kind: kind, card: nil, status: .openApp,
                                        route: DesktopWidgetRoute(kind: kind, cardID: selected))
        switch DesktopWidgetStorage.shared.load() {
        case .ready(let snapshot):
            result.card = snapshot.card(kind: kind, selectedID: selected)
            if min(snapshot.validUntil, result.card?.validUntil ?? snapshot.validUntil) <= now || snapshot.timeZoneIdentifier != TimeZone.current.identifier {
                result.status = .expired
            } else if kind.takesSelection && selected == nil {
                result.status = .selectItem
            } else {
                result.status = result.card == nil ? .deleted : .ready
            }
            return (result, snapshot)
        case .unavailable: result.status = .unavailable
        case .missing, .incompatible, .corrupt: result.status = .openApp
        }
        return (result, nil)
    }

    static func example(at date: Date) -> DesktopWidgetEntry {
        let kind = Intent.desktopKind
        let id = kind.cardID(kind.takesSelection ? "preview" : nil)
        var state = DesktopWidgetState(date: date, title: kind.displayTitle, value: "12", unit: String(localized: "days"))
        var background = DesktopWidgetBackground(colors: [0xFF7AC6FC, 0xFF65B6F2, 0xFF4E9FE7])
        if kind == .countdown || kind == .countdownList {
            // Gallery/placeholder examples only. Actual entries always use shared user snapshots.
            background = DesktopWidgetBackground(colors: [0xFFF8D174, 0xFFF2BF5C, 0xFFE8AA44])
            let target = Calendar.current.date(byAdding: .day, value: 12, to: date) ?? date
            state.status = kind == .countdown ? "countdown.active" : "countdownList.ready"
            state.title = kind == .countdown ? String(localized: "Vacation") : kind.displayTitle
            state.progress = 0.38
            state.end = target
            state.dateText = target.formatted(date: .abbreviated, time: .omitted)
            state.isRepeating = false
            if kind == .countdownList {
                state.value = "3"
                state.unit = ""
                let examples: [(String, String, Int, Bool)] = [
                    (String(localized: "Vacation"), "sun.max", 12, true),
                    (String(localized: "Birthday"), "gift", 24, false),
                    (String(localized: "Anniversary"), "heart", 36, false)
                ]
                state.rows = examples.enumerated().map { index, example in
                    let end = Calendar.current.date(byAdding: .day, value: example.2, to: date) ?? date
                    return DesktopWidgetRow(id: "w:countdown:preview-\(index)", title: example.0,
                                            symbol: example.1, argb: 0xFFFF9500, end: end,
                                            value: String(example.2), unit: String(localized: "days"),
                                            progress: 0.38, dateText: end.formatted(date: .abbreviated, time: .omitted),
                                            isPinned: example.3, isRepeating: false)
                }
            }
        }
        let card = DesktopWidgetCard(id: id, kind: kind, title: state.title, symbol: kind.symbol,
                                    background: background, states: [state])
        return DesktopWidgetEntry(date: date, kind: kind, card: card, status: .ready,
                                  route: DesktopWidgetRoute(kind: kind, cardID: id))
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
        }
    }
}
