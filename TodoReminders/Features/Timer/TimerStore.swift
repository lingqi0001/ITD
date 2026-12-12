import SwiftUI
import UIKit
import AVFoundation
import UserNotifications
import Combine

/// Everything the timer tab keeps alive while its pages come and go (Android TimerHostState + RunTimerHost):
/// the countdown, the stopwatch, the interval runner, the chosen skin and the saved presets / sequences.
@MainActor
final class TimerStore: ObservableObject {
    // MARK: Appearance

    @Published var style: TimerDialStyle {
        didSet {
            defaults.set(style.rawValue, forKey: Keys.style)
            notifyWatchSync()
        }
    }
    @Published var paletteId: String {
        didSet {
            defaults.set(paletteId, forKey: Keys.palette)
            notifyWatchSync()
        }
    }
    /// The user's last custom pairing, so the "Custom" chip remembers it.
    @Published var customPaletteId: String { didSet { defaults.set(customPaletteId, forKey: Keys.customPalette) } }
    @Published var mode: TimerMode { didSet { defaults.set(mode.rawValue, forKey: Keys.mode) } }

    var palette: TimerPalette { TimerPalettes.palette(id: activePreset?.paletteId ?? paletteId) }
    var activeStyle: TimerDialStyle {
        activePreset?.dialStyleId.flatMap(TimerDialStyle.init(rawValue:)) ?? style
    }

    // MARK: Countdown

    /// Rotary set-up model shared by every face.
    let model: TimerDialModel
    @Published private(set) var phase: TimerPhase = .setup
    @Published private(set) var configuredSeconds: Int = 25 * 60
    // remainingMs / stopwatch / interval change every display frame while something runs. They are not
    // @Published: per-frame writes from tick() only ping `frames`, so the views that hold this store
    // (the whole Timer tab, editors, detail pages) no longer re-render 60 times a second. Other writes
    // still announce objectWillChange as before.
    private(set) var remainingMs: Int64 = 0 { willSet { announceChange() } }
    @Published private(set) var endAtMs: Int64 = 0
    @Published private(set) var runGeneration: Int = 0
    @Published private(set) var restartedFromDone = false
    /// The preset a running countdown was started from (its title and skin are shown).
    @Published private(set) var activePreset: TimerPreset?
    /// Set when a countdown finishes while the app is open; the page shows the alert.
    @Published var doneAlertPending = false

    // MARK: Presets / recents

    @Published private(set) var presets: [TimerPreset] = []
    @Published private(set) var recentDurations: [Int] = []

    // MARK: Stopwatch

    private(set) var stopwatch = StopwatchState() { willSet { announceChange() } }

    // MARK: Interval

    @Published private(set) var sequences: [IntervalSequence] = []
    private(set) var interval = IntervalRunState() {
        willSet { announceChange() }
        didSet { intervalSubject.send(interval) }
    }
    private lazy var intervalSubject = CurrentValueSubject<IntervalRunState, Never>(interval)
    /// Every write of `interval`, per-frame ticks included (replaces `$interval`).
    var intervalUpdates: AnyPublisher<IntervalRunState, Never> { intervalSubject.eraseToAnyPublisher() }
    /// Pinged once per tick; only the live readouts (dials, interval timeline) observe it via TimerLive.
    let frames = TimerFrameClock()
    private var tickingSilently = false
    private func announceChange() { if !tickingSilently { objectWillChange.send() } }
    /// Bumped whenever the interval run changes phase by itself (for haptics in the view).
    @Published private(set) var intervalPhaseChange = 0

    // MARK: Links and logs

    @Published private(set) var countdownLinks = TimerModeLinkState()
    @Published private(set) var stopwatchLinks = TimerModeLinkState()
    @Published private(set) var completeReminderOnFinish = false
    @Published private(set) var lastRecordGroup: [TimeLogEntry] = []
    @Published private(set) var shortTimerNotice: TimerShortNotice?
    @Published private(set) var reminderCompletionNotice: TimerReminderCompletion?
    @Published private(set) var pendingReminderCompletions: [TimerLink] = []
    @Published private(set) var restoredMode: TimerMode?
    let logs = TimerLogStore()
    private weak var reminderStore: ReminderStore?
    private var queuedCompletionNotices: [TimerReminderCompletion] = []

    /// Called by the root, whose environment already owns the shared reminder repository.
    func attachReminderStore(_ store: ReminderStore) {
        reminderStore = store
        processPendingReminderCompletions()
    }

    // MARK: Private

    private let defaults = UserDefaults.standard
    private var ticker: Timer?
    private var tickerInterval: TimeInterval = 0
    private var observers: [NSObjectProtocol] = []
    private var isForeground = true

    private enum Keys {
        static let style = "timer.style"
        static let palette = "timer.palette"
        static let customPalette = "timer.customPalette"
        static let mode = "timer.mode"
        static let lastDuration = "timer.lastDuration"
        static let presets = "timer.presets"
        static let recents = "timer.recents"
        static let sequences = "timer.intervals"
        static let active = "timer.activeState"
        static let watchSyncUpdatedAt = "timer.watchSync.updatedAt"
        static let watchPresetsUpdatedAt = "timer.watchSync.presetsUpdatedAt"
    }

    static let endNotificationId = "timer.end"
    static let intervalNotificationId = "timer.interval"

