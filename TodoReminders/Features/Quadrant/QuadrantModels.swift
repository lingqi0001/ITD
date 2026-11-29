import SwiftUI

// Port of com.todo.app.QuadrantModel.kt.
// A quadrant is derived from the reminder; it does not own a copy of the reminder.
//   important <-> flagged || priority > 0
//   urgent    <-> reminder.urgent (which needs a date AND a time)

enum Quadrant: String, CaseIterable, Identifiable, Hashable, Codable {
    case importantUrgent, importantNotUrgent, urgentNotImportant, neither

    var id: String { rawValue }

    var isImportant: Bool { self == .importantUrgent || self == .importantNotUrgent }
    var isUrgent: Bool { self == .importantUrgent || self == .urgentNotImportant }

    /// Position in the 2x2 grid (0 = top left ... 3 = bottom right), same order as Android Quadrant.entries.
    var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    var title: String {
        switch self {
        case .importantUrgent: String(localized: "Important & Urgent")
        case .importantNotUrgent: String(localized: "Important, Not Urgent")
        case .urgentNotImportant: String(localized: "Urgent, Not Important")
        case .neither: String(localized: "Not Important or Urgent")
        }
    }

    /// Same accents as Android: red, blue, orange, green.
    var accent: Color {
        switch self {
        case .importantUrgent: Color(argb: 0xFFE85F5C)
        case .importantNotUrgent: Color(argb: 0xFF5C80E8)
        case .urgentNotImportant: Color(argb: 0xFFE7A343)
        case .neither: Color(argb: 0xFF76A57D)
        }
    }

    static func of(important: Bool, urgent: Bool) -> Quadrant {
        switch (important, urgent) {
        case (true, true): .importantUrgent
        case (true, false): .importantNotUrgent
        case (false, true): .urgentNotImportant
        case (false, false): .neither
        }
    }

    static func of(_ reminder: Reminder) -> Quadrant {
        of(important: reminder.flagged || reminder.priority > 0, urgent: reminder.urgent)
    }
}

/// The reminder after moving it to `target`, or nil when the target is urgent and the reminder
/// has no complete schedule yet (date + time). The original is not changed in that case.
func quadrantReminder(_ reminder: Reminder, movedTo target: Quadrant) -> Reminder? {
    if target.isUrgent && (!reminder.dateEnabled || !reminder.timeEnabled || reminder.dueAt == nil) { return nil }
    var r = reminder
    r.flagged = target.isImportant ? (reminder.flagged || reminder.priority == 0) : false
    r.priority = target.isImportant ? reminder.priority : 0
    r.urgent = target.isUrgent
    return r
}

/// After the user supplied a schedule: keep the reminder's own urgent choice and the target's importance.
func quadrantReminderAfterSchedule(_ reminder: Reminder, target: Quadrant) -> Reminder {
    quadrantReminder(reminder, movedTo: Quadrant.of(important: target.isImportant, urgent: reminder.urgent)) ?? reminder
}

enum QuadrantSort: String, CaseIterable, Identifiable {
    case manual, due, created, priority, title

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: String(localized: "Manual")
        case .due: String(localized: "Due Date")
        case .created: String(localized: "Creation Date")
        case .priority: String(localized: "Priority")
        case .title: String(localized: "Title")
        }
    }
}

/// One reminder shown in the matrix, with the list it lives in.
struct QuadrantItem: Identifiable, Hashable {
    let listId: String
    let reminder: Reminder

    var id: String { reminder.id }
    /// Key used for the manual order and as the drag payload.
    var key: String { reminder.id }
    var title: String { reminder.title.isEmpty ? String(localized: "New Reminder") : reminder.title }
    var flagged: Bool { reminder.flagged }
    var priority: Int { reminder.priority }
    var dueAt: Date? { reminder.effectiveDueAt }
    var createdAt: Date { reminder.createdAt }
    var completed: Bool { reminder.completed }
    var quadrant: Quadrant { Quadrant.of(reminder) }
}

