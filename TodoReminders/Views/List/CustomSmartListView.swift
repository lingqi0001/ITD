import SwiftUI

struct CustomSmartListView: View {
    let listId: String
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    @State private var editorMode: ReminderEditorView.Mode?
    @State private var editFilters = false

    var body: some View {
        if let list = store.list(id: listId), list.isSmartList {
            let refs = store.customSmartReminders(for: list)
            List {
                Group {
                    if isPixel {
                        ListPixelTitle(text: list.name, color: list.color, size: 34)
                    } else {
                        Text(list.name).font(.largeTitle.bold()).foregroundStyle(list.color)
                    }
                }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                ForEach(refs) { ref in
                    ReminderRow(ref: ref, showListName: true) { editorMode = .edit(reminderId: ref.id) }
                        .reminderRowActions(ref) { editorMode = .edit(reminderId: ref.id) }
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(ListPixelPageBackground())
            .overlay {
                if refs.isEmpty {
                    Group {
                        if isPixel {
                            ListPixelEmptyState(text: String(localized: "No Matching Reminders"))
                        } else {
                            ContentUnavailableView("No Matching Reminders", systemImage: "line.3.horizontal.decrease.circle")
                        }
                    }
                    .allowsHitTesting(false)
                }
            }
            .todoListScrollChrome(Text(list.name))
            .navigationTitle(list.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                AppToolbarItemGroup(placement: .topBarTrailing) {
                    AppMenu {
                        Button { editFilters = true } label: { Label("Edit Filters", systemImage: "slider.horizontal.3") }
                    } label: { Image(systemName: "ellipsis") }
                    .tint(.primary)
                }
                .pixelHidesGlass()
            }
            .tint(list.color)
            .chromeAddAction(.reminders, id: "custom-smart-\(listId)", enabled: !store.reminderLists.isEmpty, tint: list.color) {
                editorMode = .new(listId: nil, preset: nil)
            }
            .sheet(isPresented: $editFilters) {
                SmartListFiltersView(initial: list.smartFilters ?? CustomSmartFilters()) { store.updateSmartFilters($0, for: listId) }.appStores()
            }
            .sheet(item: $editorMode) { ReminderEditorView(mode: $0).appStores() }
        } else {
            ContentUnavailableView("List Not Found", systemImage: "exclamationmark.triangle")
        }
    }
}
