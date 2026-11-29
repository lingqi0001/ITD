import SwiftUI

// Port of com.todo.app.QuadrantScreen.kt: a 2x2 Eisenhower matrix of reminders.

/// The overview previews this many items; the detail page contains the full list.
private let quadrantOverviewItemLimit = 15

// MARK: - Root

struct QuadrantRootView: View {
    @EnvironmentObject private var store: ReminderStore
    @StateObject private var controller = QuadrantController()
    @State private var path: [Quadrant] = []

    var body: some View {
        NavigationStack(path: $path) {
            QuadrantOverview(onOpen: { path.append($0) })
                .navigationDestination(for: Quadrant.self) { quadrant in
                    QuadrantDetailView(quadrant: quadrant)
                }
        }
        .environmentObject(controller)
        .modifier(QuadrantPresentations(controller: controller))
    }
}

// MARK: - Overview

private struct QuadrantOverview: View {
    let onOpen: (Quadrant) -> Void

    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var controller: QuadrantController

    var body: some View {
        let groups = controller.grouped(store)
        ScrollView {
            Grid(horizontalSpacing: 8, verticalSpacing: 12) {
                GridRow {
                    card(.importantUrgent, groups)
                    card(.importantNotUrgent, groups)
                }
                GridRow {
                    card(.urgentNotImportant, groups)
                    card(.neither, groups)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Eisenhower Matrix")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    QuadrantOptionsMenuContent(onSelect: nil)
                    Divider()
                    AppUtilityMenuItems()
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel(Text("Matrix Options"))
            }
        }
    }

    private func card(_ quadrant: Quadrant, _ groups: [Quadrant: [QuadrantItem]]) -> some View {
        QuadrantCard(quadrant: quadrant, items: groups[quadrant] ?? [], onOpen: { onOpen(quadrant) })
    }
}

private struct QuadrantCard: View {
    let quadrant: Quadrant
    let items: [QuadrantItem]
    let onOpen: () -> Void

    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var controller: QuadrantController
    @State private var cardTargeted = false
    @State private var targetedRow: String?
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 36

    private var highlighted: Bool { cardTargeted || targetedRow != nil }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 20, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            header
            if items.isEmpty {
                Text("No Reminders")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else {
                let preview = Array(items.prefix(quadrantOverviewItemLimit))
                let maxHeight: CGFloat = 225
                if CGFloat(preview.count) * rowHeight > maxHeight {
                    ScrollView {
                        rows(preview)
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: maxHeight)
                } else {
                    rows(preview)
                }
                if items.count > quadrantOverviewItemLimit {
                    Text("\(items.count - quadrantOverviewItemLimit) more")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.top, 4)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 144, maxHeight: .infinity, alignment: .top)
        .background(shape.fill(highlighted ? quadrant.accent.opacity(0.25) : Color(.secondarySystemGroupedBackground)))
        // Use the system Liquid Glass material on iOS 26, with the shared
        // material fallback on iOS 17–25. The card's coloured drag state is
        // deliberately kept underneath so moving work between quadrants stays
        // as legible as it is on Android.
        .reminderGlass(cornerRadius: 20)
        .contentShape(shape)
        .onTapGesture(perform: onOpen)
        .dropDestination(for: String.self) { ids, _ in
            drop(ids, before: nil)
        } isTargeted: { cardTargeted = $0 }
        .animation(.easeOut(duration: 0.15), value: highlighted)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text("Open")) { onOpen() }
    }

    /// Glyph + title + count on one line keeps the header short; the title may wrap, never clip.
    private var header: some View {
        HStack(alignment: .top, spacing: 6) {
            QuadrantGlyph(color: quadrant.accent, highlight: quadrant.index)
                .frame(width: 16, height: 16)
                .padding(.top, 2)
            Text(quadrant.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(quadrant.accent)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(items.count)")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Button {
                controller.beginQuickAdd(quadrant)
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(quadrant.accent)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("New Reminder"))
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 40, alignment: .top)
    }