/// Same rules as Android sortQuadrantItems(); every sort is stable.
func quadrantSortItems(_ items: [QuadrantItem], sort: QuadrantSort, reverse: Bool, manualOrder: [String]) -> [QuadrantItem] {
    let ordered: [QuadrantItem]
    switch sort {
    case .manual:
        var positions: [String: Int] = [:]
        for (i, key) in manualOrder.enumerated() where positions[key] == nil { positions[key] = i }
        ordered = quadrantStableSorted(items) { (positions[$0.key] ?? Int.max) < (positions[$1.key] ?? Int.max) }
    case .due:
        ordered = quadrantStableSorted(items) { a, b in
            switch (a.dueAt, b.dueAt) {
            case let (x?, y?): return x < y
            case (.some, .none): return true
            default: return false
            }
        }
    case .created:
        ordered = quadrantStableSorted(items) { $0.createdAt < $1.createdAt }
    case .title:
        ordered = quadrantStableSorted(items) { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    case .priority:
        ordered = quadrantStableSorted(items) { a, b in
            if a.flagged != b.flagged { return a.flagged }
            return a.priority > b.priority
        }
    }
    return reverse ? Array(ordered.reversed()) : ordered
}

private func quadrantStableSorted(_ items: [QuadrantItem], by less: (QuadrantItem, QuadrantItem) -> Bool) -> [QuadrantItem] {
    items.enumerated().sorted { a, b in
        if less(a.element, b.element) { return true }
        if less(b.element, a.element) { return false }
        return a.offset < b.offset
    }.map(\.element)
}

// MARK: - Store helpers

extension ReminderStore {
    /// Lists offered as quadrant sources (groups excluded).
    var quadrantSourceLists: [ReminderList] { reminderLists }

    /// Where quick-added matrix reminders go.
    var quadrantDefaultListId: String? { reminderLists.first?.id }

    func quadrantItems(showCompleted: Bool, excludedListIds: Set<String>) -> [QuadrantItem] {
        reminderLists.filter { !excludedListIds.contains($0.id) }.flatMap { list in
            list.reminders.filter { showCompleted || !$0.completed }.map { QuadrantItem(listId: list.id, reminder: $0) }
        }
    }

    /// Adds a reminder that already sits in `quadrant`. Urgent quadrants get the next full hour
    /// (urgent reminders need a date and a time), important ones a flag.
    @discardableResult
    func quadrantAddReminder(title: String, to quadrant: Quadrant, listId: String? = nil) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let target = listId ?? quadrantDefaultListId, list(id: target) != nil else { return false }
        var r = Reminder(title: trimmed)
        if quadrant.isUrgent {
            r.dateEnabled = true
            r.timeEnabled = true
            r.dueAt = Self.quadrantNextHour()
        }
        addReminder(quadrantReminder(r, movedTo: quadrant) ?? r, to: target)
        return true
    }

    func quadrantSetCompleted(_ reminderId: String, _ completed: Bool) {
        guard let ref = reminder(id: reminderId), ref.reminder.completed != completed else { return }
        toggleCompleted(reminderId)
    }

    func quadrantSetFlagged(_ reminderId: String, _ flagged: Bool) {
        guard let ref = reminder(id: reminderId), ref.reminder.flagged != flagged else { return }
        toggleFlag(reminderId)
    }

    func quadrantSetPriority(_ reminderId: String, _ priority: ReminderPriority) {
        guard let ref = reminder(id: reminderId) else { return }
        var r = ref.reminder
        r.priority = priority.rawValue
        updateReminder(r, in: ref.listId)
    }

    nonisolated static func quadrantNextHour(after now: Date = Date()) -> Date {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .hour, for: now)?.start ?? now
        return cal.date(byAdding: .hour, value: 1, to: start) ?? now.addingTimeInterval(3600)
    }
}

// MARK: - View state shared by the overview and the detail pages

