import SwiftUI
import UniformTypeIdentifiers

/// Native linked-item header used by countdown and stopwatch (Android TimerLinkHeader).
@MainActor
struct TimerLinkHeader: View {
    let mode: TimerMode
    var fullscreen = false
    @EnvironmentObject private var timerStore: TimerStore
    @Environment(\.dismiss) private var dismiss
    @State private var showPicker = false
    @State private var linkTargeted = false
    @State private var detailLink: TimerLink?

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    Button { showPicker = true } label: { Label("Change", systemImage: "arrow.triangle.2.circlepath") }
                    if let link = timerStore.link(for: mode) {
                        Button { timerStore.removeLink(mode, target: link) } label: { Label("Unlink", systemImage: "link.badge.plus") }
                    }
                    Button { showPicker = true } label: { Label("Add Link", systemImage: "plus") }
                    if mode == .countdown {
                        Toggle(isOn: Binding(get: { timerStore.completeReminderOnFinish }, set: { timerStore.setCompleteReminderOnFinish($0) })) {
                            Label("Complete When Finished", systemImage: "checkmark.circle")
                        }
                    }
                    if !timerStore.links(for: mode).isEmpty {
                        Button(role: .destructive) { timerStore.unlinkAll(mode) } label: { Label("Unlink All", systemImage: "trash") }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: timerStore.link(for: mode).map { $0.kind.icon } ?? "link")
                            .foregroundStyle(timerStore.link(for: mode)?.color ?? .secondary)
                        Text(timerStore.link(for: mode)?.titleSnapshot ?? String(localized: "Link Timer"))
                            .font(.subheadline.weight(.semibold)).lineLimit(1)
                        if timerStore.links(for: mode).count > 1 {
                            Text("+\(timerStore.links(for: mode).count - 1)").font(.caption.weight(.bold))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Color.secondary.opacity(0.2)))
                        }
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(linkTargeted ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .dropDestination(for: String.self) { values, _ in
                    guard let value = values.first else { return false }
                    if let link = TimerDropLink.read(value) { timerStore.addLink(mode, link); return true }
                    return false
                } isTargeted: { linkTargeted = $0 }
                if let link = timerStore.link(for: mode) {
                    Button { detailLink = link } label: { Image(systemName: "info.circle") }.buttonStyle(.plain)
                }
            }
            if !fullscreen, !timerStore.links(for: mode).isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(timerStore.links(for: mode)) { link in
                            Button { showPicker = true } label: {
                                HStack(spacing: 4) {
                                    Circle().fill(link.color).frame(width: 6, height: 6)
                                    Text(link.titleSnapshot).font(.caption).lineLimit(1)
                                    if let start = link.startDate { Text(start.formatted(date: .omitted, time: .shortened)).font(.caption2) }
                                }.padding(.horizontal, 9).padding(.vertical, 5)
                                    .background(Capsule().fill(Color.secondary.opacity(0.1)))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            TimerLinkNotices(mode: mode)
        }
        .sheet(isPresented: $showPicker) { TimerLinkPickerSheet(mode: mode) }
        .sheet(item: $detailLink) { link in
            NavigationStack {
                TimerLinkDetailView(link: link)
                    .navigationTitle("Linked Item").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { detailLink = nil } } }
            }
        }
    }
}

@MainActor
private struct TimerLinkNotices: View {
    let mode: TimerMode
    @EnvironmentObject private var store: TimerStore
    var body: some View {
        VStack(spacing: 6) {
            if let notice = store.shortTimerNotice, notice.mode == mode {
                HStack {
                    Text("Short timers under 30 seconds are not logged.").font(.caption).foregroundStyle(.secondary)
                    Button("Log") { store.logShortRun() }.font(.caption.weight(.semibold))
                }.padding(.horizontal, 10).padding(.vertical, 6).reminderGlass(cornerRadius: 12)
            }
            if !store.lastRecordGroup.isEmpty, store.lastRecordGroup.first?.mode == mode {
                HStack {
                    Text("Logged \(timerLogWords(store.lastRecordGroup.reduce(0) { $0 + $1.activeMs }))").font(.caption)
                    Spacer()
                    Button("Undo") { store.undoLastRecord() }.font(.caption.weight(.semibold))
                }.padding(.horizontal, 10).padding(.vertical, 6).reminderGlass(cornerRadius: 12)
            }
            if let notice = store.reminderCompletionNotice, notice.link.kind == .reminder {
                HStack {
                    Text(notice.completed ? "Linked reminder completed" : "Linked reminder finished").font(.caption)
                    Spacer()
                    if notice.completed {
                        Button("Undo") { store.undoReminderCompletion() }.font(.caption.weight(.semibold))
                    } else {
                        Button("Complete") { store.completePendingReminder() }.font(.caption.weight(.semibold))
                    }
                    Button { store.dismissReminderCompletion() } label: { Image(systemName: "xmark") }.font(.caption)
                }.padding(.horizontal, 10).padding(.vertical, 6).reminderGlass(cornerRadius: 12)
            }
            if store.restoredMode == mode {
                HStack { Text("Previous timer restored").font(.caption).foregroundStyle(.secondary); Spacer() }
            }
        }
    }
}

