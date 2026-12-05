import AppIntents
import SwiftUI
import WidgetKit

struct IntervalDesktopIntent: DesktopSelectionIntent {
    static var title: LocalizedStringResource = "Interval Timer"
    static var desktopKind: DesktopWidgetKind { .interval }
    @Parameter(title: "Item") var item: IntervalDesktopEntity?
    var selectedCardID: String? { item?.id }
}

struct IntervalDesktopWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: DesktopWidgetKind.interval.widgetKind,
                               intent: IntervalDesktopIntent.self,
                               provider: DesktopWidgetProvider<IntervalDesktopIntent>()) { entry in
            DesktopWidgetSurface(entry: entry) { IntervalDesktopContent(entry: entry) }
        }
        .configurationDisplayName("Interval Timer")
        .description("A saved interval activity and its current phase.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// Mirrors the in-app interval card: current phase, its remaining time and the whole sequence as a
/// proportional segment strip. All phrases and phase decisions come from the app's projection.
struct IntervalDesktopContent: View {
    let entry: DesktopWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.desktopWidgetInk) private var ink

    var body: some View {
        if let state = entry.state {
            GeometryReader { geometry in
                Group {
                    switch family {
                    case .systemMedium:
                        medium(state, size: geometry.size)
                    case .systemLarge:
                        large(state, size: geometry.size)
                    default:
                        small(state, size: geometry.size)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .accessibilityElement(children: .combine)
        } else {
            DesktopWidgetEmptyState(entry: entry)
        }
    }

    // MARK: Derived values

    private func phase(_ state: DesktopWidgetState) -> IntervalDesktopPhase { IntervalDesktopPhase(state.status) }

    private var activityTitle: String {
        guard let title = entry.card?.title, !title.isEmpty else { return entry.kind.displayTitle }
        return title
    }

    private var activitySymbol: String {
        guard let symbol = entry.card?.symbol, !symbol.isEmpty else { return entry.kind.symbol }
        return symbol
    }

    private func currentIndex(_ state: DesktopWidgetState) -> Int? {
        guard phase(state).isActive, let index = state.currentRowIndex, state.rows.indices.contains(index) else { return nil }
        return index
    }

    private func currentRow(_ state: DesktopWidgetState) -> DesktopWidgetRow? {
        guard phase(state) != .finished, let index = currentIndex(state) else { return nil }
        return state.rows[index]
    }

    /// Idle shows the activity itself; an active run shows the current phase.
    private func phaseTitle(_ state: DesktopWidgetState) -> String {
        if phase(state) == .idle { return activityTitle }
        return state.title.isEmpty ? activityTitle : state.title
    }

    private func phaseSymbol(_ state: DesktopWidgetState) -> String {
        guard let row = currentRow(state), !row.symbol.isEmpty else { return activitySymbol }
        return row.symbol
    }

    private func phaseColor(_ state: DesktopWidgetState) -> Color {
        guard let row = currentRow(state) else { return ink.primary }
        return Color(desktopARGB: row.argb)
    }

    /// Round / pause note while active, sequence summary otherwise.
    private func detail(_ state: DesktopWidgetState) -> String {
        switch phase(state) {
        case .idle, .finished:
            return state.subtitle
        case .running, .paused, .waiting:
            var parts: [String] = []
            if let row = currentRow(state), let round = row.round, let rounds = row.rounds, rounds > 0 {
                parts.append(String(localized: "Round \(round)/\(rounds)"))
            }
            if phase(state) == .paused { parts.append(String(localized: "Paused")) }
            if phase(state) == .waiting { parts.append(String(localized: "Waiting")) }
            return parts.joined(separator: " · ")
        }
    }

    /// A running phase counts down live; the range is never built from an inverted pair.
    private func liveRange(_ state: DesktopWidgetState) -> ClosedRange<Date>? {
        guard phase(state) == .running, let start = state.start, let end = state.end, start < end else { return nil }
        return start...end
    }

    /// Correct whenever the phase is not running. A finished run shows the whole sequence length.
    private func staticClock(_ state: DesktopWidgetState) -> String {
        if phase(state) == .finished, let total = state.totalSeconds, total > 0 { return IntervalDesktopClock.text(total) }
        return state.value.isEmpty ? "—" : state.value
    }

    private func clockLength(_ state: DesktopWidgetState) -> Int {
        if let range = liveRange(state) {
            return range.upperBound.timeIntervalSince(range.lowerBound) >= 3600 ? 7 : 5
        }
        return staticClock(state).count
    }

    // MARK: Families

    private func small(_ state: DesktopWidgetState, size: CGSize) -> some View {
        let roomy = size.height >= 124
        let active = phase(state).isActive
        return VStack(alignment: .leading, spacing: 0) {
            if active && roomy {
                activityLine(font: 11)
                    .padding(.bottom, 3)
            }
            phaseLine(state, font: active ? 14 : 15, icon: active ? 13 : 14, lines: active ? 1 : 2)
            Spacer(minLength: 4)
            clock(state, size: 36)
            detailText(state, font: 11)
                .padding(.top, 1)
            if active && phase(state) != .finished && roomy {
                phaseBar(state)
                    .padding(.top, 6)
            }
            strip(state, height: 5)
                .padding(.top, 6)
        }
    }

    private func medium(_ state: DesktopWidgetState, size: CGSize) -> some View {
        let active = phase(state).isActive
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    if active {
                        activityLine(font: 12)
                            .padding(.bottom, 3)
                    }
                    phaseLine(state, font: 15, icon: 14, lines: active ? 1 : 2)
                    detailText(state, font: 12)
                        .padding(.top, 2)
                    Spacer(minLength: 4)
                    clock(state, size: 40)
                    if active && phase(state) != .finished {
                        phaseBar(state)
                            .padding(.top, 5)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                segmentList(state, font: 12, rowHeight: 22, showsDetails: false)
                    .frame(width: max(size.width * 0.42, 100))
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            strip(state, height: 6)
        }
    }

    private func large(_ state: DesktopWidgetState, size: CGSize) -> some View {
        let compact = size.height < 290
        let active = phase(state).isActive
        return VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            HStack(alignment: .center, spacing: 10) {
                badge(size: compact ? 26 : 32, icon: compact ? 13 : 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(activityTitle)
                        .font(.system(size: compact ? 16 : 18, weight: .semibold))
                        .foregroundStyle(ink.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if !state.subtitle.isEmpty {
                        Text(state.subtitle)
                            .font(.system(size: compact ? 11 : 12, weight: .medium))
                            .foregroundStyle(ink.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if active {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    phaseLine(state, font: compact ? 15 : 17, icon: compact ? 14 : 16, lines: 1)
                        .layoutPriority(1)
                    let note = detail(state)
                    if !note.isEmpty {
                        Text(note)
                            .font(.system(size: compact ? 12 : 13, weight: .medium))
                            .foregroundStyle(ink.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
                .padding(.top, compact ? 0 : 2)
            }
            clock(state, size: compact ? 50 : 60)
            if active && phase(state) != .finished {
                phaseBar(state)
            }
            strip(state, height: compact ? 7 : 8)
                .padding(.top, compact ? 0 : 2)
            segmentList(state, font: compact ? 13 : 14, rowHeight: compact ? 22 : 26, showsDetails: true)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, compact ? 0 : 2)
        }
    }

    // MARK: Pieces

    private func badge(size: CGFloat, icon: CGFloat) -> some View {
        Image(systemName: activitySymbol)
            .font(.system(size: icon, weight: .semibold))
            .foregroundStyle(ink.primary)
            .frame(width: size, height: size)
            .background(Circle().fill(ink.track))
            .accessibilityHidden(true)
    }

    private func activityLine(font: CGFloat) -> some View {
        HStack(spacing: 4) {
            Image(systemName: activitySymbol)
                .font(.system(size: font - 1, weight: .semibold))
                .accessibilityHidden(true)
            Text(activityTitle)
                .font(.system(size: font, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(ink.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func phaseLine(_ state: DesktopWidgetState, font: CGFloat, icon: CGFloat, lines: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: phaseSymbol(state))
                .font(.system(size: icon, weight: .semibold))
                .foregroundStyle(phaseColor(state))
                .widgetAccentable()
                .accessibilityHidden(true)
            Text(phaseTitle(state))
                .font(.system(size: font, weight: .semibold))
                .foregroundStyle(ink.primary)
                .lineLimit(lines)
                .minimumScaleFactor(0.8)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func detailText(_ state: DesktopWidgetState, font: CGFloat) -> some View {
        let text = detail(state)
        if !text.isEmpty {
            Text(text)
                .font(.system(size: font, weight: .medium))
                .foregroundStyle(ink.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    @ViewBuilder
    private func clock(_ state: DesktopWidgetState, size: CGFloat) -> some View {
        let fontSize = clockLength(state) > 5 ? size * 0.78 : size
        Group {
            if let range = liveRange(state) {
                Text(timerInterval: range, countsDown: true)
            } else {
                Text(staticClock(state))
            }
        }
        .font(.system(size: fontSize, weight: .bold))
        .monospacedDigit()
        .foregroundStyle(ink.primary)
        .multilineTextAlignment(.leading)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .allowsTightening(true)
        .widgetAccentable()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func phaseBar(_ state: DesktopWidgetState) -> some View {
        if let range = liveRange(state) {
            ProgressView(timerInterval: range, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.linear)
            .tint(ink.primary)
            .labelsHidden()
            .clipShape(Capsule())
            .widgetAccentable()
            .accessibilityHidden(true)
        } else {
            IntervalDesktopBar(value: state.phaseProgress ?? 0, height: 4)
        }
    }

    private func strip(_ state: DesktopWidgetState, height: CGFloat) -> some View {
        IntervalDesktopStrip(rows: state.rows, current: currentIndex(state), phase: phase(state), height: height)
    }

    /// Current segment and the ones after it while active; the whole sequence when idle or finished.
    private func segmentList(_ state: DesktopWidgetState, font: CGFloat, rowHeight: CGFloat, showsDetails: Bool) -> some View {
        let rows = state.rows
        let current = currentIndex(state)
        let start = phase(state) == .finished ? 0 : (current ?? 0)
        let available = max(rows.count - start, 0)
        let footerHeight: CGFloat = showsDetails ? 16 : 0
        let limit = DesktopWidgetLayout(family: family).rowLimit
        return GeometryReader { geometry in
            let fit = max(Int(geometry.size.height / rowHeight), 0)
            let first = min(available, limit, fit)
            let shown: Int = {
                guard showsDetails, available > first else { return first }
                return min(available, limit, max(Int(max(geometry.size.height - footerHeight, 0) / rowHeight), 0))
            }()
            let remaining = max(available - shown, 0)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<shown, id: \.self) { offset in
                    let index = start + offset
                    IntervalDesktopSegmentRow(row: rows[index],
                                              isCurrent: index == current && phase(state) != .finished,
                                              isPast: phase(state) == .finished,
                                              font: font, showsDetails: showsDetails)
                        .frame(height: rowHeight)
                }
                if showsDetails && remaining > 0 {
                    Text("\(remaining) more")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(height: footerHeight, alignment: .bottomLeading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private enum IntervalDesktopPhase {
    case idle, running, paused, waiting, finished

    init(_ status: String) {
        switch status {
        case "interval.running": self = .running
        case "interval.paused": self = .paused
        case "interval.waiting": self = .waiting
        case "interval.finished": self = .finished
        default: self = .idle
        }
    }

    var isActive: Bool { self != .idle }
}

private enum IntervalDesktopClock {
    /// Same shape as the app's TimerFormat.clock: "m:ss" or "h:mm:ss".
    static func text(_ seconds: Double) -> String {
        let s = seconds.isFinite ? max(Int(seconds.rounded(.up)), 0) : 0
        let h = s / 3600, m = (s / 60) % 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

/// Proportional segments colored by kind: past dimmed, current full height and opacity.
private struct IntervalDesktopStrip: View {
    let rows: [DesktopWidgetRow]
    let current: Int?
    let phase: IntervalDesktopPhase
    let height: CGFloat

    private var weights: [Double] {
        rows.map { row in
            guard let seconds = row.durationSeconds, seconds.isFinite, seconds > 0 else { return 0 }
            return seconds
        }
    }

    private func opacity(_ index: Int) -> Double {
        guard let current, phase != .idle, phase != .finished else { return 0.9 }
        if index < current { return 0.35 }
        return index == current ? 1 : 0.7
    }

    private func barHeight(_ index: Int) -> CGFloat {
        guard let current, phase != .idle, phase != .finished else { return height }
        return index == current ? height : max(height * 0.6, 2)
    }

    var body: some View {
        GeometryReader { geometry in
            let count = rows.count
            let gap: CGFloat = count <= 24 ? 2 : (count <= 60 ? 1 : 0)
            let usable = max(geometry.size.width - gap * CGFloat(max(count - 1, 0)), 0)
            let values = weights
            let total = values.reduce(0, +)
            HStack(alignment: .center, spacing: gap) {
                ForEach(0..<count, id: \.self) { index in
                    let share = total > 0 ? values[index] / total : 1 / Double(max(count, 1))
                    let width = usable * CGFloat(share)
                    let segmentHeight = barHeight(index)
                    RoundedRectangle(cornerRadius: max(min(segmentHeight, width) / 2, 0), style: .continuous)
                        .fill(Color(desktopARGB: rows[index].argb))
                        .opacity(opacity(index))
                        .frame(width: width, height: segmentHeight)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
        }
        .frame(height: height)
        .widgetAccentable()
        .accessibilityHidden(true)
    }
}

private struct IntervalDesktopSegmentRow: View {
    let row: DesktopWidgetRow
    let isCurrent: Bool
    let isPast: Bool
    let font: CGFloat
    let showsDetails: Bool
    @Environment(\.desktopWidgetInk) private var ink

    private var stageName: String? {
        guard (row.stages ?? 1) > 1, !row.subtitle.isEmpty else { return nil }
        return row.subtitle
    }

    var body: some View {
        HStack(spacing: 6) {
            Capsule()
                .fill(Color(desktopARGB: row.argb))
                .opacity(isPast ? 0.45 : 1)
                .frame(width: isCurrent ? 4 : 3, height: isCurrent ? font + 4 : font - 1)
                .widgetAccentable()
                .accessibilityHidden(true)
            if showsDetails && !row.symbol.isEmpty {
                Image(systemName: row.symbol)
                    .font(.system(size: font - 2, weight: .semibold))
                    .foregroundStyle(isCurrent ? ink.primary : ink.secondary)
                    .frame(width: font + 2)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 4) {
                Text(row.title)
                    .font(.system(size: font, weight: isCurrent ? .semibold : .medium))
                    .foregroundStyle(isCurrent ? ink.primary : ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .layoutPriority(1)
                if let stageName {
                    Text(stageName)
                        .font(.system(size: font - 2, weight: .medium))
                        .foregroundStyle(ink.dim)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsDetails, let round = row.round, let rounds = row.rounds, rounds > 1 {
                Text(verbatim: "\(round)/\(rounds)")
                    .font(.system(size: font - 2, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(ink.dim)
                    .lineLimit(1)
                    .fixedSize()
            }
            Text(row.value)
                .font(.system(size: font, weight: isCurrent ? .semibold : .medium))
                .monospacedDigit()
                .foregroundStyle(isCurrent ? ink.primary : ink.secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}

private struct IntervalDesktopBar: View {
    let value: Double
    let height: CGFloat
    @Environment(\.desktopWidgetInk) private var ink

    private var progress: Double { value.isFinite ? min(max(value, 0), 1) : 0 }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(ink.track)
                Capsule().fill(ink.primary)
                    .frame(width: geometry.size.width * progress)
                    .widgetAccentable()
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct IntervalDesktopEntity: AppEntity {
    var id: String
    var title: String
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Interval Timer"
    static var defaultQuery = IntervalDesktopQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct IntervalDesktopQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [IntervalDesktopEntity] {
        let all = values()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }
    func suggestedEntities() async throws -> [IntervalDesktopEntity] { values() }
    // No default: a new widget asks the user to choose instead of silently showing the first item.
    func defaultResult() async -> IntervalDesktopEntity? { nil }
    /// Reads only the small index file, never card projections, so the picker opens instantly.
    private func values() -> [IntervalDesktopEntity] {
        guard case .ready(let index) = DesktopWidgetStorage.shared.loadIndex() else { return [] }
        return index.entries.filter { $0.kind == .interval }.map { IntervalDesktopEntity(id: $0.id, title: $0.title) }
    }
}

