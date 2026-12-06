import SwiftUI

/// The app-wide stores, kept so a presented sheet can be handed them again.
///
/// Mac Catalyst (macOS 27.0.1, TestFlight 1.0.1 (17)) built the add-widget sheet's hosting controller
/// without the window's environment objects, and its first `@EnvironmentObject ReminderStore` hit
/// SwiftUI's "No ObservableObject found" trap. Every sheet / cover / popover therefore re-injects them
/// with `.appStores()` instead of relying on the presenter's environment reaching it.
@MainActor
enum AppStores {
    fileprivate struct Stores {
        let reminders: ReminderStore
        let countdowns: CountdownStore
        let calendars: CalendarStore
        let timer: TimerStore
        let courses: CourseStore
        let backup: TodoBackupService
        let cloudSync: CloudSyncService
        let sharing: SharingService
    }

    fileprivate static var current: Stores?

    /// Called once by the app when the root scene is built.
    static func register(reminders: ReminderStore, countdowns: CountdownStore, calendars: CalendarStore,
                         timer: TimerStore, courses: CourseStore, backup: TodoBackupService,
                         cloudSync: CloudSyncService, sharing: SharingService) {
        guard current == nil else { return }
        current = Stores(reminders: reminders, countdowns: countdowns, calendars: calendars, timer: timer,
                      courses: courses, backup: backup, cloudSync: cloudSync, sharing: sharing)
    }
}

private struct AppStoresModifier: ViewModifier {
    func body(content: Content) -> some View {
        // Previews never register, and keep whatever stores they inject themselves.
        if let stores = AppStores.current {
            content
                .environmentObject(stores.reminders)
                .environmentObject(stores.countdowns)
                .environmentObject(stores.calendars)
                .environmentObject(stores.timer)
                .environmentObject(stores.courses)
                .environmentObject(stores.backup)
                .environmentObject(stores.cloudSync)
                .environmentObject(stores.sharing)
                .environment(\.timerStoreRef, stores.timer)
                .environment(\.countdownStoreRef, stores.countdowns)
        } else {
            content
        }
    }
}

extension View {
    /// Re-injects the app-wide stores. Apply to the content of every sheet, full-screen cover and popover.
    func appStores() -> some View {
        modifier(AppStoresModifier())
    }
}
