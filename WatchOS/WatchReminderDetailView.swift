import SwiftUI
import WatchKit

struct WatchReminderDetailView: View {
    let listID: String
    let rowID: String

    @EnvironmentObject private var store: WatchListStore
    @State private var activeSheet: DetailSheet?
    @State private var showsError = false
    @State private var currentListID: String

    init(listID: String, rowID: String) {
        self.listID = listID
        self.rowID = rowID
        _currentListID = State(initialValue: listID)
    }

    private enum DetailSheet: String, Identifiable {
        case title, notes, url, dateTime, list, section, tags, subtasks, priority
        var id: String { rawValue }
    }

    private var list: WatchReminderList? {
        store.regularLists.first { $0.id == currentListID }
            ?? store.regularLists.first { $0.rows.contains { $0.id == rowID && $0.parentID == nil } }
            ?? store.lists.first { $0.id == currentListID }
    }

    private var row: WatchReminderRow? {
        list?.rows.first { $0.id == rowID && $0.parentID == nil }
    }

    private var subtasks: [WatchReminderRow] {
        (list?.rows ?? []).filter { $0.parentID == rowID }
    }

    private var tint: Color {
        guard let list else { return Color(red: 242 / 255, green: 131 / 255, blue: 79 / 255) }
        return HomeCardPalette.forList(list.colorArgb).colors[1]
    }

    private var isReadOnly: Bool { list?.isReadOnly == true }

    var body: some View {
        Group {
            if let list, let row {
                WatchCardStack(minimumTop: 28) { layout in
                    detailCard(icon: "textformat", title: "Title", value: row.title, layout: layout) {
                        activeSheet = .title
                    }
                    detailCard(icon: "note.text", title: "Notes",
                               value: (row.notes ?? "").isEmpty ? String(localized: "None") : (row.notes ?? ""),
                               muted: (row.notes ?? "").isEmpty, layout: layout) {
                        activeSheet = .notes
                    }
                    detailCard(icon: "link", title: "URL",
                               value: (row.url ?? "").isEmpty ? String(localized: "None") : (row.url ?? ""),
                               muted: (row.url ?? "").isEmpty, layout: layout) {
                        activeSheet = .url
                    }
                    detailCard(icon: "calendar", title: "Date & Time",
                               value: scheduleSummary(row),
                               muted: !(row.dateEnabled ?? (row.dueAt != nil)), layout: layout) {
                        activeSheet = .dateTime
                    }
                    detailCard(icon: list.icon, title: "List", value: list.name, layout: layout) {
                        activeSheet = .list
                    }
                    if let sections = list.sections, !sections.isEmpty {
                        let sectionTitle = sections.first { $0.id == row.sectionID }?.title ?? String(localized: "None")
                        detailCard(icon: "rectangle.split.3x1", title: "Section",
                                   value: sectionTitle, muted: row.sectionID == nil, layout: layout) {
                            activeSheet = .section
                        }
                    }
                    let tagsText = (row.tags ?? []).isEmpty
                        ? String(localized: "None")
                        : (row.tags ?? []).map { "#\($0)" }.joined(separator: " ")
                    detailCard(icon: "number", title: "Tags",
                               value: tagsText, muted: (row.tags ?? []).isEmpty, layout: layout) {
                        activeSheet = .tags
                    }
                    let doneSub = subtasks.filter(\.completed).count
                    let subText = subtasks.isEmpty
                        ? String(localized: "None")
                        : "\(doneSub)/\(subtasks.count)"
                    detailCard(icon: "checklist", title: "Subtasks",
                               value: subText, muted: subtasks.isEmpty, layout: layout) {
                        activeSheet = .subtasks
                    }
                    flaggedCard(row: row, list: list, layout: layout)
                    detailCard(icon: "exclamationmark.2", title: "Priority",
                               value: priorityTitle(row.priority ?? 0),
                               muted: (row.priority ?? 0) == 0, layout: layout) {
                        activeSheet = .priority
                    }
                }
            } else {
                ScrollView {
                    Text("Reminder unavailable")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding()
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .watchWhiteTitle("Details")
        .sheet(item: $activeSheet) { sheet in
            if let list, let row {
                sheetContent(sheet, row: row, list: list)
            }
        }
        .alert("Couldn’t update reminder", isPresented: $showsError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.lanError ?? String(localized: "Open Chrono on your paired iPhone and try again."))
        }
    }

    private func detailCard(icon: String, title: LocalizedStringKey, value: String,
                            muted: Bool = false, layout: WatchCardLayout,
                            action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius, style: .continuous)
        return Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(value)
                        .font(.system(size: 11))
                        .foregroundStyle(Color(argb: 0xFFA1A1A6))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 2)
            .watchCardSize(layout)
            .background(WatchCardLayout.surface, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(isReadOnly)
        .watchCardScrollEffect(layout)
    }

    private func flaggedCard(row: WatchReminderRow, list: WatchReminderList, layout: WatchCardLayout) -> some View {
        let shape = RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius, style: .continuous)
        let isFlagged = row.flagged ?? false
        return Button {
            var updated = row
            updated.flagged = !isFlagged
            save(updated, in: list.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isFlagged ? "star.fill" : "star")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isFlagged ? Color(argb: 0xFFF8CA97) : tint)
                    .frame(width: 20)
                Text("Flagged")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isFlagged ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(isFlagged ? tint : .secondary)
            }
            .padding(.horizontal, 2)
            .watchCardSize(layout)
            .background(WatchCardLayout.surface, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(isReadOnly)
        .watchCardScrollEffect(layout)
    }

