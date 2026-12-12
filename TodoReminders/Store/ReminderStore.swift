import SwiftUI

/// Single source of truth for lists and reminders. Persists to Documents/reminders.json
/// using the same JSON shape as the Android UserListStore payload ({"version":2,"lists":[...]}).
struct DeletedReminder: Codable, Identifiable, Equatable {
    var reminder: Reminder
    var deletedAt: Date
    var originalListId: String?
    var id: String { reminder.id }
}

/// Persistent idempotency record used by conservative file-import merge.
struct ImportMergeMapEntry: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var sourceId: String
    var kind: String
    var sourceEntityId: String
    var digest: String
    var localId: String
    var localDigest: String
    var createdAt: Date

    init(id: String = UUID().uuidString, sourceId: String, kind: String, sourceEntityId: String, digest: String, localId: String, localDigest: String, createdAt: Date = Date()) {
        self.id = id; self.sourceId = sourceId; self.kind = kind; self.sourceEntityId = sourceEntityId
        self.digest = digest; self.localId = localId; self.localDigest = localDigest; self.createdAt = createdAt
    }
}

struct ListTemplate: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var snapshot: ReminderList
}

/// Per-list manual grocery placement, matching Android's `GroceryPreference` backup data.
struct GroceryPreference: Codable, Hashable, Equatable {
    var listId: String
    var normalizedItem: String
    var categoryId: String
}

/// Complete transactional reminder-domain snapshot used by backup, import and cloud sync.
struct TodoDataSnapshot: Codable, Equatable {
    var lists: [ReminderList]
    var recentlyDeleted: [DeletedReminder]
    var templates: [ListTemplate]
    var groceryPreferences: [GroceryPreference]
    var pinnedListIds: [String]
    var smartListPreferences: [SmartListPreference]
    var tagCatalog: [String]
    var todaySectionOrder: [String]
    var mergeMap: [ImportMergeMapEntry]
}

/// Kept in payload order so manual Recently Deleted ordering survives relaunch.
struct RecentlyDeletedOrder: Codable, Equatable {
    var ids: [String]
}

@MainActor
final class ReminderStore: ObservableObject {
    @Published private(set) var lists: [ReminderList] = []
    @Published private(set) var recentlyDeleted: [DeletedReminder] = []
    @Published private(set) var templates: [ListTemplate] = []
    @Published private(set) var pinnedListIds: [String] = []
    @Published private(set) var smartListPreferences: [SmartListPreference] = []
    @Published private(set) var tagCatalog: [String] = []
    @Published private(set) var todaySectionOrder: [String] = []
    @Published private(set) var mergeMap: [ImportMergeMapEntry] = []
    @Published private(set) var revision: UInt64 = 0
    private var groceryPreferences: [GroceryPreference] = []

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