/// A move that is waiting for the user (missing schedule / fallback choice).
struct QuadrantMoveRequest: Identifiable {
    let id = UUID()
    let reminderId: String
    let target: Quadrant
}

@MainActor
final class QuadrantController: ObservableObject {
    private enum Keys {
        static let sort = "quadrant_view.sort"
        static let reverse = "quadrant_view.reverse"
        static let completed = "quadrant_view.completed"
        static let manual = "quadrant_view.manual"
        static let excluded = "quadrant_view.excludedLists"
    }

    private let defaults: UserDefaults

    @Published var sort: QuadrantSort { didSet { defaults.set(sort.rawValue, forKey: Keys.sort) } }
    @Published var reverse: Bool { didSet { defaults.set(reverse, forKey: Keys.reverse) } }
    @Published var showCompleted: Bool { didSet { defaults.set(showCompleted, forKey: Keys.completed) } }
    @Published private(set) var manualOrder: [String] { didSet { defaults.set(manualOrder, forKey: Keys.manual) } }
    @Published var excludedListIds: Set<String> { didSet { defaults.set(Array(excludedListIds), forKey: Keys.excluded) } }

    // Presentations (attached once at the NavigationStack, so they work from every page).
    @Published var editorMode: ReminderEditorView.Mode?
    @Published var deletePrompt: QuadrantItem?
    @Published var schedulePrompt: QuadrantMoveRequest?
    @Published var fallbackPrompt: QuadrantMoveRequest?
    @Published var scheduleRequest: QuadrantMoveRequest?
    @Published var quickAddTarget: Quadrant?
    @Published var quickAddTitle = ""
    @Published var notice: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        sort = QuadrantSort(rawValue: defaults.string(forKey: Keys.sort) ?? "") ?? .priority
        reverse = defaults.bool(forKey: Keys.reverse)
        showCompleted = defaults.bool(forKey: Keys.completed)
        manualOrder = defaults.stringArray(forKey: Keys.manual) ?? []
        excludedListIds = Set(defaults.stringArray(forKey: Keys.excluded) ?? [])
    }

    // MARK: Queries

    func sortedItems(_ store: ReminderStore) -> [QuadrantItem] {
        quadrantSortItems(store.quadrantItems(showCompleted: showCompleted, excludedListIds: excludedListIds),
                          sort: sort, reverse: reverse, manualOrder: manualOrder)
    }

    func grouped(_ store: ReminderStore) -> [Quadrant: [QuadrantItem]] {
        Dictionary(grouping: sortedItems(store), by: \.quadrant)
    }

    func items(in quadrant: Quadrant, store: ReminderStore) -> [QuadrantItem] {
        sortedItems(store).filter { $0.quadrant == quadrant }
    }

    func isListIncluded(_ listId: String) -> Bool { !excludedListIds.contains(listId) }

    func setList(_ listId: String, included: Bool) {
        if included { excludedListIds.remove(listId) } else { excludedListIds.insert(listId) }
    }

    // MARK: Moves

    /// Moves a reminder to `target`, placing it before `before` (or last) in the manual order.
    /// Like Android, a successful move switches the matrix to manual order.
    func move(reminderId: String, to target: Quadrant, before: String? = nil, store: ReminderStore) {
        guard let ref = store.reminder(id: reminderId) else { return }
        guard let changed = quadrantReminder(ref.reminder, movedTo: target) else {
            schedulePrompt = QuadrantMoveRequest(reminderId: reminderId, target: target)
            return
        }
        let currentKeys = sortedItems(store).map(\.key)
        if changed != ref.reminder {
            withAnimation { store.updateReminder(changed, in: ref.listId) }
        }
        if before == reminderId { return }
        var keys = currentKeys.filter { $0 != reminderId }
        let index = before.flatMap { keys.firstIndex(of: $0) } ?? keys.count
        keys.insert(reminderId, at: index)
        withAnimation { persistOrder(keys) }
    }

    func toggleUrgent(_ item: QuadrantItem, store: ReminderStore) {
        let q = item.quadrant
        move(reminderId: item.key, to: Quadrant.of(important: q.isImportant, urgent: !q.isUrgent), store: store)
    }

    /// Manual reorder inside one quadrant's detail list.
    func reorder(in quadrant: Quadrant, from source: IndexSet, to destination: Int, store: ReminderStore) {
        let all = sortedItems(store)
        var rows = all.filter { $0.quadrant == quadrant }.map(\.key)
        rows.move(fromOffsets: source, toOffset: destination)
        let others = all.filter { $0.quadrant != quadrant }.map(\.key)
        persistOrder(rows + others)
    }

    private func persistOrder(_ keys: [String]) {
        let fresh = Set(keys)
        var seen = Set<String>()
        manualOrder = (keys + manualOrder.filter { !fresh.contains($0) }).filter { seen.insert($0).inserted }
        sort = .manual
        reverse = false
    }

    // MARK: Schedule prompts

    func acceptSchedulePrompt(_ request: QuadrantMoveRequest) {
        presentLater { self.scheduleRequest = request }
    }

    func declineSchedulePrompt(_ request: QuadrantMoveRequest) {
        presentLater { self.fallbackPrompt = request }
    }

    /// The user picked a date and time for an urgent move.
    func applySchedule(_ request: QuadrantMoveRequest, date: Date, store: ReminderStore) {
        guard let ref = store.reminder(id: request.reminderId) else { return }
        var r = ref.reminder
        r.dateEnabled = true
        r.timeEnabled = true
        r.dueAt = date
        r.urgent = request.target.isUrgent
        withAnimation { store.updateReminder(quadrantReminderAfterSchedule(r, target: request.target), in: ref.listId) }
    }

    /// "Move to a non-urgent quadrant?" -> keep the chosen importance.
    func applyFallback(_ request: QuadrantMoveRequest, store: ReminderStore) {
        move(reminderId: request.reminderId, to: Quadrant.of(important: request.target.isImportant, urgent: false), store: store)
    }

    // MARK: Bulk (selection mode)

    func bulkMove(_ ids: Set<String>, to target: Quadrant, store: ReminderStore) {
        var skipped = 0
        withAnimation {
            for id in ids {
                guard let ref = store.reminder(id: id) else { continue }
                guard let changed = quadrantReminder(ref.reminder, movedTo: target) else { skipped += 1; continue }
                if changed != ref.reminder { store.updateReminder(changed, in: ref.listId) }
            }
        }
        if skipped > 0 {
            notice = skipped == 1
                ? String(localized: "1 reminder was not moved because urgent reminders need a date and time.")
                : String(localized: "\(skipped) reminders were not moved because urgent reminders need a date and time.")
        }
    }

    func bulkComplete(_ ids: Set<String>, store: ReminderStore) {
        let allDone = ids.allSatisfy { store.reminder(id: $0)?.reminder.completed ?? true }
        withAnimation { for id in ids { store.quadrantSetCompleted(id, !allDone) } }
    }

    func bulkFlag(_ ids: Set<String>, store: ReminderStore) {
        let allFlagged = ids.allSatisfy { store.reminder(id: $0)?.reminder.flagged ?? true }
        withAnimation { for id in ids { store.quadrantSetFlagged(id, !allFlagged) } }
    }

    func bulkDelete(_ ids: Set<String>, store: ReminderStore) {
        withAnimation { for id in ids { store.deleteReminder(id) } }
    }

    // MARK: Quick add

    func beginQuickAdd(_ quadrant: Quadrant) {
        quickAddTitle = ""
        quickAddTarget = quadrant
    }

    func commitQuickAdd(_ quadrant: Quadrant, store: ReminderStore) {
        withAnimation { _ = store.quadrantAddReminder(title: quickAddTitle, to: quadrant) }
        quickAddTitle = ""
    }

    /// A second alert / sheet cannot appear while the first one is still dismissing.
    private func presentLater(_ body: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            body()
        }
    }
}
