import SwiftUI

// Port of Android CourseDetailPage: next class, study time, focus timer, class times, changes,
// homework, countdowns and linked items for one course.

private struct CourseReminderEdit: Identifiable { let id: String }
private struct CourseCountdownOpen: Identifiable { let id: String }
private struct CourseChangeRecord: Identifiable {
    let event: CalendarEvent
    let day: Int64
    let moved: CalendarEvent?
    var id: String { "\(event.id)@\(day)" }
}

struct CourseDetailView: View {
    let courseId: String
    @Binding var path: [CourseRoute]

    @EnvironmentObject private var courseStore: CourseStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @EnvironmentObject private var timerStore: TimerStore
    @State private var newTask = ""
    @State private var showingTimer = false
    @State private var editingReminder: CourseReminderEdit?
    @State private var openCountdown: CourseCountdownOpen?

    var body: some View {
        let book = courseStore.book
        Group {
            if let course = book.course(courseId) {
                content(course, book: book)
            } else {
                ContentUnavailableView("This course was deleted.", systemImage: "trash")
            }
        }
        .navigationTitle(book.course(courseId)?.displayName ?? "")
        .menusPixelPage()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if book.course(courseId) != nil {
                AppToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Edit") { path.append(.edit(courseId: courseId)) }.tint(.primary)
                }
                .pixelHidesGlass()
            }
        }
        .linkedTimerScreen(isPresented: $showingTimer)
        .sheet(item: $editingReminder) { ReminderEditorView(mode: .edit(reminderId: $0.id)) }
        .sheet(item: $openCountdown) { item in
            NavigationStack {
                if countdownStore.item(id: item.id) != nil {
                    CountdownItemDetailView(route: .own(item.id))
                } else {
                    ContentUnavailableView("Countdown Deleted", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ course: Course, book: CourseBook) -> some View {
        let events = calendarStore.events
        let term = book.term(course.termId)
        let slotEvents = courseEvents(of: courseId, in: events)
        let regular = slotEvents.filter { $0.courseSlot?.kind == .regular }
        let oneOffs = slotEvents.filter { $0.courseSlot.map { $0.kind != .regular } ?? false }
        let next = nextCourseOccurrence(courseId, events: events, book: book)
        let reminders = courseReminders(course, store: reminderStore)
        let countdowns = courseCountdowns(course, items: countdownStore.items)
        let study = courseStudyTime(course, logs: timerStore.logs.entries, events: events,
                                    reminders: reminderStore, countdowns: countdownStore.items)
        List {
            Section {
                HStack(spacing: 12) {
                    let badgeInk: Color = HomeCardPalette.luma(of: course.color) > 0.72 ? HomeCardPalette.darkInk : .white
                    Text(String(course.name.trimmingCharacters(in: .whitespaces).prefix(1)).isEmpty
                         ? "·" : String(course.name.trimmingCharacters(in: .whitespaces).prefix(1)))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(badgeInk)
                        .frame(width: 46, height: 46)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).pixelFill(course.color))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(course.displayName).font(.title3.weight(.semibold)).lineLimit(2)
                        let sub = [course.teacher, book.terms.count > 1 ? (term?.name ?? "") : ""]
                            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                            .joined(separator: " · ")
                        if !sub.isEmpty {
                            Text(sub).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
            }.pixelFormSection()
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    LabeledContent("Next class") {
                        Text(next.map { "\(CourseDay.label($0.day)) \(minuteText(CourseDay.minuteOfDay($0.start)))" }
                             ?? String(localized: "None"))
                            .foregroundStyle(next != nil ? Color.primary : Color.secondary)
                    }
                    if let next {
                        let sub = [next.week.map { String(localized: "Week \($0)") }, next.room.isEmpty ? nil : next.room]
                            .compactMap { $0 }.joined(separator: " · ")
                        if !sub.isEmpty { Text(sub).font(.footnote).foregroundStyle(.primary) }
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Study time")
                    Text(study.totalMs <= 0
                         ? String(localized: "No records yet")
                         : String(localized: "\(timerLogWords(study.weekMs)) this week · \(timerLogWords(study.totalMs)) total"))
                        .font(.footnote)
                        .foregroundStyle(study.totalMs > 0 ? Color.primary : Color.secondary)
                }
                Button {
                    FeatureTimerLinks.open(course.timerLink, mode: .countdown, in: timerStore)
                    showingTimer = true
                } label: {
                    Label("Focus", systemImage: "timer")
                }
            }.pixelFormSection()
            if !course.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section { Text(course.notes) }.pixelFormSection()
            }
            Section("Class times") {
                ForEach(regular) { event in
                    if let slot = event.courseSlot {
                        Button { path.append(.edit(courseId: courseId)) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(slotSummary(slot, bell: book.bell)).foregroundStyle(Color.primary)
                                let rules = slot.roomRules.filter { !$0.weeks.isEmpty }.map {
                                    String(localized: "Wk \(formatWeekList($0.weeks))") + " " + formatRoom($0.building, $0.room)
                                }.joined(separator: "; ")
                                if !rules.isEmpty { Text(rules).font(.footnote).foregroundStyle(Color.primary) }
                            }
                        }
                    }
                }
                if regular.isEmpty {
                    Button { path.append(.edit(courseId: courseId)) } label: { Label("Add class time", systemImage: "plus") }
                } else if let first = regular.first {
                    Button { path.append(.reschedule(eventId: first.id, epochDay: nil)) } label: {
                        Label("Cancel, move or make up a class", systemImage: "arrow.triangle.swap")
                    }
                }
            }.pixelFormSection()
            changesSection(course, regular: regular, oneOffs: oneOffs, book: book)
            homeworkSection(course, reminders: reminders, next: next)
            if !countdowns.isEmpty {
                Section("Countdowns") {
                    ForEach(countdowns) { item in
                        Button { openCountdown = CourseCountdownOpen(id: item.id) } label: {
                            HStack {
                                Label(item.title, systemImage: item.icon).foregroundStyle(Color.primary)
                                    .tint(Color.primary)
                                Spacer()
                                if let date = item.displayDate() {
                                    let days = CourseDay.epochDay(date) - CourseDay.today
                                    Text(days >= 0 ? String(localized: "\(days) days") : String(localized: "\(-days) days ago"))
                                        .foregroundStyle(Color.secondary)
                                }
                            }
                        }
                    }
                }.pixelFormSection()
            }
            Section("Linked") {
                linkRow(.lists, count: course.linkedListIds.count, icon: "list.bullet")
                linkRow(.reminders, count: course.linkedReminderIds.count, icon: "checklist")
                linkRow(.countdowns, count: course.linkedCountdownIds.count, icon: "hourglass")
            }.pixelFormSection()
        }
        .appGroupedListStyle()
    }

    private func linkRow(_ kind: CourseLinkKind, count: Int, icon: String) -> some View {
        NavigationLink(value: CourseRoute.link(courseId: courseId, kind: kind)) {
            LabeledContent {
                Text(count > 0 ? "\(count)" : String(localized: "None"))
            } label: {
                Label {
                    Text(kind.title).foregroundStyle(.primary)
                } icon: {
                    Image(systemName: icon).foregroundStyle(.primary)
                }
            }
        }
    }

    // MARK: Changes (cancelled / moved / make-up)

    @ViewBuilder
    private func changesSection(_ course: Course, regular: [CalendarEvent], oneOffs: [CalendarEvent], book: CourseBook) -> some View {
        let records: [CourseChangeRecord] = regular.flatMap { event -> [CourseChangeRecord] in
            guard let slot = event.courseSlot else { return [] }
            return slot.cancelled.sorted().map { day in
                CourseChangeRecord(event: event, day: day, moved: oneOffs.first {
                    $0.courseSlot?.originEventId == event.id && $0.courseSlot?.originEpochDay == day
                })
            }
        }
        let shownMoves = Set(records.compactMap { $0.moved?.id })
        let looseMoves = oneOffs.filter { $0.courseSlot?.kind == .rescheduled && !shownMoves.contains($0.id) }
        let makeups = oneOffs.filter { $0.courseSlot?.kind == .makeup }
        if !records.isEmpty || !oneOffs.isEmpty {
            Section("Changes") {
                ForEach(records) { record in
                    let event = record.event
                    let day = record.day
                    let moved = record.moved
                    let from = CourseDay.label(day)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            moved == nil ? Text("Cancelled") : Text("Moved")
                            Text(moved.map { "\(from) → \(oneOffText($0, book: book))" } ?? from)
                                .font(.footnote).foregroundStyle(.primary)
                        }
                        Spacer()
                        Button("Undo") {
                            if var slot = event.courseSlot {
                                slot.cancelled.remove(day)
                                courseStore.saveSlot(event, course: course, slot: slot, calendars: calendarStore)
                            }
                            if let moved { calendarStore.deleteEvent(id: moved.id) }
                        }
                        .buttonStyle(.borderless)
                    }
                }
                ForEach(looseMoves) { event in oneOffRow(event, title: "Moved", book: book) }
                ForEach(makeups) { event in oneOffRow(event, title: "Make-up", book: book) }
            }.pixelFormSection()
        }
    }

    private func oneOffText(_ event: CalendarEvent, book: CourseBook) -> String {
        let summary = event.courseSlot.map { slotSummary($0, bell: book.bell) } ?? ""
        let rest = summary.split(separator: " ", maxSplits: 1).dropFirst().first.map(String.init) ?? summary
        return "\(CourseDay.label(CourseDay.epochDay(event.startAt))) \(rest)"
    }

    private func oneOffRow(_ event: CalendarEvent, title: LocalizedStringKey, book: CourseBook) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(oneOffText(event, book: book)).font(.footnote).foregroundStyle(.primary)
            }
            Spacer()
            Button("Delete", role: .destructive) { calendarStore.deleteEvent(id: event.id) }
                .buttonStyle(.borderless)
        }
    }

    // MARK: Homework

    @ViewBuilder
    private func homeworkSection(_ course: Course, reminders: [ReminderRef], next: CourseOccurrence?) -> some View {
        let done = reminders.filter(\.reminder.completed).count
        Section {
            ForEach(reminders) { ref in
                let list = reminderStore.list(id: ref.listId)
                HStack(spacing: 12) {
                    Button { reminderStore.toggleCompleted(ref.reminder.id) } label: {
                        Image(systemName: ref.reminder.completed ? "largecircle.fill.circle" : "circle")
                            .font(.title3)
                            .foregroundStyle(ref.reminder.completed ? (list?.color ?? .accentColor) : .secondary)
                    }
                    .buttonStyle(.borderless)
                    Button { editingReminder = CourseReminderEdit(id: ref.reminder.id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ref.reminder.title.isEmpty ? String(localized: "Untitled") : ref.reminder.title)
                                .foregroundStyle(ref.reminder.completed ? .secondary : .primary)
                            let due = ref.reminder.dateEnabled ? ref.reminder.dueAt.map { " · " + CourseDay.label(CourseDay.epochDay($0)) } ?? "" : ""
                            Text((list?.name ?? "") + due).font(.footnote).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 10) {
                Image(systemName: "plus").foregroundStyle(.primary)
                TextField(text: $newTask) {
                    next != nil ? Text("Add homework, due next class") : Text("Add homework")
                }
                    .onSubmit { addHomework(course, next: next) }
                if !newTask.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button("Add") { addHomework(course, next: next) }.buttonStyle(.borderless)
                }
            }
        } header: {
            Text(reminders.isEmpty ? String(localized: "Homework") : "\(String(localized: "Homework"))  \(done)/\(reminders.count)")
        }.pixelFormSection()
    }

    private func addHomework(_ course: Course, next: CourseOccurrence?) {
        let title = newTask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let lists = reminderStore.reminderLists
        guard let target = lists.first(where: { course.linkedListIds.contains($0.id) })
                ?? lists.first(where: { $0.listType == "standard" }) else { return }
        var reminder = Reminder(title: title)
        if let due = next?.start {
            reminder.dueAt = due
            reminder.dateEnabled = true
            reminder.timeEnabled = true
            reminder.timeZoneId = TimeZone.current.identifier
        }
        reminderStore.addReminder(reminder, to: target.id)
        if !course.linkedListIds.contains(target.id) {
            courseStore.updateCourse(course.id) { $0.linkedReminderIds.append(reminder.id) }
        }
        newTask = ""
    }
}

