import AppIntents
import SwiftUI
import WidgetKit

enum CountdownDesktopLayout: String, AppEnum {
    case standard, centered

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Layout"
    static var caseDisplayRepresentations: [CountdownDesktopLayout: DisplayRepresentation] = [
        .standard: "Standard",
        .centered: "Centered"
    ]
}

struct CountdownDesktopIntent: DesktopSelectionIntent {
    static var title: LocalizedStringResource = "Countdown"
    static var desktopKind: DesktopWidgetKind { .countdown }
    @Parameter(title: "Item") var item: CountdownDesktopEntity?
    @Parameter(title: "Layout", default: .standard) var layout: CountdownDesktopLayout
    @Parameter(title: "Show Photo", default: true) var showPhoto: Bool
    @Parameter(title: "Show Title", default: true) var showTitle: Bool
    @Parameter(title: "Show Title Icon", default: false) var showTitleIcon: Bool
    var selectedCardID: String? { item?.id }
    var showsCover: Bool { showPhoto }
    var showsTitle: Bool { showTitle }
    var showsTitleIcon: Bool { showTitleIcon }
    var usesCenteredLayout: Bool { layout == .centered }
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
                    if entry.usesCenteredLayout {
                        centered(state, height: geometry.size.height)
                    } else {
                        switch family {
                        case .systemMedium:
                            medium(state, width: geometry.size.width)
                        case .systemLarge:
                            large(state, height: geometry.size.height)
                        default:
                            small(state)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: entry.usesCenteredLayout ? .top : .topLeading)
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
            VStack(alignment: .leading, spacing: 3) {
                header(state, badgeSize: 24, iconSize: 12, font: 14, spacing: 7)
                dateView(state, font: 11)
            }
            Spacer(minLength: 2)
            CountdownDesktopValue(value: state.value, unit: state.unit, size: 44, unitSize: 12)
        }
    }

    private func medium(_ state: DesktopWidgetState, width: CGFloat) -> some View {
        HStack(alignment: .bottom, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                VStack(alignment: .leading, spacing: 4) {
                    header(state, badgeSize: 26, iconSize: 13, font: 16, spacing: 8)
                    dateView(state, font: 12)
                }
                if !state.subtitle.isEmpty {
                    Text(state.subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(ink.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            CountdownDesktopValue(value: state.value, unit: state.unit, size: 54, unitSize: 14,
                                  alignment: .trailing)
                .frame(width: max(width * 0.42, 90), alignment: .bottomTrailing)
        }
    }

    private func large(_ state: DesktopWidgetState, height: CGFloat) -> some View {
        let compact = height < 280
        let spacious = height >= 340
        let spacing: CGFloat = compact ? 6 : (spacious ? 10 : 8)
        let numberSize: CGFloat = compact ? 56 : (spacious ? 76 : 64)
        return VStack(alignment: .leading, spacing: spacing) {
            VStack(alignment: .leading, spacing: compact ? 3 : 4) {
                header(state, badgeSize: compact ? 26 : 32, iconSize: compact ? 13 : 16,
                       font: compact ? 16 : (spacious ? 20 : 18), spacing: 10)
                dateView(state, font: compact ? 12 : (spacious ? 14 : 13), lines: spacious ? 2 : 1)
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
        }
    }

    private func centered(_ state: DesktopWidgetState, height: CGFloat) -> some View {
        let isMedium = family == .systemMedium
        let isLarge = family == .systemLarge
        let compact = isLarge && height < 280
        let spacious = isLarge && height >= 340
        let badgeSize: CGFloat = isLarge ? (compact ? 26 : 32) : (isMedium ? 26 : 24)
        let iconSize: CGFloat = isLarge ? (compact ? 13 : 16) : (isMedium ? 13 : 12)
        let titleFont: CGFloat = isLarge ? (compact ? 16 : (spacious ? 20 : 18)) : (isMedium ? 16 : 14)
        let titleSpacing: CGFloat = isLarge ? 10 : (isMedium ? 8 : 7)
        let dateFont: CGFloat = isLarge ? (compact ? 12 : (spacious ? 14 : 13)) : (isMedium ? 12 : 11)
        let numberSize: CGFloat = isLarge ? (compact ? 56 : (spacious ? 76 : 64)) : (isMedium ? 54 : 44)
        let unitSize: CGFloat = isLarge ? (compact ? 14 : (spacious ? 18 : 16)) : (isMedium ? 14 : 12)

        return VStack(alignment: .center, spacing: isLarge ? (compact ? 6 : 8) : 6) {
            VStack(alignment: .center, spacing: 3) {
                header(state, badgeSize: badgeSize, iconSize: iconSize, font: titleFont,
                       spacing: titleSpacing, centered: true)
                dateView(state, font: dateFont, lines: spacious ? 2 : 1, centered: true)
                if !state.subtitle.isEmpty && (!isLarge || height >= 230) && family != .systemSmall {
                    Text(state.subtitle)
                        .font(.system(size: dateFont, weight: .medium))
                        .foregroundStyle(ink.secondary)
                        .lineLimit(spacious ? 2 : 1)
                        .multilineTextAlignment(.center)
                }
            }
            Spacer(minLength: 2)
            CountdownDesktopValue(value: state.value, unit: state.unit, size: numberSize,
                                  unitSize: unitSize, alignment: .center, boldUnit: true)
            Spacer(minLength: 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func header(_ state: DesktopWidgetState, badgeSize: CGFloat, iconSize: CGFloat,
                        font: CGFloat, spacing: CGFloat, centered: Bool = false) -> some View {
        if entry.showsTitleIcon || entry.showsTitle {
            HStack(alignment: centered ? .center : .top, spacing: spacing) {
                badge(size: badgeSize, icon: iconSize)
                titleView(state, font: font, lines: 2, centered: centered)
            }
            .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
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
    private func titleView(_ state: DesktopWidgetState, font: CGFloat, lines: Int, centered: Bool = false) -> some View {
        if entry.showsTitle {
            Text(title(state))
                .font(.system(size: font, weight: .semibold))
                .foregroundStyle(ink.primary)
                .lineLimit(lines)
                .truncationMode(.tail)
                .multilineTextAlignment(centered ? .center : .leading)
                .frame(maxWidth: centered ? nil : .infinity, alignment: centered ? .center : .leading)
        }
    }

    @ViewBuilder
    private func dateView(_ state: DesktopWidgetState, font: CGFloat, lines: Int = 1, centered: Bool = false) -> some View {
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
            .multilineTextAlignment(centered ? .center : .leading)
        }
    }
}

/// Short units stay beside the value; longer localized units get their own line.
private struct CountdownDesktopValue: View {
    let value: String
    let unit: String
    let size: CGFloat
    let unitSize: CGFloat
    var alignment: HorizontalAlignment = .leading
    var boldUnit: Bool = false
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
            VStack(alignment: alignment, spacing: 2) {
                number
                    .minimumScaleFactor(0.55)
                if !unit.isEmpty {
                    unitText
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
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
            .font(.system(size: unitSize, weight: boldUnit ? .bold : .semibold))
            .foregroundStyle(ink.secondary)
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

