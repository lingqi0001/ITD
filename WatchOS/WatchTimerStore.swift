import Combine
import Foundation
import SwiftUI
import WatchKit

enum IntervalKind: String, Codable, CaseIterable, Identifiable {
    case warmup, focus, rest, cooldown

    var id: String { rawValue }
    var title: String {
        switch self {
        case .warmup: String(localized: "Warm-up")
        case .focus: String(localized: "Focus")
        case .rest: String(localized: "Rest")
        case .cooldown: String(localized: "Cool-down")
        }
    }
    var color: Color {
        switch self {
        case .warmup: Color(argb: 0xFFFF9500)
        case .focus: Color(argb: 0xFF0A84FF)
        case .rest: Color(argb: 0xFF34C759)
        case .cooldown: Color(argb: 0xFF5AC8FA)
        }
    }
}

enum IntervalRunStatus: String {
    case idle, running, paused, waiting, finished
}

enum TimerFormat {
    static func clock(_ totalSeconds: Int) -> String {
        let value = max(totalSeconds, 0)
        let hours = value / 3600
        let minutes = (value / 60) % 60
        let seconds = value % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }

    static func stopwatchMain(_ milliseconds: Int64) -> String {
        let value = Int(max(milliseconds, 0) / 1000)
        let hours = value / 3600
        let minutes = (value / 60) % 60
        let seconds = value % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }

    static func stopwatchFraction(_ milliseconds: Int64) -> String {
        String(format: ".%02d", Int((milliseconds % 1000) / 10))
    }
}

enum WatchTimerMode: String, CaseIterable, Hashable, Identifiable {
    case stopwatch, countdown, interval

    var id: String { rawValue }
    var title: String {
        switch self {
        case .stopwatch: String(localized: "Stopwatch")
        case .countdown: String(localized: "Timer")
        case .interval: String(localized: "Interval")
        }
    }
    var symbol: String {
        switch self {
        case .stopwatch: "stopwatch"
        case .countdown: "hourglass"
        case .interval: "arrow.triangle.2.circlepath"
        }
    }
}

struct WatchCountdownPreset: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var seconds: Int
    var icon: String
    /// Carried through so presets sent back to the iPhone keep their skin.
    var paletteID: String? = nil
    var dialStyleID: String? = nil

    static let defaults = [
        WatchCountdownPreset(id: "pomodoro", title: String(localized: "Pomodoro"), seconds: 25 * 60, icon: "timer"),
        WatchCountdownPreset(id: "short-break", title: String(localized: "Short break"), seconds: 5 * 60, icon: "cup.and.saucer"),
        WatchCountdownPreset(id: "long-break", title: String(localized: "Long break"), seconds: 15 * 60, icon: "bed.double"),
        WatchCountdownPreset(id: "workout", title: String(localized: "Workout"), seconds: 45 * 60, icon: "figure.run"),
        WatchCountdownPreset(id: "tea", title: String(localized: "Tea"), seconds: 3 * 60, icon: "mug")
    ]
}

enum WatchIntervalLoop: String, Codable, CaseIterable, Identifiable {
    case focusAndRest, focusOnly, restOnly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .focusAndRest: String(localized: "Focus + Rest")
        case .focusOnly: String(localized: "Focus only")
        case .restOnly: String(localized: "Rest only")
        }
    }
}

struct WatchIntervalStage: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    var name: String
    var warmupMinutes: Int
    var focusMinutes: Int
    var restMinutes: Int
    var cooldownMinutes: Int
    var rounds: Int
    var loop: WatchIntervalLoop
}

