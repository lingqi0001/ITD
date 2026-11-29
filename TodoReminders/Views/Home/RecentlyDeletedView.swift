import SwiftUI

struct RecentlyDeletedView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: DeletedReminder?
    @State private var confirmDeleteAll = false

    private var items: [DeletedReminder] {
        let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        return store.recentlyDeleted.filter { $0.deletedAt > cutoff }
            .sorted { $0.deletedAt > $1.deletedAt }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.reminder.title).foregroundStyle(.primary)
                            Text("Deleted \(item.deletedAt.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button { store.restoreDeleted(item.id) } label: {
                                Label("Recover", systemImage: "arrow.uturn.backward")
                            }.tint(.blue)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) { pendingDelete = item } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button { store.restoreDeleted(item.id) } label: {
                                Label("Recover", systemImage: "arrow.uturn.backward")
                            }
                            Button(role: .destructive) { pendingDelete = item } label: {
                                Label("Delete Permanently", systemImage: "trash")
                            }
                        }
                    }
                } footer: {
                    Text("Reminders are kept for 30 days after deletion.")
                }
            }
            .overlay {
                if items.isEmpty {
                    ContentUnavailableView("No Recently Deleted Reminders", systemImage: "trash")
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle("Recently Deleted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Delete All", role: .destructive) { confirmDeleteAll = true }
                        .disabled(items.isEmpty)
                }
            }
            .confirmationDialog("Delete permanently?", isPresented: Binding(
                get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
            ), titleVisibility: .visible) {
                Button("Delete Permanently", role: .destructive) {
                    if let item = pendingDelete { store.permanentlyDelete(item.id) }
                    pendingDelete = nil
                }
                Button("Cancel", role: .cancel) { pendingDelete = nil }
            } message: { Text("This cannot be undone.") }
            .confirmationDialog("Delete all reminders permanently?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Delete All", role: .destructive) { store.clearRecentlyDeleted() }
                Button("Cancel", role: .cancel) { }
            } message: { Text("This cannot be undone.") }
        }
    }
}