    @ViewBuilder
    private func sheetContent(_ sheet: DetailSheet, row: WatchReminderRow, list: WatchReminderList) -> some View {
        switch sheet {
        case .title:
            WatchTextFieldSheet(title: "Title", initial: row.title, allowEmpty: false) { text in
                var updated = row
                updated.title = text
                save(updated, in: list.id)
            }
        case .notes:
            WatchTextFieldSheet(title: "Notes", initial: row.notes ?? "", allowEmpty: true) { text in
                var updated = row
                updated.notes = text
                save(updated, in: list.id)
            }
        case .url:
            WatchTextFieldSheet(title: "URL", initial: row.url ?? "", allowEmpty: true) { text in
                var updated = row
                updated.url = text
                save(updated, in: list.id)
            }
        case .dateTime:
            WatchDateTimeSheet(row: row, tint: tint) { updated in
                save(updated, in: list.id)
            }
        case .list:
            WatchListPickerSheet(lists: store.regularLists.filter { !$0.isReadOnly },
                                 selectedID: list.id, tint: tint) { newListID in
                if newListID != list.id {
                    save(row, in: list.id, targetListID: newListID)
                    currentListID = newListID
                }
            }
        case .section:
            WatchSectionPickerSheet(sections: list.sections ?? [], selectedID: row.sectionID, tint: tint) { secID in
                var updated = row
                updated.sectionID = secID
                save(updated, in: list.id)
            }
        case .tags:
            WatchTagsSheet(selected: row.tags ?? [], known: store.allTags, tint: tint) { tags in
                var updated = row
                updated.tags = tags
                save(updated, in: list.id)
            }
        case .subtasks:
            WatchSubtasksSheet(parentID: row.id, listID: list.id, subtasks: subtasks,
                               tint: tint, isReadOnly: isReadOnly) {
                showsError = true
            }
        case .priority:
            WatchPriorityPickerSheet(selected: row.priority ?? 0, tint: tint) { value in
                var updated = row
                updated.priority = value
                save(updated, in: list.id)
            }
        }
    }

    private func save(_ updated: WatchReminderRow, in ownerListID: String, targetListID: String? = nil) {
        WKInterfaceDevice.current().play(.click)
        Task {
            let accepted = await store.submit(WatchListRequest(
                action: .update,
                listID: ownerListID,
                targetListID: targetListID,
                row: updated
            ))
            if !accepted { showsError = true }
        }
    }

    private func scheduleSummary(_ row: WatchReminderRow) -> String {
        let hasDate = row.dateEnabled ?? (row.dueAt != nil)
        guard hasDate, let due = row.dueAt else {
            return (row.urgent ?? false) ? String(localized: "Urgent") : String(localized: "Off")
        }
        let hasTime = row.timeEnabled ?? false
        let dateText = due.formatted(date: .abbreviated, time: hasTime ? .shortened : .omitted)
        return (row.urgent ?? false) ? "\(dateText) · \(String(localized: "Urgent"))" : dateText
    }