    init() {
        let d = UserDefaults.standard
        isForeground = UIApplication.shared.applicationState == .active
        style = d.string(forKey: Keys.style).flatMap(TimerDialStyle.init(rawValue:)) ?? .classic
        paletteId = d.string(forKey: Keys.palette) ?? TimerPalettes.all[0].id
        customPaletteId = d.string(forKey: Keys.customPalette)
            ?? TimerPalettes.customId(face: TimerPalettes.defaultCustomFace, accent: TimerPalettes.defaultCustomAccent)
        mode = d.string(forKey: Keys.mode).flatMap(TimerMode.init(rawValue:)) ?? .countdown
        let last = d.object(forKey: Keys.lastDuration) as? Int ?? 25 * 60
        let lastSeconds = min(max(last, TimerLimits.minSeconds), TimerLimits.maxSeconds)
        model = TimerDialModel(initialSeconds: lastSeconds)
        configuredSeconds = lastSeconds
        presets = Self.decode([TimerPreset].self, d.data(forKey: Keys.presets)) ?? []
        recentDurations = d.array(forKey: Keys.recents) as? [Int] ?? []
        sequences = Self.decode([IntervalSequence].self, d.data(forKey: Keys.sequences)) ?? []
        restoreActive()
        observeLifecycle()
        configureAudioSession()
        frames.onDemandChange = { [weak self] in self?.updateTicker() }
        updateTicker()
        if isForeground == false { scheduleNotifications() }
    }

    // MARK: - Countdown control

    var countdownProgress: Double {
        guard phase != .setup, configuredSeconds > 0 else { return 0 }
        return min(max(Double(remainingMs) / 1000 / Double(configuredSeconds), 0), 1)
    }

    /// Seconds the face shows: the set-up value, or the time left rounded up.
    var shownSeconds: Int {
        phase == .setup ? model.totalSeconds : Int((Double(remainingMs) / 1000).rounded(.up))
    }

    var countdownActive: Bool { phase == .running || phase == .paused }

    /// Start / Pause / Resume / Restart (Android onPrimary for the countdown).
    func countdownPrimary() {
        switch phase {
        case .setup, .done: startCountdown()
        case .running: pauseCountdown()
        case .paused: resumeCountdown()
        }
    }

    func startCountdown(now: Int64 = TimerClock.nowMs()) {
        if phase == .done { settleCountdown(now: now) }
        restartedFromDone = phase == .done
        runGeneration += 1
        configuredSeconds = model.totalSeconds
        remainingMs = Int64(configuredSeconds) * 1000
        endAtMs = now + remainingMs
        phase = .running
        doneAlertPending = false
        countdownLinks.settledMs = 0
        countdownLinks.segmentStartedAt = now
        countdownLinks.additional = countdownLinks.additional.map { AdditionalTimerLink(link: $0.link, baselineMs: 0, startedAt: now) }
        reminderCompletionNotice = nil
        queuedCompletionNotices.removeAll()
        pendingReminderCompletions.removeAll()
        defaults.set(configuredSeconds, forKey: Keys.lastDuration)
        rememberRecent(configuredSeconds)
        afterChange()
    }

    func pauseCountdown(now: Int64 = TimerClock.nowMs()) {
        guard phase == .running else { return }
        remainingMs = max(0, endAtMs - now)
        phase = .paused
        afterChange()
    }

    func resumeCountdown(now: Int64 = TimerClock.nowMs()) {
        guard phase == .paused else { return }
        endAtMs = now + remainingMs
        phase = .running
        afterChange()
    }

    /// The stop button: in set-up it resets the dial, otherwise it cancels the run.
    func cancelCountdown() {
        if phase == .setup {
            model.setTotal(TimerLimits.minSeconds)
        } else {
            settleCountdown()
            phase = .setup
            remainingMs = 0
            doneAlertPending = false
            model.setTotal(configuredSeconds)
            activePreset = nil
        }
        afterChange()
    }

    /// Sets the dial from a recent or preset duration (only before a run).
    func setDuration(_ seconds: Int) {
        if phase == .done { phase = .setup; doneAlertPending = false }
        guard phase == .setup else { return }
        model.setTotal(seconds)
    }

    private func rememberRecent(_ seconds: Int) {
        var list = recentDurations.filter { $0 != seconds }
        list.insert(seconds, at: 0)
        recentDurations = Array(list.prefix(8))
        defaults.set(recentDurations, forKey: Keys.recents)
    }

    func removeRecent(_ seconds: Int) {
        recentDurations.removeAll { $0 == seconds }
        defaults.set(recentDurations, forKey: Keys.recents)
    }

    // MARK: - Links and time logs

    func links(for mode: TimerMode) -> [TimerLink] {
        switch mode { case .countdown: countdownLinks.links; case .stopwatch: stopwatchLinks.links; case .interval: [] }
    }
    func link(for mode: TimerMode) -> TimerLink? {
        switch mode { case .countdown: countdownLinks.primary; case .stopwatch: stopwatchLinks.primary; case .interval: nil }
    }
    /// Time the current run has counted down. Only a running or paused countdown has any: in Setup
    /// remainingMs is 0 / stale, and Done was already credited in full when it finished, so linking,
    /// unlinking or replacing a link there must not log the whole configured duration (Android parity).
    private func countdownElapsedMs(now: Int64 = TimerClock.nowMs()) -> Int64 {
        guard countdownActive else { return 0 }
        let left: Int64 = phase == .running ? max(endAtMs - now, 0) : remainingMs
        return max(Int64(configuredSeconds) * 1000 - left, 0)
    }

    private func makeRecord(_ link: TimerLink, mode: TimerMode, startedAt: Int64, activeMs: Int64, now: Int64) -> TimeLogEntry? {
        guard activeMs > 0 else { return nil }
        return TimeLogEntry(link: link, mode: mode, startedAt: startedAt, endedAt: now, activeMs: activeMs, createdAt: now)
    }
    private func acceptRecords(_ records: [TimeLogEntry], mode: TimerMode, now: Int64) {
        guard !records.isEmpty else { return }
        let accepted = records.filter { $0.activeMs >= TimerLogLimits.minimumMs }
        let short = records.filter { $0.activeMs < TimerLogLimits.minimumMs }
        if !accepted.isEmpty {
            logs.append(accepted); lastRecordGroup = accepted; shortTimerNotice = nil
        } else {
            lastRecordGroup = []
            shortTimerNotice = TimerShortNotice(entries: short)
        }
    }

