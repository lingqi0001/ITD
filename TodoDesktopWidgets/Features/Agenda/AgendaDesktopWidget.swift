import AppIntents
import SwiftUI
import WidgetKit

struct AgendaDesktopIntent: DesktopSelectionIntent {
    static var title: LocalizedStringResource = "Today's Agenda"
    static var desktopKind: DesktopWidgetKind { .agenda }
    var selectedCardID: String? { nil }
}

struct AgendaDesktopWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: DesktopWidgetKind.agenda.widgetKind,
                               intent: AgendaDesktopIntent.self,
                               provider: DesktopWidgetProvider<AgendaDesktopIntent>()) { entry in
            DesktopWidgetSurface(entry: entry) { AgendaDesktopContent(entry: entry) }
        }
        .configurationDisplayName("Today's Agenda")
        .description("Today's events and open dated reminders.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// Mirrors the in-app agenda card (HomeWidgetAgenda.swift):
///   small  = today's column (weekday, big day number, "N left", upcoming rows, "N more")
///   medium = date block | divider | today's upcoming rows (the in-app 4×2 layout, today half)
///   large  = today's column header + the in-app day timeline bar + upcoming rows
/// Rows have no color dots, like the in-app card; only the timeline keeps colored bars.
struct AgendaDesktopContent: View {
    let entry: DesktopWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.desktopWidgetInk) private var ink
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .subheadline) private var textScale: CGFloat = 1

    private var now: Date { entry.date }
    private var rows: [DesktopWidgetRow] { entry.state?.rows ?? [] }

    var body: some View {
        GeometryReader { geometry in
            let metrics = AgendaDesktopMetrics(family: family, size: geometry.size,
                                               scale: min(max(textScale, 1), 1.4))
            let open = rows.filter { !$0.agendaIsOver(at: now) }
            let remaining = max(Int(entry.state?.value ?? "") ?? open.count, open.count)
            Group {
                switch family {
                case .systemMedium:
                    medium(open: open, remaining: remaining, metrics: metrics)
                case .systemLarge:
                    large(open: open, remaining: remaining, metrics: metrics)
                default:
                    small(open: open, remaining: remaining, metrics: metrics)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: Families

    private func small(open: [DesktopWidgetRow], remaining: Int, metrics: AgendaDesktopMetrics) -> some View {
        VStack(alignment: .leading, spacing: metrics.headerGap) {
            dayHeader(remaining: remaining, metrics: metrics)
                .frame(height: metrics.headerHeight)
            if open.isEmpty {
                listOrMessage(open: open, height: 0, metrics: metrics)
            } else {
                stackedList(open: open,
                            height: metrics.size.height - metrics.headerHeight - metrics.headerGap,
                            metrics: metrics)
            }
        }
    }

    /// Small size: each item is its title with a smaller time line under it. The title-to-time gap
    /// is tighter than the gap between items, so each pair reads as one entry.
    private func stackedList(open: [DesktopWidgetRow], height: CGFloat, metrics: AgendaDesktopMetrics) -> some View {
        let plan = metrics.stackedPlan(count: open.count, height: height)
        let shown = Array(open.prefix(plan.rows))
        let more = open.count - shown.count
        return VStack(alignment: .leading, spacing: metrics.itemGap) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, row in
                let current = row.isCurrent(at: now)
                VStack(alignment: .leading, spacing: metrics.pairGap) {
                    Text(row.title)
                        .font(.system(size: metrics.titleFont, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    timeLabel(row)
                        .font(.system(size: metrics.stackedTimeFont, weight: current ? .bold : .medium))
                        .monospacedDigit()
                        .foregroundStyle(current ? ink.primary : ink.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(rowAccessibilityLabel(row))
            }
            if more > 0 {
                Text("\(more) more")
                    .font(.system(size: metrics.stackedTimeFont, weight: .medium))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func medium(open: [DesktopWidgetRow], remaining: Int, metrics: AgendaDesktopMetrics) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(weekday(full: true))
                    .font(.system(size: metrics.weekdayFont, weight: .semibold))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(dayNumber)
                    .font(.system(size: metrics.numberFont, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .widgetAccentable()
                Text(now, format: .dateTime.month(.abbreviated).locale(locale))
                    .font(.system(size: metrics.weekdayFont, weight: .medium))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                if remaining > 0 {
                    Text("\(remaining) left")
                        .font(.system(size: metrics.timeFont, weight: .medium))
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(width: max(min(metrics.size.width * 0.28, 110), 60), alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(dateAccessibilityLabel)
            .accessibilityValue(remaining > 0 ? Text("\(remaining) left") : Text(verbatim: ""))

            Rectangle()
                .fill(ink.primary.opacity(0.25))
                .frame(width: 1)
                .frame(maxHeight: .infinity)
                .accessibilityHidden(true)

            listOrMessage(open: open, height: metrics.size.height, metrics: metrics)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func large(open: [DesktopWidgetRow], remaining: Int, metrics: AgendaDesktopMetrics) -> some View {
        let timelineBlock = metrics.timelineBlockHeight
        let showsTimeline = !rows.isEmpty && rows.contains { !$0.allDay && $0.start != nil }
        let used = metrics.headerHeight + metrics.headerGap + (showsTimeline ? timelineBlock + metrics.headerGap : 0)
        return VStack(alignment: .leading, spacing: metrics.headerGap) {
            dayHeader(remaining: remaining, metrics: metrics)
                .frame(height: metrics.headerHeight)
            if showsTimeline {
                AgendaDesktopTimeline(rows: rows, now: now, barHeight: metrics.timelineBarHeight,
                                      labelFont: metrics.timelineLabelFont)
                    .frame(height: timelineBlock)
            }
            listOrMessage(open: open, height: metrics.size.height - used, metrics: metrics)
        }
    }

    // MARK: Pieces

    /// Weekday over the big day number, "N left" on the trailing side (in-app AgendaDayColumn header).
    private func dayHeader(remaining: Int, metrics: AgendaDesktopMetrics) -> some View {
        HStack(alignment: .bottom, spacing: 4) {
            VStack(alignment: .leading, spacing: 0) {
                Text(weekday(full: true))
                    .font(.system(size: metrics.weekdayFont, weight: .semibold))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(dayNumber)
                    .font(.system(size: metrics.numberFont, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .widgetAccentable()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            if remaining > 0 {
                Text("\(remaining) left")
                    .font(.system(size: metrics.timeFont, weight: .medium))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.bottom, 4)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dateAccessibilityLabel)
        .accessibilityValue(remaining > 0 ? Text("\(remaining) left") : Text(verbatim: ""))
    }

    @ViewBuilder
    private func listOrMessage(open: [DesktopWidgetRow], height: CGFloat, metrics: AgendaDesktopMetrics) -> some View {
        if open.isEmpty {
            Text(rows.isEmpty ? LocalizedStringKey("No events today") : LocalizedStringKey("All done for today"))
                .font(.system(size: metrics.titleFont, weight: .medium))
                .foregroundStyle(ink.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            let plan = metrics.plan(count: open.count, height: height)
            let shown = Array(open.prefix(plan.rows))
            let more = open.count - shown.count
            VStack(alignment: .leading, spacing: metrics.rowGap) {
                Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: metrics.rowGap) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, row in
                        let current = row.isCurrent(at: now)
                        GridRow {
                            timeLabel(row)
                                .font(.system(size: metrics.timeFont, weight: current ? .bold : .medium))
                                .monospacedDigit()
                                .foregroundStyle(current ? ink.primary : ink.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(height: metrics.rowHeight)
                                .accessibilityHidden(true)
                            Text(row.title)
                                .font(.system(size: metrics.titleFont, weight: .semibold))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, minHeight: metrics.rowHeight,
                                       maxHeight: metrics.rowHeight, alignment: .leading)
                                .accessibilityLabel(rowAccessibilityLabel(row))
                        }
                    }
                }
                if more > 0 {
                    Text("\(more) more")
                        .font(.system(size: metrics.timeFont, weight: .medium))
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(height: metrics.rowHeight, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// Start time for timed rows; the app's localized label ("All-day") for all-day rows.
    @ViewBuilder
    private func timeLabel(_ row: DesktopWidgetRow) -> some View {
        if row.allDay {
            if row.subtitle.isEmpty { Text("All-day") } else { Text(verbatim: row.subtitle) }
        } else if let start = row.start {
            Text(start, format: .dateTime.hour().minute().locale(locale))
        } else {
            Text(verbatim: row.subtitle)
        }
    }

    private func rowAccessibilityLabel(_ row: DesktopWidgetRow) -> Text {
        row.subtitle.isEmpty ? Text(verbatim: row.title) : Text(verbatim: "\(row.subtitle), \(row.title)")
    }

    private var dateAccessibilityLabel: Text {
        Text(now, format: .dateTime.weekday(.wide).month(.wide).day().locale(locale))
    }

    private func weekday(full: Bool) -> String {
        now.formatted(.dateTime.weekday(full ? .wide : .abbreviated).locale(locale)).uppercased(with: locale)
    }

    private var dayNumber: String { String(Calendar.current.component(.day, from: now)) }
}

private extension DesktopWidgetRow {
    /// Same rule as the app's AgendaItem.isOver: timed items end, all-day items last the whole day.
    func agendaIsOver(at date: Date) -> Bool {
        guard !allDay, let end = end ?? start else { return false }
        return end <= date
    }

    var agendaIsReminder: Bool { symbol == "checklist" }
}

/// The in-app 4×1 timeline track: hour ticks, one colored bar per timed item (faded once over), "now" marker.
private struct AgendaDesktopTimeline: View {
    let rows: [DesktopWidgetRow]
    let now: Date
    let barHeight: CGFloat
    let labelFont: CGFloat
    @Environment(\.desktopWidgetInk) private var ink

    var body: some View {
        let dayStart = Calendar.current.startOfDay(for: now)
        let timed = rows.filter { !$0.allDay && $0.start != nil }
        let firstHour = timed.compactMap { $0.start }.map { Int(floor($0.timeIntervalSince(dayStart) / 3600)) }.min() ?? 8
        let lastHour = timed.compactMap { $0.end ?? $0.start }.map { Int(ceil($0.timeIntervalSince(dayStart) / 3600)) }.max() ?? 22
        let fromHour = min(max(min(8, firstHour), 0), 23)
        let toHour = min(max(max(22, lastHour), fromHour + 1), 24)
        let rangeStart = dayStart.addingTimeInterval(TimeInterval(fromHour * 3600))
        let rangeLen = TimeInterval((toHour - fromHour) * 3600)
        let inkColor = ink.primary
        let current = now

        VStack(spacing: 3) {
            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                guard w > 0, h > 0, rangeLen > 0 else { return }
                ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4),
                         with: .color(inkColor.opacity(0.22)))
                if toHour - fromHour > 1 {
                    for hr in (fromHour + 1)..<toHour {
                        let x = CGFloat(Double(hr - fromHour) * 3600 / rangeLen) * w
                        ctx.fill(Path(CGRect(x: x, y: h * 0.3, width: 1, height: h * 0.4)),
                                 with: .color(inkColor.opacity(0.18)))
                    }
                }
                func xOf(_ t: Date) -> CGFloat {
                    min(max(CGFloat(t.timeIntervalSince(rangeStart) / rangeLen) * w, 0), w)
                }
                let inset: CGFloat = 2
                for row in timed {
                    guard let start = row.start else { continue }
                    let x0 = xOf(start)
                    let x1 = row.agendaIsReminder ? x0 + 3 : max(xOf(row.end ?? start), x0 + 3)
                    let a: Double = row.agendaIsOver(at: current) ? 0.45 : 1
                    let outer = CGRect(x: x0, y: inset - 1, width: max(min(x1 - x0, w - x0), 0),
                                       height: max(h - 2 * inset + 2, 0))
                    ctx.fill(Path(roundedRect: outer, cornerRadius: 3), with: .color(inkColor.opacity(a)))
                    let inner = CGRect(x: x0 + 1, y: inset, width: min(max(x1 - x0 - 2, 1), max(w - x0 - 1, 0)),
                                       height: max(h - 2 * inset, 0))
                    ctx.fill(Path(roundedRect: inner, cornerRadius: 3),
                             with: .color(Color(desktopARGB: row.argb).opacity(a)))
                }
                let rangeEnd = rangeStart.addingTimeInterval(rangeLen)
                if current >= rangeStart && current <= rangeEnd {
                    let x = xOf(current)
                    ctx.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: h)), with: .color(inkColor))
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 3, y: -3, width: 6, height: 6)), with: .color(inkColor))
                }
            }
            .frame(height: barHeight)

            HStack(spacing: 0) {
                Text(verbatim: "\(fromHour):00")
                Spacer(minLength: 0)
                Text(verbatim: "\((fromHour + toHour) / 2):00")
                Spacer(minLength: 0)
                Text(verbatim: "\(toHour):00")
            }
            .font(.system(size: labelFont))
            .monospacedDigit()
            .foregroundStyle(ink.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .accessibilityHidden(true)
    }
}

private struct AgendaDesktopMetrics {
    let family: WidgetFamily
    let size: CGSize
    let scale: CGFloat
    private var layout: DesktopWidgetLayout { DesktopWidgetLayout(family: family) }
    var isSmall: Bool { layout.isSmall }
    var isLarge: Bool { family == .systemLarge }

    var weekdayFont: CGFloat { (isLarge ? 12 : 11) * scale }
    var numberFont: CGFloat { (isSmall ? 26 : (isLarge ? 30 : 40)) * scale }
    var timeFont: CGFloat { (isLarge ? 12 : 11) * scale }
    var titleFont: CGFloat { (isSmall ? 13 : 14) * scale }
    /// Weekday line + big number line.
    var headerHeight: CGFloat { (isLarge ? 52 : 45) * scale }
    var headerGap: CGFloat { isLarge ? 8 : 4 }
    var rowHeight: CGFloat { (isSmall ? 20 : (isLarge ? 24 : 22)) * scale }
    var rowGap: CGFloat { 2 }
    var timelineBarHeight: CGFloat { 16 * scale }
    var timelineLabelFont: CGFloat { 9 * scale }
    var timelineBlockHeight: CGFloat { timelineBarHeight + 3 + 12 * scale }

    // Small stacked items: title line + smaller time line.
    var stackedTimeFont: CGFloat { 10 * scale }
    var pairGap: CGFloat { 1 }
    var itemGap: CGFloat { 7 }
    var stackedItemHeight: CGFloat { (titleFont + stackedTimeFont) * 1.22 + pairGap }

    /// Items that fit in `height`, reserving a line for "N more" when not all fit.
    func stackedPlan(count: Int, height: CGFloat) -> (rows: Int, footer: Bool) {
        let item = stackedItemHeight
        func fits(_ n: Int, footer: Bool) -> Bool {
            var used = CGFloat(n) * item + CGFloat(max(n - 1, 0)) * itemGap
            if footer { used += itemGap + stackedTimeFont * 1.25 }
            return used <= height
        }
        let limit = layout.rowLimit
        if count <= limit && fits(count, footer: false) { return (count, false) }
        var n = min(count - 1, limit)
        while n > 1 && !fits(n, footer: true) { n -= 1 }
        return (max(n, 1), true)
    }

    /// Rows that fit in `height`; when not all fit, the last slot becomes the "N more" footer.
    func plan(count: Int, height: CGFloat) -> (rows: Int, footer: Bool) {
        let capacity = max(Int((max(height, 0) + rowGap) / (rowHeight + rowGap)), 1)
        let limit = layout.rowLimit
        if count <= min(capacity, limit) { return (count, false) }
        return (max(min(limit, capacity - 1), 0), true)
    }
}