/// Native searchable Events / Reminders / Countdowns picker. Course is absent because iOS has no course repository.
@MainActor
struct TimerLinkPickerSheet: View {
    let mode: TimerMode
    var initialSelection: Set<TimerLink> = []
    var allowsMultiple = false
    var onSelect: (([TimerLink]) -> Void)?
    @EnvironmentObject private var timerStore: TimerStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @Environment(\.dismiss) private var dismiss
    @State private var kind: TimerLinkKind = .event
    @State private var search = ""
    @State private var day = Date()
    @State private var selected: Set<TimerLink>

    init(mode: TimerMode, initialSelection: Set<TimerLink> = [], allowsMultiple: Bool = false, onSelect: (([TimerLink]) -> Void)? = nil) {
        self.mode = mode; self.initialSelection = initialSelection
        self.allowsMultiple = allowsMultiple; self.onSelect = onSelect
        _selected = State(initialValue: initialSelection)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Category", selection: $kind) {
                        ForEach(TimerLinkKind.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                    TextField("Search", text: $search)
                    if kind == .event {
                        DatePicker("Date", selection: $day, displayedComponents: .date)
                        HStack {
                            Button("Happening Now") { search = String(localized: "__happening_now__") }
                            Button("Later") { search = String(localized: "__later__") }
                            Button("All-Day") { search = String(localized: "__all_day__") }
                        }.font(.caption)
                    }
                }
                Section("Results") {
                    ForEach(results) { link in
                        Button { select(link) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: link.kind.icon).foregroundStyle(link.color)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(link.titleSnapshot).lineLimit(2)
                                    if let start = link.startDate {
                                        Text(start.formatted(date: .abbreviated, time: link.allDay ? .omitted : .shortened)).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if selected.contains(link) { Image(systemName: "checkmark.circle.fill").foregroundStyle(.accentColor) }
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Link Timer").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Link") { apply(); dismiss() }.disabled(selected.isEmpty) }
            }
            .onAppear { if timerStore.link(for: mode) == nil, kind == .event { /* keep the default category */ } }
        }
    }

    private var results: [TimerLink] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let links: [TimerLink]
        switch kind {
        case .event:
            let cal = Calendar.current
            let start = cal.startOfDay(for: day), end = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
            let now = Date()
            links = calendarStore.occurrences(from: start, to: end).filter { occ in
                if query == String(localized: "__happening_now__") { return occ.start <= now && occ.end > now }
                if query == String(localized: "__later__") { return occ.start > now }
                if query == String(localized: "__all_day__") { return occ.event.allDay }
                if !query.isEmpty { return occ.event.title.localizedCaseInsensitiveContains(query) || occ.event.notes.localizedCaseInsensitiveContains(query) }
                return true
            }.map { occ in
                TimerLink(kind: .event, targetId: occ.event.id,
                          occurrenceStartAt: Int64(occ.start.timeIntervalSince1970 * 1000),
                          occurrenceEndAt: Int64(occ.end.timeIntervalSince1970 * 1000),
                          containerId: occ.event.calendarId, titleSnapshot: occ.event.title,
                          colorArgb: calendarStore.calendar(id: occ.event.calendarId)?.colorArgb, allDay: occ.event.allDay)
            }
        case .reminder:
            links = reminderStore.reminderLists.flatMap { list in list.reminders.filter { !$0.completed }.map { r in
                TimerLink(kind: .reminder, targetId: r.id, occurrenceStartAt: r.effectiveDueAt.map { Int64($0.timeIntervalSince1970 * 1000) },
                          containerId: list.id, titleSnapshot: r.title, colorArgb: list.colorArgb)
            } }.filter { query.isEmpty || $0.titleSnapshot.localizedCaseInsensitiveContains(query) }
                .sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
        case .countdown:
            links = countdownStore.items.compactMap { item -> TimerLink? in
                let date = item.displayDate() ?? item.reminder.dueAt
                return TimerLink(kind: .countdown, targetId: item.id,
                                 occurrenceStartAt: date.map { Int64($0.timeIntervalSince1970 * 1000) },
                                 containerId: nil, titleSnapshot: item.title, colorArgb: item.resolvedArgb)
            }.filter { query.isEmpty || $0.titleSnapshot.localizedCaseInsensitiveContains(query) }
        }
        return Array(links.prefix(300))
    }
    private func select(_ link: TimerLink) {
        if !allowsMultiple {
            selected = [link]
            onSelect?(Array(selected))
            dismiss()
        } else if selected.contains(link) { selected.remove(link) } else { selected.insert(link) }
    }
    private func apply() {
        let links = selected.sorted { $0.titleSnapshot < $1.titleSnapshot }
        if let onSelect { onSelect(links) } else {
            if let first = links.first { timerStore.setLink(mode, first) }
            for link in links.dropFirst() { timerStore.addLink(mode, link) }
        }
    }
}

