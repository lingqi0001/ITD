import SwiftUI

struct CourseSettingsView: View {
    @EnvironmentObject private var courseStore: CourseStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @State private var showGenerator = false
    @State private var pendingDeletion: CourseSettingsDeletion?
    @ScaledMetric(relativeTo: .subheadline) private var termControlHeight: CGFloat = 34

    private var hasPreviewCourses: Bool {
        courseStore.book.courses.contains { $0.id.hasPrefix("demo-course-") } ||
        calendarStore.events.contains { $0.courseSlot?.courseId.hasPrefix("demo-course-") == true }
    }

    var body: some View {
        let book = courseStore.book
        let term = book.currentTerm
        let hasCourses = !book.courses.isEmpty || calendarStore.events.contains { $0.courseSlot != nil }
        AppForm {
            if hasPreviewCourses {
                Section {
                    Button(role: .destructive) {
                        pendingDeletion = .previewCourses
                    } label: {
                        Label("Delete all courses used for preview", systemImage: "trash")
                            .foregroundStyle(.red)
                    }
                }.pixelFormSection()
            }
            Section("Term") {
                termSelector
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }.pixelFormSection()
            if let term {
                Section {
                    TextField("Term name", text: Binding(get: {
                        courseStore.book.term(term.id)?.name ?? term.name
                    }, set: { name in
                        courseStore.update { b in
                            if let i = b.terms.firstIndex(where: { $0.id == term.id }) { b.terms[i].name = name }
                        }
                    }))
                    DatePicker("First day of classes", selection: Binding(
                        get: { CourseDay.date(term.startEpochDay) },
                        set: { var t = term; t.startEpochDay = CourseDay.epochDay($0); updateTerm(t) }
                    ), displayedComponents: .date)
                    CourseStepRow(title: "Weeks", valueText: "\(term.weekCount)",
                                  value: Binding(get: { term.weekCount }, set: { var t = term; t.weekCount = $0; updateTerm(t) }),
                                  range: 1...60)
                    Toggle("Weeks start on Sunday", isOn: Binding(get: { term.weekStartDay == 7 }, set: { on in
                        var t = term; t.weekStartDay = on ? 7 : 1; updateTerm(t)
                    }))
                    if book.terms.count > 1 {
                        let canDelete = book.canDeleteTerm(term.id)
                        Button(role: .destructive) {
                            pendingDeletion = .term(term)
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Delete current term")
                                    if !canDelete {
                                        Text("Delete or move its courses first").font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            } icon: { Image(systemName: "trash").foregroundStyle(.red) }
                        }
                        .disabled(!canDelete)
                    }
                }.pixelFormSection()
            }
            Section("Class periods") {
                Button { showGenerator = true } label: {
                    Label("Generate periods…", systemImage: "wand.and.stars")
                }
            }.pixelFormSection()
            Section {
                ForEach(Array(book.bell.periods.enumerated()), id: \.offset) { index, period in
                    HStack {
                        Text("Period \(index + 1)")
                        Spacer()
                        DatePicker("Starts", selection: courseMinuteBinding({ period.start }, { m in
                            let length = period.end - period.start
                            setPeriod(index, BellPeriod(start: min(m, 24 * 60 - 2), end: min(m + length, 24 * 60 - 1)))
                        }), displayedComponents: .hourAndMinute)
                        .course24HourTime()
                        .labelsHidden()
                        Text(verbatim: "–").foregroundStyle(.secondary)
                        DatePicker("Ends", selection: courseMinuteBinding({ period.end }, { m in
                            setPeriod(index, BellPeriod(start: period.start, end: min(max(m, period.start + 5), 24 * 60 - 1)))
                        }), displayedComponents: .hourAndMinute)
                        .course24HourTime()
                        .labelsHidden()
                    }
                }
            }.pixelFormSection()
            Section("Other") {
                if let term {
                    ForEach(Array(term.breaks.enumerated()), id: \.offset) { _, item in
                        let days = item.endEpochDay - item.startEpochDay + 1
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name.isEmpty ? String(localized: "Holiday") : item.name)
                            Text(CourseDay.label(item.startEpochDay)
                                 + (item.endEpochDay != item.startEpochDay ? " – " + CourseDay.label(item.endEpochDay) : "")
                                 + " · " + String(localized: "\(days) days"))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .swipeActions(allowsFullSwipe: false) {
                            Button("Delete", role: .destructive) {
                                pendingDeletion = .holiday(termID: term.id, holiday: item)
                            }
                        }
                    }
                    NavigationLink(value: CourseRoute.addHoliday(termId: term.id)) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Add holiday")
                                Text("No classes are held on holidays.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "plus").foregroundStyle(.primary) }
                    }
                }
                Toggle("Show other events on timetable", isOn: Binding(get: { book.overlayEvents }, set: { on in
                    courseStore.update { $0.overlayEvents = on }
                }))
                NavigationLink(value: CourseRoute.icsImport) {
                    Label {
                        Text("Import from ICS")
                    } icon: {
                        Image(systemName: "square.and.arrow.down").foregroundStyle(.primary)
                    }
                }
                Button(role: .destructive) { pendingDeletion = .allCourses } label: {
                    Label("Delete all courses", systemImage: "trash")
                        .foregroundStyle(.red)
                }
                .disabled(!hasCourses)
            }.pixelFormSection()
        }
        .navigationTitle("Timetable Settings")
        .menusPixelPage(title: "Timetable Settings")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showGenerator) {
            CoursePeriodGeneratorView(initial: courseStore.book.bellGenerator, onClose: { showGenerator = false })
                .presentationDetents([.large])
                .appStores()
        }
        .background {
            // Scope the neutral alert tint separately from the form's themed controls.
            Color.clear
                .alert(pendingDeletion?.title ?? "", isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { if !$0 { pendingDeletion = nil } }
                ), presenting: pendingDeletion) { deletion in
                    Button("Cancel", role: .cancel) {}
                    Button("Delete", role: .destructive) { delete(deletion) }
                } message: { deletion in
                    Text(deletion.message)
                }
                .tint(.primary)
        }
    }

    private var termSelector: some View {
        HStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(courseStore.book.terms) { term in
                            let selected = term.id == courseStore.book.currentTerm?.id
                            Button {
                                courseStore.update { $0.currentTermId = term.id }
                            } label: {
                                Text(term.name.isEmpty ? String(localized: "Term") : term.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(selected ? Color.white : Color.primary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 12)
                                    .frame(height: termControlHeight)
                                    .modifier(CourseTermGlass(selected: selected))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? [.isSelected] : [])
                            .id(term.id)
                        }
                    }
                    .padding(4)
                }
                .frame(height: termControlHeight + 8)
                .onAppear {
                    if let id = courseStore.book.currentTerm?.id { proxy.scrollTo(id, anchor: .trailing) }
                }
                .onChange(of: courseStore.book.currentTerm?.id) { _, id in
                    if let id { withAnimation { proxy.scrollTo(id, anchor: .trailing) } }
                }
            }
            .frame(maxWidth: .infinity)
            Button(action: courseStore.addTerm) {
                Image(systemName: "plus")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .frame(width: termControlHeight, height: termControlHeight)
                    .modifier(HomeTrayGlass())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Add Term"))
            .fixedSize(horizontal: true, vertical: false)
            .padding(.trailing, 4)
        }
        .frame(height: termControlHeight + 8)
    }

    private func updateTerm(_ term: CourseTerm) {
        courseStore.updateTerm(term, calendars: calendarStore)
    }

    private func delete(_ deletion: CourseSettingsDeletion) {
        switch deletion {
        case .allCourses:
            courseStore.deleteAllCourses(calendars: calendarStore)
        case .previewCourses:
            courseStore.deletePreviewCourses(calendars: calendarStore)
        case .term(let term):
            withAnimation { courseStore.deleteTerm(term.id) }
        case .holiday(let termID, let holiday):
            guard var term = courseStore.book.term(termID),
                  let index = term.breaks.firstIndex(of: holiday) else { return }
            term.breaks.remove(at: index)
            updateTerm(term)
        }
    }

    private func setPeriod(_ index: Int, _ period: BellPeriod) {
        courseStore.update { b in
            if b.bell.periods.indices.contains(index) { b.bell.periods[index] = period }
        }
        courseStore.rebuildAll(calendarStore)
    }
}

