import SwiftUI

/// Single source of truth for lists and reminders. Persists to Documents/reminders.json
/// using the same JSON shape as the Android UserListStore payload ({"version":2,"lists":[...]}).
struct DeletedReminder: Codable, Identifiable {
    var reminder: Reminder
    var deletedAt: Date
    var originalListId: String?
    var id: String { reminder.id }
}

struct ListTemplate: Codable, Identifiable {
    var id: String = UUID().uuidString
    var snapshot: ReminderList
}

@MainActor
final class ReminderStore: ObservableObject {
    @Published private(set) var lists: [ReminderList] = []
    @Published private(set) var recentlyDeleted: [DeletedReminder] = []
    @Published private(set) var templates: [ListTemplate] = []

    private let fileURL: URL

    init(fileURL: URL? = nil) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.fileURL = fileURL ?? docs.appendingPathComponent("reminders.json")
        load()
    }

    // MARK: - Queries

    /// Lists that hold reminders (groups excluded).
    var reminderLists: [ReminderList] { lists.filter { !$0.isGroup && !$0.isSmartList } }

    func customSmartReminders(for list: ReminderList) -> [ReminderRef] {
        guard let filters = list.smartFilters else { return [] }
        return reminderLists.flatMap { source in
            source.reminders.filter { filters.matches($0, listId: source.id) }
                .map { ReminderRef(listId: source.id, reminder: $0) }
        }.sorted { ($0.reminder.effectiveDueAt ?? .distantFuture) < ($1.reminder.effectiveDueAt ?? .distantFuture) }
    }

    func saveSmartList(id: String?, name: String, filters: CustomSmartFilters) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let id, let index = lists.firstIndex(where: { $0.id == id && $0.isSmartList }) {
            lists[index].name = name
            lists[index].smartFilters = filters
        } else if id == nil {
            var list = ReminderList(name: name, colorArgb: 0xFF5856D6, icon: "line.3.horizontal.decrease.circle.fill")
            list.listType = "smart_list"
            list.smartFilters = filters
            lists.append(list)
        } else { return }
        persist()
    }

    func list(id: String) -> ReminderList? { lists.first { $0.id == id } }

    func reminder(id: String) -> ReminderRef? {
        for l in lists { if let r = l.reminders.first(where: { $0.id == id }) { return ReminderRef(listId: l.id, reminder: r) } }
        return nil
    }

    func count(for kind: SmartListKind) -> Int {
        reminderLists.reduce(0) { $0 + $1.reminders.filter { kind.matches($0) }.count }
    }

    /// Reminders matching a smart list, ordered by due date (undated last) then creation.
    func reminders(for kind: SmartListKind) -> [ReminderRef] {
        reminderLists.flatMap { l in l.reminders.filter { kind.matches($0) }.map { ReminderRef(listId: l.id, reminder: $0) } }
            .sorted { a, b in
                if kind == .completed { return (a.reminder.completedAt ?? .distantPast) > (b.reminder.completedAt ?? .distantPast) }
                let da = a.reminder.effectiveDueAt ?? .distantFuture, db = b.reminder.effectiveDueAt ?? .distantFuture
                return da != db ? da < db : a.reminder.createdAt < b.reminder.createdAt
            }
    }

    func search(_ text: String) -> [ReminderRef] {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return reminderLists.flatMap { l in
            l.reminders.filter {
                $0.title.localizedCaseInsensitiveContains(q) || $0.notes.localizedCaseInsensitiveContains(q)
                    || $0.tags.contains { $0.localizedCaseInsensitiveContains(q) }
            }.map { ReminderRef(listId: l.id, reminder: $0) }
        }
    }

    var allTags: [String] {
        Array(Set(reminderLists.flatMap { $0.reminders.flatMap(\.tags) })).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    // MARK: - Lists

    @discardableResult
    func addList(name: String, colorArgb: UInt32, icon: String, listType: String = "standard") -> ReminderList {
        var l = ReminderList(name: name, colorArgb: colorArgb, icon: icon)
        l.listType = listType == "grocery" ? "grocery" : "standard"
        lists.append(l)
        persist()
        return l
    }

    func addGroup(name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var group = ReminderList(name: name, icon: "folder.fill")
        group.isGroup = true
        lists.append(group)
        persist()
    }

    func saveTemplate(from listId: String, name: String) {
        guard var list = list(id: listId), !list.isGroup, !list.isSmartList else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        list.name = name
        list.parentGroupId = nil
        templates.append(ListTemplate(snapshot: list))
        persist()
    }

    func deleteTemplate(_ id: String) {
        templates.removeAll { $0.id == id }
        persist()
    }

    @discardableResult
    func createList(from templateId: String, name: String) -> ReminderList? {
        guard let template = templates.first(where: { $0.id == templateId }) else { return nil }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        var list = template.snapshot
        list.id = UUID().uuidString
        list.name = name
        list.parentGroupId = nil
        list.templateId = template.id
        list.showCompleted = false
        var sectionIds: [String: String] = [:]
        for index in list.sections.indices {
            let oldId = list.sections[index].id
            let newId = UUID().uuidString
            sectionIds[oldId] = newId
            list.sections[index].id = newId
            list.sections[index].collapsed = false
        }
        for index in list.reminders.indices {
            var reminder = list.reminders[index]
            reminder.id = UUID().uuidString
            reminder.createdAt = Date()
            reminder.completed = false
            reminder.completedAt = nil
            reminder.countdownId = nil
            reminder.sectionId = reminder.sectionId.flatMap { sectionIds[$0] }
            for subtaskIndex in reminder.subtasks.indices {
                reminder.subtasks[subtaskIndex].id = UUID().uuidString
                reminder.subtasks[subtaskIndex].completed = false
            }
            list.reminders[index] = reminder
        }
        lists.append(list)
        persist()
        list.reminders.forEach { NotificationScheduler.shared.schedule($0) }
        return list
    }

    func moveList(_ id: String, toGroup groupId: String?) {
        guard let index = lists.firstIndex(where: { $0.id == id && !$0.isGroup }) else { return }
        if let groupId, !lists.contains(where: { $0.id == groupId && $0.isGroup }) { return }
        lists[index].parentGroupId = groupId
        persist()
    }

    func deleteGroup(_ id: String) {
        guard lists.contains(where: { $0.id == id && $0.isGroup }) else { return }
        for index in lists.indices where lists[index].parentGroupId == id {
            lists[index].parentGroupId = nil
        }
        lists.removeAll { $0.id == id }
        persist()
    }

    func updateList(_ list: ReminderList) {
        guard let i = lists.firstIndex(where: { $0.id == list.id }) else { return }
        lists[i] = list
        persist()
    }

    func deleteList(id: String) {
        guard let list = list(id: id), !list.isGroup else { return }
        let ids = Set(list.reminders.map(\.id))
        recentlyDeleted.removeAll { ids.contains($0.id) }
        recentlyDeleted.append(contentsOf: list.reminders.map {
            DeletedReminder(reminder: $0, deletedAt: Date(), originalListId: id)
        })
        lists.removeAll { $0.id == id }
        persist()
        NotificationScheduler.shared.cancel(Array(ids))
    }

    func moveLists(from source: IndexSet, to destination: Int) {
        lists.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    func addSection(_ title: String, to listId: String) {
        mutateList(listId) { $0.sections.append(ListSection(title: title)) }
    }

    func renameSection(_ sectionId: String, to title: String, in listId: String) {
        mutateList(listId) { l in
            if let i = l.sections.firstIndex(where: { $0.id == sectionId }) { l.sections[i].title = title }
        }
    }

    /// Deletes a section; its reminders move to "Others" (sectionId = nil).
    func deleteSection(_ sectionId: String, in listId: String) {
        mutateList(listId) { l in
            l.sections.removeAll { $0.id == sectionId }
            for i in l.reminders.indices where l.reminders[i].sectionId == sectionId { l.reminders[i].sectionId = nil }
        }
    }

    // MARK: - Reminders

    func addReminder(_ reminder: Reminder, to listId: String) {
        guard let target = list(id: listId), !target.isGroup, !target.isSmartList else { return }
        var saved = reminder
        mutateList(listId) { list in
            saved = preparedGroceryReminder(saved, replacing: nil, in: &list)
            list.reminders.append(saved)
        }
        NotificationScheduler.shared.schedule(saved)
    }

    /// Replaces a reminder; if `listId` differs from its current list it is moved.
    func updateReminder(_ reminder: Reminder, in listId: String) {
        guard let targetIndex = lists.firstIndex(where: { $0.id == listId && !$0.isGroup && !$0.isSmartList }) else { return }
        let currentListId = self.reminder(id: reminder.id)?.listId
        if let currentListId, currentListId != listId {
            guard let sourceIndex = lists.firstIndex(where: { $0.id == currentListId }) else { return }
            var moved = reminder
            if !lists[targetIndex].sections.contains(where: { $0.id == moved.sectionId }) { moved.sectionId = nil }
            moved = preparedGroceryReminder(moved, replacing: nil, in: &lists[targetIndex])
            lists[sourceIndex].reminders.removeAll { $0.id == reminder.id }
            lists[targetIndex].reminders.append(moved)
            persist()
        } else {
            mutateList(listId) { l in
                if let i = l.reminders.firstIndex(where: { $0.id == reminder.id }) {
                    l.reminders[i] = preparedGroceryReminder(reminder, replacing: l.reminders[i], in: &l)
                } else {
                    l.reminders.append(preparedGroceryReminder(reminder, replacing: nil, in: &l))
                }
            }
        }
        NotificationScheduler.shared.schedule(reminder)
    }

    /// Adds or selects a grocery section before persisting an item.  A section
    /// selected manually is respected, whereas a fresh item and a renamed
    /// auto-categorized item follow the same classification path as Android.
    private func preparedGroceryReminder(_ reminder: Reminder, replacing old: Reminder?, in list: inout ReminderList) -> Reminder {
        guard list.listType == "grocery" else { return reminder }
        var result = reminder
        let sectionChanged = old.map { $0.sectionId != result.sectionId } ?? false
        if sectionChanged { result.isManualCategory = true; return result }
        guard old == nil || (old?.title != result.title && old?.isManualCategory == false) else { return result }
        if result.sectionId != nil && old == nil { result.isManualCategory = true; return result }
        let category = GroceryCategorizer.category(for: result.title)
        let section: ListSection
        if let existing = list.sections.first(where: { GroceryCategory.from(sectionTitle: $0.title) == category }) {
            section = existing
        } else {
            let created = ListSection(title: category.title)
            list.sections.append(created)
            section = created
        }
        result.sectionId = section.id
        result.isManualCategory = false
        return result
    }

    /// Toggles completion. A repeating dated reminder rolls forward to its next occurrence
    /// instead of completing (same as Android completeReminder()).
    func toggleCompleted(_ reminderId: String) {
        guard let ref = reminder(id: reminderId) else { return }
        var r = ref.reminder
        if r.completed {
            r.completed = false
            r.completedAt = nil
        } else if let rule = r.repeatRule, rule.isActive, r.dateEnabled, let due = r.dueAt,
                  let next = RepeatEngine.nextOccurrence(for: r, from: due) {
            r.dueAt = next
            r.completed = false
            r.completedAt = nil
        } else {
            r.completed = true
            r.completedAt = Date()
        }
        updateReminder(r, in: ref.listId)
    }

    func toggleFlag(_ reminderId: String) {
        guard let ref = reminder(id: reminderId) else { return }
        var r = ref.reminder
        r.flagged.toggle()
        updateReminder(r, in: ref.listId)
    }

    func deleteReminder(_ reminderId: String) {
        guard let ref = reminder(id: reminderId),
              let index = lists.firstIndex(where: { $0.id == ref.listId }) else { return }
        recentlyDeleted.removeAll { $0.id == reminderId }
        recentlyDeleted.append(DeletedReminder(reminder: ref.reminder, deletedAt: Date(), originalListId: ref.listId))
        lists[index].reminders.removeAll { $0.id == reminderId }
        persist()
        NotificationScheduler.shared.cancel([reminderId])
    }

    func deleteCompleted(in listId: String) {
        guard let index = lists.firstIndex(where: { $0.id == listId }) else { return }
        let removed = lists[index].reminders.filter(\.completed)
        let ids = Set(removed.map(\.id))
        recentlyDeleted.removeAll { ids.contains($0.id) }
        recentlyDeleted.append(contentsOf: removed.map {
            DeletedReminder(reminder: $0, deletedAt: Date(), originalListId: listId)
        })
        lists[index].reminders.removeAll(where: \.completed)
        persist()
        NotificationScheduler.shared.cancel(Array(ids))
    }

    func restoreDeleted(_ id: String) {
        guard let deleted = recentlyDeleted.first(where: { $0.id == id }),
              reminder(id: id) == nil else { return }
        var destination = deleted.originalListId.flatMap { original in
            lists.firstIndex(where: { $0.id == original && !$0.isGroup && !$0.isSmartList })
        }
        if destination == nil {
            destination = lists.firstIndex(where: { $0.id == "reminders" && !$0.isGroup && !$0.isSmartList })
                ?? lists.firstIndex(where: { !$0.isGroup && !$0.isSmartList })
        }
        if destination == nil {
            lists.append(ReminderList(name: String(localized: "Reminders")))
            destination = lists.indices.last
        }
        guard let destination else { return }
        var restored = deleted.reminder
        if !lists[destination].sections.contains(where: { $0.id == restored.sectionId }) {
            restored.sectionId = nil
        }
        lists[destination].reminders.append(restored)
        recentlyDeleted.removeAll { $0.id == id }
        persist()
        NotificationScheduler.shared.schedule(restored)
    }

    func permanentlyDelete(_ id: String) {
        recentlyDeleted.removeAll { $0.id == id }
        persist()
    }

    func clearRecentlyDeleted() {
        recentlyDeleted.removeAll()
        persist()
    }

    /// Manual reorder inside one list. `orderedIds` is the new full order of the visible ids;
    /// reminders not in it keep their relative position at the end.
    func reorderReminders(in listId: String, orderedIds: [String]) {
        mutateList(listId) { l in
            let byId = Dictionary(uniqueKeysWithValues: l.reminders.map { ($0.id, $0) })
            let ordered = orderedIds.compactMap { byId[$0] }
            let rest = l.reminders.filter { !orderedIds.contains($0.id) }
            l.reminders = ordered + rest
            l.sort = .manual
        }
    }

    func moveReminder(_ reminderId: String, toSection sectionId: String?, in listId: String) {
        mutateList(listId) { l in
            if let i = l.reminders.firstIndex(where: { $0.id == reminderId }) { l.reminders[i].sectionId = sectionId }
        }
    }

    // MARK: - Persistence

    private func mutateList(_ id: String, _ body: (inout ReminderList) -> Void) {
        guard let i = lists.firstIndex(where: { $0.id == id }) else { return }
        body(&lists[i])
        persist()
    }

    private struct Payload: Codable {
        var version: Int = 2
        var lists: [ReminderList]
        var recentlyDeleted: [DeletedReminder]? = nil
        var templates: [ListTemplate]? = nil
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        if let data = try? Data(contentsOf: fileURL), let payload = try? decoder.decode(Payload.self, from: data) {
            lists = payload.lists
            let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
            recentlyDeleted = (payload.recentlyDeleted ?? []).filter { $0.deletedAt > cutoff }
            templates = payload.templates ?? []
        } else {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                // Keep an unreadable payload instead of overwriting the only copy.
                let backup = fileURL.deletingPathExtension().appendingPathExtension("corrupt.json")
                if !FileManager.default.fileExists(atPath: backup.path) { try? FileManager.default.copyItem(at: fileURL, to: backup) }
            }
            lists = [ReminderList(id: "reminders", name: String(localized: "Reminders"), colorArgb: ListPalette.defaultArgb, icon: "list.bullet")]
            persist()
        }
    }

    private func persist() {
        // Keep writes ordered so an older snapshot cannot overwrite a newer edit.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        guard let data = try? encoder.encode(Payload(lists: lists, recentlyDeleted: recentlyDeleted, templates: templates)) else { return }
        do { try data.write(to: fileURL, options: .atomic) }
        catch { print("Could not save reminders: \(error)") }
    }
}