    func settleCountdown(now: Int64 = TimerClock.nowMs(), finishing: Bool = false) {
        let elapsed = finishing ? Int64(configuredSeconds) * 1000 : countdownElapsedMs(now: now)
        var records: [TimeLogEntry] = []
        if let link = countdownLinks.primary,
           let record = makeRecord(link, mode: .countdown, startedAt: countdownLinks.segmentStartedAt,
                                   activeMs: elapsed - countdownLinks.settledMs, now: now) { records.append(record) }
        for extra in countdownLinks.additional {
            if let record = makeRecord(extra.link, mode: .countdown, startedAt: extra.startedAt,
                                       activeMs: elapsed - extra.baselineMs, now: now) { records.append(record) }
        }
        acceptRecords(records, mode: .countdown, now: now)
        countdownLinks.settledMs = elapsed
        countdownLinks.segmentStartedAt = now
        countdownLinks.additional = countdownLinks.additional.map { AdditionalTimerLink(link: $0.link, baselineMs: elapsed, startedAt: now) }
    }

    func settleStopwatch(now: Int64 = TimerClock.nowMs()) {
        stopwatch.tick(now: now)
        let elapsed = stopwatch.elapsedMs
        var records: [TimeLogEntry] = []
        if let link = stopwatchLinks.primary,
           let record = makeRecord(link, mode: .stopwatch, startedAt: stopwatchLinks.segmentStartedAt,
                                   activeMs: elapsed - stopwatchLinks.settledMs, now: now) { records.append(record) }
        for extra in stopwatchLinks.additional {
            if let record = makeRecord(extra.link, mode: .stopwatch, startedAt: extra.startedAt,
                                       activeMs: elapsed - extra.baselineMs, now: now) { records.append(record) }
        }
        acceptRecords(records, mode: .stopwatch, now: now)
        stopwatchLinks.settledMs = elapsed
        stopwatchLinks.segmentStartedAt = now
        stopwatchLinks.additional = stopwatchLinks.additional.map { AdditionalTimerLink(link: $0.link, baselineMs: elapsed, startedAt: now) }
    }

    func setLink(_ mode: TimerMode, _ link: TimerLink?, resetExtras: Bool = true) {
        guard mode != .interval else { return }
        if mode == .countdown {
            if countdownLinks.primary?.sameTarget(link) == true || (countdownLinks.primary == nil && link == nil) { countdownLinks.primary = link; return }
            if countdownActive || phase == .done { settleCountdown() }
            countdownLinks.primary = link
            countdownLinks.settledMs = 0; countdownLinks.segmentStartedAt = TimerClock.nowMs()
            if resetExtras { countdownLinks.additional.removeAll() }
            if phase == .setup, let link, let seconds = timerPrefillSeconds(for: link) { model.setTotal(seconds) }
        } else {
            if stopwatchLinks.primary?.sameTarget(link) == true || (stopwatchLinks.primary == nil && link == nil) { stopwatchLinks.primary = link; return }
            if stopwatch.running || stopwatch.elapsedMs > 0 { settleStopwatch() }
            stopwatchLinks.primary = link
            stopwatchLinks.settledMs = 0; stopwatchLinks.segmentStartedAt = TimerClock.nowMs()
            if resetExtras { stopwatchLinks.additional.removeAll() }
        }
        afterChange()
    }

    func addLink(_ mode: TimerMode, _ link: TimerLink) {
        guard mode != .interval, !links(for: mode).contains(where: { $0.sameTarget(link) }) else { return }
        if self.link(for: mode) == nil { setLink(mode, link); return }
        let now = TimerClock.nowMs()
        if mode == .countdown {
            countdownLinks.additional.append(AdditionalTimerLink(link: link, baselineMs: countdownElapsedMs(now: now), startedAt: now))
        } else {
            stopwatch.tick(now: now)
            stopwatchLinks.additional.append(AdditionalTimerLink(link: link, baselineMs: stopwatch.elapsedMs, startedAt: now))
        }
        afterChange()
    }

    func removeLink(_ mode: TimerMode, target: TimerLink) {
        guard mode != .interval, links(for: mode).contains(where: { $0.sameTarget(target) }) else { return }
        let now = TimerClock.nowMs()
        if mode == .stopwatch { stopwatch.tick(now: now) }
        let elapsed = mode == .countdown ? countdownElapsedMs(now: now) : stopwatch.elapsedMs
        let primary = link(for: mode)?.sameTarget(target) == true
        let extra = mode == .countdown ? countdownLinks.additional.first { $0.link.sameTarget(target) }
            : stopwatchLinks.additional.first { $0.link.sameTarget(target) }
        let baseline = primary ? (mode == .countdown ? countdownLinks.settledMs : stopwatchLinks.settledMs) : extra?.baselineMs
        let started = primary ? (mode == .countdown ? countdownLinks.segmentStartedAt : stopwatchLinks.segmentStartedAt) : extra?.startedAt
        if let baseline, let started, let record = makeRecord(target, mode: mode, startedAt: started, activeMs: elapsed - baseline, now: now) {
            acceptRecords([record], mode: mode, now: now)
        }
        let remaining = mode == .countdown ? countdownLinks.additional.filter { !$0.link.sameTarget(target) }
            : stopwatchLinks.additional.filter { !$0.link.sameTarget(target) }
        let promoted = primary ? remaining.first : nil
        if mode == .countdown {
            if primary { countdownLinks.primary = promoted?.link; countdownLinks.settledMs = promoted?.baselineMs ?? elapsed; countdownLinks.segmentStartedAt = promoted?.startedAt ?? now }
            countdownLinks.additional = promoted == nil ? remaining : Array(remaining.dropFirst())
        } else {
            if primary { stopwatchLinks.primary = promoted?.link; stopwatchLinks.settledMs = promoted?.baselineMs ?? elapsed; stopwatchLinks.segmentStartedAt = promoted?.startedAt ?? now }
            stopwatchLinks.additional = promoted == nil ? remaining : Array(remaining.dropFirst())
        }
        afterChange()
    }

