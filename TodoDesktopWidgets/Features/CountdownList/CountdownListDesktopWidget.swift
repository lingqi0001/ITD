import AppIntents
import SwiftUI
import WidgetKit

struct CountdownListDesktopIntent: DesktopSelectionIntent {
    static var title: LocalizedStringResource = "Countdowns"
    static var desktopKind: DesktopWidgetKind { .countdownList }
    @Parameter(title: "Show Title", default: true) var showTitle: Bool
    @Parameter(title: "Show Title Icon", default: false) var showTitleIcon: Bool
    @Parameter(title: "Show Item Icons", default: true) var showItemIcons: Bool
    var selectedCardID: String? { nil }
    var showsTitle: Bool { showTitle }
    var showsTitleIcon: Bool { showTitleIcon }
    var showsItemIcons: Bool { showItemIcons }
}

struct CountdownListDesktopWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: DesktopWidgetKind.countdownList.widgetKind,
                               intent: CountdownListDesktopIntent.self,
                               provider: DesktopWidgetProvider<CountdownListDesktopIntent>()) { entry in
            DesktopWidgetSurface(entry: entry) { CountdownListDesktopContent(entry: entry) }
        }
        .configurationDisplayName("Countdowns")
        .description("Your upcoming countdowns, pinned first.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct CountdownListDesktopContent: View {
    let entry: DesktopWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.desktopWidgetInk) private var ink
    @ScaledMetric(relativeTo: .subheadline) private var textScale: CGFloat = 1

    var body: some View {
        GeometryReader { geometry in
            let metrics = CountdownListDesktopMetrics(family: family, height: geometry.size.height,
                                                      scale: min(max(textScale, 1), 1.55))
            let rows = entry.state?.rows ?? []
            let count = max(Int(entry.state?.value ?? "") ?? rows.count, rows.count)
            let showsHeader = entry.showsTitleIcon || entry.showsTitle
            let shown = Array(rows.prefix(metrics.visibleRowCount(available: rows.count, total: count, showsHeader: showsHeader)))
            let remaining = max(count - shown.count, 0)

            VStack(alignment: .leading, spacing: 0) {
                if showsHeader {
                    header(metrics: metrics, count: count)
                        .frame(height: metrics.headerHeight)
                    Spacer().frame(height: metrics.headerGap)
                }

                if rows.isEmpty {
                    emptyState(metrics: metrics)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        // The snapshot already applies visibility and pinned ordering.
                        ForEach(shown) { row in
                            let label = CountdownListDesktopRow(row: row, metrics: metrics,
                                                    showsIcon: entry.showsItemIcons,
                                                                showsSeparator: row.id != shown.last?.id)
                            if let url = DesktopWidgetRoute(kind: .countdown, cardID: row.id).url {
                                Link(destination: url) { label }.buttonStyle(.plain)
                            } else {
                                label
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    if remaining > 0 {
                        Text("\(remaining) more")
                            .font(.system(size: metrics.footerFontSize, weight: .medium))
                            .foregroundStyle(ink.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(height: metrics.footerHeight, alignment: .bottomLeading)
                            .padding(.top, metrics.footerGap)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func header(metrics: CountdownListDesktopMetrics, count: Int) -> some View {
        HStack(spacing: 5) {
            if entry.showsTitleIcon {
                Image(systemName: entry.card?.symbol ?? "calendar.badge.clock")
                    .font(.system(size: metrics.headerFontSize, weight: .semibold))
                    .accessibilityHidden(true)
            }
            if entry.showsTitle {
                Text(entry.card?.title ?? entry.kind.displayTitle)
                    .font(.system(size: metrics.headerFontSize, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
            } else {
                Spacer(minLength: 0)
            }
            if count > 0 {
                Text(entry.state?.value ?? String(count))
                    .font(.system(size: metrics.footerFontSize, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: metrics.isSmall ? 30 : 48, alignment: .trailing)
            }
        }
    }

    private func emptyState(metrics: CountdownListDesktopMetrics) -> some View {
        VStack(spacing: metrics.isSmall ? 5 : 8) {
            Image(systemName: "calendar.badge.clock")
                .font(.system(size: (metrics.isSmall ? 22 : 30) * metrics.scale, weight: .light))
                .foregroundStyle(ink.secondary)
                .accessibilityHidden(true)
            Text("No upcoming countdowns")
                .font(.system(size: metrics.titleFontSize, weight: .medium))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Text("Add a countdown in Chrono")
                .font(.system(size: metrics.footerFontSize))
                .foregroundStyle(ink.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }
}

private struct CountdownListDesktopRow: View {
    let row: DesktopWidgetRow
    let metrics: CountdownListDesktopMetrics
    let showsIcon: Bool
    let showsSeparator: Bool
    @Environment(\.desktopWidgetInk) private var ink

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: metrics.isSmall ? 5 : 7) {
                if showsIcon { marker }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 3) {
                        Text(row.title)
                            .font(.system(size: metrics.titleFontSize, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !metrics.isSmall {
                            if row.isRepeating == true {
                                Image(systemName: "repeat")
                                    .font(.system(size: 8 * metrics.scale, weight: .medium))
                                    .foregroundStyle(ink.secondary)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    if metrics.showsDate, let date = row.dateText, !date.isEmpty {
                        Text(date)
                            .font(.system(size: metrics.footerFontSize))
                            .foregroundStyle(ink.dim)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(row.value)
                        .font(.system(size: metrics.valueFontSize, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.45)
                        .layoutPriority(1)
                    if !row.unit.isEmpty {
                        Text(row.unit)
                            .font(.system(size: metrics.footerFontSize, weight: .medium))
                            .foregroundStyle(ink.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: metrics.unitWidth, alignment: .trailing)
                    }
                }
                .frame(width: metrics.valueWidth, alignment: .trailing)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if showsSeparator {
                Rectangle().fill(ink.track).frame(height: 0.5)
            }
        }
        .frame(height: metrics.rowHeight)
        .accessibilityElement(children: .combine)
    }

    /// The item's own symbol at every size, in the same ink as the title (no per-item color).
    private var marker: some View {
        Image(systemName: row.symbol.isEmpty ? "timer" : row.symbol)
            .font(.system(size: (metrics.isSmall ? 11 : 12) * metrics.scale, weight: .medium))
            .foregroundStyle(ink.primary)
            .frame(width: (metrics.isSmall ? 14 : 15) * metrics.scale)
            .accessibilityHidden(true)
    }
}

private struct CountdownListDesktopMetrics {
    let family: WidgetFamily
    let height: CGFloat
    let scale: CGFloat
    private var layout: DesktopWidgetLayout { DesktopWidgetLayout(family: family) }
    var isSmall: Bool { layout.isSmall }
    var showsDate: Bool { family == .systemLarge }
    var headerFontSize: CGFloat { (isSmall ? 13 : 15) * scale }
    var titleFontSize: CGFloat { (isSmall ? 12 : 14) * scale }
    var footerFontSize: CGFloat { (isSmall ? 10 : 11) * scale }
    var valueFontSize: CGFloat { (showsDate ? 23 : (isSmall ? 18 : 20)) * scale }
    var headerHeight: CGFloat { (isSmall ? 16 : 20) * scale }
    var headerGap: CGFloat { showsDate ? 8 : 6 }
    var footerHeight: CGFloat { 13 * scale }
    var footerGap: CGFloat { 3 }
    var rowHeight: CGFloat { (showsDate ? 36 : 26) * scale }
    var valueWidth: CGFloat { (isSmall ? 54 : (showsDate ? 94 : 78)) * min(scale, 1.2) }
    var unitWidth: CGFloat { (isSmall ? 18 : (showsDate ? 40 : 30)) * min(scale, 1.2) }

    func visibleRowCount(available: Int, total: Int, showsHeader: Bool) -> Int {
        guard available > 0 else { return 0 }
        let headerSpace = showsHeader ? headerHeight + headerGap : 0
        let contentHeight = max(height - headerSpace, 0)
        let initial = min(available, layout.rowLimit, max(Int(contentHeight / rowHeight), 1))
        let reserved = total > initial ? footerHeight + footerGap : 0
        return min(available, layout.rowLimit, max(Int(max(contentHeight - reserved, 0) / rowHeight), 1))
    }
}
