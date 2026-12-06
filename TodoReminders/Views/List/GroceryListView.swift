import SwiftUI

/// Grocery lists are organized in the same way as Android: an unsectioned new
/// item is categorized automatically, while items can still be edited with the
/// standard reminder editor and manually placed in a section.
struct GroceryListView: View {
    let listId: String
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    @State private var editorMode: ReminderEditorView.Mode?
    @State private var newTitle = ""
    @State private var showListInfo = false
    @State private var showSaveTemplate = false
    @State private var templateName = ""
    @State private var confirmClear = false
    @State private var confirmDeleteList = false
    @FocusState private var newItemFocused: Bool

    var body: some View {
        guard let list = store.list(id: listId) else {
            return AnyView(ContentUnavailableView("List Not Found", systemImage: "exclamationmark.triangle"))
        }
        let categories = orderedCategories(in: list)
        let completed = list.reminders.filter(\.completed)
        return AnyView(List {
            Group {
                if isPixel {
                    ListPixelTitle(text: list.name, color: list.color, size: 34)
                } else {
                    Text(list.name)
                        .font(.largeTitle.bold())
                        .foregroundStyle(list.color)
                }
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            ForEach(categories) { group in
                let reminders = list.reminders.filter { !$0.completed && category(for: $0, in: list) == group }
                if !reminders.isEmpty {
                    Section {
                        ForEach(reminders) { reminder in itemRow(reminder, color: list.color) }
                    } header: {
                        if isPixel {
                            ListPixelHeader(text: group.title, color: px.ink, size: 20).textCase(nil)
                        } else {
                            Text(group.title)
                        }
                    }
                }
            }

            Section {
                HStack(spacing: 12) {
                    if isPixel {
                        PixelCheckBox(isOn: false, ring: px.inkDim, dotted: true)
                    } else {
                        Circle().strokeBorder(Color(uiColor: .systemGray3), lineWidth: 1.5).frame(width: 22, height: 22)
                    }
                    TextField("New Reminder", text: $newTitle)
                        .focused($newItemFocused)
                        .submitLabel(.done)
                        .onSubmit { addItem() }
                }
            }

            if !completed.isEmpty {
                Section {
                    Button { updateShowCompleted(!list.showCompleted) } label: {
                        if isPixel {
                            HStack(spacing: 6) {
                                PixelSymbol(list.showCompleted ? "chevron.down" : "chevron.right", color: px.inkDim, rows: 9, cell: 1.5)
                                PixelText(String(localized: "\(completed.count) Completed"), color: px.inkDim, rows: 10, cell: 1.5)
                            }
                        } else {
                            Label("\(completed.count) Completed", systemImage: list.showCompleted ? "chevron.down" : "chevron.right")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    if list.showCompleted {
                        ForEach(completed) { reminder in itemRow(reminder, color: list.color) }
                    }
                }
            }
        }
        .appGroupedListStyle()
        .scrollContentBackground(.hidden)
        .background(ListPixelPageBackground())
        .todoListScrollChrome(Text(list.name))
        .navigationTitle(list.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            AppToolbarItemGroup(placement: .topBarTrailing) {
                AppMenu {
                    Button { showListInfo = true } label: { Label("Show List Info", systemImage: "info.circle") }
                    Button { updateShowCompleted(!list.showCompleted) } label: {
                        Label(list.showCompleted ? "Hide Completed" : "Show Completed", systemImage: "eye")
                    }
                    Button { templateName = list.name; showSaveTemplate = true } label: { Label("Save as Template", systemImage: "doc.on.doc") }
                    if !completed.isEmpty {
                        Button(role: .destructive) { confirmClear = true } label: { Label("Clear Completed", systemImage: "trash").foregroundStyle(.red) }
                    }
                    Button(role: .destructive) { confirmDeleteList = true } label: { Label("Delete List", systemImage: "trash").foregroundStyle(.red) }
                } label: { Image(systemName: "ellipsis") }
                .tint(.primary)
            }
            .pixelHidesGlass()
        }
        .tint(list.color)
        .chromeAddAction(.reminders, id: "grocery-\(listId)", tint: list.color) {
            editorMode = .new(listId: listId, preset: nil)
        }
        .sheet(item: $editorMode) { ReminderEditorView(mode: $0).appStores() }
        .sheet(isPresented: $showListInfo) { ListEditorView(listId: listId).appStores() }
        .alert("Save as Template", isPresented: $showSaveTemplate) {
            TextField("Template Name", text: $templateName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { store.saveTemplate(from: listId, name: templateName) }
                .disabled(templateName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .confirmationDialog("Clear Completed Reminders", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { store.deleteCompleted(in: listId) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete List", isPresented: $confirmDeleteList) {
            Button("Delete List", role: .destructive) { store.deleteList(id: listId); dismiss() }
            Button("Cancel", role: .cancel) {}
        })
    }

    private func updateShowCompleted(_ show: Bool) {
        guard var list = store.list(id: listId) else { return }
        list.showCompleted = show
        withAnimation { store.updateList(list) }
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
                if isPixel {
                    PixelCheckBox(isOn: reminder.completed, ring: reminder.completed ? color : px.inkDim.opacity(0.65), fill: color)
                } else {
                    Image(systemName: reminder.completed ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(reminder.completed ? color : Color.secondary)
                        .font(.title3)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(reminder.completed ? "Mark as Incomplete" : "Mark as Completed")
            Button { editorMode = .edit(reminderId: reminder.id) } label: {
                HStack {
                Text(reminder.title)
                    .foregroundStyle(reminder.completed ? Color.secondary : Color.primary)
                    .strikethrough(reminder.completed)
                Spacer()
                if reminder.flagged { Image(systemName: "star.fill").foregroundStyle(.orange) }
                }
            }
            .buttonStyle(.plain)
        }
        .contentShape(Rectangle())
        .listRowBackground(Color.clear)
        .listPixelRowRule(inset: 34)
        .appContextMenu {
            Button("Edit") { editorMode = .edit(reminderId: reminder.id) }
            Button { withAnimation { store.moveGroceryReminderToSuggested(reminder.id, in: listId) } } label: {
                Label("Move to Suggested Category", systemImage: "sparkles")
            }
        }
        .swipeActions { Button(role: .destructive) { store.deleteReminder(reminder.id) } label: { ListPixelSwipeLabel(title: "Delete", systemImage: "trash.fill") }.tint(.red) }
    }

    private func addItem() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        withAnimation { store.addReminder(Reminder(title: title), to: listId) }
        newTitle = ""
        newItemFocused = true
    }
}
