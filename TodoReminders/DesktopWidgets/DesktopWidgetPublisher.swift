import SwiftUI
import Combine
import WidgetKit
import UIKit

@MainActor
final class DesktopWidgetPublisher: ObservableObject {
    private let reminders: ReminderStore
    private let countdowns: CountdownStore
    private let calendar: CalendarStore
    private let courses: CourseStore
    private let timer: TimerStore
    private var subscriptions = Set<AnyCancellable>()
    private var pending: Task<Void, Never>?
    private let countdownCards = DesktopCountdownCardCache()
    /// Countdown cards and the encoding, hashing and writing of every card file run here, one export at a time.
    private static let saveQueue = DispatchQueue(label: "com.lingqi.chrono.desktop-widgets.save", qos: .utility)

    init(reminders: ReminderStore, countdowns: CountdownStore, calendar: CalendarStore,
         courses: CourseStore, timer: TimerStore) {
        self.reminders = reminders; self.countdowns = countdowns; self.calendar = calendar
        self.courses = courses; self.timer = timer
        Publishers.MergeMany([reminders.objectWillChange, countdowns.objectWillChange,
                              calendar.objectWillChange, courses.objectWillChange])
            .sink { [weak self] _ in self?.schedule() }.store(in: &subscriptions)
        // Never subscribe to TimerStore.objectWillChange: remainingMs publishes every display frame.
        let changes: [AnyPublisher<Void, Never>] = [
            timer.$presets.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            timer.$sequences.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            timer.$phase.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            timer.$endAtMs.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            timer.$activePreset.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            timer.$paletteId.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher(),
            timer.intervalUpdates.map { run in
                "\(run.sequence?.id ?? "")|\(run.status.rawValue)|\(run.index)|\(run.endAt)|\(run.status == .running ? 0 : run.remainingMs)"
            }.removeDuplicates().dropFirst().map { _ in () }.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(changes).sink { [weak self] _ in self?.schedule() }.store(in: &subscriptions)
        for name in [UIApplication.significantTimeChangeNotification, NSLocale.currentLocaleDidChangeNotification] {
            NotificationCenter.default.publisher(for: name).receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.schedule() }.store(in: &subscriptions)
        }
    }

    /// Exports wait at least until this time; launch and returning to the app push it out so the first
    /// seconds stay free for touches.
    private var notBefore = Date.distantPast

