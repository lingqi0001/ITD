import Foundation
import SwiftUI
import UserNotifications
import CryptoKit
#if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
import AlarmKit
import AppIntents
#endif

/// System alarms (AlarmKit, iOS 26+) for urgent reminders: full screen, rings through Silent and Focus.
/// Older systems, or a declined permission, keep the Time Sensitive notification instead.
@MainActor
enum UrgentAlarms {
    /// Alarm calls are asynchronous; they run one after another so a cancel never overtakes a schedule.
    private static var queue: Task<Void, Never>?
    /// Bumped by every schedule / cancel, so a failed alarm only falls back while it is still wanted.
    private static var generations: [String: Int] = [:]
    private static var observing = false
    private static let authorizedKey = "urgentAlarms.authorized"
    private static let scheduledKey = "urgentAlarms.scheduled"
    /// An ignored alarm rings again this many times, this far apart.
    private static let followUps = 1...2
    private static let followUpInterval: TimeInterval = 9 * 60

    /// One scheduled alarm. `base` is when its ring chain (original + follow-ups) starts.
    private struct Entry: Codable {
        let identifier: String
        let base: Date
    }

    /// Scheduled alarms by alarm id, saved so they can be cancelled after a relaunch.
    private static var scheduled: [String: Entry] {
        get {
            UserDefaults.standard.data(forKey: scheduledKey)
                .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: scheduledKey) }
    }

    /// The alarm itself and its follow-ups.
    private static func chain(_ identifier: String) -> [String] {
        [identifier] + followUps.map { "\(identifier).again\($0)" }
    }

    /// AlarmKit is iPhone/iPad only in practice: the iOS app running on a Mac keeps the Time
    /// Sensitive notification path instead of asking for (or scheduling) system alarms.
    nonisolated static var alarmsSupported: Bool {
        !ProcessInfo.processInfo.isiOSAppOnMac && !ProcessInfo.processInfo.isMacCatalystApp
    }

    static var isAuthorized: Bool {
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
        if #available(iOS 26.0, *), alarmsSupported { return AlarmManager.shared.authorizationState == .authorized }
        #endif
        return false
    }

    /// Asks the first time Urgent is switched on; does nothing once the user has answered.
    nonisolated static func requestAuthorizationIfNeeded() {
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
        if #available(iOS 26.0, *), alarmsSupported, AlarmManager.shared.authorizationState == .notDetermined {
            Task { _ = try? await AlarmManager.shared.requestAuthorization() }
        }
        #endif
    }

    /// Calls `onAuthorized` once each time permission is newly granted (dialog or Settings),
    /// so already saved urgent reminders move from notifications to alarms.
    static func observeAuthorization(_ onAuthorized: @escaping @MainActor () -> Void) {
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
        guard #available(iOS 26.0, *), alarmsSupported, !observing else { return }
        observing = true
        let apply: @MainActor (Bool) -> Void = { granted in
            let was = UserDefaults.standard.bool(forKey: authorizedKey)
            UserDefaults.standard.set(granted, forKey: authorizedKey)
            if granted, !was { onAuthorized() }
        }
        apply(isAuthorized)
        Task { @MainActor in
            for await state in AlarmManager.shared.authorizationUpdates { apply(state == .authorized) }
        }
        #endif
    }

    /// Schedules a system alarm plus its follow-ups. `fallback` is posted if the system refuses
    /// the first one (e.g. alarm limit).
    static func schedule(identifier: String, reminderId: String, title: String, at date: Date,
                         fallback: UNNotificationRequest) {
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
        guard #available(iOS 26.0, *), alarmsSupported else { return }
        for (index, ring) in chain(identifier).enumerated() {
            let generation = bump(ring)
            let fireDate = date.addingTimeInterval(Double(index) * followUpInterval)
            enqueue {
                guard generations[ring] == generation else { return }
                // The fire time is part of the id, so the next occurrence never collides with a ringing one.
                let id = alarmID("\(ring)@\(Int(fireDate.timeIntervalSince1970))")
                do {
                    scheduled[id.uuidString] = Entry(identifier: ring, base: date)
                    try await add(id: id, reminderId: reminderId, title: title, at: fireDate)
                } catch {
                    let alreadyThere = ((try? AlarmManager.shared.alarms) ?? []).contains { $0.id == id }
                    guard !alreadyThere else { return }
                    scheduled[id.uuidString] = nil
                    guard index == 0, generations[ring] == generation else { return }
                    try? await UNUserNotificationCenter.current().add(fallback)
                }
            }
        }
        #endif
    }

    /// Cancels these alarms and their follow-ups. `keepingStarted` (bulk rescheduling) leaves alone
    /// chains whose first ring is already due: they are ringing or still have follow-ups to come.
    static func cancel(_ identifiers: [String], keepingStarted: Bool = false) {
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
        guard #available(iOS 26.0, *), alarmsSupported else { return }
        let rings = Set(identifiers.flatMap(chain))
        rings.forEach { _ = bump($0) }
        remove { rings.contains($0.identifier) && !(keepingStarted && $0.base <= Date()) }
        #endif
    }

    /// Stop / Snooze on an alarm: drops what is left of the ring chains already under way.
    static func stopRinging(reminderId: String) {
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
        guard #available(iOS 26.0, *), alarmsSupported else { return }
        let rings = Set([reminderId, "\(reminderId).snooze"].flatMap(chain))
        remove { rings.contains($0.identifier) && $0.base <= Date() }
        #endif
    }

    #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
    @available(iOS 26.0, *)
    private static func remove(where matches: @escaping (Entry) -> Bool) {
        // Without permission there are no alarms to remove.
        guard isAuthorized else { return }
        enqueue {
            var saved = scheduled
            guard !saved.isEmpty else { return }
            guard let alarms = try? AlarmManager.shared.alarms else { return }
            let existing = Set(alarms.map(\.id.uuidString))
            for (key, entry) in saved {
                if !existing.contains(key) {
                    saved[key] = nil
                } else if matches(entry), let id = UUID(uuidString: key) {
                    try? AlarmManager.shared.cancel(id: id)
                    saved[key] = nil
                }
            }
            scheduled = saved
        }
    }
    #endif

    /// Waits for queued alarm calls, for callers running in the background.
    static func flush() async {
        await queue?.value
    }

    private static func bump(_ identifier: String) -> Int {
        let next = (generations[identifier] ?? 0) + 1
        generations[identifier] = next
        return next
    }

    private static func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = queue
        queue = Task { @MainActor in
            await previous?.value
            await work()
        }
    }

    /// Stable alarm id derived from the notification identifier, so it can be cancelled after a relaunch.
    private static func alarmID(_ identifier: String) -> UUID {
        let b = Array(SHA256.hash(data: Data(identifier.utf8)))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
    @available(iOS 26.0, *)
    private static func add(id: UUID, reminderId: String, title: String, at date: Date) async throws {
        let snooze = AlarmButton(text: "Snooze 9 Minutes", textColor: .white, systemImageName: "zzz")
        let heading: LocalizedStringResource = "\(title)"
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(title: heading, secondaryButton: snooze,
                                            secondaryButtonBehavior: .custom)
        } else {
            alert = AlarmPresentation.Alert(title: heading,
                                            stopButton: AlarmButton(text: "Stop", textColor: .white,
                                                                    systemImageName: "stop.fill"),
                                            secondaryButton: snooze,
                                            secondaryButtonBehavior: .custom)
        }
        let attributes = AlarmAttributes<UrgentAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert),
            metadata: nil,
            tintColor: .red
        )
        let configuration = AlarmManager.AlarmConfiguration<UrgentAlarmMetadata>(
            countdownDuration: nil,
            schedule: .fixed(date),
            attributes: attributes,
            stopIntent: StopUrgentAlarmIntent(reminderID: reminderId),
            secondaryIntent: SnoozeUrgentAlarmIntent(alarmID: id.uuidString, reminderID: reminderId, title: title)
        )
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }
    #endif
}

