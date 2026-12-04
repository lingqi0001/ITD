import Combine
import EventKit
import SwiftUI

/// Writes data made by Chrono's own features (class times, countdown dates, timer sessions) into an
/// Apple calendar the user picked. One way only: Chrono owns these events and rewrites them when
/// its data changes; they are never mirrored back into Chrono.
@MainActor
final class AppleCalendarExport: ObservableObject {
    static let shared = AppleCalendarExport()

    enum Kind: String, CaseIterable, Codable, Identifiable {
        case courses, countdowns, timerLogs
        var id: String { rawValue }

        var title: String {
            switch self {
            case .courses: String(localized: "Courses")
            case .countdowns: String(localized: "Countdowns")
            case .timerLogs: String(localized: "Timer Logs")
            }
        }
    }

    /// Apple calendar id per kind; a missing kind is off (the default).
    @Published private(set) var targets: [Kind: String]
    @Published private(set) var lastError: String?

    private weak var calendarStore: CalendarStore?
    private weak var countdownStore: CountdownStore?
    private weak var timerStore: TimerStore?
    private var cancellables: Set<AnyCancellable> = []
    private var pending: Task<Void, Never>?
    private var state = ExportState()

    private static let targetsKey = "apple.export.targets"
    private static var stateURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("apple-calendar-export.json")
    }

    private init() {
        let raw = UserDefaults.standard.dictionary(forKey: Self.targetsKey) as? [String: String] ?? [:]
        targets = Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in Kind(rawValue: k).map { ($0, v) } })
        loadState()
    }

    /// EventKit ids of events this exporter owns (Apple Calendar sync skips them).
    var exportedEventIds: Set<String> { Set(state.items.values.map(\.ekId)) }

    func configure(calendar: CalendarStore, countdowns: CountdownStore, timer: TimerStore) {
        guard calendarStore == nil else { return }
        calendarStore = calendar
        countdownStore = countdowns
        timerStore = timer
        calendar.$events.dropFirst().map { _ in () }
            .merge(with: countdowns.$items.dropFirst().map { _ in () }, timer.logs.$entries.dropFirst().map { _ in () })
            .sink { [weak self] in self?.schedule(after: 2) }
            .store(in: &cancellables)
        schedule(after: 3)
    }

    func target(for kind: Kind) -> String? { targets[kind] }

    func setTarget(_ calendarId: String?, for kind: Kind) {
        targets[kind] = calendarId
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: targets.map { ($0.key.rawValue, $0.value) }), forKey: Self.targetsKey)
        schedule(after: 0)
    }

    func schedule(after delay: TimeInterval) {
        pending?.cancel()
        pending = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            self?.run()
        }
    }

    // MARK: Export

    private struct Desired: Codable, Equatable {
        var title: String
        var notes: String = ""
        var location: String = ""
        var start: Date
        var end: Date
        var allDay: Bool
    }

    private func desired(_ kind: Kind) -> [String: Desired] {
        var out: [String: Desired] = [:]
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        switch kind {
        case .courses:
            guard let store = calendarStore else { return [:] }
            let from = cal.date(byAdding: .day, value: -30, to: today) ?? today
            let to = cal.date(byAdding: .day, value: 180, to: today) ?? today
            for event in store.events where event.course != nil && event.external == nil {
                for occ in EventRecurrence.occurrences(of: event, from: from, to: to, limit: 400) {
                    let key = "\(kind.rawValue):\(event.id)@\(Int64(occ.start.timeIntervalSince1970))"
                    out[key] = Desired(title: event.title, notes: event.notes, location: event.location,
                                       start: occ.start, end: occ.end, allDay: event.allDay)
                }
            }
        case .countdowns:
            guard let store = countdownStore else { return [:] }
            for item in store.items {
                guard item.reminder.dateEnabled, let due = item.reminder.dueAt else { continue }
                let day = cal.startOfDay(for: due)
                out["\(kind.rawValue):\(item.id)"] = Desired(title: item.title, notes: item.descriptionText,
                                                             start: day, end: cal.date(byAdding: .day, value: 1, to: day) ?? day, allDay: true)
            }
        case .timerLogs:
            guard let store = timerStore else { return [:] }
            let since = cal.date(byAdding: .day, value: -365, to: today) ?? today
            for entry in store.logs.entries where entry.deletedAt == nil && entry.endedAt > entry.startedAt {
                let start = Date(timeIntervalSince1970: Double(entry.startedAt) / 1000)
                guard start >= since else { continue }
                let snapshot = entry.link.titleSnapshot.trimmingCharacters(in: .whitespacesAndNewlines)
                out["\(kind.rawValue):\(entry.id)"] = Desired(title: snapshot.isEmpty ? entry.mode.title : snapshot,
                                                              start: start, end: Date(timeIntervalSince1970: Double(entry.endedAt) / 1000), allDay: false)
            }
        }
        return out
    }

    private func run() {
        let status = EKEventStore.authorizationStatus(for: .event)
        guard status == .fullAccess || status == .authorized else { return }
        let store = AppleCalendarSync.shared.eventStore
        var failures: [String] = []
        for kind in Kind.allCases {
            let target = targets[kind]
            let calendar = target.flatMap { store.calendar(withIdentifier: $0) }
            let wanted = calendar == nil ? [:] : desired(kind)
            let prefix = kind.rawValue + ":"
            // Remove what is no longer wanted or lives in another calendar now.
            for (key, item) in state.items where key.hasPrefix(prefix) {
                guard wanted[key] == nil || item.calendarId != target else { continue }
                if let ek = store.event(withIdentifier: item.ekId) {
                    do { try store.remove(ek, span: .thisEvent, commit: true) } catch { failures.append(error.localizedDescription); continue }
                }
                state.items.removeValue(forKey: key)
            }
            guard let calendar else { continue }
            for (key, value) in wanted {
                if let item = state.items[key], item.value == value, store.event(withIdentifier: item.ekId) != nil { continue }
                let ek = state.items[key].flatMap { store.event(withIdentifier: $0.ekId) } ?? EKEvent(eventStore: store)
                ek.calendar = calendar
                ek.title = value.title
                ek.notes = value.notes.isEmpty ? nil : value.notes
                ek.location = value.location.isEmpty ? nil : value.location
                ek.isAllDay = value.allDay
                ek.startDate = value.start
                ek.endDate = value.allDay ? max(value.start, value.end.addingTimeInterval(-1)) : max(value.end, value.start)
                do {
                    try store.save(ek, span: .thisEvent, commit: true)
                    state.items[key] = Item(ekId: ek.eventIdentifier ?? ek.calendarItemIdentifier, calendarId: calendar.calendarIdentifier, value: value)
                } catch {
                    failures.append(error.localizedDescription)
                }
            }
        }
        if !failures.isEmpty { store.reset() }
        lastError = failures.first
        saveState()
    }

    // MARK: Persistence

    private struct Item: Codable, Equatable {
        var ekId: String
        var calendarId: String
        var value: Desired
    }

    private struct ExportState: Codable {
        var items: [String: Item] = [:]
    }

    private func loadState() {
        guard let data = try? Data(contentsOf: Self.stateURL) else { state = ExportState(); return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        state = (try? decoder.decode(ExportState.self, from: data)) ?? ExportState()
    }

    private func saveState() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        guard let data = try? encoder.encode(state) else { return }
        try? data.write(to: Self.stateURL, options: .atomic)
    }
}
