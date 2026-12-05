import AppIntents
import SwiftUI
import WidgetKit

struct CountdownDesktopIntent: DesktopSelectionIntent {
    static var title: LocalizedStringResource = "Countdown"
    static var desktopKind: DesktopWidgetKind { .countdown }
    @Parameter(title: "Item") var item: CountdownDesktopEntity?
    var selectedCardID: String? { item?.id }
}

struct CountdownDesktopWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: DesktopWidgetKind.countdown.widgetKind,
                               intent: CountdownDesktopIntent.self,
                               provider: DesktopWidgetProvider<CountdownDesktopIntent>()) { entry in
            DesktopWidgetSurface(entry: entry) { CountdownDesktopContent(entry: entry) }
        }
        .configurationDisplayName("Countdown")
        .description("Choose a countdown for your Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct CountdownDesktopContent: View {
    let entry: DesktopWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.desktopWidgetInk) private var ink

    var body: some View {
        if let state = entry.state {
            GeometryReader { geometry in
                Group {
                    switch family {
                    case .systemMedium:
                        medium(state, width: geometry.size.width)
                    case .systemLarge:
                        large(state, height: geometry.size.height)
                    default:
                        small(state)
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
        guard let symbol = entry.card?.symbol, !symbol.isEmpty else { return "clock" }
        return symbol
    }

    private func title(_ state: DesktopWidgetState) -> String {
        state.title.isEmpty ? (entry.card?.title ?? entry.kind.displayTitle) : state.title
    }

    private func small(_ state: DesktopWidgetState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 7) {
                badge(size: 24, icon: 12)
                titleView(state, font: 14, lines: 2)
            }
            Spacer(minLength: 2)
            CountdownDesktopValue(value: state.value, unit: state.unit, size: 44, unitSize: 12)
            dateView(state, font: 11)
        }
    }

    private func medium(_ state: DesktopWidgetState, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .top, spacing: 8) {
                        badge(size: 26, icon: 13)
                        titleView(state, font: 16, lines: 2)
                    }
                    if !state.subtitle.isEmpty {
                        Text(state.subtitle)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(ink.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    dateView(state, font: 12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                CountdownDesktopValue(value: state.value, unit: state.unit, size: 54, unitSize: 14)
                    .frame(width: max(width * 0.42, 90), alignment: .leading)
            }
            if let progress = state.progress {
                CountdownDesktopProgress(value: progress, height: 4)
            }
        }
    }

    private func large(_ state: DesktopWidgetState, height: CGFloat) -> some View {
        let compact = height < 280
        let spacious = height >= 340
        let spacing: CGFloat = compact ? 6 : (spacious ? 10 : 8)
        let numberSize: CGFloat = compact ? 56 : (spacious ? 76 : 64)
        return VStack(alignment: .leading, spacing: spacing) {
            HStack(alignment: .top, spacing: 10) {
                badge(size: compact ? 26 : 32, icon: compact ? 13 : 16)
                titleView(state, font: compact ? 16 : (spacious ? 20 : 18), lines: 2)
            }
            if !state.subtitle.isEmpty && height >= 230 {
                Text(state.subtitle)
                    .font(.system(size: compact ? 12 : (spacious ? 14 : 13), weight: .medium))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(spacious ? 2 : 1)
            }
            Spacer(minLength: compact ? 2 : (spacious ? 6 : 4))
            CountdownDesktopValue(value: state.value, unit: state.unit, size: numberSize,
                                  unitSize: compact ? 14 : (spacious ? 18 : 16))
            if let progress = state.progress {
                CountdownDesktopProgress(value: progress, height: compact ? 4 : 5)
                    .padding(.vertical, compact ? 0 : 2)
            }
            dateView(state, font: compact ? 12 : (spacious ? 14 : 13), lines: spacious ? 2 : 1)
        }
    }

    private func badge(size: CGFloat, icon: CGFloat) -> some View {
        Image(systemName: symbol)
            .font(.system(size: icon, weight: .semibold))
            .foregroundStyle(ink.primary)
            .frame(width: size, height: size)
            .background(Circle().fill(ink.track))
            .accessibilityHidden(true)
    }

    private func titleView(_ state: DesktopWidgetState, font: CGFloat, lines: Int) -> some View {
        Text(title(state))
            .font(.system(size: font, weight: .semibold))
            .foregroundStyle(ink.primary)
            .lineLimit(lines)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func dateView(_ state: DesktopWidgetState, font: CGFloat, lines: Int = 1) -> some View {
        let text = state.dateText ?? ""
        if !text.isEmpty || state.isRepeating == true {
            HStack(spacing: 5) {
                Text(text)
                    .lineLimit(lines)
                    .minimumScaleFactor(0.8)
                if state.isRepeating == true {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: max(font - 2, 9), weight: .semibold))
                        .accessibilityLabel(Text("Repeats"))
                }
            }
            .font(.system(size: font, weight: .medium))
            .foregroundStyle(ink.secondary)
        }
    }
}

/// Short units stay beside the value; longer localized units get their own line.
private struct CountdownDesktopValue: View {
    let value: String
    let unit: String
    let size: CGFloat
    let unitSize: CGFloat
    @Environment(\.desktopWidgetInk) private var ink

    private var numberSize: CGFloat {
        let count = max(value.count, 1)
        switch count {
        case ...2: return size
        case 3: return size * 0.92
        case 4: return size * 0.80
        case 5: return size * 0.68
        default: return size * 0.56
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                number
                    .fixedSize(horizontal: true, vertical: false)
                if !unit.isEmpty {
                    unitText
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                number
                    .minimumScaleFactor(0.55)
                if !unit.isEmpty {
                    unitText
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var number: some View {
        Text(value.isEmpty ? "—" : value)
            .font(.system(size: numberSize, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(ink.primary)
            .lineLimit(1)
            .allowsTightening(true)
            .widgetAccentable()
    }

    private var unitText: some View {
        Text(unit)
            .font(.system(size: unitSize, weight: .semibold))
            .foregroundStyle(ink.secondary)
    }
}

private struct CountdownDesktopProgress: View {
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
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct CountdownDesktopEntity: AppEntity {
    var id: String
    var title: String
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Countdown"
    static var defaultQuery = CountdownDesktopQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct CountdownDesktopQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [CountdownDesktopEntity] {
        let all = values()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }
    func suggestedEntities() async throws -> [CountdownDesktopEntity] { values() }
    // No default: a new widget asks the user to choose instead of silently showing the first item.
    func defaultResult() async -> CountdownDesktopEntity? { nil }
    /// Reads only the small index file, never card projections, so the picker opens instantly.
    private func values() -> [CountdownDesktopEntity] {
        guard case .ready(let index) = DesktopWidgetStorage.shared.loadIndex() else { return [] }
        return index.entries.filter { $0.kind == .countdown }.map { CountdownDesktopEntity(id: $0.id, title: $0.title) }
    }
}