    private func schedule() {
        pending?.cancel()
        // ObservableObject sends before mutation; wait until all related store writes have settled.
        let delay = max(0.5, notBefore.timeIntervalSinceNow)
        pending = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.refreshNow()
        }
    }

    /// One export a little after launch / coming back to the app, instead of an immediate one on the main
    /// thread while the first screen is becoming interactive. Later store changes fold into the same export.
    func refreshAfterLaunch() {
        notBefore = Date().addingTimeInterval(2)
        schedule()
    }

    func completeReminder(id: String, token: String) async {
        if let ref = reminders.reminder(id: id), !ref.reminder.completed, !ref.reminder.externalRemoved,
           reminders.list(id: ref.listId)?.isAppleReadOnly == false,
           DesktopWidgetRow.occurrence(created: ref.reminder.createdAt, due: ref.reminder.effectiveDueAt) == token {
            reminders.toggleCompleted(id)
            // Let the optimistic check finish before a fast export replaces the row.
            if !UIAccessibility.isReduceMotionEnabled {
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        // WidgetKit requests its next timeline when perform returns. Also repair
        // stale cards when the reminder has already moved or been deleted.
        refreshNow()
        await reminders.waitForPendingWrites()
        await UrgentAlarms.flush()
        await withCheckedContinuation { continuation in
            Self.saveQueue.async { continuation.resume() }
        }
    }

    func refreshNow() {
        pending?.cancel()
        pending = nil
        let storage = DesktopWidgetStorage.shared
        guard storage.directory != nil else {
            DiagLog.shared.log("Desktop widgets: no App Group container; tried \(DesktopWidgetStorage.candidateGroups()).")
            return
        }
        let now = Date()
        let dates = DesktopWidgetSchedule.projectionDates(now: now, calendar: .current)
        guard let until = dates.last else { return }
        let data = HomeWidgetData(countdowns: countdowns.items,
                                  imported: countdowns.importedItems(from: reminders.lists, events: calendar.events,
                                                                     calendars: calendar.calendars, now: now),
                                  events: calendar.events, calendars: calendar.calendars, lists: reminders.lists,
                                  courseBook: courses.book, presets: timer.presets, sequences: timer.sequences)
        // The small cards are built here from the stores; the countdown cards (one per countdown, the bulk
        // of the work with 1000 of them) and the file writes run on the export queue.
        var others = [makeDesktopAgendaCard(data: data, dates: dates)]
        others.append(CourseHomeWidget.desktopCard(data: data, dates: dates))
        others.append(makeDesktopQuadrantCard(reminders: reminders, calendar: calendar, now: now))
        others += makeDesktopReminderCards(store: reminders, dates: dates, now: now)
        others += makeDesktopTimerCards(timer: timer, now: now, until: until)
        // The memo is a per-export cache that is not thread-safe: the queue gets its own.
        var queueData = data
        queueData.memo = HomeWidgetMemo()
        let hidden = countdowns.showHidden ? [] : countdowns.hiddenIds
        let cache = countdownCards
        let timeZone = TimeZone.current.identifier
        let localeId = Locale.current.identifier
        // Lets an export started on the way to the background finish before the app is suspended.
        let background = ExportBackgroundTask()
        Self.saveQueue.async {
            defer { Task { @MainActor in background.end() } }
            let cards = makeDesktopCountdownCards(data: queueData, hidden: hidden, dates: dates, until: until,
                                                  cache: cache) + others
            let snapshot = DesktopWidgetSnapshot(generatedAt: now, validUntil: until, timeZoneIdentifier: timeZone,
                                                 localeIdentifier: localeId, cards: cards)
            do {
                // Reload only kinds whose visible content changed, after all files are written; this keeps
                // WidgetKit's daily reload budget for real edits.
                let changed = try storage.save(snapshot)
                guard !changed.isEmpty else { return }
                DispatchQueue.main.async {
                    for kind in changed { WidgetCenter.shared.reloadTimelines(ofKind: kind.widgetKind) }
                }
            } catch { DiagLog.shared.log("Desktop widgets: snapshot export failed (group \(storage.groupIdentifier ?? "-")): \(error)") }
        }
    }
}

/// Background time for one export; ended when the export finishes or the time runs out. Main thread only.
private final class ExportBackgroundTask: @unchecked Sendable {
    private var id = UIBackgroundTaskIdentifier.invalid

    @MainActor init() {
        id = UIApplication.shared.beginBackgroundTask(withName: "DesktopWidgetExport") { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    @MainActor func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// The matrix widget shows the same items, sort and list filters as the in-app Quadrant page.
/// Membership depends only on the items themselves, so one state covers the whole projection.
@MainActor
private func makeDesktopQuadrantCard(reminders: ReminderStore, calendar: CalendarStore, now: Date) -> DesktopWidgetCard {
    let groups = QuadrantController().grouped(reminders, calendars: calendar)
    let rows = Quadrant.allCases.flatMap { quadrant in
        // A large widget shows at most six rows per quadrant.
        (groups[quadrant] ?? []).prefix(8).map { item in
            DesktopWidgetRow(id: item.key, title: item.title, argb: TimerPalettes.argb(of: quadrant.accent), stage: quadrant.index)
        }
    }
    let state = DesktopWidgetState(date: now, status: rows.isEmpty ? "empty" : "quadrant.ready",
                                   title: String(localized: "Matrix"), rows: rows)
    return DesktopWidgetCard(id: DesktopWidgetKind.quadrant.singletonID, kind: .quadrant, title: String(localized: "Matrix"),
                             symbol: "square.grid.2x2", background: DesktopWidgetKind.quadrant.defaultBackground, states: [state])
}

/// One card per built-in smart list (same match rules and due-date order as the in-app pages), then one per
/// list in the user's own order. Rows are re-projected at each midnight (Today gains items, labels move from
/// "Tomorrow" to a time) and at today's due times, where a label turns overdue.
@MainActor
private func makeDesktopReminderCards(store: ReminderStore, dates: [Date], now: Date) -> [DesktopWidgetCard] {
    let calendar = Calendar.current
    let midnights = dates.filter { $0 > now && calendar.startOfDay(for: $0) == $0 }
    let nextMidnight = midnights.first ?? calendar.startOfDay(for: now).addingTimeInterval(86_400)
    let lists = store.reminderLists
    let colors = Dictionary(lists.map { ($0.id, $0.colorArgb) }, uniquingKeysWith: { first, _ in first })
    let rowLimit = 12
    let readOnlyLists = Set(lists.filter { $0.isAppleReadOnly }.map(\.id))

    func row(_ reminder: Reminder, list: String) -> DesktopWidgetRow {
        DesktopWidgetRow(id: reminder.id, title: reminder.title, argb: colors[list] ?? ListPalette.defaultArgb,
                         start: reminder.effectiveDueAt, allDay: !reminder.timeEnabled,
                         completionToken: readOnlyLists.contains(list) ? nil :
                            DesktopWidgetRow.occurrence(created: reminder.createdAt, due: reminder.effectiveDueAt),
                         isReadOnly: readOnlyLists.contains(list))
    }

    func card(id: String, title: String, symbol: String, accent: UInt32,
              rows: (Date) -> [DesktopWidgetRow]) -> DesktopWidgetCard {
        let first = rows(now)
        let dueToday = first.prefix(rowLimit).compactMap { $0.allDay ? nil : $0.start }.filter { $0 > now && $0 < nextMidnight }
        let states = Array(Set([now] + dueToday + midnights)).sorted().map { date -> DesktopWidgetState in
            let all = date == now ? first : rows(date)
            return DesktopWidgetState(date: date, status: all.isEmpty ? "empty" : "reminders.ready", title: title,
                                      value: String(all.count), rows: Array(all.prefix(rowLimit)), accent: accent)
        }
        return DesktopWidgetCard(id: DesktopWidgetKind.reminders.cardID(id), kind: .reminders, title: title,
                                 symbol: symbol, background: DesktopWidgetKind.reminders.defaultBackground, states: states)
    }

    // The smart-list tints (SmartListKind.tint), as ARGB.
    let smart: [(SmartListKind, UInt32)] = [(.today, 0xFF0A84FF), (.scheduled, 0xFFFF3B30), (.all, 0xFF5B626A),
                                             (.flagged, 0xFFFF9500), (.urgent, 0xFFFF2D55)]
    let smartCards = smart.map { kind, accent in
        card(id: "smart." + kind.rawValue, title: kind.title, symbol: kind.systemImage, accent: accent) { date in
            lists.flatMap { list in
                list.reminders.filter { kind.matches($0, now: date) }.map { (list.id, $0) }
            }
            .sorted { a, b in
                let da = a.1.effectiveDueAt ?? .distantFuture, db = b.1.effectiveDueAt ?? .distantFuture
                return da != db ? da < db : a.1.createdAt < b.1.createdAt
            }
            .map { row($0.1, list: $0.0) }
        }
    }
    let listCards = lists.map { list in
        let open = list.sortedReminders.filter { !$0.completed && !$0.externalRemoved }.map { row($0, list: list.id) }
        return card(id: list.id, title: list.name, symbol: list.icon, accent: list.colorArgb) { _ in open }
    }
    return smartCards + listCards
}

@MainActor
private func makeDesktopTimerCards(timer: TimerStore, now: Date, until: Date) -> [DesktopWidgetCard] {
    let presets = timer.presets.map { preset -> DesktopWidgetCard in
        let active = timer.activePreset?.id == preset.id && timer.phase != .setup
        let end = Date(timeIntervalSince1970: Double(timer.endAtMs) / 1000)
        let dates = active && timer.phase == .running && end > now && end < until ? [now, end] : [now]
        let states = dates.map { date -> DesktopWidgetState in
            let running = active && timer.phase == .running && date < end
            let remaining = active ? (running ? max(end.timeIntervalSince(date), 0)
                                     : (timer.phase == .running ? 0 : Double(timer.remainingMs) / 1000)) : Double(preset.seconds)
            let status: String
            if !active { status = "timer.setup" }
            else if running { status = "timer.running" }
            else if timer.phase == .paused { status = "timer.paused" }
            else { status = "timer.done" }
            let total = active ? timer.configuredSeconds : preset.seconds
            return DesktopWidgetState(date: date, status: status, title: preset.displayTitle(String(localized: "Timer")),
                                      value: TimerFormat.clock(Int(remaining.rounded(.up))),
                                      // Elapsed fraction, same meaning as the interval card.
                                      progress: total > 0 ? min(max(1 - ceil(remaining) / Double(total), 0), 1) : 0,
                                      start: running ? end.addingTimeInterval(-Double(total)) : nil,
                                      end: running ? end : nil, remainingSeconds: remaining, totalSeconds: Double(total))
        }
        let palette = TimerPalettes.palette(id: preset.paletteId ?? timer.paletteId)
        return DesktopWidgetProjection.card(kind: .timerShortcut, id: HomeWidgetKind.timerShortcut.id(preset.id),
                                            title: preset.displayTitle(String(localized: "Timer")), symbol: preset.icon,
                                            argb: TimerPalettes.argb(of: palette.navTint), states: states)
    }
    let intervals = timer.sequences.map { sequence -> DesktopWidgetCard in
        let active = timer.interval.active && timer.interval.sequence?.id == sequence.id
        let segments = active ? timer.interval.segments : sequence.timeline()
        var dates = [now]
        var projected = timer.interval
        var expires = until
        if active {
            for index in 0..<512 {
                guard projected.status == .running else { break }
                let boundary = Date(timeIntervalSince1970: Double(projected.endAt) / 1000)
                guard boundary < until else { break }
                if boundary > now { dates.append(boundary) }
                let instant = max(projected.endAt, Int64(now.timeIntervalSince1970 * 1000))
                _ = projected.tick(now: instant)
                if index == 511 { expires = max(boundary, now.addingTimeInterval(1)) }
            }
        }
        let states = Array(Set(dates)).sorted().map { date -> DesktopWidgetState in
            var run = timer.interval
            if active { _ = run.tick(now: Int64((date.timeIntervalSince1970 * 1000).rounded())) }
            let remaining = active ? Double(run.remainingMs) / 1000 : Double(sequence.totalSeconds)
            let current = active ? run.current : nil
            let end = active && run.status == .running ? Date(timeIntervalSince1970: Double(run.endAt) / 1000) : nil
            let phaseName: String = {
                if active && run.status == .finished { return String(localized: "Complete") }
                guard let current else { return sequence.title }
                let stage = current.stageName.isEmpty ? String(localized: "Stage \(current.stage)") : current.stageName
                return current.stages > 1 ? stage + " · " + current.kind.title : current.kind.title
            }()
            return DesktopWidgetState(date: date, status: active ? "interval.\(run.status.rawValue)" : "interval.idle",
                                      title: phaseName, subtitle: sequence.summary,
                                      value: TimerFormat.clock(Int(remaining.rounded(.up))),
                                      progress: active && run.totalMs > 0 ? min(max(Double(run.elapsedMs) / Double(run.totalMs), 0), 1) : 0,
                                      start: end.map { $0.addingTimeInterval(-Double(current?.seconds ?? 0)) },
                                      end: end, remainingSeconds: remaining,
                                      rows: segments.enumerated().map { index, segment in
                DesktopWidgetRow(id: "\(index)", title: segment.kind.title, subtitle: segment.stageName,
                                 symbol: segment.kind.icon, argb: TimerPalettes.argb(of: segment.kind.color),
                                 value: TimerFormat.clock(segment.seconds), unit: String(segment.round),
                                 durationSeconds: Double(segment.seconds), round: segment.round, rounds: segment.rounds,
                                 stage: segment.stage, stages: segment.stages)
            }, currentRowIndex: active ? run.index : nil,
                                      phaseProgress: active ? ((run.status == .finished || run.status == .waiting) ? 1
                                          : 1 - ceil(remaining) / Double(max(current?.seconds ?? 1, 1))) : 0,
                                      totalSeconds: Double(segments.totalSeconds))
        }
        var card = DesktopWidgetProjection.card(kind: .interval, id: HomeWidgetKind.interval.id(sequence.id),
                                               title: sequence.title.isEmpty ? String(localized: "Untitled") : sequence.title,
                                               symbol: sequence.icon, argb: sequence.color ?? 0xFF007AFF,
                                               coverPath: sequence.imagePath, states: states)
        card.validUntil = expires
        return card
    }
    return presets + intervals
}
