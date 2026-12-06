import SwiftUI
import UserNotifications

struct DeletedCalendarEvent: Codable, Identifiable, Equatable {
    var event: CalendarEvent
    var deletedAt: Date
    var resolvedAt: Date? = nil
    var permanentlyDeleted: Bool = false
    var id: String { event.id }

    init(event: CalendarEvent, deletedAt: Date = Date(), resolvedAt: Date? = nil, permanentlyDeleted: Bool = false) {
        self.event = event
        self.deletedAt = deletedAt
        self.resolvedAt = resolvedAt
        self.permanentlyDeleted = permanentlyDeleted
    }

    func purged(at now: Date = Date()) -> DeletedCalendarEvent {
        var clean = event
        clean.title = ""
        clean.notes = ""
        clean.url = ""
        clean.startAt = Date(timeIntervalSince1970: 0)
        clean.endAt = Date(timeIntervalSince1970: 0)
        clean.repeatRule = nil
        clean.locationName = ""
        clean.messagingContactName = ""
        clean.imageUris = []
        clean.externalUid = nil
        return DeletedCalendarEvent(event: clean, deletedAt: deletedAt, resolvedAt: now, permanentlyDeleted: true)
    }
}

/// Calendars and events. Persists to Documents/calendar.json using the Android
/// CalendarStore payload shape ({"version":1,"calendars":[...],"events":[...]}).
/// Event alerts are local notifications with identifiers prefixed "event.".
@MainActor
final class CalendarStore: ObservableObject {
    @Published private(set) var calendars: [EventCalendar] = []
    @Published private(set) var events: [CalendarEvent] = []
    @Published private(set) var deletedEvents: [DeletedCalendarEvent] = []
    /// Subscription calendars currently refreshing.
    @Published private(set) var syncingCalendarIds: Set<String> = []

    static let notificationPrefix = "event."
    /// Upper bound of pending event notifications (iOS keeps 64 per app, reminders need room too).
    private static let maxScheduledAlerts = 40
    private static let alertHorizon: TimeInterval = 30 * 86_400

