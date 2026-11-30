import Foundation
import UserNotifications

private let reminderCompleteActionIdentifier = "todo.reminder.complete"
private let reminderSnoozeActionIdentifier = "todo.reminder.snooze"

/// Schedules one local notification per reminder (next occurrence only, plus an optional
/// early alert). Identifiers: "<reminderId>" for the due alert, "<reminderId>.early" for the early one.
/// All entry points are synchronous fire-and-forget so the store can call them inline.
@MainActor
final class NotificationScheduler: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationScheduler()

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

    func schedule(_ r: Reminder) {
        let previousChildren = Self.subtaskIds[r.id] ?? []
        cancel([r.id])
        cancel(previousChildren)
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
                    scheduleSubtasks(r)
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
        scheduleSubtasks(r)
    }

    private func scheduleSubtasks(_ parent: Reminder) {
        for subtask in parent.subtasks {
            guard let detail = subtask.notificationReminder else {
                cancel([subtask.id])
                continue
            }
            schedule(detail)
        }
    }

    /// Removes pending and delivered notifications (due + early + snooze + child alarms) for reminder ids.
    func cancel(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        var identifiers = ids.flatMap { [$0, "\($0).early", "\($0).snooze"] }
        let children = ids.flatMap { Self.subtaskIds[$0] ?? [] }
        identifiers.append(contentsOf: children.flatMap { [$0, "\($0).early", "\($0).snooze"] })
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        for id in ids { Self.subtaskIds.removeValue(forKey: id) }
    }

    /// Child notification identities retained so removing a subtask also removes its alarm.
    private static var subtaskIds: [String: [String]] = [:]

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
        center.add(request, withCompletionHandler: nil)
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Show banners while the app is in the foreground.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let notification = response.notification
        let id = notification.request.content.userInfo["reminderId"] as? String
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
                        title: notification.request.content.title,
                        body: notification.request.content.body,
                        urgent: notification.request.content.interruptionLevel == .timeSensitive
                    )
                }
            }
        default:
            break
        }
        completionHandler()
    }

    private func scheduleSnooze(id: String, title: String, body: String, urgent: Bool) {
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
        center.removePendingNotificationRequests(withIdentifiers: ["\(id).snooze"])
        center.add(request, withCompletionHandler: nil)
    }

    private func complete(_ id: String) {
        if let completeReminder {
            completeReminder(id)
        } else {
            pendingCompletionIds.insert(id)
        }
    }
}