    func replaceLink(_ mode: TimerMode, target: TimerLink, replacement: TimerLink) {
        guard mode != .interval,
              links(for: mode).contains(where: { $0.sameTarget(target) }),
              !links(for: mode).contains(where: { $0.sameTarget(replacement) }) else { return }
        let now = TimerClock.nowMs()
        if mode == .countdown {
            let elapsed = countdownElapsedMs(now: now)
            if link(for: mode)?.sameTarget(target) == true {
                let activeMs = elapsed - countdownLinks.settledMs
                if let record = makeRecord(target, mode: mode, startedAt: countdownLinks.segmentStartedAt,
                                           activeMs: activeMs, now: now) {
                    acceptRecords([record], mode: mode, now: now)
                }
                countdownLinks.primary = replacement
                countdownLinks.settledMs = elapsed
                countdownLinks.segmentStartedAt = now
            } else if let index = countdownLinks.additional.firstIndex(where: { $0.link.sameTarget(target) }) {
                let extra = countdownLinks.additional[index]
                if let record = makeRecord(target, mode: mode, startedAt: extra.startedAt,
                                           activeMs: elapsed - extra.baselineMs, now: now) {
                    acceptRecords([record], mode: mode, now: now)
                }
                countdownLinks.additional[index] = AdditionalTimerLink(link: replacement, baselineMs: elapsed, startedAt: now)
            }
        } else {
            stopwatch.tick(now: now)
            let elapsed = stopwatch.elapsedMs
            if link(for: mode)?.sameTarget(target) == true {
                if let record = makeRecord(target, mode: mode, startedAt: stopwatchLinks.segmentStartedAt,
                                           activeMs: elapsed - stopwatchLinks.settledMs, now: now) {
                    acceptRecords([record], mode: mode, now: now)
                }
                stopwatchLinks.primary = replacement
                stopwatchLinks.settledMs = elapsed
                stopwatchLinks.segmentStartedAt = now
            } else if let index = stopwatchLinks.additional.firstIndex(where: { $0.link.sameTarget(target) }) {
                let extra = stopwatchLinks.additional[index]
                if let record = makeRecord(target, mode: mode, startedAt: extra.startedAt,
                                           activeMs: elapsed - extra.baselineMs, now: now) {
                    acceptRecords([record], mode: mode, now: now)
                }
                stopwatchLinks.additional[index] = AdditionalTimerLink(link: replacement, baselineMs: elapsed, startedAt: now)
            }
        }
        afterChange()
    }

    func unlinkAll(_ mode: TimerMode) {
        for link in links(for: mode) { removeLink(mode, target: link) }
    }
    func setCompleteReminderOnFinish(_ value: Bool) { completeReminderOnFinish = value; afterChange() }
    func logShortRun() {
        guard let notice = shortTimerNotice else { return }
        logs.append(notice.entries); lastRecordGroup = notice.entries; shortTimerNotice = nil
    }
    func dismissLogToast() { lastRecordGroup = [] }
    func dismissShortNotice() { shortTimerNotice = nil }
    func dismissRestoredNotice() { restoredMode = nil }
    func undoLastRecord() { logs.undo(Set(lastRecordGroup.map(\.id))); lastRecordGroup = [] }

    private func queueReminderCompletion(_ link: TimerLink) {
        guard link.kind == .reminder, !pendingReminderCompletions.contains(where: { $0.sameTarget(link) }) else { return }
        pendingReminderCompletions.append(link)
        processPendingReminderCompletions()
    }
    func processPendingReminderCompletions() {
        guard let reminderStore else { return }
        for link in pendingReminderCompletions {
            guard let ref = reminderStore.reminder(id: link.targetId) else { continue }
            if completeReminderOnFinish && !ref.reminder.completed {
                let id = ref.reminder.id
                reminderStore.toggleCompleted(id)
                showCompletionNotice(TimerReminderCompletion(link: link, completed: true))
            } else {
                showCompletionNotice(TimerReminderCompletion(link: link, completed: false))
            }
        }
        pendingReminderCompletions.removeAll()
        saveActive()
    }
    private func showCompletionNotice(_ notice: TimerReminderCompletion) {
        if reminderCompletionNotice == nil { reminderCompletionNotice = notice }
        else { queuedCompletionNotices.append(notice) }
    }
    private func advanceCompletionNotice() {
        reminderCompletionNotice = queuedCompletionNotices.isEmpty ? nil : queuedCompletionNotices.removeFirst()
    }
    func undoReminderCompletion() {
        guard let notice = reminderCompletionNotice, notice.completed, let store = reminderStore,
              let ref = store.reminder(id: notice.link.targetId), ref.reminder.completed else { return }
        store.toggleCompleted(ref.reminder.id)
        advanceCompletionNotice()
    }
    func completePendingReminder() {
        guard let notice = reminderCompletionNotice, !notice.completed, let store = reminderStore,
              let ref = store.reminder(id: notice.link.targetId), !ref.reminder.completed else { return }
        store.toggleCompleted(ref.reminder.id)
        reminderCompletionNotice = TimerReminderCompletion(link: notice.link, completed: true)
    }
    func dismissReminderCompletion() { advanceCompletionNotice() }

    // MARK: - Presets

    func savePreset(_ preset: TimerPreset) {
        var p = preset
        p.seconds = min(max(p.seconds, TimerLimits.minSeconds), TimerLimits.maxSeconds)
        if let i = presets.firstIndex(where: { $0.id == p.id }) { presets[i] = p } else { presets.append(p) }
        persistPresets()
    }

    func deletePreset(_ preset: TimerPreset) {
        presets.removeAll { $0.id == preset.id }
        if activePreset?.id == preset.id { activePreset = nil }
        persistPresets()
    }

    func movePresets(from: IndexSet, to: Int) {
        presets.move(fromOffsets: from, toOffset: to)
        persistPresets()
    }

