import SwiftUI

struct RecentlyDeletedView: View {
    private enum ExtraDeletedItem: Identifiable {
        case event(DeletedCalendarEvent)
        case countdown(DeletedCountdown)

        var id: String {
            switch self {
            case .event(let e): return "event:\(e.event.id)"
            case .countdown(let c): return "countdown:\(c.id)"
            }
        }
        var title: String {
            switch self {
            case .event(let e): return e.event.title.isEmpty ? String(localized: "New Event") : e.event.title
            case .countdown(let c): return c.item.title
            }
        }
        var notes: String {
            switch self {
            case .event(let e): return e.event.notes
            case .countdown(let c): return c.item.descriptionText
            }
        }
        var deletedAt: Date {
            switch self {
            case .event(let e): return e.deletedAt
            case .countdown(let c): return c.deletedAt
            }
        }
    }

    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    @State private var query = ""
    @State private var pendingRecover: DeletedReminder?
    @State private var pendingRecoverExtra: ExtraDeletedItem?
    @State private var pendingDeleteExtra: ExtraDeletedItem?
    @State private var pendingDeleteIds: Set<String> = []
    @State private var confirmDelete = false
    @State private var confirmDeleteAll = false
    @State private var selected: Set<String> = []
    @State private var selecting = false
    @State private var editMode: EditMode = .inactive
    @State private var showRestoreDestination = false
    @State private var moveIds: Set<String> = []