// MARK: - Link picker (Android LinkPickerPage)

struct CourseLinkPickerView: View {
    let courseId: String
    let kind: CourseLinkKind
    @EnvironmentObject private var courseStore: CourseStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: [String] = []
    @State private var loaded = false
    @State private var query = ""

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        List {
            switch kind {
            case .lists:
                ForEach(reminderStore.reminderLists.filter { $0.listType == "standard" }) { list in
                    row(list.id, title: list.name, subtitle: nil, detail: "\(list.incompleteCount)") {
                        Circle().fill(list.color).frame(width: 12, height: 12)
                    }
                }
            case .reminders:
                let all = reminderStore.reminderLists.flatMap { l in l.reminders.map { (l, $0) } }
                    .filter { q.isEmpty || $0.1.title.localizedCaseInsensitiveContains(q) }
                    .sorted { !$0.1.completed && $1.1.completed }
                    .prefix(300)
                ForEach(Array(all), id: \.1.id) { list, reminder in
                    row(reminder.id, title: reminder.title.isEmpty ? String(localized: "Untitled") : reminder.title,
                        subtitle: list.name, detail: nil) { EmptyView() }
                }
            case .countdowns:
                ForEach(countdownStore.items.filter { q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) }) { item in
                    row(item.id, title: item.title, subtitle: item.descriptionText.isEmpty ? nil : item.descriptionText, detail: nil) {
                        Image(systemName: item.icon).foregroundStyle(Color(argb: item.resolvedArgb))
                    }
                }
            }
        }
        .modifier(CourseLinkSearch(enabled: kind != .lists, query: $query))
        .navigationTitle(kind.title)
        .menusPixelPage()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button { save() } label: { Image(systemName: "checkmark") }
                    .appConfirmationButton()
                    .accessibilityLabel(Text("Done"))
            }
            .pixelHidesGlass()
        }
        .onAppear {
            guard !loaded, let course = courseStore.book.course(courseId) else { return }
            loaded = true
            switch kind {
            case .lists: chosen = course.linkedListIds
            case .reminders: chosen = course.linkedReminderIds
            case .countdowns: chosen = course.linkedCountdownIds
            }
        }
    }

    private func row<Leading: View>(_ id: String, title: String, subtitle: String?, detail: String?,
                                    @ViewBuilder leading: () -> Leading) -> some View {
        Button {
            if let i = chosen.firstIndex(of: id) { chosen.remove(at: i) } else { chosen.append(id) }
        } label: {
            HStack(spacing: 12) {
                leading()
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary).lineLimit(2)
                    if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                if let detail { Text(detail).foregroundStyle(.secondary) }
                if chosen.contains(id) {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).coursePixelListRow()
    }

    private func save() {
        courseStore.updateCourse(courseId) { c in
            switch kind {
            case .lists: c.linkedListIds = chosen
            case .reminders: c.linkedReminderIds = chosen
            case .countdowns: c.linkedCountdownIds = chosen
            }
        }
        dismiss()
    }
}

private struct CourseLinkSearch: ViewModifier {
    let enabled: Bool
    @Binding var query: String

    func body(content: Content) -> some View {
        if enabled {
            content.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        } else {
            content
        }
    }
}