    /// Opens a preset: sets its duration, links and skin, and starts it when requested.
    func openPreset(_ preset: TimerPreset) {
        if countdownActive || phase == .done { settleCountdown(); phase = .setup; remainingMs = 0; doneAlertPending = false }
        activePreset = preset
        setLink(.countdown, preset.links.first, resetExtras: true)
        for link in preset.links.dropFirst() { addLink(.countdown, link) }
        model.setTotal(preset.seconds)
        if preset.startsImmediately { startCountdown() } else { afterChange() }
    }

    func movePresetToFront(_ preset: TimerPreset) {
        guard let i = presets.firstIndex(where: { $0.id == preset.id }), i > 0 else { return }
        presets.move(fromOffsets: IndexSet(integer: i), toOffset: 0)
        persistPresets()
    }

    func clearActivePreset() {
        guard activePreset != nil, phase == .setup else { return }
        activePreset = nil
        afterChange()
    }

    var keepScreenOn: Bool {
        // Android enables the wake lock only for a running preset that opted in.
        activePreset?.keepScreenOn == true && phase == .running
    }

    private func persistPresets() {
        defaults.set(Self.encode(presets), forKey: Keys.presets)
        markWatchPresetsChanged()
        afterChange()
    }

    // MARK: - Stopwatch control

    func stopwatchToggle() {
        let wasRunning = stopwatch.running
        stopwatch.toggle()
        if wasRunning { settleStopwatch() }
        else if stopwatch.elapsedMs == 0 {
            let now = TimerClock.nowMs()
            stopwatchLinks.settledMs = 0; stopwatchLinks.segmentStartedAt = now
            stopwatchLinks.additional = stopwatchLinks.additional.map { AdditionalTimerLink(link: $0.link, baselineMs: 0, startedAt: now) }
        }
        afterChange()
    }

    /// Android's round Stop: credits what ran, then clears the stopwatch (running or not).
    func stopwatchReset() {
        settleStopwatch()
        stopwatch.reset()
        stopwatchLinks.settledMs = 0
        stopwatchLinks.segmentStartedAt = TimerClock.nowMs()
        afterChange()
    }

    /// Lap while running, reset while stopped (Apple Clock's left button).
    func stopwatchLapOrReset() {
        if stopwatch.running { stopwatch.lap() }
        else { settleStopwatch(); stopwatch.reset(); stopwatchLinks.settledMs = 0; stopwatchLinks.segmentStartedAt = TimerClock.nowMs() }
        afterChange()
    }

    // MARK: - Interval control

    func saveSequence(_ seq: IntervalSequence) {
        if let i = sequences.firstIndex(where: { $0.id == seq.id }) { sequences[i] = seq } else { sequences.append(seq) }
        persistSequences()
    }

    func deleteSequence(_ seq: IntervalSequence) {
        sequences.removeAll { $0.id == seq.id }
        if interval.sequence?.id == seq.id { interval.stop(); afterChange() }
        persistSequences()
    }

    /// Refresh saved items without interrupting a currently running timer or interval.
    func restoreLibrary(presets: [TimerPreset], sequences: [IntervalSequence]) {
        self.presets = presets
        self.sequences = sequences
        persistPresets()
        persistSequences()
    }

    func moveSequences(from: IndexSet, to: Int) {
        sequences.move(fromOffsets: from, toOffset: to)
        persistSequences()
    }

    func reorderSequences(_ drop: ListRowDrop) {
        guard var reordered = drop.reordering(sequences, by: \.id) else { return }
        // A row dragged across the pinned/unpinned boundary takes the pin state of its new neighbour.
        if let index = reordered.firstIndex(where: { $0.id == drop.source }),
           let target = reordered.first(where: { $0.id == drop.target }) {
            reordered[index].pinned = target.pinned
        }
        sequences = IntervalSequence.pinnedFirst(reordered)
        persistSequences()
    }

    /// Swipe right: pinning moves the activity to the very top; unpinning puts it first among the rest.
    func togglePinSequence(_ id: String) {
        guard let index = sequences.firstIndex(where: { $0.id == id }) else { return }
        var seq = sequences.remove(at: index)
        seq.pinned.toggle()
        if seq.pinned {
            sequences.insert(seq, at: 0)
        } else {
            sequences.insert(seq, at: sequences.firstIndex(where: { !$0.pinned }) ?? sequences.count)
        }
        persistSequences()
    }

    func startInterval(_ seq: IntervalSequence) {
        if interval.start(seq) { afterChange() }
    }

    /// Restart / Pause / Resume / Continue (Android IntervalRunContent onPrimary).
    func intervalPrimary() {
        switch interval.status {
        case .finished: if let s = interval.sequence { interval.start(s) }
        case .running: interval.pause()
        default: interval.resume()
        }
        afterChange()
    }

    func intervalStop() { interval.stop(); afterChange() }
    func intervalPrevious() { interval.previous(); afterChange() }
    func intervalSkip() { interval.skip(); afterChange() }

    private func persistSequences() {
        defaults.set(Self.encode(sequences), forKey: Keys.sequences)
        markWatchPresetsChanged()
    }

    // MARK: - Ticking

    private var needsTicking: Bool {
        phase == .running || stopwatch.running || interval.status == .running
    }

    var onWatchSyncNeeded: (() -> Void)?
    private var isApplyingWatchSync = false
    /// When the run state last changed here (or was taken from the Watch). Persisted so a relaunch neither
    /// looks newer than a later Watch change nor older than its own restored timer. 1 = "never changed" but
    /// still newer than a fresh Watch (0), so the Watch picks up an iPhone timer restored from disk.
    private lazy var lastWatchSyncUpdatedAtMs: Int64 = Self.storedWatchStamp(Keys.watchSyncUpdatedAt)
    /// When the preset / activity lists last changed here (or were taken from the Watch).
    private lazy var watchPresetsUpdatedAtMs: Int64 = Self.storedWatchStamp(Keys.watchPresetsUpdatedAt)