    /// Creates or updates a smart list. Colour and icon are optional so callers that only edit
    /// filters keep what the list already has.
    @discardableResult
    func saveSmartList(id: String?, name: String, filters: CustomSmartFilters,
                       colorArgb: UInt32? = nil, icon: String? = nil) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let resultId: String
        if let id, let index = lists.firstIndex(where: { $0.id == id && $0.isSmartList }) {
            lists[index].name = name
            lists[index].smartFilters = filters
            if let colorArgb { lists[index].colorArgb = colorArgb }
            if let icon { lists[index].icon = icon }
            resultId = id
        } else if id == nil {
            var list = ReminderList(name: name, colorArgb: colorArgb ?? ListEditorView.smartColor,
                                    icon: icon ?? "line.3.horizontal.decrease.circle.fill")
            list.listType = "smart_list"
            list.smartFilters = filters
            lists.append(list)
            resultId = list.id
        } else { return nil }
        persist()
        return resultId
    }

    func updateSmartFilters(_ filters: CustomSmartFilters, for listId: String) {
        guard let index = lists.firstIndex(where: { $0.id == listId && $0.isSmartList }) else { return }
        lists[index].smartFilters = filters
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
                    || $0.url.localizedCaseInsensitiveContains(q)
                    || $0.webLinks.contains { $0.url.localizedCaseInsensitiveContains(q) || $0.title.localizedCaseInsensitiveContains(q) }
                    || $0.tags.contains { $0.localizedCaseInsensitiveContains(q) }
            }.map { ReminderRef(listId: l.id, reminder: $0) }
        }
    }

    var allTags: [String] {
        var seen: Set<String> = []
        return (tagCatalog + reminderLists.flatMap { $0.reminders.flatMap(\.tags) }).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }.filter { tag in
            guard !tag.isEmpty else { return false }
            return seen.insert(tag.lowercased()).inserted
        }
    }

    func reminders(tag: String) -> [ReminderRef] {
        reminderLists.flatMap { list in
            list.reminders.filter { $0.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame } }
                .map { ReminderRef(listId: list.id, reminder: $0) }
        }
    }

    var orderedSmartLists: [SmartListKind] {
        let preferred = smartListPreferences.compactMap { SmartListKind(rawValue: $0.id) }
        let order = preferred + SmartListKind.defaultOrder.filter { kind in !preferred.contains(kind) }
        return order
    }

    func isSmartListVisible(_ kind: SmartListKind) -> Bool {
        smartListPreferences.first { $0.id == kind.rawValue }?.isVisible ?? true
    }

    func setSmartListVisible(_ kind: SmartListKind, visible: Bool) {
        if let i = smartListPreferences.firstIndex(where: { $0.id == kind.rawValue }) {
            smartListPreferences[i].isVisible = visible
        } else {
            smartListPreferences.append(SmartListPreference(id: kind.rawValue, isVisible: visible))
        }
        persist()
    }

    func reorderSmartLists(_ ids: [String]) {
        var result: [SmartListPreference] = []
        for id in ids {
            result.append(smartListPreferences.first { $0.id == id } ?? SmartListPreference(id: id, isVisible: true))
        }
        for id in SmartListKind.defaultOrder.map(\.rawValue) where !ids.contains(id) { result.append(pref(for: id)) }
        for pref in smartListPreferences where !result.contains(where: { $0.id == pref.id }) { result.append(pref) }
        smartListPreferences = result
        persist()
    }

    private func pref(for id: String) -> SmartListPreference {
        smartListPreferences.first { $0.id == id } ?? SmartListPreference(id: id, isVisible: true)
    }

    func togglePinned(_ listId: String) {
        guard list(id: listId)?.isGroup == false else { return }
        if pinnedListIds.contains(listId) { unpinHomeList(listId) }
        else { pinHomeList(listId) }
    }

    /// The home edit screen orders built-in cards and pinned lists together, as Android does.
    var orderedHomeCardIds: [String] {
        let available = SmartListKind.defaultOrder.map(\.rawValue) + pinnedListIds.map { "pinned:" + $0 }
        var seen = Set<String>()
        return (smartListPreferences.map(\.id) + available).filter { available.contains($0) && seen.insert($0).inserted }
    }

    func moveHomeCard(_ id: String, before target: String?) {
        var ids = orderedHomeCardIds
        guard ids.contains(id), target != id else { return }
        ids.removeAll { $0 == id }
        let index = target.flatMap { ids.firstIndex(of: $0) } ?? ids.count
        ids.insert(id, at: index)
        reorderSmartLists(ids)
    }

    func pinHomeList(_ id: String, before target: String? = nil) {
        guard list(id: id)?.isGroup == false else { return }
        if !pinnedListIds.contains(id) { pinnedListIds.append(id) }
        moveHomeCard("pinned:" + id, before: target)
    }

    func unpinHomeList(_ id: String) {
        pinnedListIds.removeAll { $0 == id }
        smartListPreferences.removeAll { $0.id == "pinned:" + id }
        persist()
    }

    func moveHomeList(_ id: String, before targetId: String?, into groupId: String?) {
        guard let source = lists.firstIndex(where: { $0.id == id }), id != targetId else { return }
        if let groupId, !lists.contains(where: { $0.id == groupId && $0.isGroup }) { return }
        if lists[source].isGroup && groupId != nil { return }
        var item = lists.remove(at: source)
        if !item.isGroup { item.parentGroupId = groupId }
        let destination = targetId.flatMap { target in lists.firstIndex(where: { $0.id == target }) } ?? lists.count
        lists.insert(item, at: destination)
        pinnedListIds.removeAll { $0 == id }
        smartListPreferences.removeAll { $0.id == "pinned:" + id }
        persist()
    }

    /// Renames one tag everywhere, including nested subtasks, templates, trash and smart filters.
    func renameTag(_ oldName: String, to newName: String) {
        let old = oldName.trimmingCharacters(in: .whitespacesAndNewlines)
        let new = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !old.isEmpty else { return }
        guard !new.isEmpty else { deleteTag(old); return }
        lists = lists.map { mutateTags(in: $0, from: old, to: new) }
        templates = templates.map { template in
            var copy = template
            copy.snapshot = mutateTags(in: copy.snapshot, from: old, to: new)
            return copy
        }
        recentlyDeleted = recentlyDeleted.map { item in
            var copy = item
            copy.reminder = renameReminderTags(copy.reminder, from: old, to: new)
            return copy
        }
        tagCatalog = tagCatalog.map { $0.caseInsensitiveCompare(old) == .orderedSame ? new : $0 }
        refreshTagCatalog()
        persist()
    }

    /// Deletes a tag from the catalog and every saved entity.
    func deleteTag(_ name: String) {
        let target = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        lists = lists.map { mutateTags(in: $0, from: target, to: nil) }
        templates = templates.map { template in
            var copy = template
            copy.snapshot = mutateTags(in: copy.snapshot, from: target, to: nil)
            return copy
        }
        recentlyDeleted = recentlyDeleted.map { item in
            var copy = item
            copy.reminder = renameReminderTags(copy.reminder, from: target, to: nil)
            return copy
        }
        tagCatalog.removeAll { $0.caseInsensitiveCompare(target) == .orderedSame }
        refreshTagCatalog()
        persist()
    }

    private func mutateTags(in list: ReminderList, from old: String, to new: String?) -> ReminderList {
        var result = list
        result.reminders = result.reminders.map { renameReminderTags($0, from: old, to: new) }
        if var filters = result.smartFilters {
            filters.includedTags = (filters.includedTags ?? []).compactMap { tag in
                guard tag.caseInsensitiveCompare(old) != .orderedSame else { return new }
                return tag
            }
            filters.excludedTags = (filters.excludedTags ?? []).compactMap { tag in
                guard tag.caseInsensitiveCompare(old) != .orderedSame else { return new }
                return tag
            }
            result.smartFilters = filters
        }
        return result
    }

    private func renameReminderTags(_ reminder: Reminder, from old: String, to new: String?) -> Reminder {
        var result = reminder
        result.tags = result.tags.compactMap { tag in
            guard tag.caseInsensitiveCompare(old) == .orderedSame else { return tag }
            return new
        }
        result.subtasks = result.subtasks.map { subtask in
            var copy = subtask
            if var detail = copy.details { copy.details = renameReminderTags(detail, from: old, to: new) }
            return copy
        }
        return result
    }

    private func refreshTagCatalog() {
        let values = tagCatalog + lists.flatMap { $0.reminders.flatMap(\.tags) }
        var seen = Set<String>()
        tagCatalog = values.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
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

    @discardableResult
    func createHomeGroup(name: String, listIds: [String]) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let members = Set(listIds)
        guard !name.isEmpty, !members.isEmpty else { return nil }
        var group = ReminderList(name: name, icon: "folder.fill")
        group.isGroup = true
        let insertion = lists.firstIndex { members.contains($0.id) } ?? lists.count
        for index in lists.indices where members.contains(lists[index].id) && !lists[index].isGroup {
            lists[index].parentGroupId = group.id
        }
        lists.insert(group, at: insertion)
        pinnedListIds.removeAll { members.contains($0) }
        smartListPreferences.removeAll { $0.id.hasPrefix("pinned:") && members.contains(String($0.id.dropFirst(7))) }
        persist()
        return group.id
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

    func moveTemplates(from source: IndexSet, to destination: Int) {
        templates.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    func updateTemplate(_ template: ListTemplate) {
        guard let index = templates.firstIndex(where: { $0.id == template.id }) else { return }
        templates[index] = template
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

    /// Reparenting can change which reminder owns a subtask's notification.
    func updateDraggedReminderList(_ updated: ReminderList, replacing current: ReminderList) {
        let oldChildren = Dictionary(current.reminders.map { ($0.id, Set($0.subtasks.map(\.id))) }, uniquingKeysWith: { first, _ in first })
        var reconciled = updated
        if current.isGrocery {
            let previousReminders = Dictionary(current.reminders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for index in reconciled.reminders.indices {
                let reminder = reconciled.reminders[index]
                guard let previous = previousReminders[reminder.id], previous.sectionId != reminder.sectionId else { continue }
                recordManualSectionMove(
                    listId: reconciled.id,
                    title: reminder.title,
                    sectionId: reminder.sectionId,
                    in: reconciled,
                )
                reconciled.reminders[index].isManualCategory = true
            }
        }
        let newChildren = Dictionary(reconciled.reminders.map { ($0.id, Set($0.subtasks.map(\.id))) }, uniquingKeysWith: { first, _ in first })
        let affected = Set(oldChildren.keys).union(newChildren.keys).filter { oldChildren[$0] != newChildren[$0] }
        updateList(reconciled)
        guard !affected.isEmpty else { return }
        NotificationScheduler.shared.cancel(Array(affected))
        for reminder in reconciled.reminders where affected.contains(reminder.id) {
            NotificationScheduler.shared.schedule(reminder)
        }
    }

    func deleteList(id: String) {
        guard let list = list(id: id), !list.isGroup else { return }
        let ids = Set(list.reminders.map(\.id))
        recentlyDeleted.removeAll { ids.contains($0.id) }
        recentlyDeleted.insert(contentsOf: list.reminders.map {
            DeletedReminder(reminder: $0, deletedAt: Date(), originalListId: id)
        }, at: 0)
        lists.removeAll { $0.id == id }
        pinnedListIds.removeAll { $0 == id }
        smartListPreferences.removeAll { $0.id == "pinned:" + id }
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
            saved = preparedGroceryReminder(saved, replacing: nil, listId: listId, in: &list)
            list.reminders.append(saved)
        }
        NotificationScheduler.shared.schedule(saved)
    }

    /// Replaces a reminder; if `listId` differs from its current list it is moved.
    func updateReminder(_ reminder: Reminder, in listId: String) {
        guard let targetIndex = lists.firstIndex(where: { $0.id == listId && !$0.isGroup && !$0.isSmartList }) else { return }
        var saved = reminder
        let currentListId = self.reminder(id: reminder.id)?.listId
        if let currentListId, currentListId != listId {
            guard let sourceIndex = lists.firstIndex(where: { $0.id == currentListId }) else { return }
            var moved = reminder
            if !lists[targetIndex].sections.contains(where: { $0.id == moved.sectionId }) { moved.sectionId = nil }
            moved = preparedGroceryReminder(moved, replacing: nil, listId: listId, in: &lists[targetIndex])
            lists[sourceIndex].reminders.removeAll { $0.id == reminder.id }
            lists[targetIndex].reminders.append(moved)
            saved = moved
            persist()
        } else {
            mutateList(listId) { l in
                if let i = l.reminders.firstIndex(where: { $0.id == reminder.id }) {
                    let old = l.reminders[i]
                    saved = preparedGroceryReminder(reminder, replacing: old, listId: listId, in: &l)
                    l.reminders[i] = saved
                } else {
                    saved = preparedGroceryReminder(reminder, replacing: nil, listId: listId, in: &l)
                    l.reminders.append(saved)
                }
            }
        }
        NotificationScheduler.shared.schedule(saved)
    }

    /// Adds or selects a grocery section before persisting an item.  A section
    /// selected manually is respected, whereas a fresh item and a renamed
    /// auto-categorized item follow the same classification path as Android.
    private func preparedGroceryReminder(_ reminder: Reminder, replacing old: Reminder?, listId: String, in list: inout ReminderList) -> Reminder {
        guard list.listType == "grocery" else { return reminder }
        var result = reminder
        let sectionChanged = old.map { $0.sectionId != result.sectionId } ?? false
        if sectionChanged {
            recordManualSectionMove(listId: listId, title: result.title, sectionId: result.sectionId, in: list)
            result.isManualCategory = true
            return result
        }
        guard old == nil || (old?.title != result.title && old?.isManualCategory == false) else { return result }
        if result.sectionId != nil && old == nil { result.isManualCategory = true; return result }
        let category = GroceryCategorizer.category(
            for: result.title,
            preferredCategory: groceryPreference(listId: listId, title: result.title)
        )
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

    private func groceryPreference(listId: String, title: String) -> GroceryCategory? {
        let normalized = GroceryCategorizer.normalizeForLookup(title)
        guard !normalized.isEmpty else { return nil }
        return groceryPreferences.last(where: { $0.listId == listId && $0.normalizedItem == normalized })
            .map { GroceryCategory.from(id: $0.categoryId) }
    }

    private func recordManualSectionMove(listId: String, title: String, sectionId: String?, in list: ReminderList) {
        let normalized = GroceryCategorizer.normalizeForLookup(title)
        guard !normalized.isEmpty else { return }
        let category = GroceryCategory.from(sectionTitle: list.sections.first(where: { $0.id == sectionId })?.title) ?? .other
        groceryPreferences.removeAll { $0.listId == listId && $0.normalizedItem == normalized }
        groceryPreferences.append(GroceryPreference(listId: listId, normalizedItem: normalized, categoryId: category.rawValue))
    }

    func toggleFlag(_ reminderId: String) {
        guard let ref = reminder(id: reminderId) else { return }
        var r = ref.reminder
        r.flagged.toggle()
        updateReminder(r, in: ref.listId)
    }

    /// Completes either a top-level reminder or an independently notified subtask.
    func toggleCompleted(_ reminderId: String) {
        if let parent = reminder(id: reminderId) {
            // Read-only Apple lists: completion belongs to Apple Reminders.
            if list(id: parent.listId)?.isAppleReadOnly == true { return }
            var r = parent.reminder
            if r.completed {
                r.completed = false
                r.completedAt = nil
            } else if list(id: parent.listId)?.isExternal != true,
                      let rule = r.repeatRule, rule.isActive, r.dateEnabled, let due = r.dueAt,
                      let next = RepeatEngine.nextOccurrence(for: r, from: due, now: max(Date(), due)) {
                // Apple-mirrored reminders are completed as-is: Apple Reminders moves a repeating
                // reminder to its next date itself, so advancing it here too would skip a date.
                r.dueAt = next
                r.completed = false
                r.completedAt = nil
            } else {
                r.completed = true
                r.completedAt = Date()
            }
            updateReminder(r, in: parent.listId)
            return
        }
        for list in lists where !list.isGroup && !list.isSmartList {
            for parentIndex in list.reminders.indices where list.reminders[parentIndex].subtasks.contains(where: { $0.id == reminderId }) {
                var parent = list.reminders[parentIndex]
                if let index = parent.subtasks.firstIndex(where: { $0.id == reminderId }) {
                    parent.subtasks[index].completed.toggle()
                    updateReminder(parent, in: list.id)
                }
                return
            }
        }
    }

    /// Android indentReminderIntoParent (swipe right on a row): the reminder becomes the last
    /// subtask of the reminder above it, keeping its details. Reminders with subtasks stay put.
    func indentReminder(_ childId: String, into parentId: String) {
        guard childId != parentId,
              let child = reminder(id: childId), let parent = reminder(id: parentId),
              child.listId == parent.listId, child.reminder.subtasks.isEmpty,
              let index = lists.firstIndex(where: { $0.id == child.listId }),
              // Apple Reminders has no subtasks: indenting would remove the reminder from Apple.
              !lists[index].isExternal else { return }
        var details = child.reminder
        details.subtasks = []
        let sub = ReminderSubtask(id: child.reminder.id, title: child.reminder.title,
                                  completed: child.reminder.completed, details: details)
        lists[index].reminders.removeAll { $0.id == childId }
        if let parentIndex = lists[index].reminders.firstIndex(where: { $0.id == parentId }) {
            lists[index].reminders[parentIndex].subtasks.append(sub)
        }
        persist()
        NotificationScheduler.shared.cancel([childId])
    }

    func deleteReminder(_ reminderId: String) {
        guard let ref = reminder(id: reminderId),
              let index = lists.firstIndex(where: { $0.id == ref.listId }),
              !lists[index].isAppleReadOnly || ref.reminder.externalRemoved else { return }
        recentlyDeleted.removeAll { $0.id == reminderId }
        recentlyDeleted.insert(DeletedReminder(reminder: ref.reminder, deletedAt: Date(), originalListId: ref.listId), at: 0)
        lists[index].reminders.removeAll { $0.id == reminderId }
        persist()
        NotificationScheduler.shared.cancel([reminderId])
    }

    func subtask(id subtaskId: String, inParent parentId: String) -> (listId: String, parent: Reminder, subtask: ReminderSubtask)? {
        guard let ref = reminder(id: parentId),
              let sub = ref.reminder.subtasks.first(where: { $0.id == subtaskId }) else { return nil }
        return (ref.listId, ref.reminder, sub)
    }

    func updateSubtaskReminder(_ updated: Reminder, parentId: String, in listId: String) {
        guard let ref = reminder(id: parentId),
              let idx = ref.reminder.subtasks.firstIndex(where: { $0.id == updated.id }) else { return }
        var parent = ref.reminder
        var clean = updated
        clean.subtasks = []
        clean.sectionId = nil
        parent.subtasks[idx] = ReminderSubtask(
            id: clean.id,
            title: clean.title,
            completed: clean.completed,
            details: clean
        )
        updateReminder(parent, in: ref.listId)
    }

    func toggleSubtaskFlag(_ subtaskId: String, parentId: String) {
        guard let found = subtask(id: subtaskId, inParent: parentId) else { return }
        var detail = found.subtask.details ?? Reminder(title: found.subtask.title)
        detail.id = found.subtask.id
        detail.title = found.subtask.title
        detail.completed = found.subtask.completed
        detail.flagged.toggle()
        updateSubtaskReminder(detail, parentId: parentId, in: found.listId)
    }

    /// Android outdentSubtaskToReminder (swipe right on a subtask): promotes the subtask to a
    /// top-level reminder right after its parent, adopting any subtasks below it.
    func outdentSubtask(_ subtaskId: String, from parentId: String) {
        guard let found = subtask(id: subtaskId, inParent: parentId),
              let listIndex = lists.firstIndex(where: { $0.id == found.listId }),
              let parentIndex = lists[listIndex].reminders.firstIndex(where: { $0.id == parentId }),
              let subIndex = lists[listIndex].reminders[parentIndex].subtasks.firstIndex(where: { $0.id == subtaskId }) else { return }
        let parent = lists[listIndex].reminders[parentIndex]
        let above = Array(parent.subtasks.prefix(subIndex))
        let below = Array(parent.subtasks.dropFirst(subIndex + 1))
        let sub = parent.subtasks[subIndex]
        var restored = sub.details ?? Reminder(title: sub.title)
        restored.id = sub.id
        restored.title = sub.title
        restored.completed = sub.completed
        restored.sectionId = parent.sectionId
        restored.subtasks = below
        lists[listIndex].reminders[parentIndex].subtasks = above
        if !lists[listIndex].reminders.contains(where: { $0.id == restored.id }) {
            lists[listIndex].reminders.insert(restored, at: parentIndex + 1)
        }
        persist()
        NotificationScheduler.shared.schedule(lists[listIndex].reminders[parentIndex])
        NotificationScheduler.shared.schedule(restored)
    }

    func deleteSubtask(_ subtaskId: String, from parentId: String) {
        guard let found = subtask(id: subtaskId, inParent: parentId),
              let listIndex = lists.firstIndex(where: { $0.id == found.listId }),
              let parentIndex = lists[listIndex].reminders.firstIndex(where: { $0.id == parentId }) else { return }
        let sub = found.subtask
        var asReminder = sub.details ?? Reminder(title: sub.title)
        asReminder.id = sub.id
        asReminder.title = sub.title
        asReminder.completed = sub.completed
        asReminder.subtasks = []
        recentlyDeleted.removeAll { $0.id == subtaskId }
        recentlyDeleted.insert(DeletedReminder(reminder: asReminder, deletedAt: Date(), originalListId: found.listId), at: 0)
        lists[listIndex].reminders[parentIndex].subtasks.removeAll { $0.id == subtaskId }
        persist()
        NotificationScheduler.shared.cancel([subtaskId])
    }

    /// Drops a just-created empty draft without sending it to Recently Deleted.
    func discardReminder(_ reminderId: String) {
        guard let index = lists.firstIndex(where: { $0.reminders.contains { $0.id == reminderId } }) else { return }
        lists[index].reminders.removeAll { $0.id == reminderId }
        persist()
        NotificationScheduler.shared.cancel([reminderId])
    }

    func deleteCompleted(in listId: String) {
        guard let index = lists.firstIndex(where: { $0.id == listId }) else { return }
        let removed = lists[index].reminders.filter(\.completed)
        let ids = Set(removed.map(\.id))
        recentlyDeleted.removeAll { ids.contains($0.id) }
        recentlyDeleted.insert(contentsOf: removed.map {
            DeletedReminder(reminder: $0, deletedAt: Date(), originalListId: listId)
        }, at: 0)
        lists[index].reminders.removeAll(where: \.completed)
        persist()
        NotificationScheduler.shared.cancel(Array(ids))
    }

    @discardableResult
    func restoreDeleted(_ ids: [String], to listId: String? = nil) -> [String] {
        let wanted = Set(ids)
        var restoredIds: [String] = []
        for item in recentlyDeleted where wanted.contains(item.id) && reminder(id: item.id) == nil {
            let destinationId = listId ?? "reminders"
            let destination: Int
            if let existing = lists.firstIndex(where: { $0.id == destinationId && !$0.isGroup && !$0.isSmartList }) {
                destination = existing
            } else if let fallback = lists.firstIndex(where: { !$0.isGroup && !$0.isSmartList }) {
                destination = fallback
            } else {
                lists.append(ReminderList(name: String(localized: "Reminders")))
                destination = lists.indices.last!
            }
            var restored = item.reminder
            restored.sectionId = nil
            lists[destination].reminders.append(restored)
            restoredIds.append(restored.id)
        }
        recentlyDeleted.removeAll { restoredIds.contains($0.id) }
        if !restoredIds.isEmpty {
            persist()
            for id in restoredIds { if let reminder = reminder(id: id)?.reminder { NotificationScheduler.shared.schedule(reminder) } }
        }
        return restoredIds
    }

    func reorderRecentlyDeleted(_ orderedIds: [String]) {
        let byId = Dictionary(recentlyDeleted.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        recentlyDeleted = orderedIds.compactMap { byId[$0] } + recentlyDeleted.filter { !orderedIds.contains($0.id) }
        persist()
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
            let byId = Dictionary(l.reminders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let ordered = orderedIds.compactMap { byId[$0] }
            let rest = l.reminders.filter { !orderedIds.contains($0.id) }
            l.reminders = ordered + rest
            l.sort = .manual
        }
    }

    func moveReminder(_ reminderId: String, toSection sectionId: String?, in listId: String) {
        mutateList(listId) { l in
            if let i = l.reminders.firstIndex(where: { $0.id == reminderId }), l.reminders[i].sectionId != sectionId {
                l.reminders[i].sectionId = sectionId
                if l.listType == "grocery" {
                    recordManualSectionMove(listId: listId, title: l.reminders[i].title, sectionId: sectionId, in: l)
                    l.reminders[i].isManualCategory = true
                }
            }
        }
    }

    /// Explicit "move to suggested category" action. Clears the learned manual preference.
    func moveGroceryReminderToSuggested(_ reminderId: String, in listId: String) {
        mutateList(listId) { list in
            guard list.isGrocery, let index = list.reminders.firstIndex(where: { $0.id == reminderId }) else { return }
            let title = list.reminders[index].title
            let normalized = GroceryCategorizer.normalizeForLookup(title)
            groceryPreferences.removeAll { $0.listId == listId && $0.normalizedItem == normalized }
            let category = GroceryCategorizer.category(for: title, preferredCategory: nil)
            let section: ListSection
            if let existing = list.sections.first(where: { GroceryCategory.from(sectionTitle: $0.title) == category }) {
                section = existing
            } else {
                section = ListSection(title: category.title)
                list.sections.append(section)
            }
            list.reminders[index].sectionId = section.id
            list.reminders[index].isManualCategory = false
        }
    }

    /// Moves a dragged reminder, promoted subtask, or whole section across lists (from Sidebar / Home).
    func moveCrossScreen(_ payload: CrossScreenDragPayload, toList targetListId: String) {
        guard payload.sourceListId != targetListId,
              let targetIdx = lists.firstIndex(where: { $0.id == targetListId && !$0.isGroup && !$0.isSmartList }) else { return }

        switch payload.kind {
        case .section:
            guard let srcId = payload.sourceListId,
                  let srcIdx = lists.firstIndex(where: { $0.id == srcId }),
                  let secIdx = lists[srcIdx].sections.firstIndex(where: { $0.id == payload.id }) else { return }
            let movingSection = lists[srcIdx].sections.remove(at: secIdx)
            let movedReminders = lists[srcIdx].reminders.filter { $0.sectionId == movingSection.id }
            lists[srcIdx].reminders.removeAll { $0.sectionId == movingSection.id }
            if !lists[targetIdx].sections.contains(where: { $0.id == movingSection.id }) {
                lists[targetIdx].sections.append(movingSection)
            }
            let existingIds = Set(lists[targetIdx].reminders.map(\.id))
            lists[targetIdx].reminders.append(contentsOf: movedReminders.filter { !existingIds.contains($0.id) })
            persist()

        case .reminder:
            guard let located = reminder(id: payload.id) else { return }
            guard located.listId != targetListId,
                  let srcIdx = lists.firstIndex(where: { $0.id == located.listId }),
                  let remIdx = lists[srcIdx].reminders.firstIndex(where: { $0.id == payload.id }) else { return }
            var moved = lists[srcIdx].reminders.remove(at: remIdx)
            moved.sectionId = nil
            if !lists[targetIdx].reminders.contains(where: { $0.id == moved.id }) {
                lists[targetIdx].reminders.append(moved)
            }
            persist()
            NotificationScheduler.shared.schedule(moved)

        case .subtask:
            guard let parentId = payload.parentId,
                  let found = subtask(id: payload.id, inParent: parentId),
                  let srcIdx = lists.firstIndex(where: { $0.id == found.listId }),
                  let parentIdx = lists[srcIdx].reminders.firstIndex(where: { $0.id == parentId }),
                  let subIdx = lists[srcIdx].reminders[parentIdx].subtasks.firstIndex(where: { $0.id == payload.id }) else { return }
            let sub = lists[srcIdx].reminders[parentIdx].subtasks.remove(at: subIdx)
            var promoted = sub.details ?? Reminder(title: sub.title)
            promoted.id = sub.id
            promoted.title = sub.title
            promoted.completed = sub.completed
            promoted.sectionId = nil
            promoted.subtasks = []
            if !lists[targetIdx].reminders.contains(where: { $0.id == promoted.id }) {
                lists[targetIdx].reminders.append(promoted)
            }
            persist()
            NotificationScheduler.shared.schedule(promoted)

        case .event:
            return
        }
    }

    // MARK: - Apple Reminders mirror

    /// Writes changes pulled from Apple Reminders. Callers pass the whole edited list array so a
    /// sync lands as one save.
    func applyExternalChanges(lists newLists: [ReminderList], recentlyDeleted newDeleted: [DeletedReminder]) {
        let uniqued = Self.uniquingReminderIds(newLists)
        // A sync that found nothing new (every app launch, every Apple change elsewhere) must not
        // republish, save and re-plan every alert: that re-rendered the whole app on the main thread.
        guard uniqued != lists || newDeleted != recentlyDeleted else { return }
        let before = Self.alertIds(lists)
        lists = uniqued
        recentlyDeleted = newDeleted
        persist()
        NotificationScheduler.shared.cancel(Array(before.subtracting(Self.alertIds(lists))))
        NotificationScheduler.shared.scheduleAll(lists.filter(\.isExternal).flatMap(\.reminders), keepingSnooze: true)
    }

    /// The Chrono list that takes reminders leaving Apple Reminders.
    func fallbackLocalListId() -> String {
        if let list = lists.first(where: { $0.id == "reminders" && !$0.isExternal && !$0.isGroup && !$0.isSmartList })
            ?? lists.first(where: { !$0.isExternal && !$0.isGroup && !$0.isSmartList }) {
            return list.id
        }
        let list = ReminderList(name: String(localized: "Reminders"))
        lists.append(list)
        persist()
        return list.id
    }

    private func refreshExternalAlertIds() {
        NotificationScheduler.externalReminderIds = Set(lists.filter(\.isExternal).flatMap(\.reminders).flatMap { [$0.id] + $0.subtasks.map(\.id) })
    }

    // MARK: - Transactional persistence

    /// `includingExternal: false` leaves out lists mirrored from Apple Reminders, which stay on this
    /// device unless the user chooses to sync them.
    func snapshot(includingExternal: Bool = true) -> TodoDataSnapshot {
        guard includingExternal else {
            let externalIds = Set(lists.filter(\.isExternal).map(\.id))
            var value = snapshot()
            value.lists.removeAll(where: \.isExternal)
            value.recentlyDeleted.removeAll { $0.originalListId.map(externalIds.contains) ?? false }
            value.pinnedListIds.removeAll(where: externalIds.contains)
            return value
        }
        return TodoDataSnapshot(lists: lists, recentlyDeleted: recentlyDeleted, templates: templates,
                         groceryPreferences: groceryPreferences, pinnedListIds: pinnedListIds,
                         smartListPreferences: smartListPreferences, tagCatalog: tagCatalog,
                         todaySectionOrder: todaySectionOrder, mergeMap: mergeMap)
    }

    /// Returns an undo token. Import failures restore both the snapshot and scheduled alarms.
    @discardableResult
    func apply(_ snapshot: TodoDataSnapshot) -> UInt64 {
        do { return try applyThrowing(snapshot) }
        catch { print("Could not apply reminders snapshot: \(error)"); return revision }
    }

    /// Synchronous, throwing variant used by transactional backup and cloud commits.
    @discardableResult
    func applyThrowing(_ snapshot: TodoDataSnapshot) throws -> UInt64 {
        let previousIds = Self.alertIds(lists)
        // Reminders removed by an import or sync must not keep ringing.
        defer { NotificationScheduler.shared.cancel(Array(previousIds.subtracting(Self.alertIds(lists)))) }
        // Sync and backup payloads leave Apple-mirrored lists out; keep this device's copies.
        let incomingIds = Set(snapshot.lists.map(\.id))
        let keptExternal = lists.filter { $0.isExternal && !incomingIds.contains($0.id) }
        lists = Self.uniquingReminderIds(snapshot.lists + keptExternal)
        recentlyDeleted = snapshot.recentlyDeleted.filter { $0.deletedAt > Date().addingTimeInterval(-30 * 24 * 60 * 60) }
        templates = snapshot.templates
        groceryPreferences = snapshot.groceryPreferences
        pinnedListIds = snapshot.pinnedListIds
        smartListPreferences = snapshot.smartListPreferences
        tagCatalog = snapshot.tagCatalog
        todaySectionOrder = snapshot.todaySectionOrder
        mergeMap = snapshot.mergeMap
        try persistThrowing()
        return revision
    }

    private static func alertIds(_ lists: [ReminderList]) -> Set<String> {
        Set(lists.flatMap(\.reminders).flatMap { [$0.id] + $0.subtasks.map(\.id) })
    }

    func rollback(_ snapshot: TodoDataSnapshot, revision: UInt64? = nil) {
        let oldRevision = self.revision
        apply(snapshot)
        self.revision = revision ?? oldRevision
        rescheduleAll()
    }

    func rescheduleAll() {
        NotificationScheduler.shared.scheduleAll(lists.flatMap(\.reminders), keepingSnooze: true)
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
        var groceryPreferences: [GroceryPreference]? = nil
        var pinnedListIds: [String]? = nil
        var smartListPreferences: [SmartListPreference]? = nil
        var tagCatalog: [String]? = nil
        var todaySectionOrder: [String]? = nil
        var mergeMap: [ImportMergeMapEntry]? = nil
    }

    /// Reminder ids must be unique across lists: views and edits address a reminder by id alone.
    /// An identical copy in the same list is dropped; any other clash keeps both under a new,
    /// deterministic id, so nothing the user wrote is lost.
    private static func uniquingReminderIds(_ source: [ReminderList]) -> [ReminderList] {
        var taken = Set(source.flatMap(\.reminders).map(\.id))
        var seen = Set<String>()
        return source.map { list in
            var list = list
            var kept: [Reminder] = []
            for reminder in list.reminders {
                if seen.insert(reminder.id).inserted {
                    kept.append(reminder)
                } else if !kept.contains(reminder) {
                    var copy = reminder
                    var n = 2
                    while taken.contains("\(reminder.id)-\(n)") { n += 1 }
                    copy.id = "\(reminder.id)-\(n)"
                    taken.insert(copy.id)
                    seen.insert(copy.id)
                    kept.append(copy)
                }
            }
            list.reminders = kept
            return list
        }
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        if let data = try? Data(contentsOf: fileURL), let payload = try? decoder.decode(Payload.self, from: data) {
            lists = Self.uniquingReminderIds(payload.lists)
            let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
            recentlyDeleted = (payload.recentlyDeleted ?? []).filter { $0.deletedAt > cutoff }
            templates = payload.templates ?? []
            groceryPreferences = payload.groceryPreferences ?? []
            pinnedListIds = (payload.pinnedListIds ?? []).filter { id in lists.contains { $0.id == id } }
            smartListPreferences = payload.smartListPreferences ?? []
            tagCatalog = payload.tagCatalog ?? []
            todaySectionOrder = payload.todaySectionOrder ?? []
            mergeMap = payload.mergeMap ?? []
            refreshTagCatalog()
            refreshExternalAlertIds()
            rescheduleAll()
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

    /// Serial queue: writes land in order, so an older snapshot can never overwrite a newer edit.
    private static let writeQueue = DispatchQueue(label: "ReminderStore.write", qos: .utility)

    func waitForPendingWrites() async {
        await withCheckedContinuation { continuation in
            Self.writeQueue.async { continuation.resume() }
        }
    }

    /// Snapshots the state on the main actor, then encodes and writes it off the main thread
    /// (encoding the whole file synchronously on every tap made the UI hitch).
    private func persist() {
        refreshExternalAlertIds()
        let payload = Payload(lists: lists, recentlyDeleted: recentlyDeleted, templates: templates,
                              groceryPreferences: groceryPreferences, pinnedListIds: pinnedListIds,
                              smartListPreferences: smartListPreferences, tagCatalog: tagCatalog,
                              todaySectionOrder: todaySectionOrder, mergeMap: mergeMap)
        let url = fileURL
        Self.writeQueue.async {
            do {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .millisecondsSince1970
                let data = try encoder.encode(payload)
                try data.write(to: url, options: .atomic)
            } catch {
                print("Could not save reminders: \(error)")
            }
        }
        revision &+= 1
    }

    /// Synchronous, throwing write used by transactional backup and cloud commits.
    private func persistThrowing() throws {
        refreshExternalAlertIds()
        let payload = Payload(lists: lists, recentlyDeleted: recentlyDeleted, templates: templates,
                              groceryPreferences: groceryPreferences, pinnedListIds: pinnedListIds,
                              smartListPreferences: smartListPreferences, tagCatalog: tagCatalog,
                              todaySectionOrder: todaySectionOrder, mergeMap: mergeMap)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let data = try encoder.encode(payload)
        try Self.writeQueue.sync { try data.write(to: fileURL, options: .atomic) }
        revision &+= 1
    }
}