struct WatchIntervalPreset: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var stages: [WatchIntervalStage]
    /// The exact run of an iPhone activity (custom steps and loops don't fit the Watch stage model).
    /// Cleared as soon as the stages are edited on the Watch.
    var exactSegments: [WatchIntervalSegmentPayload]? = nil

    var segments: [WatchIntervalSegment] {
        if let exactSegments {
            return exactSegments.filter { $0.seconds > 0 }.map {
                WatchIntervalSegment(title: $0.title, seconds: $0.seconds,
                                     kind: IntervalKind(rawValue: $0.kindRaw) ?? .focus,
                                     stage: $0.stage ?? 1, round: $0.round ?? 0, rounds: $0.rounds ?? 0)
            }
        }
        return stages.enumerated().flatMap { index, stage in
            var values: [WatchIntervalSegment] = []
            func append(_ title: String, _ minutes: Int, _ kind: IntervalKind) {
                guard minutes > 0 else { return }
                values.append(WatchIntervalSegment(title: title, seconds: minutes * 60, kind: kind,
                                                   stage: index + 1, round: 0, rounds: stage.rounds))
            }
            append(String(localized: "Warm-up"), stage.warmupMinutes, .warmup)
            for round in 1...max(stage.rounds, 1) {
                if stage.loop != .restOnly {
                    values.append(WatchIntervalSegment(title: String(localized: "Focus"),
                                                       seconds: max(stage.focusMinutes, 0) * 60,
                                                       kind: .focus, stage: index + 1, round: round,
                                                       rounds: max(stage.rounds, 1)))
                }
                if stage.loop != .focusOnly, stage.restMinutes > 0 {
                    values.append(WatchIntervalSegment(title: String(localized: "Rest"),
                                                       seconds: stage.restMinutes * 60, kind: .rest,
                                                       stage: index + 1, round: round,
                                                       rounds: max(stage.rounds, 1)))
                }
            }
            append(String(localized: "Cool-down"), stage.cooldownMinutes, .cooldown)
            return values.filter { $0.seconds > 0 }
        }
    }

    var totalSeconds: Int { segments.reduce(0) { $0 + $1.seconds } }

    static let defaults = [
        WatchIntervalPreset(id: "focus-35", title: String(localized: "Focus · 35 min"), stages: [
            WatchIntervalStage(name: String(localized: "Focus"), warmupMinutes: 5, focusMinutes: 25, restMinutes: 5,
                               cooldownMinutes: 0, rounds: 1, loop: .focusAndRest)
        ]),
        WatchIntervalPreset(id: "training", title: String(localized: "Training rhythm"), stages: [
            WatchIntervalStage(name: String(localized: "Training"), warmupMinutes: 5, focusMinutes: 3, restMinutes: 1,
                               cooldownMinutes: 5, rounds: 4, loop: .focusAndRest)
        ]),
        WatchIntervalPreset(id: "study", title: String(localized: "Study cycles"), stages: [
            WatchIntervalStage(name: String(localized: "Study"), warmupMinutes: 2, focusMinutes: 25, restMinutes: 5,
                               cooldownMinutes: 0, rounds: 4, loop: .focusAndRest)
        ])
    ]
}

struct WatchIntervalSegment: Identifiable, Hashable {
    var id: String { "\(stage)-\(round)-\(kind.rawValue)-\(title)" }
    var title: String
    var seconds: Int
    var kind: IntervalKind
    var stage: Int
    var round: Int
    var rounds: Int
}

@MainActor
final class WatchTimerStore: ObservableObject {
    @Published private(set) var countdownPresets: [WatchCountdownPreset]
    @Published private(set) var intervalPresets: [WatchIntervalPreset]
    @Published var selectedStyle: TimerDialStyle
    @Published var selectedPaletteID: String
    @Published var selectedSeconds = 25 * 60
    @Published var selectedCountdownTitle = String(localized: "Pomodoro")
    @Published var selectedInterval: WatchIntervalPreset = WatchIntervalPreset.defaults[0]
    @Published private(set) var countdownPhase: TimerPhase = .setup
    @Published private(set) var countdownEnd: Date?
    @Published private(set) var countdownPaused = 0
    @Published private(set) var countdownTotal = 25 * 60
    @Published private(set) var stopwatchRunning = false
    @Published private(set) var stopwatchBase: Int64 = 0
    @Published private(set) var stopwatchStartedAt: Date?
    @Published private(set) var stopwatchLaps: [Int64] = []
    @Published private(set) var intervalSegments: [WatchIntervalSegment] = []
    @Published private(set) var intervalIndex = 0
    @Published private(set) var intervalStatus: IntervalRunStatus = .idle
    @Published private(set) var intervalEnd: Date?
    @Published private(set) var intervalPaused = 0
    @Published private(set) var activeIntervalTitle = ""
    @Published private(set) var tickDate = Date()

