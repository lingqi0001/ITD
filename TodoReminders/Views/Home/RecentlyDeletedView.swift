import SwiftUI

struct RecentlyDeletedView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: DeletedReminder?
    @State private var confirmDeleteAll = false
    @State private var selected: Set<String> = []
    @State private var editMode: EditMode = .inactive
    @State private var showRestoreDestination = false

    private var items: [DeletedReminder] {
        let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        return store.recentlyDeleted.filter { $0.deletedAt > cutoff }
    }

    var body: some View {
        NavigationStack {
            List(selection: $selected) {
                Section {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.reminder.title).foregroundStyle(.primary)
                            Text("Deleted \(item.deletedAt.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button { store.restoreDeleted([item.id]) } label: { Label("Recover", systemImage: "arrow.uturn.backward") }.tint(.blue)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) { pendingDelete = item } label: { Label("Delete", systemImage: "trash") }
                        }
                        .contextMenu {
                            Button { store.restoreDeleted([item.id]) } label: { Label("Recover", systemImage: "arrow.uturn.backward") }
                            Button { selected = [item.id]; showRestoreDestination = true } label: { Label("Recover to List", systemImage: "list.bullet") }
                            Button(role: .destructive) { pendingDelete = item } label: { Label("Delete Permanently", systemImage: "trash") }
                        }
                    }
                    .onMove { source, destination in
                        var ids = items.map(\.id)
                        ids.move(fromOffsets: source, toOffset: destination)
                        store.reorderRecentlyDeleted(ids)
                    }
                } footer: { Text("Reminders are kept for 30 days after deletion.") }
            }
            .environment(\.editMode, $editMode)
            .overlay {
                if items.isEmpty { ContentUnavailableView("No Recently Deleted Reminders", systemImage: "trash").allowsHitTesting(false) }
            }
            .navigationTitle("Recently Deleted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    if editMode == .active {
                        Button { showRestoreDestination = true } label: { Image(systemName: "arrow.uturn.backward") }
                            .disabled(selected.isEmpty)
                        Button(role: .destructive) { selected.forEach(store.permanentlyDelete); selected = [] } label: { Image(systemName: "trash") }.disabled(selected.isEmpty)
                    } else {
                        Button("Delete All", role: .destructive) { confirmDeleteAll = true }.disabled(items.isEmpty)
                        Button { editMode = .active } label: { Text("Select") }.disabled(items.isEmpty)
                    }
                }
            }
            .confirmationDialog("Delete permanently?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
                Button("Delete Permanently", role: .destructive) { if let item = pendingDelete { store.permanentlyDelete(item.id) }; pendingDelete = nil }
                Button("Cancel", role: .cancel) { pendingDelete = nil }
            } message: { Text("This cannot be undone.") }
            .confirmationDialog("Delete all reminders permanently?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Delete All", role: .destructive) { store.clearRecentlyDeleted(); selected = [] }
                Button("Cancel", role: .cancel) { }
            } message: { Text("This cannot be undone.") }
            .confirmationDialog("Recover to List", isPresented: $showRestoreDestination, titleVisibility: .visible) {
                Button("Use Original or Default List") { restore(to: nil); editMode = .inactive }
                ForEach(store.reminderLists) { list in Button(list.name) { restore(to: list.id); editMode = .inactive } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("\(selected.count) reminders will be recovered.") }
        }
    }

    private func restore(to listId: String?) {
        store.restoreDeleted(Array(selected), to: listId)
        selected = []
        showRestoreDestination = false
    }
}