    private let fileURL: URL
    private let deletedFileURL: URL
    private var saveTask: Task<Void, Never>?
    private var deletedSaveTask: Task<Void, Never>?
    private var alertTask: Task<Void, Never>?

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = docs.appendingPathComponent("calendar.json")
        deletedFileURL = docs.appendingPathComponent("deleted_calendar_events.json")
        load()
        loadDeleted()
        rescheduleAlerts()
    }

    private func loadDeleted() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        if let data = try? Data(contentsOf: deletedFileURL),
           let decoded = try? decoder.decode([DeletedCalendarEvent].self, from: data) {
            deletedEvents = decoded
        }
    }

    private func persistDeleted() {
        let snapshot = deletedEvents
        let url = deletedFileURL
        deletedSaveTask?.cancel()
        deletedSaveTask = Task.detached(priority: .utility) {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .millisecondsSince1970
            guard let data = try? encoder.encode(snapshot), !Task.isCancelled else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    /// In-memory store for previews.
    init(preview: Bool) {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("calendar-preview-\(UUID().uuidString).json")
        fileURL = tmp
        deletedFileURL = tmp.deletingLastPathComponent().appendingPathComponent("deleted-cal-preview-\(UUID().uuidString).json")
        calendars = EventCalendar.defaults
        if preview {
            let cal = Calendar.current
            let today = cal.startOfDay(for: Date())
            func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
                let d = cal.date(byAdding: .day, value: dayOffset, to: today) ?? today
                return cal.date(bySettingHour: hour, minute: minute, second: 0, of: d) ?? d
            }
            var standup = CalendarEvent(calendarId: EventCalendar.workId, title: "Stand-up", startAt: at(0, 9, 30), endAt: at(0, 10))
            var rule = ReminderRepeatRule()
            rule.preset = .weekdays
            standup.repeatRule = rule
            var lunch = CalendarEvent(title: "Lunch with Anna", startAt: at(0, 12), endAt: at(0, 13))
            lunch.locationEnabled = true
            lunch.locationPreset = .custom
            lunch.locationName = "Cafe Rose"
            let trip = CalendarEvent(title: "Trip", startAt: at(2, 0), endAt: at(5, 0), allDay: true)
            let review = CalendarEvent(calendarId: EventCalendar.workId, title: "Design review", startAt: at(1, 14), endAt: at(1, 15, 30))
            events = [standup, lunch, trip, review]
        }
    }

    // MARK: - Queries

    func calendar(id: String) -> EventCalendar? { calendars.first { $0.id == id } }

    func event(id: String) -> CalendarEvent? { events.first { $0.id == id } }

    func color(for event: CalendarEvent) -> Color { calendar(id: event.calendarId)?.color ?? .gray }

    func isReadOnly(_ event: CalendarEvent) -> Bool {
        if event.external?.removed == true { return true }
        return calendar(id: event.calendarId).map(isReadOnly) ?? false
    }

    /// Subscriptions, Apple calendars that do not allow changes, and every Apple calendar while
    /// Apple Calendar is connected read-only.
    func isReadOnly(_ calendar: EventCalendar) -> Bool {
        if calendar.isSubscription { return true }
        if let source = calendar.externalSource { return !source.allowsItemChanges || AppleCalendarSync.readOnlyMode }
        return false
    }

    var visibleCalendarIds: Set<String> { Set(calendars.filter(\.isVisible).map(\.id)) }

    /// Calendars new events can be written to (subscriptions are read-only).
    var writableCalendars: [EventCalendar] { calendars.filter { !isReadOnly($0) } }

    /// First visible writable calendar (Android createCalendarId), else the first writable one.
    var defaultCalendarId: String {
        writableCalendars.first(where: \.isVisible)?.id ?? writableCalendars.first?.id ?? EventCalendar.personalId
    }

    /// Visible-calendar occurrences overlapping [start, end), all-day first then by start time.
    func occurrences(from start: Date, to end: Date, includeHidden: Bool = false) -> [EventOccurrence] {
        let visible = visibleCalendarIds
        return events
            .filter { includeHidden || visible.contains($0.calendarId) }
            .flatMap { EventRecurrence.occurrences(of: $0, from: start, to: end) }
            .sorted { a, b in
                if a.event.allDay != b.event.allDay { return a.event.allDay }
                if a.start != b.start { return a.start < b.start }
                return a.event.title.localizedCaseInsensitiveCompare(b.event.title) == .orderedAscending
            }
    }

    /// Occurrences on one local day.
    func occurrences(on day: Date, cal: Calendar = .current) -> [EventOccurrence] {
        let start = cal.startOfDay(for: day)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return occurrences(from: start, to: end)
    }

    /// Start-of-day dates covered by visible occurrences in [start, end), with the colors of
    /// the calendars that have something that day (for the month grid dots).
    func dayColors(from start: Date, to end: Date, cal: Calendar = .current) -> [Date: [Color]] {
        var out: [Date: [Color]] = [:]
        var argbs: [Date: [UInt32]] = [:]
        for occ in occurrences(from: start, to: end) {
            let argb = calendar(id: occ.event.calendarId)?.colorArgb ?? 0xFF8E8E93
            var day = max(cal.startOfDay(for: occ.start), cal.startOfDay(for: start))
            var guardCount = 0
            repeat {
                if !(argbs[day]?.contains(argb) ?? false) { argbs[day, default: []].append(argb) }
                guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
                guardCount += 1
            } while day < occ.end && day < end && guardCount < 400
        }
        for (k, v) in argbs { out[k] = v.map { Color(argb: $0) } }
        return out
    }

    /// Case-insensitive search over title, notes, location and URL (Android CalendarEventSearch).
    func search(_ text: String) -> [CalendarEvent] {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let visible = visibleCalendarIds
        return events.filter { e in
            visible.contains(e.calendarId) && (
                e.title.localizedCaseInsensitiveContains(q) ||
                e.notes.localizedCaseInsensitiveContains(q) ||
                e.location.localizedCaseInsensitiveContains(q) ||
                e.url.localizedCaseInsensitiveContains(q))
        }
        .sorted {
            let left = abs($0.startAt.timeIntervalSinceNow)
            let right = abs($1.startAt.timeIntervalSinceNow)
            if left != right { return left < right }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    // MARK: - Events

    /// Inserts or replaces an event.
    func saveEvent(_ event: CalendarEvent) {
        var e = event
        e.title = e.title.trimmingCharacters(in: .whitespacesAndNewlines)
        e.endAt = max(e.endAt, e.startAt)
        if e.alertMinutes == nil { e.extraAlertMinutes = [] }
        if let i = events.firstIndex(where: { $0.id == e.id }) {
            events[i] = e
        } else {
            events.append(e)
        }
        persist()
    }

    var visibleDeletedEvents: [DeletedCalendarEvent] {
        let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        return deletedEvents.filter { !$0.permanentlyDeleted && $0.deletedAt > cutoff }
    }

    func deleteEvent(id: String) {
        guard let victim = events.first(where: { $0.id == id }) else { return }
        events.removeAll { $0.id == id }
        if !isReadOnly(victim) {
            deletedEvents.removeAll { $0.event.id == id }
            deletedEvents.insert(DeletedCalendarEvent(event: victim, deletedAt: Date()), at: 0)
            persistDeleted()
        }
        persist()
    }

    func recoverDeletedEvent(id: String) {
        guard let idx = deletedEvents.firstIndex(where: { $0.event.id == id }) else { return }
        let entry = deletedEvents.remove(at: idx)
        var restored = entry.event
        restored.external = nil
        if calendar(id: restored.calendarId) == nil || isReadOnly(restored) {
            restored.calendarId = defaultCalendarId
        }
        events.removeAll { $0.id == restored.id }
        events.append(restored)
        persistDeleted()
        persist()
    }

    func permanentlyDeleteEvent(id: String) {
        guard let idx = deletedEvents.firstIndex(where: { $0.event.id == id }) else { return }
        deletedEvents[idx] = deletedEvents[idx].purged(at: Date())
        persistDeleted()
    }

    func recoverAllDeletedEvents() {
        let ids = visibleDeletedEvents.map(\.event.id)
        for id in ids { recoverDeletedEvent(id: id) }
    }

    func clearDeletedEvents() {
        let now = Date()
        for i in deletedEvents.indices where !deletedEvents[i].permanentlyDeleted {
            deletedEvents[i] = deletedEvents[i].purged(at: now)
        }
        persistDeleted()
    }

    /// "Delete This Event Only": the occurrence's local date becomes a skip date.
    func deleteOccurrence(eventId: String, occurrenceStart: Date) {
        guard var e = event(id: eventId) else { return }
        guard e.isRepeating else { deleteEvent(id: eventId); return }
        e.skipDates.insert(EventRecurrence.epochDay(occurrenceStart))
        saveEvent(e)
    }

    /// "Delete This and Future Events": ends the repeat the day before the occurrence.
    func deleteFutureOccurrences(eventId: String, from occurrenceStart: Date) {
        guard var e = event(id: eventId), var rule = e.repeatRule, rule.isActive else {
            deleteEvent(id: eventId)
            return
        }
        let occDay = EventRecurrence.epochDay(occurrenceStart)
        let startDay = EventRecurrence.epochDay(e.startAt)
        if occDay <= startDay {
            deleteEvent(id: eventId)
            return
        }
        rule.endType = .onDate
        rule.endDateEpochDay = occDay - 1
        e.repeatRule = rule
        saveEvent(e)
    }

    func toggleFlag(eventId: String) {
        guard var e = event(id: eventId) else { return }
        e.flagged.toggle()
        saveEvent(e)
    }

    /// Links the event to a countdown project, or unlinks it with `nil` (Android "Add to Countdown").
    func setCountdown(eventId: String, countdownId: String?) {
        guard var e = event(id: eventId), e.countdownId != countdownId else { return }
        e.countdownId = countdownId
        saveEvent(e)
    }

    /// Events linked to a countdown, by start date.
    func linkedEvents(countdownId: String) -> [CalendarEvent] {
        events.filter { $0.countdownId == countdownId }.sorted { $0.startAt < $1.startAt }
    }

    // MARK: - File interchange

    /// Imports a local .ics file into writable calendars, updating stable UIDs on re-import.
    /// This mirrors MainActivity's icsImportLauncher, including preserving local id/flags.
    @discardableResult
    func importICS(_ data: Data) -> CalendarICSInterchange.ImportResult {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return CalendarICSInterchange.ImportResult(added: 0, updated: 0)
        }
        let feed = CalendarICS.parse(text)
        let targetId = writableCalendars.first(where: { $0.id == EventCalendar.personalId })?.id ?? writableCalendars.first?.id
        guard !feed.events.isEmpty, let targetId else {
            return CalendarICSInterchange.ImportResult(added: 0, updated: 0)
        }
        var added = 0
        var updated = 0
        for incoming in feed.events {
            let existingIndex = events.firstIndex { event in
                guard let uid = incoming.externalUid, !uid.isEmpty, !isReadOnly(event) else { return false }
                return event.externalUid == uid || uid == event.id + "@todo"
            }
            var event = incoming
            if let existingIndex {
                let old = events[existingIndex]
                event.id = old.id
                event.calendarId = old.calendarId
                event.createdAt = old.createdAt
                event.flagged = old.flagged
                event.externalUid = old.externalUid ?? incoming.externalUid
                events[existingIndex] = event
                updated += 1
            } else {
                event.calendarId = targetId
                events.append(event)
                added += 1
            }
        }
        persist()
        return CalendarICSInterchange.ImportResult(added: added, updated: updated)
    }

    // MARK: - Calendars

    @discardableResult
    func addCalendar(name: String, colorArgb: UInt32, eventAlerts: Bool = true, subscriptionUrl: String? = nil) -> EventCalendar {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cal = EventCalendar(
            name: trimmed.isEmpty ? String(localized: "Calendar") : trimmed,
            colorArgb: colorArgb,
            eventAlerts: eventAlerts,
            isVisible: true,
            subscriptionUrl: subscriptionUrl.map(CalendarICS.normalizeURL)
        )
        calendars.append(cal)
        persist()
        if cal.isSubscription {
            Task { await refreshSubscription(id: cal.id) }
        }
        return cal
    }

    /// Adds a calendar with a fixed id (e.g. the "courses" calendar) when it is missing.
    func ensureCalendar(_ calendar: EventCalendar) {
        guard self.calendar(id: calendar.id) == nil else { return }
        calendars.append(calendar)
        persist()
    }

    func updateCalendar(_ calendar: EventCalendar) {
        guard let i = calendars.firstIndex(where: { $0.id == calendar.id }) else { return }
        calendars[i] = calendar
        persist()
    }

    /// Restore as a unit so imported event calendar IDs remain valid.
    func restoreSnapshot(calendars: [EventCalendar], events: [CalendarEvent], deletedEvents: [DeletedCalendarEvent]? = nil) {
        // Apple Calendar mirrors are not part of a snapshot; keep the ones on this device.
        let mirrored = self.calendars.filter(\.isExternal)
        let mirroredIds = Set(mirrored.map(\.id))
        let local = calendars.filter { !$0.isExternal && !mirroredIds.contains($0.id) }
        self.calendars = (local.isEmpty ? EventCalendar.defaults : local) + mirrored
        self.events = events.filter { $0.external == nil && !mirroredIds.contains($0.calendarId) }
            + self.events.filter { mirroredIds.contains($0.calendarId) }
        if let deletedEvents {
            self.deletedEvents = deletedEvents
            persistDeleted()
        }
        persist()
    }

    /// Calendars and events for backups: everything except Apple Calendar mirrors.
    var backupCalendars: [EventCalendar] { calendars.filter { !$0.isExternal } }
    var backupEvents: [CalendarEvent] {
        let mirrored = Set(calendars.filter(\.isExternal).map(\.id))
        return events.filter { !mirrored.contains($0.calendarId) && $0.external == nil }
    }

    /// Replaces calendars and events in one step (Apple Calendar sync).
    func applyExternalChanges(calendars: [EventCalendar], events: [CalendarEvent], deletedEvents: [DeletedCalendarEvent]) {
        // Nothing new from Apple Calendar: skip the save and the full alert re-plan.
        guard self.calendars != calendars || self.events != events || self.deletedEvents != deletedEvents else { return }
        if self.calendars != calendars { self.calendars = calendars }
        if self.events != events { self.events = events }
        if self.deletedEvents != deletedEvents {
            self.deletedEvents = deletedEvents
            persistDeleted()
        }
        persist()
    }

    /// Re-plans event notifications (after the Apple "Also Remind with Chrono" setting changes).
    func refreshAlerts() { rescheduleAlerts() }

    func setVisible(_ visible: Bool, calendarId: String) {
        guard let i = calendars.firstIndex(where: { $0.id == calendarId }) else { return }
        calendars[i].isVisible = visible
        persist()
    }

    func setAllVisible(_ visible: Bool) {
        for i in calendars.indices { calendars[i].isVisible = visible }
        persist()
    }

    /// The last writable calendar cannot be deleted (events need somewhere to go).
    func canDelete(_ calendar: EventCalendar) -> Bool {
        calendar.isSubscription || calendar.isExternal || writableCalendars.filter { !$0.isExternal }.count > 1
    }

    /// Deletes a calendar and all of its events.
    func deleteCalendar(id: String) {
        guard let cal = calendar(id: id), canDelete(cal) else { return }
        calendars.removeAll { $0.id == id }
        events.removeAll { $0.calendarId == id }
        persist()
    }

    // MARK: - Subscriptions

    /// Re-downloads a subscription feed and replaces its events, keeping ids/flags of events
    /// whose UID matches (Android syncSubscriptionCalendar).
    func refreshSubscription(id: String) async {
        guard let cal = calendar(id: id), let raw = cal.subscriptionUrl, !syncingCalendarIds.contains(id) else { return }
        syncingCalendarIds.insert(id)
        defer { syncingCalendarIds.remove(id) }
        do {
            let feed = try await CalendarICS.fetch(raw)
            guard var current = calendar(id: id) else { return }
            let existingByUid: [String: CalendarEvent] = Dictionary(
                events.filter { $0.calendarId == id && $0.externalUid != nil }.map { ($0.externalUid ?? "", $0) },
                uniquingKeysWith: { a, _ in a }
            )
            let imported: [CalendarEvent] = feed.events.map { parsed in
                var e = parsed
                let prior = parsed.externalUid.flatMap { existingByUid[$0] }
                e.id = prior?.id ?? UUID().uuidString
                e.calendarId = id
                e.flagged = prior?.flagged ?? false
                return e
            }
            events = events.filter { $0.calendarId != id } + imported
            if current.name.trimmingCharacters(in: .whitespaces).isEmpty, let name = feed.calendarName { current.name = name }
            current.lastSyncedAt = Date()
            current.lastSyncError = nil
            if let i = calendars.firstIndex(where: { $0.id == id }) { calendars[i] = current }
            persist()
        } catch {
            if let i = calendars.firstIndex(where: { $0.id == id }) {
                calendars[i].lastSyncError = error.localizedDescription
                persist()
            }
        }
    }

    /// Refreshes subscriptions not synced in the last 12 hours.
    func refreshStaleSubscriptions() async {
        let stale = calendars.filter { cal in
            cal.isSubscription && (cal.lastSyncedAt.map { Date().timeIntervalSince($0) > 12 * 3600 } ?? true)
        }
        for cal in stale { await refreshSubscription(id: cal.id) }
    }

    // MARK: - Persistence

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        if let data = try? Data(contentsOf: fileURL), let payload = try? decoder.decode(CalendarPayload.self, from: data) {
            calendars = payload.calendars.isEmpty ? EventCalendar.defaults : payload.calendars
            events = payload.events
            if payload.calendars.isEmpty { persist() }
        } else {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                // Keep an unreadable payload instead of overwriting the only copy.
                let backup = fileURL.deletingPathExtension().appendingPathExtension("corrupt.json")
                if !FileManager.default.fileExists(atPath: backup.path) { try? FileManager.default.copyItem(at: fileURL, to: backup) }
            }
            calendars = EventCalendar.defaults
            events = []
            persist()
        }
    }

    private func persist() {
        let snapshot = CalendarPayload(calendars: calendars, events: events)
        let url = fileURL
        saveTask?.cancel()
        saveTask = Task.detached(priority: .utility) {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .millisecondsSince1970
            guard let data = try? encoder.encode(snapshot), !Task.isCancelled else { return }
            try? data.write(to: url, options: .atomic)
        }
        rescheduleAlerts()
    }

    // MARK: - Alerts

    /// Replaces all pending "event." notifications with the next alerts (debounced).
    private func rescheduleAlerts() {
        alertTask?.cancel()
        alertTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let self else { return }
            let requests = self.pendingAlertRequests(now: Date())
            // Read, remove and add on the notification queue, never waiting on the main thread. The pending
            // list is read there too, so it reflects every add / remove queued before this replan.
            let prefix = CalendarStore.notificationPrefix
            NotificationCenterQueue.perform { center in
                final class Box: @unchecked Sendable { var ids: [String] = [] }
                let stale = Box()
                let done = DispatchSemaphore(value: 0)
                center.getPendingNotificationRequests { pending in
                    stale.ids = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
                    done.signal()
                }
                done.wait()
                if !stale.ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale.ids) }
                for request in requests { center.add(request, withCompletionHandler: nil) }
            }
        }
    }

    /// Next alerts (all events, all alert offsets) within the horizon, soonest first.
    private func pendingAlertRequests(now: Date) -> [UNNotificationRequest] {
        struct Pending { let fire: Date; let occ: EventOccurrence; let minutes: Int }
        var items: [Pending] = []
        let calById = Dictionary(calendars.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Apple Calendar already alerts for its own events; Chrono adds its own only on request.
        let appleAlerts = AppleCalendarSync.extraAlertsEnabled
        for e in events {
            guard let cal = calById[e.calendarId], cal.eventAlerts else { continue }
            if (cal.isExternal || e.external != nil) && !appleAlerts { continue }
            if e.external?.removed == true { continue }
            let alerts = e.allAlertMinutes
            guard let maxLead = alerts.max() else { continue }
            let horizonEnd = now.addingTimeInterval(CalendarStore.alertHorizon + TimeInterval(max(0, maxLead) * 60))
            for occ in EventRecurrence.occurrences(of: e, from: now, to: horizonEnd, limit: 60) {
                for minutes in alerts {
                    let fire = occ.start.addingTimeInterval(-TimeInterval(max(0, minutes) * 60))
                    if fire > now && fire < now.addingTimeInterval(CalendarStore.alertHorizon) {
                        items.append(Pending(fire: fire, occ: occ, minutes: minutes))
                    }
                }
            }
        }
        items.sort { $0.fire < $1.fire }
        return items.prefix(CalendarStore.maxScheduledAlerts).map { item in
            let e = item.occ.event
            let content = UNMutableNotificationContent()
            let title = e.title.trimmingCharacters(in: .whitespacesAndNewlines)
            content.title = title.isEmpty ? String(localized: "New Event") : title
            var lines: [String] = []
            let day = ReminderFormatting.relativeDay(item.occ.start)
            if e.allDay {
                lines.append(day)
            } else {
                lines.append(String(localized: "\(day), \(EventLabels.time(item.occ.start))"))
            }
            if !e.location.isEmpty { lines.append(e.location) }
            content.body = lines.joined(separator: "\n")
            content.sound = .default
            content.threadIdentifier = "calendar"
            content.userInfo = ["eventId": e.id]
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: item.fire)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let ms = Int64(item.occ.start.timeIntervalSince1970 * 1000)
            let id = "\(CalendarStore.notificationPrefix)\(e.id).\(ms).\(item.minutes)"
            return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        }
    }
}
