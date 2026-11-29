import Foundation
import UserNotifications

/// Schedules one local notification per reminder (next occurrence only, plus an optional
/// early alert). Identifiers: "<reminderId>" for the due alert, "<reminderId>.early" for the early one.
/// All entry points are synchronous fire-and-forget so the store can call them inline.
@MainActor
final class NotificationScheduler: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationScheduler()

    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    /// Hour used for all-day (date only) reminders, same as Apple Reminders.
    private let allDayHour = 9

    private override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    // MARK: - Authorization

    func requestAuthorization() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    // MARK: - Scheduling

    func schedule(_ r: Reminder) {
        cancel([r.id])
        guard !r.completed, r.dateEnabled, let due = r.dueAt else { return }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = r.timeZone
        let now = Date()
        let earlyMinutes = max(0, r.earlyReminderMinutes ?? 0)
        let earlyOffset = TimeInterval(earlyMinutes * 60)

        // Pick the first occurrence whose earliest alert is still in the future.
        var occurrence = due
        if alertDate(for: occurrence, reminder: r, cal: cal).addingTimeInterval(-earlyOffset) <= now {
            guard let rule = r.repeatRule, rule.isActive,
                  var next = RepeatEngine.nextOccurrence(for: r, from: due, now: now) else {
                // Not repeating: the early alert may be past but the due alert can still be ahead.
                scheduleRequests(for: r, occurrence: due, earlyOffset: earlyOffset, cal: cal, now: now)
                return
            }
            var steps = 0
            while alertDate(for: next, reminder: r, cal: cal).addingTimeInterval(-earlyOffset) <= now && steps < 8 {
                steps += 1
                guard let later = RepeatEngine.nextOccurrence(for: r, from: next, now: next) else { break }
                next = later
            }
            occurrence = next
        }
        scheduleRequests(for: r, occurrence: occurrence, earlyOffset: earlyOffset, cal: cal, now: now)
    }

    /// Removes pending and delivered notifications (due + early) for the given reminder ids.
    func cancel(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let all = ids.flatMap { [$0, "\($0).early"] }
        center.removePendingNotificationRequests(withIdentifiers: all)
        center.removeDeliveredNotifications(withIdentifiers: all)
    }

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
        completionHandler()
    }
}
