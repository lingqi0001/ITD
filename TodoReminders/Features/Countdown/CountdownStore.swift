import SwiftUI
import ImageIO
import UIKit

/// A countdown moved to Recently Deleted, matching Android's DeletedCountdownStore wire schema.
struct DeletedCountdown: Codable, Identifiable, Equatable {
    var item: CountdownItem
    var deletedAt: Date
    var linkedReminderIds: [String] = []
    var id: String { item.id }

    init(item: CountdownItem, deletedAt: Date = Date(), linkedReminderIds: [String] = []) {
        self.item = item
        self.deletedAt = deletedAt
        self.linkedReminderIds = linkedReminderIds
    }

    enum CodingKeys: String, CodingKey { case payload, deletedAt, linked }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deletedAt = (try? c.decode(Date.self, forKey: .deletedAt)) ?? Date()
        linkedReminderIds = (try? c.decode([String].self, forKey: .linked)) ?? []
        let payload = try c.decode(String.self, forKey: .payload)
        guard let data = payload.data(using: .utf8) else {
            throw DecodingError.dataCorruptedError(forKey: .payload, in: c, debugDescription: "Invalid UTF-8 countdown payload")
        }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        let decoded = try d.decode(CountdownPayload.self, from: data)
        guard let first = decoded.items.first else {
            throw DecodingError.dataCorruptedError(forKey: .payload, in: c, debugDescription: "Empty countdown payload")
        }
        item = first
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let e = JSONEncoder()
        e.dateEncodingStrategy = BackupJSONCodec.milliseconds
        let payloadData = try e.encode(CountdownPayload(items: [item]))
        let payloadString = String(decoding: payloadData, as: UTF8.self)
        try c.encode(payloadString, forKey: .payload)
        try c.encode(deletedAt, forKey: .deletedAt)
        try c.encode(linkedReminderIds, forKey: .linked)
    }
}

/// Countdowns ("days until" / "days since"). Persists to Documents/countdowns.json in the same
/// JSON shape as Android CountdownStore ({"reminders":[...],"meta":[...]}); the page settings
/// (hidden rows, pinned imported rows, source lists) live in UserDefaults like Android prefs.
@MainActor
final class CountdownStore: ObservableObject {
    @Published private(set) var items: [CountdownItem] = []
    @Published private(set) var deletedCountdowns: [DeletedCountdown] = []
    /// Hidden countdown ids and imported row ids (Android "hidden" set).
    @Published private(set) var hiddenIds: Set<String> = []
    /// Imported rows the user pinned (Android "pinned" set).
    @Published private(set) var pinnedImportedIds: Set<String> = []
    /// Reminder lists excluded from the "From Reminders" section (Android source_lists_off).
    @Published private(set) var excludedListIds: Set<String> = []
    /// Lists mirrored from Apple Reminders that the user turned on (they are off by default).
    @Published private(set) var includedListIds: Set<String> = []
    /// Calendars excluded from the imported source section (Android source_calendars_off).
    @Published private(set) var excludedCalendarIds: Set<String> = []
    /// Calendars explicitly included even when subscriptions/holiday calendars are excluded by default.
    @Published private(set) var includedCalendarIds: Set<String> = []
    /// Calendar events the user chose one by one (e.g. "Add to Reminders Home" → import): always shown as
    /// countdowns, whatever their calendar's filter or the horizon (Android SourceFilter.pinEvent).
    @Published private(set) var pinnedEventIds: Set<String> = []
    /// Rows that begin a new list inside their section (the first row of a section always does). A row
    /// pulled out of a list is a list of its own: it and the row after it both start lists. Per device.
    @Published private(set) var groupStartIds: Set<String> = []
    /// Per-row height in points chosen in edit mode (absent = the row's natural height). Per device.
    @Published private(set) var rowHeights: [String: Int] = [:]
    /// Show hidden rows too (Android "showHidden").
    @Published var showHidden: Bool = false {
        didSet { defaults.set(showHidden, forKey: Keys.showHidden) }
    }

    private let fileURL: URL
    private let deletedFileURL: URL
    private let defaults: UserDefaults
    private var saveTask: Task<Void, Never>?
    private var deletedSaveTask: Task<Void, Never>?

