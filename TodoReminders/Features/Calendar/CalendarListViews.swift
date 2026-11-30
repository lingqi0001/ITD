import SwiftUI

// MARK: - Event row

/// List row for an event occurrence (port of Android CalendarEventRow): calendar color bar,
/// title, location and time, with swipe actions and a context menu.
struct CalendarEventRow: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var timerStore: TimerStore
    @Environment(\.openURL) private var openURL

    let occurrence: EventOccurrence
    /// Day the row is listed under (for "Starts…/Ends…" on multi-day events).
    var day: Date? = nil
    var showsDate = false
    let onDelete: (EventOccurrence) -> Void
    @State private var showingTimer = false

    var body: some View {
        let event = occurrence.event
        let color = calendarStore.color(for: event)
        let readOnly = calendarStore.isReadOnly(event)
        NavigationLink(value: CalendarRoute.event(id: event.id, occurrenceStart: occurrence.start)) {
            HStack(alignment: .center, spacing: 10) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color)
                    .frame(width: 4)
                    .frame(minHeight: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(event.title.isEmpty ? String(localized: "New Event") : event.title)
                            .font(.body)
                            .lineLimit(2)
                        if event.flagged {
                            Image(systemName: "flag.fill").font(.caption).foregroundStyle(.orange)
                        }
                        if event.isRepeating {
                            Image(systemName: "repeat").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    if showsDate {
                        Text(occurrence.start.formatted(date: .abbreviated, time: .omitted))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if !event.location.isEmpty {
                        Text(event.location)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                timeColumn
            }
            .padding(.vertical, 2)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !readOnly {
                Button(role: .destructive) { onDelete(occurrence) } label: { Label("Delete", systemImage: "trash") }
                Button { calendarStore.toggleFlag(eventId: event.id) } label: {
                    Label(event.flagged ? "Unflag" : "Flag", systemImage: event.flagged ? "flag.slash" : "flag")
                }
                .tint(.orange)
            }
        }
        .contextMenu {
            ShareLink(item: CalendarICSInterchange.document(name: event.title, events: [event]), preview: SharePreview(event.title)) {
                Label("Share (.ics)", systemImage: "square.and.arrow.up")
            }
            eventTimerMenu
            if !readOnly {
                Button { calendarStore.toggleFlag(eventId: event.id) } label: {
                    Label(event.flagged ? "Unflag" : "Flag", systemImage: event.flagged ? "flag.slash" : "flag")
                }
            }
            if let url = CalendarEventRow.link(event.url) {
                Button { openURL(url) } label: { Label("Open URL", systemImage: "safari") }
            }
            if !readOnly {
                Divider()
                Button(role: .destructive) { onDelete(occurrence) } label: { Label("Delete", systemImage: "trash") }
            }
        }
        .accessibilityElement(children: .combine)
        .linkedTimerScreen(isPresented: $showingTimer)
    }

    private var eventTimerMenu: some View {
        let link = FeatureTimerLinks.event(occurrence, colorArgb: calendarStore.calendar(id: occurrence.event.calendarId)?.colorArgb ?? EventCalendar.personalArgb)
        return Menu {
            Button {
                FeatureTimerLinks.open(link, mode: .countdown, in: timerStore)
                showingTimer = true
            } label: {
                Label("Timer", systemImage: "timer")
            }
            Button {
                FeatureTimerLinks.open(link, mode: .stopwatch, in: timerStore)
                showingTimer = true
            } label: {
                Label("Stopwatch", systemImage: "stopwatch")
            }
        } label: {
            Label("Start Timer", systemImage: "timer")
        }
    }

    @ViewBuilder
    private var timeColumn: some View {
        let text = EventLabels.timeRange(occurrence, on: day)
        if occurrence.event.allDay || text == String(localized: "all-day") {
            Text("all-day").font(.subheadline).foregroundStyle(.secondary)
        } else if let day, !Calendar.current.isDate(occurrence.start, inSameDayAs: day) || !Calendar.current.isDate(occurrence.end, inSameDayAs: day) {
            Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        } else {
            VStack(alignment: .trailing, spacing: 2) {
                Text(EventLabels.time(occurrence.start)).font(.subheadline)
                if occurrence.end > occurrence.start {
                    Text(EventLabels.time(occurrence.end)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// URL from user text, adding https:// when the scheme is missing.
    static func link(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("://") { return URL(string: trimmed) }
        return URL(string: "https://" + trimmed)
    }
}

/// Reminder row used in the list and search screens.
struct CalendarReminderRow: View {
    @EnvironmentObject private var reminderStore: ReminderStore
    let ref: ReminderRef
    @Binding var sheet: CalendarSheet?
    var showsDate = false

    var body: some View {
        let r = ref.reminder
        let color = reminderStore.calendarColor(for: ref)
        HStack(spacing: 10) {
            Button {
                reminderStore.toggleCompleted(r.id)
            } label: {
                Image(systemName: r.completed ? "largecircle.fill.circle" : "circle")
                    .font(.title3)
                    .foregroundStyle(r.completed ? color : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(r.completed ? Text("Mark as incomplete") : Text("Mark as completed"))
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title)
                    .foregroundStyle(r.completed ? .secondary : .primary)
                if showsDate, let text = ReminderFormatting.dueText(r) {
                    Text(text).font(.subheadline).foregroundStyle(.secondary)
                } else if !r.notes.isEmpty {
                    Text(r.notes).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if !showsDate, r.timeEnabled, let due = r.dueAt {
                Text(EventLabels.time(due)).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { sheet = .editReminder(id: r.id) }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { reminderStore.deleteReminder(r.id) } label: { Label("Delete", systemImage: "trash") }
            Button { reminderStore.toggleFlag(r.id) } label: {
                Label(r.flagged ? "Unflag" : "Flag", systemImage: r.flagged ? "flag.slash" : "flag")
            }
            .tint(.orange)
        }
    }
}

/// User-created countdown occurrence shown alongside calendar events and reminders.
struct CalendarCountdownRow: View {
    let item: CountdownItem

    var body: some View {
        NavigationLink(value: CalendarRoute.countdown(id: item.id)) {
            CountdownItemRow(item: item, now: Date(), height: 64)
                .background(item.badgeColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Delete confirmation

/// Delete dialog for an occurrence: repeating events offer this / future / all (Android
/// MainActivity pendingDeleteCalendarEvent dialog).
struct CalendarDeleteConfirmation: ViewModifier {
    @EnvironmentObject private var calendarStore: CalendarStore
    @Binding var occurrence: EventOccurrence?
    var onDeleted: () -> Void = {}

    func body(content: Content) -> some View {
        content.confirmationDialog(
            occurrence?.event.isRepeating == true
                ? String(localized: "This is a repeating event.")
                : String(localized: "Are you sure you want to delete this event?"),
            isPresented: Binding(get: { occurrence != nil }, set: { if !$0 { occurrence = nil } }),
            titleVisibility: .visible,
            presenting: occurrence
        ) { occ in
            if occ.event.isRepeating {
                Button("Delete This Event Only", role: .destructive) {
                    calendarStore.deleteOccurrence(eventId: occ.event.id, occurrenceStart: occ.start)
                    onDeleted()
                }
                Button("Delete All Future Events", role: .destructive) {
                    calendarStore.deleteFutureOccurrences(eventId: occ.event.id, from: occ.start)
                    onDeleted()
                }
                Button("Delete All Events", role: .destructive) {
                    calendarStore.deleteEvent(id: occ.event.id)
                    onDeleted()
                }
            } else {
                Button("Delete Event", role: .destructive) {
                    calendarStore.deleteEvent(id: occ.event.id)
                    onDeleted()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

extension View {
    func calendarDeleteConfirmation(_ occurrence: Binding<EventOccurrence?>, onDeleted: @escaping () -> Void = {}) -> some View {
        modifier(CalendarDeleteConfirmation(occurrence: occurrence, onDeleted: onDeleted))
    }
}

// MARK: - Agenda list

/// Upcoming list (Android CalendarDayDisplay.List): the next 365 days grouped by date.
struct CalendarAgendaList: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore

    let startDate: Date
    @Binding var sheet: CalendarSheet?
    @State private var pendingDelete: EventOccurrence?

    private struct DaySection: Identifiable {
        let day: Date
        var occurrences: [EventOccurrence] = []
        var reminders: [ReminderRef] = []
        var countdowns: [CountdownItem] = []
        var id: Date { day }
    }

    var body: some View {
        let sections = buildSections()
        List {
            if sections.isEmpty {
                ContentUnavailableView(
                    "No Events or Reminders",
                    systemImage: "calendar",
                    description: Text("Events, dated reminders and countdowns in the next year appear here.")
                )
                .listRowBackground(Color.clear)
            }
            ForEach(sections) { section in
                Section {
                    ForEach(section.occurrences) { occ in
                        CalendarEventRow(occurrence: occ, day: section.day) { pendingDelete = $0 }
                    }
                    ForEach(section.countdowns) { item in
                        CalendarCountdownRow(item: item)
                    }
                    ForEach(section.reminders) { ref in
                        CalendarReminderRow(ref: ref, sheet: $sheet)
                    }
                } header: {
                    Text(ReminderFormatting.dayHeader(section.day))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Calendar.current.isDateInToday(section.day) ? CalendarColors.todayRed : Color.secondary)
                        .textCase(nil)
                }
            }
        }
        .listStyle(.insetGrouped)
        .calendarDeleteConfirmation($pendingDelete)
    }

    private func buildSections() -> [DaySection] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: min(startDate, Date()))
        let end = CalendarDateMath.addDays(365, to: start)
        var byDay: [Date: DaySection] = [:]
        for occ in calendarStore.occurrences(from: start, to: end) {
            var day = max(cal.startOfDay(for: occ.start), start)
            var count = 0
            repeat {
                byDay[day, default: DaySection(day: day)].occurrences.append(occ)
                day = CalendarDateMath.addDays(1, to: day)
                count += 1
            } while day < occ.end && day < end && count < 60
        }
        for ref in reminderStore.calendarReminders(from: start, to: end) {
            guard let due = ref.reminder.dueAt else { continue }
            let day = cal.startOfDay(for: due)
            byDay[day, default: DaySection(day: day)].reminders.append(ref)
        }
        for (day, items) in countdownStore.countdownsByDay(from: start, to: end) {
            byDay[day, default: DaySection(day: day)].countdowns.append(contentsOf: items)
        }
        return byDay.values.sorted { $0.day < $1.day }
    }
}

// MARK: - Search

/// Event and reminder search (port of Android CalendarEventSearch).
struct CalendarSearchView: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore

    @SceneStorage("calendar.searchQuery") private var query = ""
    @State private var isPresented = true
    @State private var sheet: CalendarSheet?
    @State private var pendingDelete: EventOccurrence?

    var body: some View {
        let events = calendarStore.search(query)
        let reminders = reminderStore.search(query)
        List {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                ContentUnavailableView("Search Events", systemImage: "magnifyingglass",
                                       description: Text("Search titles, locations and notes."))
                    .listRowBackground(Color.clear)
            } else if events.isEmpty && reminders.isEmpty {
                ContentUnavailableView.search(text: query)
                    .listRowBackground(Color.clear)
            }
            if !events.isEmpty {
                Section("Events") {
                    ForEach(events) { event in
                        let occ = searchOccurrence(event)
                        CalendarEventRow(occurrence: occ, showsDate: true) { pendingDelete = $0 }
                    }
                }
            }
            if !reminders.isEmpty {
                Section("Reminders") {
                    ForEach(reminders) { ref in
                        CalendarReminderRow(ref: ref, sheet: $sheet, showsDate: true)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, isPresented: $isPresented, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Events and Reminders"))
        .calendarDeleteConfirmation($pendingDelete)
        .calendarSheets($sheet)
    }

    /// Next upcoming occurrence of a repeating event, else its first one.
    private func searchOccurrence(_ event: CalendarEvent) -> EventOccurrence {
        if event.isRepeating, let next = EventRecurrence.nextStart(of: event, after: Date().addingTimeInterval(-1)) {
            return EventRecurrence.occurrence(of: event, startingAt: next)
        }
        return EventRecurrence.occurrence(of: event, startingAt: nil)
    }
}

#Preview("List") {
    NavigationStack {
        CalendarAgendaList(startDate: Date(), sheet: .constant(nil))
    }
    .environmentObject(CalendarStore(preview: true))
    .environmentObject(ReminderStore())
    .environmentObject(CountdownStore())
    .environmentObject(TimerStore())
}

#Preview("Search") {
    NavigationStack {
        CalendarSearchView()
    }
    .environmentObject(CalendarStore(preview: true))
    .environmentObject(ReminderStore())
    .environmentObject(CountdownStore())
    .environmentObject(TimerStore())
}
