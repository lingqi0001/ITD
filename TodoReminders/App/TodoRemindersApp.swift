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

/// App sections. Each root view owns its own NavigationStack. Tabs stay alive in a ZStack (like a
/// TabView) but the bar is the Android-style floating chrome, so the "+" and the bar coexist.
struct RootTabView: View {
    @EnvironmentObject private var store: ReminderStore
    @StateObject private var chrome = AppChrome()
    @SceneStorage("rootTab") private var storedTab = "reminders"
    @AppStorage("app.appearance") private var appearance = "system"
    @AppStorage("app.language") private var appLanguage = "system"
    @AppStorage("navigation.calendar") private var showCalendar = true
    @AppStorage("navigation.countdown") private var showCountdown = true
    @AppStorage("navigation.quadrant") private var showQuadrant = true
    @AppStorage("navigation.timer") private var showTimer = true
    @State private var utility: AppUtility?
    /// Tabs are built the first time they are opened, then kept so their state survives switching.
    @State private var loaded: Set<AppTab> = []

    /// Android order: Reminders, Calendar, Countdown, Timer, Matrix.
    private var tabs: [AppTab] {
        AppTab.allCases.filter { tab in
            switch tab {
            case .reminders: true
            case .calendar: showCalendar
            case .countdown: showCountdown
            case .timer: showTimer
            case .quadrant: showQuadrant
            }
        }
    }

    var body: some View {
        ZStack {
            ForEach(tabs) { tab in
                if loaded.contains(tab) || chrome.tab == tab {
                    let selected = chrome.tab == tab
                    tabContent(tab)
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            Color.clear.frame(height: chrome.bottomReserve(for: tab))
                        }
                        .opacity(selected ? 1 : 0)
                        .allowsHitTesting(selected)
                        .accessibilityHidden(!selected)
                        .zIndex(selected ? 1 : 0)
                }
            }
        }
        .animation(.easeInOut(duration: 0.22), value: chrome.tab)
        .overlay { FloatingAppChrome(tabs: tabs) }
        .environmentObject(chrome)
        .environment(\.openAppUtility, { utility = $0 })
        .environment(\.locale, selectedLocale)
        .task {
            NotificationScheduler.shared.configure { reminderId in
                store.toggleCompleted(reminderId)
            }
        }
        .onAppear {
            chrome.tab = AppTab(rawValue: storedTab) ?? .reminders
            loaded.insert(chrome.tab)
        }
        .onChange(of: chrome.tab) { _, tab in
            storedTab = tab.rawValue
            loaded.insert(tab)
        }
        .preferredColorScheme(appearance == "light" ? .light : (appearance == "dark" ? .dark : nil))
        .onChange(of: tabs) { _, shown in
            if !shown.contains(chrome.tab) { chrome.tab = .reminders }
        }
        .sheet(item: $utility) { item in
            switch item {
            case .settings: AppSettingsSheet()
            case .sync: AppSyncSheet()
            case .timerSkin: TimerSkinSheet()
            }
        }
    }

    @ViewBuilder
    private func tabContent(_ tab: AppTab) -> some View {
        switch tab {
        case .reminders: HomeView()
        case .calendar: CalendarRootView()
        case .countdown: CountdownRootView()
        case .timer: TimerRootView()
        case .quadrant: QuadrantRootView()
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
