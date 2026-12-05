import AppIntents
import SwiftUI
import WidgetKit

/// A plain calendar face computed entirely in the extension: it needs no app export, only the clock.
///   small  = today's date (weekday, big day number, month) or this month's grid, chosen in Edit Widget
///   medium = today's date beside this month's grid
enum CalendarDesktopStyle: String, AppEnum {
    case date, month

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Style"
    static var caseDisplayRepresentations: [CalendarDesktopStyle: DisplayRepresentation] = [
        .date: "Date",
        .month: "Month"
    ]
}

struct CalendarDesktopIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Calendar"
    @Parameter(title: "Style", default: .date) var style: CalendarDesktopStyle

    /// Medium always shows both, so only the small size offers the choice.
    static var parameterSummary: some ParameterSummary {
        When(widgetFamily: .equalTo, .systemSmall) {
            Summary { \.$style }
        } otherwise: {
            Summary()
        }
    }
}

struct CalendarDesktopEntry: TimelineEntry {
    var date: Date
    var style: CalendarDesktopStyle
}

struct CalendarDesktopProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> CalendarDesktopEntry { CalendarDesktopEntry(date: Date(), style: .date) }

    func snapshot(for configuration: CalendarDesktopIntent, in context: Context) async -> CalendarDesktopEntry {
        CalendarDesktopEntry(date: Date(), style: configuration.style)
    }

    /// Changes only at midnight: one entry now, one at the next day start, then reload.
    func timeline(for configuration: CalendarDesktopIntent, in context: Context) async -> Timeline<CalendarDesktopEntry> {
        let now = Date()
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            ?? now.addingTimeInterval(24 * 3600)
        let entries = [CalendarDesktopEntry(date: now, style: configuration.style),
                       CalendarDesktopEntry(date: tomorrow, style: configuration.style)]
        let after = calendar.date(byAdding: .day, value: 1, to: tomorrow) ?? tomorrow.addingTimeInterval(24 * 3600)
        return Timeline(entries: entries, policy: .after(after))
    }
}

struct CalendarDesktopWidget: Widget {
    static let kind = "com.todo.app.desktop.calendar"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: CalendarDesktopIntent.self,
                               provider: CalendarDesktopProvider()) { entry in
            // Shares the agenda card's colors and opens the app's agenda on tap.
            let surface = DesktopWidgetEntry(date: entry.date, kind: .agenda, card: nil, status: .ready,
                                             route: DesktopWidgetRoute(kind: .agenda,
                                                                       cardID: DesktopWidgetKind.agenda.singletonID))
            DesktopWidgetSurface(entry: surface) { CalendarDesktopContent(entry: entry) }
        }
        .configurationDisplayName("Calendar")
        .description("Today's date or this month at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct CalendarDesktopContent: View {
    let entry: CalendarDesktopEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.desktopWidgetInk) private var ink
    @ScaledMetric(relativeTo: .subheadline) private var textScale: CGFloat = 1

    private var scale: CGFloat { min(max(textScale, 1), 1.3) }

    var body: some View {
        Group {
            if family == .systemMedium {
                HStack(alignment: .top, spacing: 12) {
                    dateFace(numberSize: 54)
                        .frame(width: 104, alignment: .leading)
                    Rectangle().fill(ink.track)
                        .frame(width: 0.5)
                        .frame(maxHeight: .infinity)
                        .accessibilityHidden(true)
                    CalendarDesktopMonth(date: entry.date, scale: scale)
                }
            } else if entry.style == .month {
                CalendarDesktopMonth(date: entry.date, scale: scale)
            } else {
                dateFace(numberSize: 62)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Weekday on top, the day number large, the month underneath; left-aligned like the other faces.
    private func dateFace(numberSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(entry.date, format: .dateTime.weekday(.wide))
                .font(.system(size: 14 * scale, weight: .semibold))
                .foregroundStyle(ink.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(verbatim: String(Calendar.current.component(.day, from: entry.date)))
                .font(.system(size: numberSize * scale, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .widgetAccentable()
            Spacer(minLength: 0)
            Text(entry.date, format: .dateTime.month(.wide))
                .font(.system(size: 15 * scale, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(entry.date, format: .dateTime.weekday(.wide).month(.wide).day()))
    }
}

/// Month name, weekday initials, then the day grid with today marked.
private struct CalendarDesktopMonth: View {
    let date: Date
    let scale: CGFloat
    @Environment(\.desktopWidgetInk) private var ink

    private var calendar: Calendar { Calendar.current }

    /// Leading blanks for the first week, then 1…n, padded to whole weeks.
    private var cells: [Int?] {
        guard let monthStart = calendar.dateInterval(of: .month, for: date)?.start,
              let days = calendar.range(of: .day, in: .month, for: date) else { return [] }
        let lead = (calendar.component(.weekday, from: monthStart) - calendar.firstWeekday + 7) % 7
        var result: [Int?] = Array(repeating: nil, count: lead) + days.map { Optional($0) }
        while result.count % 7 != 0 { result.append(nil) }
        return result
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    var body: some View {
        let today = calendar.component(.day, from: date)
        let cells = self.cells
        let weeks = max(cells.count / 7, 1)
        VStack(alignment: .leading, spacing: 3) {
            Text(date, format: .dateTime.month(.wide))
                .textCase(.uppercase)
                .font(.system(size: 11 * scale, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .widgetAccentable()
            GeometryReader { geometry in
                let cellWidth = geometry.size.width / 7
                let cellHeight = geometry.size.height / CGFloat(weeks + 1)
                let font = min(cellHeight * 0.62, cellWidth * 0.55, 11 * scale)
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                            Text(verbatim: symbol)
                                .font(.system(size: font * 0.9, weight: .semibold))
                                .foregroundStyle(ink.dim)
                                .frame(width: cellWidth, height: cellHeight)
                        }
                    }
                    ForEach(0..<weeks, id: \.self) { week in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { column in
                                dayCell(cells[week * 7 + column], today: today, font: font,
                                        diameter: min(cellWidth, cellHeight) * 0.96)
                                    .frame(width: cellWidth, height: cellHeight)
                            }
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(date, format: .dateTime.month(.wide).year()))
    }

    @ViewBuilder
    private func dayCell(_ day: Int?, today: Int, font: CGFloat, diameter: CGFloat) -> some View {
        if let day {
            if day == today {
                Text(verbatim: String(day))
                    .font(.system(size: font, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(Color(desktopARGB: 0xFFE36C6E))
                    .frame(width: diameter, height: diameter)
                    .background(Circle().fill(ink.primary))
                    .widgetAccentable()
            } else {
                Text(verbatim: String(day))
                    .font(.system(size: font, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        } else {
            Color.clear
        }
    }
}