    private var ticker: AnyCancellable?
    private let defaults = UserDefaults.standard

    init() {
        countdownPresets = Self.decode([WatchCountdownPreset].self, key: "watch.timer.countdownPresets")
            ?? WatchCountdownPreset.defaults
        intervalPresets = Self.decode([WatchIntervalPreset].self, key: "watch.timer.intervalPresets")
            ?? WatchIntervalPreset.defaults
        selectedStyle = TimerDialStyle(rawValue: defaults.string(forKey: "watch.timer.face") ?? "")
            ?? .classic
        selectedPaletteID = defaults.string(forKey: "watch.timer.palette") ?? "black_orange"
        presetsUpdatedAtMs = (defaults.object(forKey: Self.presetsUpdatedAtKey) as? NSNumber)?.int64Value ?? 0
        if let first = intervalPresets.first { selectedInterval = first }
    }

    var palette: TimerPalette { TimerPalettes.palette(id: selectedPaletteID) }
    var currentCountdownSeconds: Int {
        guard countdownPhase == .running, let countdownEnd else {
            return countdownPhase == .paused ? countdownPaused : selectedSeconds
        }
        return max(Int(ceil(countdownEnd.timeIntervalSince(tickDate))), 0)
    }
    var stopwatchElapsedMs: Int64 {
        let live = stopwatchRunning ? Int64(max(tickDate.timeIntervalSince(stopwatchStartedAt ?? tickDate), 0) * 1000) : 0
        return stopwatchBase + live
    }
    var intervalRemainingSeconds: Int {
        guard intervalStatus == .running, let intervalEnd else {
            return intervalStatus == .paused ? intervalPaused : 0
        }
        return max(Int(ceil(intervalEnd.timeIntervalSince(tickDate))), 0)
    }
    var currentIntervalSegment: WatchIntervalSegment? {
        intervalSegments.indices.contains(intervalIndex) ? intervalSegments[intervalIndex] : nil
    }
    var nextIntervalSegment: WatchIntervalSegment? {
        intervalSegments.indices.contains(intervalIndex + 1) ? intervalSegments[intervalIndex + 1] : nil
    }

    func choose(_ preset: WatchCountdownPreset) {
        selectedSeconds = preset.seconds
        selectedCountdownTitle = preset.title
    }

    func saveCountdownPreset(title: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let preset = WatchCountdownPreset(id: UUID().uuidString, title: name,
                                          seconds: selectedSeconds, icon: "timer")
        countdownPresets.append(preset)
        persist(countdownPresets, key: "watch.timer.countdownPresets")
        selectedCountdownTitle = name
        markPresetsChanged()
        notifySync()
    }

    func deleteCountdownPreset(_ preset: WatchCountdownPreset) {
        guard !WatchCountdownPreset.defaults.contains(where: { $0.id == preset.id }) else { return }
        countdownPresets.removeAll { $0.id == preset.id }
        persist(countdownPresets, key: "watch.timer.countdownPresets")
        markPresetsChanged()
        notifySync()
    }

    func saveIntervalPreset(_ preset: WatchIntervalPreset) {
        if let index = intervalPresets.firstIndex(where: { $0.id == preset.id }) {
            intervalPresets[index] = preset
        } else {
            intervalPresets.append(preset)
        }
        persist(intervalPresets, key: "watch.timer.intervalPresets")
        selectedInterval = preset
    }

    func addIntervalPreset() {
        let next = WatchIntervalPreset(id: UUID().uuidString, title: String(localized: "New interval"),
                                       stages: [WatchIntervalStage(name: String(localized: "Stage 1"),
                                                                   warmupMinutes: 1, focusMinutes: 5,
                                                                   restMinutes: 1, cooldownMinutes: 0,
                                                                   rounds: 2, loop: .focusAndRest)])
        intervalPresets.append(next)
        persist(intervalPresets, key: "watch.timer.intervalPresets")
        selectedInterval = next
    }

    func updateInterval(_ preset: WatchIntervalPreset) {
        selectedInterval = preset
        saveIntervalPreset(preset)
    }