private enum CourseSettingsDeletion {
    case allCourses
    case previewCourses
    case term(CourseTerm)
    case holiday(termID: String, holiday: TermBreak)

    var title: String {
        switch self {
        case .allCourses: return String(localized: "Delete all courses?")
        case .previewCourses: return String(localized: "Delete preview courses?")
        case .term: return String(localized: "Delete current term?")
        case .holiday: return String(localized: "Delete holiday?")
        }
    }

    var message: String {
        switch self {
        case .allCourses:
            return String(localized: "All courses and their class times are removed from the calendar. Terms, periods, and linked tasks stay.")
        case .previewCourses:
            return String(localized: "Only the courses used for preview and their class times will be removed. Your own courses, terms, periods, and linked tasks stay.")
        case .term:
            return String(localized: "This empty term will be deleted. Other terms and courses stay.")
        case .holiday:
            return String(localized: "Classes on these dates will follow the term's schedule again.")
        }
    }
}

/// Matches the home hidden-card capsules, tinting the selected term's glass.
private struct CourseTermGlass: ViewModifier {
    let selected: Bool
    @Environment(\.isPixel) private var isPixel
    @AppStorage(MacGlass.storageKey) private var macGlassStyle = MacGlass.liquid

    @ViewBuilder
    func body(content: Content) -> some View {
        if !selected {
            content.modifier(HomeTrayGlass())
        } else if isPixel {
            content.pixelAwareBackground(Color.accentColor, in: Capsule())
                .pixelPanel(.raised)
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *), MacGlass.usesLiquid(macGlassStyle) {
                content.glassEffect(.regular.tint(.accentColor).interactive(MacGlass.interactive), in: Capsule())
            } else {
                fallback(content)
            }
            #else
            fallback(content)
            #endif
        }
    }

    private func fallback(_ content: Content) -> some View {
        content.modifier(HomeTrayGlass())
            .background(Color.accentColor, in: Capsule())
    }
}

