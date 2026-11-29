import SwiftUI

@main
struct TodoRemindersApp: App {
    @StateObject private var store = ReminderStore()
    @StateObject private var countdownStore = CountdownStore()
    @StateObject private var calendarStore = CalendarStore()
    @StateObject private var timerStore = TimerStore()

    init() {
        // Attach the notification delegate before any notification can arrive.
        _ = NotificationScheduler.shared
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(store)
                .environmentObject(countdownStore)
                .environmentObject(calendarStore)
                .environmentObject(timerStore)
                .task { await NotificationScheduler.shared.requestAuthorization() }
        }
    }
}

/// Navigation destinations pushed from the reminders home screen.
enum HomeRoute: Hashable {
    case list(String)
    case smart(SmartListKind)
}

/// App sections. Each root view owns its own NavigationStack.
struct RootTabView: View {
    @SceneStorage("rootTab") private var tab = "reminders"

    var body: some View {
        TabView(selection: $tab) {
            HomeView()
                .tabItem { Label("Reminders", systemImage: "checklist") }
                .tag("reminders")
            CalendarRootView()
                .tabItem { Label("Calendar", systemImage: "calendar") }
                .tag("calendar")
            CountdownRootView()
                .tabItem { Label("Countdown", systemImage: "hourglass") }
                .tag("countdown")
            QuadrantRootView()
                .tabItem { Label("Quadrant", systemImage: "square.grid.2x2") }
                .tag("quadrant")
            TimerRootView()
                .tabItem { Label("Timer", systemImage: "timer") }
                .tag("timer")
        }
    }
}
