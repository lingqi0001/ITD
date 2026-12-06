import Combine
import EventKit
import SwiftUI
import UIKit

/// Mirrors Apple Calendar into CalendarStore and writes Chrono edits back.
///
/// Works like AppleRemindersSync (three-way merge per field group against the last synced
/// baseline). Apple's repeating events are mirrored as single occurrences inside a window around
/// today, so Apple's exceptions and detached occurrences stay exact; an edit to one occurrence is
/// written to that occurrence only unless the editor asked for a wider span.
@MainActor
final class AppleCalendarSync: ObservableObject {
    static let shared = AppleCalendarSync()

    typealias Mode = AppleRemindersSync.Mode
    typealias RemovalPolicy = AppleRemindersSync.RemovalPolicy
    typealias Access = AppleRemindersSync.Access
    typealias CalendarInfo = AppleRemindersSync.CalendarInfo
    typealias AccountInfo = AppleRemindersSync.AccountInfo

    /// How far an edit to a repeating occurrence reaches.
    enum Span { case thisEvent, futureEvents }

    // MARK: Published state

    @Published private(set) var access: Access = .notDetermined
    @Published private(set) var accounts: [AccountInfo] = []
    @Published private(set) var isSyncing = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var issues: [AppleEventIssue] = []

    @Published private(set) var connected: Bool { didSet { defaults.set(connected, forKey: Keys.connected) } }
    @Published var mode: Mode { didSet { defaults.set(mode.rawValue, forKey: Keys.mode); scheduleSync() } }
    @Published var paused: Bool { didSet { defaults.set(paused, forKey: Keys.paused); if !paused { scheduleSync() } } }
    @Published var removalPolicy: RemovalPolicy { didSet { defaults.set(removalPolicy.rawValue, forKey: Keys.removal) } }
    @Published var extraAlerts: Bool {
        didSet {
            defaults.set(extraAlerts, forKey: Keys.extraAlerts)
            store?.refreshAlerts()
        }
    }
    @Published private(set) var hiddenCalendarIds: Set<String> {
        didSet { defaults.set(Array(hiddenCalendarIds), forKey: Keys.hidden) }
    }

    /// Read by CalendarStore (any thread) to lock Apple calendars while connected read-only.
    nonisolated static var readOnlyMode: Bool {
        let d = UserDefaults.standard
        return d.bool(forKey: Keys.connected) && d.string(forKey: Keys.mode) == Mode.readOnly.rawValue
    }

    nonisolated static var extraAlertsEnabled: Bool { UserDefaults.standard.bool(forKey: Keys.extraAlerts) }

    // MARK: Private

    let eventStore = EKEventStore()
    private var lastRequestGranted: Bool?
    private weak var store: CalendarStore?
    private let defaults = UserDefaults.standard
    private var state = SyncState()
    private var cancellables: Set<AnyCancellable> = []
    private var pendingSync: Task<Void, Never>?
    private var rerun = false
    private var applyingExternal = false
    private var ekCalendars: [String: EKCalendar] = [:]
    /// Spans chosen in the editor for the next write of an event (by Chrono event id).
    private var pendingSpans: [String: Span] = [:]

    private enum Keys {
        static let connected = "apple.calendar.connected"
        static let mode = "apple.calendar.mode"
        static let paused = "apple.calendar.paused"
        static let removal = "apple.calendar.removalPolicy"
        static let extraAlerts = "apple.calendar.extraAlerts"
        static let hidden = "apple.calendar.hiddenCalendars"
    }

    /// Occurrences are mirrored from this many days back to this many days ahead.
    private static let pastDays = 180
    private static let futureDays = 400

    private static var stateURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("apple-calendar-sync.json")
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

    var issueCount: Int { issues.count }

