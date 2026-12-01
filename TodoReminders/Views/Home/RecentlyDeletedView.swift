import SwiftUI

struct RecentlyDeletedView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    @State private var query = ""
    @State private var pendingRecover: DeletedReminder?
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
    private var visibleItems: [DeletedReminder] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return items }
        return items.filter { $0.reminder.title.localizedCaseInsensitiveContains(term) || $0.reminder.notes.localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Reminders are available here for 30 days. After that time, reminders will be permanently deleted.")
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
            }
            .listStyle(.plain)
            .scrollContentBackground(isPixel ? .hidden : .automatic)
            .background { if isPixel { ListPixelPageBackground() } }
            .environment(\.editMode, $editMode)
            .searchable(text: $query, prompt: Text("Search"))
            .overlay {
                if items.isEmpty {
                    if isPixel {
                        VStack(spacing: 14) {
                            PixelSymbol("trash", color: px.inkDim, rows: 20, cell: 2)
                            ListPixelEmptyState(text: String(localized: "No Recently Deleted Reminders"))
                        }
                        .allowsHitTesting(false)
                    } else {
                        ContentUnavailableView("No Recently Deleted Reminders", systemImage: "trash").allowsHitTesting(false)
                    }
                } else if visibleItems.isEmpty {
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
                            Button { selecting = true; selected = [] } label: { Label("Select Reminders", systemImage: "checkmark.circle") }
                            Button { editMode = .active } label: { Label("Reorder", systemImage: "line.3.horizontal") }
                                .disabled(!query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Button { recover(Set(items.map(\.id)), to: nil) } label: { Label("Recover All", systemImage: "arrow.uturn.backward") }
                            Button(role: .destructive) { confirmDeleteAll = true } label: { Label("Delete All", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .tint(.primary)
                        .disabled(items.isEmpty)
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
            .confirmationDialog("Delete permanently?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Permanently", role: .destructive) {
                    pendingDeleteIds.forEach(store.permanentlyDelete)
                    pendingDeleteIds = []
                    finishSelection()
                }
                Button("Cancel", role: .cancel) { pendingDeleteIds = [] }
            } message: { Text("This cannot be undone.") }
            .confirmationDialog("Delete all reminders permanently?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Delete All", role: .destructive) { store.clearRecentlyDeleted(); finishSelection() }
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

    private func finishSelection() { selecting = false; selected = [] }
    private func recover(_ ids: Set<String>, to listId: String?) {
        _ = store.restoreDeleted(Array(ids), to: listId)
        moveIds = []
        finishSelection()
    }
}