    private var items: [DeletedReminder] {
        let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        return store.recentlyDeleted.filter { $0.deletedAt > cutoff }
    }
    private var extraItems: [ExtraDeletedItem] {
        calendarStore.visibleDeletedEvents.map(ExtraDeletedItem.event)
            + countdownStore.visibleDeletedCountdowns.map(ExtraDeletedItem.countdown)
    }
    private var visibleItems: [DeletedReminder] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return items }
        return items.filter { $0.reminder.title.localizedCaseInsensitiveContains(term) || $0.reminder.notes.localizedCaseInsensitiveContains(term) }
    }
    private var visibleExtras: [ExtraDeletedItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return extraItems }
        return extraItems.filter { $0.title.localizedCaseInsensitiveContains(term) || $0.notes.localizedCaseInsensitiveContains(term) }
    }
    private var allEmpty: Bool { items.isEmpty && extraItems.isEmpty }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Items are available here for 30 days. After that time, they will be permanently deleted.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    ForEach(visibleItems) { item in
                        row(item)
                    }
                    .onMove { source, destination in
                        guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        var ids = items.map(\.id)
                        ids.move(fromOffsets: source, toOffset: destination)
                        store.reorderRecentlyDeleted(ids)
                    }
                }
                if !visibleExtras.isEmpty {
                    Section("Calendar & Countdowns") {
                        ForEach(visibleExtras) { extra in
                            extraRow(extra)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(isPixel ? .hidden : .automatic)
            .background { if isPixel { ListPixelPageBackground() } }
            .environment(\.editMode, $editMode)
            .searchable(text: $query, prompt: Text("Search"))
            .overlay {
                if allEmpty {
                    if isPixel {
                        VStack(spacing: 14) {
                            PixelSymbol("trash", color: px.inkDim, rows: 20, cell: 2)
                            ListPixelEmptyState(text: String(localized: "No Recently Deleted Reminders"))
                        }
                        .allowsHitTesting(false)
                    } else {
                        ContentUnavailableView("No Recently Deleted Reminders", systemImage: "trash").allowsHitTesting(false)
                    }
                } else if visibleItems.isEmpty && visibleExtras.isEmpty {
                    ContentUnavailableView.search(text: query).allowsHitTesting(false)
                }
            }
            .navigationTitle("Recently Deleted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(selecting ? "Cancel" : "Done") {
                        if selecting { finishSelection() }
                        else if editMode.isEditing { editMode = .inactive }
                        else { dismiss() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if editMode.isEditing {
                        Button("Done") { editMode = .inactive }
                    } else if selecting {
                        Button(selected.count == items.count ? "Deselect All" : "Select All") {
                            selected = selected.count == items.count ? [] : Set(items.map(\.id))
                        }
                    } else {
                        Menu {
                            if !items.isEmpty {
                                Button { selecting = true; selected = [] } label: { Label("Select Reminders", systemImage: "checkmark.circle") }
                                Button { editMode = .active } label: { Label("Reorder", systemImage: "line.3.horizontal") }
                                    .disabled(!query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                            Button {
                                recover(Set(items.map(\.id)), to: nil)
                                calendarStore.recoverAllDeletedEvents()
                                countdownStore.recoverAllDeletedCountdowns(in: store)
                            } label: { Label("Recover All", systemImage: "arrow.uturn.backward") }
                            Button(role: .destructive) { confirmDeleteAll = true } label: { Label("Delete All", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .tint(.primary)
                        .disabled(allEmpty)
                    }
                }
                if selecting {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button("Move") { moveIds = selected; showRestoreDestination = true }.disabled(selected.isEmpty)
                        Spacer()
                        Button("Delete", role: .destructive) { pendingDeleteIds = selected; confirmDelete = true }.disabled(selected.isEmpty)
                    }
                }
            }
            .alert("Recover Reminder?", isPresented: Binding(get: { pendingRecover != nil }, set: { if !$0 { pendingRecover = nil } })) {
                Button("Cancel", role: .cancel) { pendingRecover = nil }
                Button("Recover") { if let item = pendingRecover { recover([item.id], to: nil) }; pendingRecover = nil }
            } message: { Text("To edit a recently deleted reminder, recover it first.") }
            .alert("Recover Item?", isPresented: Binding(get: { pendingRecoverExtra != nil }, set: { if !$0 { pendingRecoverExtra = nil } })) {
                Button("Cancel", role: .cancel) { pendingRecoverExtra = nil }
                Button("Recover") { if let extra = pendingRecoverExtra { recoverExtra(extra) }; pendingRecoverExtra = nil }
            } message: { Text("To edit a recently deleted item, recover it first.") }
            .confirmationDialog("Delete permanently?", isPresented: Binding(get: { confirmDelete || pendingDeleteExtra != nil }, set: { if !$0 { confirmDelete = false; pendingDeleteExtra = nil } }), titleVisibility: .visible) {
                Button("Delete Permanently", role: .destructive) {
                    if let extra = pendingDeleteExtra {
                        permanentlyDeleteExtra(extra)
                        pendingDeleteExtra = nil
                    } else {
                        pendingDeleteIds.forEach(store.permanentlyDelete)
                        pendingDeleteIds = []
                        finishSelection()
                    }
                }
                Button("Cancel", role: .cancel) { pendingDeleteIds = []; pendingDeleteExtra = nil }
            } message: { Text("This cannot be undone.") }
            .confirmationDialog("Delete all items permanently?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Delete All", role: .destructive) {
                    store.clearRecentlyDeleted()
                    calendarStore.clearDeletedEvents()
                    countdownStore.clearDeletedCountdowns()
                    finishSelection()
                }
                Button("Cancel", role: .cancel) { }
            } message: { Text("This cannot be undone.") }
            .confirmationDialog("Move to List", isPresented: $showRestoreDestination, titleVisibility: .visible) {
                ForEach(store.reminderLists) { list in Button(list.name) { recover(moveIds, to: list.id) } }
                Button("Cancel", role: .cancel) { moveIds = [] }
            }
            .onChange(of: items.map(\.id)) { _, ids in selected.formIntersection(ids) }
        }
    }

    private func row(_ item: DeletedReminder) -> some View {
        Button {
            if selecting {
                if !selected.insert(item.id).inserted { selected.remove(item.id) }
            } else {
                pendingRecover = item
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                if isPixel {
                    PixelCheckBox(isOn: selecting && selected.contains(item.id),
                                  ring: selecting && selected.contains(item.id) ? Color.blue : px.inkDim.opacity(0.65), fill: .blue)
                } else {
                    Image(systemName: selecting && selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selecting && selected.contains(item.id) ? Color.blue : Color.secondary)
                        .font(.title3)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.reminder.title).foregroundStyle(.primary)
                    if !item.reminder.notes.isEmpty { Text(item.reminder.notes).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                    Text("Deleted \(item.deletedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listPixelRowRule(inset: 36)
        .moveDisabled(selecting || !query.isEmpty)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if !selecting { Button { recover([item.id], to: nil) } label: { ListPixelSwipeLabel(title: "Recover", systemImage: "arrow.uturn.backward") }.tint(.blue) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !selecting { Button(role: .destructive) { pendingDeleteIds = [item.id]; confirmDelete = true } label: { ListPixelSwipeLabel(title: "Delete", systemImage: "trash.fill") }.tint(.red) }
        }
        .contextMenu {
            if !selecting {
                Button { recover([item.id], to: nil) } label: { Label("Recover", systemImage: "arrow.uturn.backward") }
                Button { moveIds = [item.id]; showRestoreDestination = true } label: { Label("Move", systemImage: "folder") }
                Button(role: .destructive) { pendingDeleteIds = [item.id]; confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
            }
        }
    }

    private func extraRow(_ extra: ExtraDeletedItem) -> some View {
        Button {
            pendingRecoverExtra = extra
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: {
                    switch extra {
                    case .event: return "calendar"
                    case .countdown: return "hourglass"
                    }
                }())
                .foregroundStyle(.secondary)
                .font(.title3)
                VStack(alignment: .leading, spacing: 4) {
                    Text(extra.title).foregroundStyle(.primary)
                    if !extra.notes.isEmpty { Text(extra.notes).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                    Text("Deleted \(extra.deletedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listPixelRowRule(inset: 36)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { recoverExtra(extra) } label: { ListPixelSwipeLabel(title: "Recover", systemImage: "arrow.uturn.backward") }.tint(.blue)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { pendingDeleteExtra = extra } label: { ListPixelSwipeLabel(title: "Delete", systemImage: "trash.fill") }.tint(.red)
        }
        .contextMenu {
            Button { recoverExtra(extra) } label: { Label("Recover", systemImage: "arrow.uturn.backward") }
            Button(role: .destructive) { pendingDeleteExtra = extra } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func finishSelection() { selecting = false; selected = [] }
    private func recover(_ ids: Set<String>, to listId: String?) {
        _ = store.restoreDeleted(Array(ids), to: listId)
        moveIds = []
        finishSelection()
    }
    private func recoverExtra(_ extra: ExtraDeletedItem) {
        switch extra {
        case .event(let e): calendarStore.recoverDeletedEvent(id: e.event.id)
        case .countdown(let c): countdownStore.recoverDeletedCountdown(id: c.id, in: store)
        }
    }
    private func permanentlyDeleteExtra(_ extra: ExtraDeletedItem) {
        switch extra {
        case .event(let e): calendarStore.permanentlyDeleteEvent(id: e.event.id)
        case .countdown(let c): countdownStore.permanentlyDeleteCountdown(id: c.id)
        }
    }
}
