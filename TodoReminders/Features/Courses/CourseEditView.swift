import SwiftUI

// Port of Android CourseEditPage + SlotEditor: course name/teacher/notes/colour/term and one or more
// class times, each with weekdays, periods (or custom times), weeks, classroom and per-week rooms.

// MARK: - Shared rows

/// Minutes of the day as a Date for DatePicker(.hourAndMinute).
func courseMinuteBinding(_ get: @escaping () -> Int, _ set: @escaping (Int) -> Void) -> Binding<Date> {
    Binding(get: { CourseDay.time(CourseDay.today, minute: get()) },
            set: { set(CourseDay.minuteOfDay($0)) })
}

/// Keep the app's language and region while making course time controls use 00–23.
private struct Course24HourTime: ViewModifier {
    @Environment(\.locale) private var locale

    private var timeLocale: Locale {
        var components = Locale.Components(identifier: locale.identifier)
        components.hourCycle = .zeroToTwentyThree
        return Locale(components: components)
    }

    func body(content: Content) -> some View {
        content.environment(\.locale, timeLocale)
    }
}

extension View {
    func course24HourTime() -> some View { modifier(Course24HourTime()) }
}

struct CourseStepRow: View {
    let title: LocalizedStringKey
    let valueText: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            CoursePixelStepper(title: title, valueText: valueText, value: $value, range: range)
        } else {
            Stepper(value: $value, in: range) {
                LabeledContent(title) { Text(valueText).monospacedDigit() }
            }
        }
    }
}

