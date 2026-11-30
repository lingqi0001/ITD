import SwiftUI

/// Global tag catalog, matching Android's rename/delete behavior across all reminder data.
struct TagBrowserView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var renaming: String?
    @State private var newName = ""
    @State private var deleting: String?
    @State private var selectedTag: String?

    private var tags: [String] {
        store.allTags.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(tags, id: \.self) { tag in
                    Button { selectedTag = tag } label: {
                        HStack {
                            Label(tag, systemImage: "number")
                            Spacer()
                            Text(store.reminders(tag: tag).count, format: .number).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button { renaming = tag; newName = tag } label: { Label("Rename", systemImage: "pencil") }.tint(.blue)
                        Button(role: .destructive) { deleting = tag } label: { Label("Delete", systemImage: "trash") }
                    }
                    .contextMenu {
                        Button { renaming = tag; newName = tag } label: { Label("Rename Tag", systemImage: "pencil") }
                        Button(role: .destructive) { deleting = tag } label: { Label("Delete Tag", systemImage: "trash") }
                    }
                }
            }
            .overlay {
                if tags.isEmpty { ContentUnavailableView("No Tags", systemImage: "number", description: Text("Tags added to reminders appear here.")) }
            }
            .navigationTitle("Tags")
            .searchable(text: $query, prompt: Text("Search Tags"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .alert("Rename Tag", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Tag", text: $newName)
                Button("Cancel", role: .cancel) { renaming = nil }
                Button("Rename") {
                    if let old = renaming { store.renameTag(old, to: newName) }
                    renaming = nil
                }
            }
            .confirmationDialog("Delete this tag from all reminders and smart lists?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Delete Tag", role: .destructive) { if let tag = deleting { store.deleteTag(tag) }; deleting = nil }
                Button("Cancel", role: .cancel) { deleting = nil }
            }
            .sheet(isPresented: Binding(get: { selectedTag != nil }, set: { if !$0 { selectedTag = nil } })) {
                if let tag = selectedTag { TagRemindersView(tag: tag) }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct TagRemindersView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    let tag: String
    var body: some View {
        NavigationStack {
            List {
                ForEach(store.reminders(tag: tag)) { ref in
                    NavigationLink { ReminderEditorView(mode: .edit(reminderId: ref.reminder.id)) } label: {
                        VStack(alignment: .leading) {
                            Text(ref.reminder.title)
                            if let list = store.list(id: ref.listId) { Text(list.name).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            .navigationTitle(tag)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
