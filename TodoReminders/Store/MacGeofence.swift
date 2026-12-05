#if targetEnvironment(macCatalyst)
import Foundation
import CoreLocation
import UserNotifications

/// Location reminders on a Mac. macOS has no region-triggered notifications
/// (`UNLocationNotificationTrigger` is iPhone / iPad only), so while Chrono is running it watches the
/// regions itself with CoreLocation region monitoring and posts the alert when the Mac arrives at or
/// leaves the place. Regions and their alerts are kept across launches.
@MainActor
final class MacGeofence: NSObject, CLLocationManagerDelegate {
    static let shared = MacGeofence()

    /// The alert to post for one watched region, keyed by region identifier ("<reminderId>.region").
    private struct Pending: Codable {
        let reminderId: String
        let title: String
        let body: String
        let urgent: Bool
        let category: String
    }

    private let manager = CLLocationManager()
    private let storeKey = "macGeofence.pending"

    private var pending: [String: Pending] {
        get {
            UserDefaults.standard.data(forKey: storeKey)
                .flatMap { try? JSONDecoder().decode([String: Pending].self, from: $0) } ?? [:]
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: storeKey) }
    }

    private override init() {
        super.init()
        manager.delegate = self
    }

    /// Starts watching `region` and remembers the alert to post for it.
    func watch(_ region: CLCircularRegion, reminderId: String, content: UNNotificationContent, urgent: Bool) {
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        var all = pending
        all[region.identifier] = Pending(reminderId: reminderId, title: content.title, body: content.body,
                                         urgent: urgent, category: content.categoryIdentifier)
        pending = all
        if manager.authorizationStatus == .notDetermined {
            manager.requestAlwaysAuthorization()
        }
        manager.startMonitoring(for: region)
    }

    /// Stops watching the regions of these reminders.
    func stop(reminderIds: [String]) {
        let ids = Set(reminderIds.map { "\($0).region" })
        guard !ids.isEmpty else { return }
        for region in manager.monitoredRegions where ids.contains(region.identifier) {
            manager.stopMonitoring(for: region)
        }
        var all = pending
        for id in ids { all.removeValue(forKey: id) }
        pending = all
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        let id = region.identifier
        Task { @MainActor in self.fire(id) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        let id = region.identifier
        Task { @MainActor in self.fire(id) }
    }

    /// The system only reports the crossing each region was set up for (entry or exit), so any
    /// report is the one the reminder asked for. Location alerts do not repeat.
    private func fire(_ regionId: String) {
        guard let alert = pending[regionId] else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        content.threadIdentifier = "reminders"
        content.categoryIdentifier = alert.category
        content.userInfo = ["reminderId": alert.reminderId, "urgent": alert.urgent]
        if alert.urgent { content.interruptionLevel = .timeSensitive }
        let request = UNNotificationRequest(identifier: "\(alert.reminderId).location", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
        stop(reminderIds: [alert.reminderId])
    }
}
#endif
