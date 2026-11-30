import SwiftUI

@main
struct TodoRemindersApp: App {
    @StateObject private var store: ReminderStore
    @StateObject private var countdownStore: CountdownStore
    @StateObject private var calendarStore: CalendarStore
    @StateObject private var timerStore: TimerStore
    @StateObject private var courseStore: CourseStore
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
        let courses = CourseStore()
        let backup = TodoBackupService(reminders: reminders, calendar: calendars, countdown: countdowns, timer: timer, courses: courses)
        _store = StateObject(wrappedValue: reminders)
        _countdownStore = StateObject(wrappedValue: countdowns)
        _calendarStore = StateObject(wrappedValue: calendars)
        _timerStore = StateObject(wrappedValue: timer)
        _courseStore = StateObject(wrappedValue: courses)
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
                .environmentObject(courseStore)
                .environmentObject(backupService)
                .environmentObject(cloudSync)
                .environmentObject(sharing)
                .environment(\.timerStoreRef, timerStore)
                .environment(\.countdownStoreRef, countdownStore)
                .task { await NotificationScheduler.shared.requestAuthorization() }
                // Android CloudSyncManager: local edits schedule a debounced upload.
                .onReceive(store.$revision.dropFirst()) { _ in cloudSync.localChanged() }
                .onReceive(courseStore.$book.dropFirst()) { _ in cloudSync.localChanged() }
        }
    }
}

/// Navigation destinations pushed from the reminders home screen.
enum HomeRoute: Hashable {
    case list(String)
    case smart(SmartListKind)
}

/// App sections in the system TabView (Liquid Glass tab bar on iOS 26). Each root view owns its
/// own NavigationStack; the round "+" floats above the tab bar (see AppChrome).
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
    @AppStorage("navigation.courses") private var showCourses = false
    @State private var utility: AppUtility?
    @State private var courseRoute: CourseRoute?

    /// Android order: Reminders, Calendar, Countdown, Timer, Matrix, Courses.
    private var tabs: [AppTab] {
        AppTab.allCases.filter { tab in
            switch tab {
            case .reminders: true
            case .calendar: showCalendar
            case .countdown: showCountdown
            case .timer: showTimer
            case .quadrant: showQuadrant
            case .courses: showCourses
            }
        }
    }

    /// Setter also fires when the selected tab is tapped again, which pops that tab to its root.
    private var selection: Binding<AppTab> {
        Binding(get: { chrome.tab }, set: { chrome.select($0) })
    }

    var body: some View {
        TabView(selection: selection) {
            ForEach(tabs) { tab in
                tabContent(tab)
                    .chromeAddButton(for: tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .tint(chrome.tab == .timer ? chrome.navTint[.timer] : nil)
        .environmentObject(chrome)
        .environment(\.appChrome, chrome)
        .environment(\.openAppUtility, { utility = $0 })
        .environment(\.openCourse, { courseRoute = $0 })
        .environment(\.locale, selectedLocale)
        .task {
            NotificationScheduler.shared.configure { reminderId in
                store.toggleCompleted(reminderId)
            }
        }
        .onAppear {
            let restored = AppTab(rawValue: storedTab) ?? .reminders
            chrome.tab = tabs.contains(restored) ? restored : .reminders
        }
        .onChange(of: chrome.tab) { _, tab in storedTab = tab.rawValue }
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
        .sheet(item: $courseRoute) { route in
            CourseNavigator(initial: route, inSheet: true)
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
        case .courses: CourseRootView()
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
