import SwiftUI

// MARK: - Draft

/// Editable copy of an event (port of Android NewEventDraft).
struct CalendarEventDraft: Equatable {
    var title = ""
    var location = ""
    var allDay = false
    /// Timed: start instant. All-day: any time on the first day.
    var start: Date
    /// Timed: end instant. All-day: any time on the last (inclusive) day.
    var end: Date
    var timeZoneId: String? = nil
    var repeatRule: ReminderRepeatRule? = nil
    var travelTimeMinutes: Int? = nil
    var calendarId: String
    var alertMinutes: Int? = nil
    var extraAlertMinutes: [Int] = []
    var url = ""
    var notes = ""
    var imageUris: [String] = []

    var canSave: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// New event at `start` (default: next full hour today), one hour long.
    init(start: Date?, calendarId: String) {
        let cal = Calendar.current
        let s: Date
        if let start {
            s = start
        } else {
            let now = Date()
            s = cal.dateInterval(of: .hour, for: now)?.end ?? now.addingTimeInterval(3600)
        }
        self.start = s
        self.end = s.addingTimeInterval(3600)
        self.calendarId = calendarId
    }

    init(event e: CalendarEvent) {
        title = e.title
        location = e.location
        allDay = e.allDay
        start = e.startAt
        if e.allDay {
            end = EventRecurrence.spanDays(e).end
        } else {
            end = e.endAt
        }
        timeZoneId = e.timeZoneId
        repeatRule = e.repeatRule
        travelTimeMinutes = e.travelTimeMinutes
        calendarId = e.calendarId
        alertMinutes = e.alertMinutes
        extraAlertMinutes = e.extraAlertMinutes
        url = e.url
        notes = e.notes
        imageUris = e.imageUris
    }

    /// Port of NewEventDraft.toEvent(existing:).
    func makeEvent(existing: CalendarEvent?) -> CalendarEvent {
        let cal = Calendar.current
        let startAt: Date
        let endAt: Date
        if allDay {
            startAt = cal.startOfDay(for: start)
            let lastDay = max(cal.startOfDay(for: end), startAt)
            endAt = CalendarDateMath.addDays(1, to: lastDay)
        } else {
            startAt = start
            endAt = max(end, start)
        }
        var e = existing ?? CalendarEvent(calendarId: calendarId, title: title, startAt: startAt, endAt: endAt, allDay: allDay)
        e.calendarId = calendarId
        e.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        e.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        e.url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        e.imageUris = imageUris
        e.startAt = startAt
        e.endAt = endAt
        e.allDay = allDay
        e.timeZoneId = allDay ? nil : (timeZoneId ?? TimeZone.current.identifier)
        e.repeatRule = (repeatRule?.isActive ?? false) ? repeatRule : nil
        e.alertMinutes = alertMinutes
        var extras: [Int] = []
        if let alertMinutes {
            for m in extraAlertMinutes where m != alertMinutes && !extras.contains(m) { extras.append(m) }
        }
        e.extraAlertMinutes = Array(extras.prefix(eventMaxExtraAlerts))
        e.travelTimeMinutes = allDay ? nil : travelTimeMinutes
        let place = location.trimmingCharacters(in: .whitespacesAndNewlines)
        e.locationEnabled = !place.isEmpty
        e.locationPreset = place.isEmpty ? .none : .custom
        e.locationName = place
        return e
    }
}

// MARK: - Editor

