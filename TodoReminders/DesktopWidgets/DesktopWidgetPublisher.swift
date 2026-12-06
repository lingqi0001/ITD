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
    /// Encoding, hashing and writing every card file took a large share of each export; it runs here, in order.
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

    private func schedule() {
        pending?.cancel()
        // ObservableObject sends before mutation; wait until all related store writes have settled.
        pending = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.refreshNow()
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
        var cards = makeDesktopCountdownCards(data: data, store: countdowns, dates: dates, until: until,
                                              cache: countdownCards)
        cards.append(makeDesktopAgendaCard(data: data, dates: dates))
        cards.append(CourseHomeWidget.desktopCard(data: data, dates: dates))
        cards += makeDesktopTimerCards(timer: timer, now: now, until: until)
        let snapshot = DesktopWidgetSnapshot(generatedAt: now, validUntil: until,
                                             timeZoneIdentifier: TimeZone.current.identifier,
                                             localeIdentifier: Locale.current.identifier, cards: cards)
        Self.saveQueue.async {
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
