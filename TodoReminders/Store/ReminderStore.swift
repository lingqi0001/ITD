import SwiftUI

/// Single source of truth for lists and reminders. Persists to Documents/reminders.json
/// using the same JSON shape as the Android UserListStore payload ({"version":2,"lists":[...]}).
@MainActor
final class ReminderStore: ObservableObject {
    @Published private(set) var lists: [ReminderList] = []

    private let fileURL: URL
    private var saveTask: Task<Void, Never>?

    init(fileURL: URL? = nil) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.fileURL = fileURL ?? docs.appendingPathComponent("reminders.json")
        load()
    }

    // MARK: - Queries

    /// Lists that hold reminders (groups excluded).
    var reminderLists: [ReminderList] { lists.filter { !$0.isGroup } }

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
    func addList(name: String, colorArgb: UInt32, icon: String) -> ReminderList {
        let l = ReminderList(name: name, colorArgb: colorArgb, icon: icon)
        lists.append(l)
        persist()
        return l
    }

    func updateList(_ list: ReminderList) {
        guard let i = lists.firstIndex(where: { $0.id == list.id }) else { return }
        lists[i] = list
        persist()
    }

    func deleteList(id: String) {
        if let l = list(id: id) { NotificationScheduler.shared.cancel(l.reminders.map(\.id)) }
        lists.removeAll { $0.id == id }
        persist()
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
        mutateList(listId) { $0.reminders.append(reminder) }
        NotificationScheduler.shared.schedule(reminder)
    }

    /// Replaces a reminder; if `listId` differs from its current list it is moved.
    func updateReminder(_ reminder: Reminder, in listId: String) {
        let currentListId = self.reminder(id: reminder.id)?.listId
        if let currentListId, currentListId != listId {
            mutateList(currentListId) { $0.reminders.removeAll { $0.id == reminder.id } }
            var moved = reminder
            if let target = list(id: listId), !target.sections.contains(where: { $0.id == moved.sectionId }) { moved.sectionId = nil }
            mutateList(listId) { $0.reminders.append(moved) }
        } else {
            mutateList(listId) { l in
                if let i = l.reminders.firstIndex(where: { $0.id == reminder.id }) { l.reminders[i] = reminder } else { l.reminders.append(reminder) }
            }
        }
        NotificationScheduler.shared.schedule(reminder)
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
        guard let ref = reminder(id: reminderId) else { return }
        mutateList(ref.listId) { $0.reminders.removeAll { $0.id == reminderId } }
        NotificationScheduler.shared.cancel([reminderId])
    }

    func deleteCompleted(in listId: String) {
        let ids = list(id: listId)?.reminders.filter(\.completed).map(\.id) ?? []
        mutateList(listId) { $0.reminders.removeAll(where: \.completed) }
        NotificationScheduler.shared.cancel(ids)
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
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        if let data = try? Data(contentsOf: fileURL), let payload = try? decoder.decode(Payload.self, from: data), !payload.lists.isEmpty {
            lists = payload.lists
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
        let snapshot = Payload(lists: lists)
        let url = fileURL
        saveTask?.cancel()
        saveTask = Task.detached(priority: .utility) {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .millisecondsSince1970
            guard let data = try? encoder.encode(snapshot), !Task.isCancelled else { return }
            try? data.write(to: url, options: .atomic)
        }
    }
}
