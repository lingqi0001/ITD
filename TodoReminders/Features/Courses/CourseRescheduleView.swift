import SwiftUI

// Port of Android ReschedulePage: cancel classes, move them to another day/time, or add make-up
// classes. Moves and make-ups are one-off course events; cancellations go into the slot.

private struct OccurrenceKey: Hashable {
    let eventId: String
    let day: Int64
}

private struct MakeupDraft: Identifiable, Equatable {
    var id = UUID().uuidString
    var slot: CourseSlot
    var weekdays: Set<Int>
}

struct CourseRescheduleView: View {
    let eventId: String
    let epochDay: Int64?
    let initialMode: RescheduleMode

    @EnvironmentObject private var courseStore: CourseStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.dismiss) private var dismiss

    @State private var loaded = false
    @State private var mode: RescheduleMode = .cancel
    @State private var selected: Set<OccurrenceKey> = []
    @State private var moveTo: CourseSlot?
    @State private var makeups: [MakeupDraft] = []
    @State private var initialState: (Set<OccurrenceKey>, CourseSlot?, [MakeupDraft])?
    @State private var confirmDiscard = false

    private var hasChanges: Bool {
        guard let s = initialState else { return false }
        return s.0 != selected || s.1 != moveTo || s.2 != makeups
    }

    var body: some View {
        let book = courseStore.book
        let event = calendarStore.events.first { $0.id == eventId }
        let slot = event?.courseSlot
        let course = book.course(slot?.courseId)
        Group {
            if let event, let slot, let course {
                form(event: event, slot: slot, course: course, book: book)
            } else {
                ContentUnavailableView("This class no longer exists.", systemImage: "calendar.badge.exclamationmark")
            }
        }
        .navigationTitle("Reschedule")
        .menusPixelPage(title: "Reschedule")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(hasChanges)
        .interactiveDismissDisabled(hasChanges)
        .toolbar {
            if hasChanges {
                ToolbarItem(placement: .topBarLeading) {
                    Button { confirmDiscard = true } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Cancel"))
                        .tint(.primary)
                        .discardChangesPopover(isPresented: $confirmDiscard) { dismiss() }
                }
                .pixelHidesGlass()
            }
            ToolbarItem(placement: .confirmationAction) {
                Button { save() } label: { Image(systemName: "checkmark") }
                    .appConfirmationButton()
                    .accessibilityLabel(Text("Save"))
                    .disabled(event == nil)
            }
            .pixelHidesGlass()
        }
        .onAppear(perform: load)
    }

    private func occurrences(event: CalendarEvent, slot: CourseSlot, course: Course, book: CourseBook) -> [CourseOccurrence] {
        let related = slot.kind == .regular
            ? courseEvents(of: course.id, in: calendarStore.events).filter { $0.courseSlot?.kind == .regular }
            : [event]
        return related.flatMap { allOccurrences($0, book: book) }.sorted { $0.start < $1.start }
    }

    @ViewBuilder
    private func form(event: CalendarEvent, slot: CourseSlot, course: Course, book: CourseBook) -> some View {
        let term = book.term(course.termId)
        let today = CourseDay.today
        Form {
            Section {
                Picker("Mode", selection: $mode) {
                    ForEach(RescheduleMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } header: {
                Text("\(course.displayName) · \(slotSummary(slot, bell: book.bell))").textCase(nil)
            }.pixelFormSection()
            if mode != .makeup {
                let occs = occurrences(event: event, slot: slot, course: course, book: book)
                Section {
                    if occs.isEmpty { Text("No classes").foregroundStyle(.secondary) }
                    ForEach(occs) { occ in
                        let key = OccurrenceKey(eventId: occ.event.id, day: occ.day)
                        Button {
                            if selected.contains(key) { selected.remove(key) } else { selected.insert(key) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(CourseDay.label(occ.day) + (occ.week.map { " · " + String(localized: "Wk \($0)") } ?? ""))
                                        .foregroundStyle(occ.day < today ? .secondary : .primary)
                                    Text("\(minuteText(CourseDay.minuteOfDay(occ.start)))–\(minuteText(CourseDay.minuteOfDay(occ.end)))"
                                         + (occ.room.isEmpty ? "" : " · \(occ.room)"))
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selected.contains(key) {
                                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    mode == .cancel ? Text("Choose classes to cancel") : Text("Choose classes to move")
                }.pixelFormSection()
            }
            if mode == .move, moveTo != nil {
                let binding = Binding<CourseSlot>(get: { moveTo ?? slot }, set: { var s = $0; s.endWeek = s.startWeek; moveTo = s })
                Section {
                    weekStepper(binding, term: term)
                    CourseSlotEditor(slot: binding, book: book, term: term, showWeeks: false)
                } header: {
                    Text("Move to")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if selected.count > 1 { Text("All selected classes shift by the same number of days.") }
                        CourseSlotSummary(slot: binding.wrappedValue, book: book, term: term, excluding: [event.id], verb: .moved)
                    }
                }.pixelFormSection()
            }
            if mode == .makeup {
                ForEach($makeups) { $draft in
                    let index = makeups.firstIndex { $0.id == draft.id } ?? 0
                    let slotBinding = Binding<CourseSlot>(get: { draft.slot }, set: { var s = $0; s.endWeek = s.startWeek; $draft.slot.wrappedValue = s })
                    Section {
                        weekStepper(slotBinding, term: term)
                        CourseSlotEditor(slot: slotBinding, book: book, term: term, showWeeks: false, weekdays: $draft.weekdays)
                        if makeups.count > 1 {
                            Button("Remove this class time", role: .destructive) { makeups.removeAll { $0.id == draft.id } }
                        }
                    } header: {
                        Text("Make-up class \(index + 1)")
                    } footer: {
                        CourseSlotSummary(slot: draft.slot, book: book, term: term, weekdays: draft.weekdays, verb: .makeup)
                    }.pixelFormSection()
                }
                Section {
                    Button {
                        if let last = makeups.last { makeups.append(MakeupDraft(slot: last.slot, weekdays: last.weekdays)) }
                    } label: {
                        Label("Add another make-up class", systemImage: "plus")
                    }
                } footer: {
                    Text("One class can be made up as several sessions.")
                }.pixelFormSection()
            }
        }
    }

    private func weekStepper(_ slot: Binding<CourseSlot>, term: CourseTerm?) -> some View {
        let week = slot.wrappedValue.startWeek
        let date = term.map { CourseDay.date($0.dateOf(week: week, isoWeekday: $0.weekStartDay)) }
        let text = String(localized: "Wk \(week)") + (date.map { " (\($0.formatted(.dateTime.month(.defaultDigits).day()))~)" } ?? "")
        return CourseStepRow(title: "Week", valueText: text,
                             value: Binding(get: { slot.wrappedValue.startWeek }, set: { slot.wrappedValue.startWeek = $0 }),
                             range: 1...(term?.weekCount ?? 60))
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        mode = initialMode
        let book = courseStore.book
        guard let event = calendarStore.events.first(where: { $0.id == eventId }), let slot = event.courseSlot else { return }
        let term = book.term(book.course(slot.courseId)?.termId)
        if let epochDay { selected = [OccurrenceKey(eventId: event.id, day: epochDay)] }
        func oneOff(_ kind: CourseSlotKind, week: Int) -> CourseSlot {
            var s = slot
            s.kind = kind
            s.startWeek = max(week, 1)
            s.endWeek = max(week, 1)
            s.weekPattern = .all
            s.cancelled = []
            s.roomRules = []
            s.specificWeeks = nil
            s.originEventId = nil
            s.originEpochDay = nil
            return s
        }
        let baseWeek = epochDay.flatMap { term?.weekOf($0) } ?? term?.weekOf(CourseDay.today) ?? 1
        moveTo = oneOff(.rescheduled, week: baseWeek)
        let makeup = oneOff(.makeup, week: term?.weekOf(CourseDay.today) ?? 1)
        makeups = [MakeupDraft(slot: makeup, weekdays: [slot.weekday])]
        initialState = (selected, moveTo, makeups)
    }

    private func save() {
        let book = courseStore.book
        guard let event = calendarStore.events.first(where: { $0.id == eventId }), let slot = event.courseSlot,
              let course = book.course(slot.courseId), let term = book.term(course.termId) else { return }
        let calId = courseStore.calendarId(calendarStore)
        var built: [CalendarEvent] = []
        switch mode {
        case .cancel, .move:
            let chosen = occurrences(event: event, slot: slot, course: course, book: book)
                .filter { selected.contains(OccurrenceKey(eventId: $0.event.id, day: $0.day)) }
            guard let first = chosen.first else { return }
            if mode == .move, let moveTo {
                let destination = term.dateOf(week: moveTo.startWeek, isoWeekday: moveTo.weekday)
                let delta = destination - first.day
                for occ in chosen {
                    let date = occ.day + delta
                    let week = term.weekOf(date)
                    guard (1...term.weekCount).contains(week), !term.isBreak(date) else { return }
                    var moved = moveTo
                    moved.weekday = CourseDay.isoWeekday(date)
                    moved.startWeek = week
                    moved.endWeek = week
                    moved.originEventId = occ.event.id
                    moved.originEpochDay = occ.day
                    guard let e = buildCourseEvent(existing: nil, course: course, slot: moved, term: term, bell: book.bell, calendarId: calId) else { return }
                    built.append(e)
                }
            }
            for group in Dictionary(grouping: chosen, by: { $0.event.id }).values {
                let source = group[0].event
                guard var sourceSlot = source.courseSlot else { return }
                sourceSlot.cancelled.formUnion(group.map(\.day))
                guard let e = buildCourseEvent(existing: source, course: course, slot: sourceSlot, term: term,
                                               bell: book.bell, calendarId: source.calendarId) else { return }
                built.append(e)
            }
        case .makeup:
            for draft in makeups {
                guard !draft.weekdays.isEmpty else { return }
                for day in draft.weekdays.sorted() {
                    let date = term.dateOf(week: draft.slot.startWeek, isoWeekday: day)
                    guard (1...term.weekCount).contains(draft.slot.startWeek), !term.isBreak(date) else { return }
                    var s = draft.slot
                    s.weekday = day
                    s.endWeek = s.startWeek
                    s.originEventId = event.id
                    guard let e = buildCourseEvent(existing: nil, course: course, slot: s, term: term, bell: book.bell, calendarId: calId) else { return }
                    built.append(e)
                }
            }
        }
        for e in built { calendarStore.saveEvent(e) }
        dismiss()
    }
}