    private func priorityTitle(_ priority: Int) -> String {
        switch priority {
        case 1: String(localized: "Low")
        case 2: String(localized: "Medium")
        case 3: String(localized: "High")
        default: String(localized: "None")
        }
    }
}

private struct WatchTextFieldSheet: View {
    let title: LocalizedStringKey
    let initial: String
    let allowEmpty: Bool
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(title: LocalizedStringKey, initial: String, allowEmpty: Bool, onSave: @escaping (String) -> Void) {
        self.title = title
        self.initial = initial
        self.allowEmpty = allowEmpty
        self.onSave = onSave
        _text = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    TextField(title, text: $text)
                    Button("Save") {
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard allowEmpty || !trimmed.isEmpty else { return }
                        onSave(trimmed)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!allowEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 8)
            }
            .watchWhiteTitle(title)
        }
    }
}

private struct WatchDateTimeSheet: View {
    let row: WatchReminderRow
    let tint: Color
    let onSave: (WatchReminderRow) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var dateEnabled: Bool
    @State private var timeEnabled: Bool
    @State private var dueAt: Date
    @State private var urgent: Bool

    init(row: WatchReminderRow, tint: Color, onSave: @escaping (WatchReminderRow) -> Void) {
        self.row = row
        self.tint = tint
        self.onSave = onSave
        let hasDate = row.dateEnabled ?? (row.dueAt != nil)
        _dateEnabled = State(initialValue: hasDate)
        _timeEnabled = State(initialValue: hasDate ? (row.timeEnabled ?? false) : false)
        _dueAt = State(initialValue: row.dueAt ?? Date())
        _urgent = State(initialValue: row.urgent ?? false)
    }

    var body: some View {
        NavigationStack {
            List {
                Toggle("Date", isOn: $dateEnabled)
                if dateEnabled {
                    HStack(spacing: 6) {
                        quickDateButton("Today", days: 0)
                        quickDateButton("Tomorrow", days: 1)
                        quickDateButton("Next Week", days: 7)
                    }
                    DatePicker("Date", selection: $dueAt, displayedComponents: .date)
                    Toggle("Time", isOn: $timeEnabled)
                    if timeEnabled {
                        DatePicker("Time", selection: $dueAt, displayedComponents: .hourAndMinute)
                    }
                }
                Toggle("Urgent", isOn: $urgent)
                Button("Save") {
                    var updated = row
                    updated.dateEnabled = dateEnabled
                    updated.timeEnabled = dateEnabled ? timeEnabled : false
                    updated.dueAt = dateEnabled ? dueAt : nil
                    updated.urgent = urgent
                    onSave(updated)
                    dismiss()
                }
                .tint(tint)
            }
            .watchWhiteTitle("Date & Time")
        }
    }

    private func quickDateButton(_ title: LocalizedStringKey, days: Int) -> some View {
        Button(title) {
            let cal = Calendar.current
            let timeComps = cal.dateComponents([.hour, .minute], from: dueAt)
            let targetDay = cal.date(byAdding: .day, value: days, to: cal.startOfDay(for: Date())) ?? Date()
            dueAt = cal.date(bySettingHour: timeComps.hour ?? 9, minute: timeComps.minute ?? 0, second: 0, of: targetDay) ?? targetDay
        }
        .font(.caption2)
        .buttonStyle(.bordered)
    }
}

private struct WatchListPickerSheet: View {
    let lists: [WatchReminderList]
    let selectedID: String
    let tint: Color
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(lists) { item in
                Button {
                    onSelect(item.id)
                    dismiss()
                } label: {
                    HStack {
                        Text(item.name)
                        Spacer()
                        if item.id == selectedID {
                            Image(systemName: "checkmark").foregroundStyle(tint)
                        }
                    }
                }
            }
            .watchWhiteTitle("List")
        }
    }
}

