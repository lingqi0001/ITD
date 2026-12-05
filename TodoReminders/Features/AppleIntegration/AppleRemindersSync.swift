import Combine
import EventKit
import SwiftUI
import UIKit

/// Mirrors Apple Reminders lists into ReminderStore and writes Chrono edits back.
///
/// Every sync compares three values per field group: the last synced baseline, Apple's current
/// value and Chrono's current value. A side that differs from the baseline changed; changes on
/// different fields merge, the same field changed on both sides becomes a conflict for the user.
/// Edits made anywhere in the app (editor, swipe, drag, batch) are picked up the same way, because
/// the comparison runs on the stored data rather than on individual commands.
@MainActor
final class AppleRemindersSync: ObservableObject {
    static let shared = AppleRemindersSync()

    enum Mode: String { case readOnly, twoWay }
    enum RemovalPolicy: String { case strike, recentlyDeleted }
    enum Access { case notDetermined, denied, restricted, writeOnly, full }

    struct CalendarInfo: Identifiable, Equatable {
        var id: String
        var title: String
        var colorArgb: UInt32
        var accountId: String
        var accountTitle: String
        var allowsItemChanges: Bool
        var allowsListChanges: Bool
    }

    struct AccountInfo: Identifiable, Equatable {
        var id: String
        var title: String
        var calendars: [CalendarInfo]
        var canCreateLists: Bool
    }

    // MARK: Published state

    @Published private(set) var access: Access = .notDetermined
    @Published private(set) var accounts: [AccountInfo] = []
    @Published private(set) var isSyncing = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var issues: [AppleSyncIssue] = []

    @Published private(set) var connected: Bool { didSet { defaults.set(connected, forKey: Keys.connected) } }
    @Published var mode: Mode { didSet { defaults.set(mode.rawValue, forKey: Keys.mode); scheduleSync() } }
    @Published var paused: Bool { didSet { defaults.set(paused, forKey: Keys.paused); if !paused { scheduleSync() } } }
    @Published var removalPolicy: RemovalPolicy { didSet { defaults.set(removalPolicy.rawValue, forKey: Keys.removal) } }
    @Published var extraAlerts: Bool {
        didSet {
            defaults.set(extraAlerts, forKey: Keys.extraAlerts)
            store?.rescheduleAll()
        }
    }
    @Published private(set) var hiddenCalendarIds: Set<String> {
        didSet { defaults.set(Array(hiddenCalendarIds), forKey: Keys.hidden) }
    }

    var issueCount: Int { issues.count }

    /// Read by models (any thread): Apple lists are locked while connected read-only.
    nonisolated static var readOnlyMode: Bool {
        let d = UserDefaults.standard
        return d.bool(forKey: "apple.reminders.connected") && d.string(forKey: "apple.reminders.mode") == Mode.readOnly.rawValue
    }

    /// Reminders currently mirrored from Apple Reminders.
    var mirroredItemCount: Int {
        store?.lists.filter(\.isExternal).reduce(0) { $0 + $1.reminders.filter { !$0.externalRemoved }.count } ?? 0
    }

    // MARK: Private

    let eventStore = EKEventStore()
    private weak var store: ReminderStore?
    private let defaults = UserDefaults.standard
    private var state = SyncState()
    private var cancellables: Set<AnyCancellable> = []
    private var pendingSync: Task<Void, Never>?
    private var rerun = false
    private var applyingExternal = false
    private var ekCalendars: [String: EKCalendar] = [:]

    private enum Keys {
        static let connected = "apple.reminders.connected"
        static let mode = "apple.reminders.mode"
        static let paused = "apple.reminders.paused"
        static let removal = "apple.reminders.removalPolicy"
        static let extraAlerts = "apple.reminders.extraAlerts"
        static let hidden = "apple.reminders.hiddenCalendars"
    }