@MainActor
private struct TimerLinkDetailView: View {
    let link: TimerLink
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @Environment(\.dismiss) private var dismiss
    @State private var eventEditor: CalendarEventEditorView.Mode?
    @State private var reminderEditor: ReminderEditorView.Mode?
    @State private var showCountdownEditor = false
    var body: some View {
        let entries = store.logs.activeEntries.filter { $0.link.sameTarget(link) }.sorted { $0.endedAt > $1.endedAt }
        List {
            Section {
                Button { viewSource() } label: { Label("View", systemImage: "arrow.up.forward.app") }
                Label(link.titleSnapshot, systemImage: link.kind.icon).foregroundStyle(link.color)
                if let start = link.startDate {
                    LabeledContent("Date", value: start.formatted(date: .abbreviated, time: link.allDay ? .omitted : .shortened))
                }
                if let end = link.endDate {
                    LabeledContent("Duration", value: timerLogWords(Int64(end.timeIntervalSince(start ?? end) * 1000)))
                }
            }
            Section("Logged Time") {
                HStack {
                    Text("Total").font(.headline)
                    Spacer()
                    Text(timerLogWords(entries.reduce(0) { $0 + $1.activeMs })).font(.headline).monospacedDigit()
                }
                if entries.isEmpty { Text("No time logged").foregroundStyle(.secondary) }
                ForEach(entries) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.mode.title)
                            Text(Date(timeIntervalSince1970: Double(entry.startedAt) / 1000), format: .dateTime.month().day().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(timerLogWords(entry.activeMs)).monospacedDigit()
                    }.swipeActions(edge: .trailing) {
                        Button(role: .destructive) { store.logs.undo([entry.id]) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
        }
        .sheet(isPresented: Binding(get: { eventEditor != nil }, set: { if !$0 { eventEditor = nil } })) {
            if let mode = eventEditor {
                CalendarEventEditorView(mode: mode)
            }
        }
        .sheet(item: $reminderEditor) { ReminderEditorView(mode: $0) }
        .sheet(isPresented: $showCountdownEditor) {
            if let item = countdownStore.item(id: link.targetId) {
                CountdownItemEditor(original: item)
            } else {
                ContentUnavailableView("Countdown Deleted", systemImage: "trash")
            }
        }
    }
    private func viewSource() {
        switch link.kind {
        case .event: eventEditor = .edit(eventId: link.targetId)
        case .reminder: reminderEditor = .edit(reminderId: link.targetId)
        case .countdown: showCountdownEditor = true
        }
    }
}
enum TimerDropLink {
    static let type = UTType("com.glasmio.timer.link")
    static func write(_ link: TimerLink) -> String {
        guard let data = try? JSONEncoder().encode(link), let text = String(data: data, encoding: .utf8) else { return "" }
        UIPasteboard.general.setItems([[type.identifier: text]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
        return text
    }
    static func read(_ text: String) -> TimerLink? { try? JSONDecoder().decode(TimerLink.self, from: Data(text.utf8)) }
}
