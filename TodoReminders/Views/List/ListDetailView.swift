import SwiftUI

/// A user list, laid out like Apple Reminders: big colored title, sections, inline "New Reminder" rows.
struct ListDetailView: View {
    let listId: String

    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss

    @State private var editorMode: ReminderEditorView.Mode?
    @State private var showListInfo = false

    @State private var showAddSection = false
    @State private var newSectionTitle = ""

    @State private var showRenameSection = false
    @State private var renameSectionId: String?
    @State private var renameTitle = ""

    @State private var confirmClearCompleted = false
    @State private var confirmDeleteList = false
    @State private var showSaveTemplate = false
    @State private var templateName = ""
    @State private var selecting = false
    @State private var selectedIds: Set<String> = []
    @State private var confirmDeleteSelection = false
    @State private var showShare = false

    /// Draft text of each inline "New Reminder" row, keyed by section key.
    @State private var newTitles: [String: String] = [:]
    @FocusState private var focusedNewRow: String?

    private static let othersKey = "__others__"

    var body: some View {
        if let list = store.list(id: listId) {
            content(list)
        } else {
            ContentUnavailableView(
                "List Not Found",
                systemImage: "exclamationmark.triangle",
                description: Text("This list may have been deleted.")
            )
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func content(_ list: ReminderList) -> some View {
        if list.listType == "grocery" {
            GroceryListView(listId: list.id)
        } else {
            standardContent(list)
        }
    }

    private func standardContent(_ list: ReminderList) -> some View {
        let visible = list.sortedReminders.filter { list.showCompleted || !$0.completed }
        let sectionIds = Set(list.sections.map(\.id))
        let others = visible.filter { r in r.sectionId.map { !sectionIds.contains($0) } ?? true }
        let completedCount = list.reminders.filter(\.completed).count
        let isEmpty = visible.isEmpty && list.sections.isEmpty

        let base = List {
            Text(list.name)
                .font(.largeTitle.bold())
                .foregroundStyle(list.color)
                .lineLimit(2)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 4, trailing: 20))

            if completedCount > 0 {
                completedBar(list, count: completedCount)
                    .listRowSeparator(.hidden)
            }

            sectionView(list, section: nil, reminders: others, showHeader: !list.sections.isEmpty)

            ForEach(list.sections) { section in
                sectionView(list, section: section, reminders: visible.filter { $0.sectionId == section.id }, showHeader: true)
            }
        }
        .listStyle(.plain)
        .overlay {
            if isEmpty {
                Text("No Reminders")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .allowsHitTesting(false)
            }
        }
        .navigationTitle(list.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent(list, visible: visible) }
        return decorated(base, list: list, completedCount: completedCount)
    }