    private static func storedWatchStamp(_ key: String) -> Int64 {
        max((UserDefaults.standard.object(forKey: key) as? NSNumber)?.int64Value ?? 1, 1)
    }

    private func notifyWatchSync() {
        guard !isApplyingWatchSync else { return }
        lastWatchSyncUpdatedAtMs = max(TimerClock.nowMs(), lastWatchSyncUpdatedAtMs + 1)
        defaults.set(NSNumber(value: lastWatchSyncUpdatedAtMs), forKey: Keys.watchSyncUpdatedAt)
        onWatchSyncNeeded?()
    }

    private func markWatchPresetsChanged() {
        guard !isApplyingWatchSync else { return }
        watchPresetsUpdatedAtMs = max(TimerClock.nowMs(), watchPresetsUpdatedAtMs + 1)
        defaults.set(NSNumber(value: watchPresetsUpdatedAtMs), forKey: Keys.watchPresetsUpdatedAt)
    }

    private static func watchSegmentPayload(_ segment: IntervalSegment) -> WatchIntervalSegmentPayload {
        WatchIntervalSegmentPayload(title: segment.stageName.isEmpty ? segment.kind.title : segment.stageName,
                                    seconds: segment.seconds, kindRaw: segment.kind.rawValue,
                                    round: segment.round, rounds: segment.rounds, stage: segment.stage)
    }

    /// Every field is derived from stored state only (never from "now"), so exporting an unchanged timer twice
    /// gives equal values and the publisher can skip it.
    func exportWatchTimerState() -> WatchTimerSyncState {
        let stamp = lastWatchSyncUpdatedAtMs
        let phaseStr: String = switch phase {
        case .setup: "setup"
        case .running: "running"
        case .paused: "paused"
        case .done: "done"
        }
        // Receivers use the end instant for a running timer; the remaining value is only informative there.
        let cdRemaining: Int64 = phase == .running ? max(0, endAtMs - stamp) : remainingMs
        let presetPayloads = presets.map {
            WatchTimerPresetPayload(
                id: $0.id,
                title: $0.title.isEmpty ? TimerFormat.clock($0.seconds) : $0.title,
                seconds: $0.seconds,
                icon: $0.icon,
                paletteID: $0.paletteId,
                dialStyleID: $0.dialStyleId
            )
        }
        let intervalPayloads = sequences.map { seq in
            WatchIntervalPresetPayload(
                id: seq.id,
                title: seq.title,
                segments: seq.timeline().map(Self.watchSegmentPayload),
                stages: seq.stages.map {
                    WatchIntervalStagePayload(name: $0.name, warmupSeconds: $0.warmupSeconds,
                                              focusSeconds: $0.focusSeconds, restSeconds: $0.restSeconds,
                                              cooldownSeconds: $0.cooldownSeconds, rounds: $0.rounds)
                }
            )
        }
        let ivRemaining: Int64 = interval.status == .running ? max(0, interval.endAt - stamp) : interval.remainingMs
        return WatchTimerSyncState(
            updatedAtMs: stamp,
            styleID: activeStyle.rawValue,
            paletteID: activePreset?.paletteId ?? paletteId,
            presetsUpdatedAtMs: watchPresetsUpdatedAtMs,
            countdownPresets: presetPayloads,
            intervalPresets: intervalPayloads,
            countdownPhase: phaseStr,
            countdownTitle: activePreset?.title ?? "",
            countdownConfiguredSeconds: phase == .setup ? model.totalSeconds : configuredSeconds,
            countdownRemainingMs: cdRemaining,
            countdownEndAtMs: endAtMs,
            stopwatchRunning: stopwatch.running,
            stopwatchBaseMs: stopwatch.baseMs,
            stopwatchStartedAtMs: stopwatch.running ? stopwatch.startedAt : nil,
            stopwatchLapsMs: stopwatch.laps,
            intervalStatus: interval.status.rawValue,
            intervalTitle: interval.sequence?.title ?? "",
            intervalSegments: interval.segments.map(Self.watchSegmentPayload),
            intervalIndex: interval.index,
            intervalRemainingMs: ivRemaining,
            intervalEndAtMs: interval.endAt
        )
    }

