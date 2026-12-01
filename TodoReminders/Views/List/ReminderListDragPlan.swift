import Foundation

enum ReminderDragRow {
    case section(String?)
    case reminder(String)
    case subtask(String)

    static let othersKey = "section:__others__"

    init?(_ key: String) {
        if key == Self.othersKey { self = .section(nil) }
        else if key.hasPrefix("section:") { self = .section(String(key.dropFirst(8))) }
        else if key.hasPrefix("reminder:") { self = .reminder(String(key.dropFirst(9))) }
        else if key.hasPrefix("subtask:") { self = .subtask(String(key.dropFirst(8))) }
        else { return nil }
    }

    var key: String {
        switch self {
        case .section(let id): id.map { "section:" + $0 } ?? Self.othersKey
        case .reminder(let id): "reminder:" + id
        case .subtask(let id): "subtask:" + id
        }
    }

    var taskID: String? {
        switch self {
        case .reminder(let id), .subtask(let id): id
        case .section: nil
        }
    }

    func parent(in list: ReminderList) -> Reminder? {
        guard case .subtask(let id) = self else { return nil }
        return list.reminders.first { $0.subtasks.contains { $0.id == id } }
    }

    func sectionID(in list: ReminderList) -> String? {
        let id: String?
        switch self {
        case .section(let sectionID): id = sectionID
        case .reminder(let taskID): id = list.reminders.first { $0.id == taskID }?.sectionId
        case .subtask: id = parent(in: list)?.sectionId
        }
        return id.flatMap { sectionID in list.sections.contains { $0.id == sectionID } ? sectionID : nil }
    }
}

extension ReminderList {
    /// Whether a drag drop predicts nesting the moving item as a subtask.
    func isDropNestedAsSubtask(_ drop: ListRowDrop?, collapsedParents: Set<String>) -> Bool {
        guard let drop, drop.source != drop.target,
              let source = ReminderDragRow(drop.source),
              let target = ReminderDragRow(drop.target) else { return false }
        let canNest: Bool
        switch source {
        case .section: return false
        case .subtask: canNest = true
        case .reminder(let id): canNest = reminders.first { $0.id == id }?.subtasks.isEmpty == true
        }
        guard canNest else { return false }
        switch target {
        case .section:
            return false
        case .reminder(let id):
            guard let targetReminder = reminders.first(where: { $0.id == id }) else { return false }
            return drop.position == .inside ||
                (drop.position == .after && !targetReminder.subtasks.isEmpty && !collapsedParents.contains(id))
        case .subtask(let id):
            guard let parent = target.parent(in: self) else { return false }
            return !(drop.position == .after && drop.beyondRow && parent.subtasks.last?.id == id)
        }
    }

    /// The same model is used for the live insertion gap and the final commit.
    func applyingReminderDrop(_ drop: ListRowDrop, newSectionID: String, collapsedParents: Set<String>,
                              expandCollapsedTarget: Bool = true) -> ReminderList? {
        guard drop.source != drop.target, let source = ReminderDragRow(drop.source),
              let target = ReminderDragRow(drop.target) else { return nil }
        var result = self
        let destinationSection = target.sectionID(in: self)

        if case .section(let id) = source {
            guard let id, let destinationSection, id != destinationSection,
                  let from = result.sections.firstIndex(where: { $0.id == id }),
                  let to = result.sections.firstIndex(where: { $0.id == destinationSection }) else { return nil }
            let section = result.sections.remove(at: from)
            result.sections.insert(section, at: to - (from < to ? 1 : 0) + (drop.position == .after ? 1 : 0))
            return result
        }

        guard let movingID = source.taskID else { return nil }
        if sort != .manual {
            let visible = sortedReminders.filter { !$0.completed }
            let visibleIDs = Set(visible.map(\.id))
            result.reminders = visible + reminders.filter { !visibleIDs.contains($0.id) }
            result.sort = .manual
        }

        var moving: Reminder
        var nested: ReminderSubtask
        switch source {
        case .reminder:
            guard let index = result.reminders.firstIndex(where: { $0.id == movingID }) else { return nil }
            moving = result.reminders.remove(at: index)
            nested = ReminderSubtask(id: movingID, title: moving.title, completed: moving.completed, details: moving)
        case .subtask:
            guard let parent = source.parent(in: result),
                  let index = result.reminders.firstIndex(where: { $0.id == parent.id }),
                  let child = parent.subtasks.first(where: { $0.id == movingID }) else { return nil }
            result.reminders[index].subtasks.removeAll { $0.id == movingID }
            nested = child
            moving = child.details ?? Reminder(title: child.title)
            moving.id = movingID
            moving.title = child.title
            moving.completed = child.completed
            moving.subtasks = []
        case .section:
            return nil
        }

        var parentID: String?
        var siblingID: String?
        var sectionID = destinationSection
        var insertAtStart = false
        var after = drop.position == .after
        switch target {
        case .section:
            if let id = destinationSection, let index = result.sections.firstIndex(where: { $0.id == id }) {
                let isCollapsed = result.sections[index].collapsed
                if isCollapsed && (drop.position == .inside || drop.position == .after) {
                    if !expandCollapsedTarget {
                        return result
                    }
                    insertAtStart = true
                } else if drop.position == .before {
                    if index == 0 {
                        var section = ListSection(title: "")
                        section.id = newSectionID
                        result.sections.insert(section, at: 0)
                        sectionID = newSectionID
                        insertAtStart = true
                    } else {
                        sectionID = result.sections[index - 1].id
                    }
                } else {
                    insertAtStart = true
                    result.sections[index].collapsed = false
                }
            } else {
                if drop.position == .before, let last = result.sections.last {
                    sectionID = last.id
                } else if result.othersCollapsed && !expandCollapsedTarget {
                    return result
                } else {
                    insertAtStart = true
                }
            }
        case .reminder(let id):
            guard let targetReminder = result.reminders.first(where: { $0.id == id }) else { return nil }
            if moving.subtasks.isEmpty && (drop.position == .inside ||
                (after && !targetReminder.subtasks.isEmpty && !collapsedParents.contains(id))) {
                parentID = id
                after = false
            } else {
                siblingID = id
            }
        case .subtask(let id):
            guard let parent = target.parent(in: result) else { return nil }
            if moving.subtasks.isEmpty && !(after && drop.beyondRow && parent.subtasks.last?.id == id) {
                parentID = parent.id
                siblingID = id
            } else {
                siblingID = parent.id
            }
        }

        if let parentID, let index = result.reminders.firstIndex(where: { $0.id == parentID }) {
            nested.details?.subtasks = []
            let children = result.reminders[index].subtasks
            let destination = siblingID.flatMap { id in children.firstIndex { $0.id == id } }.map { $0 + (after ? 1 : 0) } ?? 0
            result.reminders[index].subtasks.insert(nested, at: destination)
        } else {
            moving.sectionId = sectionID
            let matchesSection: (Reminder) -> Bool = { reminder in
                if let sectionID { return reminder.sectionId == sectionID }
                return reminder.sectionId.map { id in !result.sections.contains { $0.id == id } } ?? true
            }
            let destination = siblingID.flatMap { id in result.reminders.firstIndex { $0.id == id } }
                .map { $0 + (after ? 1 : 0) }
                ?? (insertAtStart
                    ? result.reminders.firstIndex(where: matchesSection)
                    : result.reminders.lastIndex(where: matchesSection).map { $0 + 1 })
                ?? result.reminders.count
            result.reminders.insert(moving, at: destination)
        }
        return result
    }
}