    func deleteIntervalPreset(_ preset: WatchIntervalPreset) {
        guard !WatchIntervalPreset.defaults.contains(where: { $0.id == preset.id }) else { return }
        intervalPresets.removeAll { $0.id == preset.id }
        persist(intervalPresets, key: "watch.timer.intervalPresets")
        if selectedInterval.id == preset.id, let first = intervalPresets.first {
            selectedInterval = first
        }
    }

    var onLocalStateChanged: ((WatchTimerSyncState) -> Void)?
    /// When the run state last changed here or was taken from the iPhone (a change time, never a send time).
    private var lastSyncedAtMs: Int64 = 0
    /// When the preset lists last changed. 0 = never received from the iPhone; until then Watch-only presets
    /// are not sent, so the built-in Watch defaults can't overwrite the iPhone's list.
    private var presetsUpdatedAtMs: Int64 = 0
    private var isApplyingRemote = false
    private static let presetsUpdatedAtKey = "watch.timer.presetsUpdatedAt"

    private static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    private func notifySync() {
        guard !isApplyingRemote else { return }
        lastSyncedAtMs = max(Self.nowMs(), lastSyncedAtMs + 1)
        onLocalStateChanged?(exportSyncState())
    }

    private func markPresetsChanged() {
        guard presetsUpdatedAtMs > 0 else { return }
        presetsUpdatedAtMs = max(Self.nowMs(), presetsUpdatedAtMs + 1)
        defaults.set(NSNumber(value: presetsUpdatedAtMs), forKey: Self.presetsUpdatedAtKey)
    }

    func exportSyncState() -> WatchTimerSyncState {
        let phaseStr: String = switch countdownPhase {
        case .setup: "setup"
        case .running: "running"
        case .paused: "paused"
        case .done: "done"
        }
        let cdRemainingMs = Int64(currentCountdownSeconds) * 1000
        let cdEndMs = countdownEnd.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
        let ivRemainingMs = Int64(intervalRemainingSeconds) * 1000
        let ivEndMs = intervalEnd.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
        let builtInIDs = Set(WatchCountdownPreset.defaults.map(\.id))
        let presetPayloads: [WatchTimerPresetPayload]? = presetsUpdatedAtMs > 0
            ? countdownPresets.filter { !builtInIDs.contains($0.id) }.map {
                WatchTimerPresetPayload(id: $0.id, title: $0.title, seconds: $0.seconds, icon: $0.icon,
                                        paletteID: $0.paletteID, dialStyleID: $0.dialStyleID)
            }
            : nil
        return WatchTimerSyncState(
            updatedAtMs: lastSyncedAtMs,
            styleID: selectedStyle.rawValue,
            paletteID: selectedPaletteID,
            presetsUpdatedAtMs: presetsUpdatedAtMs > 0 ? presetsUpdatedAtMs : nil,
            countdownPresets: presetPayloads,
            countdownPhase: phaseStr,
            countdownTitle: selectedCountdownTitle,
            countdownConfiguredSeconds: countdownPhase == .setup ? selectedSeconds : countdownTotal,
            countdownRemainingMs: cdRemainingMs,
            countdownEndAtMs: cdEndMs,
            stopwatchRunning: stopwatchRunning,
            stopwatchBaseMs: stopwatchBase,
            stopwatchStartedAtMs: stopwatchStartedAt.map { Int64($0.timeIntervalSince1970 * 1000) },
            stopwatchLapsMs: stopwatchLaps,
            intervalStatus: intervalStatus.rawValue,
            intervalTitle: activeIntervalTitle,
            intervalSegments: intervalSegments.map {
                WatchIntervalSegmentPayload(title: $0.title, seconds: $0.seconds, kindRaw: $0.kind.rawValue,
                                            round: $0.round, rounds: $0.rounds, stage: $0.stage)
            },
            intervalIndex: intervalIndex,
            intervalRemainingMs: ivRemainingMs,
            intervalEndAtMs: ivEndMs
        )
    }