    /// Countdown presets edited on the Watch. Matching ids keep their iPhone-only settings (links, theme...).
    private func applyWatchPresets(_ payloads: [WatchTimerPresetPayload]) {
        let current = Dictionary(presets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let merged: [TimerPreset] = payloads.map { payload in
            let seconds = min(max(payload.seconds, TimerLimits.minSeconds), TimerLimits.maxSeconds)
            guard var preset = current[payload.id] else {
                return TimerPreset(id: payload.id, title: payload.title, seconds: seconds, icon: payload.icon,
                                   paletteId: payload.paletteID, dialStyleId: payload.dialStyleID)
            }
            // An untitled preset is sent under its clock text; keep it untitled when that is all that came back.
            let unchangedUntitled = preset.title.isEmpty && payload.title == TimerFormat.clock(preset.seconds)
            if !unchangedUntitled { preset.title = payload.title }
            preset.seconds = seconds
            preset.icon = payload.icon
            return preset
        }
        guard merged != presets else { return }
        presets = merged
        if let active = activePreset, !merged.contains(where: { $0.id == active.id }) { activePreset = nil }
        defaults.set(Self.encode(presets), forKey: Keys.presets)
    }

    func applyWatchTimerState(_ state: WatchTimerSyncState, now: Int64 = TimerClock.nowMs()) {
        isApplyingWatchSync = true
        defer { isApplyingWatchSync = false }

        if let stamp = state.presetsUpdatedAtMs, stamp > watchPresetsUpdatedAtMs, let payloads = state.countdownPresets {
            watchPresetsUpdatedAtMs = stamp
            defaults.set(NSNumber(value: stamp), forKey: Keys.watchPresetsUpdatedAt)
            applyWatchPresets(payloads)
        }

        guard state.updatedAtMs > lastWatchSyncUpdatedAtMs else { return }
        lastWatchSyncUpdatedAtMs = state.updatedAtMs
        defaults.set(NSNumber(value: state.updatedAtMs), forKey: Keys.watchSyncUpdatedAt)

        if let s = TimerDialStyle(rawValue: state.styleID), style != s {
            style = s
        }
        if !state.paletteID.isEmpty, paletteId != state.paletteID {
            paletteId = state.paletteID
        }

        let targetPhase: TimerPhase = switch state.countdownPhase {
        case "running": .running
        case "paused": .paused
        case "done": .done
        default: .setup
        }
        let secs = min(max(state.countdownConfiguredSeconds, TimerLimits.minSeconds), TimerLimits.maxSeconds)
        configuredSeconds = secs
        if targetPhase == .setup {
            phase = .setup
            remainingMs = 0
            endAtMs = 0
            doneAlertPending = false
            model.setTotal(secs)
        } else if targetPhase == .running {
            let left = max(0, state.countdownEndAtMs - now)
            if left == 0 {
                phase = .done
                remainingMs = 0
                endAtMs = 0
            } else {
                phase = .running
                remainingMs = left
                endAtMs = state.countdownEndAtMs
                runGeneration += 1
            }
        } else if targetPhase == .paused {
            phase = .paused
            remainingMs = max(0, state.countdownRemainingMs)
            endAtMs = 0
        } else {
            phase = .done
            remainingMs = 0
            endAtMs = 0
        }

        stopwatch.applyWatchSync(
            running: state.stopwatchRunning,
            baseMs: state.stopwatchBaseMs,
            startedAt: state.stopwatchStartedAtMs ?? now,
            laps: state.stopwatchLapsMs,
            now: now
        )

        if let ivStatus = IntervalRunStatus(rawValue: state.intervalStatus) {
            let stageCount = state.intervalSegments.compactMap(\.stage).max() ?? 1
            let segs = state.intervalSegments.map {
                IntervalSegment(
                    kind: IntervalKind(rawValue: $0.kindRaw) ?? .focus,
                    seconds: $0.seconds,
                    round: $0.round ?? 0,
                    rounds: $0.rounds ?? 0,
                    stage: $0.stage ?? 1,
                    stages: stageCount,
                    stageName: $0.title == (IntervalKind(rawValue: $0.kindRaw) ?? .focus).title ? "" : $0.title
                )
            }
            let ivLeft = ivStatus == .running ? max(0, state.intervalEndAtMs - now) : state.intervalRemainingMs
            interval.applyWatchSync(
                status: ivStatus,
                segments: segs,
                index: state.intervalIndex,
                remainingMs: max(0, ivLeft),
                endAt: state.intervalEndAtMs
            )
        }

        saveActive()
        updateTicker()
        if isForeground { cancelNotifications() } else { scheduleNotifications() }
    }

    private func afterChange() {
        saveActive()
        updateTicker()
        if isForeground { cancelNotifications() } else { scheduleNotifications() }
        notifyWatchSync()
    }

    private func updateTicker() {
        if needsTicking {
            // Display rate only while a dial / timeline is on screen (see TimerFrameClock).
            let rate = frames.wantsDisplayRate ? 1.0 / 60.0 : 0.25
            if ticker != nil, tickerInterval == rate { return }
            ticker?.invalidate()
            let t = Timer(timeInterval: rate, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(t, forMode: .common)
            ticker = t
            tickerInterval = rate
            tick()
        } else {
            ticker?.invalidate()
            ticker = nil
        }
    }

    private func tick() {
        let now = TimerClock.nowMs()
        frames.objectWillChange.send()
        // Live values change silently; phase / intervalPhaseChange etc. stay @Published and still notify.
        tickingSilently = true
        defer { tickingSilently = false }
        if phase == .running {
            let left = max(endAtMs - now, 0)
            remainingMs = left
            if left == 0 {
                phase = .done
                doneAlertPending = isForeground
                settleCountdown(now: now, finishing: true)
                for link in links(for: .countdown) where link.kind == .reminder { queueReminderCompletion(link) }
                saveActive()
                if !isForeground { scheduleNotifications() }
            }
        }
        if stopwatch.running { stopwatch.tick(now: now) }
        if interval.status == .running {
            var run = interval
            let changed = run.tick(now: now)
            interval = run
            if changed { intervalPhaseChange += 1; saveActive() }
        }
        if !needsTicking { updateTicker() }
    }

    // MARK: - Audio

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        // Native playback session for the in-app alarm. Lock-screen continuation additionally
        // needs the app's background-audio capability; local notifications remain the fallback.
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
    }

    // MARK: - Notifications

    /// Sent through `NotificationCenterQueue`: removing these two alerts on the main thread when the app went
    /// to / came from the background blocked it past the 10 s watchdog (0x8BADF00D, 1.0.2 build 20).
    private struct PendingAlert: @unchecked Sendable {
        let id: String
        let content: UNNotificationContent
        let fireDate: Date
    }

    private func scheduleNotifications() {
        let ids = [Self.endNotificationId, Self.intervalNotificationId]
        var alerts: [PendingAlert] = []
        let now = TimerClock.nowMs()
        let nowDate = Date()
        if phase == .running, endAtMs > now {
            let content = UNMutableNotificationContent()
            content.title = activePreset?.displayTitle(String(localized: "Timer")) ?? String(localized: "Timer")
            content.body = String(localized: "Time's Up")
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            content.threadIdentifier = "timer"
            alerts.append(PendingAlert(id: Self.endNotificationId, content: content,
                                       fireDate: nowDate.addingTimeInterval(Double(endAtMs - now) / 1000)))
        }
        if interval.status == .running, let cur = interval.current, interval.remainingMs > 0 {
            let content = UNMutableNotificationContent()
            content.title = interval.sequence?.title ?? String(localized: "Interval")
            if let next = interval.next {
                content.body = String(localized: "\(cur.kind.title) finished. Next: \(next.kind.title)")
            } else {
                content.body = String(localized: "Complete")
            }
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            content.threadIdentifier = "timer"
            alerts.append(PendingAlert(id: Self.intervalNotificationId, content: content,
                                       fireDate: nowDate.addingTimeInterval(Double(interval.remainingMs) / 1000)))
        }
        NotificationCenterQueue.perform { center in
            center.removePendingNotificationRequests(withIdentifiers: ids)
            for alert in alerts {
                // Measured when the request is actually added, so time spent waiting here is not added on.
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(alert.fireDate.timeIntervalSinceNow, 1), repeats: false)
                center.add(UNNotificationRequest(identifier: alert.id, content: alert.content, trigger: trigger),
                           withCompletionHandler: nil)
            }
        }
    }

