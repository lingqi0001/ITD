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
            Circle().strokeBorder(tint, lineWidth: 1.6)
            Circle().fill(tint).scaleEffect(done ? 1 : 0.5).opacity(done ? 1 : 0)
            Image(systemName: "checkmark")
                .font(.system(size: diameter * 0.58, weight: .bold))
                .blendMode(.destinationOut)
                .scaleEffect(done ? 1 : 0.35).opacity(done ? 1 : 0)
        }
        .compositingGroup()
        .frame(width: diameter, height: diameter)
        .widgetAccentable()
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

    private var scale: CGFloat { min(max(textScale, 1), 1.4) }
    private var isSmall: Bool { family == .systemSmall }
    private var titleSize: CGFloat { (isSmall ? 14 : 15) * scale }
    private var rowSize: CGFloat { (family == .systemLarge ? 14 : 13) * scale }
    private var labelSize: CGFloat { 11.5 * scale }
    private var rowHeight: CGFloat { (family == .systemLarge ? 32 : 28) * scale }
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
                    VStack(spacing: 6) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 23 * scale, weight: .light))
                            .foregroundStyle(accent).widgetAccentable()
                        Text("No Reminders").font(.system(size: rowSize)).foregroundStyle(ink.dim)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ForEach(shown) { row in
                        rowView(row).frame(height: rowHeight)
                            .id(row.id + (row.completionToken ?? ""))
                            .transition(.opacity)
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
                    .contentTransition(.numericText())
                    .font(.system(size: titleSize, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(ink.dim)
                    .lineLimit(1)
            }
        }
    }

    private func rowView(_ row: DesktopWidgetRow) -> some View {
        let label = isSmall ? nil : dueLabel(row)
        let diameter = 17 * scale
        let tint = Color(desktopARGB: row.argb)
        return HStack(spacing: 4) {
            if let token = row.completionToken, row.isReadOnly != true {
                Toggle(isOn: false, intent: CompleteDesktopReminderIntent(id: row.id, token: token)) {
                    Text(row.title)
                }
                .toggleStyle(ReminderCheckStyle(tint: tint, diameter: diameter))
                .accessibilityLabel(Text(row.title))
            } else if row.isReadOnly == true {
                Image(systemName: "lock").font(.system(size: rowSize))
                    .foregroundStyle(ink.dim).frame(width: diameter + 10)
            } else {
                Circle().strokeBorder(tint, lineWidth: 1.6)
                    .frame(width: diameter, height: diameter).frame(width: diameter + 10)
                    .widgetAccentable().accessibilityHidden(true)
            }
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
