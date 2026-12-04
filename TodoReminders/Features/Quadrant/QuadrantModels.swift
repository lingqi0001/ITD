import SwiftUI

// Port of com.todo.app.QuadrantModel.kt. A quadrant is derived from its source item.
enum Quadrant: String, CaseIterable, Identifiable, Hashable, Codable {
    case importantUrgent, importantNotUrgent, urgentNotImportant, neither
    var id: String { rawValue }
    var isImportant: Bool { self == .importantUrgent || self == .importantNotUrgent }
    var isUrgent: Bool { self == .importantUrgent || self == .urgentNotImportant }
    var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    var title: String {
        switch self {
        case .importantUrgent: String(localized: "Important & Urgent")
        case .importantNotUrgent: String(localized: "Important, Not Urgent")
        case .urgentNotImportant: String(localized: "Urgent, Not Important")
        case .neither: String(localized: "Not Important or Urgent")
        }
    }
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
    static func of(_ event: CalendarEvent) -> Quadrant {
        of(important: event.flagged, urgent: event.alertMinutes != nil)
    }
}

func quadrantReminder(_ reminder: Reminder, movedTo target: Quadrant) -> Reminder? {
    if target.isUrgent && (!reminder.dateEnabled || !reminder.timeEnabled || reminder.dueAt == nil) { return nil }
    var r = reminder
    r.flagged = target.isImportant ? (reminder.flagged || reminder.priority == 0) : false
    r.priority = target.isImportant ? reminder.priority : 0
    r.urgent = target.isUrgent
    return r
}

func quadrantReminderAfterSchedule(_ reminder: Reminder, target: Quadrant) -> Reminder {
    quadrantReminder(reminder, movedTo: Quadrant.of(important: target.isImportant, urgent: reminder.urgent)) ?? reminder
}