#if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
@available(iOS 26.0, *)
struct UrgentAlarmMetadata: AlarmMetadata {}

/// The alarm's Stop button: no more follow-ups, and a repeating reminder gets its next alarm.
@available(iOS 26.0, *)
struct StopUrgentAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Reminder") var reminderID: String

    init() {}

    init(reminderID: String) {
        self.reminderID = reminderID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        UrgentAlarms.stopRinging(reminderId: reminderID)
        NotificationScheduler.shared.rescheduleReminders?()
        await UrgentAlarms.flush()
        return .result()
    }
}

/// The alarm's Snooze button: silences it and sets another alarm 9 minutes later.
@available(iOS 26.0, *)
struct SnoozeUrgentAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Snooze 9 Minutes"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Alarm") var alarmID: String
    @Parameter(title: "Reminder") var reminderID: String
    @Parameter(title: "Title") var reminderTitle: String

    init() {}

    init(alarmID: String, reminderID: String, title: String) {
        self.alarmID = alarmID
        self.reminderID = reminderID
        self.reminderTitle = title
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) { try? AlarmManager.shared.stop(id: id) }
        UrgentAlarms.stopRinging(reminderId: reminderID)
        NotificationScheduler.shared.scheduleSnooze(id: reminderID, title: reminderTitle, body: "", urgent: true)
        await UrgentAlarms.flush()
        return .result()
    }
}
#endif