    private static var stateURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("apple-reminders-sync.json")
    }

    private init() {
        let d = UserDefaults.standard
        connected = d.bool(forKey: Keys.connected)
        mode = Mode(rawValue: d.string(forKey: Keys.mode) ?? "") ?? .twoWay
        paused = d.bool(forKey: Keys.paused)
        removalPolicy = RemovalPolicy(rawValue: d.string(forKey: Keys.removal) ?? "") ?? .strike
        extraAlerts = d.bool(forKey: Keys.extraAlerts)
        hiddenCalendarIds = Set(d.stringArray(forKey: Keys.hidden) ?? [])
        loadState()
        refreshAccess()
    }

    /// Called once at launch with the app's reminder store.
    func configure(store: ReminderStore) {
        guard self.store == nil else { return }
        self.store = store
        store.$revision.dropFirst()
            .sink { [weak self] _ in self?.localChanged() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .EKEventStoreChanged, object: eventStore)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.access == .full { self.loadAccounts() }
                self.scheduleSync(after: 0.4)
            }
            .store(in: &cancellables)
        if connected { scheduleSync(after: 0.2) }
    }

    func appBecameActive() {
        refreshAccess()
        if connected { scheduleSync(after: 0.2) }
    }

    // MARK: Access

    func refreshAccess() {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        switch status {
        case .notDetermined: access = .notDetermined
        case .restricted: access = .restricted
        case .denied: access = .denied
        case .writeOnly: access = .writeOnly
        case .fullAccess, .authorized: access = .full
        @unknown default: access = .denied
        }
        if access == .full { loadAccounts() } else { accounts = [] }
    }

    /// Shows the system permission prompt. Returns true when full access was granted.
    @discardableResult
    func requestAccess() async -> Bool {
        var granted = false
        do {
            granted = try await eventStore.requestFullAccessToReminders()
        } catch {
            lastError = error.localizedDescription
        }
        refreshAccess()
        if granted, access != .full {
            eventStore.reset()
            refreshAccess()
            if access != .full {
                access = .full
                loadAccounts()
            }
        } else if access == .full, accounts.isEmpty {
            eventStore.reset()
            loadAccounts()
        }
        return granted || access == .full
    }

    // MARK: Connection

    func connect(mode: Mode, hidden: Set<String>) {
        self.mode = mode
        hiddenCalendarIds = hidden
        paused = false
        connected = true
        scheduleSync(after: 0)
    }

    /// Stops syncing. `keepCopies` turns the mirrored lists into ordinary Chrono lists; otherwise
    /// they are removed from Chrono. Apple Reminders is never changed.
    func disconnect(keepCopies: Bool) {
        pendingSync?.cancel()
        guard let store else { return }
        var lists = store.lists
        if keepCopies {
            for i in lists.indices where lists[i].isExternal {
                lists[i].externalSource = nil
                for j in lists[i].reminders.indices { lists[i].reminders[j].externalRemoved = false }
            }
        } else {
            lists.removeAll(where: \.isExternal)
        }
        commit(lists: lists, deleted: store.recentlyDeleted)
        state = SyncState()
        saveState()
        issues = []
        connected = false
        paused = false
        lastSync = nil
    }

    /// Copies the shown Apple lists into new, independent Chrono lists.
    func importLocalCopy() {
        guard let store else { return }
        var lists = store.lists
        for source in store.lists where source.isExternal {
            var copy = source
            copy.id = UUID().uuidString
            copy.externalSource = nil
            var sectionIds: [String: String] = [:]
            for i in copy.sections.indices {
                let id = UUID().uuidString
                sectionIds[copy.sections[i].id] = id
                copy.sections[i].id = id
            }
            copy.reminders = source.reminders.filter { !$0.externalRemoved }.map { reminder in
                var r = reminder
                r.id = UUID().uuidString
                r.countdownId = nil
                r.sectionId = r.sectionId.flatMap { sectionIds[$0] }
                for k in r.subtasks.indices { r.subtasks[k].id = UUID().uuidString }
                return r
            }
            lists.append(copy)
        }
        commit(lists: lists, deleted: store.recentlyDeleted)
    }

    func setVisible(_ calendarId: String, _ visible: Bool) {
        guard let store else { return }
        if visible {
            hiddenCalendarIds.remove(calendarId)
        } else {
            hiddenCalendarIds.insert(calendarId)
            // Keep the list (and its Chrono-only details) aside until it is shown again.
            var lists = store.lists
            if let index = lists.firstIndex(where: { $0.externalSource?.calendarId == calendarId }) {
                state.stashedLists[calendarId] = lists.remove(at: index)
                saveState()
                commit(lists: lists, deleted: store.recentlyDeleted)
            }
        }
        scheduleSync(after: 0)
    }

    // MARK: Lists on Apple's side

    func createAppleList(name: String, colorArgb: UInt32, accountId: String) throws {
        guard let source = eventStore.sources.first(where: { $0.sourceIdentifier == accountId }) else { throw AppleSyncError.listUnavailable }
        let calendar = EKCalendar(for: .reminder, eventStore: eventStore)
        calendar.title = name
        calendar.cgColor = Self.uiColor(colorArgb).cgColor
        calendar.source = source
        try eventStore.saveCalendar(calendar, commit: true)
        loadAccounts()
        scheduleSync(after: 0)
    }

    /// Deletes the list in Apple Reminders on every device; its reminders go to Recently Deleted here.
    func deleteAppleList(_ calendarId: String) throws {
        guard let calendar = eventStore.calendar(withIdentifier: calendarId) else { throw AppleSyncError.listUnavailable }
        try eventStore.removeCalendar(calendar, commit: true)
        if let listId = store?.lists.first(where: { $0.externalSource?.calendarId == calendarId })?.id {
            applyingExternal = true
            store?.deleteList(id: listId)
            applyingExternal = false
        }
        state.lists.removeValue(forKey: calendarId)
        state.stashedLists.removeValue(forKey: calendarId)
        state.items = state.items.filter { $0.value.calendarId != calendarId }
        saveState()
        loadAccounts()
    }

    // MARK: Items removed in Apple Reminders

    /// Creates the struck-through reminder again in its Apple list, keeping its Chrono details.
    func recreateRemoved(_ reminderId: String) {
        updateReminder(reminderId) { $0.externalRemoved = false }
        scheduleSync(after: 0)
    }

    /// Turns a struck-through reminder into an ordinary Chrono reminder.
    func keepRemovedAsLocal(_ reminderId: String) {
        guard let store, let ref = store.reminder(id: reminderId) else { return }
        let target = store.fallbackLocalListId()
        var lists = store.lists
        guard let from = lists.firstIndex(where: { $0.id == ref.listId }),
              let to = lists.firstIndex(where: { $0.id == target }) else { return }
        var reminder = ref.reminder
        reminder.externalRemoved = false
        reminder.sectionId = nil
        lists[from].reminders.removeAll { $0.id == reminderId }
        lists[to].reminders.append(reminder)
        commit(lists: lists, deleted: store.recentlyDeleted)
    }

    // MARK: Issues

    /// Keeps one side's value for one field of a conflict.
    func resolve(issueId: String, field: AppleReminderFields.Field, useApple: Bool) {
        guard let index = issues.firstIndex(where: { $0.id == issueId }),
              let apple = issues[index].apple else { return }
        let reminderId = issues[index].reminderId
        if var binding = state.items[reminderId] {
            // Moving the baseline to Apple's value turns the remaining difference into a
            // one-sided Chrono change (kept and written back) or none at all.
            binding.baseline.copy(field, from: apple)
            state.items[reminderId] = binding
        }
        if useApple { updateReminder(reminderId) { apple.apply(field, to: &$0) } }
        issues[index].fields.removeAll { $0 == field }
        if issues[index].fields.isEmpty { issues.remove(at: index) }
        state.issues = issues
        saveState()
        scheduleSync(after: 0)
    }

    func retry(issueId: String) {
        issues.removeAll { $0.id == issueId }
        state.issues = issues
        saveState()
        scheduleSync(after: 0)
    }

    /// Drops the Chrono edit that could not be written: the reminder returns to Apple's version,
    /// or, for a reminder Apple never received, moves to a Chrono list.
    func discard(issueId: String) {
        guard let issue = issues.first(where: { $0.id == issueId }) else { return }
        if let binding = state.items[issue.reminderId] {
            updateReminder(issue.reminderId) { reminder in
                for field in AppleReminderFields.Field.allCases { binding.baseline.apply(field, to: &reminder) }
            }
        } else {
            keepRemovedAsLocal(issue.reminderId)
        }
        retry(issueId: issueId)
    }

    // MARK: Scheduling

    private func localChanged() {
        guard !applyingExternal, connected, !paused, mode == .twoWay else { return }
        scheduleSync(after: 1.0)
    }

    func scheduleSync(after delay: TimeInterval = 0.5) {
        guard connected, !paused else { return }
        pendingSync?.cancel()
        pendingSync = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    func syncNow() async {
        guard connected, !paused, let store else { return }
        refreshAccess()
        guard access == .full else { return }
        if isSyncing { rerun = true; return }
        isSyncing = true
        defer {
            isSyncing = false
            if rerun { rerun = false; scheduleSync(after: 0.3) }
        }
        loadAccounts()
        let visible = ekCalendars.values.filter { !hiddenCalendarIds.contains($0.calendarIdentifier) }
        guard let fetched = await fetch(visible) else {
            lastError = String(localized: "Could not read Apple Reminders. Nothing was changed.")
            return
        }
        lastError = nil
        reconcile(fetched, visible: visible, store: store)
        lastSync = Date()
    }

    // MARK: Reading

    private struct Fetched {
        var id: String
        var externalId: String?
        var fields: AppleReminderFields
        var createdAt: Date?
    }

    private func fetch(_ calendars: [EKCalendar]) async -> [Fetched]? {
        guard !calendars.isEmpty else { return [] }
        let predicate = eventStore.predicateForReminders(in: calendars)
        return await withCheckedContinuation { continuation in
            eventStore.fetchReminders(matching: predicate) { reminders in
                let values = reminders?.map { ek in
                    Fetched(id: ek.calendarItemIdentifier,
                            externalId: ek.calendarItemExternalIdentifier,
                            fields: AppleReminderFields(ek: ek),
                            createdAt: ek.creationDate)
                }
                continuation.resume(returning: values)
            }
        }
    }

    private func loadAccounts() {
        let calendars = eventStore.calendars(for: .reminder)
        ekCalendars = Dictionary(calendars.map { ($0.calendarIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        var grouped: [String: AccountInfo] = [:]
        var order: [String] = []
        for calendar in calendars {
            guard let source = calendar.source else { continue }
            let info = Self.info(calendar)
            if grouped[source.sourceIdentifier] == nil {
                order.append(source.sourceIdentifier)
                grouped[source.sourceIdentifier] = AccountInfo(id: source.sourceIdentifier, title: Self.accountTitle(source),
                                                               calendars: [], canCreateLists: source.sourceType != .birthdays && source.sourceType != .subscribed)
            }
            grouped[source.sourceIdentifier]?.calendars.append(info)
        }
        // iCloud first, then the rest in the order Apple lists them.
        accounts = order.compactMap { grouped[$0] }.sorted { a, b in
            (a.title == "iCloud" ? 0 : 1) < (b.title == "iCloud" ? 0 : 1)
        }
    }

    private static func info(_ calendar: EKCalendar) -> CalendarInfo {
        CalendarInfo(id: calendar.calendarIdentifier, title: calendar.title,
                     colorArgb: argb(calendar.cgColor),
                     accountId: calendar.source?.sourceIdentifier ?? "",
                     accountTitle: calendar.source.map(accountTitle) ?? "",
                     allowsItemChanges: calendar.allowsContentModifications,
                     allowsListChanges: calendar.allowsContentModifications && !calendar.isImmutable)
    }

    static func accountTitle(_ source: EKSource) -> String {
        source.sourceType == .local ? String(localized: "On My iPhone") : source.title
    }

    // MARK: Reconcile

    private struct Push {
        enum Kind { case create, update, delete }
        var kind: Kind
        var reminderId: String
        var ekId: String?
        var fields: AppleReminderFields
        var changed: Set<AppleReminderFields.Field>
        var title: String
    }

    private func reconcile(_ fetched: [Fetched], visible: [EKCalendar], store: ReminderStore) {
        var lists = store.lists
        var deleted = store.recentlyDeleted
        var changed = false
        var pushes: [Push] = []
        var listRenames: [(calendarId: String, name: String, colorArgb: UInt32)] = []
        let visibleIds = Set(visible.map(\.calendarIdentifier))
        let blocked = Set(issues.filter { $0.kind == .writeFailed }.map(\.reminderId))

        func writable(_ calendarId: String) -> Bool {
            mode == .twoWay && (ekCalendars[calendarId]?.allowsContentModifications ?? false)
        }

        // 1. Lists. Lists whose calendar disappeared (hidden, account signed out, deleted in
        // Apple) are set aside rather than deleted, so nothing is lost on a temporary gap.
        for index in lists.indices.reversed() {
            guard let source = lists[index].externalSource, !visibleIds.contains(source.calendarId) else { continue }
            state.stashedLists[source.calendarId] = lists.remove(at: index)
            changed = true
        }
        var listIdByCalendar: [String: String] = [:]
        for calendar in visible.sorted(by: { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) {
            let id = calendar.calendarIdentifier
            let info = Self.info(calendar)
            let source = ExternalListSource(calendarId: id, accountId: info.accountId, accountTitle: info.accountTitle,
                                            allowsItemChanges: info.allowsItemChanges, allowsListChanges: info.allowsListChanges)
            var index = lists.firstIndex(where: { $0.externalSource?.calendarId == id })
            if index == nil, let stashed = state.stashedLists.removeValue(forKey: id) {
                lists.append(stashed)
                index = lists.indices.last
                changed = true
            }
            if index == nil {
                if state.lists[id] != nil {
                    // The user deleted this list in Chrono: hide it, never delete anything in Apple.
                    // Showing it again later starts it fresh from Apple's data.
                    hiddenCalendarIds.insert(id)
                    state.lists.removeValue(forKey: id)
                    state.items = state.items.filter { $0.value.calendarId != id }
                    continue
                }
                var list = ReminderList(name: info.title, colorArgb: info.colorArgb, icon: "list.bullet")
                list.externalSource = source
                lists.append(list)
                index = lists.indices.last
                changed = true
            }
            guard let i = index else { continue }
            var list = lists[i]
            let base = state.lists[id] ?? ListBaseline(name: info.title, colorArgb: info.colorArgb)
            var newBase = base
            if info.title != base.name { list.name = info.title; newBase.name = info.title }
            else if list.name != base.name, info.allowsListChanges, mode == .twoWay {
                listRenames.append((id, list.name, list.colorArgb))
            } else { list.name = info.title }
            if info.colorArgb != base.colorArgb { list.colorArgb = info.colorArgb; newBase.colorArgb = info.colorArgb }
            else if list.colorArgb != base.colorArgb, info.allowsListChanges, mode == .twoWay {
                if !listRenames.contains(where: { $0.calendarId == id }) { listRenames.append((id, list.name, list.colorArgb)) }
            } else { list.colorArgb = info.colorArgb }
            if list.externalSource != source { list.externalSource = source }
            if list != lists[i] { lists[i] = list; changed = true }
            state.lists[id] = newBase
            listIdByCalendar[id] = list.id
        }

        func locate(_ reminderId: String) -> (list: Int, item: Int)? {
            for li in lists.indices {
                if let ri = lists[li].reminders.firstIndex(where: { $0.id == reminderId }) { return (li, ri) }
            }
            return nil
        }

        // 2. Reminders Chrono already knows.
        let fetchedById = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let fetchedByExternal = Dictionary(fetched.compactMap { f in f.externalId.map { ($0, f) } }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        for (reminderId, binding) in state.items {
            guard listIdByCalendar[binding.calendarId] != nil else { continue }
            let found = fetchedById[binding.ekId] ?? binding.externalId.flatMap { fetchedByExternal[$0] }
            let local = locate(reminderId)
            guard let apple = found else {
                // Confirm the deletion directly before acting on a missing item.
                let stillThere = eventStore.calendarItem(withIdentifier: binding.ekId) != nil
                if !stillThere, let local, lists[local.list].isExternal {
                    if removalPolicy == .strike {
                        lists[local.list].reminders[local.item].externalRemoved = true
                    } else {
                        let item = lists[local.list].reminders.remove(at: local.item)
                        deleted.removeAll { $0.id == item.id }
                        deleted.insert(DeletedReminder(reminder: item, deletedAt: Date(), originalListId: lists[local.list].id), at: 0)
                    }
                    changed = true
                } else if stillThere, let local {
                    // Moved to a list that is not shown in Chrono.
                    lists[local.list].reminders.remove(at: local.item)
                    changed = true
                }
                state.items.removeValue(forKey: reminderId)
                continue
            }
            seen.insert(apple.id)
            var updatedBinding = binding
            updatedBinding.ekId = apple.id
            updatedBinding.externalId = apple.externalId

            guard let local else {
                // Deleted in Chrono.
                if writable(apple.fields.calendarId) {
                    pushes.append(Push(kind: .delete, reminderId: reminderId, ekId: apple.id, fields: apple.fields, changed: [], title: apple.fields.title))
                } else if let listId = listIdByCalendar[apple.fields.calendarId], let li = lists.firstIndex(where: { $0.id == listId }) {
                    var restored = apple.fields.makeReminder(createdAt: apple.createdAt)
                    restored.id = reminderId
                    lists[li].reminders.append(restored)
                    updatedBinding.baseline = apple.fields
                    updatedBinding.calendarId = apple.fields.calendarId
                    state.items[reminderId] = updatedBinding
                    changed = true
                }
                continue
            }
            guard let localSource = lists[local.list].externalSource else {
                // Moved to a Chrono list: the Apple original goes away (a move, not a copy).
                if writable(binding.calendarId) {
                    pushes.append(Push(kind: .delete, reminderId: reminderId, ekId: apple.id, fields: apple.fields, changed: [], title: apple.fields.title))
                }
                state.items.removeValue(forKey: reminderId)
                continue
            }
            if lists[local.list].reminders[local.item].externalRemoved { continue }

            var reminder = lists[local.list].reminders[local.item]
            let localFields = AppleReminderFields(reminder: reminder, calendarId: localSource.calendarId)
            let base = binding.baseline
            let canWrite = writable(apple.fields.calendarId) && writable(localFields.calendarId) && !blocked.contains(reminderId)
            var merged = base
            var toApple: Set<AppleReminderFields.Field> = []
            var toLocal: Set<AppleReminderFields.Field> = []
            var conflicts: [AppleReminderFields.Field] = []
            var newBase = base
            for field in AppleReminderFields.Field.allCases {
                let appleChanged = !apple.fields.same(field, as: base)
                let localChanged = !localFields.same(field, as: base)
                switch (appleChanged, localChanged) {
                case (false, false):
                    break
                case (true, false):
                    merged.copy(field, from: apple.fields); toLocal.insert(field); newBase.copy(field, from: apple.fields)
                case (false, true):
                    if canWrite {
                        merged.copy(field, from: localFields); toApple.insert(field)
                    } else if !blocked.contains(reminderId) {
                        merged.copy(field, from: apple.fields); toLocal.insert(field)
                    } else {
                        merged.copy(field, from: localFields)
                    }
                case (true, true):
                    if apple.fields.same(field, as: localFields) {
                        merged.copy(field, from: apple.fields); newBase.copy(field, from: apple.fields)
                    } else if canWrite {
                        merged.copy(field, from: localFields); conflicts.append(field)
                    } else {
                        merged.copy(field, from: apple.fields); toLocal.insert(field); newBase.copy(field, from: apple.fields)
                    }
                }
            }
            if !toLocal.isEmpty {
                for field in toLocal { merged.apply(field, to: &reminder) }
                if reminder.completed && !localFields.completed { reminder.completedAt = merged.completedAt ?? Date() }
                if toLocal.contains(.list), let listId = listIdByCalendar[merged.calendarId],
                   let target = lists.firstIndex(where: { $0.id == listId }), target != local.list {
                    reminder.sectionId = nil
                    lists[local.list].reminders.remove(at: local.item)
                    lists[target].reminders.append(reminder)
                } else {
                    lists[local.list].reminders[local.item] = reminder
                }
                changed = true
            }
            updatedBinding.baseline = newBase
            updatedBinding.calendarId = newBase.calendarId
            state.items[reminderId] = updatedBinding
            recordConflicts(reminderId: reminderId, title: reminder.title, fields: conflicts, apple: apple.fields, local: localFields)
            if !toApple.isEmpty {
                pushes.append(Push(kind: .update, reminderId: reminderId, ekId: apple.id, fields: merged, changed: toApple, title: reminder.title))
            }
        }

        // 3. New in Apple Reminders.
        for item in fetched where !seen.contains(item.id) {
            guard let listId = listIdByCalendar[item.fields.calendarId],
                  let li = lists.firstIndex(where: { $0.id == listId }) else { continue }
            let reminder = item.fields.makeReminder(createdAt: item.createdAt)
            lists[li].reminders.append(reminder)
            state.items[reminder.id] = ItemBinding(ekId: item.id, externalId: item.externalId,
                                                   calendarId: item.fields.calendarId, baseline: item.fields)
            changed = true
        }

        // 4. New in Chrono (added to an Apple list, moved into one, or re-created after removal).
        for list in lists {
            guard let source = list.externalSource, writable(source.calendarId) else { continue }
            for reminder in list.reminders where state.items[reminder.id] == nil && !reminder.externalRemoved && !blocked.contains(reminder.id) {
                pushes.append(Push(kind: .create, reminderId: reminder.id, ekId: nil,
                                   fields: AppleReminderFields(reminder: reminder, calendarId: source.calendarId),
                                   changed: Set(AppleReminderFields.Field.allCases), title: reminder.title))
            }
        }

        if changed { commit(lists: lists, deleted: deleted) }
        perform(pushes, listRenames: listRenames)
        saveState()
    }

    private func perform(_ pushes: [Push], listRenames: [(calendarId: String, name: String, colorArgb: UInt32)]) {
        for rename in listRenames {
            guard let calendar = ekCalendars[rename.calendarId] else { continue }
            calendar.title = rename.name
            calendar.cgColor = Self.uiColor(rename.colorArgb).cgColor
            do {
                try eventStore.saveCalendar(calendar, commit: true)
                state.lists[rename.calendarId] = ListBaseline(name: rename.name, colorArgb: rename.colorArgb)
            } catch {
                lastError = error.localizedDescription
            }
        }
        for push in pushes {
            do {
                switch push.kind {
                case .create:
                    guard let calendar = ekCalendars[push.fields.calendarId] else { throw AppleSyncError.listUnavailable }
                    let ek = EKReminder(eventStore: eventStore)
                    ek.calendar = calendar
                    try push.fields.write(push.changed, to: ek, calendars: ekCalendars)
                    try eventStore.save(ek, commit: true)
                    state.items[push.reminderId] = ItemBinding(ekId: ek.calendarItemIdentifier, externalId: ek.calendarItemExternalIdentifier,
                                                               calendarId: push.fields.calendarId, baseline: push.fields)
                case .update:
                    guard let id = push.ekId, let ek = eventStore.calendarItem(withIdentifier: id) as? EKReminder else { throw AppleSyncError.listUnavailable }
                    try push.fields.write(push.changed, to: ek, calendars: ekCalendars)
                    try eventStore.save(ek, commit: true)
                    if var binding = state.items[push.reminderId] {
                        for field in push.changed { binding.baseline.copy(field, from: push.fields) }
                        binding.calendarId = binding.baseline.calendarId
                        state.items[push.reminderId] = binding
                    }
                case .delete:
                    if let id = push.ekId, let ek = eventStore.calendarItem(withIdentifier: id) as? EKReminder {
                        try eventStore.remove(ek, commit: true)
                    }
                    state.items.removeValue(forKey: push.reminderId)
                }
                issues.removeAll { $0.id == AppleSyncIssue.id(.writeFailed, push.reminderId) }
            } catch {
                eventStore.reset()
                let issue = AppleSyncIssue(kind: .writeFailed, reminderId: push.reminderId, title: push.title,
                                           message: error.localizedDescription, fields: Array(push.changed), apple: nil)
                issues.removeAll { $0.id == issue.id }
                issues.append(issue)
            }
        }
        state.issues = issues
    }

    private func recordConflicts(reminderId: String, title: String, fields: [AppleReminderFields.Field], apple: AppleReminderFields, local: AppleReminderFields) {
        let id = AppleSyncIssue.id(.conflict, reminderId)
        guard !fields.isEmpty else {
            if issues.contains(where: { $0.id == id }) { issues.removeAll { $0.id == id }; state.issues = issues }
            return
        }
        let issue = AppleSyncIssue(kind: .conflict, reminderId: reminderId, title: title, message: "",
                                   fields: fields, apple: apple, local: local)
        if let index = issues.firstIndex(where: { $0.id == id }) { issues[index] = issue } else { issues.append(issue) }
        state.issues = issues
    }

    // MARK: Store writes

    private func commit(lists: [ReminderList], deleted: [DeletedReminder]) {
        applyingExternal = true
        store?.applyExternalChanges(lists: lists, recentlyDeleted: deleted)
        applyingExternal = false
    }

    private func updateReminder(_ id: String, _ body: (inout Reminder) -> Void) {
        guard let store else { return }
        var lists = store.lists
        for li in lists.indices {
            if let ri = lists[li].reminders.firstIndex(where: { $0.id == id }) {
                body(&lists[li].reminders[ri])
                commit(lists: lists, deleted: store.recentlyDeleted)
                return
            }
        }
    }

    func listName(forCalendar id: String) -> String {
        accounts.flatMap(\.calendars).first { $0.id == id }?.title ?? String(localized: "List")
    }

    // MARK: Persistence

    private struct ListBaseline: Codable, Equatable {
        var name: String
        var colorArgb: UInt32
    }

    private struct ItemBinding: Codable, Equatable {
        var ekId: String
        var externalId: String?
        var calendarId: String
        var baseline: AppleReminderFields
    }

    private struct SyncState: Codable {
        var version = 1
        var items: [String: ItemBinding] = [:]
        var lists: [String: ListBaseline] = [:]
        var stashedLists: [String: ReminderList] = [:]
        var issues: [AppleSyncIssue] = []
    }

    private func loadState() {
        guard let data = try? Data(contentsOf: Self.stateURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        if let value = try? decoder.decode(SyncState.self, from: data) {
            state = value
            issues = value.issues
        }
    }

    private func saveState() {
        state.issues = issues
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        guard let data = try? encoder.encode(state) else { return }
        try? data.write(to: Self.stateURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: Colors

    static func argb(_ color: CGColor?) -> UInt32 {
        guard let color else { return ListPalette.defaultArgb }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(cgColor: color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return 0xFF00_0000 | byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    static func uiColor(_ argb: UInt32) -> UIColor {
        UIColor(red: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255,
                blue: CGFloat(argb & 0xFF) / 255, alpha: 1)
    }
}

/// Something the user has to look at: the same field changed on both sides, or a write failed.
struct AppleSyncIssue: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case conflict, writeFailed }

    var kind: Kind
    var reminderId: String
    var title: String
    var message: String
    var fields: [AppleReminderFields.Field]
    var apple: AppleReminderFields?
    var local: AppleReminderFields? = nil
    var date: Date = Date()

    var id: String { Self.id(kind, reminderId) }
    static func id(_ kind: Kind, _ reminderId: String) -> String { "\(kind.rawValue):\(reminderId)" }
}
