import SwiftUI

// Timer data models. Ported from Android IntervalModels.kt / TimerShortcut.kt.

/// Wall-clock milliseconds; every timer instant is absolute so runs survive the app being in the background.
enum TimerClock {
    static func nowMs() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }
}

/// The three modes behind the timer tab's top control (Android TimerMode).
enum TimerMode: String, CaseIterable, Identifiable, Codable {
    case stopwatch, countdown, interval

    var id: String { rawValue }

    var title: String {
        switch self {
        case .stopwatch: String(localized: "Stopwatch")
        case .countdown: String(localized: "timer.mode.countdown", defaultValue: "Timer")
        case .interval: String(localized: "Interval")
        }
    }
}

// MARK: - Formatting

enum TimerFormat {
    /// 75 -> "1:15", 3725 -> "1:02:05".
    static func clock(_ totalSeconds: Int) -> String {
        let s = max(totalSeconds, 0)
        let h = s / 3600, m = (s / 60) % 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    /// "1:02:03" or "02:03".
    static func stopwatchMain(_ ms: Int64) -> String {
        let s = Int(ms / 1000)
        let h = s / 3600, m = (s / 60) % 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }

    /// ".45" — hundredths of a second.
    static func stopwatchFraction(_ ms: Int64) -> String {
        String(format: ".%02d", Int((ms % 1000) / 10))
    }

    /// 1500 -> "25 min", 3900 -> "1 hr 5 min", 45 -> "45 sec".
    static func words(_ totalSeconds: Int) -> String {
        let s = max(totalSeconds, 0)
        let h = s / 3600, m = (s / 60) % 60, sec = s % 60
        var parts: [String] = []
        if h > 0 { parts.append(String(localized: "\(h) hr")) }
        if m > 0 { parts.append(String(localized: "\(m) min")) }
        if sec > 0 && h == 0 { parts.append(String(localized: "\(sec) sec")) }
        if parts.isEmpty { parts.append(String(localized: "0 sec")) }
        return parts.joined(separator: " ")
    }
}

// MARK: - Interval models

/// What a stretch of the run is for.
enum IntervalKind: String, CaseIterable, Identifiable, Codable {
    case warmup, focus, rest, cooldown

    var id: String { rawValue }

    var title: String {
        switch self {
        case .warmup: String(localized: "Warm-up")
        case .focus: String(localized: "Work")
        case .rest: String(localized: "Rest")
        case .cooldown: String(localized: "Cool-down")
        }
    }

    var icon: String {
        switch self {
        case .warmup: "flame.fill"
        case .focus: "bolt.fill"
        case .rest: "moon.zzz.fill"
        case .cooldown: "leaf.fill"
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

enum IntervalLimits {
    static let maxLoopRounds = 99
    static let maxPhaseSeconds = 24 * 3600
}

struct IntervalStep: Identifiable, Codable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var kind: IntervalKind
    var seconds: Int
}

struct IntervalLoop: Identifiable, Codable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var rounds: Int = 4
    var skipLastRest: Bool = true
    var items: [IntervalStep] = []
}

/// One stage of an activity: Warm-up + (Work + Rest) × Rounds + Cool-down. Durations of 0 leave an item out.
/// Stages created by the editor use the editable step lists; nil lists represent the older fixed-field stage.
struct IntervalStage: Identifiable, Codable, Equatable, Hashable {
    var id: String = UUID().uuidString
    /// Optional label; blank shows "Stage N".
    var name: String = ""
    var warmupSeconds: Int = 5 * 60
    var focusSeconds: Int = 25 * 60
    var restSeconds: Int = 5 * 60
    var rounds: Int = 4
    var cooldownSeconds: Int = 5 * 60
    /// Drops the rest after this stage's final round.
    var skipLastRest: Bool = true
    var beforeLoop: [IntervalStep]? = nil
    var loopItems: [IntervalStep]? = nil
    var afterLoop: [IntervalStep]? = nil
    var loops: [IntervalLoop]? = nil