private struct CoursePeriodGeneratorView: View {
    @EnvironmentObject private var courseStore: CourseStore
    @EnvironmentObject private var calendarStore: CalendarStore
    let onClose: () -> Void
    @State private var generator: BellGenerator
    @State private var confirmDiscard = false
    private let initial: BellGenerator

    init(initial: BellGenerator, onClose: @escaping () -> Void) {
        self.initial = initial
        self.onClose = onClose
        _generator = State(initialValue: initial)
    }

    private var hasChanges: Bool { generator != initial }

    var body: some View {
        NavigationStack {
            AppForm {
                Section {
                    CourseStepRow(title: "Periods a day", valueText: "\(generator.count)", value: Binding(
                        get: { generator.count },
                        set: { count in
                            generator.count = count
                            generator.lunchAfter = min(generator.lunchAfter, count)
                            generator.dinnerAfter = min(generator.dinnerAfter, count)
                        }
                    ), range: 1...20)
                    DatePicker("First class", selection: courseMinuteBinding({ generator.firstStart }, { generator.firstStart = $0 }),
                               displayedComponents: .hourAndMinute)
                    .course24HourTime()
                    CourseStepRow(title: "Class length", valueText: String(localized: "\(generator.classMinutes) min"),
                                  value: Binding(get: { generator.classMinutes / 5 }, set: { generator.classMinutes = $0 * 5 }), range: 2...36)
                    CourseStepRow(title: "Break", valueText: String(localized: "\(generator.breakMinutes) min"),
                                  value: Binding(get: { generator.breakMinutes / 5 }, set: { generator.breakMinutes = $0 * 5 }), range: 0...12)
                    CourseStepRow(title: "Lunch after",
                                  valueText: generator.lunchAfter == 0 ? String(localized: "None") : String(localized: "Period \(generator.lunchAfter)"),
                                  value: $generator.lunchAfter, range: 0...generator.count)
                    if generator.lunchAfter > 0 {
                        DatePicker("Afternoon starts", selection: courseMinuteBinding({ generator.afternoonStart }, { generator.afternoonStart = $0 }),
                                   displayedComponents: .hourAndMinute)
                        .course24HourTime()
                    }
                    CourseStepRow(title: "Dinner after",
                                  valueText: generator.dinnerAfter == 0 ? String(localized: "None") : String(localized: "Period \(generator.dinnerAfter)"),
                                  value: $generator.dinnerAfter, range: 0...generator.count)
                    if generator.dinnerAfter > 0 {
                        DatePicker("Evening starts", selection: courseMinuteBinding({ generator.eveningStart }, { generator.eveningStart = $0 }),
                                   displayedComponents: .hourAndMinute)
                        .course24HourTime()
                    }
                }.pixelFormSection()
            }
            .navigationTitle("Generate periods")
            .menusPixelPage(title: "Generate periods")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasChanges { confirmDiscard = true } else { onClose() }
                    }
                    .tint(.primary)
                    .keyboardShortcut(.cancelAction)
                    .discardChangesPopover(isPresented: $confirmDiscard, dismissesSheetImmediately: true) { onClose() }
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        let previous = courseStore.book.bell
                        courseStore.update { $0.bellGenerator = generator; $0.bell = BellSchedule(periods: generator.build()) }
                        courseStore.rebuildAll(calendarStore, previousBell: previous)
                        onClose()
                    }
                    .appConfirmationButton()
                }
                .pixelHidesGlass()
            }
        }
        .interactiveDismissDisabled(hasChanges)
    }
}

