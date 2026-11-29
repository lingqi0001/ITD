import SwiftUI

/// Built-in smart lists (Today, Scheduled, All, Flagged, Urgent, Completed), grouped like Apple Reminders.
struct SmartListDetailView: View {
    let kind: SmartListKind

    @EnvironmentObject private var store: ReminderStore

    @State private var editorMode: ReminderEditorView.Mode?
    @State private var confirmClearAll = false

    private struct RowGroup: Identifiable {
        let id: String
        let title: String
        let color: Color?
        let refs: [ReminderRef]
    }

    /// Today / Scheduled mix lists in one section, so rows name their list.
    private var showsListName: Bool { kind == .today || kind == .scheduled }

    var body: some View {
        let groups = makeGroups()
        let isEmpty = groups.isEmpty

        List {
            Text(kind.title)
                .font(.largeTitle.bold())
                .foregroundStyle(kind.tint)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))

            ForEach(groups) { group in
                Section {
                    ForEach(group.refs) { ref in
                        ReminderRow(ref: ref, showListName: showsListName, showCompletedDate: kind == .completed) {
                            editorMode = .edit(reminderId: ref.id)
                        }
                        .reminderRowActions(ref) {
                            editorMode = .edit(reminderId: ref.id)
                        }
                    }
                } header: {
                    Text(group.title)
                        .font(.title3.bold())
                        .foregroundStyle(group.color ?? Color.primary)
                        .textCase(nil)
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if isEmpty {
                ContentUnavailableView("No Reminders", systemImage: kind.systemImage)
                    .allowsHitTesting(false)
            }
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Color.clear.frame(width: 1, height: 1)
            }
            if kind == .completed {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(role: .destructive) {
                            confirmClearAll = true
                        } label: {
                            Label("Clear All Completed", systemImage: "trash")
                        }
                    } label: {
                        Text("Clear")
                    }
                    .disabled(isEmpty)
                }
            } else {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button {
                        editorMode = .new(listId: nil, preset: kind)
                    } label: {
                        Label("New Reminder", systemImage: "plus.circle.fill")
                            .labelStyle(.titleAndIcon)
                            .font(.body.bold())
                    }
                    .tint(kind.tint)
                    Spacer()
                }
            }
        }
        .tint(kind.tint)
        .sheet(item: $editorMode) { mode in
            ReminderEditorView(mode: mode)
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
    }

    // MARK: - Grouping

    private func makeGroups() -> [RowGroup] {
        let refs = store.reminders(for: kind)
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