    /// Converts a fixed-field stage to editable step lists (Android withEditableSteps()).
    func withEditableSteps() -> IntervalStage {
        if loops != nil && beforeLoop != nil && afterLoop != nil { return self }
        var legacy = self
        if !(beforeLoop != nil && loopItems != nil && afterLoop != nil) {
            legacy.beforeLoop = [IntervalStep(id: "\(id):warmup", kind: .warmup, seconds: warmupSeconds)]
            legacy.loopItems = [
                IntervalStep(id: "\(id):focus", kind: .focus, seconds: focusSeconds),
                IntervalStep(id: "\(id):rest", kind: .rest, seconds: restSeconds),
            ]
            legacy.afterLoop = [IntervalStep(id: "\(id):cooldown", kind: .cooldown, seconds: cooldownSeconds)]
        }
        legacy.loops = [IntervalLoop(id: "\(id):loop", rounds: rounds, skipLastRest: skipLastRest, items: legacy.loopItems ?? [])]
        return legacy
    }

    /// Unrolls one stage's rounds and applies its "skip last rest".
    func segments(index: Int = 1, count: Int = 1) -> [IntervalSegment] {
        var out: [IntervalSegment] = []
        func add(_ step: IntervalStep, _ round: Int = 0, _ rounds: Int = 0) {
            if step.seconds > 0 {
                out.append(IntervalSegment(kind: step.kind, seconds: step.seconds, round: round, rounds: rounds,
                                           stage: index, stages: count, stageName: name))
            }
        }
        if let loops {
            (beforeLoop ?? []).forEach { add($0) }
            for loop in loops {
                let n = max(loop.rounds, 1)
                let active = loop.items.filter { $0.seconds > 0 }
                for round in 1...n {
                    for (i, step) in active.enumerated()
                    where !(loop.skipLastRest && round == n && i == active.count - 1 && step.kind == .rest) {
                        add(step, round, n)
                    }
                }
            }
            (afterLoop ?? []).forEach { add($0) }
            return out
        }
        if let beforeLoop, let loopItems, let afterLoop {
            beforeLoop.forEach { add($0) }
            let n = max(rounds, 1)
            let active = loopItems.filter { $0.seconds > 0 }
            for round in 1...n {
                for (i, step) in active.enumerated()
                where !(skipLastRest && round == n && i == active.count - 1 && step.kind == .rest) {
                    add(step, round, n)
                }
            }
            afterLoop.forEach { add($0) }
            return out
        }
        if warmupSeconds > 0 {
            out.append(IntervalSegment(kind: .warmup, seconds: warmupSeconds, stage: index, stages: count, stageName: name))
        }
        let n = max(rounds, 1)
        for r in 1...n {
            if focusSeconds > 0 {
                out.append(IntervalSegment(kind: .focus, seconds: focusSeconds, round: r, rounds: n, stage: index, stages: count, stageName: name))
            }
            let skip = r == n && skipLastRest
            if restSeconds > 0 && !skip {
                out.append(IntervalSegment(kind: .rest, seconds: restSeconds, round: r, rounds: n, stage: index, stages: count, stageName: name))
            }
        }
        if cooldownSeconds > 0 {
            out.append(IntervalSegment(kind: .cooldown, seconds: cooldownSeconds, stage: index, stages: count, stageName: name))
        }
        return out
    }

    var totalSeconds: Int { segments().reduce(0) { $0 + $1.seconds } }

    /// "5:00 + (25:00 + 5:00) × 4 + 5:00" — only the parts that are on.
    var formula: String {
        func clocks(_ items: [IntervalStep]) -> [String] { items.filter { $0.seconds > 0 }.map { TimerFormat.clock($0.seconds) } }
        if let loops {
            let bodies: [String] = loops.compactMap { loop in
                let body = clocks(loop.items).joined(separator: " + ")
                if body.isEmpty { return nil }
                return loop.rounds > 1 ? "(\(body)) × \(loop.rounds)" : body
            }
            return (clocks(beforeLoop ?? []) + bodies + clocks(afterLoop ?? [])).joined(separator: " + ")
        }
        if let beforeLoop, let loopItems, let afterLoop {
            let body = clocks(loopItems).joined(separator: " + ")
            let loop: [String] = body.isEmpty ? [] : [rounds > 1 ? "(\(body)) × \(rounds)" : body]
            return (clocks(beforeLoop) + loop + clocks(afterLoop)).joined(separator: " + ")
        }
        var parts: [String] = []
        if warmupSeconds > 0 { parts.append(TimerFormat.clock(warmupSeconds)) }
        var loop: [String] = []
        if focusSeconds > 0 { loop.append(TimerFormat.clock(focusSeconds)) }
        if restSeconds > 0 { loop.append(TimerFormat.clock(restSeconds)) }
        if !loop.isEmpty {
            let body = loop.joined(separator: " + ")
            if rounds <= 1 { parts.append(body) }
            else if loop.count == 1 { parts.append("\(body) × \(rounds)") }
            else { parts.append("(\(body)) × \(rounds)") }
        }
        if cooldownSeconds > 0 { parts.append(TimerFormat.clock(cooldownSeconds)) }
        return parts.joined(separator: " + ")
    }