// MARK: - Add holiday

private struct HolidayCandidate: Identifiable {
    let id: String
    let calendarId: String
    let name: String
    let start: Int64
    let end: Int64
}

struct CourseAddHolidayView: View {
    let termId: String
    @EnvironmentObject private var courseStore: CourseStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.dismiss) private var dismiss
    @State private var fromCalendar = false
    @State private var name = ""
    @State private var start = Date()
    @State private var end = Date()
    @State private var calendarFilter: String?
    @State private var chosen: Set<String> = []
    @State private var candidates: [HolidayCandidate]?
    @State private var loaded = false

    var body: some View {
        let term = courseStore.book.term(termId)
        AppForm {
            Section {
                CourseSegmentedPicker("Source", options: [(false, "Choose dates"), (true, "From calendar")], selection: $fromCalendar)
                .labelsHidden()
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }.pixelFormSection()
            if !fromCalendar {
                Section {
                    TextField("Holiday name (optional)", text: $name)
                    DatePicker("Start date", selection: Binding(get: { start }, set: { start = $0; if end < $0 { end = $0 } }),
                               displayedComponents: .date)
                    DatePicker("End date", selection: Binding(get: { end }, set: { end = $0; if start > $0 { start = $0 } }),
                               displayedComponents: .date)
                } footer: {
                    Text("Both dates are included. Classes on these days will be skipped.")
                }.pixelFormSection()
            } else {
                let all = candidates ?? []
                let calendars = calendarStore.calendars.filter { cal in all.contains { $0.calendarId == cal.id } }
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            CourseChip(title: String(localized: "All calendars"), selected: calendarFilter == nil) { calendarFilter = nil }
                            ForEach(calendars) { cal in
                                CourseChip(title: cal.name, selected: calendarFilter == cal.id) { calendarFilter = cal.id }
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    Text("Select one or more events in this term. Selected dates are copied into the term and won't update automatically if the calendar changes.")
                }.pixelFormSection()
                let visible = all.filter { calendarFilter == nil || $0.calendarId == calendarFilter }
                Section {
                    if candidates == nil {
                        ProgressView()
                    } else if visible.isEmpty {
                        Text("No calendar events in this term.").foregroundStyle(.secondary)
                    }
                    ForEach(visible) { item in
                        Button {
                            if chosen.contains(item.id) { chosen.remove(item.id) } else { chosen.insert(item.id) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name.isEmpty ? String(localized: "Untitled") : item.name).foregroundStyle(.primary)
                                    let range = CourseDay.label(item.start) + (item.end != item.start ? " – " + CourseDay.label(item.end) : "")
                                    let cal = calendarStore.calendar(id: item.calendarId)?.name ?? ""
                                    Text([range, cal].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if chosen.contains(item.id) {
                                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }.pixelFormSection()
            }
        }
        .navigationTitle("Add holiday")
        .menusPixelPage(title: "Add holiday")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button { save() } label: { Image(systemName: "checkmark") }
                    .appConfirmationButton()
                    .accessibilityLabel(Text("Save"))
                    .disabled(term == nil || (fromCalendar && chosen.isEmpty))
            }
            .pixelHidesGlass()
        }
        .onAppear {
            guard !loaded, let term else { return }
            loaded = true
            let initial = min(max(CourseDay.today, term.firstWeekStart), term.lastDay)
            start = CourseDay.date(initial)
            end = start
        }
        .task(id: fromCalendar) {
            if fromCalendar && candidates == nil, let term { candidates = buildCandidates(term) }
        }
    }

    /// Each non-course event's consecutive days inside the term become one candidate range.
    private func buildCandidates(_ term: CourseTerm) -> [HolidayCandidate] {
        let first = term.firstWeekStart
        let last = term.lastDay
        var out: [HolidayCandidate] = []
        for event in calendarStore.events where event.course == nil {
            let days = Set(EventRecurrence.occurrences(of: event, from: CourseDay.date(first), to: CourseDay.date(last + 1))
                .flatMap { occ -> [Int64] in
                    let s = max(CourseDay.epochDay(occ.start), first)
                    // An end at midnight belongs to the previous day.
                    let endDate = occ.end > occ.start ? occ.end.addingTimeInterval(-1) : occ.end
                    let e = min(CourseDay.epochDay(endDate), last)
                    return s <= e ? Array(s...e) : []
                })
            var rangeStart: Int64?
            var previous: Int64 = 0
            for day in days.sorted() + [Int64.max] {
                if let s = rangeStart, day != previous + 1 {
                    out.append(HolidayCandidate(id: "\(event.id):\(s)", calendarId: event.calendarId, name: event.title, start: s, end: previous))
                    rangeStart = nil
                }
                if day == Int64.max { break }
                if rangeStart == nil { rangeStart = day }
                previous = day
            }
        }
        return out.sorted { ($0.start, $0.name) < ($1.start, $1.name) }
    }

    private func save() {
        let additions: [TermBreak]
        if fromCalendar {
            additions = (candidates ?? []).filter { chosen.contains($0.id) }.map {
                TermBreak(startEpochDay: $0.start, endEpochDay: $0.end, name: $0.name.trimmingCharacters(in: .whitespaces))
            }
        } else {
            additions = [TermBreak(startEpochDay: CourseDay.epochDay(start), endEpochDay: CourseDay.epochDay(end),
                                   name: name.trimmingCharacters(in: .whitespaces))]
        }
        guard !additions.isEmpty else { return }
        courseStore.update { b in
            guard let i = b.terms.firstIndex(where: { $0.id == termId }) else { return }
            for item in additions where !b.terms[i].breaks.contains(item) { b.terms[i].breaks.append(item) }
        }
        courseStore.rebuildAll(calendarStore)
        dismiss()
    }
}

// MARK: - ICS import

struct CourseIcsImportView: View {
    @EnvironmentObject private var courseStore: CourseStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var pasted = ""
    @State private var loading = false
    @State private var error: String?
    @State private var fetched: [CalendarEvent] = []
    @State private var chosen: Set<String> = []

    private var grouped: [(String, [CalendarEvent])] {
        var order: [String] = []
        var map: [String: [CalendarEvent]] = [:]
        for e in fetched where !e.allDay {
            let title = e.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if map[title] == nil { order.append(title) }
            map[title, default: []].append(e)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    var body: some View {
        AppForm {
            Section {
                TextField("ICS link (webcal:// or https://)", text: $url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    fetch()
                } label: {
                    if loading { Text("Loading…") } else { Text("Fetch") }
                }
                .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty || loading)
            }.pixelFormSection()
            Section {
                TextField("…or paste ICS text", text: $pasted, axis: .vertical)
                    .lineLimit(3...8)
                    .font(.footnote.monospaced())
                Button("Read pasted text") {
                    let feed = CalendarICS.parse(pasted)
                    if feed.events.isEmpty && !pasted.contains("BEGIN:VCALENDAR") {
                        error = String(localized: "Not valid ICS text.")
                    } else {
                        loaded(feed.events)
                    }
                }
                .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } footer: {
                if let error { Text(error).foregroundStyle(.red) }
            }.pixelFormSection()
            let groups = grouped
            if !groups.isEmpty {
                Section {
                    ForEach(groups, id: \.0) { entry in
                        let title = entry.0
                        let events = entry.1
                        Button {
                            if chosen.contains(title) { chosen.remove(title) } else { chosen.insert(title) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(title.isEmpty ? String(localized: "Untitled") : title).foregroundStyle(.primary)
                                    Text(events.prefix(3).map(describe).joined(separator: "; "))
                                        .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                                }
                                Spacer()
                                if chosen.contains(title) {
                                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Preview — tick the courses to import")
                } footer: {
                    Text("Imported into the current term; times matching a period snap to it. Tap ✓ to import.")
                }.pixelFormSection()
            }
        }
        .navigationTitle("Import from ICS")
        .menusPixelPage(title: "Import from ICS")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button { save() } label: { Image(systemName: "checkmark") }
                    .appConfirmationButton()
                    .accessibilityLabel(Text("Import"))
                    .disabled(chosen.isEmpty)
            }
            .pixelHidesGlass()
        }
    }

    private func describe(_ e: CalendarEvent) -> String {
        let day = CourseDay.isoWeekday(CourseDay.epochDay(e.startAt))
        var text = "\(courseWeekdayShort(day)) \(minuteText(CourseDay.minuteOfDay(e.startAt)))-\(minuteText(CourseDay.minuteOfDay(e.endAt)))"
        if e.repeatRule?.isActive == true { text += " " + String(localized: "repeating") }
        if !e.locationName.isEmpty { text += " @\(e.locationName)" }
        return text
    }

    private func loaded(_ events: [CalendarEvent]) {
        fetched = events
        chosen = Set(events.filter { !$0.allDay }.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) })
        error = events.isEmpty ? String(localized: "No events found.") : nil
    }

    private func fetch() {
        let link = url.trimmingCharacters(in: .whitespaces)
        guard !link.isEmpty, !loading else { return }
        loading = true
        Task {
            do {
                let feed = try await CalendarICS.fetch(link)
                loaded(feed.events)
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }

    private func save() {
        let book = courseStore.book
        guard let term = book.currentTerm else { return }
        let calId = courseStore.calendarId(calendarStore)
        var colorIndex = book.courses.count
        var newCourses: [Course] = []
        var built: [CalendarEvent] = []
        for (title, events) in grouped where chosen.contains(title) {
            let course = Course(name: title.isEmpty ? String(localized: "Course") : title,
                                colorArgb: courseColorChoices[colorIndex % courseColorChoices.count], termId: term.id)
            let courseEvents = icsEventsToSlots(courseId: course.id, events: events, term: term, bell: book.bell).compactMap { slot, source -> CalendarEvent? in
                guard var e = buildCourseEvent(existing: nil, course: course, slot: slot, term: term, bell: book.bell, calendarId: calId) else { return nil }
                e.notes = source.notes
                e.alertMinutes = source.alertMinutes
                return e
            }
            // Skip courses with no classes in this term instead of creating empty ones.
            if !courseEvents.isEmpty {
                colorIndex += 1
                newCourses.append(course)
                built += courseEvents
            }
        }
        courseStore.update { $0.courses += newCourses }
        for e in built { calendarStore.saveEvent(e) }
        dismiss()
    }
}
