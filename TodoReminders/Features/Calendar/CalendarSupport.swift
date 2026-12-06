import SwiftUI

/// Navigation destinations inside the calendar tab.
enum CalendarRoute: Codable, Hashable {
    case day(Date)
    case event(id: String, occurrenceStart: Date)
    case countdown(id: String)
    case search
}

/// Sheets the calendar screens can present.
enum CalendarSheet: Identifiable {
    case newEvent(start: Date?)
    case editEvent(id: String)
    case editReminder(id: String)
    /// Calendar taps (Android `lockUntilEdit`): read-only until the user taps "Edit".
    case viewEvent(id: String)
    case viewReminder(id: String)
    case viewReminderDetails(id: String)
    case newReminder
    case calendars
    case importBirthdays

    var id: String {
        switch self {
        case .newEvent(let start): "new-\(start?.timeIntervalSince1970 ?? 0)"
        case .editEvent(let id): "edit-\(id)"
        case .editReminder(let id): "reminder-\(id)"
        case .viewEvent(let id): "view-\(id)"
        case .viewReminder(let id): "view-reminder-\(id)"
        case .viewReminderDetails(let id): "view-reminder-details-\(id)"
        case .newReminder: "new-reminder"
        case .calendars: "calendars"
        case .importBirthdays: "import-birthdays"
        }
    }
}

/// Presents every `CalendarSheet` the same way from any calendar screen.
struct CalendarSheetHost: ViewModifier {
    @EnvironmentObject private var calendarStore: CalendarStore
    @Binding var sheet: CalendarSheet?

    func body(content: Content) -> some View {
        content.sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .newEvent(let start):
                    CalendarEventEditorView(mode: .new(start: start))
                case .editEvent(let id):
                    CalendarEventEditorView(mode: .edit(eventId: id))
                case .editReminder(let id):
                    ReminderEditorView(mode: .edit(reminderId: id))
                case .viewEvent(let id):
                    if let event = calendarStore.event(id: id) {
                        if calendarStore.isReadOnly(event) {
                            NavigationStack {
                                CalendarEventDetailView(eventId: id, occurrenceStart: event.startAt)
                                    .toolbar {
                                        ToolbarItem(placement: .cancellationAction) {
                                            Button { self.sheet = nil } label: {
                                                Label("Close", systemImage: "xmark")
                                            }
                                            .tint(.primary)
                                            .keyboardShortcut(.cancelAction)
                                        }
                                        .pixelHidesGlass()
                                    }
                            }
                        } else {
                            CalendarEventEditorView(mode: .edit(eventId: id), lockUntilEdit: true)
                        }
                    } else {
                        ContentUnavailableView("Event Deleted", systemImage: "calendar.badge.minus")
                    }
                case .viewReminder(let id):
                    ReminderEditorView(mode: .edit(reminderId: id), viewOnlyUntilEdit: true)
                case .viewReminderDetails(let id):
                    ReminderEditorView(mode: .edit(reminderId: id), viewOnlyUntilEdit: true, startOnDetails: true)
                case .newReminder:
                    ReminderEditorView(mode: .new(listId: nil, preset: nil))
                case .calendars:
                    CalendarManagerSheet()
                case .importBirthdays:
                    CalendarBirthdayImportView()
                }
            }
            .appStores()
        }
    }
}

extension View {
    func calendarSheets(_ sheet: Binding<CalendarSheet?>) -> some View {
        modifier(CalendarSheetHost(sheet: sheet))
    }
}

// MARK: - Reminders on the calendar

extension ReminderStore {
    /// Dated reminders (next due only) whose due date falls in [start, end), by due time.
    func calendarReminders(from start: Date, to end: Date, includeCompleted: Bool = true) -> [ReminderRef] {
        reminderLists.flatMap { list in
            list.reminders.compactMap { r -> ReminderRef? in
                guard let due = r.effectiveDueAt, due >= start, due < end else { return nil }
                if !includeCompleted && r.completed { return nil }
                return ReminderRef(listId: list.id, reminder: r)
            }
        }
        .sorted { a, b in
            if a.reminder.timeEnabled != b.reminder.timeEnabled { return !a.reminder.timeEnabled }
            return (a.reminder.dueAt ?? .distantPast) < (b.reminder.dueAt ?? .distantPast)
        }
    }

    func calendarColor(for ref: ReminderRef) -> Color {
        list(id: ref.listId)?.color ?? CalendarColors.taskBlue
    }
}

// MARK: - Date math

enum CalendarDateMath {
    /// Android's calendar grids always start on Sunday (S M T W T F S), whatever the locale.
    static var cal: Calendar {
        var c = Calendar.current
        c.firstWeekday = 1
        return c
    }

    static func startOfMonth(_ date: Date) -> Date {
        cal.date(from: cal.dateComponents([.year, .month], from: date)) ?? cal.startOfDay(for: date)
    }

    static func addMonths(_ n: Int, to date: Date) -> Date {
        cal.date(byAdding: .month, value: n, to: date) ?? date
    }

    static func addDays(_ n: Int, to date: Date) -> Date {
        cal.date(byAdding: .day, value: n, to: date) ?? date
    }

    /// Slots of a month grid: leading nils for the days before the 1st (locale week start).
    static func monthSlots(_ monthStart: Date) -> [Date?] {
        let first = startOfMonth(monthStart)
        let weekday = cal.component(.weekday, from: first)
        let offset = (weekday - cal.firstWeekday + 7) % 7
        let count = cal.range(of: .day, in: .month, for: first)?.count ?? 30
        var slots: [Date?] = Array(repeating: nil, count: offset)
        for d in 0..<count { slots.append(addDays(d, to: first)) }
        while slots.count % 7 != 0 { slots.append(nil) }
        return slots
    }

    /// The seven days of the week containing `date` (locale week start).
    static func week(containing date: Date) -> [Date] {
        let day = cal.startOfDay(for: date)
        let weekday = cal.component(.weekday, from: day)
        let offset = (weekday - cal.firstWeekday + 7) % 7
        let start = addDays(-offset, to: day)
        return (0..<7).map { addDays($0, to: start) }
    }

    /// Very short weekday symbols ordered from the locale's first weekday.
    static var weekdaySymbols: [String] {
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        let first = cal.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    static func isWeekend(_ date: Date) -> Bool { cal.isDateInWeekend(date) }
}

/// Small colored dot used for calendars.
struct CalendarColorDot: View {
    let color: Color
    var size: CGFloat = 10

    var body: some View {
        Circle().fill(color).frame(width: size, height: size).accessibilityHidden(true)
    }
}

private struct OpenCalendarCountdownKey: EnvironmentKey {
    static let defaultValue: ((String) -> Void)? = nil
}

extension EnvironmentValues {
    /// Pushes a countdown detail view onto the Calendar tab's navigation stack without using a List `NavigationLink`.
    var openCalendarCountdown: ((String) -> Void)? {
        get { self[OpenCalendarCountdownKey.self] }
        set { self[OpenCalendarCountdownKey.self] = newValue }
    }
}