    @ToolbarContentBuilder
    private func toolbarContent(_ list: ReminderList, visible: [Reminder]) -> some ToolbarContent {
        // The large colored title lives in the first row, so keep the bar title empty.
        ToolbarItem(placement: .principal) {
            Color.clear.frame(width: 1, height: 1)
        }
        ToolbarItem(placement: .topBarTrailing) {
            if selecting {
                Button("Done") { selecting = false; selectedIds.removeAll() }
            } else {
                optionsMenu(list)
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            if selecting {
                Button("Select All") { selectedIds = Set(visible.map(\.id)) }
                Spacer()
                Menu {
                    Button {
                        for id in selectedIds {
                            if store.reminder(id: id)?.reminder.completed == false { store.toggleCompleted(id) }
                        }
                        selecting = false; selectedIds.removeAll()
                    } label: { Label("Mark as Completed", systemImage: "checkmark.circle") }
                    Button {
                        for id in selectedIds {
                            if let ref = store.reminder(id: id), !ref.reminder.flagged { store.toggleFlag(id) }
                        }
                        selecting = false; selectedIds.removeAll()
                    } label: { Label("Flag", systemImage: "flag") }
                    Menu("Move to List") {
                        ForEach(store.reminderLists.filter { $0.id != listId }) { target in
                            Button(target.name) {
                                for id in selectedIds {
                                    if let ref = store.reminder(id: id) { store.updateReminder(ref.reminder, in: target.id) }
                                }
                                selecting = false; selectedIds.removeAll()
                            }
                        }
                    }
                    Button(role: .destructive) { confirmDeleteSelection = true } label: {
                        Label("Delete", systemImage: "trash")
                    }
                } label: { Label("Actions", systemImage: "ellipsis.circle") }
                .disabled(selectedIds.isEmpty)
            } else {
                Button {
                    editorMode = .new(listId: listId, preset: nil)
                } label: {
                    Label("New Reminder", systemImage: "plus.circle.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.body.bold())
                }
                .tint(list.color)
                Spacer()
            }
        }
    }

    private func decorated<V: View>(_ base: V, list: ReminderList, completedCount: Int) -> some View {
        base
        .tint(list.color)
        .sheet(item: $editorMode) { mode in
            ReminderEditorView(mode: mode)
        }
        .sheet(isPresented: $showListInfo) {
            ListEditorView(listId: listId)
        }
        .confirmationDialog("Delete selected reminders?", isPresented: $confirmDeleteSelection, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                for id in selectedIds { store.deleteReminder(id) }
                selecting = false; selectedIds.removeAll()
            }
            Button("Cancel", role: .cancel) { }
        } message: { Text("Selected reminders will move to Recently Deleted.") }
        .alert("Save as Template", isPresented: $showSaveTemplate) {
            TextField("Template Name", text: $templateName)
            Button("Cancel", role: .cancel) { }
            Button("Save") { store.saveTemplate(from: listId, name: templateName) }
        }
        .alert("New Section", isPresented: $showAddSection) {
            TextField("Section Name", text: $newSectionTitle)
            Button("Cancel", role: .cancel) {}
            Button("Add") {
                let title = newSectionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty { withAnimation { store.addSection(title, to: listId) } }
            }
        }
        .alert("Rename Section", isPresented: $showRenameSection) {
            TextField("Section Name", text: $renameTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let title = renameTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if let id = renameSectionId, !title.isEmpty { store.renameSection(id, to: title, in: listId) }
            }
        }
        .confirmationDialog(
            "Clear \(completedCount) completed reminders?",
            isPresented: $confirmClearCompleted,
            titleVisibility: .visible
        ) {
            Button("Clear", role: .destructive) {
                withAnimation { store.deleteCompleted(in: listId) }
            }
        } message: {
            Text("Completed reminders will move to Recently Deleted.")
        }
        .confirmationDialog(
            "Delete “\(list.name)”?",
            isPresented: $confirmDeleteList,
            titleVisibility: .visible
        ) {
            Button("Delete List", role: .destructive) {
                store.deleteList(id: listId)
                dismiss()
            }
        } message: {
            Text("This will delete all reminders in this list.")
        }
        .sheet(isPresented: $showShare) { ListShareSheet(listId: listId) }
    }

    // MARK: - Completed bar

    private func completedBar(_ list: ReminderList, count: Int) -> some View {
        HStack(spacing: 6) {
            Text("\(count) Completed")
                .foregroundStyle(.secondary)
            Text(verbatim: "·")
                .foregroundStyle(.secondary)
            Button("Clear") { confirmClearCompleted = true }
                .buttonStyle(.borderless)
            Spacer()
            Button {
                setShowCompleted(!list.showCompleted)
            } label: {
                if list.showCompleted { Text("Hide") } else { Text("Show") }
            }
            .buttonStyle(.borderless)
        }
        .font(.subheadline)
    }

    // MARK: - Sections

    @ViewBuilder
    private func sectionView(_ list: ReminderList, section: ListSection?, reminders: [Reminder], showHeader: Bool) -> some View {
        if showHeader {
            Section {
                sectionRows(list, section: section, reminders: reminders)
            } header: {
                sectionHeader(list, section: section)
            }
        } else {
            Section {
                sectionRows(list, section: section, reminders: reminders)
            }
        }
    }

    @ViewBuilder
    private func sectionRows(_ list: ReminderList, section: ListSection?, reminders: [Reminder]) -> some View {
        if !(section?.collapsed ?? false) {
            ForEach(reminders) { r in
                let ref = ReminderRef(listId: list.id, reminder: r)
                if selecting {
                    Button {
                        if selectedIds.contains(r.id) { selectedIds.remove(r.id) } else { selectedIds.insert(r.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selectedIds.contains(r.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedIds.contains(r.id) ? list.color : Color.secondary)
                            Text(r.title).foregroundStyle(.primary)
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } else {
                    ReminderRow(ref: ref) {
                        editorMode = .edit(reminderId: r.id)
                    }
                    .reminderRowActions(ref) {
                        editorMode = .edit(reminderId: r.id)
                    }
                }
            }
            .onMove(perform: selecting ? nil : moveHandler(list, reminders: reminders))

            if !selecting { newReminderRow(list, sectionId: section?.id) }
        }
    }

    @ViewBuilder
    private func sectionHeader(_ list: ReminderList, section: ListSection?) -> some View {
        if let section {
            HStack {
                Text(section.title)
                    .font(.title3.bold())
                    .foregroundStyle(list.color)
                Spacer()
                Button {
                    toggleCollapsed(section.id)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.subheadline.bold())
                        .rotationEffect(.degrees(section.collapsed ? 0 : 90))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(section.collapsed ? Text("Expand Section") : Text("Collapse Section"))
            }
            .textCase(nil)
            .contentShape(Rectangle())
            .onTapGesture { startRename(section) }
            .contextMenu {
                Button {
                    startRename(section)
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    withAnimation { store.deleteSection(section.id, in: listId) }
                } label: {
                    Label("Delete Section", systemImage: "trash")
                }
            }
        } else {
            Text("Others")
                .font(.title3.bold())
                .foregroundStyle(list.color)
                .textCase(nil)
        }
    }

    private func newReminderRow(_ list: ReminderList, sectionId: String?) -> some View {
        let key = sectionId ?? Self.othersKey
        return HStack(spacing: 12) {
            Circle()
                .strokeBorder(Color(uiColor: .systemGray3), lineWidth: 1.5)
                .frame(width: 22, height: 22)
            TextField("New Reminder", text: newTitleBinding(key))
                .focused($focusedNewRow, equals: key)
                .submitLabel(.next)
                .onSubmit { submitNewReminder(key: key, sectionId: sectionId) }
        }
        .padding(.vertical, 4)
        .listRowSeparator(.hidden)
        .moveDisabled(true)
    }

    // MARK: - Toolbar menu

    private func optionsMenu(_ list: ReminderList) -> some View {
        Menu {
            Button {
                showListInfo = true
            } label: {
                Label("Show List Info", systemImage: "info.circle")
            }
            Button {
                selecting = true
                selectedIds.removeAll()
            } label: {
                Label("Select Reminders", systemImage: "checkmark.circle")
            }
            Button {
                newSectionTitle = ""
                showAddSection = true
            } label: {
                Label("Add Section", systemImage: "rectangle.stack.badge.plus")
            }
            Button {
                templateName = list.name
                showSaveTemplate = true
            } label: {
                Label("Save as Template", systemImage: "doc.on.doc")
            }
            Button {
                showShare = true
            } label: {
                Label("Share List", systemImage: "person.crop.circle.badge.plus")
            }
            Button {
                ListPrintTools.print(list)
            } label: {
                Label("Print", systemImage: "printer")
            }

            Menu {
                Picker("Sort By", selection: sortBinding) {
                    ForEach(ListSortOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                }
                if list.sort != .manual {
                    Picker("Order", selection: ascendingBinding) {
                        Text("Ascending").tag(true)
                        Text("Descending").tag(false)
                    }
                }
            } label: {
                Label("Sort By", systemImage: "arrow.up.arrow.down")
            }

            Button {
                setShowCompleted(!list.showCompleted)
            } label: {
                if list.showCompleted {
                    Label("Hide Completed", systemImage: "eye.slash")
                } else {
                    Label("Show Completed", systemImage: "eye")
                }
            }

            Divider()

            Button(role: .destructive) {
                confirmDeleteList = true
            } label: {
                Label("Delete List", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }

    // MARK: - Actions

    private var sortBinding: Binding<ListSortOrder> {
        Binding(
            get: { store.list(id: listId)?.sort ?? .manual },
            set: { newValue in
                guard var l = store.list(id: listId) else { return }
                l.sort = newValue
                withAnimation { store.updateList(l) }
            }
        )
    }

    private var ascendingBinding: Binding<Bool> {
        Binding(
            get: { store.list(id: listId)?.ascending ?? true },
            set: { newValue in
                guard var l = store.list(id: listId) else { return }
                l.ascending = newValue
                withAnimation { store.updateList(l) }
            }
        )
    }

    private func setShowCompleted(_ show: Bool) {
        guard var l = store.list(id: listId) else { return }
        l.showCompleted = show
        withAnimation { store.updateList(l) }
    }

    private func toggleCollapsed(_ sectionId: String) {
        guard var l = store.list(id: listId), let i = l.sections.firstIndex(where: { $0.id == sectionId }) else { return }
        l.sections[i].collapsed.toggle()
        withAnimation { store.updateList(l) }
    }

    private func startRename(_ section: ListSection) {
        renameSectionId = section.id
        renameTitle = section.title
        showRenameSection = true
    }

    private func newTitleBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { newTitles[key, default: ""] },
            set: { newTitles[key] = $0 }
        )
    }

    private func submitNewReminder(key: String, sectionId: String?) {
        let title = newTitles[key, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            focusedNewRow = nil
            return
        }
        var reminder = Reminder(title: title)
        reminder.sectionId = sectionId
        withAnimation { store.addReminder(reminder, to: listId) }
        newTitles[key] = ""
        // Keep the keyboard up for the next reminder, like Apple.
        DispatchQueue.main.async { focusedNewRow = key }
    }

    /// Drag reordering is only offered for manual sort. Moves happen inside one section;
    /// the section's new order is written back into the list's slots for that section.
    private func moveHandler(_ list: ReminderList, reminders: [Reminder]) -> ((IndexSet, Int) -> Void)? {
        guard list.sort == .manual else { return nil }
        return { source, destination in
            var ids = reminders.map(\.id)
            ids.move(fromOffsets: source, toOffset: destination)
            let members = Set(ids)
            var iterator = ids.makeIterator()
            let full = list.reminders.map { r -> String in
                members.contains(r.id) ? (iterator.next() ?? r.id) : r.id
            }
            store.reorderReminders(in: list.id, orderedIds: full)
        }
    }
}

#Preview {
    let store = ReminderStore.listViewsPreviewStore()
    return NavigationStack {
        ListDetailView(listId: store.lists.first?.id ?? "reminders")
    }
    .environmentObject(store)
}