/// New / Edit Event sheet (port of Android NewEventContent) as a native Form.
struct CalendarEventEditorView: View {
    enum Mode {
        case new(start: Date?)
        case edit(eventId: String)
    }

    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.dismiss) private var dismiss

    let mode: Mode
    /// Android `lockUntilEdit`: a calendar tap opens the event read-only ("Event"); "Edit" unlocks it.
    let lockUntilEdit: Bool
    @State private var locked: Bool
    @State private var draft: CalendarEventDraft
    @State private var baseline: CalendarEventDraft?
    @State private var loaded = false
    @State private var confirmDiscard = false
    @State private var pendingDelete: EventOccurrence?
    @State private var importingImages = false
    @State private var askScope = false

    init(mode: Mode, lockUntilEdit: Bool = false) {
        self.mode = mode
        self.lockUntilEdit = lockUntilEdit
        _locked = State(initialValue: lockUntilEdit)
        let start: Date?
        if case .new(let s) = mode { start = s } else { start = nil }
        _draft = State(initialValue: CalendarEventDraft(start: start, calendarId: EventCalendar.personalId))
    }

    private var existing: CalendarEvent? {
        if case .edit(let id) = mode { return calendarStore.event(id: id) }
        return nil
    }

    private var isNew: Bool { if case .new = mode { return true } else { return false } }

    private var hasChanges: Bool {
        if let baseline { return baseline != draft }
        return !draft.title.isEmpty || !draft.location.isEmpty || !draft.notes.isEmpty || !draft.url.isEmpty
            || draft.repeatRule != nil || draft.alertMinutes != nil || draft.allDay
    }

    var body: some View {
        NavigationStack {
            AppForm {
                // Android NewEventContent order: Title → Starts / Ends / All-day / Repeat → Location
                // → Options (Calendar, Alert, Travel Time) → Details (Notes, URL).
                Group {
                    Section {
                        TextField("Title", text: $draft.title)
                            .font(.body)
                    }.pixelFormSection()

                    Section {
                        DatePicker("Starts", selection: $draft.start,
                                   displayedComponents: draft.allDay ? [.date] : [.date, .hourAndMinute])
                        DatePicker("Ends", selection: $draft.end,
                                   in: endRangeStart...,
                                   displayedComponents: draft.allDay ? [.date] : [.date, .hourAndMinute])
                        Toggle("All-day", isOn: $draft.allDay)
                        if let link = existing?.external, link.isRecurring {
                            // Apple keeps the repeat of its own series; it is changed in Apple Calendar.
                            LabeledContent("Repeat", value: EventLabels.repeatText(link.seriesRule) ?? String(localized: "Custom"))
                        } else {
                            NavigationLink {
                                RepeatPickerView(rule: $draft.repeatRule, startDate: draft.start)
                            } label: {
                                LabeledContent("Repeat", value: EventLabels.repeatText(draft.repeatRule) ?? String(localized: "Never"))
                            }
                        }
                        if draft.repeatRule?.isActive == true && existing?.external?.isRecurring != true {
                            Picker("End Repeat", selection: endRepeatType) {
                                Text("Never").tag(RepeatEndType.never)
                                Text("On Date").tag(RepeatEndType.onDate)
                            }
                            if draft.repeatRule?.endType == .onDate {
                                DatePicker("End Date", selection: endRepeatDate, in: Calendar.current.startOfDay(for: draft.start)..., displayedComponents: .date)
                            }
                        }
                    }.pixelFormSection()
                    .environment(\.timeZone, editingTimeZone)

                    Section {
                        TextField("Location or Video Call", text: $draft.location)
                    } header: {
                        Text("Location")
                    }.pixelFormSection()

                    Section {
                        Picker(selection: $draft.calendarId) {
                            ForEach(calendarStore.writableCalendars) { cal in
                                HStack {
                                    CalendarColorDot(color: cal.color)
                                    Text(cal.name)
                                }
                                .tag(cal.id)
                            }
                        } label: {
                            Text("Calendar")
                        }
                        .pickerStyle(.navigationLink)
                        Picker("Alert", selection: $draft.alertMinutes) {
                            ForEach(EventLabels.alertOptions, id: \.self) { m in
                                Text(EventLabels.alert(m)).tag(m)
                            }
                        }
                        if draft.alertMinutes != nil {
                            ForEach(0..<min(draft.extraAlertMinutes.count + 1, eventMaxExtraAlerts), id: \.self) { index in
                                Picker(extraAlertTitle(index), selection: extraAlertBinding(index)) {
                                    ForEach(EventLabels.alertOptions, id: \.self) { m in
                                        Text(EventLabels.alert(m)).tag(m)
                                    }
                                }
                            }
                        }
                        if !draft.allDay {
                            Picker("Travel Time", selection: $draft.travelTimeMinutes) {
                                ForEach(EventLabels.travelOptions, id: \.self) { m in
                                    Text(EventLabels.travel(m)).tag(m)
                                }
                            }
                        }
                    } header: {
                        Text("Options")
                    }.pixelFormSection()

                    Section {
                        TextField("Notes", text: $draft.notes, axis: .vertical)
                            .lineLimit(3...12)
                        TextField("URL", text: $draft.url)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text("Details")
                    }.pixelFormSection()
                }
                .disabled(locked)

                if !locked || !draft.imageUris.isEmpty {
                    ReminderImagesSection(imageUris: $draft.imageUris, allowsEditing: !locked) {
                        importingImages = $0
                    }
                }

                if !isNew, let existing, !calendarStore.isReadOnly(existing) {
                    Section {
                        Button("Delete Event", role: .destructive) {
                            pendingDelete = EventRecurrence.occurrence(of: existing, startingAt: nil)
                        }
                        .frame(maxWidth: .infinity)
                        .disabled(importingImages)
                    }.pixelFormSection()
                }
            }
            .navigationTitle(isNew ? Text("New Event") : locked ? Text("Event") : Text("Edit Event"))
            .menusPixelPage()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if hasChanges { confirmDiscard = true } else { dismiss() }
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                    .tint(.primary)
                    .keyboardShortcut(.cancelAction)
                    .disabled(importingImages)
                    .discardChangesPopover(isPresented: $confirmDiscard) { dismiss() }
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    if locked {
                        Button("Edit") {
                            withAnimation(.snappy) { locked = false }
                        }
                    } else {
                        Button(action: save) {
                            Image(systemName: "checkmark")
                        }
                        #if targetEnvironment(macCatalyst)
                        .keyboardShortcut(.return, modifiers: .command)
                        #endif
                            .appConfirmationButton()
                        .disabled(!draft.canSave || importingImages)
                        .accessibilityLabel(isNew ? Text("Add") : Text("Done"))
                    }
                }
                .pixelHidesGlass()
            }
            .calendarDeleteConfirmation($pendingDelete) { dismiss() }
            .confirmationDialog("This is a repeating event.", isPresented: $askScope, titleVisibility: .visible) {
                Button("Save for This Event Only") { saveApple(.thisEvent) }
                Button("Save for Future Events") { saveApple(.futureEvents) }
                Button("Save for All Events") { saveApple(.series) }
                Button("Cancel", role: .cancel) {}
            }
            .onChange(of: draft.start) { oldStart, newStart in
                adjustEnd(oldStart: oldStart, newStart: newStart)
            }
            .onChange(of: draft.allDay) { _, isAllDay in
                adjustForAllDay(isAllDay)
            }
            .onAppear(perform: load)
        }
        .interactiveDismissDisabled(hasChanges || importingImages)
    }

    // MARK: Bindings

    private var endRangeStart: Date {
        draft.allDay ? Calendar.current.startOfDay(for: draft.start) : draft.start
    }

    private var editingTimeZone: TimeZone {
        guard !draft.allDay, let id = draft.timeZoneId, let tz = TimeZone(identifier: id) else { return .current }
        return tz
    }

    private var endRepeatType: Binding<RepeatEndType> {
        Binding {
            draft.repeatRule?.endType ?? .never
        } set: { type in
            guard var rule = draft.repeatRule else { return }
            rule.endType = type
            if type == .onDate {
                if rule.endDateEpochDay == nil {
                    let monthLater = Calendar.current.date(byAdding: .month, value: 1, to: draft.start) ?? draft.start
                    rule.endDateEpochDay = RepeatEngine.epochDay(for: monthLater, in: .current)
                }
            } else {
                rule.endDateEpochDay = nil
            }
            draft.repeatRule = rule
        }
    }

    private var endRepeatDate: Binding<Date> {
        Binding {
            guard let day = draft.repeatRule?.endDateEpochDay else { return draft.start }
            return RepeatEngine.date(fromEpochDay: day, in: .current)
        } set: { date in
            guard var rule = draft.repeatRule else { return }
            rule.endDateEpochDay = RepeatEngine.epochDay(for: date, in: .current)
            draft.repeatRule = rule
        }
    }

    private func extraAlertTitle(_ index: Int) -> String {
        switch index {
        case 0: String(localized: "Second Alert")
        case 1: String(localized: "Third Alert")
        default: String(localized: "Fourth Alert")
        }
    }

    /// Index past the end reads as "None"; picking "None" removes that alert.
    private func extraAlertBinding(_ index: Int) -> Binding<Int?> {
        Binding {
            index < draft.extraAlertMinutes.count ? draft.extraAlertMinutes[index] : nil
        } set: { value in
            if let value {
                if index < draft.extraAlertMinutes.count {
                    draft.extraAlertMinutes[index] = value
                } else {
                    draft.extraAlertMinutes.append(value)
                }
            } else if index < draft.extraAlertMinutes.count {
                draft.extraAlertMinutes.remove(at: index)
            }
        }
    }

    // MARK: Actions

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let existing {
            draft = CalendarEventDraft(event: existing)
            baseline = draft
        } else {
            draft.calendarId = calendarStore.defaultCalendarId
        }
    }

    /// Android withStartUpdated: keep the end after the start, preserving the duration.
    private func adjustEnd(oldStart: Date, newStart: Date) {
        let cal = Calendar.current
        if draft.allDay {
            if cal.startOfDay(for: draft.end) < cal.startOfDay(for: newStart) { draft.end = newStart }
        } else if draft.end <= newStart {
            let duration = max(draft.end.timeIntervalSince(oldStart), 3600)
            draft.end = newStart.addingTimeInterval(duration)
        }
    }

    /// Leaving all-day on a midnight start moves the event to 9:00–10:00 like a fresh event.
    private func adjustForAllDay(_ isAllDay: Bool) {
        guard !isAllDay else { return }
        let cal = Calendar.current
        if cal.startOfDay(for: draft.start) == draft.start {
            let s = cal.date(bySettingHour: 9, minute: 0, second: 0, of: draft.start) ?? draft.start
            let endDay = max(cal.startOfDay(for: draft.end), cal.startOfDay(for: s))
            draft.start = s
            draft.end = cal.date(bySettingHour: 10, minute: 0, second: 0, of: endDay) ?? s.addingTimeInterval(3600)
        }
        if draft.end <= draft.start { draft.end = draft.start.addingTimeInterval(3600) }
    }

    private func save() {
        guard draft.canSave, !importingImages else { return }
        if existing?.external?.isRecurring == true, hasChanges, calendarStore.calendar(id: draft.calendarId)?.isExternal == true {
            askScope = true
            return
        }
        calendarStore.saveEvent(draft.makeEvent(existing: existing))
        dismiss()
    }

    private func saveApple(_ scope: AppleCalendarSync.Scope) {
        AppleCalendarSync.shared.save(draft.makeEvent(existing: existing), scope: scope, in: calendarStore)
        dismiss()
    }
}

