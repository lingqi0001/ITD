import SwiftUI
import UIKit

// Timer shortcut and interval (activity) widgets for the home grid. Port of Android HomeWidgetTimer.kt:
// same layouts per footprint, white content on the pastel list-card gradient (HomeWidgetSurface), and a live
// reading while the shortcut / activity is the one running.
//
// TimerStore republishes its remaining time on every frame while something runs, so the public views only
// take a small snapshot of the run (absolute end instants, no per-frame values) and hand it to an Equatable
// body; that body ticks itself once a second with a TimelineView, and only while running.

// MARK: - Shared bits

/// Milliseconds since 1970 for a timeline date (TimerStore keeps instants in this unit).
private func timerWidgetMs(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

/// Start of a one-second schedule whose ticks land just after the instants where a countdown ending at `endAt`
/// changes its displayed second.
private func timerWidgetTickStart(endAt: Int64, now: Int64) -> Date {
    let phase = ((now - endAt) % 1000 + 1000) % 1000
    return Date(timeIntervalSince1970: Double(now - phase) / 1000 + 0.03)
}

/// Seconds left, rounded up, like the timer page.
private func timerWidgetSeconds(_ ms: Int64) -> Int { Int((max(ms, 0) + 999) / 1000) }

/// One line of adaptive card text.
private struct TimerWidgetText: View {
    let text: String
    let size: CGFloat
    var sub: Bool = false
    var weight: Font.Weight = .semibold
    @Environment(\.homeCardInk) private var ink

    init(_ text: String, _ size: CGFloat, sub: Bool = false, weight: Font.Weight = .semibold) {
        self.text = text
        self.size = size
        self.sub = sub
        self.weight = weight
    }

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: weight))
            .foregroundStyle(sub ? ink.sub : ink.primary)
            .lineLimit(1)
    }
}

/// A clock reading ("25:00"): bold tabular digits, or pixel digits on the pixel skin.
private struct TimerWidgetClock: View {
    let text: String
    let size: CGFloat
    let cell: CGFloat
    @Environment(\.isPixel) private var isPixel
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        if isPixel {
            PixelDigits(text, color: ink.primary, cell: cell)
        } else {
            Text(text)
                .font(.system(size: size, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(ink.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }
}

/// Ring with an arc for `progress` (0...1) over a faint track.
private struct TimerWidgetRing: View {
    let progress: Double
    let stroke: CGFloat
    @Environment(\.isPixel) private var isPixel
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        ZStack {
            Circle().stroke(ink.track, lineWidth: stroke)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(ink.primary, style: StrokeStyle(lineWidth: stroke, lineCap: isPixel ? .butt : .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(stroke / 2)
    }
}

/// Thin horizontal progress bar.
private struct TimerWidgetBar: View {
    let progress: Double
    var height: CGFloat = 4
    @Environment(\.isPixel) private var isPixel
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        let p = min(max(progress, 0), 1)
        let r = isPixel ? 0 : height / 2
        Canvas { ctx, size in
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: r), with: .color(ink.track))
            if p > 0 {
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: size.width * p, height: size.height), cornerRadius: r), with: .color(ink.primary))
            }
        }
        .frame(height: height)
    }
}

// MARK: - Timer shortcut

/// The running countdown, when it was started from this shortcut. Only absolute instants, so it stays equal
/// between store frames.
private struct TimerShortcutWidgetLive: Equatable {
    var paused: Bool
    /// End instant while running.
    var endAtMs: Int64
    /// Remaining time while paused.
    var remainingMs: Int64
    var totalSeconds: Int
}

/// Timer shortcut widget: icon, title, duration; live remaining time and a ring while it is the running timer.
struct TimerShortcutHomeWidget: View {
    let preset: TimerPreset
    let size: HomeCardSize
    @EnvironmentObject private var timerStore: TimerStore

    var body: some View {
        let running = timerStore.phase == .running
        let isLive = timerStore.activePreset?.id == preset.id && (running || timerStore.phase == .paused)
        let live: TimerShortcutWidgetLive? = isLive
            ? TimerShortcutWidgetLive(
                paused: !running,
                endAtMs: running ? timerStore.endAtMs : 0,
                remainingMs: running ? 0 : timerStore.remainingMs,
                totalSeconds: max(timerStore.configuredSeconds, 1)
            )
            : nil
        // The shortcut's own skin, else the timer tab's chosen one (TimerPresetPreview does the same).
        let palette = TimerPalettes.palette(id: preset.paletteId ?? timerStore.paletteId)
        TimerShortcutWidgetBody(
            preset: preset,
            size: size,
            argb: TimerPalettes.argb(of: palette.navTint),
            live: live
        )
        .equatable()
    }
}