    /// A stage added after the first: no warm-up or cool-down, since the activity already has them.
    static func followUp() -> IntervalStage {
        IntervalStage(warmupSeconds: 0, cooldownSeconds: 0).withEditableSteps()
    }
}

/// A saved activity: several stages played one after another.
struct IntervalSequence: Identifiable, Codable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var title: String
    var description: String = ""
    var icon: String = "timer"
    /// ARGB badge colour; nil keeps the automatic blue.
    var color: UInt32? = nil
    var imagePath: String? = nil
    var stages: [IntervalStage] = [IntervalStage()]
    /// Moves straight into the next phase; when off, each phase waits for a tap.
    var autoAdvance: Bool = true
    /// Swiped right to pin: pinned activities sit at the top of the list with a pin after the title.
    var pinned: Bool = false

    /// Every stage unrolled and joined. This is exactly what the runner plays.
    func timeline() -> [IntervalSegment] {
        stages.enumerated().flatMap { i, s in s.segments(index: i + 1, count: stages.count) }
    }

    var totalSeconds: Int { timeline().reduce(0) { $0 + $1.seconds } }

    /// Rounds across all stages, for the "x rounds" summary.
    var loopRounds: Int {
        stages.reduce(0) { acc, stage in
            acc + (stage.loops.map { $0.reduce(0) { $0 + max($1.rounds, 1) } } ?? max(stage.rounds, 1))
        }
    }

    var badgeColor: Color { color.map { Color(argb: $0) } ?? Color(argb: 0xFF007AFF) }

    /// "1 stage · 4 rounds".
    var summary: String {
        let n = stages.count, r = loopRounds
        let s = n == 1 ? String(localized: "1 stage") : String(localized: "\(n) stages")
        let rr = r == 1 ? String(localized: "1 round") : String(localized: "\(r) rounds")
        return s + " · " + rr
    }

    /// Plain-text description for sharing.
    var shareText: String {
        let lines = stages.enumerated().map { i, st in
            let name = st.name.isEmpty ? String(localized: "Stage \(i + 1)") : st.name
            return "\(name) · \(TimerFormat.clock(st.totalSeconds))  (\(st.formula))"
        }.joined(separator: "\n")
        return "\(title) · \(TimerFormat.clock(totalSeconds))\n\(summary)\n\(lines)"
    }

    /// Starting point for "New Activity": one stage with 5 min warm-up, four 25/5 rounds and 5 min cool-down.
    static func makeDefault() -> IntervalSequence {
        IntervalSequence(title: "", stages: [IntervalStage().withEditableSteps()])
    }
}

// Android uses short wire keys for stage durations; retain support for earlier iOS files too.
extension IntervalStage {
    private enum CodingKeys: String, CodingKey {
        case id, name, warmup, focus, rest, rounds, cooldown, skipLastRest
        case warmupSeconds, focusSeconds, restSeconds, cooldownSeconds
        case beforeLoop, loopItems, afterLoop, loops
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        warmupSeconds = try c.decodeIfPresent(Int.self, forKey: .warmup) ?? c.decodeIfPresent(Int.self, forKey: .warmupSeconds) ?? 300
        focusSeconds = try c.decodeIfPresent(Int.self, forKey: .focus) ?? c.decodeIfPresent(Int.self, forKey: .focusSeconds) ?? 1500
        restSeconds = try c.decodeIfPresent(Int.self, forKey: .rest) ?? c.decodeIfPresent(Int.self, forKey: .restSeconds) ?? 300
        rounds = try c.decodeIfPresent(Int.self, forKey: .rounds) ?? 4
        cooldownSeconds = try c.decodeIfPresent(Int.self, forKey: .cooldown) ?? c.decodeIfPresent(Int.self, forKey: .cooldownSeconds) ?? 300
        skipLastRest = try c.decodeIfPresent(Bool.self, forKey: .skipLastRest) ?? true
        beforeLoop = try c.decodeIfPresent([IntervalStep].self, forKey: .beforeLoop)
        loopItems = try c.decodeIfPresent([IntervalStep].self, forKey: .loopItems)
        afterLoop = try c.decodeIfPresent([IntervalStep].self, forKey: .afterLoop)
        loops = try c.decodeIfPresent([IntervalLoop].self, forKey: .loops)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name)
        try c.encode(warmupSeconds, forKey: .warmup); try c.encode(focusSeconds, forKey: .focus)
        try c.encode(restSeconds, forKey: .rest); try c.encode(rounds, forKey: .rounds)
        try c.encode(cooldownSeconds, forKey: .cooldown); try c.encode(skipLastRest, forKey: .skipLastRest)
        try c.encodeIfPresent(beforeLoop, forKey: .beforeLoop); try c.encodeIfPresent(loopItems, forKey: .loopItems)
        try c.encodeIfPresent(afterLoop, forKey: .afterLoop); try c.encodeIfPresent(loops, forKey: .loops)
    }
}

