import SwiftUI

/// Built-in smart lists (Today, Scheduled, All, Flagged, Urgent, Completed), grouped like Apple Reminders.
struct SmartListDetailView: View {
    let kind: SmartListKind
    var includesSidebarUtilities = false

    @EnvironmentObject private var store: ReminderStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    @ObservedObject private var inlineEdit = InlineEditCoordinator.shared
    @State private var editorMode: ReminderEditorView.Mode?
    @State private var confirmClearAll = false
    @State private var showCompleted = false
    @State private var selecting = false
    @State private var selectedIds: Set<String> = []
    @State private var confirmDeleteSelected = false
    @State private var sortOrder: ListSortOrder = .manual
    @State private var ascending = true

    private struct RowGroup: Identifiable {
        let id: String
        let title: String
        let color: Color?
        let refs: [ReminderRef]
    }

    /// Today / Scheduled mix lists in one section, so rows name their list.
    private var showsListName: Bool { kind == .today || kind == .scheduled }
    /// Android SmartListDetailContent right-swipe actions per smart list.
    private var leadingSwipe: ReminderLeadingSwipe {
        switch kind {
        case .today, .scheduled: .reschedule
        case .completed: .dateTimeOnly
        case .flagged, .all, .urgent: .none
        }
    }

    var body: some View {
        let _ = DiagLog.shared.count("SmartListDetailView.body")
        let groups = makeGroups()
        return ScrollViewReader { proxy in
            reminderList(groups)
                .onChange(of: inlineEdit.newDraftId) { _, id in
                    if let id, groups.contains(where: { $0.refs.contains(where: { $0.id == id }) }) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
        }
    }

    private func reminderList(_ groups: [RowGroup]) -> some View {
        let isEmpty = groups.isEmpty
        return List {
            Group {
                if isPixel {
                    ListPixelTitle(text: String(localized: String.LocalizationValue(kind.englishTitle)), color: kind.tint, size: 34)
                } else {
                    Text(LocalizedStringKey(kind.englishTitle))
                        .font(.largeTitle.bold())
                        .foregroundStyle(kind.tint)
                }
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))

            ForEach(groups) { group in
                Section {
                    ForEach(group.refs) { ref in
                        HStack {
                            if selecting {
                                if isPixel {
                                    PixelCheckBox(isOn: selectedIds.contains(ref.id), ring: selectedIds.contains(ref.id) ? Color.blue : px.inkDim, fill: .blue)
                                } else {
                                    Image(systemName: selectedIds.contains(ref.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selectedIds.contains(ref.id) ? Color.blue : Color.secondary)
                                }
                            }
                            ReminderRow(ref: ref, showListName: showsListName, showCompletedDate: kind == .completed) {
                                editorMode = .edit(reminderId: ref.id)
                            }
                            .allowsHitTesting(!selecting)
                            .reminderRowActions(ref, leading: leadingSwipe) { editorMode = .edit(reminderId: ref.id) }
                        }
                        .id(ref.id)
                        .contentShape(Rectangle())
                        .listRowSeparator(isPixel ? .hidden : .automatic)
                        .listRowBackground(Color.clear)
                        .onTapGesture { if selecting { if !selectedIds.insert(ref.id).inserted { selectedIds.remove(ref.id) } } }
                    }
                } header: {
                    Group {
                        if isPixel {
                            ListPixelHeader(text: group.title, color: group.color ?? px.ink, size: 20)
                        } else {
                            Text(group.title)
                                .font(.title3.bold())
                                .foregroundStyle(group.color ?? Color.primary)
                        }
                    }
                    .textCase(nil)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(ListPixelPageBackground())
        .overlay {
            if isEmpty {
                Group {
                    if isPixel {
                        VStack(spacing: 14) {
                            PixelSymbol(kind.systemImage, color: px.inkDim, rows: 20, cell: 2)
                            ListPixelEmptyState(text: String(localized: "No Reminders"))
                        }
                    } else {
                        ContentUnavailableView("No Reminders", systemImage: kind.systemImage)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .todoListScrollChrome(Text(LocalizedStringKey(kind.englishTitle)))
        .navigationTitle(Text(LocalizedStringKey(kind.englishTitle)))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if selecting {
                    Button("Done") { selecting = false; selectedIds.removeAll() }
                        .appConfirmationButton()
                } else {
                    AppMenu {
                        Button { selecting = true; selectedIds.removeAll() } label: { Label("Select Reminders", systemImage: "checkmark.circle") }
                        if kind != .completed {
                            Button { showCompleted.toggle() } label: {
                                Label(showCompleted ? "Hide Completed" : "Show Completed", systemImage: "eye")
                            }
                        }
                        AppMenu("Sort By") {
                            AppMenuPicker("Sort By", selection: $sortOrder) {
                                ForEach(ListSortOrder.allCases) { order in Text(order.titleKey).appMenuTag(order) }
                            }
                            if sortOrder != .manual { Button("Reverse Order") { ascending.toggle() } }
                        }
                        if kind == .completed {
                        Button(role: .destructive) {
                            confirmClearAll = true
                        } label: {
                            Label("Clear All Completed", systemImage: "trash").foregroundStyle(.red)
                        }
                        }
                        if includesSidebarUtilities {
                            AppMenuDivider()
                            SidebarRemindersMenuItems()
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .tint(.primary)
                }
            }
            .pixelHidesGlass()
            if selecting {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Select All") { selectedIds = Set(groups.flatMap(\.refs).map(\.id)) }
                    Spacer()
                    AppMenu {
                        Button {
                            for id in selectedIds where store.reminder(id: id)?.reminder.completed == false { store.toggleCompleted(id) }
                            selectedIds.removeAll(); selecting = false
                        } label: { Label("Mark as Completed", systemImage: "checkmark.circle") }
                        Button {
                            for id in selectedIds where store.reminder(id: id)?.reminder.flagged == false { store.toggleFlag(id) }
                            selectedIds.removeAll(); selecting = false
                        } label: { Label("Star", systemImage: "star") }
                        AppMenu("Move to List") {
                            ForEach(store.reminderLists) { list in
                                Button(list.name) {
                                    for id in selectedIds {
                                        if let ref = store.reminder(id: id), ref.listId != list.id { store.updateReminder(ref.reminder, in: list.id) }
                                    }
                                    selectedIds.removeAll(); selecting = false
                                }
                            }
                        }
                    } label: { Label("Actions", systemImage: "ellipsis.circle") }
                    .disabled(selectedIds.isEmpty)
                    Button(role: .destructive) { confirmDeleteSelected = true } label: { Label("Delete", systemImage: "trash") }
                        .disabled(selectedIds.isEmpty)
                }
                .pixelHidesGlass()
            }
        }
        .chromeAddAction(.reminders, id: "smart-\(kind.rawValue)", enabled: kind != .completed && !selecting, tint: kind.tint) {
            if kind == .today, let target = store.reminderLists.first {
                // Android: Today's "+" adds an inline card due tonight at 18:00.
                var draft = Reminder(title: "")
                let evening = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: Date()) ?? Date()
                draft.dateEnabled = true
                draft.timeEnabled = true
                draft.dueAt = evening
                inlineEdit.newDraftId = draft.id
                withAnimation { store.addReminder(draft, to: target.id) }
            } else {
                editorMode = .new(listId: nil, preset: kind)
            }
        }
        .tint(kind.tint)
        .sheet(item: $editorMode) { mode in
            ReminderEditorView(mode: mode).appStores()
        }
        .confirmationDialog(
            "Clear all completed reminders?",
            isPresented: $confirmClearAll,
            titleVisibility: .visible
        ) {
            Button("Clear", role: .destructive) {
                withAnimation {
                    for list in store.reminderLists { store.deleteCompleted(in: list.id) }
                }
            }
        } message: {
            Text("Completed reminders will move to Recently Deleted.")
        }
        .confirmationDialog("Delete selected reminders?", isPresented: $confirmDeleteSelected, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                for id in selectedIds { store.deleteReminder(id) }
                selectedIds.removeAll(); selecting = false
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Grouping

    private func makeGroups() -> [RowGroup] {
        var refs = store.reminders(for: kind)
        if showCompleted && kind != .completed {
            refs += store.reminderLists.flatMap { list in
                list.reminders.filter { reminder in
                    guard reminder.completed else { return false }
                    var copy = reminder; copy.completed = false
                    return kind.matches(copy)
                }.map { ReminderRef(listId: list.id, reminder: $0) }
            }
        }
        if sortOrder != .manual {
            refs.sort { left, right in
                let a = left.reminder, b = right.reminder
                switch sortOrder {
                case .due: return ascending ? (a.dueAt ?? .distantFuture) < (b.dueAt ?? .distantFuture) : (a.dueAt ?? .distantFuture) > (b.dueAt ?? .distantFuture)
                case .created: return ascending ? a.createdAt < b.createdAt : a.createdAt > b.createdAt
                case .priority: return ascending ? a.priority < b.priority : a.priority > b.priority
                case .title: return ascending ? a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending : a.title.localizedCaseInsensitiveCompare(b.title) == .orderedDescending
                case .manual: return false
                }
            }
        }
        switch kind {
        case .today: return todayGroups(refs)
        case .scheduled: return scheduledGroups(refs)
        case .all, .flagged, .urgent, .completed: return listGroups(refs)
        }
    }

    /// One section per list, in list order.
    private func listGroups(_ refs: [ReminderRef]) -> [RowGroup] {
        store.reminderLists.compactMap { list -> RowGroup? in
            let items = refs.filter { $0.listId == list.id }
            guard !items.isEmpty else { return nil }
            return RowGroup(id: list.id, title: list.name, color: list.color, refs: items)
        }
    }

    /// Overdue first, then all-day, then Morning (< 12), Afternoon (< 17) and Tonight.
    private func todayGroups(_ refs: [ReminderRef]) -> [RowGroup] {
        let now = Date()
        var overdue: [ReminderRef] = []
        var allDay: [ReminderRef] = []
        var morning: [ReminderRef] = []
        var afternoon: [ReminderRef] = []
        var tonight: [ReminderRef] = []

        for ref in refs {
            let r = ref.reminder
            guard let due = r.effectiveDueAt else { continue }
            var cal = Calendar.current
            cal.timeZone = r.timeZone
            if cal.startOfDay(for: due) < cal.startOfDay(for: now) {
                overdue.append(ref)
            } else if !r.timeEnabled {
                allDay.append(ref)
            } else {
                let hour = cal.component(.hour, from: due)
                if hour < 12 {
                    morning.append(ref)
                } else if hour < 17 {
                    afternoon.append(ref)
                } else {
                    tonight.append(ref)
                }
            }
        }

        var result: [RowGroup] = []
        let buckets: [(String, String, [ReminderRef])] = [
            ("overdue", String(localized: "Overdue"), overdue),
            ("allDay", String(localized: "All Day"), allDay),
            ("morning", String(localized: "Morning"), morning),
            ("afternoon", String(localized: "Afternoon"), afternoon),
            ("tonight", String(localized: "Tonight"), tonight),
        ]
        for (id, title, items) in buckets where !items.isEmpty {
            result.append(RowGroup(id: id, title: title, color: id == "overdue" ? .red : nil, refs: items))
        }
        return result
    }

    /// "Past Due" first, then one section per calendar day (in each reminder's own time zone).
    private func scheduledGroups(_ refs: [ReminderRef]) -> [RowGroup] {
        let today = Calendar.current.startOfDay(for: Date())
        var pastDue: [ReminderRef] = []
        var keys: [String] = []
        var days: [String: Date] = [:]
        var buckets: [String: [ReminderRef]] = [:]

        for ref in refs {
            let r = ref.reminder
            guard let due = r.effectiveDueAt else { continue }
            var cal = Calendar.current
            cal.timeZone = r.timeZone
            let comps = cal.dateComponents([.year, .month, .day], from: due)
            let day = Calendar.current.date(from: comps) ?? due
            if day < today {
                pastDue.append(ref)
                continue
            }
            let key = "\(comps.year ?? 0)-\(comps.month ?? 0)-\(comps.day ?? 0)"
            if buckets[key] == nil {
                keys.append(key)
                days[key] = day
                buckets[key] = []
            }
            buckets[key, default: []].append(ref)
        }

        var result: [RowGroup] = []
        if !pastDue.isEmpty {
            result.append(RowGroup(id: "pastDue", title: String(localized: "Past Due"), color: .red, refs: pastDue))
        }
        let sortedKeys = keys.sorted { (days[$0] ?? .distantFuture) < (days[$1] ?? .distantFuture) }
        for key in sortedKeys {
            let day = days[key] ?? today
            result.append(RowGroup(id: key, title: ReminderFormatting.dayHeader(day), color: nil, refs: buckets[key] ?? []))
        }
        return result
    }
}

#Preview("Today") {
    NavigationStack {
        SmartListDetailView(kind: .today)
    }
    .environmentObject(ReminderStore.listViewsPreviewStore())
}

#Preview("Scheduled") {
    NavigationStack {
        SmartListDetailView(kind: .scheduled)
    }
    .environmentObject(ReminderStore.listViewsPreviewStore())
}

#Preview("Completed") {
    NavigationStack {
        SmartListDetailView(kind: .completed)
    }
    .environmentObject(ReminderStore.listViewsPreviewStore())
}