    private func applyRemotePresets(_ state: WatchTimerSyncState) {
        guard let stamp = state.presetsUpdatedAtMs, stamp > presetsUpdatedAtMs else { return }
        presetsUpdatedAtMs = stamp
        defaults.set(NSNumber(value: stamp), forKey: Self.presetsUpdatedAtKey)

        if let payloads = state.countdownPresets {
            let mapped = payloads.isEmpty ? WatchCountdownPreset.defaults : payloads.map {
                WatchCountdownPreset(id: $0.id, title: $0.title, seconds: $0.seconds, icon: $0.icon,
                                     paletteID: $0.paletteID, dialStyleID: $0.dialStyleID)
            }
            if countdownPresets != mapped {
                countdownPresets = mapped
                persist(mapped, key: "watch.timer.countdownPresets")
            }
        }

        if let payloads = state.intervalPresets {
            let mapped = payloads.isEmpty ? WatchIntervalPreset.defaults : payloads.map(Self.intervalPreset(from:))
            if intervalPresets != mapped {
                intervalPresets = mapped
                persist(mapped, key: "watch.timer.intervalPresets")
            }
            if let match = mapped.first(where: { $0.id == selectedInterval.id }) {
                selectedInterval = match
            } else if let first = mapped.first {
                selectedInterval = first
            }
        }
    }

    private static func intervalPreset(from payload: WatchIntervalPresetPayload) -> WatchIntervalPreset {
        func minutes(_ seconds: Int) -> Int { max(Int((Double(seconds) / 60).rounded()), 0) }
        let stages = (payload.stages ?? []).enumerated().map { index, stage in
            WatchIntervalStage(id: "\(payload.id)-stage-\(index)",
                               name: stage.name.isEmpty ? String(localized: "Stage \(index + 1)") : stage.name,
                               warmupMinutes: minutes(stage.warmupSeconds), focusMinutes: minutes(stage.focusSeconds),
                               restMinutes: minutes(stage.restSeconds), cooldownMinutes: minutes(stage.cooldownSeconds),
                               rounds: max(stage.rounds, 1), loop: .focusAndRest)
        }
        return WatchIntervalPreset(id: payload.id, title: payload.title, stages: stages,
                                   exactSegments: payload.segments)
    }

