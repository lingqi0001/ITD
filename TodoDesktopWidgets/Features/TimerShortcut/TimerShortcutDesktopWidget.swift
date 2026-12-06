import AppIntents
import SwiftUI
import WidgetKit

struct TimerShortcutDesktopIntent: DesktopSelectionIntent {
    static var title: LocalizedStringResource = "Timer Shortcut"
    static var desktopKind: DesktopWidgetKind { .timerShortcut }
    @Parameter(title: "Item") var item: TimerShortcutDesktopEntity?
    @Parameter(title: "Show Title", default: true) var showTitle: Bool
    @Parameter(title: "Show Title Icon", default: false) var showTitleIcon: Bool
    var selectedCardID: String? { item?.id }
    var showsTitle: Bool { showTitle }
    var showsTitleIcon: Bool { showTitleIcon }
}

struct TimerShortcutDesktopWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: DesktopWidgetKind.timerShortcut.widgetKind,
                               intent: TimerShortcutDesktopIntent.self,
                               provider: DesktopWidgetProvider<TimerShortcutDesktopIntent>()) { entry in
            DesktopWidgetSurface(entry: entry) { TimerShortcutDesktopContent(entry: entry) }
        }
        .configurationDisplayName("Timer Shortcut")
        .description("A saved timer and its current status.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct TimerShortcutDesktopContent: View {
    let entry: DesktopWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.desktopWidgetInk) private var ink

    var body: some View {
        if let state = entry.state {
            let timer = TimerShortcutDesktopModel(state: state, now: entry.date)
            GeometryReader { geometry in
                Group {
                    switch family {
                    case .systemMedium:
                        medium(state, timer, width: geometry.size.width)
                    case .systemLarge:
                        large(state, timer, height: geometry.size.height)
                    default:
                        small(state, timer)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .accessibilityElement(children: .combine)
        } else {
            DesktopWidgetEmptyState(entry: entry)
        }
    }

    private var symbol: String {
        guard let symbol = entry.card?.symbol, !symbol.isEmpty else { return "timer" }
        return symbol
    }

    private func title(_ state: DesktopWidgetState) -> String {
        state.title.isEmpty ? (entry.card?.title ?? entry.kind.displayTitle) : state.title
    }

    private func small(_ state: DesktopWidgetState, _ timer: TimerShortcutDesktopModel) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            header(state, badgeSize: 24, iconSize: 12, font: 14, spacing: 7)
            Spacer(minLength: 2)
            statusView(timer, font: 11)
            TimerShortcutDesktopClock(timer: timer, size: 38)
            TimerShortcutDesktopProgress(timer: timer, height: 4)
        }
    }

    private func medium(_ state: DesktopWidgetState, _ timer: TimerShortcutDesktopModel, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    header(state, badgeSize: 26, iconSize: 13, font: 16, spacing: 8)
                    Spacer(minLength: 0)
                    statusView(timer, font: 12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                TimerShortcutDesktopClock(timer: timer, size: 48)
                    .frame(width: max(width * 0.46, 100), alignment: .leading)
            }
            TimerShortcutDesktopProgress(timer: timer, height: 4)
        }
    }

    private func large(_ state: DesktopWidgetState, _ timer: TimerShortcutDesktopModel, height: CGFloat) -> some View {
        let compact = height < 280
        let spacious = height >= 340
        let spacing: CGFloat = compact ? 6 : (spacious ? 10 : 8)
        let numberSize: CGFloat = compact ? 60 : (spacious ? 84 : 72)
        return VStack(alignment: .leading, spacing: spacing) {
            header(state, badgeSize: compact ? 26 : 32, iconSize: compact ? 13 : 16,
                   font: compact ? 16 : (spacious ? 20 : 18), spacing: 10)
            Spacer(minLength: compact ? 2 : (spacious ? 6 : 4))
            statusView(timer, font: compact ? 12 : (spacious ? 14 : 13))
            TimerShortcutDesktopClock(timer: timer, size: numberSize)
            TimerShortcutDesktopProgress(timer: timer, height: compact ? 4 : 5)
                .padding(.vertical, compact ? 0 : 2)
            footer(timer, font: compact ? 12 : (spacious ? 14 : 13))
        }
    }

    @ViewBuilder
    private func header(_ state: DesktopWidgetState, badgeSize: CGFloat, iconSize: CGFloat,
                        font: CGFloat, spacing: CGFloat) -> some View {
        if entry.showsTitleIcon || entry.showsTitle {
            HStack(alignment: .top, spacing: spacing) {
                badge(size: badgeSize, icon: iconSize)
                titleView(state, font: font, lines: 2)
            }
        }
    }

    /// Total duration on the left; when the run ends (running) or how much has passed (paused) on the right.
    @ViewBuilder
    private func footer(_ timer: TimerShortcutDesktopModel, font: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if let total = timer.totalSeconds, total > 0 {
                footerItem("Duration", font: font) {
                    Text(TimerShortcutDesktopModel.clock(total)).monospacedDigit()
                }
            }
            Spacer(minLength: 0)
            if let interval = timer.liveInterval {
                footerItem("Ends at", font: font, alignment: .trailing) {
                    Text(interval.upperBound, style: .time)
                }
            } else if timer.phase == .paused, let elapsed = timer.elapsedSeconds {
                footerItem("Elapsed", font: font, alignment: .trailing) {
                    Text(TimerShortcutDesktopModel.clock(elapsed)).monospacedDigit()
                }
            }
        }
    }

    private func footerItem<Value: View>(_ label: LocalizedStringKey, font: CGFloat,
                                         alignment: HorizontalAlignment = .leading,
                                         @ViewBuilder value: () -> Value) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(label)
                .font(.system(size: max(font - 2, 10), weight: .medium))
                .foregroundStyle(ink.dim)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            value()
                .font(.system(size: font, weight: .semibold))
                .foregroundStyle(ink.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    @ViewBuilder
    private func badge(size: CGFloat, icon: CGFloat) -> some View {
        if entry.showsTitleIcon {
            Image(systemName: symbol)
                .font(.system(size: icon, weight: .semibold))
                .foregroundStyle(ink.primary)
                .frame(width: size, height: size)
                .background(Circle().fill(ink.track))
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func titleView(_ state: DesktopWidgetState, font: CGFloat, lines: Int) -> some View {
        if entry.showsTitle {
            Text(title(state))
                .font(.system(size: font, weight: .semibold))
                .foregroundStyle(ink.primary)
                .lineLimit(lines)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// An idle timer shows no status line; only running, paused and done are labelled.
    @ViewBuilder
    private func statusView(_ timer: TimerShortcutDesktopModel, font: CGFloat) -> some View {
        if let label = timer.phase.label {
            HStack(spacing: 4) {
                if let icon = timer.phase.icon {
                    Image(systemName: icon)
                        .font(.system(size: max(font - 2, 9), weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .font(.system(size: font, weight: .medium))
            .foregroundStyle(ink.secondary)
        }
    }
}

/// Reads the app's projected timer state; never runs its own timer engine.
private struct TimerShortcutDesktopModel {
    enum Phase {
        case setup, running, paused, done

        var label: LocalizedStringKey? {
            switch self {
            case .setup: nil
            case .running: "Running"
            case .paused: "Paused"
            case .done: "Done"
            }
        }

        var icon: String? {
            switch self {
            case .setup, .running: nil
            case .paused: "pause.fill"
            case .done: "checkmark"
            }
        }
    }

    let phase: Phase
    let value: String
    let totalSeconds: Double?
    let remainingSeconds: Double?
    /// Present only while running with a valid future end; drives the live clock and bar.
    let liveInterval: ClosedRange<Date>?
    private let fallbackProgress: Double?

    init(state: DesktopWidgetState, now: Date) {
        switch state.status {
        case "timer.running": phase = .running
        case "timer.paused": phase = .paused
        case "timer.done": phase = .done
        default: phase = .setup
        }
        value = state.value
        totalSeconds = state.totalSeconds
        remainingSeconds = state.remainingSeconds
        fallbackProgress = state.progress
        if phase == .running, let start = state.start, let end = state.end, start < end, end > now {
            liveInterval = start...end
        } else {
            liveInterval = nil
        }
    }

    /// Elapsed fraction 0…1 for the static bar, derived from seconds so it is direction-safe.
    var elapsedFraction: Double {
        switch phase {
        case .setup: return 0
        case .done: return 1
        case .running, .paused:
            if let total = totalSeconds, total > 0, let remaining = remainingSeconds {
                return clamp(1 - remaining / total)
            }
            return clamp(fallbackProgress ?? 0)
        }
    }

    var elapsedSeconds: Double? {
        guard let total = totalSeconds, total > 0, let remaining = remainingSeconds else { return nil }
        return max(total - remaining, 0)
    }

    /// Approximate character count of the displayed clock, used to step the font down for h:mm:ss.
    var clockLength: Int {
        if let interval = liveInterval {
            return interval.upperBound.timeIntervalSince(interval.lowerBound) >= 3600 ? 7 : 5
        }
        return max(value.count, 4)
    }

    static func clock(_ seconds: Double) -> String {
        let s = seconds.isFinite ? max(Int(seconds.rounded(.up)), 0) : 0
        let h = s / 3600, m = (s / 60) % 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    private func clamp(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0 }
}

private struct TimerShortcutDesktopClock: View {
    let timer: TimerShortcutDesktopModel
    let size: CGFloat
    @Environment(\.desktopWidgetInk) private var ink

    private var fontSize: CGFloat {
        switch timer.clockLength {
        case ...5: return size
        case 6...7: return size * 0.76
        default: return size * 0.64
        }
    }

    var body: some View {
        clock
            .font(.system(size: fontSize, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(ink.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .allowsTightening(true)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetAccentable()
    }

    @ViewBuilder
    private var clock: some View {
        if let interval = timer.liveInterval {
            Text(timerInterval: interval, countsDown: true)
        } else {
            Text(timer.value.isEmpty ? "—" : timer.value)
        }
    }
}

private struct TimerShortcutDesktopProgress: View {
    let timer: TimerShortcutDesktopModel
    let height: CGFloat
    @Environment(\.desktopWidgetInk) private var ink

    var body: some View {
        Group {
            if let interval = timer.liveInterval {
                // System-driven bar: keeps advancing between timeline entries.
                ProgressView(timerInterval: interval, countsDown: false,
                             label: { EmptyView() }, currentValueLabel: { EmptyView() })
                    .progressViewStyle(.linear)
                    .labelsHidden()
                    .tint(ink.primary)
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .clipShape(Capsule())
            } else {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ink.track)
                        Capsule().fill(ink.primary)
                            .frame(width: geometry.size.width * timer.elapsedFraction)
                    }
                }
                .frame(height: height)
            }
        }
        .widgetAccentable()
        .accessibilityHidden(true)
    }
}

struct TimerShortcutDesktopEntity: AppEntity {
    var id: String
    var title: String
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Timer Shortcut"
    static var defaultQuery = TimerShortcutDesktopQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct TimerShortcutDesktopQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [TimerShortcutDesktopEntity] {
        let all = values()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }
    func suggestedEntities() async throws -> [TimerShortcutDesktopEntity] { values() }
    // No default: a new widget asks the user to choose instead of silently showing the first item.
    func defaultResult() async -> TimerShortcutDesktopEntity? { nil }
    /// Reads only the small index file, never card projections, so the picker opens instantly.
    private func values() -> [TimerShortcutDesktopEntity] {
        guard case .ready(let index) = DesktopWidgetStorage.shared.loadIndex() else { return [] }
        return index.entries.filter { $0.kind == .timerShortcut }.map { TimerShortcutDesktopEntity(id: $0.id, title: $0.title) }
    }
}

