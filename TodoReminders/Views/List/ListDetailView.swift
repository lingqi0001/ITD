import SwiftUI

/// A user list, laid out like Apple Reminders: big colored title, sections, inline "New Reminder" rows.
struct ListDetailView: View {
    let listId: String

    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var cloud: CloudSyncService
    @EnvironmentObject private var sharing: SharingService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isPixel) private var isPixel
    @Environment(\.displayScale) private var displayScale
    @PixelTheme private var px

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
    @StateObject private var reminderReorder = ListRowReorder(liveIndentOverlay: true)
    @ObservedObject private var inlineEdit = InlineEditCoordinator.shared
    @State private var collapsedSubtasks: Set<String> = []
    @State private var activeSwipeId: String? = nil
    @State private var selectedIds: Set<String> = []
    @State private var confirmDeleteSelection = false
    @State private var showShare = false

    /// Draft text of each inline "New Reminder" row, keyed by section key.
    @State private var newTitles: [String: String] = [:]
    @FocusState private var focusedNewRow: String?

    private static let othersKey = "__others__"

    var body: some View {
        let _ = DiagLog.shared.count("ListDetailView.body")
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
        // Grocery categorization lives in ReminderStore, so it can share the
        // complete list interaction surface: drag-and-drop, selection,
        // subtasks, swipes, and section management.
        standardContent(list)
    }

    private func standardContent(_ currentList: ReminderList) -> some View {
        let list = reminderReorder.landing.flatMap {
            currentList.applyingReminderDrop(
                $0,
                newSectionID: "__drag_section_preview__",
                collapsedParents: collapsedSubtasks,
                expandCollapsedTarget: false
            )
        } ?? currentList
        let visible = list.sortedReminders.filter { list.showCompleted || !$0.completed }
        let sectionIds = Set(list.sections.map(\.id))
        let others = visible.filter { r in r.sectionId.map { !sectionIds.contains($0) } ?? true }
        let completedCount = list.reminders.filter(\.completed).count
        let isEmpty = visible.isEmpty && list.sections.isEmpty

        let base = ScrollViewReader { proxy in
            reminderList(list, visible: visible, others: others, completedCount: completedCount)
                .onChange(of: inlineEdit.newDraftId) { _, id in
                    if let id, visible.contains(where: { $0.id == id }) {
                        proxy.scrollTo(ReminderDragRow.reminder(id).key, anchor: .center)
                    }
                }
        }
        .overlay {
            if isEmpty {
                ListPixelEmptyState(text: String(localized: "No Reminders"))
                    .allowsHitTesting(false)
            }
        }
        .navigationTitle(list.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent(list, visible: visible) }
        .disablesContentPopGesture()
        return decorated(base, list: list, completedCount: completedCount)
    }

    private func reminderList(_ list: ReminderList, visible: [Reminder], others: [Reminder], completedCount: Int) -> some View {
        let items = selecting ? [] : flatListItems(list, visible: visible, others: others)
        return ScrollView {
            listContainer(useLazy: items.count > 200) {
                // Android list header: 34pt extra-bold in the list colour.
                ListPixelTitle(text: list.name, color: list.color, size: 34)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 6)

                if completedCount > 0 {
                    completedBar(list, count: completedCount)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 6)
                }

                if selecting {
                    ForEach(list.sections) { section in
                        sectionView(list, section: section, reminders: visible.filter { $0.sectionId == section.id }, showHeader: true)
                    }
                    sectionView(list, section: nil, reminders: others, showHeader: !list.sections.isEmpty)
                } else {
                    // Single flat ForEach across all sections, reminders, subtasks, and new-reminder rows
                    // so cross-section dragging moves existing SwiftUI row identities without tearing them down.
                    ForEach(items, id: \.key) { item in
                        switch item {
                        case .sectionHeader(let section):
                            sectionHeaderRow(list, section: section)
                        case .reminder(let r, let indentParent):
                            reminderDragRow(ReminderRef(listId: list.id, reminder: r), indentParent: indentParent)
                        case .subtask(let child, let parent):
                            subtaskDragRow(child, parent: parent, listId: list.id, tint: list.color)
                        case .newReminder(let sectionId):
                            newReminderRow(list, sectionId: sectionId)
                        }
                    }
                }
            }
            .padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .todoListScrollChrome(Text(list.name))
        .scrollContentBackground(.hidden)
        .background(ListPixelPageBackground())
    }

    @ViewBuilder
    private func listContainer<Content: View>(useLazy: Bool, @ViewBuilder content: () -> Content) -> some View {
        if useLazy {
            LazyVStack(alignment: .leading, spacing: 0) { content() }
        } else {
            VStack(alignment: .leading, spacing: 0) { content() }
        }
    }

    @ToolbarContentBuilder
    private func toolbarContent(_ list: ReminderList, visible: [Reminder]) -> some ToolbarContent {
        AppToolbarItemGroup(placement: .topBarTrailing, showsBackground: !selecting) {
            if selecting {
                Button("Done") { selecting = false; selectedIds.removeAll() }
                    .appConfirmationButton()
            } else {
                optionsMenu(list)
                    .tint(.primary)
            }
        }
        .pixelHidesGlass()
        ToolbarItemGroup(placement: .bottomBar) {
            if selecting {
                Button("Select All") { selectedIds = Set(visible.map(\.id)) }
                Spacer()
                AppMenu {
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
                    } label: { Label("Star", systemImage: "star") }
                    AppMenu("Move to List") {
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
                        Label("Delete", systemImage: "trash").foregroundStyle(.red)
                    }
                } label: { Label("Actions", systemImage: "ellipsis.circle") }
                .disabled(selectedIds.isEmpty)
            }
        }
        .pixelHidesGlass()
    }

    private func decorated<V: View>(_ base: V, list: ReminderList, completedCount: Int) -> some View {
        base
        .tint(list.color)
        // Android: the floating "+" takes the list's colour while a list is open.
        .chromeAddAction(.reminders, id: "list-\(listId)", enabled: !selecting, tint: list.color) {
            guard var current = store.list(id: listId) else { return }
            let draft = Reminder(title: "")
            inlineEdit.newDraftId = draft.id
            withAnimation {
                if current.othersCollapsed {
                    current.othersCollapsed = false
                    store.updateList(current)
                }
                store.addReminder(draft, to: listId)
            }
        }
        .sheet(item: $editorMode) { mode in
            ReminderEditorView(mode: mode).appStores()
        }
        .sheet(isPresented: $showListInfo) {
            ListEditorView(listId: listId).appStores()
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
        .sheet(isPresented: $showShare) { ListShareSheet(listId: listId).appStores() }
        .task(id: "\(listId)|\(cloud.session?.accountKey ?? "")|\(cloud.isAvailable)") {
            guard let session = cloud.session, let client = cloud.activeClient else { return }
            let state = sharing.listState(list, session: session)
            guard state.isShared, let remoteId = state.remoteRecordId, !remoteId.isEmpty else { return }
            try? await sharing.pullSharedList(state, client: client, session: session, reminders: store)
        }
    }

    // MARK: - Completed bar

    private func completedBar(_ list: ReminderList, count: Int) -> some View {
        HStack(spacing: 6) {
            ListPixelLabel(text: String(localized: "\(count) Completed"), color: isPixel ? px.inkDim : .secondary)
            ListPixelLabel(text: "·", color: isPixel ? px.inkDim : .secondary)
            Button { confirmClearCompleted = true } label: {
                ListPixelLabel(text: String(localized: "Clear"), color: isPixel ? px.accent : .accentColor)
            }
            .buttonStyle(.borderless)
            Spacer()
            Button {
                setShowCompleted(!list.showCompleted)
            } label: {
                ListPixelLabel(text: list.showCompleted ? String(localized: "Hide") : String(localized: "Show"),
                               color: isPixel ? px.accent : .accentColor)
            }
            .buttonStyle(.borderless)
        }
        .font(.subheadline)
    }

    // MARK: - Sections

    @ViewBuilder
    private func sectionHeaderRow(_ list: ReminderList, section: ListSection?) -> some View {
        let row = ReminderDragRow.section(section?.id)
        let isCollapsed = section?.collapsed ?? list.othersCollapsed
        let isHighlighted = isCollapsed
            && reminderReorder.landing?.target == row.key
            && (reminderReorder.landing?.position == .inside || reminderReorder.landing?.position == .after)
        let draggingThisSection = section != nil && reminderReorder.source == row.key

        sectionHeader(list, section: section)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background {
                if isHighlighted {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .pixelFill(list.color.opacity(0.14))
                        .padding(.horizontal, 12)
                }
            }
            .contentShape(Rectangle())
            .listRowDrag(reminderReorder, id: row.key, actions: section == nil ? nil : dragActions(for: row))
            .opacity(draggingThisSection ? 0 : 1)
    }

    @ViewBuilder
    private func sectionView(_ list: ReminderList, section: ListSection?, reminders: [Reminder], showHeader: Bool) -> some View {
        if showHeader {
            sectionHeaderRow(list, section: section)
        }
        if !(section?.collapsed ?? list.othersCollapsed) {
            selectionRows(list, reminders: reminders)
        }
    }

    private enum FlatListItem {
        case sectionHeader(ListSection?)
        case reminder(Reminder, indentParent: String?)
        case subtask(ReminderSubtask, parent: Reminder)
        case newReminder(sectionId: String?)

        var key: String {
            switch self {
            case .sectionHeader(let section): ReminderDragRow.section(section?.id).key
            case .reminder(let r, _): ReminderDragRow.reminder(r.id).key
            case .subtask(let child, _): ReminderDragRow.subtask(child.id).key
            case .newReminder(let sectionId): "new:\(sectionId ?? "__others__")"
            }
        }
    }

    private func flatListItems(_ list: ReminderList, visible: [Reminder], others: [Reminder]) -> [FlatListItem] {
        var result: [FlatListItem] = []
        let bySection = Dictionary(grouping: visible.filter { $0.sectionId != nil }, by: { $0.sectionId! })

        func appendSectionRows(_ section: ListSection?, items: [Reminder], showHeader: Bool) {
            let rowKey = ReminderDragRow.section(section?.id).key
            let draggingThisSection = section != nil && reminderReorder.source == rowKey
            if showHeader {
                result.append(.sectionHeader(section))
            }
            guard !draggingThisSection, !(section?.collapsed ?? list.othersCollapsed) else { return }
            for (index, r) in items.enumerated() {
                let above = index > 0 ? items[index - 1] : nil
                let indentParent = (!r.completed && r.subtasks.isEmpty && above?.completed == false) ? above?.id : nil
                result.append(.reminder(r, indentParent: indentParent))
                if !collapsedSubtasks.contains(r.id) {
                    for child in r.subtasks {
                        result.append(.subtask(child, parent: r))
                    }
                }
            }
            result.append(.newReminder(sectionId: section?.id))
        }

        for section in list.sections {
            appendSectionRows(section, items: bySection[section.id] ?? [], showHeader: true)
        }
        appendSectionRows(nil, items: others, showHeader: !list.sections.isEmpty)
        return result
    }

    private func selectionRows(_ list: ReminderList, reminders: [Reminder]) -> some View {
        ForEach(reminders) { r in
            VStack(spacing: 0) {
                Button {
                    if selectedIds.contains(r.id) { selectedIds.remove(r.id) } else { selectedIds.insert(r.id) }
                } label: {
                    HStack(spacing: 12) {
                        if isPixel {
                            PixelCheckBox(isOn: selectedIds.contains(r.id), ring: selectedIds.contains(r.id) ? list.color : px.inkDim, fill: list.color)
                        } else {
                            Image(systemName: selectedIds.contains(r.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedIds.contains(r.id) ? list.color : Color.secondary)
                        }
                        Text(r.title).foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                rowSeparator(inset: 54)
            }
        }
    }

    private func reminderDragRow(_ ref: ReminderRef, indentParent: String?) -> some View {
        let reminder = ref.reminder
        let row = ReminderDragRow.reminder(reminder.id)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ReminderRow(ref: ref) {
                    editorMode = .edit(reminderId: reminder.id)
                }
                if !reminder.subtasks.isEmpty {
                    Button {
                        withAnimation(.snappy) {
                            if collapsedSubtasks.contains(reminder.id) { collapsedSubtasks.remove(reminder.id) }
                            else { collapsedSubtasks.insert(reminder.id) }
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.footnote.bold())
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(collapsedSubtasks.contains(reminder.id) ? 0 : 90))
                            .frame(width: 30, height: 36)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(collapsedSubtasks.contains(reminder.id) ? Text("Expand Subtasks") : Text("Collapse Subtasks"))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 3)

            rowSeparator(inset: 54)
        }
        .background {
            if reminderReorder.landing?.target == row.key && reminderReorder.landing?.position == .inside {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .pixelFill(Color.accentColor.opacity(0.12))
                    .padding(.horizontal, 12)
            }
        }
        .listRowDrag(reminderReorder, id: row.key, actions: reminder.completed ? nil : dragActions(for: row))
        .opacity(taskIsLifted(reminder.id) || reminderReorder.source == ReminderDragRow.section(reminder.sectionId).key ? 0 : 1)
        .reminderRowActions(
            ref,
            indentParentId: indentParent,
            scrollSwipe: $activeSwipeId,
            dragDisabled: reminderReorder.source != nil
        ) {
            editorMode = .edit(reminderId: reminder.id)
        }
    }

    private func subtaskDragRow(_ child: ReminderSubtask, parent: Reminder, listId: String, tint: Color) -> some View {
        let row = ReminderDragRow.subtask(child.id)
        let details = child.details
        let notes = details?.notes.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let due = details.flatMap { ReminderFormatting.dueText($0) }
        let isOverdue = details?.isOverdue == true && !child.completed
        let marks = details?.priorityLevel.marks ?? ""
        let flagged = details?.flagged == true

        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Button {
                    withAnimation { store.toggleCompleted(child.id) }
                } label: {
                    if isPixel {
                        PixelCheckBox(isOn: child.completed, ring: px.inkDim, fill: tint)
                    } else {
                        Image(systemName: child.completed ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(child.completed ? tint : Color.secondary)
                    }
                }
                .buttonStyle(.borderless)
                .padding(.top, 1)
                .accessibilityLabel(child.completed ? Text("Mark Incomplete") : Text("Mark Complete"))

                VStack(alignment: .leading, spacing: 2) {
                    subtaskTitleText(child.title, marks: marks, completed: child.completed, tint: tint)
                        .strikethrough(child.completed)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if !notes.isEmpty {
                        Text(notes)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }

                    if due != nil || details?.urgent == true {
                        HStack(spacing: 6) {
                            if let due {
                                Text(due)
                                    .foregroundStyle(isOverdue ? Color.red : Color.secondary)
                            }
                            if details?.urgent == true {
                                Image(systemName: "alarm")
                                    .font(.system(size: 12))
                                    .foregroundStyle(isOverdue ? Color.red : Color.secondary)
                            }
                        }
                        .font(.system(size: 13))
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    editorMode = .editSubtask(parentId: parent.id, subtaskId: child.id)
                }

                if flagged {
                    Image(systemName: "star.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(argb: 0xFFFF9500))
                        .padding(.top, 3)
                }
            }
            .padding(.leading, 54)
            .padding(.trailing, 20)
            .padding(.vertical, 6)
            .listPixelRowRule(inset: 54)

            rowSeparator(inset: 54)
        }
        .contentShape(Rectangle())
        .listRowDrag(reminderReorder, id: row.key, actions: parent.completed ? nil : dragActions(for: row))
        .opacity(taskIsLifted(child.id) || taskIsLifted(parent.id) ||
                 reminderReorder.source == ReminderDragRow.section(parent.sectionId).key ? 0 : 1)
        .subtaskRowActions(
            child,
            parentId: parent.id,
            listId: listId,
            scrollSwipe: $activeSwipeId,
            dragDisabled: reminderReorder.source != nil
        ) {
            editorMode = .editSubtask(parentId: parent.id, subtaskId: child.id)
        }
    }

    private func subtaskTitleText(_ rawTitle: String, marks: String, completed: Bool, tint: Color) -> Text {
        let title = rawTitle.isEmpty ? String(localized: "New Reminder") : rawTitle
        let base = Text(title).font(.system(size: 16)).foregroundColor(completed ? .secondary : .primary)
        guard !marks.isEmpty else { return base }
        return Text(marks + " ").font(.system(size: 16, weight: .semibold))
            .foregroundColor(completed ? .secondary : tint) + base
    }

    @ViewBuilder
    private func rowSeparator(inset: CGFloat) -> some View {
        if !isPixel {
            Rectangle()
                .fill(Color(uiColor: .separator).opacity(0.45))
                .frame(height: 1.0 / max(displayScale, 1))
                .padding(.leading, inset)
        }
    }

    private func taskIsLifted(_ id: String) -> Bool {
        reminderReorder.source.flatMap { ReminderDragRow($0)?.taskID } == id
    }

    private func dragActions(for source: ReminderDragRow) -> ListRowDragActions? {
        guard !selecting, inlineEdit.activeId == nil, let list = store.list(id: listId), !list.columns else { return nil }
        let startsIndented: Bool = if case .subtask = source { true } else { false }
        let storeRef = store
        return ListRowDragActions(
            accepts: { key in
                guard let current = store.list(id: listId), let target = ReminderDragRow(key),
                      source.taskID == nil || source.taskID != target.taskID else { return false }
                if case .section = source {
                    guard case .section(let targetID) = target, targetID != nil else { return false }
                    return targetID != source.sectionID(in: current)
                }
                switch target {
                case .section: return true
                case .subtask: return target.parent(in: current)?.completed == false
                case .reminder(let id): return current.reminders.first { $0.id == id }?.completed == false
                }
            },
            isSourcePlaceholder: { key in
                source.taskID != nil && source.taskID == ReminderDragRow(key)?.taskID
            },
            canHold: { key in
                guard let current = store.list(id: listId), let target = ReminderDragRow(key),
                      let moving = source.taskID else { return false }
                if case .section(let id) = target {
                    return id.flatMap { id in current.sections.first { $0.id == id }?.collapsed } ?? current.othersCollapsed
                }
                guard case .reminder(let targetID) = target, moving != targetID else { return false }
                if case .subtask = source { return true }
                return current.reminders.first { $0.id == moving }?.subtasks.isEmpty == true
            },
            didHold: { key in
                if case .reminder(let id)? = ReminderDragRow(key) { collapsedSubtasks.remove(id) }
            },
            startsIndented: startsIndented,
            isPreviewIndented: { drop in
                guard let drop, let current = store.list(id: listId) else { return startsIndented }
                return current.isDropNestedAsSubtask(drop, collapsedParents: collapsedSubtasks)
            },
            crossScreenPayload: { [weak storeRef] in
                guard let current = storeRef?.list(id: listId) else { return nil }
                return Self.crossScreenPayload(for: source, in: current)
            },
            commit: commitReminderDrag
        )
    }

    private static func crossScreenPayload(for source: ReminderDragRow, in list: ReminderList) -> CrossScreenDragPayload? {
        switch source {
        case .reminder(let id):
            guard let r = list.reminders.first(where: { $0.id == id }) else { return nil }
            return CrossScreenDragPayload.reminder(r, in: list)
        case .subtask(let id):
            guard let parent = source.parent(in: list),
                  let sub = parent.subtasks.first(where: { $0.id == id }) else { return nil }
            return CrossScreenDragPayload.subtask(sub, parentId: parent.id, in: list)
        case .section(let id):
            guard let id, let section = list.sections.first(where: { $0.id == id }) else { return nil }
            return CrossScreenDragPayload.section(section, in: list)
        }
    }

    private func commitReminderDrag(_ drop: ListRowDrop) {
        guard let current = store.list(id: listId) else { return }
        let newSectionID = UUID().uuidString
        guard let updated = current.applyingReminderDrop(drop, newSectionID: newSectionID, collapsedParents: collapsedSubtasks) else { return }
        store.updateDraggedReminderList(updated, replacing: current)
        if let created = updated.sections.first(where: { $0.id == newSectionID }) {
            startRename(created)
        }
    }

    @ViewBuilder
    private func sectionHeader(_ list: ReminderList, section: ListSection?) -> some View {
        if let section {
            HStack {
                // Android section header: 21pt bold in the primary colour; tapping folds it.
                ListPixelHeader(text: section.title, color: isPixel ? px.ink : .primary, size: 21)
                Spacer()
                Button {
                    toggleCollapsed(section.id)
                } label: {
                    Group {
                        if isPixel {
                            PixelSymbol("chevron.right", color: px.inkDim, rows: 9, cell: 1.5)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.subheadline.bold())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .rotationEffect(.degrees(section.collapsed ? 0 : 90))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(section.collapsed ? Text("Expand Section") : Text("Collapse Section"))
            }
            .textCase(nil)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.snappy) { toggleCollapsed(section.id) } }
            .appContextMenu {
                Button {
                    startRename(section)
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                ContextMenuDeleteButton("Delete Section") {
                    withAnimation { store.deleteSection(section.id, in: listId) }
                }
            }
        } else {
            Button {
                guard var current = store.list(id: listId) else { return }
                current.othersCollapsed.toggle()
                withAnimation(.snappy) { store.updateList(current) }
            } label: {
                HStack {
                    ListPixelHeader(text: String(localized: "Others"), color: isPixel ? px.inkDim : .secondary, size: 21)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.subheadline.bold())
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(list.othersCollapsed ? 0 : 90))
                }
                .textCase(nil)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func newReminderRow(_ list: ReminderList, sectionId: String?) -> some View {
        let key = sectionId ?? Self.othersKey
        return HStack(spacing: 12) {
            if isPixel {
                PixelCheckBox(isOn: false, ring: px.inkDim, dotted: true)
            } else {
                Circle()
                    .strokeBorder(Color(uiColor: .systemGray3), lineWidth: 1.5)
                    .frame(width: 22, height: 22)
            }
            TextField("New Reminder", text: newTitleBinding(key))
                .focused($focusedNewRow, equals: key)
                .submitLabel(.next)
                .onSubmit { submitNewReminder(key: key, sectionId: sectionId) }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    // MARK: - Toolbar menu

    private func optionsMenu(_ list: ReminderList) -> some View {
        AppMenu {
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
            if cloud.isAvailable {
                Button {
                    showShare = true
                } label: {
                    Label("Share List", systemImage: "person.crop.circle.badge.plus")
                }
            }
            Button {
                ListPrintTools.print(list)
            } label: {
                Label("Print", systemImage: "printer")
            }

            AppMenu {
                AppMenuPicker("Sort By", selection: sortBinding) {
                    ForEach(ListSortOrder.allCases) { order in
                        Text(order.titleKey).appMenuTag(order)
                    }
                }
                if list.sort != .manual {
                    AppMenuPicker("Order", selection: ascendingBinding) {
                        Text("Ascending").appMenuTag(true)
                        Text("Descending").appMenuTag(false)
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

            AppMenuDivider()

            Button(role: .destructive) {
                confirmDeleteList = true
            } label: {
                Label("Delete List", systemImage: "trash").foregroundStyle(.red)
            }
        } label: {
            Image(systemName: "ellipsis")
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


}

#Preview {
    let store = ReminderStore.listViewsPreviewStore()
    return NavigationStack {
        ListDetailView(listId: store.lists.first?.id ?? "reminders")
    }
    .environmentObject(store)
}