    private func rows(_ preview: [QuadrantItem]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(preview.enumerated()), id: \.element.id) { index, item in
                VStack(spacing: 0) {
                    if index > 0 {
                        Divider().padding(.leading, 28)
                    }
                    QuadrantCompactRow(item: item, quadrant: quadrant)
                        .frame(height: rowHeight)
                }
                .overlay(alignment: .top) {
                    if targetedRow == item.key {
                        Capsule()
                            .fill(quadrant.accent)
                            .frame(height: 3)
                            .padding(.leading, 26)
                            .offset(y: -1.5)
                    }
                }
                .dropDestination(for: String.self) { ids, _ in
                    drop(ids, before: item.key)
                } isTargeted: { targeted in
                    if targeted {
                        targetedRow = item.key
                    } else if targetedRow == item.key {
                        targetedRow = nil
                    }
                }
            }
        }
    }

    private func drop(_ ids: [String], before: String?) -> Bool {
        targetedRow = nil
        cardTargeted = false
        guard let id = ids.first, store.reminder(id: id) != nil else { return false }
        controller.move(reminderId: id, to: quadrant, before: before, store: store)
        return true
    }
}

/// One-line overview row: completion circle + title. Drag it to another quadrant.
private struct QuadrantCompactRow: View {
    let item: QuadrantItem
    let quadrant: Quadrant

    @EnvironmentObject private var controller: QuadrantController

    var body: some View {
        HStack(spacing: 4) {
            QuadrantCompletionButton(reminderId: item.key, completed: item.completed, tint: quadrant.accent, size: 20)
            Text(item.title)
                .font(.system(size: 14))
                .strikethrough(item.completed)
                .foregroundStyle(item.completed ? .secondary : .primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if item.flagged {
                Image(systemName: "flag.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(quadrant.accent)
                    .accessibilityLabel(Text("Flagged"))
            }
        }
        .padding(.trailing, 4)
        .contentShape(Rectangle())
        .onTapGesture { controller.editorMode = .edit(reminderId: item.key) }
        .contextMenu { QuadrantItemMenu(item: item) }
        .draggable(item.key) {
            QuadrantDragPreview(title: item.title, tint: quadrant.accent)
        }
    }
}

private struct QuadrantDragPreview: View {
    let title: String
    let tint: Color

    var body: some View {
        HStack(spacing: 8) {
            Circle().strokeBorder(tint, lineWidth: 1.5).frame(width: 18, height: 18)
            Text(title).font(.subheadline).lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .reminderGlass(cornerRadius: 12)
    }
}

// MARK: - Detail page

private struct QuadrantDetailView: View {
    let quadrant: Quadrant

    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var controller: QuadrantController
    @State private var selection = Set<String>()
    @State private var editMode: EditMode = .inactive
    @State private var newTitle = ""
    @State private var confirmBulkDelete = false
    @FocusState private var addFocused: Bool

    private var isEditing: Bool { editMode.isEditing }

    var body: some View {
        let rows = controller.items(in: quadrant, store: store)
        List(selection: $selection) {
            ForEach(rows) { item in
                QuadrantDetailRow(item: item, quadrant: quadrant, listName: store.list(id: item.listId)?.name ?? "")
                    .tag(item.key)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button {
                            controller.deletePrompt = item
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .tint(.red)
                        Button {
                            store.toggleFlag(item.key)
                        } label: {
                            if item.flagged {
                                Label("Unflag", systemImage: "flag.slash")
                            } else {
                                Label("Flag", systemImage: "flag")
                            }
                        }
                        .tint(.orange)
                        Button {
                            controller.editorMode = .edit(reminderId: item.key)
                        } label: {
                            Label("Details", systemImage: "info.circle")
                        }
                        .tint(.gray)
                    }
            }
            .onMove { source, destination in
                withAnimation { controller.reorder(in: quadrant, from: source, to: destination, store: store) }
            }

            if rows.isEmpty {
                Text("No Reminders")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .listRowSeparator(.hidden)
                    .selectionDisabled()
            }

            if !isEditing {
                quickAddRow
            }
        }
        .listStyle(.plain)
        .contextMenu(forSelectionType: String.self) { ids in
            selectionMenu(ids, rows: rows)
        } primaryAction: { ids in
            guard !isEditing, ids.count == 1, let id = ids.first else { return }
            controller.editorMode = .edit(reminderId: id)
        }
        .environment(\.editMode, $editMode)
        .navigationTitle(quadrant.title)
        .navigationBarTitleDisplayMode(.inline)
        .tint(quadrant.accent)
        .toolbar { toolbarContent }
        .onChange(of: rows.map(\.key)) { _, keys in
            selection.formIntersection(keys)
        }
        .confirmationDialog(
            selection.count == 1 ? Text("Delete 1 reminder?") : Text("Delete \(selection.count) reminders?"),
            isPresented: $confirmBulkDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                controller.bulkDelete(selection, store: store)
                selection = []
            }
        } message: {
            Text("This cannot be undone.")
        }
    }

    private var quickAddRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(quadrant.accent)
            TextField("New Reminder", text: $newTitle)
                .focused($addFocused)
                .submitLabel(.done)
                .onSubmit(commitNew)
        }
        .padding(.vertical, 6)
        .listRowSeparator(.hidden)
        .selectionDisabled()
    }