extension IntervalSequence {
    /// Pinned activities first, each group keeping its own order.
    static func pinnedFirst(_ list: [IntervalSequence]) -> [IntervalSequence] {
        list.filter(\.pinned) + list.filter { !$0.pinned }
    }

    private enum CodingKeys: String, CodingKey { case id, title, description, icon, color, imagePath, stages, autoAdvance, pinned }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "timer"
        color = try c.decodeIfPresent(Int64.self, forKey: .color).map { UInt32(truncatingIfNeeded: $0) }
        imagePath = try c.decodeIfPresent(String.self, forKey: .imagePath)
        stages = try c.decodeIfPresent([IntervalStage].self, forKey: .stages) ?? []
        autoAdvance = try c.decodeIfPresent(Bool.self, forKey: .autoAdvance) ?? true
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(title, forKey: .title)
        try c.encode(description, forKey: .description); try c.encode(icon, forKey: .icon)
        try c.encodeIfPresent(color.map { Int32(bitPattern: $0) }, forKey: .color)
        try c.encodeIfPresent(imagePath, forKey: .imagePath)
        try c.encode(stages, forKey: .stages); try c.encode(autoAdvance, forKey: .autoAdvance)
        try c.encode(pinned, forKey: .pinned)
    }
}

/// One concrete stretch of the run after the rounds are unrolled. round/rounds are 0 for warm-up and cool-down.
struct IntervalSegment: Codable, Equatable, Hashable {
    var kind: IntervalKind
    var seconds: Int
    var round: Int = 0
    var rounds: Int = 0
    var stage: Int = 1
    var stages: Int = 1
    var stageName: String = ""
}

extension Array where Element == IntervalSegment {
    var totalSeconds: Int { reduce(0) { $0 + $1.seconds } }
}

// MARK: - Interval run state

enum IntervalRunStatus: String, Codable { case idle, running, paused, waiting, finished }

/// Plays one sequence (Android IntervalRunState). Time is absolute (an end instant per segment), so a run stays
/// correct while the app is away, and `tick` fast-forwards through any segments that elapsed in the meantime.
struct IntervalRunState: Codable, Equatable {
    private(set) var sequence: IntervalSequence? = nil
    private(set) var segments: [IntervalSegment] = []
    private(set) var index: Int = 0
    private(set) var status: IntervalRunStatus = .idle
    private(set) var remainingMs: Int64 = 0
    private(set) var endAt: Int64 = 0

    var active: Bool { status != .idle }
    var current: IntervalSegment? { segments.indices.contains(index) ? segments[index] : nil }
    var next: IntervalSegment? { segments.indices.contains(index + 1) ? segments[index + 1] : nil }
    var autoAdvance: Bool { sequence?.autoAdvance != false }
    var totalMs: Int64 { Int64(segments.totalSeconds) * 1000 }

    /// Milliseconds played so far across the whole sequence.
    var elapsedMs: Int64 {
        let done = Int64(segments.prefix(index).reduce(0) { $0 + $1.seconds }) * 1000
        guard let cur = current else { return totalMs }
        let curMs = Int64(cur.seconds) * 1000
        switch status {
        case .finished: return totalMs
        case .waiting: return done + curMs
        default: return done + min(max(curMs - remainingMs, 0), curMs)
        }
    }

