import SwiftUI

/// Grocery lists are organized in the same way as Android: an unsectioned new
/// item is categorized automatically, while items can still be edited with the
/// standard reminder editor and manually placed in a section.
struct GroceryListView: View {
    let listId: String
    @EnvironmentObject private var store: ReminderStore
    @State private var editorMode: ReminderEditorView.Mode?
    @State private var newTitle = ""
    @State private var showCompleted = false
    @FocusState private var newItemFocused: Bool

    var body: some View {
        guard let list = store.list(id: listId) else {
            return AnyView(ContentUnavailableView("List Not Found", systemImage: "exclamationmark.triangle"))
        }
        let categories = orderedCategories(in: list)
        let completed = list.reminders.filter(\.completed)
        return AnyView(List {
            Text(list.name)
                .font(.largeTitle.bold())
                .foregroundStyle(list.color)
                .listRowSeparator(.hidden)

            ForEach(categories) { category in
                let reminders = list.reminders.filter { !$0.completed && category(for: $0, in: list) == category }
                if !reminders.isEmpty {
                    Section(category.title) {
                        ForEach(reminders) { reminder in itemRow(reminder, color: list.color) }
                    }
                }
            }

            Section {
                HStack(spacing: 12) {
                    Circle().strokeBorder(Color(uiColor: .systemGray3), lineWidth: 1.5).frame(width: 22, height: 22)
                    TextField("New Reminder", text: $newTitle)
                        .focused($newItemFocused)
                        .submitLabel(.done)
                        .onSubmit { addItem() }
                }
            }

            if !completed.isEmpty {
                Section {
                    Button { showCompleted.toggle() } label: {
                        Label("\(completed.count) Completed", systemImage: showCompleted ? "chevron.down" : "chevron.right")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    if showCompleted {
                        ForEach(completed) { reminder in itemRow(reminder, color: list.color) }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(list.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { editorMode = .new(listId: listId, preset: nil) } label: { Image(systemName: "plus") }
            }
        }
        .tint(list.color)
        .sheet(item: $editorMode) { ReminderEditorView(mode: $0) }
    }

    private func orderedCategories(in list: ReminderList) -> [GroceryCategory] {
        var ordered: [GroceryCategory] = []
        for category in list.sections.compactMap({ GroceryCategory.from(sectionTitle: $0.title) }) + list.reminders.map({ category(for: $0, in: list) }) {
            if !ordered.contains(category) { ordered.append(category) }
        }
        return ordered
    }

    private func sectionTitle(for reminder: Reminder, in list: ReminderList) -> String? {
        list.sections.first(where: { $0.id == reminder.sectionId })?.title
    }

    private func category(for reminder: Reminder, in list: ReminderList) -> GroceryCategory {
        GroceryCategory.from(sectionTitle: sectionTitle(for: reminder, in: list)) ?? .other
    }

    private func itemRow(_ reminder: Reminder, color: Color) -> some View {
        HStack(spacing: 12) {
            Button { withAnimation { store.toggleCompleted(reminder.id) } } label: {
                Image(systemName: reminder.completed ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(reminder.completed ? color : Color.secondary)
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(reminder.completed ? "Mark as Incomplete" : "Mark as Completed")
            Button { editorMode = .edit(reminderId: reminder.id) } label: {
                HStack {
                Text(reminder.title)
                    .foregroundStyle(reminder.completed ? Color.secondary : Color.primary)
                    .strikethrough(reminder.completed)
                Spacer()
                if reminder.flagged { Image(systemName: "flag.fill").foregroundStyle(.orange) }
                }
            }
            .buttonStyle(.plain)
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("Edit") { editorMode = .edit(reminderId: reminder.id) }
            Button { withAnimation { store.moveGroceryReminderToSuggested(reminder.id, in: listId) } } label: {
                Label("Move to Suggested Category", systemImage: "sparkles")
            }
        }
        .swipeActions { Button(role: .destructive) { store.deleteReminder(reminder.id) } label: { Label("Delete", systemImage: "trash") } }
    }

    private func addItem() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        withAnimation { store.addReminder(Reminder(title: title), to: listId) }
        newTitle = ""
        newItemFocused = true
    }
}