func quadrantEvent(_ event: CalendarEvent, movedTo target: Quadrant) -> CalendarEvent {
    var e = event
    e.flagged = target.isImportant
    e.alertMinutes = target.isUrgent ? (event.alertMinutes ?? 0) : nil
    if !target.isUrgent { e.extraAlertMinutes = [] }
    return e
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

/// Reminder or calendar event, using Android's list-qualified identity for reminders.
struct QuadrantItem: Identifiable, Hashable {
    let listId: String?
    let reminder: Reminder?
    let event: CalendarEvent?

    init(listId: String, reminder: Reminder) { self.listId = listId; self.reminder = reminder; self.event = nil }
    init(event: CalendarEvent) { self.listId = nil; self.reminder = nil; self.event = event }

    var id: String { key }
    var key: String { reminder.map { "r:\(listId ?? ""):\($0.id)" } ?? "e:\(event?.id ?? "")" }
    var reminderId: String? { reminder?.id }
    var eventId: String? { event?.id }
    var isEvent: Bool { event != nil }
    var title: String {
        let value = reminder?.title ?? event?.title ?? ""
        return value.isEmpty ? String(localized: "New Reminder") : value
    }
    var notes: String { reminder?.notes ?? event?.notes ?? "" }
    var flagged: Bool { reminder?.flagged ?? event?.flagged ?? false }
    var priority: Int { reminder?.priority ?? 0 }
    var dueAt: Date? { reminder?.effectiveDueAt ?? event?.startAt }
    var createdAt: Date { reminder?.createdAt ?? event?.createdAt ?? .distantPast }
    var completed: Bool { reminder?.completed ?? false }
    var urgent: Bool { reminder?.urgent ?? event?.alertMinutes != nil }
    var quadrant: Quadrant { reminder.map(Quadrant.of) ?? event.map(Quadrant.of) ?? .neither }
}

func quadrantSortItems(_ items: [QuadrantItem], sort: QuadrantSort, reverse: Bool, manualOrder: [String]) -> [QuadrantItem] {
    // Old iOS versions stored bare reminder IDs. Keep them working after adopting Android keys.
    func position(_ item: QuadrantItem) -> Int {
        if let i = manualOrder.firstIndex(of: item.key) { return i }
        if let r = item.reminder, let i = manualOrder.firstIndex(of: r.id) { return i }
        return Int.max
    }
    let ordered: [QuadrantItem]
    switch sort {
    case .manual:
        ordered = quadrantStableSorted(items) { position($0) < position($1) }
    case .due:
        ordered = quadrantStableSorted(items) { a, b in
            switch (a.dueAt, b.dueAt) {
            case let (x?, y?): return x < y
            case (.some, .none): return true
            default: return false
            }
        }
    case .created: ordered = quadrantStableSorted(items) { $0.createdAt < $1.createdAt }
    case .title: ordered = quadrantStableSorted(items) { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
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
    var quadrantSourceLists: [ReminderList] { reminderLists }
    var quadrantDefaultListId: String? { reminderLists.first?.id }
    var quadrantClipboardPrefix: String { "glasmio.quadrant.item:" }

    func quadrantItems(showCompleted: Bool, excludedListIds: Set<String>) -> [QuadrantItem] {
        reminderLists.filter { !excludedListIds.contains($0.id) }.flatMap { list in
            list.reminders.filter { showCompleted || !$0.completed }.map { QuadrantItem(listId: list.id, reminder: $0) }
        }
    }

    @discardableResult
    func quadrantAddReminder(title: String, to quadrant: Quadrant, listId: String? = nil) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let target = listId ?? quadrantDefaultListId, list(id: target) != nil else { return false }
        var r = Reminder(title: trimmed)
        if quadrant.isUrgent {
            r.dateEnabled = true; r.timeEnabled = true; r.dueAt = Self.quadrantNextHour()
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
        var r = ref.reminder; r.priority = priority.rawValue
        updateReminder(r, in: ref.listId)
    }
    nonisolated static func quadrantNextHour(after now: Date = Date()) -> Date {
        let cal = Calendar.current
        return cal.dateInterval(of: .hour, for: now)?.end ?? now.addingTimeInterval(3600)
    }
}

struct QuadrantMoveRequest: Identifiable {
    let id = UUID()
    let itemKey: String
    let target: Quadrant
    var reminderId: String? { itemKey.split(separator: ":").last.map(String.init) }
}

@MainActor
final class QuadrantController: ObservableObject {
    private enum Keys {
        static let sort = "quadrant_view.sort"
        static let reverse = "quadrant_view.reverse"
        static let completed = "quadrant_view.completed"
        static let manual = "quadrant_view.manual"
        static let excluded = "quadrant_view.excludedLists"
        static let excludedCalendars = "quadrant_view.excludedCalendars"
    }
    private let defaults: UserDefaults
    @Published var sort: QuadrantSort { didSet { defaults.set(sort.rawValue, forKey: Keys.sort) } }
    @Published var reverse: Bool { didSet { defaults.set(reverse, forKey: Keys.reverse) } }
    @Published var showCompleted: Bool { didSet { defaults.set(showCompleted, forKey: Keys.completed) } }
    @Published private(set) var manualOrder: [String] { didSet { defaults.set(manualOrder, forKey: Keys.manual) } }
    @Published var excludedListIds: Set<String> { didSet { defaults.set(Array(excludedListIds), forKey: Keys.excluded) } }
    @Published var excludedCalendarIds: Set<String> { didSet { defaults.set(Array(excludedCalendarIds), forKey: Keys.excludedCalendars) } }

    @Published var editorMode: ReminderEditorView.Mode?
    @Published var eventEditorMode: CalendarEventEditorView.Mode?
    @Published var deletePrompt: QuadrantItem?
    @Published var schedulePrompt: QuadrantMoveRequest?
    @Published var fallbackPrompt: QuadrantMoveRequest?
    @Published var scheduleRequest: QuadrantMoveRequest?
    @Published var quickAddTarget: Quadrant?
    @Published var quickAddTitle = ""
    @Published var notice: String?
    @Published var printItems: [QuadrantItem]?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        sort = QuadrantSort(rawValue: defaults.string(forKey: Keys.sort) ?? "") ?? .priority
        reverse = defaults.bool(forKey: Keys.reverse)
        showCompleted = defaults.bool(forKey: Keys.completed)
        manualOrder = defaults.stringArray(forKey: Keys.manual) ?? []
        excludedListIds = Set(defaults.stringArray(forKey: Keys.excluded) ?? [])
        excludedCalendarIds = Set(defaults.stringArray(forKey: Keys.excludedCalendars) ?? [])
    }

    func sortedItems(_ reminders: ReminderStore, calendars: CalendarStore) -> [QuadrantItem] {
        let eventItems = calendars.events.filter { event in
            guard let calendar = calendars.calendar(id: event.calendarId) else { return true }
            return calendar.isVisible && !excludedCalendarIds.contains(calendar.id)
        }.map(QuadrantItem.init(event:))
        return quadrantSortItems(reminders.quadrantItems(showCompleted: showCompleted, excludedListIds: excludedListIds) + eventItems,
                                 sort: sort, reverse: reverse, manualOrder: manualOrder)
    }
    func grouped(_ reminders: ReminderStore, calendars: CalendarStore) -> [Quadrant: [QuadrantItem]] {
        Dictionary(grouping: sortedItems(reminders, calendars: calendars), by: \.quadrant)
    }
    func items(in quadrant: Quadrant, reminders: ReminderStore, calendars: CalendarStore) -> [QuadrantItem] {
        sortedItems(reminders, calendars: calendars).filter { $0.quadrant == quadrant }
    }
    func isListIncluded(_ id: String) -> Bool { !excludedListIds.contains(id) }
    func isCalendarIncluded(_ id: String) -> Bool { !excludedCalendarIds.contains(id) }
    func setList(_ id: String, included: Bool) { if included { excludedListIds.remove(id) } else { excludedListIds.insert(id) } }
    func setCalendar(_ id: String, included: Bool) { if included { excludedCalendarIds.remove(id) } else { excludedCalendarIds.insert(id) } }

    func find(_ key: String, reminders: ReminderStore, calendars: CalendarStore) -> QuadrantItem? {
        if let existing = sortedItems(reminders, calendars: calendars).first(where: { $0.key == key }) {
            return existing
        }
        if let payload = CrossScreenDragPayload.read(key) {
            return resolveCrossScreenItem(payload, reminders: reminders, calendars: calendars)
        }
        if key.hasPrefix("r:"), let id = key.split(separator: ":").last.map(String.init),
           let ref = reminders.reminder(id: id) {
            return QuadrantItem(listId: ref.listId, reminder: ref.reminder)
        }
        return nil
    }

    func resolveCrossScreenItem(_ payload: CrossScreenDragPayload, reminders: ReminderStore, calendars: CalendarStore) -> QuadrantItem? {
        if let qKey = payload.quadrantKey,
           let existing = sortedItems(reminders, calendars: calendars).first(where: { $0.key == qKey }) {
            return existing
        }
        switch payload.kind {
        case .reminder:
            guard let ref = reminders.reminder(id: payload.id) else { return nil }
            return QuadrantItem(listId: ref.listId, reminder: ref.reminder)
        case .event:
            guard let event = calendars.events.first(where: { $0.id == payload.id }) else { return nil }
            return QuadrantItem(event: event)
        case .subtask, .section:
            return nil
        }
    }

    /// Moves either kind of source item. Successful moves switch to manual order.
    func move(_ item: QuadrantItem, to target: Quadrant, before: QuadrantItem? = nil,
              reminders: ReminderStore, calendars: CalendarStore) {
        let current = find(item.key, reminders: reminders, calendars: calendars) ?? item
        if let r = current.reminder, let listId = current.listId {
            guard let changed = quadrantReminder(r, movedTo: target) else {
                schedulePrompt = QuadrantMoveRequest(itemKey: item.key, target: target); return
            }
            if changed.urgent, !r.urgent { UrgentAlarms.requestAuthorizationIfNeeded() }
            if changed != r { withAnimation { reminders.updateReminder(changed, in: listId) } }
        } else if var e = current.event {
            guard !calendars.isReadOnly(e) else { notice = String(localized: "Subscribed calendars are read-only."); return }
            let changed = quadrantEvent(e, movedTo: target)
            if changed != e { withAnimation { calendars.saveEvent(changed) } }
        }
        guard before?.key != item.key else { return }
        let keys = sortedItems(reminders, calendars: calendars).map(\.key).filter { $0 != item.key }
        let index = before.flatMap { keys.firstIndex(of: $0.key) } ?? keys.count
        withAnimation { persistOrder(Array(keys[0..<index]) + [item.key] + Array(keys[index...])) }
    }

    func toggleUrgent(_ item: QuadrantItem, reminders: ReminderStore, calendars: CalendarStore) {
        move(item, to: Quadrant.of(important: item.quadrant.isImportant, urgent: !item.quadrant.isUrgent),
             reminders: reminders, calendars: calendars)
    }
    func reorder(in quadrant: Quadrant, from source: IndexSet, to destination: Int, reminders: ReminderStore, calendars: CalendarStore) {
        let all = sortedItems(reminders, calendars: calendars)
        var rows = all.filter { $0.quadrant == quadrant }.map(\.key)
        rows.move(fromOffsets: source, toOffset: destination)
        persistOrder(rows + all.filter { $0.quadrant != quadrant }.map(\.key))
    }
    private func persistOrder(_ keys: [String]) {
        let fresh = Set(keys); var seen = Set<String>()
        manualOrder = (keys + manualOrder.filter { !fresh.contains($0) }).filter { seen.insert($0).inserted }
        sort = .manual; reverse = false
    }

    func acceptSchedulePrompt(_ request: QuadrantMoveRequest) { presentLater { self.scheduleRequest = request } }
    func declineSchedulePrompt(_ request: QuadrantMoveRequest) { presentLater { self.fallbackPrompt = request } }
    func applySchedule(_ request: QuadrantMoveRequest, date: Date, reminders: ReminderStore, calendars: CalendarStore) {
        guard let item = find(request.itemKey, reminders: reminders, calendars: calendars),
              var r = item.reminder, let listId = item.listId else { return }
        r.dateEnabled = true; r.timeEnabled = true; r.dueAt = date; r.urgent = request.target.isUrgent
        if r.urgent { UrgentAlarms.requestAuthorizationIfNeeded() }
        withAnimation { reminders.updateReminder(quadrantReminderAfterSchedule(r, target: request.target), in: listId) }
    }
    func applyFallback(_ request: QuadrantMoveRequest, reminders: ReminderStore, calendars: CalendarStore) {
        guard let item = find(request.itemKey, reminders: reminders, calendars: calendars) else { return }
        move(item, to: Quadrant.of(important: request.target.isImportant, urgent: false), reminders: reminders, calendars: calendars)
    }

    func bulkMove(_ items: [QuadrantItem], to target: Quadrant, reminders: ReminderStore, calendars: CalendarStore) {
        var skipped = 0
        withAnimation { for item in items {
            if item.reminder != nil, let r = item.reminder, let listId = item.listId {
                guard let changed = quadrantReminder(r, movedTo: target) else { skipped += 1; continue }
                if changed.urgent, !r.urgent { UrgentAlarms.requestAuthorizationIfNeeded() }
                if changed != r { reminders.updateReminder(changed, in: listId) }
            } else if let e = item.event, !calendars.isReadOnly(e) {
                calendars.saveEvent(quadrantEvent(e, movedTo: target))
            }
        } }
        if skipped > 0 { notice = String(localized: "\(skipped) reminders were not moved because urgent reminders need a date and time.") }
    }
    func bulkComplete(_ items: [QuadrantItem], reminders: ReminderStore) {
        let rs = items.compactMap(\.reminder)
        let allDone = rs.allSatisfy(\.completed)
        withAnimation { for r in rs { reminders.quadrantSetCompleted(r.id, !allDone) } }
    }
    func bulkFlag(_ items: [QuadrantItem], reminders: ReminderStore, calendars: CalendarStore) {
        let allFlagged = items.allSatisfy(\.flagged)
        withAnimation { for item in items {
            if let r = item.reminder { reminders.quadrantSetFlagged(r.id, !allFlagged) }
            else if var e = item.event, !calendars.isReadOnly(e) { e.flagged = !allFlagged; calendars.saveEvent(e) }
        } }
    }
    func bulkDelete(_ items: [QuadrantItem], reminders: ReminderStore, calendars: CalendarStore) {
        withAnimation { for item in items {
            if let r = item.reminder { reminders.deleteReminder(r.id) }
            else if let e = item.event, !calendars.isReadOnly(e) { calendars.deleteEvent(id: e.id) }
        } }
    }
    func delete(_ item: QuadrantItem, reminders: ReminderStore, calendars: CalendarStore) {
        if let r = item.reminder { reminders.deleteReminder(r.id) }
        else if let e = item.event, !calendars.isReadOnly(e) { calendars.deleteEvent(id: e.id) }
    }

    func beginQuickAdd(_ quadrant: Quadrant) { quickAddTitle = ""; quickAddTarget = quadrant }
    func commitQuickAdd(_ quadrant: Quadrant, reminders: ReminderStore) {
        withAnimation { _ = reminders.quadrantAddReminder(title: quickAddTitle, to: quadrant) }
        quickAddTitle = ""
    }

    func printableText(_ items: [QuadrantItem], reminders: ReminderStore, calendars: CalendarStore) -> String {
        items.map { item in
            let source = item.event.flatMap { calendars.calendar(id: $0.calendarId)?.name }
                ?? item.listId.flatMap { reminders.list(id: $0)?.name } ?? ""
            let date = item.dueAt.map { $0.formatted(date: .abbreviated, time: item.event?.allDay == false ? .shortened : .omitted) } ?? ""
            return [item.title, source, date, item.notes].filter { !$0.isEmpty }.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
    private func presentLater(_ body: @escaping @MainActor () -> Void) {
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(450)); body() }
    }
}
