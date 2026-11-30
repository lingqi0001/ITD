import SwiftUI

struct CustomSmartListView: View {
    let listId: String
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.colorScheme) private var colorScheme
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
            .scrollContentBackground(.hidden)
            .background(colorScheme == .dark ? Color.black : Color(argb: 0xFFF2F1F6))
            .overlay {
                if refs.isEmpty {
                    ContentUnavailableView("No Matching Reminders", systemImage: "line.3.horizontal.decrease.circle")
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle(list.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { editFilters = true } label: { Label("Edit Filters", systemImage: "slider.horizontal.3") }
                    } label: { Image(systemName: "ellipsis") }
                }
            }
            .tint(list.color)
            .chromeAddAction(.reminders, id: "custom-smart-\(listId)", enabled: !store.reminderLists.isEmpty, tint: list.color) {
                editorMode = .new(listId: nil, preset: nil)
            }
            .sheet(isPresented: $editFilters) {
                SmartListFiltersView(initial: list.smartFilters ?? CustomSmartFilters()) { store.updateSmartFilters($0, for: listId) }
            }
            .sheet(item: $editorMode) { ReminderEditorView(mode: $0) }
        } else {
            ContentUnavailableView("List Not Found", systemImage: "exclamationmark.triangle")
        }
    }
}
