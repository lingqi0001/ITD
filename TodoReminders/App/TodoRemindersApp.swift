import SwiftUI

@main
struct TodoRemindersApp: App {
    @StateObject private var store: ReminderStore
    @StateObject private var countdownStore: CountdownStore
    @StateObject private var calendarStore: CalendarStore
    @StateObject private var timerStore: TimerStore
    @StateObject private var backupService: TodoBackupService
    @StateObject private var cloudSync: CloudSyncService
    @StateObject private var sharing = SharingService()

    init() {
        // Attach the notification delegate before any notification can arrive.
        _ = NotificationScheduler.shared
        let reminders = ReminderStore()
        let countdowns = CountdownStore()
        let calendars = CalendarStore()
        let timer = TimerStore()
        let backup = TodoBackupService(reminders: reminders, calendar: calendars, countdown: countdowns, timer: timer)
        _store = StateObject(wrappedValue: reminders)
        _countdownStore = StateObject(wrappedValue: countdowns)
        _calendarStore = StateObject(wrappedValue: calendars)
        _timerStore = StateObject(wrappedValue: timer)
        _backupService = StateObject(wrappedValue: backup)
        _cloudSync = StateObject(wrappedValue: CloudSyncService(backup: backup))
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(store)
                .environmentObject(countdownStore)
                .environmentObject(calendarStore)
                .environmentObject(timerStore)
                .environmentObject(backupService)
                .environmentObject(cloudSync)
                .environmentObject(sharing)
                .task { await NotificationScheduler.shared.requestAuthorization() }
                // Android CloudSyncManager: local edits schedule a debounced upload.
                .onReceive(store.$revision.dropFirst()) { _ in cloudSync.localChanged() }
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
    @EnvironmentObject private var store: ReminderStore
    @SceneStorage("rootTab") private var tab = "reminders"
    @AppStorage("app.appearance") private var appearance = "system"
    @AppStorage("app.language") private var appLanguage = "system"
    @AppStorage("navigation.calendar") private var showCalendar = true
    @AppStorage("navigation.countdown") private var showCountdown = true
    @AppStorage("navigation.quadrant") private var showQuadrant = true
    @AppStorage("navigation.timer") private var showTimer = true
    @State private var utility: AppUtility?

    var body: some View {
        TabView(selection: $tab) {
            HomeView()
                .tabItem { Label("Reminders", systemImage: "checklist") }
                .tag("reminders")
            if showCalendar {
                CalendarRootView().tabItem { Label("Calendar", systemImage: "calendar") }.tag("calendar")
            }
            if showCountdown {
                CountdownRootView().tabItem { Label("Countdown", systemImage: "hourglass") }.tag("countdown")
            }
            if showQuadrant {
                QuadrantRootView().tabItem { Label("Quadrant", systemImage: "square.grid.2x2") }.tag("quadrant")
            }
            if showTimer {
                TimerRootView().tabItem { Label("Timer", systemImage: "timer") }.tag("timer")
            }
        }
        .environment(\.openAppUtility, { utility = $0 })
        .environment(\.locale, selectedLocale)
        .task {
            NotificationScheduler.shared.configure { reminderId in
                store.toggleCompleted(reminderId)
            }
        }
        .preferredColorScheme(appearance == "light" ? .light : (appearance == "dark" ? .dark : nil))
        .onChange(of: showCalendar, initial: true) { _, shown in if !shown && tab == "calendar" { tab = "reminders" } }
        .onChange(of: showCountdown, initial: true) { _, shown in if !shown && tab == "countdown" { tab = "reminders" } }
        .onChange(of: showQuadrant, initial: true) { _, shown in if !shown && tab == "quadrant" { tab = "reminders" } }
        .onChange(of: showTimer, initial: true) { _, shown in if !shown && tab == "timer" { tab = "reminders" } }
        .sheet(item: $utility) { item in
            switch item {
            case .settings: AppSettingsSheet()
            case .sync: AppSyncSheet()
            case .timerSkin: TimerSkinSheet()
            }
        }
    }

    private var selectedLocale: Locale {
        switch appLanguage {
        case "en": Locale(identifier: "en")
        case "zh": Locale(identifier: "zh-Hans")
        default: .current
        }
    }
}