// MARK: - Detail

/// Event details (Apple Calendar "Event Details"): when, repeat, calendar, alerts, URL, notes.
struct CalendarEventDetailView: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var timerStore: TimerStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let eventId: String
    let occurrenceStart: Date

    @State private var sheet: CalendarSheet?
    @State private var pendingDelete: EventOccurrence?
    @State private var showingTimer = false

    var body: some View {
        Group {
            if let event = calendarStore.event(id: eventId) {
                content(event)
            } else {
                ContentUnavailableView("Event Deleted", systemImage: "calendar.badge.minus")
            }
        }
        .navigationTitle("Event Details")
        .menusPixelPage(title: "Event Details")
        .navigationBarTitleDisplayMode(.inline)
        .calendarSheets($sheet)
        .calendarDeleteConfirmation($pendingDelete) { dismiss() }
        .linkedTimerScreen(isPresented: $showingTimer)
    }

    private func eventTimerMenu(_ occurrence: EventOccurrence) -> some View {
        let link = FeatureTimerLinks.event(occurrence, colorArgb: calendarStore.calendar(id: occurrence.event.calendarId)?.colorArgb ?? EventCalendar.personalArgb)
        return AppMenu {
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
    private func content(_ event: CalendarEvent) -> some View {
        let occ = EventRecurrence.occurrence(of: event, startingAt: event.isRepeating ? occurrenceStart : nil)
        let calendar = calendarStore.calendar(id: event.calendarId)
        let readOnly = calendarStore.isReadOnly(event)
        let lines = EventLabels.detailLines(occ)
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(event.title.isEmpty ? String(localized: "New Event") : event.title)
                            .font(.title2.weight(.bold))
                            .strikethrough(event.external?.removed == true || event.external?.isCanceled == true)
                        if event.flagged {
                            Image(systemName: "star.fill").foregroundStyle(.orange)
                        }
                    }
                    if !event.location.isEmpty {
                        Text(event.location).foregroundStyle(.secondary)
                    }
                    Text(lines.0).padding(.top, 4)
                    if let second = lines.1 { Text(second) }
                    if let repeatText = EventLabels.repeatText(event.repeatRule ?? event.external?.seriesRule) {
                        Text(repeatText).foregroundStyle(.secondary)
                    }
                    if event.external?.isCanceled == true {
                        Text("Canceled").foregroundStyle(.secondary)
                    }
                    if let travel = event.travelTimeMinutes {
                        Text("Travel Time: \(EventLabels.travel(travel))").foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }.pixelFormSection()

            if let link = event.external, link.removed {
                AppleRemovedEventSection(event: event, appName: String(localized: "Apple Calendar")) { dismiss() }
            }

            if let link = event.external, !link.attendees.isEmpty {
                AppleAttendeesSection(link: link)
            }

            Section {
                LabeledContent("Calendar") {
                    HStack(spacing: 6) {
                        CalendarColorDot(color: calendar?.color ?? .gray)
                        Text(calendar?.name ?? "")
                    }
                }
                if let showAs = event.external?.availabilityTitle {
                    LabeledContent("Show As", value: showAs)
                }
                let alerts = event.allAlertMinutes
                if alerts.isEmpty {
                    LabeledContent("Alert", value: String(localized: "None"))
                } else {
                    ForEach(Array(alerts.enumerated()), id: \.offset) { index, minutes in
                        LabeledContent(index == 0 ? String(localized: "Alert") : String(localized: "Second Alert"),
                                       value: EventLabels.alert(minutes))
                    }
                }
            }.pixelFormSection()

            if let url = CalendarEventRow.link(event.url) {
                Section("URL") {
                    Button(event.url) { openURL(url) }
                        .lineLimit(2)
                }.pixelFormSection()
            }

            if !event.notes.isEmpty {
                Section("Notes") {
                    Text(event.notes)
                        .textSelection(.enabled)
                }.pixelFormSection()
            }

            if !event.imageUris.isEmpty {
                ReminderImagesSection(imageUris: .constant(event.imageUris), allowsEditing: false)
            }

            if !readOnly {
                Section {
                    Button(role: .destructive) {
                        pendingDelete = occ
                    } label: {
                        Text("Delete Event").frame(maxWidth: .infinity)
                    }
                }.pixelFormSection()
            } else if let calendar, event.external?.removed != true {
                Section {
                } footer: {
                    if calendar.isSubscription {
                        Text("Events in “\(calendar.name)” are read-only and updated by the subscription.")
                    } else if calendar.externalSource?.allowsItemChanges == false {
                        Text("Events in “\(calendar.name)” can only be viewed in Chrono.")
                    } else {
                        Text("Apple Calendar is connected read only. Change this in Settings → Apple Integration.")
                    }
                }.pixelFormSection()
            }
        }
        .appGroupedListStyle()
        .toolbar {
            if !readOnly {
                AppToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Edit") { sheet = .editEvent(id: event.id) }.tint(.primary)
                }
                .pixelHidesGlass()
                #if compiler(>=6.2)
                if #available(iOS 26.0, *) {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                #endif
            }
            AppToolbarItemGroup(placement: .topBarTrailing) {
                AppMenu {
                    AppMenuShareLink(item: CalendarICSInterchange.document(name: event.title, events: [event])) {
                        Label("Share (.ics)", systemImage: "square.and.arrow.up")
                    }
                    AppMenuDivider()
                    eventTimerMenu(occ)
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .tint(.primary)
                .accessibilityLabel(Text("Share and Timer"))
            }
            .pixelHidesGlass()
        }
    }
}

#Preview("New Event") {
    CalendarEventEditorView(mode: .new(start: nil))
        .environmentObject(CalendarStore(preview: true))
}

#Preview("Details") {
    let store = CalendarStore(preview: true)
    let event = store.events[0]
    return NavigationStack {
        CalendarEventDetailView(eventId: event.id, occurrenceStart: event.startAt)
    }
    .environmentObject(store)
    .environmentObject(ReminderStore())
    .environmentObject(TimerStore())
}
