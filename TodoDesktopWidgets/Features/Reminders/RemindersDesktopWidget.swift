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
        .description("Check off reminders right on your Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// WidgetKit renders both states ahead of time and switches to the checked
// state immediately, while the app persists the change and prepares new rows.
private struct ReminderCheckStyle: ToggleStyle {
    let tint: Color
    let diameter: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let done = configuration.isOn
        ZStack {
            Circle().strokeBorder(done ? tint : Color.gray.opacity(0.65), lineWidth: 1.7)
            Circle().fill(tint).scaleEffect(done ? 1 : 0.5).opacity(done ? 1 : 0)
            Image(systemName: "checkmark")
                .font(.system(size: diameter * 0.58, weight: .bold))
                .blendMode(.destinationOut)
                .scaleEffect(done ? 1 : 0.35).opacity(done ? 1 : 0)
        }
        .compositingGroup()
        .frame(width: diameter, height: diameter)
        .widgetAccentable(done)
        .animation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.22), value: done)
        .frame(width: diameter + 10, height: diameter + 10)
        .contentShape(Rectangle())
    }
}

struct RemindersDesktopContent: View {
    let entry: DesktopWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.desktopWidgetInk) private var ink
    @ScaledMetric(relativeTo: .subheadline) private var textScale: CGFloat = 1

    private var scale: CGFloat { min(max(textScale, 1), 1.25) }
    private var isSmall: Bool { family == .systemSmall }
    private var titleSize: CGFloat { (isSmall ? 16 : 17) * scale }
    private var rowSize: CGFloat { (family == .systemLarge ? 17 : 16) * scale }
    private var labelSize: CGFloat { 11.5 * scale }
    private var headerHeight: CGFloat { 20 * scale }
    private var headerGap: CGFloat { family == .systemLarge ? 10 : 6 }

    private var accent: Color {
        guard let value = entry.state?.accent else { return ink.primary }
        return Color(desktopARGB: value)
    }

    var body: some View {
        GeometryReader { geometry in
            let rows = entry.state?.rows ?? []
            let total = Int(entry.state?.value ?? "") ?? rows.count
            let columns = isSmall ? 1 : 2
            let space = max(geometry.size.height - headerHeight - headerGap, 0)
            let lines = min(12, max(3, Int(space / (32 * scale))))
            let height = space / CGFloat(lines)
            let width = (geometry.size.width - (isSmall ? 0 : 12)) / CGFloat(columns)
            VStack(alignment: .leading, spacing: 0) {
                header(total: total)
                    .frame(height: headerHeight)
                    .padding(.bottom, headerGap)
                if rows.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 23 * scale, weight: .light))
                            .foregroundStyle(accent).widgetAccentable()
                        Text("No Reminders").font(.system(size: rowSize)).foregroundStyle(ink.dim)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ForEach(0..<lines, id: \.self) { line in
                        HStack(spacing: 12) {
                            ForEach(0..<columns, id: \.self) { column in
                                let index = line * columns + column
                                if index < rows.count {
                                    let row = rows[index]
                                    rowView(row, width: width, height: height)
                                        .frame(width: width, height: height)
                                        .id(row.id)
                                } else {
                                    Color.clear.frame(width: width, height: height)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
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
            if total > 0 || entry.state?.rows.isEmpty == false {
                Text(String(total))
                    .contentTransition(.numericText())
                    .font(.system(size: titleSize, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(ink.dim)
                    .lineLimit(1)
            }
        }
    }

    private func rowView(_ row: DesktopWidgetRow, width: CGFloat, height: CGFloat) -> some View {
        let checked = row.checked == true
        let label = isSmall || checked || width < 152 ? nil : dueLabel(row)
        let diameter = min(20 * scale, max(14, height - 9))
        let tint = Color(desktopARGB: row.argb)
        return HStack(spacing: 4) {
            if let token = row.completionToken, row.isReadOnly != true {
                Toggle(isOn: checked, intent: CompleteDesktopReminderIntent(id: row.id, token: token)) {
                    Text(row.title)
                }
                .toggleStyle(ReminderCheckStyle(tint: tint, diameter: diameter))
                .accessibilityLabel(Text(row.title))
            } else if row.isReadOnly == true {
                Image(systemName: "lock").font(.system(size: rowSize))
                    .foregroundStyle(ink.dim).frame(width: diameter + 10)
            } else {
                Circle().strokeBorder(Color.gray.opacity(0.65), lineWidth: 1.7)
                    .frame(width: diameter, height: diameter).frame(width: diameter + 10)
                    .accessibilityHidden(true)
            }
            Text(row.title)
                .font(.system(size: min(rowSize, height * 0.72), weight: .medium))
                .foregroundStyle(checked ? ink.dim : ink.primary)
                .strikethrough(checked)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let label {
                Text(label.text)
                    .font(.system(size: labelSize))
                    .monospacedDigit()
                    .foregroundStyle(label.overdue ? RemindersDesktopStyle.overdue : ink.dim)
                    .lineLimit(1)
                    .frame(maxWidth: 53, alignment: .trailing)
            }
        }
        .padding(.leading, -5)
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