    @discardableResult
    mutating func start(_ seq: IntervalSequence, now: Int64 = TimerClock.nowMs()) -> Bool {
        let segs = seq.timeline()
        if segs.isEmpty { return false }
        sequence = seq
        segments = segs
        begin(0, now)
        return true
    }

    private mutating func begin(_ i: Int, _ now: Int64) {
        index = i
        remainingMs = Int64(segments[i].seconds) * 1000
        endAt = now + remainingMs
        status = .running
    }

    mutating func pause(now: Int64 = TimerClock.nowMs()) {
        guard status == .running else { return }
        remainingMs = max(endAt - now, 0)
        status = .paused
    }

    mutating func resume(now: Int64 = TimerClock.nowMs()) {
        switch status {
        case .paused: endAt = now + remainingMs; status = .running
        case .waiting: advance(now)
        default: break
        }
    }

    /// Jumps to the next phase (or finishes after the last one).
    mutating func skip(now: Int64 = TimerClock.nowMs()) {
        guard active, status != .finished else { return }
        advance(now)
    }

    /// Back to the start of the current phase, or to the previous one when it has barely begun.
    mutating func previous(now: Int64 = TimerClock.nowMs()) {
        guard active, let cur = current else { return }
        let played = Int64(cur.seconds) * 1000 - remainingMs
        let target: Int
        if status == .finished { target = segments.count - 1 }
        else if played < 3000 && index > 0 { target = index - 1 }
        else { target = index }
        let wasPaused = status == .paused
        begin(target, now)
        if wasPaused { pause(now: now) }
    }

    mutating func stop() {
        status = .idle
        sequence = nil
        segments = []
        index = 0
        remainingMs = 0
    }

    private mutating func advance(_ now: Int64) {
        if index >= segments.count - 1 {
            status = .finished
            remainingMs = 0
        } else {
            begin(index + 1, now)
        }
    }

    /// Returns true when the visible phase changed or the run ended (callers buzz on it).
    mutating func tick(now: Int64 = TimerClock.nowMs()) -> Bool {
        guard status == .running else { return false }
        var changed = false
        var left = endAt - now
        while left <= 0 {
            changed = true
            if index >= segments.count - 1 {
                status = .finished
                remainingMs = 0
                return true
            }
            if !autoAdvance {
                status = .waiting
                remainingMs = 0
                return true
            }
            // Carry the overshoot into the next phase so the run never drifts.
            index += 1
            endAt += Int64(segments[index].seconds) * 1000
            left = endAt - now
        }
        remainingMs = left
        return changed
    }

    mutating func applyWatchSync(
        status: IntervalRunStatus,
        segments: [IntervalSegment],
        index: Int,
        remainingMs: Int64,
        endAt: Int64
    ) {
        self.status = status
        if !segments.isEmpty { self.segments = segments }
        self.index = max(0, min(index, max(self.segments.count - 1, 0)))
        self.remainingMs = max(0, remainingMs)
        self.endAt = endAt
    }
}

// MARK: - Stopwatch

/// Count-up timer with laps. Elapsed time is computed from absolute instants so it never drifts.
struct StopwatchState: Codable, Equatable {
    private(set) var running = false
    private(set) var elapsedMs: Int64 = 0
    private(set) var baseMs: Int64 = 0
    private(set) var startedAt: Int64 = 0
    /// Cumulative elapsed time at each lap press, oldest first.
    private(set) var laps: [Int64] = []

    mutating func toggle(now: Int64 = TimerClock.nowMs()) {
        if running {
            baseMs += now - startedAt
            elapsedMs = baseMs
            running = false
        } else {
            startedAt = now
            running = true
        }
    }

    mutating func reset() {
        running = false
        baseMs = 0
        elapsedMs = 0
        laps = []
    }

    mutating func tick(now: Int64 = TimerClock.nowMs()) {
        if running { elapsedMs = baseMs + (now - startedAt) }
    }

    mutating func applyWatchSync(running: Bool, baseMs: Int64, startedAt: Int64, laps: [Int64], now: Int64 = TimerClock.nowMs()) {
        self.running = running
        self.baseMs = max(0, baseMs)
        self.startedAt = startedAt
        self.laps = laps
        self.elapsedMs = running ? max(0, self.baseMs + (now - startedAt)) : self.baseMs
    }

