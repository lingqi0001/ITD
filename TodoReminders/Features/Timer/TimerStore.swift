import SwiftUI
import UIKit
import UserNotifications

/// Everything the timer tab keeps alive while its pages come and go (Android TimerHostState + RunTimerHost):
/// the countdown, the stopwatch, the interval runner, the chosen skin and the saved presets / sequences.
@MainActor
final class TimerStore: ObservableObject {
    // MARK: Appearance

    @Published var style: TimerDialStyle { didSet { defaults.set(style.rawValue, forKey: Keys.style) } }
    @Published var paletteId: String { didSet { defaults.set(paletteId, forKey: Keys.palette) } }
    /// The user's last custom pairing, so the "Custom" chip remembers it.
    @Published var customPaletteId: String { didSet { defaults.set(customPaletteId, forKey: Keys.customPalette) } }
    @Published var glowAnimated: Bool { didSet { defaults.set(glowAnimated, forKey: Keys.glow) } }
    @Published var mode: TimerMode { didSet { defaults.set(mode.rawValue, forKey: Keys.mode) } }

    var palette: TimerPalette { TimerPalettes.palette(id: activePreset?.paletteId ?? paletteId) }
    var activeStyle: TimerDialStyle {
        activePreset?.dialStyleId.flatMap(TimerDialStyle.init(rawValue:)) ?? style
    }
    var activeGlowAnimated: Bool { activePreset?.glowAnimated ?? glowAnimated }

    // MARK: Countdown

    /// Rotary set-up model shared by every face.
    let model: TimerDialModel
    @Published private(set) var phase: TimerPhase = .setup
    @Published private(set) var configuredSeconds: Int = 25 * 60
    @Published private(set) var remainingMs: Int64 = 0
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

    @Published private(set) var stopwatch = StopwatchState()

    // MARK: Interval

    @Published private(set) var sequences: [IntervalSequence] = []
    @Published private(set) var interval = IntervalRunState()
    /// Bumped whenever the interval run changes phase by itself (for haptics in the view).
    @Published private(set) var intervalPhaseChange = 0

    // MARK: Private

    private let defaults = UserDefaults.standard
    private var ticker: Timer?
    private var observers: [NSObjectProtocol] = []
    private var isForeground = true

    private enum Keys {
        static let style = "timer.style"
        static let palette = "timer.palette"
        static let customPalette = "timer.customPalette"
        static let glow = "timer.glowAnimated"
        static let mode = "timer.mode"
        static let lastDuration = "timer.lastDuration"
        static let presets = "timer.presets"
        static let recents = "timer.recents"
        static let sequences = "timer.intervals"
        static let active = "timer.activeState"
    }

    static let endNotificationId = "timer.end"
    static let intervalNotificationId = "timer.interval"

    init() {
        let d = UserDefaults.standard
        style = d.string(forKey: Keys.style).flatMap(TimerDialStyle.init(rawValue:)) ?? .classic
        paletteId = d.string(forKey: Keys.palette) ?? TimerPalettes.all[0].id
        customPaletteId = d.string(forKey: Keys.customPalette)
            ?? TimerPalettes.customId(face: TimerPalettes.defaultCustomFace, accent: TimerPalettes.defaultCustomAccent)
        glowAnimated = d.object(forKey: Keys.glow) as? Bool ?? true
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
        updateTicker()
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
        restartedFromDone = phase == .done
        runGeneration += 1
        configuredSeconds = model.totalSeconds
        remainingMs = Int64(configuredSeconds) * 1000
        endAtMs = now + remainingMs
        phase = .running
        doneAlertPending = false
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

    /// Opens a preset: sets its duration and skin, and starts it when it starts immediately.
    func openPreset(_ preset: TimerPreset) {
        if countdownActive || phase == .done { phase = .setup; remainingMs = 0; doneAlertPending = false }
        activePreset = preset
        model.setTotal(preset.seconds)
        if preset.startsImmediately { startCountdown() } else { afterChange() }
    }

    func clearActivePreset() {
        guard activePreset != nil, phase == .setup else { return }
        activePreset = nil
        afterChange()
    }

    var keepScreenOn: Bool {
        let running = phase == .running || stopwatch.running || interval.status == .running
        return running || (activePreset?.keepScreenOn == true && countdownActive)
    }

    private func persistPresets() {
        defaults.set(Self.encode(presets), forKey: Keys.presets)
        afterChange()
    }

    // MARK: - Stopwatch control

    func stopwatchToggle() {
        stopwatch.toggle()
        afterChange()
    }

    /// Lap while running, reset while stopped (Apple Clock's left button).
    func stopwatchLapOrReset() {
        if stopwatch.running { stopwatch.lap() } else { stopwatch.reset() }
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

    func moveSequences(from: IndexSet, to: Int) {
        sequences.move(fromOffsets: from, toOffset: to)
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
    }

    // MARK: - Ticking

    private var needsTicking: Bool {
        phase == .running || stopwatch.running || interval.status == .running
    }

    private func afterChange() {
        saveActive()
        updateTicker()
        if isForeground { cancelNotifications() } else { scheduleNotifications() }
    }

    private func updateTicker() {
        if needsTicking {
            guard ticker == nil else { return }
            let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(t, forMode: .common)
            ticker = t
            tick()
        } else {
            ticker?.invalidate()
            ticker = nil
        }
    }

    private func tick() {
        let now = TimerClock.nowMs()
        if phase == .running {
            let left = max(endAtMs - now, 0)
            remainingMs = left
            if left == 0 {
                phase = .done
                doneAlertPending = isForeground
                saveActive()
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

    // MARK: - Notifications

    private func scheduleNotifications() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.endNotificationId, Self.intervalNotificationId])
        let now = TimerClock.nowMs()
        if phase == .running, endAtMs > now {
            let content = UNMutableNotificationContent()
            content.title = activePreset?.displayTitle(String(localized: "Timer")) ?? String(localized: "Timer")
            content.body = String(localized: "Time's Up")
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            content.threadIdentifier = "timer"
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(Double(endAtMs - now) / 1000, 1), repeats: false)
            center.add(UNNotificationRequest(identifier: Self.endNotificationId, content: content, trigger: trigger), withCompletionHandler: nil)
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
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(Double(interval.remainingMs) / 1000, 1), repeats: false)
            center.add(UNNotificationRequest(identifier: Self.intervalNotificationId, content: content, trigger: trigger), withCompletionHandler: nil)
        }
    }

    private func cancelNotifications() {
        let ids = [Self.endNotificationId, Self.intervalNotificationId]
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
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
    }

    private func saveActive() {
        let state = ActiveState(
            phase: Self.phaseName(phase), configuredSeconds: configuredSeconds, remainingMs: remainingMs,
            endAtMs: endAtMs, runGeneration: runGeneration, activePreset: activePreset,
            stopwatch: stopwatch, interval: interval
        )
        defaults.set(Self.encode(state), forKey: Keys.active)
    }

    private func restoreActive() {
        guard let s = Self.decode(ActiveState.self, defaults.data(forKey: Keys.active)) else { return }
        let now = TimerClock.nowMs()
        configuredSeconds = min(max(s.configuredSeconds, TimerLimits.minSeconds), TimerLimits.maxSeconds)
        runGeneration = s.runGeneration
        activePreset = s.activePreset
        endAtMs = s.endAtMs
        let old = Self.phase(named: s.phase)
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
        if phase != .setup { model.setTotal(configuredSeconds) }
        stopwatch = s.stopwatch
        stopwatch.tick(now: now)
        var run = s.interval
        _ = run.tick(now: now)
        interval = run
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
