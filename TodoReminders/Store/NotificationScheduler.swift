import Foundation
import UserNotifications
import CoreLocation
import AudioToolbox

struct UrgentAlarmItem: Identifiable, Equatable {
    let id: String
    let title: String
    let notes: String
}

/// Resolves current coordinates and geocoded custom addresses for CoreLocation geofence triggers.
@MainActor
final class LocationAlertService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationAlertService()

    @Published private(set) var authorizationStatus: CLAuthorizationStatus
    private let manager = CLLocationManager()
    private var locationContinuations: [CheckedContinuation<CLLocationCoordinate2D?, Never>] = []
    /// Several callers may wait for the same permission prompt; each must be resumed exactly once.
    private var authContinuations: [CheckedContinuation<CLAuthorizationStatus, Never>] = []

    private override init() {
        authorizationStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func requestCurrentCoordinate() async -> CLLocationCoordinate2D? {
        let status = await ensureAuthorization()
        guard status == .authorizedWhenInUse || status == .authorizedAlways else { return nil }
        if let cached = manager.location, abs(cached.timestamp.timeIntervalSinceNow) < 120 {
            return cached.coordinate
        }
        return await withCheckedContinuation { continuation in
            locationContinuations.append(continuation)
            manager.requestLocation()
        }
    }

    func geocode(address: String) async -> CLLocationCoordinate2D? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        _ = await ensureAuthorization()
        let placemarks = try? await CLGeocoder().geocodeAddressString(trimmed)
        return placemarks?.first?.location?.coordinate
    }

    private func ensureAuthorization() async -> CLAuthorizationStatus {
        authorizationStatus = manager.authorizationStatus
        guard authorizationStatus == .notDetermined else { return authorizationStatus }
        return await withCheckedContinuation { continuation in
            authContinuations.append(continuation)
            if authContinuations.count == 1 { manager.requestWhenInUseAuthorization() }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            authorizationStatus = status
            guard status != .notDetermined, !authContinuations.isEmpty else { return }
            let waiting = authContinuations
            authContinuations.removeAll()
            waiting.forEach { $0.resume(returning: status) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coord = locations.last?.coordinate
        Task { @MainActor in
            let continuations = locationContinuations
            locationContinuations.removeAll()
            continuations.forEach { $0.resume(returning: coord) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            let continuations = locationContinuations
            locationContinuations.removeAll()
            continuations.forEach { $0.resume(returning: nil) }
        }
    }
}

private let reminderCompleteActionIdentifier = "todo.reminder.complete"
private let reminderSnoozeActionIdentifier = "todo.reminder.snooze"

/// Every add / remove the app sends to Notification Center goes through this one serial queue, in call order.
///
/// `removePendingNotificationRequests` is a synchronous round trip to the system's notification service and
/// waits behind everything sent before it. On phones upgraded from earlier builds that service had become
/// slow, and a single remove on the main thread (the timer's, when the app went to or came from the
/// background) blocked it past the 10 s watchdog: the app was killed (0x8BADF00D, 1.0.2 build 20).
/// Here the main thread never waits; one queue keeps a remove from overtaking an add for the same id.
enum NotificationCenterQueue {
    private static let queue = DispatchQueue(label: "com.lingqi.chrono.notification-center", qos: .userInitiated)

    static func add(_ request: UNNotificationRequest) {
        queue.async { UNUserNotificationCenter.current().add(request, withCompletionHandler: nil) }
    }

    static func remove(pending: [String], delivered: [String] = []) {
        guard !pending.isEmpty || !delivered.isEmpty else { return }
        queue.async {
            let center = UNUserNotificationCenter.current()
            if !pending.isEmpty { center.removePendingNotificationRequests(withIdentifiers: pending) }
            if !delivered.isEmpty { center.removeDeliveredNotifications(withIdentifiers: delivered) }
        }
    }

    /// Runs `work` on the queue, after everything queued before it (it may block; it is off the main thread).
    static func perform(_ work: @escaping (UNUserNotificationCenter) -> Void) {
        queue.async { work(UNUserNotificationCenter.current()) }
    }
}

/// Schedules local notifications per reminder (due, early, snooze, and CoreLocation geofence).
/// Identifiers: "<reminderId>", "<reminderId>.early", "<reminderId>.snooze", "<reminderId>.location".
@MainActor
final class NotificationScheduler: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationScheduler()

    @Published var activeUrgentAlarm: UrgentAlarmItem?
    @Published var tappedItem: TappedItem?

    struct TappedItem: Identifiable {
        enum Target { case reminder(String), event(String) }
        let id = UUID()
        let target: Target
    }
    /// Set by the app, so an alarm's Stop button can queue the next occurrence of a repeating reminder.
    var rescheduleReminders: (@MainActor () -> Void)?
    private var alarmTimer: Timer?

    private let categoryIdentifier = "todo.reminder.actions"
    private var completeReminder: (@MainActor (String) -> Void)?
    /// An action can arrive before SwiftUI has created and injected the store on a cold launch.
    private var pendingCompletionIds = Set<String>()

    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    /// Hour used for all-day (date only) reminders, same as Apple Reminders.
    private let allDayHour = 9

    private override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
        #if targetEnvironment(macCatalyst)
        // Regions watched before a relaunch report to this delegate, so it must exist from launch.
        _ = MacGeofence.shared
        #endif
        let complete = UNNotificationAction(
            identifier: reminderCompleteActionIdentifier,
            title: String(localized: "Mark as Completed"),
            options: [.foreground]
        )
        let snooze = UNNotificationAction(
            identifier: reminderSnoozeActionIdentifier,
            title: String(localized: "Snooze 9 Minutes"),
            options: []
        )
        let category = UNNotificationCategory(
            identifier: categoryIdentifier,
            actions: [complete, snooze],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    // MARK: - Authorization

    func requestAuthorization() async {
        // Urgent alerts use TIME_SENSITIVE; critical alerts require an Apple entitlement
        // that this app does not ship, so no unsupported authorization is requested.
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    /// Connect notification actions to the app's single source of truth after it is created.
    func configure(completeReminder: @escaping @MainActor (String) -> Void) {
        self.completeReminder = completeReminder
        let pending = pendingCompletionIds
        pendingCompletionIds.removeAll()
        pending.forEach(completeReminder)
    }

    // MARK: - Scheduling

    /// `keepingSnooze` is for bulk rescheduling (launch, sync), which must not drop a running snooze.
    func schedule(_ r: Reminder, keepingSnooze: Bool = false) {
        let keep = keepingSnooze && !r.completed
        let previousChildren = Self.subtaskIds[r.id] ?? []
        cancel([r.id], keepingSnooze: keep)
        cancel(previousChildren, keepingSnooze: keep)
        scheduleAfterCancel(r, keepingSnooze: keepingSnooze)
    }

    /// Schedules many reminders at launch or after an import. Same result as calling `schedule` for each,
    /// but the old alerts are removed in one batch instead of two system calls per reminder (1000
    /// countdowns meant thousands of calls on the main thread while the app was starting).
    func scheduleAll(_ reminders: [Reminder], keepingSnooze: Bool = false) {
        guard !reminders.isEmpty else { return }
        // `keepingSnooze` only keeps a snooze for open reminders, so completed ones are cleared fully.
        let keep = reminders.filter { keepingSnooze && !$0.completed }
        let full = reminders.filter { !(keepingSnooze && !$0.completed) }
        for (group, keepSnooze) in [(keep, true), (full, false)] where !group.isEmpty {
            let ids = group.map(\.id)
            let previousChildren = ids.flatMap { Self.subtaskIds[$0] ?? [] }
            cancel(ids + previousChildren, keepingSnooze: keepSnooze)
        }
        for r in reminders { scheduleAfterCancel(r, keepingSnooze: keepingSnooze) }
    }

    /// The first timed alert `schedule` would set for this reminder (early or due), or nil when it would set
    /// none. Countdown uses it to schedule only its soonest alerts.
    func nextAlertDate(for r: Reminder, now: Date = Date()) -> Date? {
        guard !r.completed, r.dateEnabled, let due = r.dueAt else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = r.timeZone
        let earlyOffset = TimeInterval(max(0, r.earlyReminderMinutes ?? 0) * 60)
        // Same occurrence choice as `scheduleAfterCancel`.
        var occurrence = due
        if alertDate(for: occurrence, reminder: r, cal: cal) <= now,
           let rule = r.repeatRule, rule.isActive,
           var next = RepeatEngine.nextOccurrence(for: r, from: occurrence, now: now) {
            var steps = 0
            while alertDate(for: next, reminder: r, cal: cal) <= now && steps < 8 {
                steps += 1
                guard let later = RepeatEngine.nextOccurrence(for: r, from: next, now: next) else { break }
                next = later
            }
            occurrence = next
        }
        let dueFire = alertDate(for: occurrence, reminder: r, cal: cal)
        if earlyOffset > 0 {
            let earlyFire = dueFire.addingTimeInterval(-earlyOffset)
            if earlyFire > now { return earlyFire }
        }
        return dueFire > now ? dueFire : nil
    }

    /// `schedule` once the reminder's previous alerts are gone.
    private func scheduleAfterCancel(_ r: Reminder, keepingSnooze: Bool) {
        let keep = keepingSnooze && !r.completed
        // Apple Reminders already alerts for reminders mirrored from it.
        if Self.externalReminderIds.contains(r.id) && !Self.externalAlertsEnabled && !r.urgent { return }
        Self.subtaskIds[r.id] = r.subtasks.map(\.id)
        if !r.completed, r.dateEnabled, r.dueAt != nil {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = r.timeZone
            let now = Date()
            let earlyMinutes = max(0, r.earlyReminderMinutes ?? 0)
            let earlyOffset = TimeInterval(earlyMinutes * 60)

            // Keep the current due alert even when its early alert has already passed.
            var occurrence = r.dueAt!
            if alertDate(for: occurrence, reminder: r, cal: cal) <= now {
                guard let rule = r.repeatRule, rule.isActive,
                      var next = RepeatEngine.nextOccurrence(for: r, from: occurrence, now: now) else {
                    // Not repeating: the early alert may be past but the due alert can still be ahead.
                    scheduleRequests(for: r, occurrence: occurrence, earlyOffset: earlyOffset, cal: cal, now: now)
                    scheduleSubtasks(r, keepingSnooze: keep)
                    return
                }
                var steps = 0
                while alertDate(for: next, reminder: r, cal: cal) <= now && steps < 8 {
                    steps += 1
                    guard let later = RepeatEngine.nextOccurrence(for: r, from: next, now: next) else { break }
                    next = later
                }
                occurrence = next
            }
            scheduleRequests(for: r, occurrence: occurrence, earlyOffset: earlyOffset, cal: cal, now: now)
        }
        scheduleLocationAlert(for: r)
        scheduleSubtasks(r, keepingSnooze: keep)
    }

    private func scheduleLocationAlert(for r: Reminder) {
        guard !r.completed, r.locationEnabled,
              (r.locationPreset == .current || r.locationPreset == .home || r.locationPreset == .custom),
              let lat = r.locationLatitude, let lon = r.locationLongitude else { return }
        let region = CLCircularRegion(
            center: CLLocationCoordinate2D(latitude: lat, longitude: lon),
            radius: 150,
            identifier: "\(r.id).region"
        )
        region.notifyOnEntry = (r.locationTrigger == .arriving)
        region.notifyOnExit = (r.locationTrigger == .leaving)
        let content = UNMutableNotificationContent()
        let title = r.title.trimmingCharacters(in: .whitespacesAndNewlines)
        content.title = title.isEmpty ? String(localized: "Reminder") : title
        content.body = r.notes.isEmpty ? r.locationPreset.title : r.notes
        content.sound = .default
        content.threadIdentifier = "reminders"
        content.categoryIdentifier = categoryIdentifier
        content.userInfo = ["reminderId": r.id, "urgent": r.urgent]
        if r.urgent { content.interruptionLevel = .timeSensitive }
        #if targetEnvironment(macCatalyst)
        // A Mac has no region-triggered notifications: Chrono watches the region itself while running.
        MacGeofence.shared.watch(region, reminderId: r.id, content: content, urgent: r.urgent)
        #else
        let trigger = UNLocationNotificationTrigger(region: region, repeats: false)
        let request = UNNotificationRequest(identifier: "\(r.id).location", content: content, trigger: trigger)
        NotificationCenterQueue.add(request)
        #endif
    }

    private func scheduleSubtasks(_ parent: Reminder, keepingSnooze: Bool) {
        for subtask in parent.subtasks {
            guard let detail = subtask.notificationReminder else {
                cancel([subtask.id])
                continue
            }
            schedule(detail, keepingSnooze: keepingSnooze)
        }
    }

    /// Removes pending and delivered notifications (due + early + snooze + location + child alarms) for reminder ids.
    func cancel(_ ids: [String], keepingSnooze: Bool = false) {
        guard !ids.isEmpty else { return }
        let suffixes = keepingSnooze ? ["", ".early", ".location"] : ["", ".early", ".snooze", ".location"]
        let children = ids.flatMap { Self.subtaskIds[$0] ?? [] }
        let identifiers = (ids + children).flatMap { id in suffixes.map { id + $0 } }
        NotificationCenterQueue.remove(pending: identifiers, delivered: identifiers)
        #if targetEnvironment(macCatalyst)
        MacGeofence.shared.stop(reminderIds: ids + children)
        #endif
        // Bulk rescheduling also leaves a ringing urgent alarm and its follow-ups alone.
        UrgentAlarms.cancel(identifiers, keepingStarted: keepingSnooze)
        for id in ids { Self.subtaskIds.removeValue(forKey: id) }
    }

    /// Child notification identities retained so removing a subtask also removes its alarm.
    private static var subtaskIds: [String: [String]] = [:]
    /// Reminders (and their subtasks) mirrored from Apple Reminders; kept current by ReminderStore.
    static var externalReminderIds: Set<String> = []
    /// "Also remind with Chrono" in the Apple Reminders settings.
    static var externalAlertsEnabled: Bool { UserDefaults.standard.bool(forKey: "apple.reminders.extraAlerts") }

    // MARK: - Helpers

    /// Due instant, or 9:00 that day for date-only reminders.
    private func alertDate(for occurrence: Date, reminder r: Reminder, cal: Calendar) -> Date {
        guard !r.timeEnabled else { return occurrence }
        var c = cal.dateComponents([.year, .month, .day], from: occurrence)
        c.hour = allDayHour
        c.minute = 0
        c.second = 0
        return cal.date(from: c) ?? occurrence
    }

    private func scheduleRequests(for r: Reminder, occurrence: Date, earlyOffset: TimeInterval, cal: Calendar, now: Date) {
        let dueFire = alertDate(for: occurrence, reminder: r, cal: cal)
        if earlyOffset > 0 {
            let earlyFire = dueFire.addingTimeInterval(-earlyOffset)
            if earlyFire > now { add(id: "\(r.id).early", reminder: r, at: earlyFire, cal: cal) }
        }
        if dueFire > now { add(id: r.id, reminder: r, at: dueFire, cal: cal) }
    }

    private func add(id: String, reminder r: Reminder, at fireDate: Date, cal: Calendar) {
        let content = UNMutableNotificationContent()
        let title = r.title.trimmingCharacters(in: .whitespacesAndNewlines)
        content.title = title.isEmpty ? String(localized: "Reminder") : title
        content.body = r.notes
        content.sound = .default
        content.threadIdentifier = "reminders"
        content.categoryIdentifier = categoryIdentifier
        content.userInfo = ["reminderId": r.id]
        if r.urgent { content.interruptionLevel = .timeSensitive }

        var comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fireDate)
        comps.timeZone = cal.timeZone
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        // The due alert of an urgent reminder is a system alarm; its early alert stays a notification.
        if r.urgent, id == r.id, UrgentAlarms.isAuthorized {
            UrgentAlarms.schedule(identifier: id, reminderId: r.id, title: content.title,
                                  at: fireDate, fallback: request)
        } else {
            NotificationCenterQueue.add(request)
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Show banners while the app is in the foreground, and trigger the urgent full-screen alarm UI.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let content = notification.request.content
        if content.interruptionLevel == .timeSensitive,
           let id = content.userInfo["reminderId"] as? String {
            let title = content.title
            let body = content.body
            Task { @MainActor in self.presentUrgentAlarm(id: id, title: title, notes: body) }
        }
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let notification = response.notification
        let content = notification.request.content
        let id = content.userInfo["reminderId"] as? String
        switch response.actionIdentifier {
        case reminderCompleteActionIdentifier:
            if let id {
                Task { @MainActor in self.complete(id) }
            }
        case reminderSnoozeActionIdentifier:
            if let id {
                Task { @MainActor in
                    self.scheduleSnooze(
                        id: id,
                        title: content.title,
                        body: content.body,
                        urgent: content.interruptionLevel == .timeSensitive
                    )
                }
            }
        case UNNotificationDefaultActionIdentifier:
            let target: TappedItem.Target?
            if let id {
                target = .reminder(id)
            } else if let eventId = content.userInfo["eventId"] as? String {
                target = .event(eventId)
            } else {
                target = nil
            }
            if let target {
                Task { @MainActor in
                    self.tappedItem = TappedItem(target: target)
                    completionHandler()
                }
                return
            }
        default:
            break
        }
        completionHandler()
    }

    func presentUrgentAlarm(id: String, title: String, notes: String) {
        activeUrgentAlarm = UrgentAlarmItem(id: id, title: title, notes: notes)
        startAlarmSound()
    }

    func snoozeActiveUrgentAlarm() {
        guard let alarm = activeUrgentAlarm else { return }
        scheduleSnooze(id: alarm.id, title: alarm.title, body: alarm.notes, urgent: true)
        stopActiveUrgentAlarm()
    }

    func completeActiveUrgentAlarm() {
        guard let alarm = activeUrgentAlarm else { return }
        complete(alarm.id)
        stopActiveUrgentAlarm()
    }

    func stopActiveUrgentAlarm() {
        alarmTimer?.invalidate()
        alarmTimer = nil
        activeUrgentAlarm = nil
    }

    private func startAlarmSound() {
        alarmTimer?.invalidate()
        AudioServicesPlayAlertSound(SystemSoundID(1005))
        alarmTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard self?.activeUrgentAlarm != nil else { return }
                AudioServicesPlayAlertSound(SystemSoundID(1005))
            }
        }
    }

    func scheduleSnooze(id: String, title: String, body: String, urgent: Bool) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = "reminders"
        content.categoryIdentifier = categoryIdentifier
        content.userInfo = ["reminderId": id, "urgent": urgent]
        if urgent { content.interruptionLevel = .timeSensitive }
        let request = UNNotificationRequest(
            identifier: "\(id).snooze",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 9 * 60, repeats: false)
        )
        NotificationCenterQueue.remove(pending: ["\(id).snooze"])
        UrgentAlarms.cancel(["\(id).snooze"])
        if urgent, UrgentAlarms.isAuthorized {
            UrgentAlarms.schedule(identifier: "\(id).snooze", reminderId: id, title: title,
                                  at: Date().addingTimeInterval(9 * 60), fallback: request)
        } else {
            NotificationCenterQueue.add(request)
        }
    }

    private func complete(_ id: String) {
        if let completeReminder {
            completeReminder(id)
        } else {
            pendingCompletionIds.insert(id)
        }
    }
}