@MainActor
private struct TimerShortcutWidgetBody: View, Equatable {
    let preset: TimerPreset
    let size: HomeCardSize
    let argb: UInt32
    let live: TimerShortcutWidgetLive?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.preset == rhs.preset && lhs.size == rhs.size && lhs.argb == rhs.argb && lhs.live == rhs.live
    }

    var body: some View {
        HomeWidgetSurface(argb: argb) {
            if let live, !live.paused {
                TimelineView(.periodic(from: timerWidgetTickStart(endAt: live.endAtMs, now: TimerClock.nowMs()), by: 1)) { context in
                    content(now: timerWidgetMs(context.date))
                }
            } else {
                content(now: TimerClock.nowMs())
            }
        }
    }

    @ViewBuilder
    private func content(now: Int64) -> some View {
        let title = preset.displayTitle(String(localized: "Timer"))
        let leftSec: Int = {
            guard let live else { return preset.seconds }
            return timerWidgetSeconds(live.paused ? live.remainingMs : live.endAtMs - now)
        }()
        let clock = TimerFormat.clock(leftSec)
        let progress = live.map { Double(leftSec) / Double(max($0.totalSeconds, 1)) } ?? 1
        let status: String? = live.map { $0.paused ? String(localized: "Paused") : String(localized: "Running") }

        let active = (size.w >= 2 && size.h >= 2) ? 0 : (size.w >= 2 ? 1 : 2)
        HomeWidgetSlotLayout(active: active) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: preset.icon).font(.system(size: 16, weight: .semibold))
                    TimerWidgetText(title, 15)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ZStack {
                    TimerWidgetRing(progress: progress, stroke: 7)
                    VStack(spacing: 0) {
                        TimerWidgetClock(text: clock, size: clock.count > 5 ? 17 : 24, cell: 2)
                        if let status { TimerWidgetText(status, 11, sub: true, weight: .medium) }
                    }
                    .padding(.horizontal, 12)
                }
                .frame(width: 104, height: 104)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 8)
            }
            .padding(14)
            .homeWidgetSlot(active == 0)

            HStack(spacing: 10) {
                ZStack {
                    if live != nil { TimerWidgetRing(progress: progress, stroke: 4) }
                    Image(systemName: preset.icon).font(.system(size: 20, weight: .semibold))
                }
                .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 0) {
                    TimerWidgetText(title, 14)
                    TimerWidgetClock(text: clock, size: clock.count > 5 ? 18 : 22, cell: 2)
                        .padding(.top, 2)
                    if let status { TimerWidgetText(status, 11, sub: true, weight: .medium) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .frame(maxHeight: .infinity)
            .homeWidgetSlot(active == 1)

            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    if live != nil { TimerWidgetRing(progress: progress, stroke: 2.5) }
                    Image(systemName: preset.icon).font(.system(size: live != nil ? 11 : 16, weight: .semibold))
                }
                .frame(width: 24, height: 24)
                Spacer(minLength: 0)
                TimerWidgetText(title, 11, sub: true, weight: .medium)
                TimerWidgetClock(text: clock, size: clock.count > 5 ? 14 : 18, cell: 1.5)
            }
            .padding(10)
            .homeWidgetSlot(active == 2)
        }
    }
}

// MARK: - Interval

/// The interval run, when it plays this activity. Running phases carry their end instant instead of the
/// per-frame remaining time.
private struct IntervalWidgetLive: Equatable {
    var status: IntervalRunStatus
    var segments: [IntervalSegment]
    var index: Int
    /// End of the current phase while running.
    var endAt: Int64
    /// Remaining time of the current phase while paused.
    var remainingMs: Int64
}

/// Interval timer widget: title, total and stage / round summary; live phase, countdown and progress while
/// this activity runs.
struct IntervalHomeWidget: View {
    let sequence: IntervalSequence
    let size: HomeCardSize
    /// Not `@EnvironmentObject`: TimerStore publishes every frame while any timer runs, which re-rendered this
    /// card (and froze the home page). Only changes of this activity's run state reach the view.
    @Environment(\.timerStoreRef) private var timerStore
    @State private var live: IntervalWidgetLive?

    var body: some View {
        IntervalWidgetBody(sequence: sequence, size: size, live: live)
            .equatable()
            .task(id: TaskKey(store: timerStore.map(ObjectIdentifier.init), sequenceId: sequence.id)) {
                guard let timerStore else { live = nil; return }
                for await run in timerStore.intervalUpdates.values {
                    let next = Self.live(run, sequenceId: sequence.id)
                    if next != live { live = next }
                }
            }
    }

    private struct TaskKey: Equatable {
        let store: ObjectIdentifier?
        let sequenceId: String
    }