    func applyRemoteState(_ state: WatchTimerSyncState) {
        isApplyingRemote = true
        defer { isApplyingRemote = false }
        applyRemotePresets(state)

        guard state.updatedAtMs > lastSyncedAtMs else { return }
        lastSyncedAtMs = state.updatedAtMs

        if let style = TimerDialStyle(rawValue: state.styleID), selectedStyle != style {
            selectedStyle = style
            defaults.set(style.rawValue, forKey: "watch.timer.face")
        }
        if !state.paletteID.isEmpty, selectedPaletteID != state.paletteID {
            selectedPaletteID = state.paletteID
            defaults.set(state.paletteID, forKey: "watch.timer.palette")
        }

        if !state.countdownTitle.isEmpty {
            selectedCountdownTitle = state.countdownTitle
        }
        let secs = max(state.countdownConfiguredSeconds, 1)
        countdownTotal = secs
        switch state.countdownPhase {
        case "running":
            let endDate = Date(timeIntervalSince1970: TimeInterval(state.countdownEndAtMs) / 1000)
            if endDate <= Date() {
                countdownEnd = nil
                countdownPaused = 0
                countdownPhase = .done
            } else {
                countdownEnd = endDate
                countdownPaused = 0
                countdownPhase = .running
            }
        case "paused":
            countdownEnd = nil
            countdownPaused = max(Int(ceil(Double(state.countdownRemainingMs) / 1000)), 0)
            countdownPhase = .paused
        case "done":
            countdownEnd = nil
            countdownPaused = 0
            countdownPhase = .done
        default:
            countdownEnd = nil
            countdownPaused = 0
            countdownPhase = .setup
            selectedSeconds = secs
        }

        stopwatchRunning = state.stopwatchRunning
        stopwatchBase = state.stopwatchBaseMs
        stopwatchStartedAt = state.stopwatchStartedAtMs.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) }
        stopwatchLaps = state.stopwatchLapsMs

        if let ivStatus = IntervalRunStatus(rawValue: state.intervalStatus) {
            intervalStatus = ivStatus
            if !state.intervalTitle.isEmpty { activeIntervalTitle = state.intervalTitle }
            if !state.intervalSegments.isEmpty {
                intervalSegments = state.intervalSegments.enumerated().map { idx, seg in
                    WatchIntervalSegment(
                        title: seg.title,
                        seconds: seg.seconds,
                        kind: IntervalKind(rawValue: seg.kindRaw) ?? .focus,
                        stage: seg.stage ?? 1,
                        round: seg.round ?? idx + 1,
                        rounds: seg.rounds ?? state.intervalSegments.count
                    )
                }
            }
            intervalIndex = max(0, min(state.intervalIndex, max(intervalSegments.count - 1, 0)))
            if ivStatus == .running {
                intervalEnd = Date(timeIntervalSince1970: TimeInterval(state.intervalEndAtMs) / 1000)
                intervalPaused = max(Int(ceil(Double(state.intervalRemainingMs) / 1000)), 0)
            } else {
                intervalEnd = nil
                intervalPaused = max(Int(ceil(Double(state.intervalRemainingMs) / 1000)), 0)
            }
        }

        if countdownPhase == .running || stopwatchRunning || intervalStatus == .running {
            startTicker()
        } else {
            stopTickerIfIdle()
        }
    }

    func setFace(_ face: TimerDialStyle) {
        selectedStyle = face
        defaults.set(face.rawValue, forKey: "watch.timer.face")
        notifySync()
    }

    func setPalette(_ palette: TimerPalette) {
        selectedPaletteID = palette.id
        defaults.set(palette.id, forKey: "watch.timer.palette")
        notifySync()
    }

    func startCountdown() {
        countdownTotal = max(selectedSeconds, 1)
        countdownPaused = 0
        countdownEnd = Date().addingTimeInterval(TimeInterval(countdownTotal))
        countdownPhase = .running
        WKInterfaceDevice.current().play(.start)
        startTicker()
        notifySync()
    }

    func toggleCountdown() {
        if countdownPhase == .running {
            countdownPaused = currentCountdownSeconds
            countdownEnd = nil
            countdownPhase = .paused
            WKInterfaceDevice.current().play(.click)
            stopTickerIfIdle()
        } else if countdownPhase == .paused {
            countdownEnd = Date().addingTimeInterval(TimeInterval(countdownPaused))
            countdownPhase = .running
            WKInterfaceDevice.current().play(.start)
            startTicker()
        } else {
            startCountdown()
            return
        }
        notifySync()
    }

    func resetCountdown() {
        countdownEnd = nil
        countdownPaused = 0
        countdownPhase = .setup
        WKInterfaceDevice.current().play(.stop)
        stopTickerIfIdle()
        notifySync()
    }

    func toggleStopwatch() {
        if stopwatchRunning {
            stopwatchBase = stopwatchElapsedMs
            stopwatchStartedAt = nil
            stopwatchRunning = false
            WKInterfaceDevice.current().play(.click)
        } else {
            stopwatchStartedAt = Date()
            stopwatchRunning = true
            WKInterfaceDevice.current().play(.start)
            startTicker()
        }
        stopTickerIfIdle()
        notifySync()
    }

    func lapOrResetStopwatch() {
        if stopwatchRunning {
            stopwatchLaps.append(stopwatchElapsedMs)
            WKInterfaceDevice.current().play(.click)
        } else {
            stopwatchBase = 0
            stopwatchStartedAt = nil
            stopwatchLaps = []
            WKInterfaceDevice.current().play(.stop)
        }
        stopTickerIfIdle()
        notifySync()
    }

    func startInterval(_ preset: WatchIntervalPreset? = nil) {
        let plan = preset ?? selectedInterval
        let segments = plan.segments
        guard !segments.isEmpty else { return }
        selectedInterval = plan
        activeIntervalTitle = plan.title
        intervalSegments = segments
        intervalIndex = 0
        intervalPaused = segments[0].seconds
        intervalEnd = Date().addingTimeInterval(TimeInterval(segments[0].seconds))
        intervalStatus = .running
        WKInterfaceDevice.current().play(.start)
        startTicker()
        notifySync()
    }

    func toggleInterval() {
        switch intervalStatus {
        case .running:
            intervalPaused = intervalRemainingSeconds
            intervalEnd = nil
            intervalStatus = .paused
            WKInterfaceDevice.current().play(.click)
            stopTickerIfIdle()
        case .paused:
            intervalEnd = Date().addingTimeInterval(TimeInterval(intervalPaused))
            intervalStatus = .running
            WKInterfaceDevice.current().play(.start)
            startTicker()
        case .waiting:
            advanceInterval()
            return
        case .finished:
            startInterval()
            return
        case .idle:
            return
        }
        notifySync()
    }

    func skipInterval() {
        advanceInterval()
        notifySync()
    }

    /// Back to the start of the current phase, or to the previous one when it has barely begun.
    func previousInterval() {
        guard !intervalSegments.isEmpty, intervalStatus != .idle else { return }
        let target: Int
        if intervalStatus == .finished {
            target = intervalSegments.count - 1
        } else if let current = currentIntervalSegment {
            let remaining = intervalStatus == .running
                ? (intervalEnd.map { max(Int(ceil($0.timeIntervalSinceNow)), 0) } ?? 0)
                : intervalPaused
            let played = current.seconds - remaining
            target = (played < 3 && intervalIndex > 0) ? intervalIndex - 1 : intervalIndex
        } else {
            return
        }
        let wasPaused = intervalStatus == .paused
        intervalIndex = target
        let seconds = max(intervalSegments[target].seconds, 1)
        intervalPaused = seconds
        if wasPaused {
            intervalEnd = nil
            intervalStatus = .paused
            stopTickerIfIdle()
        } else {
            intervalEnd = Date().addingTimeInterval(TimeInterval(seconds))
            intervalStatus = .running
            startTicker()
        }
        WKInterfaceDevice.current().play(.directionDown)
    }

    func stopInterval() {
        intervalStatus = .idle
        intervalEnd = nil
        intervalSegments = []
        intervalIndex = 0
        WKInterfaceDevice.current().play(.stop)
        stopTickerIfIdle()
    }

    private func settleRuns() {
        if countdownPhase == .running, currentCountdownSeconds == 0 {
            countdownPhase = .done
            countdownEnd = nil
            WKInterfaceDevice.current().play(.notification)
        }
        if intervalStatus == .running, var end = intervalEnd, end <= tickDate {
            while intervalStatus == .running, end <= tickDate {
                guard intervalIndex + 1 < intervalSegments.count else {
                    intervalStatus = .finished
                    intervalEnd = nil
                    intervalPaused = 0
                    WKInterfaceDevice.current().play(.success)
                    stopTickerIfIdle()
                    return
                }
                intervalIndex += 1
                let seconds = max(intervalSegments[intervalIndex].seconds, 1)
                end = end.addingTimeInterval(TimeInterval(seconds))
                intervalEnd = end
                intervalPaused = seconds
            }
            WKInterfaceDevice.current().play(.directionUp)
        }
        stopTickerIfIdle()
    }

    private func advanceInterval() {
        guard intervalSegments.indices.contains(intervalIndex) else { return }
        if intervalIndex + 1 < intervalSegments.count {
            intervalIndex += 1
            let seconds = max(intervalSegments[intervalIndex].seconds, 1)
            intervalEnd = Date().addingTimeInterval(TimeInterval(seconds))
            intervalPaused = seconds
            intervalStatus = .running
            WKInterfaceDevice.current().play(.directionUp)
            startTicker()
        } else {
            intervalStatus = .finished
            intervalEnd = nil
            intervalPaused = 0
            WKInterfaceDevice.current().play(.success)
            stopTickerIfIdle()
        }
    }

    private func startTicker() {
        guard ticker == nil else { return }
        ticker = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()
            .sink { [weak self] date in
                guard let self else { return }
                tickDate = date
                settleRuns()
            }
    }

    private func stopTickerIfIdle() {
        guard countdownPhase != .running, !stopwatchRunning, intervalStatus != .running else { return }
        ticker?.cancel()
        ticker = nil
    }

    private static func decode<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func persist<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
}
