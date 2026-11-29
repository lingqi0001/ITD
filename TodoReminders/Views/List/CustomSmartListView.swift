import SwiftUI

struct CustomSmartListView: View {
    let listId: String
    @EnvironmentObject private var store: ReminderStore
    @State private var editorMode: ReminderEditorView.Mode?
    @State private var editFilters = false

    var body: some View {
        if let list = store.list(id: listId), list.isSmartList {
            let refs = store.customSmartReminders(for: list)
            List {
                Text(list.name).font(.largeTitle.bold()).foregroundStyle(list.color)
                    .listRowSeparator(.hidden)
                ForEach(refs) { ref in
                    ReminderRow(ref: ref, showListName: true) { editorMode = .edit(reminderId: ref.id) }
                        .reminderRowActions(ref) { editorMode = .edit(reminderId: ref.id) }
                }
            }
            .listStyle(.plain)
            .overlay {
                if refs.isEmpty {
                    ContentUnavailableView("No Matching Reminders", systemImage: "line.3.horizontal.decrease.circle")
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle(list.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editFilters = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Edit Filters")
                }
            }
            .sheet(isPresented: $editFilters) { CustomSmartListEditor(listId: listId) }
            .sheet(item: $editorMode) { ReminderEditorView(mode: $0) }
        } else {
            ContentUnavailableView("List Not Found", systemImage: "exclamationmark.triangle")
        }
    }
}