    private func cancelNotifications() {
        let ids = [Self.endNotificationId, Self.intervalNotificationId]
        NotificationCenterQueue.perform { center in
            center.removePendingNotificationRequests(withIdentifiers: ids)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    private func observeLifecycle() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isForeground = false
                self.saveActive()
                self.scheduleNotifications()
            }
        })
        observers.append(nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Catch up first: a run that ended in the background was already announced by the notification.
                self.tick()
                self.isForeground = true
                self.cancelNotifications()
                self.updateTicker()
            }
        })
    }

    // MARK: - Active state persistence

    private struct ActiveState: Codable {
        var phase: String
        var configuredSeconds: Int
        var remainingMs: Int64
        var endAtMs: Int64
        var runGeneration: Int
        var activePreset: TimerPreset?
        var stopwatch: StopwatchState
        var interval: IntervalRunState
        var countdownLinks: TimerModeLinkState?
        var stopwatchLinks: TimerModeLinkState?
        var completeReminderOnFinish: Bool?
        var pendingReminderCompletions: [TimerLink]?
    }

    private func saveActive() {
        let state = ActiveState(
            phase: Self.phaseName(phase), configuredSeconds: configuredSeconds, remainingMs: remainingMs,
            endAtMs: endAtMs, runGeneration: runGeneration, activePreset: activePreset,
            stopwatch: stopwatch, interval: interval,
            countdownLinks: countdownLinks, stopwatchLinks: stopwatchLinks,
            completeReminderOnFinish: completeReminderOnFinish,
            pendingReminderCompletions: pendingReminderCompletions
        )
        defaults.set(Self.encode(state), forKey: Keys.active)
    }

    private func restoreActive() {
        guard let s = Self.decode(ActiveState.self, defaults.data(forKey: Keys.active)) else { return }
        let now = TimerClock.nowMs()
        configuredSeconds = min(max(s.configuredSeconds, TimerLimits.minSeconds), TimerLimits.maxSeconds)
        runGeneration = s.runGeneration
        activePreset = s.activePreset
        countdownLinks = s.countdownLinks ?? TimerModeLinkState()
        stopwatchLinks = s.stopwatchLinks ?? TimerModeLinkState()
        completeReminderOnFinish = s.completeReminderOnFinish ?? false
        pendingReminderCompletions = s.pendingReminderCompletions ?? []
        endAtMs = s.endAtMs
        let old = Self.phase(named: s.phase)
        if old == .running || old == .paused { restoredMode = .countdown }
        else if s.stopwatch.running || s.stopwatch.elapsedMs > 0 { restoredMode = .stopwatch }
        switch old {
        case .running:
            remainingMs = max(s.endAtMs - now, 0)
            phase = remainingMs == 0 ? .done : .running
        case .paused:
            remainingMs = max(s.remainingMs, 0)
            phase = .paused
        case .done:
            remainingMs = 0
            phase = .done
        case .setup:
            remainingMs = 0
            phase = .setup
        }
        if old == .running, remainingMs == 0 {
            settleCountdown(now: now, finishing: true)
            for link in links(for: .countdown) where link.kind == .reminder { pendingReminderCompletions.append(link) }
        }
        if phase != .setup { model.setTotal(configuredSeconds) }
        stopwatch = s.stopwatch
        stopwatch.tick(now: now)
        var run = s.interval
        _ = run.tick(now: now)
        interval = run
    }

    deinit {
        ticker?.invalidate()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    private static func phaseName(_ p: TimerPhase) -> String {
        switch p {
        case .setup: "setup"
        case .running: "running"
        case .paused: "paused"
        case .done: "done"
        }
    }

    private static func phase(named name: String) -> TimerPhase {
        switch name {
        case "running": .running
        case "paused": .paused
        case "done": .done
        default: .setup
        }
    }

    private static func encode<T: Encodable>(_ value: T) -> Data? { try? JSONEncoder().encode(value) }
    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

/// Fires once per TimerStore tick while a timer runs. Observed only by TimerLive.
///
/// Ticks run at display rate only while a live readout (TimerLive) is on screen. They used to run at
/// 60 Hz for as long as any timer ran, on every page and with the Timer tab closed, so the app kept
/// doing per-frame work in the background; elsewhere a slow tick is enough (the timer's own end time
/// is exact, and cards / widgets show whole seconds).
@MainActor
final class TimerFrameClock: ObservableObject {
    private var liveViews = 0
    /// Called when display-rate ticking starts or stops being needed.
    var onDemandChange: (@MainActor () -> Void)?

    var wantsDisplayRate: Bool { liveViews > 0 }

    func liveAppeared() {
        liveViews += 1
        if liveViews == 1 { onDemandChange?() }
    }

    func liveDisappeared() {
        guard liveViews > 0 else { return }
        liveViews -= 1
        if liveViews == 0 { onDemandChange?() }
    }
}

/// Re-evaluates its content on every timer frame, keeping the 60 Hz redraw inside this subtree.
struct TimerLive<Content: View>: View {
    @ObservedObject var clock: TimerFrameClock
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .onAppear { clock.liveAppeared() }
            .onDisappear { clock.liveDisappeared() }
    }
}