    private func commitNew() {
        let added = withAnimation { store.quadrantAddReminder(title: newTitle, to: quadrant) }
        newTitle = ""
        // Keep the field focused for the next entry, like Apple Reminders.
        if added { addFocused = true }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if isEditing {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") {
                    withAnimation {
                        editMode = .inactive
                        selection = []
                    }
                }
                .fontWeight(.semibold)
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Menu {
                    ForEach(Quadrant.allCases) { q in
                        Button(q.title) {
                            controller.bulkMove(selection, to: q, store: store)
                            selection = []
                        }
                    }
                } label: {
                    Label("Move to Quadrant", systemImage: "square.grid.2x2")
                }
                Spacer()
                Button {
                    controller.bulkFlag(selection, store: store)
                } label: {
                    Label("Flag", systemImage: "flag")
                }
                Spacer()
                Button {
                    controller.bulkComplete(selection, store: store)
                    selection = []
                } label: {
                    Label("Complete", systemImage: "checkmark.circle")
                }
                Spacer()
                Button(role: .destructive) {
                    confirmBulkDelete = true
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    QuadrantOptionsMenuContent(onSelect: {
                        selection = []
                        withAnimation { editMode = .active }
                    })
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel(Text("Matrix Options"))
            }
        }
    }

    @ViewBuilder
    private func selectionMenu(_ ids: Set<String>, rows: [QuadrantItem]) -> some View {
        if ids.count == 1, let id = ids.first, let item = rows.first(where: { $0.key == id }) {
            QuadrantItemMenu(item: item)
        } else if ids.count > 1 {
            Menu {
                ForEach(Quadrant.allCases) { q in
                    Button(q.title) { controller.bulkMove(ids, to: q, store: store) }
                }
            } label: {
                Label("Move to Quadrant", systemImage: "square.grid.2x2")
            }
            Button {
                controller.bulkFlag(ids, store: store)
            } label: {
                Label("Flag", systemImage: "flag")
            }
            Button {
                controller.bulkComplete(ids, store: store)
            } label: {
                Label("Complete", systemImage: "checkmark.circle")
            }
        }
    }
}

/// Full row on the detail page: circle, title (up to 6 lines), "list · !!! · date" with flag, notes.
private struct QuadrantDetailRow: View {
    let item: QuadrantItem
    let quadrant: Quadrant
    let listName: String