private struct WatchSectionPickerSheet: View {
    let sections: [WatchListSection]
    let selectedID: String?
    let tint: Color
    let onSelect: (String?) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Button {
                    onSelect(nil)
                    dismiss()
                } label: {
                    HStack {
                        Text("None")
                        Spacer()
                        if selectedID == nil { Image(systemName: "checkmark").foregroundStyle(tint) }
                    }
                }
                ForEach(sections) { section in
                    Button {
                        onSelect(section.id)
                        dismiss()
                    } label: {
                        HStack {
                            Text(section.title)
                            Spacer()
                            if selectedID == section.id { Image(systemName: "checkmark").foregroundStyle(tint) }
                        }
                    }
                }
            }
            .watchWhiteTitle("Section")
        }
    }
}

private struct WatchTagsSheet: View {
    let known: [String]
    let tint: Color
    let onSave: ([String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var tags: [String]
    @State private var newTag = ""

    init(selected: [String], known: [String], tint: Color, onSave: @escaping ([String]) -> Void) {
        self.known = known
        self.tint = tint
        self.onSave = onSave
        _tags = State(initialValue: selected)
    }

    private var allOptions: [String] {
        var seen = Set<String>()
        return (tags + known).filter { seen.insert($0).inserted }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("New Tag", text: $newTag)
                        Button("Add") {
                            let clean = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
                                .replacingOccurrences(of: "#", with: "")
                            guard !clean.isEmpty else { return }
                            if !tags.contains(clean) { tags.append(clean) }
                            newTag = ""
                        }
                        .disabled(newTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                if !allOptions.isEmpty {
                    Section {
                        ForEach(allOptions, id: \.self) { tag in
                            Button {
                                if let idx = tags.firstIndex(of: tag) { tags.remove(at: idx) }
                                else { tags.append(tag) }
                            } label: {
                                HStack {
                                    Text("#\(tag)")
                                    Spacer()
                                    if tags.contains(tag) { Image(systemName: "checkmark").foregroundStyle(tint) }
                                }
                            }
                        }
                    }
                }
                Button("Save") {
                    onSave(tags)
                    dismiss()
                }
                .tint(tint)
            }
            .watchWhiteTitle("Tags")
        }
    }
}

private struct WatchSubtasksSheet: View {
    let parentID: String
    let listID: String
    let subtasks: [WatchReminderRow]
    let tint: Color
    let isReadOnly: Bool
    let onError: () -> Void

    @EnvironmentObject private var store: WatchListStore
    @State private var newTitle = ""

    var body: some View {
        NavigationStack {
            List {
                if !isReadOnly {
                    Section {
                        TextField("New Subtask", text: $newTitle)
                        Button("Add") {
                            let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            newTitle = ""
                            WKInterfaceDevice.current().play(.click)
                            let row = WatchReminderRow(id: UUID().uuidString, parentID: parentID,
                                                       sourceListID: listID, title: trimmed, completed: false)
                            Task {
                                let ok = await store.submit(WatchListRequest(action: .addSubtask, listID: listID, row: row))
                                if !ok { onError() }
                            }
                        }
                        .tint(tint)
                        .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                Section {
                    if subtasks.isEmpty {
                        Text("No subtasks").foregroundStyle(.secondary)
                    } else {
                        ForEach(subtasks) { sub in
                            Button {
                                guard !isReadOnly else { return }
                                WKInterfaceDevice.current().play(.click)
                                Task {
                                    let ok = await store.submit(WatchListRequest(action: .toggle, listID: listID, row: sub))
                                    if !ok { onError() }
                                }
                            } label: {
                                HStack {
                                    Image(systemName: sub.completed ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(sub.completed ? tint : .secondary)
                                    Text(sub.title)
                                        .foregroundStyle(sub.completed ? .secondary : .primary)
                                        .lineLimit(2)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .watchWhiteTitle("Subtasks")
        }
    }
}

private struct WatchPriorityPickerSheet: View {
    let selected: Int
    let tint: Color
    let onSelect: (Int) -> Void

    @Environment(\.dismiss) private var dismiss

    private let options: [(Int, LocalizedStringKey)] = [
        (0, "None"), (1, "Low"), (2, "Medium"), (3, "High")
    ]

    var body: some View {
        NavigationStack {
            List(options, id: \.0) { value, title in
                Button {
                    onSelect(value)
                    dismiss()
                } label: {
                    HStack {
                        Text(title)
                        Spacer()
                        if selected == value { Image(systemName: "checkmark").foregroundStyle(tint) }
                    }
                }
            }
            .watchWhiteTitle("Priority")
        }
    }
}