    mutating func lap(now: Int64 = TimerClock.nowMs()) {
        tick(now: now)
        laps.append(elapsedMs)
    }

    /// Split durations for recorded laps, newest first.
    var lapSplits: [Int64] {
        var out: [Int64] = []
        var prev: Int64 = 0
        for t in laps { out.append(t - prev); prev = t }
        return out.reversed()
    }
}

// MARK: - Timer presets (Android TimerShortcut)

struct TimerPreset: Identifiable, Codable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var title: String = ""
    var seconds: Int = 25 * 60
    var icon: String = "timer"
    var startsImmediately: Bool = true
    /// Opens the live countdown without navigation chrome, matching Android's shortcut behaviour.
    /// Optional so existing saved shortcuts decode as `false` rather than changing their behaviour.
    var autoFullscreen: Bool? = nil
    var keepScreenOn: Bool = false
    var paletteId: String? = nil
    var dialStyleId: String? = nil
    var glowAnimated: Bool? = nil
    var links: [TimerLink] = []
    var theme: TimerShortcutTheme = .system

    func displayTitle(_ fallback: String) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        return links.first?.titleSnapshot ?? fallback
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, seconds, icon, startsImmediately, autoFullscreen, keepScreenOn
        case paletteId, dialStyleId, palette, dialStyle, glowAnimated, links, theme
    }

    init() {}

    init(id: String = UUID().uuidString, title: String = "", seconds: Int = 25 * 60, icon: String = "timer",
         startsImmediately: Bool = true, autoFullscreen: Bool? = nil, keepScreenOn: Bool = false,
         paletteId: String? = nil, dialStyleId: String? = nil, glowAnimated: Bool? = nil,
         links: [TimerLink] = [], theme: TimerShortcutTheme = .system) {
        self.id = id; self.title = title; self.seconds = seconds; self.icon = icon
        self.startsImmediately = startsImmediately; self.autoFullscreen = autoFullscreen
        self.keepScreenOn = keepScreenOn; self.paletteId = paletteId; self.dialStyleId = dialStyleId
        self.glowAnimated = glowAnimated; self.links = links; self.theme = theme
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        seconds = (try? c.decode(Int.self, forKey: .seconds)) ?? 25 * 60
        icon = (try? c.decode(String.self, forKey: .icon)) ?? "timer"
        startsImmediately = (try? c.decode(Bool.self, forKey: .startsImmediately)) ?? true
        autoFullscreen = try? c.decodeIfPresent(Bool.self, forKey: .autoFullscreen)
        keepScreenOn = (try? c.decode(Bool.self, forKey: .keepScreenOn)) ?? false
        paletteId = (try? c.decodeIfPresent(String.self, forKey: .palette))
            ?? (try? c.decodeIfPresent(String.self, forKey: .paletteId))
        dialStyleId = (try? c.decodeIfPresent(String.self, forKey: .dialStyle))
            ?? (try? c.decodeIfPresent(String.self, forKey: .dialStyleId))
        glowAnimated = try? c.decodeIfPresent(Bool.self, forKey: .glowAnimated)
        links = (try? c.decode([TimerLink].self, forKey: .links)) ?? []
        theme = TimerShortcutTheme(rawValue: ((try? c.decode(String.self, forKey: .theme)) ?? "system").lowercased()) ?? .system
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(title, forKey: .title)
        try c.encode(seconds, forKey: .seconds); try c.encode(icon, forKey: .icon)
        try c.encode(startsImmediately, forKey: .startsImmediately)
        try c.encodeIfPresent(autoFullscreen, forKey: .autoFullscreen)
        try c.encode(keepScreenOn, forKey: .keepScreenOn)
        try c.encodeIfPresent(paletteId, forKey: .palette)
        try c.encodeIfPresent(dialStyleId, forKey: .dialStyle)
        try c.encodeIfPresent(glowAnimated, forKey: .glowAnimated)
        try c.encode(links, forKey: .links); try c.encode(theme.rawValue.capitalized, forKey: .theme)
    }

    static let icons: [String] = [
        "timer", "cup.and.saucer.fill", "fork.knife", "frying.pan.fill", "book.fill", "dumbbell.fill",
        "figure.run", "bed.double.fill", "brain.head.profile", "laptopcomputer", "leaf.fill", "drop.fill",
        "music.note", "gamecontroller.fill", "pills.fill", "shower.fill",
    ]
}