    private enum Keys {
        static let hidden = "countdown.hidden"
        static let pinnedImported = "countdown.pinnedImported"
        static let showHidden = "countdown.showHidden"
        static let listsOff = "countdown.sourceListsOff"
        static let listsOn = "countdown.sourceListsOn"
        static let calendarsOff = "countdown.sourceCalendarsOff"
        static let calendarsOn = "countdown.sourceCalendarsOn"
        static let eventsOn = "countdown.sourceEventsOn"
        static let groupStarts = "countdown.groupStarts"
        static let rowHeights = "countdown.rowHeights"
    }

    /// How far ahead the page looks for dated reminders (Android IMPORT_HORIZON_MILLIS).
    static let importHorizon: TimeInterval = 180 * 24 * 60 * 60

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.fileURL = docs.appendingPathComponent("countdowns.json")
        self.deletedFileURL = docs.appendingPathComponent("deleted_countdowns.json")
        self.defaults = .standard
        hiddenIds = Set(defaults.stringArray(forKey: Keys.hidden) ?? [])
        pinnedImportedIds = Set(defaults.stringArray(forKey: Keys.pinnedImported) ?? [])
        excludedListIds = Set(defaults.stringArray(forKey: Keys.listsOff) ?? [])
        includedListIds = Set(defaults.stringArray(forKey: Keys.listsOn) ?? [])
        excludedCalendarIds = Set(defaults.stringArray(forKey: Keys.calendarsOff) ?? [])
        includedCalendarIds = Set(defaults.stringArray(forKey: Keys.calendarsOn) ?? [])
        pinnedEventIds = Set(defaults.stringArray(forKey: Keys.eventsOn) ?? [])
        groupStartIds = Set(defaults.stringArray(forKey: Keys.groupStarts) ?? [])
        rowHeights = (defaults.dictionary(forKey: Keys.rowHeights) ?? [:]).compactMapValues { $0 as? Int }
        showHidden = defaults.bool(forKey: Keys.showHidden)
        load()
        loadDeleted()
        // Alerts are planned shortly after launch, off the path to the first interactive frame.
        planAlerts(after: 1.5)
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.significantTimeChangeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.planAlerts(after: 1.0) }
            }
        }
    }

    // MARK: - Alerts

    /// iOS keeps only the 64 soonest pending notifications per app, shared with reminders and events, so
    /// only the soonest countdown alerts are scheduled; the rest follow as these fire (re-planned whenever
    /// the app becomes active and after every change). Scheduling all 1000 test countdowns took thousands
    /// of system calls on the main thread at every launch.
    static let alertBudget = 32
    /// What is currently scheduled per countdown id: the reminder as scheduled and its first alert.
    private var scheduledAlerts: [String: (reminder: Reminder, fire: Date)] = [:]
    private var alertsPlannedOnce = false
    private var alertPlanTask: Task<Void, Never>?

    func planAlerts(after delay: Double = 0.3) {
        alertPlanTask?.cancel()
        alertPlanTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.applyAlertPlan()
        }
    }

    private func applyAlertPlan() {
        let now = Date()
        let scheduler = NotificationScheduler.shared
        var upcoming: [(fire: Date, item: CountdownItem)] = []
        var firedIds: Set<String> = []
        for item in items {
            if let fire = scheduler.nextAlertDate(for: item.reminder, now: now) {
                upcoming.append((fire, item))
            } else {
                firedIds.insert(item.id)
            }
        }
        upcoming.sort { $0.fire < $1.fire }
        let chosen = upcoming.prefix(Self.alertBudget)
        let chosenIds = Set(chosen.map { $0.item.id })

        // Dropped out of the budget, deleted, or (first plan after launch) left by a version that
        // scheduled every countdown. A countdown whose alert already fired keeps its delivered banner.
        var stale = Set(scheduledAlerts.keys).subtracting(chosenIds).subtracting(firedIds)
        if !alertsPlannedOnce {
            stale.formUnion(upcoming.map { $0.item.id }.filter { !chosenIds.contains($0) })
            alertsPlannedOnce = true
        }
        scheduler.cancel(Array(stale))

        // Only new or changed alerts are (re)scheduled; unchanged pending ones stay as they are.
        let changed = chosen.filter { entry in
            guard let current = scheduledAlerts[entry.item.id] else { return true }
            return current.reminder != entry.item.reminder || current.fire != entry.fire
        }
        scheduler.scheduleAll(changed.map { $0.item.reminder })

        var next: [String: (reminder: Reminder, fire: Date)] = [:]
        for entry in chosen { next[entry.item.id] = (entry.item.reminder, entry.fire) }
        scheduledAlerts = next
    }

    // MARK: - Queries

    func item(id: String) -> CountdownItem? { items.first { $0.id == id } }

    func isHidden(_ id: String) -> Bool { hiddenIds.contains(id) }

    /// Items the page shows (hidden ones only while Show Hidden Items is on).
    var visibleItems: [CountdownItem] { items.filter { showHidden || !hiddenIds.contains($0.id) } }

    /// Pinned countdowns, in stored order (ended ones stay pinned too, as on Android).
    func pinnedItems() -> [CountdownItem] { visibleItems.filter(\.pinned) }

    /// Unpinned countdowns that still have a future occurrence (or no date), in stored order.
    func upcomingItems(now: Date = Date()) -> [CountdownItem] {
        visibleItems.filter { !$0.pinned && !$0.isEnded(now: now) }
    }

    /// "Days Since": ended countdowns, in stored order (the user can drag them). Never auto-deleted.
    func endedItems(now: Date = Date()) -> [CountdownItem] {
        visibleItems.filter { !$0.pinned && $0.isEnded(now: now) }
    }

    var hasHiddenItems: Bool { !hiddenIds.isEmpty }

    /// Lists mirrored from Apple Reminders are off by default: importing them should not fill Countdown.
    func isListIncluded(_ list: ReminderList) -> Bool {
        if includedListIds.contains(list.id) { return true }
        if excludedListIds.contains(list.id) { return false }
        return !list.isExternal
    }

    /// Subscribed and holiday calendars are off by default, matching Android SourceFilter, and so are
    /// calendars mirrored from Apple Calendar (importing them should not fill Countdown).
    func isCalendarIncluded(_ calendar: EventCalendar) -> Bool {
        if includedCalendarIds.contains(calendar.id) { return true }
        if excludedCalendarIds.contains(calendar.id) { return false }
        return !calendar.isExcludedFromCountdownByDefault && !calendar.isExternal
    }

    /// Upcoming dated, open reminders and calendar events from included sources, soonest first.
    /// Reminders already linked to a countdown are left out (they show inside that countdown).
    func importedItems(
        from lists: [ReminderList],
        events: [CalendarEvent] = [],
        calendars: [EventCalendar] = [],
        now: Date = Date()
    ) -> [CountdownImportedItem] {
        let horizon = now.addingTimeInterval(Self.importHorizon)
        var out: [(Date, CountdownImportedItem)] = []
        for list in lists where !list.isGroup && !list.isSmartList && isListIncluded(list) {
            for r in list.reminders {
                guard !r.completed, r.dateEnabled, r.dueAt != nil, r.countdownId == nil else { continue }
                var copy = r
                copy.id = "\(CountdownImportedItem.idPrefix)r:\(list.id):\(r.id)"
                let id = copy.id
                let item = CountdownItem(
                    reminder: copy,
                    pinned: pinnedImportedIds.contains(id),
                    icon: "checklist",
                    colorArgb: list.colorArgb
                )
                guard let target = item.targetDate(now: now), target <= horizon else { continue }
                if !showHidden && hiddenIds.contains(id) { continue }
                out.append((target, CountdownImportedItem(item: item, source: .reminder(listId: list.id, reminderId: r.id))))
            }
        }
        let calendarById = Dictionary(calendars.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for event in events {
            guard let calendar = calendarById[event.calendarId] else { continue }
            let eventPinned = pinnedEventIds.contains(event.id)
            guard eventPinned || (calendar.isVisible && isCalendarIncluded(calendar)) else { continue }
            var reminder = Reminder(title: event.title)
            reminder.notes = event.notes
            reminder.url = event.url
            reminder.dateEnabled = true
            reminder.timeEnabled = !event.allDay
            reminder.dueAt = event.startAt
            reminder.timeZoneId = event.timeZoneId
            reminder.repeatRule = event.repeatRule
            reminder.id = "\(CountdownImportedItem.idPrefix)e:\(event.id)"
            let item = CountdownItem(
                reminder: reminder,
                icon: "calendar",
                colorArgb: calendar.colorArgb
            )
            guard let target = item.targetDate(now: now), eventPinned || target <= horizon else { continue }
            if !showHidden && hiddenIds.contains(item.id) { continue }
            out.append((target, CountdownImportedItem(item: item, source: .event(eventId: event.id))))
        }
        return out.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// Reminders linked to a countdown (Reminder.countdownId), open first, then by due date.
    func linkedReminders(for countdownId: String, in lists: [ReminderList]) -> [ReminderRef] {
        lists.filter { !$0.isGroup && !$0.isSmartList }
            .flatMap { l in l.reminders.filter { $0.countdownId == countdownId }.map { ReminderRef(listId: l.id, reminder: $0) } }
            .sorted { a, b in
                if a.reminder.completed != b.reminder.completed { return !a.reminder.completed }
                return (a.reminder.dueAt ?? .distantFuture) < (b.reminder.dueAt ?? .distantFuture)
            }
    }

    /// Whole-day distance between today and the target's local day (negative = past).
    nonisolated static func daysUntil(_ target: Date, now: Date = Date(), calendar: Calendar = .current) -> Int {
        let from = calendar.startOfDay(for: now)
        let to = calendar.startOfDay(for: target)
        return calendar.dateComponents([.day], from: from, to: to).day ?? 0
    }

    /// Every local day (start of day in `calendar`) a countdown lands on within `from...to`,
    /// its first date plus repeats. Capped so daily/hourly rules stay cheap (Android countdownOccurrenceDates).
    nonisolated static func occurrenceDays(of item: CountdownItem, from: Date, to: Date, calendar: Calendar = .current) -> Set<Date> {
        let r = item.reminder
        guard r.dateEnabled, let due = r.dueAt, from <= to else { return [] }
        let startDay = calendar.startOfDay(for: from)
        let endDay = calendar.startOfDay(for: to)
        var dayCal = calendar
        // Date-only countdowns retain their target zone; timed countdowns are placed on the
        // local display date, matching Android countdownOccurrenceDates().
        dayCal.timeZone = r.timeEnabled ? calendar.timeZone : r.timeZone
        func dayOf(_ d: Date) -> Date {
            let comps = dayCal.dateComponents([.year, .month, .day], from: d)
            return calendar.date(from: comps).map { calendar.startOfDay(for: $0) } ?? calendar.startOfDay(for: d)
        }
        guard let rule = r.repeatRule, rule.isActive else {
            let d = dayOf(due)
            return (d >= startDay && d <= endDay) ? [d] : []
        }
        var result = Set<Date>()
        let lowerBound = startDay.addingTimeInterval(-86_400)
        guard var cursor = due > lowerBound ? due : RepeatEngine.nextOccurrence(for: r, from: due, now: lowerBound) else {
            return []
        }
        var guardCount = 0
        while guardCount < 1500 {
            guardCount += 1
            let d = dayOf(cursor)
            if d > endDay { break }
            if d >= startDay { result.insert(d) }
            guard let next = RepeatEngine.nextOccurrence(for: r, from: due, now: cursor), next > cursor else { break }
            cursor = next
        }
        return result
    }

    /// The occurrence instant on a local display day, including its repeated wall-clock time.
    /// Android countdownMinuteOnDate() uses this for timed countdown blocks.
    nonisolated static func occurrence(on day: Date, of item: CountdownItem, calendar: Calendar = .current) -> Date? {
        let r = item.reminder
        guard r.dateEnabled, let due = r.dueAt else { return nil }
        let displayDay = calendar.startOfDay(for: day)
        let endDay = calendar.date(byAdding: .day, value: 1, to: displayDay) ?? displayDay
        func displayDate(_ date: Date) -> Date? {
            var source = calendar
            if !r.timeEnabled { source.timeZone = r.timeZone }
            let components = source.dateComponents([.year, .month, .day], from: date)
            return calendar.date(from: components).map(calendar.startOfDay(for:))
        }
        guard let dueDay = displayDate(due) else { return nil }
        guard let rule = r.repeatRule, rule.isActive else {
            return dueDay == displayDay ? due : nil
        }
        let lowerBound = displayDay.addingTimeInterval(-86_400)
        guard var cursor = due > lowerBound ? due : RepeatEngine.nextOccurrence(for: r, from: due, now: lowerBound) else {
            return nil
        }
        var count = 0
        while count < 1500 {
            count += 1
            guard let cursorDay = displayDate(cursor) else { return nil }
            if cursorDay == displayDay { return cursor }
            if cursorDay >= endDay { return nil }
            guard let next = RepeatEngine.nextOccurrence(for: r, from: due, now: cursor), next > cursor else { return nil }
            cursor = next
        }
        return nil
    }

    /// Local day -> countdowns landing on it, for a calendar overlay.
    func countdownsByDay(from: Date, to: Date, calendar: Calendar = .current) -> [Date: [CountdownItem]] {
        var map: [Date: [CountdownItem]] = [:]
        for item in visibleItems {
            for d in Self.occurrenceDays(of: item, from: from, to: to, calendar: calendar) {
                map[d, default: []].append(item)
            }
        }
        return map
    }

    // MARK: - Mutations

    /// Android's BirthdayImportFlow creates yearly, date-only countdowns (not calendar events).
    /// Its duplicate guard is the localized birthday title; retaining that rule also makes a
    /// second import after renaming a contact match Android's resulting data behavior.
    @discardableResult
    func importContactBirthdays(_ birthdays: [ContactBirthday]) -> Int {
        var existingTitles = Set(items.map { $0.reminder.title.trimmingCharacters(in: .whitespacesAndNewlines) })
        var additions: [CountdownItem] = []
        for birthday in birthdays where !existingTitles.contains(birthday.title) {
            var reminder = Reminder(title: birthday.title)
            reminder.dateEnabled = true
            reminder.timeEnabled = false
            reminder.timeZoneId = TimeZone.current.identifier
            let day = birthday.nextDate()
            reminder.dueAt = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: day) ?? day
            var rule = ReminderRepeatRule()
            rule.preset = .yearly
            reminder.repeatRule = rule
            additions.append(CountdownItem(reminder: reminder, icon: "birthday.cake"))
            existingTitles.insert(birthday.title)
        }
        for item in additions { save(item) }
        return additions.count
    }

    /// Adds or replaces a countdown. New ones land in date order among the unpinned ones.
    func save(_ item: CountdownItem) {
        var item = item
        item.reminder.urgent = false
        item.reminder.countdownId = nil
        item.reminder.completed = false
        item.reminder.completedAt = nil
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            items[i] = item
        } else {
            let due = item.reminder.dueAt ?? .distantFuture
            if !item.pinned, let insertAt = items.firstIndex(where: { !$0.pinned && ($0.reminder.dueAt ?? .distantFuture) > due }) {
                items.insert(item, at: insertAt)
            } else if item.pinned, let firstUnpinned = items.firstIndex(where: { !$0.pinned }) {
                items.insert(item, at: firstUnpinned)
            } else {
                items.append(item)
            }
        }
        persist()
        planAlerts()
    }

    var visibleDeletedCountdowns: [DeletedCountdown] {
        let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        return deletedCountdowns.filter { $0.deletedAt > cutoff }
    }

    /// Moves a countdown to Recently Deleted, retaining its cover photo and linked reminder ids.
    func delete(id: String, linkedReminderIds: [String] = []) {
        guard let victim = item(id: id) else { return }
        items.removeAll { $0.id == id }
        if hiddenIds.remove(id) != nil { saveSet(hiddenIds, Keys.hidden) }
        deletedCountdowns.removeAll { $0.id == id }
        deletedCountdowns.insert(DeletedCountdown(item: victim, deletedAt: Date(), linkedReminderIds: linkedReminderIds), at: 0)
        persist()
        persistDeleted()
        NotificationScheduler.shared.cancel([id])
        scheduledAlerts.removeValue(forKey: id)
        planAlerts()
    }

    func recoverDeletedCountdown(id: String, in reminderStore: ReminderStore?) {
        guard let idx = deletedCountdowns.firstIndex(where: { $0.id == id }) else { return }
        let entry = deletedCountdowns.remove(at: idx)
        persistDeleted()
        save(entry.item)
        if let reminderStore {
            for rId in entry.linkedReminderIds {
                if let ref = reminderStore.reminder(id: rId), ref.reminder.countdownId == nil {
                    var r = ref.reminder
                    r.countdownId = entry.item.id
                    reminderStore.updateReminder(r, in: ref.listId)
                }
            }
        }
    }

    func permanentlyDeleteCountdown(id: String) {
        guard let idx = deletedCountdowns.firstIndex(where: { $0.id == id }) else { return }
        let victim = deletedCountdowns.remove(at: idx)
        persistDeleted()
        deleteCoverIfUnused(victim.item.imagePath)
    }

    func recoverAllDeletedCountdowns(in reminderStore: ReminderStore?) {
        let ids = visibleDeletedCountdowns.map(\.id)
        for id in ids { recoverDeletedCountdown(id: id, in: reminderStore) }
    }

    func clearDeletedCountdowns() {
        let removed = deletedCountdowns
        deletedCountdowns = []
        persistDeleted()
        for d in removed { deleteCoverIfUnused(d.item.imagePath) }
    }

    func restoreDeletedCountdowns(_ next: [DeletedCountdown]) {
        deletedCountdowns = next
        persistDeleted()
    }

    private func deleteCoverIfUnused(_ path: String?) {
        guard let path else { return }
        let usedInActive = items.contains { $0.imagePath == path }
        let usedInDeleted = deletedCountdowns.contains { $0.item.imagePath == path }
        if !usedInActive && !usedInDeleted {
            CountdownCoverStore.deleteFile(path)
        }
    }

    /// Clears `countdownId` on reminders that pointed at a deleted countdown.
    func unlinkReminders(from countdownId: String, in reminderStore: ReminderStore) {
        for ref in linkedReminders(for: countdownId, in: reminderStore.lists) {
            var r = ref.reminder
            r.countdownId = nil
            reminderStore.updateReminder(r, in: ref.listId)
        }
    }

    /// Newly pinned go to the end of the pinned block; unpinned go to the top of the rest.
    func togglePin(id: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var updated = items.remove(at: idx)
        updated.pinned.toggle()
        let insertAt = items.firstIndex(where: { !$0.pinned }) ?? items.count
        items.insert(updated, at: insertAt)
        persist()
    }

    /// Reorders the rows of one section. `sectionIds` is the section's current order; the moved
    /// rows take the same storage slots, so rows outside the section keep their place.
    func move(sectionIds: [String], from source: IndexSet, to destination: Int) {
        var reordered = sectionIds
        reordered.move(fromOffsets: source, toOffset: destination)
        let slots = items.indices.filter { sectionIds.contains(items[$0].id) }
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard slots.count == reordered.count else { return }
        for (slot, id) in zip(slots, reordered) {
            if let item = byId[id] { items[slot] = item }
        }
        persist()
    }

    func setGroupStarts(_ ids: Set<String>) {
        guard ids != groupStartIds else { return }
        groupStartIds = ids
        saveSet(ids, Keys.groupStarts)
    }

    func rowHeight(_ id: String) -> CGFloat? { rowHeights[id].map { CGFloat($0) } }

    /// nil goes back to the row's natural height.
    func setRowHeight(_ id: String, _ height: CGFloat?) {
        let value = height.map { Int($0.rounded()) }
        guard rowHeights[id] != value else { return }
        rowHeights[id] = value
        defaults.set(rowHeights, forKey: Keys.rowHeights)
    }

    /// Reorder a local countdown and adopt the destination row's pinned state in one write.
    func moveActiveCountdown(_ id: String, beside target: String, after: Bool) {
        guard id != target, let source = items.firstIndex(where: { $0.id == id }),
              let destination = items.firstIndex(where: { $0.id == target }) else { return }
        var updated = items
        var moving = updated.remove(at: source)
        let targetIndex = destination - (source < destination ? 1 : 0)
        moving.pinned = updated[targetIndex].pinned
        updated.insert(moving, at: targetIndex + (after ? 1 : 0))
        items = updated
        persist()
    }

    func toggleHidden(id: String) {
        if hiddenIds.contains(id) { hiddenIds.remove(id) } else { hiddenIds.insert(id) }
        saveSet(hiddenIds, Keys.hidden)
    }

    func toggleImportedPin(id: String) {
        if pinnedImportedIds.contains(id) { pinnedImportedIds.remove(id) } else { pinnedImportedIds.insert(id) }
        saveSet(pinnedImportedIds, Keys.pinnedImported)
    }

    func isEventPinned(_ eventId: String) -> Bool { pinnedEventIds.contains(eventId) }

    /// Imports one calendar event into Countdowns (only on the user's explicit choice).
    func pinEvent(_ eventId: String) {
        guard pinnedEventIds.insert(eventId).inserted else { return }
        saveSet(pinnedEventIds, Keys.eventsOn)
    }

    func toggleListIncluded(_ list: ReminderList) {
        let shouldInclude = !isListIncluded(list)
        includedListIds.remove(list.id)
        excludedListIds.remove(list.id)
        if shouldInclude {
            includedListIds.insert(list.id)
        } else {
            excludedListIds.insert(list.id)
        }
        saveSet(excludedListIds, Keys.listsOff)
        saveSet(includedListIds, Keys.listsOn)
    }

    func toggleCalendarIncluded(_ calendar: EventCalendar) {
        let shouldInclude = !isCalendarIncluded(calendar)
        includedCalendarIds.remove(calendar.id)
        excludedCalendarIds.remove(calendar.id)
        if shouldInclude {
            includedCalendarIds.insert(calendar.id)
        } else {
            excludedCalendarIds.insert(calendar.id)
        }
        saveSet(excludedCalendarIds, Keys.calendarsOff)
        saveSet(includedCalendarIds, Keys.calendarsOn)
    }

    /// Turns a calendar off for Countdown unless the user already chose for it (new users' course calendar).
    func excludeCalendarByDefault(_ calendarId: String) {
        guard !includedCalendarIds.contains(calendarId), !excludedCalendarIds.contains(calendarId) else { return }
        excludedCalendarIds.insert(calendarId)
        saveSet(excludedCalendarIds, Keys.calendarsOff)
    }

    // MARK: - Backup / interchange

    /// The countdowns.json payload (same JSON as Android CountdownStore.serializeItems()).
    func exportData() -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return try? encoder.encode(CountdownPayload(items: items))
    }

    /// Replaces every countdown with a payload exported by Android or iOS. Returns false when unreadable.
    @discardableResult
    func importData(_ data: Data) -> Bool {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let payload = try? decoder.decode(CountdownPayload.self, from: data) else { return false }
        NotificationScheduler.shared.cancel(items.map(\.id))
        scheduledAlerts = [:]
        items = payload.items
        persist()
        planAlerts()
        return true
    }

    // MARK: - Persistence

    private func saveSet(_ set: Set<String>, _ key: String) {
        defaults.set(Array(set).sorted(), forKey: key)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        if let payload = try? decoder.decode(CountdownPayload.self, from: data) {
            items = payload.items
        } else {
            // Keep the unreadable payload: the next save would otherwise overwrite it with [].
            let backup = fileURL.deletingPathExtension().appendingPathExtension("corrupt.json")
            if !FileManager.default.fileExists(atPath: backup.path) {
                try? FileManager.default.copyItem(at: fileURL, to: backup)
            }
            items = []
        }
    }

    private func persist() {
        let snapshot = CountdownPayload(items: items)
        let url = fileURL
        saveTask?.cancel()
        saveTask = Task.detached(priority: .utility) {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .millisecondsSince1970
            guard let data = try? encoder.encode(snapshot), !Task.isCancelled else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    private func loadDeleted() {
        guard let data = try? Data(contentsOf: deletedFileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        if let decoded = try? decoder.decode([DeletedCountdown].self, from: data) {
            deletedCountdowns = decoded
        }
    }

    private func persistDeleted() {
        let snapshot = deletedCountdowns
        let url = deletedFileURL
        deletedSaveTask?.cancel()
        deletedSaveTask = Task.detached(priority: .utility) {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .millisecondsSince1970
            guard let data = try? encoder.encode(snapshot), !Task.isCancelled else { return }
            try? data.write(to: url, options: .atomic)
        }
    }
}

private extension EventCalendar {
    /// Mirrors Android `TodoCalendar.isExcludedByDefault()` for countdown source filtering.
    var isExcludedFromCountdownByDefault: Bool {
        let holidayWords = ["holiday", "holidays"] + MatchTerms.holidayWordsCJK
        return isSubscription || holidayWords.contains { name.localizedCaseInsensitiveContains($0) }
    }
}

// MARK: - Cover photos

/// Cover photos copied into Documents/countdown_covers, plus a small decoded-image cache.
enum CountdownCoverStore {
    private static let cache = NSCache<NSString, UIImage>()

    static var directory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("countdown_covers", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// Writes picked image data as a JPEG and returns its absolute path.
    static func save(imageData: Data) -> String? {
        guard let image = UIImage(data: imageData) else { return nil }
        let data = image.jpegData(compressionQuality: 0.9) ?? imageData
        let url = directory.appendingPathComponent("countdown_\(UUID().uuidString).jpg")
        do {
            try data.write(to: url, options: .atomic)
            return url.path
        } catch {
            return nil
        }
    }

    /// The file for a stored path. Absolute paths change when the app container moves
    /// (reinstall / restore), so fall back to the same file name inside the covers folder.
    static func url(for path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
        let fallback = directory.appendingPathComponent((path as NSString).lastPathComponent)
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }

    /// Returns a cached cover thumbnail without performing disk I/O.
    static func cachedImage(for path: String?, maxPixel: Int = 1400) -> UIImage? {
        guard let url = url(for: path) else { return nil }
        return cache.object(forKey: "\(url.path)@\(maxPixel)" as NSString)
    }

    /// Decoded, downsampled cover (longest side <= maxPixel), cached.
    static func image(for path: String?, maxPixel: Int = 1400) -> UIImage? {
        guard let url = url(for: path) else { return nil }
        let key = "\(url.path)@\(maxPixel)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let decoded = decodeThumbnail(at: url, maxPixel: maxPixel) else { return nil }
        cache.setObject(decoded, forKey: key)
        return decoded
    }

    /// Decodes a downsampled cover off the main thread, returning any cached image immediately.
    static func loadImage(for path: String?, maxPixel: Int = 1400) async -> UIImage? {
        guard let url = url(for: path) else { return nil }
        let key = "\(url.path)@\(maxPixel)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
            decodeThumbnail(at: url, maxPixel: maxPixel)
        }.value
        if let decoded {
            cache.setObject(decoded, forKey: key)
        }
        return decoded
    }

    private nonisolated static func decodeThumbnail(at url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        let decoded = DiagLog.shared.measure("cover.decode", "\(maxPixel)px \(url.lastPathComponent)") {
            CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        return decoded.map(UIImage.init(cgImage:))
    }

    static func deleteFile(_ path: String) {
        guard let url = url(for: path), url.path.hasPrefix(directory.path) else { return }
        try? FileManager.default.removeItem(at: url)
        cache.removeAllObjects()
        autoColorCache.removeAll()
    }

    /// "Automatic" color source: the cover photo's dominant color as opaque ARGB, nil without a photo.
    /// Cached per path (a small 120 px decode), since rows and widgets ask on every render.
    private static var autoColorCache: [String: UInt32?] = [:]

    static func autoArgb(for path: String?) -> UInt32? {
        guard let path, !path.isEmpty else { return nil }
        if let hit = autoColorCache[path] { return hit }
        let argb = image(for: path, maxPixel: 120)?.dominantCoverColor
            .map { CountdownPalette.argb(of: $0) | 0xFF00_0000 }
        autoColorCache[path] = argb
        return argb
    }
}