/// Seven toggleable weekday circles (ISO 1 = Mon … 7 = Sun).
struct CourseWeekdayChips: View {
    let selected: Set<Int>
    let onToggle: (Int) -> Void

    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { day in
                let on = selected.contains(day)
                Button { onToggle(day) } label: {
                    Text(courseWeekdayNarrow(day))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(on ? (isPixel ? px.onAccent : Color.white) : (isPixel ? px.ink : Color.primary))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background { if !isPixel { Circle().fill(on ? Color.accentColor : Color.secondary.opacity(0.12)) } }
                }
                .buttonStyle(CourseControlButtonStyle(selected: on))
                .accessibilityLabel(Text(courseWeekdayShort(day)))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

struct CourseChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? (isPixel ? px.onAccent : Color.white) : (isPixel ? px.ink : Color.primary))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background { if !isPixel { Capsule().fill(selected ? Color.accentColor : Color.secondary.opacity(0.12)) } }
        }
        .buttonStyle(CourseControlButtonStyle(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Slot editor

enum CourseSlotVerb {
    case classes, moved, makeup
}

/// Rows for one class time, meant to sit inside a List Section. `weekdays` switches the weekday
/// row to multi-select (new class times and make-ups); otherwise it picks `slot.weekday`.
struct CourseSlotEditor: View {
    @Binding var slot: CourseSlot
    let book: CourseBook
    let term: CourseTerm?
    var showWeeks = true
    var weekdays: Binding<Set<Int>>? = nil

    @State private var weeksInput = ""
    @State private var ruleInputs: [Int: String] = [:]

    var body: some View {
        let periodCount = max(book.bell.periods.count, slot.periodEnd, 1)
        let maxWeek = max(term?.weekCount ?? 30, slot.endWeek)
        if let weekdays {
            CourseWeekdayChips(selected: weekdays.wrappedValue) { day in
                var next = weekdays.wrappedValue
                if next.contains(day) { next.remove(day) } else { next.insert(day) }
                guard !next.isEmpty else { return }
                weekdays.wrappedValue = next
                slot.weekday = next.min() ?? slot.weekday
            }
        } else {
            CourseWeekdayChips(selected: [slot.weekday]) { slot.weekday = $0 }
        }
        Toggle("Use periods", isOn: Binding(get: { slot.usesPeriods }, set: { on in
            if on {
                slot.periodStart = max(slot.periodStart, 1)
                slot.periodEnd = max(slot.periodEnd, slot.periodStart)
            } else {
                let (s, e) = slot.minutes(book.bell)
                slot.customStart = s; slot.customEnd = e
                slot.periodStart = 0; slot.periodEnd = 0
            }
        }))
        if slot.usesPeriods {
            let (s, e) = slot.minutes(book.bell)
            CourseStepRow(title: "From", valueText: String(localized: "Period \(slot.periodStart)") + " · " + minuteText(s),
                          value: Binding(get: { slot.periodStart }, set: { slot.periodStart = $0; slot.periodEnd = max($0, slot.periodEnd) }),
                          range: 1...periodCount)
            CourseStepRow(title: "To", valueText: String(localized: "Period \(slot.periodEnd)") + " · " + minuteText(e),
                          value: $slot.periodEnd, range: slot.periodStart...periodCount)
        } else {
            DatePicker("Starts", selection: courseMinuteBinding({ slot.customStart }, { m in
                let length = max(slot.customEnd - slot.customStart, 5)
                slot.customStart = m
                slot.customEnd = min(m + length, 24 * 60 - 1)
            }), displayedComponents: .hourAndMinute)
            .course24HourTime()
            DatePicker("Ends", selection: courseMinuteBinding({ slot.customEnd }, { m in
                slot.customEnd = min(max(m, slot.customStart + 5), 24 * 60 - 1)
            }), displayedComponents: .hourAndMinute)
            .course24HourTime()
        }
        if showWeeks {
            CourseStepRow(title: "From week", valueText: String(localized: "Week \(slot.startWeek)"),
                          value: Binding(get: { slot.startWeek }, set: { slot.startWeek = $0; slot.endWeek = max($0, slot.endWeek) }),
                          range: 1...maxWeek)
            CourseStepRow(title: "To week", valueText: String(localized: "Week \(slot.endWeek)"),
                          value: $slot.endWeek, range: slot.startWeek...maxWeek)
            CourseSegmentedPicker("Weeks", options: WeekPattern.allCases.map { ($0, $0.title) }, selection: $slot.weekPattern)
            Toggle("Specific weeks", isOn: Binding(get: { slot.specificWeeks != nil }, set: { on in
                if on {
                    let weeks = Set((slot.startWeek...min(slot.endWeek, maxWeek)).filter { slot.weekPattern.matches($0) })
                    weeksInput = formatWeekList(weeks)
                    slot.specificWeeks = weeks
                } else {
                    weeksInput = ""
                    slot.specificWeeks = nil
                }
            }))
            if slot.specificWeeks != nil {
                TextField("Weeks, e.g. 1,3,5-8", text: Binding(get: {
                    weeksInput.isEmpty ? formatWeekList(slot.specificWeeks ?? []) : weeksInput
                }, set: {
                    weeksInput = $0
                    slot.specificWeeks = parseWeekList($0, max: 60)
                }))
                .keyboardType(.numbersAndPunctuation)
            }
        }
        TextField("Building", text: $slot.building)
        TextField("Room number", text: $slot.room)
        if showWeeks {
            ForEach(Array(slot.roomRules.indices), id: \.self) { i in
                HStack {
                    Text("Different room \(i + 1)").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Remove", role: .destructive) {
                        slot.roomRules.remove(at: i)
                        ruleInputs = [:]
                    }
                    .font(.footnote)
                    .buttonStyle(.borderless)
                }
                TextField("Weeks, e.g. 9-16 or 1,3,5", text: Binding(
                    get: { ruleInputs[i] ?? (slot.roomRules.indices.contains(i) ? formatWeekList(slot.roomRules[i].weeks) : "") },
                    set: { text in
                        ruleInputs[i] = text
                        if slot.roomRules.indices.contains(i) { slot.roomRules[i].weeks = parseWeekList(text, max: maxWeek) }
                    }))
                    .keyboardType(.numbersAndPunctuation)
                TextField("Building", text: Binding(get: { slot.roomRules.indices.contains(i) ? slot.roomRules[i].building : "" },
                                                    set: { if slot.roomRules.indices.contains(i) { slot.roomRules[i].building = $0 } }))
                TextField("Room number", text: Binding(get: { slot.roomRules.indices.contains(i) ? slot.roomRules[i].room : "" },
                                                       set: { if slot.roomRules.indices.contains(i) { slot.roomRules[i].room = $0 } }))
            }
            Button {
                slot.roomRules.append(RoomRule(weeks: [], building: slot.building, room: ""))
            } label: {
                Label("Different room some weeks", systemImage: "plus")
            }
        }
    }
}

/// "12 classes · first on Mon, Mar 2 · 2 conflict with events" under a class time.
struct CourseSlotSummary: View {
    let slot: CourseSlot
    let book: CourseBook
    let term: CourseTerm?
    var weekdays: Set<Int>? = nil
    var excluding: Set<String> = []
    var verb: CourseSlotVerb = .classes

    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore

    var body: some View {
        if let term {
            let days = weekdays ?? [slot.weekday]
            let meetings = slot.meetingWeeks(term).flatMap { week in days.map { term.dateOf(week: week, isoWeekday: $0) } }
                .filter { !term.isBreak($0) && !slot.cancelled.contains($0) }
                .sorted()
            if let first = meetings.first {
                let (s, e) = slot.minutes(book.bell)
                let overlaps = meetings.map { day in
                    (day, classOverlap(start: CourseDay.time(day, minute: s), end: CourseDay.time(day, minute: e),
                                       events: calendarStore.events, reminders: reminderStore, excluding: excluding))
                }
                let conflicts = overlaps.filter { !$0.1.eventTitles.isEmpty }
                let withReminders = overlaps.filter { $0.1.reminderCount > 0 }.count
                let count = meetings.count
                var parts: [String] = [
                    {
                        switch verb {
                        case .classes: String(localized: "\(count) classes")
                        case .moved: String(localized: "\(count) moved classes")
                        case .makeup: String(localized: "\(count) make-up classes")
                        }
                    }(),
                    String(localized: "first on \(CourseDay.label(first))"),
                ]
                if !conflicts.isEmpty { parts.append(String(localized: "\(conflicts.count) conflict with events")) }
                if withReminders > 0 { parts.append(String(localized: "\(withReminders) share time with reminders")) }
                var lines = [parts.joined(separator: " · ")]
                for (day, overlap) in conflicts.prefix(5) {
                    let names = overlap.eventTitles.map { "“\($0.isEmpty ? String(localized: "Untitled") : $0)”" }.joined(separator: ", ")
                    lines.append(String(localized: "\(CourseDay.label(day)): conflicts with \(names)"))
                }
                if conflicts.count > 5 { lines.append(String(localized: "…and \(conflicts.count - 5) more")) }
                return AnyView(Text(lines.joined(separator: "\n")).foregroundStyle(conflicts.isEmpty ? Color.secondary : Color.orange))
            } else {
                return AnyView(Text("No classes in these weeks.").foregroundStyle(.red))
            }
        }
        return AnyView(EmptyView())
    }
}

// MARK: - Course editor

private struct SlotDraft: Identifiable, Equatable {
    var id = UUID().uuidString
    var eventId: String?
    var slot: CourseSlot
    var weekdays: Set<Int>
}

struct CourseEditView: View {
    let courseId: String?
    let weekday: Int
    let periodStart: Int
    let periodEnd: Int
    var onDeleted: (String) -> Void = { _ in }

    @EnvironmentObject private var courseStore: CourseStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.dismiss) private var dismiss

    @State private var loaded = false
    @State private var draftId = UUID().uuidString
    @State private var name = ""
    @State private var teacher = ""
    @State private var notes = ""
    @State private var color: UInt32 = courseColorChoices[0]
    @State private var termId: String?
    @State private var slots: [SlotDraft] = []
    /// nil = pick from the course name.
    @State private var icon: String?
    @State private var original: (String, String, String, UInt32, String?, [SlotDraft], String?)?
    @State private var confirmDelete = false
    @State private var confirmDiscard = false

    private var existing: Course? { courseStore.book.course(courseId) }

    private var hasChanges: Bool {
        guard let o = original else { return false }
        return o.0 != name || o.1 != teacher || o.2 != notes || o.3 != color || o.4 != termId || o.5 != slots || o.6 != icon
    }

    private var canSave: Bool {
        guard let term = courseStore.book.term(termId) else { return false }
        return !slots.isEmpty && !slots.contains { $0.weekdays.isEmpty || $0.slot.meetingWeeks(term).isEmpty }
    }

    var body: some View {
        let book = courseStore.book
        let term = book.term(termId)
        AppForm {
            Section {
                TextField("Course name", text: $name)
                TextField("Teacher", text: $teacher)
                TextField("Notes", text: $notes, axis: .vertical)
            }.pixelFormSection()
            Section {
                UnifiedColorPickerRows(argb: $color)
            } header: {
                Text("Colour")
            }.pixelFormSection()
            iconSection
            if book.terms.count > 1 {
                Section("Term") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(book.terms) { t in
                                CourseChip(title: t.name, selected: t.id == termId) { termId = t.id }
                            }
                        }
                    }
                }.pixelFormSection()
            }
            ForEach($slots) { $draft in
                let index = slots.firstIndex { $0.id == draft.id } ?? 0
                Section {
                    CourseSlotEditor(slot: $draft.slot, book: book, term: term, weekdays: $draft.weekdays)
                    if slots.count > 1 {
                        Button("Remove this class time", role: .destructive) {
                            slots.removeAll { $0.id == draft.id }
                        }
                    }
                } header: {
                    Text(slots.count > 1 ? String(localized: "Class time \(index + 1)") : String(localized: "Class time"))
                } footer: {
                    CourseSlotSummary(slot: draft.slot, book: book, term: term, weekdays: draft.weekdays,
                                      excluding: draft.eventId.map { [$0] } ?? [])
                }.pixelFormSection()
            }
            Section {
                Button {
                    let last = slots.last?.slot
                    var slot = last ?? CourseSlot(courseId: draftId, weekday: 1)
                    slot.weekday = ((last?.weekday ?? 0) % 7) + 1
                    slot.cancelled = []
                    slot.kind = .regular
                    slots.append(SlotDraft(eventId: nil, slot: slot, weekdays: [slot.weekday]))
                } label: {
                    Label("Add another class time", systemImage: "plus")
                }
            }.pixelFormSection()
            if existing != nil {
                Section {
                    Button("Delete course", role: .destructive) { confirmDelete = true }
                }.pixelFormSection()
            }
        }
        .navigationTitle(existing == nil ? "New Course" : "Edit Course")
        .menusPixelPage()
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(hasChanges)
        .interactiveDismissDisabled(hasChanges)
        .toolbar {
            if hasChanges {
                AppToolbarItemGroup(placement: .topBarLeading) {
                    Button { confirmDiscard = true } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Cancel"))
                        .tint(.primary)
                        .keyboardShortcut(.cancelAction)
                        .discardChangesPopover(isPresented: $confirmDiscard) { dismiss() }
                }
                .pixelHidesGlass()
            }
            ToolbarItem(placement: .confirmationAction) {
                Button { save() } label: { Image(systemName: "checkmark") }
                    .appConfirmationButton()
                    .accessibilityLabel(Text("Save"))
                    .disabled(!canSave)
            }
            .pixelHidesGlass()
        }
        .alert("Delete this course?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                if let existing {
                    courseStore.deleteCourse(existing.id, calendars: calendarStore)
                    onDeleted(existing.id)
                }
            }
        } message: {
            Text("Its class times and changes are removed from the calendar. Linked tasks and countdowns stay.")
        }
        .onAppear(perform: load)
    }

    /// Subject icons first, then the list icons.
    private static let iconChoices: [String] = SubjectIcon.names + ListPalette.icons

    private var iconSection: some View {
        let shown = icon ?? SubjectIcon.match(courseName: name)?.name ?? "book.fill"
        let tint = Color(argb: color)
        let ink: Color = HomeCardPalette.luma(of: tint) > 0.72 ? HomeCardPalette.darkInk : .white
        return Section {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 12) {
                ForEach(Self.iconChoices, id: \.self) { symbol in
                    let selected = symbol == shown
                    Button {
                        icon = symbol
                    } label: { CourseIconOption(selected: selected, tint: tint) { AppSymbol(symbol, size: 17) } }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(SubjectIcon.named(symbol)?.title ?? symbol))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 6)
        } header: {
            Text("Icon")
        }.pixelFormSection()
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let book = courseStore.book
        let defaultColor = courseColorChoices[book.courses.count % courseColorChoices.count]
        if let existing {
            draftId = existing.id
            name = existing.name
            teacher = existing.teacher
            notes = existing.notes
            color = existing.colorArgb
            icon = existing.icon
            termId = existing.termId ?? book.currentTerm?.id
            slots = courseEvents(of: existing.id, in: calendarStore.events)
                .compactMap { e in e.courseSlot.flatMap { $0.kind == .regular ? SlotDraft(eventId: e.id, slot: $0, weekdays: [$0.weekday]) : nil } }
        } else {
            color = defaultColor
            termId = book.currentTerm?.id
        }
        if slots.isEmpty {
            var slot = CourseSlot(courseId: draftId, weekday: weekday)
            slot.periodStart = periodStart
            slot.periodEnd = periodEnd
            slot.endWeek = book.term(termId)?.weekCount ?? 20
            slots = [SlotDraft(eventId: nil, slot: slot, weekdays: [weekday])]
        }
        original = (name, teacher, notes, color, termId, slots, icon)
    }

    private func save() {
        let book = courseStore.book
        guard canSave, let term = book.term(termId) else { return }
        let events = calendarStore.events
        var course = existing ?? Course(id: draftId, name: name)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        course.name = trimmed.isEmpty ? String(localized: "Course") : trimmed
        course.teacher = teacher.trimmingCharacters(in: .whitespacesAndNewlines)
        course.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        course.colorArgb = color
        course.icon = icon
        course.termId = term.id
        courseStore.setCourse(course)

        // Keep an event only while its draft still meets on that event's weekday.
        let keepIds = Set(slots.compactMap { d -> String? in
            guard let id = d.eventId, let wd = events.first(where: { $0.id == id })?.courseSlot?.weekday,
                  d.weekdays.contains(wd) else { return nil }
            return id
        })
        for event in courseEvents(of: course.id, in: events) where event.courseSlot?.kind == .regular && !keepIds.contains(event.id) {
            calendarStore.deleteEvent(id: event.id)
        }
        let calId = courseStore.calendarId(calendarStore)
        for draft in slots {
            for wd in draft.weekdays.sorted() {
                let original = events.first { $0.id == draft.eventId && $0.courseSlot?.weekday == wd }
                var slot = draft.slot
                slot.courseId = course.id
                slot.weekday = wd
                if let built = buildCourseEvent(existing: original, course: course, slot: slot, term: term, bell: book.bell,
                                                calendarId: original?.calendarId ?? calId) {
                    calendarStore.saveEvent(built)
                }
            }
        }
        // Rename / recolour one-off classes too.
        for event in courseEvents(of: course.id, in: events) where event.courseSlot.map({ $0.kind != .regular }) ?? false {
            if let slot = event.courseSlot,
               let built = buildCourseEvent(existing: event, course: course, slot: slot, term: term, bell: book.bell, calendarId: event.calendarId) {
                calendarStore.saveEvent(built)
            }
        }
        dismiss()
    }
}