    private static func live(_ run: IntervalRunState, sequenceId: String) -> IntervalWidgetLive? {
        guard run.active && run.sequence?.id == sequenceId else { return nil }
        return IntervalWidgetLive(
            status: run.status,
            segments: run.segments,
            index: run.index,
            endAt: run.status == .running ? run.endAt : 0,
            remainingMs: run.status == .running ? 0 : run.remainingMs
        )
    }
}

@MainActor
private struct IntervalWidgetBody: View, Equatable {
    let sequence: IntervalSequence
    let size: HomeCardSize
    let live: IntervalWidgetLive?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.sequence == rhs.sequence && lhs.size == rhs.size && lhs.live == rhs.live
    }

    var body: some View {
        // Photo backdrops are for the wider cards; a 1×1 stays on the plain colour (Android).
        let compact = size.w == 1 && size.h == 1
        let cover = compact ? nil : CountdownCoverStore.image(for: sequence.imagePath, maxPixel: 500)
        HomeWidgetSurface(argb: sequence.color ?? 0xFF007AFF, cover: cover) {
            IntervalWidgetSurfaceContent(sequence: sequence, size: size, live: live)
        }
    }
}

private struct IntervalWidgetSurfaceContent: View {
    let sequence: IntervalSequence
    let size: HomeCardSize
    let live: IntervalWidgetLive?
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        if let live, live.status == .running {
            TimelineView(.periodic(from: timerWidgetTickStart(endAt: live.endAt, now: TimerClock.nowMs()), by: 1)) { context in
                liveContent(live, now: timerWidgetMs(context.date))
            }
        } else if let live {
            liveContent(live, now: TimerClock.nowMs())
        } else {
            idleContent
        }
    }

    private var title: String { sequence.title.isEmpty ? String(localized: "Untitled") : sequence.title }

    /// Idle strip colours: work solid, rest faint, warm-up / cool-down in between.
    private func idleStripColor(_ kind: IntervalKind) -> Color {
        switch kind {
        case .focus: ink.primary.opacity(0.95)
        case .rest: ink.primary.opacity(ink.isLight ? 0.25 : 0.45)
        case .warmup, .cooldown: ink.primary.opacity(ink.isLight ? 0.55 : 0.70)
        }
    }

    // MARK: Idle

    @ViewBuilder
    private var idleContent: some View {
        let segments = sequence.timeline()
        let total = TimerFormat.clock(segments.totalSeconds)
        let summary = sequence.summary
        let active = (size.w >= 2 && size.h >= 2) ? 0 : (size.w >= 4 ? 1 : (size.w >= 2 ? 2 : 3))
        HomeWidgetSlotLayout(active: active) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: sequence.icon).font(.system(size: 16, weight: .semibold))
                    TimerWidgetText(title, 15)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 0)
                TimerWidgetClock(text: total, size: total.count > 5 ? 28 : 34, cell: 3)
                TimerWidgetText(summary, 12, sub: true, weight: .medium)
                    .padding(.top, 2)
                IntervalTimelineBar(segments: segments, height: 6, colorOf: idleStripColor)
                    .padding(.top, 10)
            }
            .padding(14)
            .homeWidgetSlot(active == 0)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: sequence.icon).font(.system(size: 20, weight: .semibold))
                    VStack(alignment: .leading, spacing: 0) {
                        TimerWidgetText(title, 15)
                        TimerWidgetText(summary, 12, sub: true, weight: .medium)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    TimerWidgetClock(text: total, size: 24, cell: 2)
                        .padding(.leading, 8)
                }
                .frame(maxHeight: .infinity)
                IntervalTimelineBar(segments: segments, height: 6, colorOf: idleStripColor)
                    .padding(.top, 6)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .homeWidgetSlot(active == 1)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: sequence.icon).font(.system(size: 14, weight: .semibold))
                    TimerWidgetText(title, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 0)
                TimerWidgetClock(text: total, size: total.count > 5 ? 18 : 22, cell: 2)
                TimerWidgetText(summary, 11, sub: true, weight: .medium)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .homeWidgetSlot(active == 2)

            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: sequence.icon).font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 0)
                TimerWidgetText(title, 11, sub: true, weight: .medium)
                TimerWidgetClock(text: total, size: total.count > 5 ? 14 : 18, cell: 1.5)
            }
            .padding(10)
            .homeWidgetSlot(active == 3)
        }
    }

    // MARK: Live

    @ViewBuilder
    private func liveContent(_ live: IntervalWidgetLive, now: Int64) -> some View {
        let segments = live.segments
        let seg: IntervalSegment? = segments.indices.contains(live.index) ? segments[live.index] : nil
        let status = live.status
        let finished = status == .finished
        let totalMs = Int64(segments.totalSeconds) * 1000
        let leftMs: Int64 = status == .running ? max(live.endAt - now, 0) : live.remainingMs
        let leftSec = timerWidgetSeconds(leftMs)
        let segMs = Int64(max(seg?.seconds ?? 1, 1)) * 1000
        let doneMs = Int64(segments.prefix(live.index).reduce(0) { $0 + $1.seconds }) * 1000
        let elapsedMs: Int64 = {
            switch status {
            case .finished: return totalMs
            case .waiting: return doneMs + segMs
            default: return doneMs + min(max(segMs - leftMs, 0), segMs)
            }
        }()
        let phaseProgress: Double = (finished || status == .waiting)
            ? 1
            : 1 - Double(leftSec) / Double(max(seg?.seconds ?? 1, 1))
        let overall = finished ? 1 : Double(elapsedMs) / Double(max(totalMs, 1))
        let phaseName: String = {
            if finished { return String(localized: "Complete") }
            guard let seg else { return title }
            let kind = seg.kind.title
            guard seg.stages > 1 else { return kind }
            let stage = seg.stageName.isEmpty ? String(localized: "Stage \(seg.stage)") : seg.stageName
            return stage + " · " + kind
        }()
        let round: String? = seg.flatMap { s in
            s.rounds > 0 && !finished ? String(localized: "Round \(s.round)/\(s.rounds)") : nil
        }
        let note: String? = {
            switch status {
            case .paused: return String(localized: "Paused")
            case .waiting: return String(localized: "Waiting")
            default: return nil
            }
        }()
        let clock: String = {
            switch status {
            case .finished: return TimerFormat.clock(Int(totalMs / 1000))
            case .waiting: return TimerFormat.clock(0)
            default: return TimerFormat.clock(leftSec)
            }
        }()
        let sub = [round, note].compactMap { $0 }.joined(separator: " · ")
        let kindIcon = finished ? sequence.icon : (seg?.kind.icon ?? sequence.icon)
        let played: Int64 = finished ? totalMs : elapsedMs

        let active = (size.w >= 2 && size.h >= 2) ? 0 : (size.w >= 4 ? 1 : (size.w >= 2 ? 2 : 3))
        HomeWidgetSlotLayout(active: active) {
            VStack(alignment: .leading, spacing: 0) {
                TimerWidgetText(title, 13, sub: true, weight: .medium)
                HStack(spacing: 6) {
                    Image(systemName: kindIcon).font(.system(size: 14, weight: .semibold))
                    TimerWidgetText(phaseName, 15)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 2)
                Spacer(minLength: 0)
                TimerWidgetClock(text: clock, size: clock.count > 5 ? 28 : 36, cell: 3)
                if !sub.isEmpty { TimerWidgetText(sub, 12, sub: true, weight: .medium) }
                TimerWidgetBar(progress: overall)
                    .padding(.top, 8)
                IntervalTimelineBar(segments: segments, height: 5, playedMs: played, colorOf: { _ in ink.primary })
                    .padding(.top, 6)
            }
            .padding(14)
            .homeWidgetSlot(active == 0)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: kindIcon).font(.system(size: 20, weight: .semibold))
                    VStack(alignment: .leading, spacing: 0) {
                        TimerWidgetText(phaseName, 15)
                        TimerWidgetText([title, sub].filter { !$0.isEmpty }.joined(separator: " · "), 12,
                                        sub: true, weight: .medium)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    TimerWidgetClock(text: clock, size: 24, cell: 2)
                        .padding(.leading, 8)
                }
                .frame(maxHeight: .infinity)
                IntervalTimelineBar(segments: segments, height: 6, playedMs: played, colorOf: { _ in ink.primary })
                    .padding(.top, 6)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .homeWidgetSlot(active == 1)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: kindIcon).font(.system(size: 13, weight: .semibold))
                    TimerWidgetText(phaseName, 13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !sub.isEmpty {
                        TimerWidgetText(sub, 11, sub: true, weight: .medium)
                            .padding(.leading, 4)
                    }
                }
                Spacer(minLength: 0)
                TimerWidgetClock(text: clock, size: clock.count > 5 ? 18 : 22, cell: 2)
                TimerWidgetBar(progress: overall, height: 3)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .homeWidgetSlot(active == 2)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Image(systemName: kindIcon).font(.system(size: 13, weight: .semibold))
                    TimerWidgetText(phaseName, 11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 0)
                TimerWidgetClock(text: clock, size: clock.count > 5 ? 14 : 18, cell: 1.5)
                TimerWidgetBar(progress: phaseProgress, height: 3)
                    .padding(.top, 4)
            }
            .padding(10)
            .homeWidgetSlot(active == 3)
        }
    }
}
