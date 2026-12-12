import AppIntents
import SwiftUI
import WidgetKit

struct RemindersDesktopIntent: DesktopSelectionIntent {
    static var title: LocalizedStringResource = "Reminders"
    static var desktopKind: DesktopWidgetKind { .reminders }
    @Parameter(title: "List") var list: RemindersDesktopEntity?
    /// A new widget shows Today until the user picks another list.
    var selectedCardID: String? { list?.id ?? RemindersDesktopEntity.todayID }
}

struct RemindersDesktopWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: DesktopWidgetKind.reminders.widgetKind,
                               intent: RemindersDesktopIntent.self,
                               provider: DesktopWidgetProvider<RemindersDesktopIntent>()) { entry in
            DesktopWidgetSurface(entry: entry) { RemindersDesktopContent(entry: entry) }
        }
        .configurationDisplayName("Reminders")
        .description("Open reminders from a list you choose.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// Header with the list name and count, then one line per open reminder: a hollow ring in its list's color,
/// the title, and on wider sizes a quiet due label that turns red only when overdue.
struct RemindersDesktopContent: View {
    let entry: DesktopWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.desktopWidgetInk) private var ink
    @ScaledMetric(relativeTo: .subheadline) private var textScale: CGFloat = 1

    private var scale: CGFloat { min(max(textScale, 1), 1.4) }
    private var isSmall: Bool { family == .systemSmall }
    private var titleSize: CGFloat { (isSmall ? 14 : 15) * scale }
    private var rowSize: CGFloat { (family == .systemLarge ? 14 : 13) * scale }
    private var labelSize: CGFloat { 11.5 * scale }
    private var rowHeight: CGFloat { (family == .systemLarge ? 27 : 22) * scale }
    private var headerHeight: CGFloat { 20 * scale }
    private var headerGap: CGFloat { family == .systemLarge ? 10 : 6 }
    private var footerHeight: CGFloat { 14 * scale }

    private var accent: Color {
        guard let value = entry.state?.accent else { return ink.primary }
        return Color(desktopARGB: value)
    }

    var body: some View {
        GeometryReader { geometry in
            let rows = entry.state?.rows ?? []
            let total = max(Int(entry.state?.value ?? "") ?? rows.count, rows.count)
            let shown = Array(rows.prefix(visibleCount(height: geometry.size.height, available: rows.count, total: total)))
            VStack(alignment: .leading, spacing: 0) {
                header(total: total)
                    .frame(height: headerHeight)
                    .padding(.bottom, headerGap)
                if rows.isEmpty {
                    Text("No Reminders")
                        .font(.system(size: rowSize))
                        .foregroundStyle(ink.dim)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ForEach(shown) { row in
                        rowView(row).frame(height: rowHeight)
                    }
                    Spacer(minLength: 0)
                    if total > shown.count {
                        Text("\(total - shown.count) more")
                            .font(.system(size: labelSize))
                            .foregroundStyle(ink.dim)
                            .lineLimit(1)
                            .frame(height: footerHeight, alignment: .bottomLeading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .accessibilityElement(children: .combine)
    }

    private func header(total: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(entry.card?.title ?? entry.kind.displayTitle)
                .font(.system(size: titleSize, weight: .semibold))
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
                .widgetAccentable()
            if total > 0 {
                Text(String(total))
                    .font(.system(size: titleSize, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(ink.dim)
                    .lineLimit(1)
            }
        }
    }

    private func rowView(_ row: DesktopWidgetRow) -> some View {
        let label = isSmall ? nil : dueLabel(row)
        return HStack(spacing: 8) {
            Circle()
                .strokeBorder(Color(desktopARGB: row.argb), lineWidth: 1.4)
                .frame(width: 13 * scale, height: 13 * scale)
                .widgetAccentable()
                .accessibilityHidden(true)
            Text(row.title)
                .font(.system(size: rowSize))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let label {
                Text(label.text)
                    .font(.system(size: labelSize))
                    .monospacedDigit()
                    .foregroundStyle(label.overdue ? RemindersDesktopStyle.overdue : ink.dim)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    /// Relative to the entry's own date, so a timeline entry at midnight or at a due time re-labels itself.
    private func dueLabel(_ row: DesktopWidgetRow) -> (text: String, overdue: Bool)? {
        guard let due = row.start else { return nil }
        let calendar = Calendar.current
        let now = entry.date
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: due)
        let overdue = row.allDay ? day < today : due < now
        if day == today {
            return row.allDay ? nil : (due.formatted(date: .omitted, time: .shortened), overdue)
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today), day == tomorrow {
            return (String(localized: "Tomorrow"), false)
        }
        let sameYear = calendar.component(.year, from: due) == calendar.component(.year, from: now)
        let style: Date.FormatStyle = sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.year().month(.abbreviated).day()
        return (due.formatted(style), overdue)
    }

    private func visibleCount(height: CGFloat, available: Int, total: Int) -> Int {
        guard available > 0 else { return 0 }
        let space = max(height - headerHeight - headerGap, 0)
        let fits = max(Int(space / rowHeight), 1)
        if min(available, fits) >= total { return min(available, fits) }
        // Something stays hidden: keep room for the "N more" line.
        return min(available, max(Int((space - footerHeight) / rowHeight), 1))
    }
}

enum RemindersDesktopStyle {
    /// Same red as the in-app overdue dates, slightly deepened for the white sheet.
    static let overdue = Color(red: 0.86, green: 0.24, blue: 0.21)
}

struct RemindersDesktopEntity: AppEntity {
    static let todayID = DesktopWidgetKind.reminders.cardID("smart.today")
    var id: String
    var title: String
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "List"
    static var defaultQuery = RemindersDesktopQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct RemindersDesktopQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [RemindersDesktopEntity] {
        let all = values()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }
    func suggestedEntities() async throws -> [RemindersDesktopEntity] { values() }
    func defaultResult() async -> RemindersDesktopEntity? {
        values().first { $0.id == RemindersDesktopEntity.todayID }
    }
    /// The app exports smart lists first, then the user's lists in their own order; the index keeps that order.
    private func values() -> [RemindersDesktopEntity] {
        guard case .ready(let index) = DesktopWidgetStorage.shared.loadIndex() else { return [] }
        return index.entries.filter { $0.kind == .reminders }.map { RemindersDesktopEntity(id: $0.id, title: $0.title) }
    }
}
