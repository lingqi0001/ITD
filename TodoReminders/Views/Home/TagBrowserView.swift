import SwiftUI

/// Global tag catalog, matching Android's rename/delete behavior across all reminder data.
struct TagBrowserView: View {
    var initialTag: String? = nil
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var renaming: String?
    @State private var newName = ""
    @State private var deleting: String?
    @State private var smartTag: TagSelection?
    @State private var selectedTags: Set<String> = []
    @State private var selectedReminder: String?
    @State private var showCompleted = false
    @State private var createSmart = false
    @State private var selectionInitialized = false

    private var tags: [String] {
        store.allTags.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
    }

    private var matchingReminders: [ReminderRef] {
        store.reminderLists.flatMap { list in
            list.reminders.filter { reminder in
                guard (showCompleted || !reminder.completed), !reminder.tags.isEmpty else { return false }
                let matchingTags = Set(reminder.tags.map { $0.lowercased() })
                return selectedTags.allSatisfy { matchingTags.contains($0.lowercased()) }
            }.map { ReminderRef(listId: list.id, reminder: $0) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            filterChip("All Tags", selected: selectedTags.isEmpty) { selectedTags.removeAll() }
                            ForEach(tags, id: \.self) { tag in
                                filterChip(LocalizedStringKey("#" + tag), selected: selectedTags.contains(tag)) {
                                    if selectedTags.contains(tag) { selectedTags.remove(tag) } else { selectedTags.insert(tag) }
                                }
                                .appContextMenu {
                                    Button { smartTag = TagSelection(tag: tag) } label: { Label("Create Smart List", systemImage: "line.3.horizontal.decrease.circle") }
                                    Button { renaming = tag; newName = tag } label: { Label("Rename Tag", systemImage: "pencil") }
                                    ContextMenuDeleteButton("Delete Tag") { deleting = tag }
                                }
                            }
                        }
                    }
                    .listRowSeparator(.hidden)
                    Text(LocalizedStringKey(selectedTags.isEmpty ? "Show reminders that have any tag." : "Show reminders that match all selected tags."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
                Section {
                    ForEach(matchingReminders) { ref in
                        ReminderRow(ref: ref, showListName: true) { selectedReminder = ref.reminder.id }
                            .reminderRowActions(ref, leading: .none) { selectedReminder = ref.reminder.id }
                            .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(ListPixelPageBackground())
            .overlay {
                if tags.isEmpty { ContentUnavailableView("No Tags", systemImage: "number", description: Text("Tags added to reminders appear here.")) }
            }
            .navigationTitle("Tags")
            .menusPixelPage(title: "Tags")
            .searchable(text: $query, prompt: Text("Search Tags"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                .pixelHidesGlass()
                AppToolbarItemGroup(placement: .topBarTrailing) {
                    AppMenu {
                        Button { showCompleted.toggle() } label: { Label(showCompleted ? "Hide Completed" : "Show Completed", systemImage: "checkmark.circle") }
                        Button { createSmart = true } label: { Label("Create Smart List", systemImage: "line.3.horizontal.decrease.circle") }
                        if selectedTags.count == 1, let tag = selectedTags.first {
                            Button { newName = tag; renaming = tag } label: { Label("Rename Tag", systemImage: "pencil") }
                            Button(role: .destructive) { deleting = tag } label: { Label("Delete Tag", systemImage: "trash").foregroundStyle(.red) }
                        }
                    } label: { Image(systemName: "ellipsis") }
                    .tint(.primary)
                }
                .pixelHidesGlass()
            }
            .onAppear {
                if !selectionInitialized { if let initialTag { selectedTags.insert(initialTag) }; selectionInitialized = true }
            }
            .alert("Rename Tag", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Tag", text: $newName)
                Button("Cancel", role: .cancel) { renaming = nil }
                Button("Rename") {
                    if let old = renaming {
                        store.renameTag(old, to: newName)
                        selectedTags.remove(old)
                        let updated = newName.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                        if !updated.isEmpty { selectedTags.insert(updated) }
                    }
                    renaming = nil
                }.disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#")).isEmpty)
            }
            .confirmationDialog("Delete this tag from all reminders and smart lists?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Delete Tag", role: .destructive) { if let tag = deleting { store.deleteTag(tag); selectedTags.remove(tag) }; deleting = nil }
                Button("Cancel", role: .cancel) { deleting = nil }
            }
            .sheet(item: $smartTag) { selection in
                ListEditorView.newSmartList(tags: [selection.tag], anyTag: false).appStores()
            }
            .sheet(isPresented: $createSmart) {
                ListEditorView.newSmartList(tags: selectedTags.sorted(), anyTag: selectedTags.isEmpty).appStores()
            }
            .sheet(isPresented: Binding(get: { selectedReminder != nil }, set: { if !$0 { selectedReminder = nil } })) {
                Group {
                    if let id = selectedReminder { ReminderEditorView(mode: .edit(reminderId: id)) }
                }
                .appStores()
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func filterChip(_ title: LocalizedStringKey, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .padding(.horizontal, 14).frame(height: 34)
                .pixelAwareBackground(selected ? Color.blue : Color(uiColor: .tertiarySystemFill), in: Capsule())
        }.buttonStyle(.plain)
    }
}

struct TagRemindersView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    let tag: String
    @State private var editingReminder: String?
    @State private var createSmart = false
    @State private var showCompleted = false
    @State private var showRename = false
    @State private var showDelete = false
    @State private var newName = ""
    var body: some View {
        NavigationStack {
            List {
                ForEach(store.reminders(tag: tag).filter { showCompleted || !$0.reminder.completed }) { ref in
                    ReminderRow(ref: ref, showListName: true) { editingReminder = ref.reminder.id }
                        .reminderRowActions(ref, leading: .none) { editingReminder = ref.reminder.id }
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(ListPixelPageBackground())
            .navigationTitle("#" + tag)
            .menusPixelPage()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                .pixelHidesGlass()
                AppToolbarItemGroup(placement: .topBarTrailing) {
                    AppMenu {
                        Button { showCompleted.toggle() } label: {
                            Label(showCompleted ? "Hide Completed" : "Show Completed", systemImage: "checkmark.circle")
                        }
                        Button { createSmart = true } label: {
                            Label("Create Smart List", systemImage: "line.3.horizontal.decrease.circle")
                        }
                        Button { newName = tag; showRename = true } label: {
                            Label("Rename Tag", systemImage: "pencil")
                        }
                        Button(role: .destructive) { showDelete = true } label: {
                            Label("Delete Tag", systemImage: "trash").foregroundStyle(.red)
                        }
                    } label: { Image(systemName: "ellipsis") }
                    .tint(.primary)
                }
                .pixelHidesGlass()
            }
            .sheet(isPresented: Binding(get: { editingReminder != nil }, set: { if !$0 { editingReminder = nil } })) {
                Group {
                    if let id = editingReminder { ReminderEditorView(mode: .edit(reminderId: id)) }
                }
                .appStores()
            }
            .sheet(isPresented: $createSmart) { ListEditorView.newSmartList(tags: [tag], anyTag: false).appStores() }
            .alert("Rename Tag", isPresented: $showRename) {
                TextField("Tag", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { store.renameTag(tag, to: newName); dismiss() }
                    .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .confirmationDialog("Delete this tag from all reminders and smart lists?", isPresented: $showDelete, titleVisibility: .visible) {
                Button("Delete Tag", role: .destructive) { store.deleteTag(tag); dismiss() }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}

private struct TagSelection: Identifiable {
    let tag: String
    var id: String { tag }
}