    func configure(store: CalendarStore) {
        guard self.store == nil else { return }
        self.store = store
        // Do not expire the request result when a permission dialog makes the
        // app inactive; expire it when leaving for Settings or another app.
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.lastRequestGranted = nil }
            .store(in: &cancellables)
        store.$events.dropFirst().map { _ in () }
            .merge(with: store.$calendars.dropFirst().map { _ in () })
            .sink { [weak self] in self?.localChanged() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .EKEventStoreChanged, object: eventStore)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.access == .full { self.loadAccounts() }
                self.scheduleSync(after: 0.4)
            }
            .store(in: &cancellables)
        if connected { scheduleSync(after: 0.3) }
    }

    func appBecameActive() {
        refreshAccess()
        if connected { scheduleSync(after: 0.3) }
    }

    // MARK: Access

    func refreshAccess() {
        let systemAccess: Access
        switch EKEventStore.authorizationStatus(for: .event) {
        case .notDetermined: systemAccess = .notDetermined
        case .restricted: systemAccess = .restricted
        case .denied: systemAccess = .denied
        case .writeOnly: systemAccess = .writeOnly
        case .fullAccess, .authorized: systemAccess = .full
        @unknown default: systemAccess = .denied
        }
        access = systemAccess.resolving(requestGranted: lastRequestGranted)
        if systemAccess == .full || systemAccess == .restricted { lastRequestGranted = nil }
        if access == .full { loadAccounts() } else { accounts = [] }
    }

    @discardableResult
    func requestAccess() async -> Bool {
        lastError = nil
        do {
            lastRequestGranted = try await eventStore.requestFullAccessToEvents()
            if lastRequestGranted == true { eventStore.reset() }
        } catch {
            lastError = error.localizedDescription
        }
        refreshAccess()
        return access == .full
    }

    // MARK: Connection

    func connect(mode: Mode, hidden: Set<String>) {
        self.mode = mode
        hiddenCalendarIds = hidden
        paused = false
        connected = true
        store?.refreshAlerts()
        scheduleSync(after: 0)
    }

    /// Stops syncing. `keepCopies` turns the mirrors into ordinary Chrono calendars and events.
    /// Apple Calendar itself is never changed.
    func disconnect(keepCopies: Bool) {
        pendingSync?.cancel()
        guard let store else { return }
        var calendars = store.calendars
        var events = store.events
        let mirrored = Set(calendars.filter(\.isExternal).map(\.id))
        if keepCopies {
            for i in calendars.indices where calendars[i].isExternal { calendars[i].externalSource = nil }
            events.removeAll { $0.external?.removed == true }
            for i in events.indices { events[i].external = nil }
        } else {
            calendars.removeAll(where: \.isExternal)
            events.removeAll { mirrored.contains($0.calendarId) || $0.external != nil }
        }
        commit(calendars: calendars, events: events, deleted: store.deletedEvents)
        state = SyncState()
        saveState()
        issues = []
        connected = false
        paused = false
        lastSync = nil
        store.refreshAlerts()
    }

    /// Copies the shown Apple calendars into new, independent Chrono calendars.
    func importLocalCopy() {
        guard let store else { return }
        var calendars = store.calendars
        var events = store.events
        for source in store.calendars where source.isExternal {
            var copy = source
            copy.id = UUID().uuidString
            copy.externalSource = nil
            calendars.append(copy)
            for event in store.events where event.calendarId == source.id && event.external?.removed != true {
                var e = event
                e.id = UUID().uuidString
                e.calendarId = copy.id
                e.external = nil
                e.countdownId = nil
                events.append(e)
            }
        }
        commit(calendars: calendars, events: events, deleted: store.deletedEvents)
    }

    func setVisible(_ calendarId: String, _ visible: Bool) {
        guard let store else { return }
        if visible {
            hiddenCalendarIds.remove(calendarId)
        } else {
            hiddenCalendarIds.insert(calendarId)
            var calendars = store.calendars
            var events = store.events
            if let index = calendars.firstIndex(where: { $0.externalSource?.calendarId == calendarId }) {
                let calendar = calendars.remove(at: index)
                state.stashed[calendarId] = Stash(calendar: calendar, events: events.filter { $0.calendarId == calendar.id })
                events.removeAll { $0.calendarId == calendar.id }
                saveState()
                commit(calendars: calendars, events: events, deleted: store.deletedEvents)
            }
        }
        scheduleSync(after: 0)
    }

    /// The editor calls this before saving or deleting an occurrence of a repeating Apple event.
    func setSpan(_ span: Span, forEvent eventId: String) {
        pendingSpans[eventId] = span
    }

    // MARK: Repeating Apple events

    /// How far a save or delete of one occurrence of a repeating Apple event reaches.
    enum Scope { case thisEvent, futureEvents, series }

    /// Saves an edited occurrence of a repeating Apple event.
    func save(_ event: CalendarEvent, scope: Scope, in store: CalendarStore) {
        switch scope {
        case .thisEvent:
            pendingSpans[event.id] = .thisEvent
        case .futureEvents:
            pendingSpans[event.id] = .futureEvents
        case .series:
            do { try writeSeries(event, store: store) } catch { lastError = error.localizedDescription }
        }
        store.saveEvent(event)
    }

    /// Deletes one occurrence, it and the ones after it, or the whole series.
    func delete(eventId: String, scope: Scope, in store: CalendarStore) {
        guard let event = store.event(id: eventId), let link = event.external else {
            store.deleteEvent(id: eventId)
            return
        }
        switch scope {
        case .thisEvent:
            pendingSpans[eventId] = .thisEvent
            store.deleteEvent(id: eventId)
        case .futureEvents:
            pendingSpans[eventId] = .futureEvents
            store.deleteEvent(id: eventId)
            let later = store.events.filter { $0.external?.seriesId == link.seriesId && ($0.external?.occurrenceDate ?? .distantPast) > link.occurrenceDate }
            if !later.isEmpty {
                let ids = Set(later.map(\.id))
                commit(calendars: store.calendars, events: store.events.filter { !ids.contains($0.id) }, deleted: store.deletedEvents)
            }
        case .series:
            do {
                if let first = eventStore.event(withIdentifier: link.seriesId) {
                    try eventStore.remove(first, span: .futureEvents, commit: true)
                }
                store.deleteEvent(id: eventId)
                let ids = Set(store.events.filter { $0.external?.seriesId == link.seriesId }.map(\.id))
                for id in ids.union([eventId]) { state.items.removeValue(forKey: id) }
                saveState()
                if !ids.isEmpty {
                    commit(calendars: store.calendars, events: store.events.filter { !ids.contains($0.id) }, deleted: store.deletedEvents)
                }
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    /// Writes the fields edited on one occurrence to the whole series (through its first
    /// occurrence; a time change moves every occurrence by the same amount).
    private func writeSeries(_ event: CalendarEvent, store: CalendarStore) throws {
        guard mode == .twoWay, let binding = state.items[event.id],
              let appleId = store.calendar(id: event.calendarId)?.externalSource?.calendarId,
              let first = eventStore.event(withIdentifier: binding.seriesId) else { throw AppleSyncError.listUnavailable }
        var local = AppleEventFields(event: event, calendarId: appleId)
        let changed = Set(AppleEventFields.Field.allCases.filter { !local.same($0, as: binding.baseline) })
        guard !changed.isEmpty else { return }
        if changed.contains(.time), let firstStart = first.startDate {
            let delta = local.startAt.timeIntervalSince(binding.baseline.startAt)
            let duration = local.endAt.timeIntervalSince(local.startAt)
            var start = firstStart.addingTimeInterval(delta)
            if local.allDay { start = Calendar.current.startOfDay(for: start) }
            local.startAt = start
            local.endAt = start.addingTimeInterval(duration)
        }
        try local.write(changed, to: first, calendars: ekCalendars)
        try eventStore.save(first, span: .futureEvents, commit: true)
    }

    // MARK: Calendars on Apple's side

    func createAppleCalendar(name: String, colorArgb: UInt32, accountId: String) throws {
        guard let source = eventStore.sources.first(where: { $0.sourceIdentifier == accountId }) else { throw AppleSyncError.listUnavailable }
        let calendar = EKCalendar(for: .event, eventStore: eventStore)
        calendar.title = name
        calendar.cgColor = AppleRemindersSync.uiColor(colorArgb).cgColor
        calendar.source = source
        try eventStore.saveCalendar(calendar, commit: true)
        loadAccounts()
        scheduleSync(after: 0)
    }

    func deleteAppleCalendar(_ calendarId: String) throws {
        guard let calendar = eventStore.calendar(withIdentifier: calendarId) else { throw AppleSyncError.listUnavailable }
        try eventStore.removeCalendar(calendar, commit: true)
        if let store, let local = store.calendars.first(where: { $0.externalSource?.calendarId == calendarId }) {
            let calendars = store.calendars.filter { $0.id != local.id }
            let events = store.events.filter { $0.calendarId != local.id }
            commit(calendars: calendars, events: events, deleted: store.deletedEvents)
        }
        state.calendars.removeValue(forKey: calendarId)
        state.stashed.removeValue(forKey: calendarId)
        state.items = state.items.filter { $0.value.calendarId != calendarId }
        saveState()
        loadAccounts()
    }

    // MARK: Events removed in Apple Calendar

    func recreateRemoved(_ eventId: String) {
        updateEvent(eventId) { $0.external = nil }
        scheduleSync(after: 0)
    }

    func keepRemovedAsLocal(_ eventId: String) {
        guard let store, let target = store.calendars.first(where: { !$0.isExternal && !$0.isSubscription }) else { return }
        updateEvent(eventId) { e in
            e.external = nil
            e.calendarId = target.id
        }
    }

    // MARK: Issues

    func resolve(issueId: String, field: AppleEventFields.Field, useApple: Bool) {
        guard let index = issues.firstIndex(where: { $0.id == issueId }), let apple = issues[index].apple else { return }
        let eventId = issues[index].eventId
        if var binding = state.items[eventId] {
            binding.baseline.copy(field, from: apple)
            state.items[eventId] = binding
        }
        if useApple {
            let chronoCalendar = chronoCalendarId(forApple: apple.calendarId)
            updateEvent(eventId) { e in
                apple.apply(field, to: &e)
                if field == .calendar, let chronoCalendar { e.calendarId = chronoCalendar }
            }
        }
        issues[index].fields.removeAll { $0 == field }
        if issues[index].fields.isEmpty { issues.remove(at: index) }
        saveState()
        scheduleSync(after: 0)
    }

    func retry(issueId: String) {
        issues.removeAll { $0.id == issueId }
        saveState()
        scheduleSync(after: 0)
    }

    func discard(issueId: String) {
        guard let issue = issues.first(where: { $0.id == issueId }) else { return }
        if let binding = state.items[issue.eventId] {
            let chronoCalendar = chronoCalendarId(forApple: binding.baseline.calendarId)
            updateEvent(issue.eventId) { e in
                for field in AppleEventFields.Field.allCases { binding.baseline.apply(field, to: &e) }
                if let chronoCalendar { e.calendarId = chronoCalendar }
            }
        } else {
            keepRemovedAsLocal(issue.eventId)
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
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let window = (start: cal.date(byAdding: .day, value: -Self.pastDays, to: today) ?? today,
                      end: cal.date(byAdding: .day, value: Self.futureDays, to: today) ?? today)
        let fetched = await fetch(visible, window: window)
        lastError = nil
        reconcile(fetched, visible: visible, window: window, store: store)
        lastSync = Date()
    }

    // MARK: Reading

    private struct Fetched {
        var key: String
        var ek: EKEvent
        var fields: AppleEventFields
        var link: ExternalEventLink
    }

    private struct FetchRequest: @unchecked Sendable {
        let store: EKEventStore
        let predicate: NSPredicate
    }

    private final class FetchResult: @unchecked Sendable {
        let fetched: [Fetched]
        init(_ fetched: [Fetched]) { self.fetched = fetched }
    }

    private func fetch(_ calendars: [EKCalendar], window: (start: Date, end: Date)) async -> [Fetched] {
        guard !calendars.isEmpty else { return [] }
        let request = FetchRequest(store: eventStore,
                                   predicate: eventStore.predicateForEvents(withStart: window.start, end: window.end, calendars: calendars))
        // Events Chrono writes from its own features are not mirrored back.
        let exported = AppleCalendarExport.shared.exportedEventIds
        // Reading every field of every event (hundreds of them, each property a lookup in EventKit) runs
        // with the fetch, off the main thread; the main thread only gets the finished values.
        let result = await Task.detached(priority: .userInitiated) {
            let events = request.store.events(matching: request.predicate)
            return FetchResult(events.filter { !exported.contains($0.eventIdentifier ?? "") }.map { ek in
                let link = ExternalEventLink(ek: ek)
                return Fetched(key: link.syncKey, ek: ek, fields: AppleEventFields(ek: ek), link: link)
            })
        }.value
        return result.fetched
    }

    private func loadAccounts() {
        let calendars = eventStore.calendars(for: .event)
        ekCalendars = Dictionary(calendars.map { ($0.calendarIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        var grouped: [String: AccountInfo] = [:]
        var order: [String] = []
        for calendar in calendars {
            guard let source = calendar.source else { continue }
            if grouped[source.sourceIdentifier] == nil {
                order.append(source.sourceIdentifier)
                grouped[source.sourceIdentifier] = AccountInfo(
                    id: source.sourceIdentifier, title: AppleRemindersSync.accountTitle(source), calendars: [],
                    canCreateLists: source.sourceType != .birthdays && source.sourceType != .subscribed)
            }
            grouped[source.sourceIdentifier]?.calendars.append(Self.info(calendar))
        }
        accounts = order.compactMap { grouped[$0] }.sorted { a, b in
            (a.title == "iCloud" ? 0 : 1) < (b.title == "iCloud" ? 0 : 1)
        }
    }

    private static func info(_ calendar: EKCalendar) -> CalendarInfo {
        CalendarInfo(id: calendar.calendarIdentifier, title: calendar.title,
                     colorArgb: AppleRemindersSync.argb(calendar.cgColor),
                     accountId: calendar.source?.sourceIdentifier ?? "",
                     accountTitle: calendar.source.map { AppleRemindersSync.accountTitle($0) } ?? "",
                     allowsItemChanges: calendar.allowsContentModifications,
                     allowsListChanges: calendar.allowsContentModifications && !calendar.isImmutable && !calendar.isSubscribed)
    }

    // MARK: Reconcile

    private struct Push {
        enum Kind { case create, update, delete }
        var kind: Kind
        var eventId: String
        var key: String?
        var fields: AppleEventFields
        var changed: Set<AppleEventFields.Field>
        var span: EKSpan = .thisEvent
        /// Repeat rule to set on the series (creates, or a repeat edited in Chrono).
        var rule: ReminderRepeatRule? = nil
        var title: String
    }

    private func reconcile(_ fetched: [Fetched], visible: [EKCalendar], window: (start: Date, end: Date), store: CalendarStore) {
        var calendars = store.calendars
        var events = store.events
        var deleted = store.deletedEvents
        var changed = false
        var pushes: [Push] = []
        var renames: [(calendarId: String, name: String, colorArgb: UInt32)] = []
        let visibleIds = Set(visible.map(\.calendarIdentifier))
        let blocked = Set(issues.filter { $0.kind == .writeFailed }.map(\.eventId))

        func writable(_ calendarId: String) -> Bool {
            mode == .twoWay && (ekCalendars[calendarId]?.allowsContentModifications ?? false)
        }

        // 1. Calendars. Missing ones are set aside with their events, never deleted.
        for index in calendars.indices.reversed() {
            guard let source = calendars[index].externalSource, !visibleIds.contains(source.calendarId) else { continue }
            let calendar = calendars.remove(at: index)
            state.stashed[source.calendarId] = Stash(calendar: calendar, events: events.filter { $0.calendarId == calendar.id })
            events.removeAll { $0.calendarId == calendar.id }
            changed = true
        }
        var chronoIdByApple: [String: String] = [:]
        for ekCalendar in visible.sorted(by: { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) {
            let id = ekCalendar.calendarIdentifier
            let info = Self.info(ekCalendar)
            let source = ExternalListSource(calendarId: id, accountId: info.accountId, accountTitle: info.accountTitle,
                                            allowsItemChanges: info.allowsItemChanges, allowsListChanges: info.allowsListChanges)
            var index = calendars.firstIndex(where: { $0.externalSource?.calendarId == id })
            if index == nil, let stash = state.stashed.removeValue(forKey: id) {
                calendars.append(stash.calendar)
                events.append(contentsOf: stash.events)
                index = calendars.indices.last
                changed = true
            }
            if index == nil {
                if state.calendars[id] != nil {
                    // Deleted in Chrono: hide it; nothing is deleted in Apple Calendar.
                    hiddenCalendarIds.insert(id)
                    state.calendars.removeValue(forKey: id)
                    state.items = state.items.filter { $0.value.calendarId != id }
                    continue
                }
                var calendar = EventCalendar(name: info.title, colorArgb: info.colorArgb)
                calendar.externalSource = source
                calendars.append(calendar)
                index = calendars.indices.last
                changed = true
            }
            guard let i = index else { continue }
            var calendar = calendars[i]
            let base = state.calendars[id] ?? NameBaseline(name: info.title, colorArgb: info.colorArgb)
            var newBase = base
            if info.title != base.name { calendar.name = info.title; newBase.name = info.title }
            else if calendar.name != base.name, info.allowsListChanges, mode == .twoWay {
                renames.append((id, calendar.name, calendar.colorArgb))
            } else { calendar.name = info.title }
            if info.colorArgb != base.colorArgb { calendar.colorArgb = info.colorArgb; newBase.colorArgb = info.colorArgb }
            else if calendar.colorArgb != base.colorArgb, info.allowsListChanges, mode == .twoWay {
                if !renames.contains(where: { $0.calendarId == id }) { renames.append((id, calendar.name, calendar.colorArgb)) }
            } else { calendar.colorArgb = info.colorArgb }
            if calendar.externalSource != source { calendar.externalSource = source }
            if calendar != calendars[i] { calendars[i] = calendar; changed = true }
            state.calendars[id] = newBase
            chronoIdByApple[id] = calendar.id
        }
        let appleIdByChrono = Dictionary(chronoIdByApple.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })

        var indexById = Dictionary(events.indices.map { (events[$0].id, $0) }, uniquingKeysWith: { a, _ in a })
        var removeIds = Set<String>()

        func inWindow(_ f: AppleEventFields) -> Bool { f.endAt > window.start && f.startAt < window.end }

        // 2. Occurrences Chrono already knows.
        let fetchedByKey = Dictionary(fetched.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        for (eventId, binding) in state.items {
            guard chronoIdByApple[binding.calendarId] != nil else { continue }
            let localIndex = indexById[eventId]
            guard let apple = fetchedByKey[binding.key] else {
                // Outside the mirrored window: keep the last copy as it is.
                if !inWindow(binding.baseline) { continue }
                let seriesExists = eventStore.event(withIdentifier: binding.seriesId) != nil
                if let li = localIndex, events[li].external != nil {
                    if !seriesExists && !binding.recurring {
                        if removalPolicy == .strike {
                            events[li].external?.removed = true
                        } else {
                            var item = events[li]
                            item.external = nil
                            deleted.removeAll { $0.event.id == item.id }
                            deleted.insert(DeletedCalendarEvent(event: item, deletedAt: Date()), at: 0)
                            removeIds.insert(item.id)
                        }
                    } else {
                        // Moved out of the window or to a hidden calendar, or an occurrence of a
                        // series whose repeat changed: Apple's new occurrences arrive as new events.
                        removeIds.insert(eventId)
                    }
                    changed = true
                }
                state.items.removeValue(forKey: eventId)
                continue
            }
            seen.insert(apple.key)

            guard let li = localIndex, !removeIds.contains(eventId) else {
                // Deleted in Chrono.
                if writable(apple.fields.calendarId) {
                    let span: EKSpan = pendingSpans.removeValue(forKey: eventId) == .futureEvents ? .futureEvents : .thisEvent
                    pushes.append(Push(kind: .delete, eventId: eventId, key: apple.key, fields: apple.fields, changed: [], span: span, title: apple.fields.title))
                } else if let chronoId = chronoIdByApple[apple.fields.calendarId] {
                    var restored = apple.fields.makeEvent(calendarId: chronoId, createdAt: apple.ek.creationDate)
                    restored.id = eventId
                    restored.external = apple.link
                    events.append(restored)
                    indexById[eventId] = events.count - 1
                    state.items[eventId] = ItemBinding(key: apple.key, seriesId: apple.link.seriesId, recurring: apple.link.isRecurring,
                                                       calendarId: apple.fields.calendarId, baseline: apple.fields)
                    changed = true
                }
                continue
            }
            guard let localApple = appleIdByChrono[events[li].calendarId] else {
                // Moved to a Chrono calendar: the Apple original goes away.
                if writable(binding.calendarId) {
                    pushes.append(Push(kind: .delete, eventId: eventId, key: apple.key, fields: apple.fields, changed: [], title: apple.fields.title))
                }
                events[li].external = nil
                state.items.removeValue(forKey: eventId)
                changed = true
                continue
            }
            if events[li].external?.removed == true { continue }

            var event = events[li]
            let localFields = AppleEventFields(event: event, calendarId: localApple)
            let base = binding.baseline
            let canWrite = writable(apple.fields.calendarId) && writable(localApple) && !blocked.contains(eventId)
            var merged = base
            var toApple: Set<AppleEventFields.Field> = []
            var toLocal: Set<AppleEventFields.Field> = []
            var conflicts: [AppleEventFields.Field] = []
            var newBase = base
            for field in AppleEventFields.Field.allCases {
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
                    } else if !blocked.contains(eventId) {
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
            // A repeat set in Chrono on an Apple occurrence becomes the series' repeat from here on.
            var newRule: ReminderRepeatRule? = nil
            if let rule = event.repeatRule, rule.isActive {
                if canWrite { newRule = rule }
                event.repeatRule = nil
                event.skipDates = []
            }
            for field in toLocal { merged.apply(field, to: &event) }
            if toLocal.contains(.calendar), let chronoId = chronoIdByApple[merged.calendarId] { event.calendarId = chronoId }
            var link = apple.link
            link.removed = false
            event.external = link
            if event != events[li] { events[li] = event; changed = true }

            state.items[eventId] = ItemBinding(key: apple.key, seriesId: apple.link.seriesId, recurring: apple.link.isRecurring,
                                               calendarId: newBase.calendarId, baseline: newBase)
            recordConflicts(eventId: eventId, title: event.title, fields: conflicts, apple: apple.fields, local: localFields)
            if !toApple.isEmpty || newRule != nil {
                var span: EKSpan = pendingSpans.removeValue(forKey: eventId) == .futureEvents ? .futureEvents : .thisEvent
                // Apple moves whole series between calendars.
                if apple.link.isRecurring && (toApple.contains(.calendar) || newRule != nil) { span = .futureEvents }
                pushes.append(Push(kind: .update, eventId: eventId, key: apple.key, fields: merged, changed: toApple,
                                   span: span, rule: newRule, title: event.title))
            }
        }

        // 3. New in Apple Calendar.
        for item in fetched where !seen.contains(item.key) {
            guard let chronoId = chronoIdByApple[item.fields.calendarId] else { continue }
            var event = item.fields.makeEvent(calendarId: chronoId, createdAt: item.ek.creationDate)
            event.external = item.link
            events.append(event)
            indexById[event.id] = events.count - 1
            state.items[event.id] = ItemBinding(key: item.key, seriesId: item.link.seriesId, recurring: item.link.isRecurring,
                                                calendarId: item.fields.calendarId, baseline: item.fields)
            changed = true
        }

        // 4. New in Chrono (created in, moved into, or re-created in an Apple calendar).
        for i in events.indices where !removeIds.contains(events[i].id) {
            let event = events[i]
            guard state.items[event.id] == nil, event.external?.removed != true, !blocked.contains(event.id),
                  let appleId = appleIdByChrono[event.calendarId], writable(appleId) else { continue }
            let rule = event.repeatRule?.isActive == true ? event.repeatRule : nil
            pushes.append(Push(kind: .create, eventId: event.id, key: nil,
                               fields: AppleEventFields(event: event, calendarId: appleId),
                               changed: Set(AppleEventFields.Field.allCases), rule: rule, title: event.title))
        }

        if !removeIds.isEmpty { events.removeAll { removeIds.contains($0.id) }; changed = true }
        if changed { commit(calendars: calendars, events: events, deleted: deleted) }
        perform(pushes, renames: renames, fetched: fetchedByKey)
        saveState()
    }

    private func perform(_ pushes: [Push], renames: [(calendarId: String, name: String, colorArgb: UInt32)], fetched: [String: Fetched]) {
        for rename in renames {
            guard let calendar = ekCalendars[rename.calendarId] else { continue }
            calendar.title = rename.name
            calendar.cgColor = AppleRemindersSync.uiColor(rename.colorArgb).cgColor
            do {
                try eventStore.saveCalendar(calendar, commit: true)
                state.calendars[rename.calendarId] = NameBaseline(name: rename.name, colorArgb: rename.colorArgb)
            } catch {
                lastError = error.localizedDescription
            }
        }
        // Series already cut from a date on by a "this and future" write.
        var cutSeries: [String: Date] = [:]
        // "This and future" writes first, so the occurrences they cover are skipped below.
        let ordered = pushes.filter { $0.span == .futureEvents } + pushes.filter { $0.span != .futureEvents }
        var linkUpdates: [String: ExternalEventLink] = [:]
        var clearRepeat: Set<String> = []
        for push in ordered {
            let item = push.key.flatMap { fetched[$0] }
            if let item, let from = cutSeries[item.link.seriesId], item.link.occurrenceDate >= from {
                if push.kind == .delete { state.items.removeValue(forKey: push.eventId) }
                continue
            }
            do {
                switch push.kind {
                case .create:
                    guard let calendar = ekCalendars[push.fields.calendarId] else { throw AppleSyncError.listUnavailable }
                    let ek = EKEvent(eventStore: eventStore)
                    ek.calendar = calendar
                    try push.fields.write(push.changed, to: ek, calendars: ekCalendars)
                    if let rule = push.rule {
                        guard let ekRule = AppleRecurrence.ekRule(from: rule) else { throw AppleSyncError.unsupportedRepeat }
                        ek.recurrenceRules = [ekRule]
                    }
                    try eventStore.save(ek, span: .thisEvent, commit: true)
                    let link = ExternalEventLink(ek: ek)
                    state.items[push.eventId] = ItemBinding(key: link.syncKey, seriesId: link.seriesId, recurring: link.isRecurring,
                                                            calendarId: push.fields.calendarId, baseline: AppleEventFields(ek: ek))
                    linkUpdates[push.eventId] = link
                    if push.rule != nil { clearRepeat.insert(push.eventId) }
                case .update:
                    guard let ek = item?.ek else { throw AppleSyncError.listUnavailable }
                    try push.fields.write(push.changed, to: ek, calendars: ekCalendars)
                    if let rule = push.rule {
                        guard let ekRule = AppleRecurrence.ekRule(from: rule) else { throw AppleSyncError.unsupportedRepeat }
                        ek.recurrenceRules = [ekRule]
                        clearRepeat.insert(push.eventId)
                    }
                    try eventStore.save(ek, span: push.span, commit: true)
                    if var binding = state.items[push.eventId] {
                        for field in push.changed { binding.baseline.copy(field, from: push.fields) }
                        binding.calendarId = binding.baseline.calendarId
                        state.items[push.eventId] = binding
                    }
                    if push.span == .futureEvents, let item { cutSeries[item.link.seriesId] = item.link.occurrenceDate }
                case .delete:
                    if let ek = item?.ek {
                        try eventStore.remove(ek, span: push.span, commit: true)
                        if push.span == .futureEvents, let item { cutSeries[item.link.seriesId] = item.link.occurrenceDate }
                    }
                    state.items.removeValue(forKey: push.eventId)
                }
                issues.removeAll { $0.id == AppleEventIssue.id(.writeFailed, push.eventId) }
            } catch {
                eventStore.reset()
                let issue = AppleEventIssue(kind: .writeFailed, eventId: push.eventId, title: push.title,
                                            message: error.localizedDescription, fields: Array(push.changed), apple: nil)
                issues.removeAll { $0.id == issue.id }
                issues.append(issue)
            }
        }
        if !linkUpdates.isEmpty || !clearRepeat.isEmpty, let store {
            var events = store.events
            for i in events.indices {
                let id = events[i].id
                if let link = linkUpdates[id] { events[i].external = link }
                if clearRepeat.contains(id) {
                    // Apple now owns the repeat; its occurrences arrive on the next sync.
                    events[i].repeatRule = nil
                    events[i].skipDates = []
                }
            }
            commit(calendars: store.calendars, events: events, deleted: store.deletedEvents)
            if !clearRepeat.isEmpty { scheduleSync(after: 0.3) }
        }
    }

    private func recordConflicts(eventId: String, title: String, fields: [AppleEventFields.Field], apple: AppleEventFields, local: AppleEventFields) {
        let id = AppleEventIssue.id(.conflict, eventId)
        guard !fields.isEmpty else {
            issues.removeAll { $0.id == id }
            return
        }
        let issue = AppleEventIssue(kind: .conflict, eventId: eventId, title: title, message: "", fields: fields, apple: apple, local: local)
        if let index = issues.firstIndex(where: { $0.id == id }) { issues[index] = issue } else { issues.append(issue) }
    }

    // MARK: Store writes

    private func commit(calendars: [EventCalendar], events: [CalendarEvent], deleted: [DeletedCalendarEvent]) {
        applyingExternal = true
        store?.applyExternalChanges(calendars: calendars, events: events, deletedEvents: deleted)
        applyingExternal = false
    }

    private func updateEvent(_ id: String, _ body: (inout CalendarEvent) -> Void) {
        guard let store, let index = store.events.firstIndex(where: { $0.id == id }) else { return }
        var events = store.events
        body(&events[index])
        commit(calendars: store.calendars, events: events, deleted: store.deletedEvents)
    }

    private func chronoCalendarId(forApple id: String) -> String? {
        store?.calendars.first { $0.externalSource?.calendarId == id }?.id
    }

    func calendarName(forApple id: String) -> String {
        accounts.flatMap(\.calendars).first { $0.id == id }?.title ?? String(localized: "Calendar")
    }

    // MARK: Persistence

    private struct NameBaseline: Codable, Equatable {
        var name: String
        var colorArgb: UInt32
    }

    private struct ItemBinding: Codable, Equatable {
        var key: String
        var seriesId: String
        var recurring: Bool
        var calendarId: String
        var baseline: AppleEventFields
    }

    private struct Stash: Codable {
        var calendar: EventCalendar
        var events: [CalendarEvent]
    }

    private struct SyncState: Codable {
        var version = 1
        var items: [String: ItemBinding] = [:]
        var calendars: [String: NameBaseline] = [:]
        var stashed: [String: Stash] = [:]
        var issues: [AppleEventIssue] = []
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
}

/// A calendar event the user has to look at: the same field changed on both sides, or a write failed.
struct AppleEventIssue: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case conflict, writeFailed }

    var kind: Kind
    var eventId: String
    var title: String
    var message: String
    var fields: [AppleEventFields.Field]
    var apple: AppleEventFields?
    var local: AppleEventFields? = nil
    var date: Date = Date()

    var id: String { Self.id(kind, eventId) }
    static func id(_ kind: Kind, _ eventId: String) -> String { "\(kind.rawValue):\(eventId)" }
}
