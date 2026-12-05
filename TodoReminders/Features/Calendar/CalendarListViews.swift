import SwiftUI

// MARK: - Event row

/// List row for an event occurrence (port of Android CalendarEventRow): calendar color bar,
/// title, location and time, with swipe actions and a context menu.
struct CalendarEventRow: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.timerStoreRef) private var timerStore
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openCourse) private var openCourse
    @Environment(\.countdownStoreRef) private var countdownStore

    let occurrence: EventOccurrence
    /// Day the row is listed under (for "Starts…/Ends…" on multi-day events).
    var day: Date? = nil
    var showsDate = false
    let onDelete: (EventOccurrence) -> Void
    /// Android "Details" (swipe + menu header): opens the event editor.
    var onDetails: ((EventOccurrence) -> Void)? = nil
    /// Read-only subscriptions: opens the event sheet. With it set, a tap on a writable event turns
    /// the row into Android's inline edit card. Without it the row pushes details.
    var onOpen: ((EventOccurrence) -> Void)? = nil
    @State private var showingTimer = false

    /// Android CalendarEventRow inline card: editable title and notes, an info button and quick actions.
    @State private var isEditing = false
    @State private var draftTitle = ""
    @State private var draftNotes = ""
    @State private var presentingSheet = false
    @FocusState private var focus: EditField?
    @ObservedObject private var coordinator = InlineEditCoordinator.shared
    @State private var countdownDraft: CountdownDraft?
    /// Id of the prefilled countdown, kept past dismissal (`countdownDraft` is cleared first).
    @State private var pendingCountdownId: String?

    private enum EditField: Hashable { case title, notes }

    /// Per row: a repeating or multi-day event is listed under several days.
    private var inlineKey: String {
        "event:\(occurrence.event.id):\(occurrence.start.timeIntervalSince1970):\(day?.timeIntervalSince1970 ?? 0)"
    }
    /// Live copy, so the card and menus show edits made since the occurrence was built.
    private var liveEvent: CalendarEvent { calendarStore.event(id: occurrence.event.id) ?? occurrence.event }

    var body: some View {
        Group {
            if isEditing {
                editCard
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
            } else {
                displayRow
                    .transition(.opacity)
            }
        }
        .onChange(of: focus) { _, newFocus in
            // Android collapses the card when the keyboard goes away (scroll, tap elsewhere).
            guard isEditing, newFocus == nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if isEditing && focus == nil && !presentingSheet { finishEditing() }
            }
        }
        .onChange(of: coordinator.activeId) { _, active in
            if isEditing && active != inlineKey { finishEditing() }
        }
        .sheet(item: $countdownDraft, onDismiss: linkNewCountdown) { draft in
            CountdownItemEditor(original: nil, prefill: draft.item)
        }
    }

    private var displayRow: some View {
        let event = liveEvent
        let color = calendarStore.color(for: event)
        let readOnly = calendarStore.isReadOnly(event)
        // Android CalendarEventRow: no leading circle or colour bar; 17pt title, 14pt notes, then a
        // metadata line "● Calendar  9:00 – 10:00  ↻ Weekly  🔔  ⚑".
        return EventRowLink(occurrence: occurrence, onTap: tapAction(readOnly: readOnly)) {
            VStack(alignment: .leading, spacing: 3) {
                // Pixel skin: the title and notes are bitmap text that wraps like normal text (Android CalendarText).
                CalendarSkinText(event.title.isEmpty ? String(localized: "New Event") : event.title,
                                 color: .primary, size: 17, lines: 2)
                    .opacity(event.external?.removed == true || event.external?.isCanceled == true ? 0.45 : 1)
                if event.external?.removed == true {
                    Text(String(localized: "This event was deleted in \(String(localized: "Apple Calendar"))"))
                        .font(.system(size: 13))
                        .foregroundStyle(.orange)
                }
                if !event.notes.isEmpty {
                    CalendarSkinText(event.notes, color: .secondary, size: 14, lines: 2)
                }
                metadataLine(color: color)
                if !event.location.isEmpty {
                    Label(event.location, systemImage: "location")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        // Android CalendarEventRow left swipe: Details · Flag · Delete; a full swipe deletes.
        // Read-only subscriptions have no swipe.
        .swipeActions(edge: .trailing, allowsFullSwipe: !readOnly) {
            if !readOnly {
                Button(role: .destructive) { onDelete(occurrence) } label: { Label("Delete", systemImage: "trash") }
                Button { calendarStore.toggleFlag(eventId: event.id) } label: {
                    Label(event.flagged ? "Unstar" : "Star", systemImage: event.flagged ? "star.slash" : "star")
                }
                .tint(Color(argb: 0xFFFF9500))
                if let onDetails {
                    Button { onDetails(occurrence) } label: { Label("Details", systemImage: "info.circle") }
                        .tint(Color(argb: colorScheme == .dark ? 0xFF46454A : 0xFF8E8E93))
                }
            }
        }
        .appContextMenu {
            // Android menu header: Details · Flag · Share (.ics) · Delete.
            ControlGroup {
                if let onDetails {
                    Button { onDetails(occurrence) } label: { Label("Details", systemImage: "info.circle") }
                }
                if !readOnly {
                    Button { calendarStore.toggleFlag(eventId: event.id) } label: {
                        Label(event.flagged ? "Unstar" : "Star", systemImage: event.flagged ? "star.slash" : "star")
                    }
                }
                ShareLink(item: CalendarICSInterchange.document(name: event.title, events: [event]), preview: SharePreview(event.title)) {
                    Label("Share (.ics)", systemImage: "square.and.arrow.up")
                }
                if !readOnly {
                    ContextMenuDeleteButton { onDelete(occurrence) }
                }
            }
            if !readOnly {
                countdownMenu
            }
            eventTimerMenu
            // Android: a class event's menu adds Course info / Cancel / Move / Make-up.
            if let slot = event.courseSlot {
                let day = CourseDay.epochDay(occurrence.start)
                Section {
                    Button { openCourse(.detail(slot.courseId)) } label: { Label("Course Info", systemImage: "book") }
                    Button { openCourse(.reschedule(eventId: event.id, epochDay: day, mode: .cancel)) } label: {
                        Label("Cancel Class", systemImage: "calendar.badge.minus")
                    }
                    Button { openCourse(.reschedule(eventId: event.id, epochDay: day, mode: .move)) } label: {
                        Label("Move Class", systemImage: "arrow.triangle.swap")
                    }
                    Button { openCourse(.reschedule(eventId: event.id, epochDay: day, mode: .makeup)) } label: {
                        Label("Make-up Class", systemImage: "calendar.badge.plus")
                    }
                }
            }
            if let url = CalendarEventRow.link(event.url) {
                Button { openURL(url) } label: { Label("Open URL", systemImage: "safari") }
            }
        }
        .accessibilityElement(children: .combine)
        .linkedTimerScreen(isPresented: $showingTimer)
    }

    /// Tap: inline card for writable events in sheet-based lists, the read-only sheet for
    /// subscriptions, and a details push where the list gave no `onOpen`.
    private func tapAction(readOnly: Bool) -> (() -> Void)? {
        guard let onOpen else { return nil }
        if readOnly { return { onOpen(occurrence) } }
        return { beginEditing() }
    }

    // MARK: Inline edit card

    private var editCard: some View {
        let event = liveEvent
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                TextField("Title", text: $draftTitle)
                    .font(.system(size: 17))
                    .focused($focus, equals: .title)
                    .submitLabel(.done)
                    .onSubmit { finishEditing() }
                Button(action: openInfo) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 20))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.borderless)
                .tint(.primary)
                .accessibilityLabel(Text("Show Details"))
            }
            .padding(.horizontal, 16)

            VStack(alignment: .leading, spacing: 3) {
                TextField("Add Note", text: $draftNotes, axis: .vertical)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .lineLimit(1...6)
                    .focused($focus, equals: .notes)
                    .padding(.top, 2)
                metadataLine(color: calendarStore.color(for: event))
                if !event.location.isEmpty {
                    Label(event.location, systemImage: "location")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)

            EventQuickActionBar(
                event: event,
                apply: applyChange,
                openDetails: openInfo,
                presentingSheet: $presentingSheet
            )
        }
        .padding(.vertical, 10)
        .background { ListPixelCardBackground(fill: InlineEditCardStyle.background(colorScheme)) }
    }

    private func beginEditing() {
        let event = liveEvent
        draftTitle = event.title
        draftNotes = event.notes
        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { isEditing = true }
        coordinator.activeId = inlineKey
        // Focus the title. With a hardware keyboard iOS keeps the software keyboard hidden on its own.
        DispatchQueue.main.async { focus = .title }
    }

    /// Saves the title / notes and closes the card.
    private func finishEditing() {
        guard isEditing else { return }
        applyChange { _ in }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { isEditing = false }
        focus = nil
        if coordinator.activeId == inlineKey { coordinator.activeId = nil }
    }

    private func openInfo() {
        finishEditing()
        if let onDetails { onDetails(occurrence) } else { onOpen?(occurrence) }
    }

    /// Writes the typed title / notes plus `change` to the stored event. An emptied title keeps the old one.
    private func applyChange(_ change: (inout CalendarEvent) -> Void) {
        guard let stored = calendarStore.event(id: occurrence.event.id) else { return }
        var updated = stored
        if isEditing {
            let title = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { updated.title = title }
            updated.notes = draftNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        change(&updated)
        if updated != stored { calendarStore.saveEvent(updated) }
    }

    // MARK: Add to Countdown

    /// Same menu as a reminder's: New Countdown, or Link Countdown with the countdown list.
    private var countdownMenu: some View {
        let linked = liveEvent.countdownId.flatMap { id in countdownStore?.item(id: id)?.id }
        return Menu {
            Button {
                let item = prefilledCountdown()
                pendingCountdownId = item.id
                countdownDraft = CountdownDraft(item: item)
            } label: {
                Label("New Countdown", systemImage: "plus")
            }
            Menu {
                Button { setCountdown(nil) } label: {
                    if linked == nil { Label("None", systemImage: "checkmark") } else { Text("None") }
                }
                ForEach(countdownStore?.items ?? []) { item in
                    Button { setCountdown(item.id) } label: {
                        if linked == item.id {
                            Label(item.reminder.title, systemImage: "checkmark")
                        } else {
                            Text(item.reminder.title)
                        }
                    }
                }
            } label: {
                Label("Link Countdown", systemImage: "link")
            }
        } label: {
            Label("Add to Countdown", systemImage: "hourglass")
        }
    }

    private func setCountdown(_ countdownId: String?) {
        calendarStore.setCountdown(eventId: occurrence.event.id, countdownId: countdownId)
    }

    /// Countdown seeded from the event: title, notes and the occurrence's start.
    private func prefilledCountdown() -> CountdownItem {
        let e = liveEvent
        var seed = Reminder(title: e.title)
        seed.notes = e.notes
        seed.url = e.url
        seed.dateEnabled = true
        seed.timeEnabled = !e.allDay
        seed.timeZoneId = e.allDay ? TimeZone.current.identifier : (e.timeZoneId ?? TimeZone.current.identifier)
        seed.dueAt = occurrence.start
        if let rule = e.repeatRule, rule.isActive { seed.repeatRule = rule }
        return CountdownItem(reminder: seed)
    }

    /// Links the event once the prefilled countdown was actually saved.
    private func linkNewCountdown() {
        defer { pendingCountdownId = nil }
        guard let id = pendingCountdownId, countdownStore?.item(id: id) != nil else { return }
        setCountdown(id)
    }

    private var eventTimerMenu: some View {
        let link = FeatureTimerLinks.event(occurrence, colorArgb: calendarStore.calendar(id: occurrence.event.calendarId)?.colorArgb ?? EventCalendar.personalArgb)
        return Menu {
            Button {
                guard let timerStore else { return }
                FeatureTimerLinks.open(link, mode: .countdown, in: timerStore)
                showingTimer = true
            } label: {
                Label("Timer", systemImage: "timer")
            }
            Button {
                guard let timerStore else { return }
                FeatureTimerLinks.open(link, mode: .stopwatch, in: timerStore)
                showingTimer = true
            } label: {
                Label("Stopwatch", systemImage: "stopwatch")
            }
        } label: {
            Label("Start Timer", systemImage: "timer")
        }
    }

    private func metadataLine(color: Color) -> some View {
        let event = liveEvent
        let calendarName = calendarStore.calendar(id: event.calendarId)?.name ?? String(localized: "Calendar")
        let timeText: String = {
            if showsDate {
                return "\(occurrence.start.formatted(date: .abbreviated, time: .omitted))  \(EventLabels.timeRange(occurrence, on: day))"
            }
            return EventLabels.timeRange(occurrence, on: day)
        }()
        return HStack(spacing: 8) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(calendarName).lineLimit(1)
            }
            Text(timeText).lineLimit(1)
            if let repeatText = EventLabels.repeatText(event.repeatRule) {
                Label(repeatText, systemImage: "repeat")
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
            }
            if event.alertMinutes != nil {
                Image(systemName: "bell").font(.system(size: 13))
            }
            if event.flagged {
                Image(systemName: "star.fill").font(.system(size: 13)).foregroundStyle(.orange)
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(.secondary)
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
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        let r = ref.reminder
        let color = reminderStore.calendarColor(for: ref)
        HStack(spacing: 8) {
            Button {
                reminderStore.toggleCompleted(r.id)
            } label: {
                if isPixel {
                    // Android ReminderCircle in the pixel calendar: a notched check box in a 26 pt slot.
                    PixelCheckBox(isOn: r.completed, ring: r.completed ? color : Color.secondary.opacity(0.65),
                                  fill: color, cell: 2)
                        .frame(width: 26, height: 26)
                } else {
                    Image(systemName: r.completed ? "largecircle.fill.circle" : "circle")
                        .font(.title3)
                        .foregroundStyle(r.completed ? color : Color.secondary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(r.completed ? Text("Mark as incomplete") : Text("Mark as completed"))
            VStack(alignment: .leading, spacing: 2) {
                // Android DayReminderRow: 17pt title, one 14pt line of notes.
                CalendarSkinText(r.title, color: r.completed ? .secondary : .primary, size: 17)
                if showsDate, let text = ReminderFormatting.dueText(r) {
                    CalendarSkinText(text, color: .secondary, size: 14, lines: 1)
                } else if !r.notes.isEmpty {
                    CalendarSkinText(r.notes, color: .secondary, size: 14, lines: 1)
                }
            }
            Spacer(minLength: 8)
            if !showsDate, r.timeEnabled, let due = r.dueAt {
                Text(EventLabels.time(due)).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { sheet = .viewReminder(id: r.id) }
        // Android calendar reminder rows share the reminder swipe + long-press menu.
        .reminderRowActions(ref, leading: .none) { sheet = .editReminder(id: r.id) }
    }
}

/// Shared card surface for a countdown on calendar screens (Android CountdownCalendarCard).
struct CalendarCountdownCardContent: View {
    let item: CountdownItem
    var elevatedOnPlain: Bool = false

    @Environment(\.isPixel) private var isPixel
    @Environment(\.displayScale) private var scale

    var body: some View {
        let now = Date()
        if isPixel {
            let u = PixelMetrics.cell(2, scale: scale)
            CountdownItemRow(item: item, now: now)
                .background {
                    if CountdownCoverStore.url(for: item.imagePath) != nil {
                        CountdownRowBackground(item: item, ended: item.isEnded(now: now))
                    }
                }
                .padding(u * 2)
                .padding(.bottom, u)
                .background(PixelPanelBackground(style: .raised, shadow: true, shadowOpacity: 0.25))
                .contentShape(Rectangle())
        } else {
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            CountdownItemRow(item: item, now: now)
                .background { cardBackground(now: now) }
                .clipShape(shape)
                .contentShape(shape)
        }
    }

    @ViewBuilder
    private func cardBackground(now: Date) -> some View {
        if CountdownCoverStore.url(for: item.imagePath) != nil {
            CountdownRowBackground(item: item, ended: item.isEnded(now: now))
        } else if elevatedOnPlain {
            Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0x3A / 255, green: 0x3A / 255, blue: 0x3C / 255, alpha: 1)
                    : UIColor.secondarySystemBackground
            })
        } else {
            CountdownPalette.rowBackground
        }
    }
}

/// User-created countdown occurrence shown alongside calendar events and reminders.
struct CalendarCountdownRow: View {
    let item: CountdownItem
    /// Use elevated card contrast when placed directly on a plain white `.systemBackground` page.
    var elevatedOnPlain: Bool = false

    @Environment(\.openCalendarCountdown) private var openCountdown
    @Environment(\.zoomNamespace) private var zoom

    /// Android CountdownCalendarCard: tap opens the detail without a List disclosure chevron.
    var body: some View {
        Button {
            openCountdown?(item.id)
        } label: {
            CalendarCountdownCardContent(item: item, elevatedOnPlain: elevatedOnPlain)
        }
        .buttonStyle(.plain)
        .zoomSourceIfAvailable(id: CalendarRoute.countdown(id: item.id), in: zoom, cornerRadius: 18)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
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
            (occurrence?.event.isRepeating == true || occurrence?.event.external?.isRecurring == true)
                ? String(localized: "This is a repeating event.")
                : String(localized: "Are you sure you want to delete this event?"),
            isPresented: Binding(get: { occurrence != nil }, set: { if !$0 { occurrence = nil } }),
            titleVisibility: .visible,
            presenting: occurrence
        ) { occ in
            if occ.event.external?.isRecurring == true {
                Button("Delete This Event Only", role: .destructive) {
                    AppleCalendarSync.shared.delete(eventId: occ.event.id, scope: .thisEvent, in: calendarStore)
                    onDeleted()
                }
                Button("Delete This and Future Events", role: .destructive) {
                    AppleCalendarSync.shared.delete(eventId: occ.event.id, scope: .futureEvents, in: calendarStore)
                    onDeleted()
                }
                Button("Delete All Events", role: .destructive) {
                    AppleCalendarSync.shared.delete(eventId: occ.event.id, scope: .series, in: calendarStore)
                    onDeleted()
                }
            } else if occ.event.isRepeating {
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
    var todayRequest: Int = 0
    @Binding var sheet: CalendarSheet?
    @State private var pendingDelete: EventOccurrence?
    @Environment(\.isPixel) private var isPixel

    private struct DaySection: Identifiable {
        let day: Date
        var occurrences: [EventOccurrence] = []
        var reminders: [ReminderRef] = []
        var countdowns: [CountdownItem] = []
        var id: Date { day }
    }

    var body: some View {
        let sections = buildSections()
        ScrollViewReader { proxy in
            agendaList(sections)
                .calendarDeleteConfirmation($pendingDelete)
                .onChange(of: startDate) { _, _ in
                    if let first = sections.first { proxy.scrollTo(first.id, anchor: .top) }
                }
                .onChange(of: todayRequest) { _, _ in
                    if let first = sections.first {
                        withAnimation(.snappy) { proxy.scrollTo(first.id, anchor: .top) }
                    }
                }
        }
    }

    @ViewBuilder
    private func agendaList(_ sections: [DaySection]) -> some View {
        if isPixel {
            // Android pixel List display: plain rows on the page colour, bitmap date headers.
            agendaListBody(sections)
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .calendarPageBackground(ignoresSafeArea: true)
        } else {
            // Android CalendarDayDisplay.List: plain list on grouped page background so countdowns stand out as rounded cards.
            agendaListBody(sections)
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        }
    }

    private func agendaListBody(_ sections: [DaySection]) -> some View {
        List {
            if sections.isEmpty {
                if isPixel {
                    CalendarPixelLabel(String(localized: "No Events or Reminders"), color: .secondary, fontSize: 15)
                        .frame(maxWidth: .infinity)
                        .padding(20)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else {
                    ContentUnavailableView(
                        "No Events or Reminders",
                        systemImage: "calendar",
                        description: Text("Events, dated reminders and countdowns in the next year appear here.")
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }
            ForEach(sections) { section in
                Section {
                    // Android order: Countdowns first, then Events, then Reminders.
                    ForEach(section.countdowns) { item in
                        CalendarCountdownRow(item: item)
                    }
                    ForEach(section.occurrences) { occ in
                        CalendarEventRow(occurrence: occ, day: section.day) { pendingDelete = $0 } onDetails: { sheet = .editEvent(id: $0.event.id) } onOpen: { sheet = .viewEvent(id: $0.event.id) }
                            .listRowBackground(Color.clear)
                    }
                    ForEach(section.reminders) { ref in
                        CalendarReminderRow(ref: ref, sheet: $sheet)
                            .listRowBackground(Color.clear)
                    }
                } header: {
                    let headerColor = Calendar.current.isDateInToday(section.day) ? CalendarColors.todayRed : Color.secondary
                    Group {
                        if isPixel {
                            CalendarPixelLabel(ReminderFormatting.dayHeader(section.day), color: headerColor, fontSize: 15, fit: true)
                                .padding(.top, 14)
                                .padding(.bottom, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .calendarPageBackground()
                        } else {
                            Text(ReminderFormatting.dayHeader(section.day))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(headerColor)
                                .textCase(nil)
                        }
                    }
                    .id(section.id)
                }
            }
        }
    }

    private func buildSections() -> [DaySection] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: startDate)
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
        return byDay.values.map { section in
            var s = section
            s.occurrences.sort { a, b in
                if a.event.allDay != b.event.allDay { return a.event.allDay }
                return a.start < b.start
            }
            return s
        }.sorted { $0.day < $1.day }
    }
}

// MARK: - Search

/// Event and reminder search (port of Android CalendarEventSearch).
struct CalendarSearchView: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore

    @SceneStorage("calendar.searchQuery") private var query = ""
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: CalendarSheet?
    @State private var pendingDelete: EventOccurrence?

    var body: some View {
        let events = calendarStore.search(query)
        let reminders = reminderStore.search(query)
        List {
            // Android shows nothing until something is typed.
            if !query.trimmingCharacters(in: .whitespaces).isEmpty && events.isEmpty && reminders.isEmpty {
                ContentUnavailableView.search(text: query)
                    .listRowBackground(Color.clear)
            }
            if !events.isEmpty {
                Section("Events") {
                    ForEach(events) { event in
                        let occ = searchOccurrence(event)
                        CalendarEventRow(occurrence: occ, showsDate: true) { pendingDelete = $0 } onDetails: { sheet = .editEvent(id: $0.event.id) } onOpen: { sheet = .viewEvent(id: $0.event.id) }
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
        .listStyle(.plain)
        .safeAreaPadding(.bottom, 72)
        .scrollContentBackground(.hidden)
        .calendarPageBackground(ignoresSafeArea: true)
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        // Android: the calendar's search is the bottom search bar; closing it leaves search.
        .bottomSearchBar(isPresented: Binding(get: { true }, set: { if !$0 { dismiss() } }),
                         text: $query, prompt: "Events and Reminders")
        .chromeSuppressed(.calendar, "calendar-search", true)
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

/// Tap target of `CalendarEventRow`: runs `onTap` when set, otherwise pushes the details page.
private struct EventRowLink<Label: View>: View {
    let occurrence: EventOccurrence
    let onTap: (() -> Void)?
    @ViewBuilder let label: () -> Label

    var body: some View {
        if let onTap {
            Button(action: onTap) { label() }
                .buttonStyle(.plain)
        } else {
            NavigationLink(value: CalendarRoute.event(id: occurrence.event.id, occurrenceStart: occurrence.start)) {
                label()
            }
        }
    }
}