    private var attributes: String {
        var parts: [String] = []
        if !listName.trimmingCharacters(in: .whitespaces).isEmpty { parts.append(listName) }
        if item.priority > 0 { parts.append(String(repeating: "!", count: min(item.priority, 3))) }
        if let due = item.dueAt { parts.append(due.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            QuadrantCompletionButton(reminderId: item.key, completed: item.completed, tint: quadrant.accent, size: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.body)
                    .strikethrough(item.completed)
                    .foregroundStyle(item.completed ? .secondary : .primary)
                    .lineLimit(6)
                if item.flagged || !attributes.isEmpty {
                    HStack(spacing: 4) {
                        if item.flagged {
                            Image(systemName: "flag.fill")
                                .font(.caption)
                                .foregroundStyle(quadrant.accent)
                                .accessibilityLabel(Text("Flagged"))
                        }
                        if !attributes.isEmpty {
                            Text(attributes)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                if !item.reminder.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(item.reminder.notes)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

// MARK: - Shared pieces

/// Completion circle in the quadrant accent. Like Apple, the circle fills at once and the reminder
/// completes a moment later, so a second tap in between cancels it.
private struct QuadrantCompletionButton: View {
    let reminderId: String
    let completed: Bool
    let tint: Color
    var size: CGFloat = 22

    @EnvironmentObject private var store: ReminderStore
    @State private var pending = false
    @State private var feedbackTick = 0

    private var showsCompleted: Bool { completed || pending }

    var body: some View {
        Button(action: toggle) {
            ZStack {
                Circle()
                    .strokeBorder(showsCompleted ? tint : Color.secondary.opacity(0.5), lineWidth: 1.5)
                if showsCompleted {
                    Circle()
                        .fill(tint)
                        .padding(size * 0.18)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: size, height: size)
            .frame(width: size + 6, height: size + 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .sensoryFeedback(.success, trigger: feedbackTick)
        .accessibilityLabel(completed ? Text("Mark as Incomplete") : Text("Mark as Completed"))
    }

    private func toggle() {
        feedbackTick += 1
        if pending {
            withAnimation(.easeOut(duration: 0.15)) { pending = false }
            return
        }
        if completed {
            withAnimation { store.toggleCompleted(reminderId) }
            return
        }
        withAnimation(.easeOut(duration: 0.15)) { pending = true }
        let id = reminderId
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard pending else { return }
            withAnimation { store.toggleCompleted(id) }
            pending = false
        }
    }
}

/// Context menu for one reminder (overview and detail): details, flag, complete, priority,
/// move to quadrant, urgent, delete.
private struct QuadrantItemMenu: View {
    let item: QuadrantItem

    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var controller: QuadrantController

    var body: some View {
        Button {
            controller.editorMode = .edit(reminderId: item.key)
        } label: {
            Label("Show Details", systemImage: "info.circle")
        }
        Button {
            store.toggleFlag(item.key)
        } label: {
            if item.flagged {
                Label("Unflag", systemImage: "flag.slash")
            } else {
                Label("Flag", systemImage: "flag")
            }
        }
        Button {
            withAnimation { store.toggleCompleted(item.key) }
        } label: {
            if item.completed {
                Label("Mark as Incomplete", systemImage: "circle")
            } else {
                Label("Mark as Completed", systemImage: "checkmark.circle")
            }
        }

        Picker(selection: priorityBinding) {
            ForEach(ReminderPriority.allCases) { p in
                Text(p.title).tag(p)
            }
        } label: {
            Label("Priority", systemImage: "exclamationmark")
        }
        .pickerStyle(.menu)

        Menu {
            ForEach(Quadrant.allCases) { q in
                Button {
                    controller.move(reminderId: item.key, to: q, store: store)
                } label: {
                    if q == item.quadrant {
                        Label(q.title, systemImage: "checkmark")
                    } else {
                        Text(q.title)
                    }
                }
            }
        } label: {
            Label("Move to Quadrant", systemImage: "square.grid.2x2")
        }

        Button {
            controller.toggleUrgent(item, store: store)
        } label: {
            if item.reminder.urgent {
                Label("Not Urgent", systemImage: "bell.slash")
            } else {
                Label("Urgent", systemImage: "alarm")
            }
        }

        Divider()

        Button(role: .destructive) {
            controller.deletePrompt = item
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private var priorityBinding: Binding<ReminderPriority> {
        Binding(
            get: { store.reminder(id: item.key)?.reminder.priorityLevel ?? ReminderPriority.none },
            set: { store.quadrantSetPriority(item.key, $0) }
        )
    }
}

/// "Matrix Options": sort, reverse, show completed, select (detail only), source lists.
private struct QuadrantOptionsMenuContent: View {
    let onSelect: (() -> Void)?

    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var controller: QuadrantController

    var body: some View {
        Picker(selection: $controller.sort) {
            ForEach(QuadrantSort.allCases) { s in
                Text(s.title).tag(s)
            }
        } label: {
            Label("Sort By", systemImage: "arrow.up.arrow.down")
        }
        .pickerStyle(.menu)

        Toggle(isOn: $controller.reverse) {
            Label("Reverse Order", systemImage: "arrow.uturn.down")
        }

        Button {
            withAnimation { controller.showCompleted.toggle() }
        } label: {
            if controller.showCompleted {
                Label("Hide Completed", systemImage: "eye.slash")
            } else {
                Label("Show Completed", systemImage: "eye")
            }
        }

        if let onSelect {
            Button(action: onSelect) {
                Label("Select Reminders", systemImage: "checkmark.circle")
            }
        }

        let lists = store.quadrantSourceLists
        if lists.count > 1 {
            Divider()
            Menu {
                ForEach(lists) { list in
                    Toggle(list.name, isOn: Binding(
                        get: { controller.isListIncluded(list.id) },
                        set: { included in withAnimation { controller.setList(list.id, included: included) } }
                    ))
                }
            } label: {
                Label("Lists", systemImage: "list.bullet")
            }
        }
    }
}

/// Small 2x2 matrix glyph with the quadrant's own cell highlighted (Android MatrixGlyph).
private struct QuadrantGlyph: View {
    let color: Color
    let highlight: Int

    var body: some View {
        GeometryReader { geo in
            let gap = geo.size.width * 0.12
            let cell = (geo.size.width - gap) / 2
            VStack(spacing: gap) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0..<2, id: \.self) { column in
                            RoundedRectangle(cornerRadius: cell * 0.3, style: .continuous)
                                .fill(row * 2 + column == highlight ? color : color.opacity(0.3))
                                .frame(width: cell, height: cell)
                        }
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Alerts and sheets

private struct QuadrantPresentations: ViewModifier {
    @ObservedObject var controller: QuadrantController
    @EnvironmentObject private var store: ReminderStore

    func body(content: Content) -> some View {
        content
            .sheet(item: $controller.editorMode) { mode in
                ReminderEditorView(mode: mode)
            }
            .sheet(item: $controller.scheduleRequest) { request in
                QuadrantScheduleSheet(
                    reminderTitle: store.reminder(id: request.reminderId)?.reminder.title ?? "",
                    initialDate: initialDate(for: request),
                    onSet: { date in controller.applySchedule(request, date: date, store: store) }
                )
            }
            .alert("Delete Reminder?", isPresented: presence(\.deletePrompt), presenting: controller.deletePrompt) { item in
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    withAnimation { store.deleteReminder(item.key) }
                }
            } message: { item in
                Text(item.title)
            }
            .alert("Set Date and Time", isPresented: presence(\.schedulePrompt), presenting: controller.schedulePrompt) { request in
                Button("Cancel", role: .cancel) { controller.declineSchedulePrompt(request) }
                Button("Set") { controller.acceptSchedulePrompt(request) }
            } message: { _ in
                Text("Urgent reminders need a date, time and notification permission.")
            }
            .alert("Move to a non-urgent quadrant?", isPresented: presence(\.fallbackPrompt), presenting: controller.fallbackPrompt) { request in
                Button("Cancel", role: .cancel) {}
                Button("Move") { controller.applyFallback(request, store: store) }
            } message: { _ in
                Text("The chosen importance will be kept.")
            }
            .alert("New Reminder", isPresented: presence(\.quickAddTarget), presenting: controller.quickAddTarget) { quadrant in
                TextField("Title", text: $controller.quickAddTitle)
                Button("Cancel", role: .cancel) { controller.quickAddTitle = "" }
                Button("Add") { controller.commitQuickAdd(quadrant, store: store) }
            } message: { quadrant in
                Text(quadrant.title)
            }
            .alert("Some Reminders Not Moved", isPresented: presence(\.notice), presenting: controller.notice) { _ in
                Button("OK", role: .cancel) {}
            } message: { notice in
                Text(notice)
            }
    }

    /// `isPresented` for an optional published value; dismissing clears it.
    private func presence<T>(_ keyPath: ReferenceWritableKeyPath<QuadrantController, T?>) -> Binding<Bool> {
        Binding(
            get: { controller[keyPath: keyPath] != nil },
            set: { if !$0 { controller[keyPath: keyPath] = nil } }
        )
    }

    private func initialDate(for request: QuadrantMoveRequest) -> Date {
        if let r = store.reminder(id: request.reminderId)?.reminder, r.dateEnabled, let due = r.dueAt {
            if r.timeEnabled { return due }
            // Keep the chosen day, at the next full hour's time of day.
            let cal = Calendar.current
            let hour = cal.component(.hour, from: ReminderStore.quadrantNextHour())
            return cal.date(bySettingHour: hour, minute: 0, second: 0, of: due) ?? due
        }
        return ReminderStore.quadrantNextHour()
    }
}

/// Native date + time picker used when a reminder is moved to an urgent quadrant without a schedule.
private struct QuadrantScheduleSheet: View {
    let reminderTitle: String
    let onSet: (Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var date: Date

    init(reminderTitle: String, initialDate: Date, onSet: @escaping (Date) -> Void) {
        self.reminderTitle = reminderTitle
        self.onSet = onSet
        _date = State(initialValue: initialDate)
    }

    var body: some View {
        NavigationStack {
            Form {
                if !reminderTitle.isEmpty {
                    Section {
                        Text(reminderTitle)
                            .font(.headline)
                    }
                }
                Section {
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                    DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute)
                } footer: {
                    Text("Urgent reminders need a date and time.")
                }
            }
            .navigationTitle("Set Date and Time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set") {
                        onSet(date)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

// MARK: - Preview

#Preview {
    let store = ReminderStore.listViewsPreviewStore()
    return QuadrantRootView()
        .environmentObject(store)
}
