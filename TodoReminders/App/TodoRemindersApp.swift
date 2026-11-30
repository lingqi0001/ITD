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
    @State private var skinController = AppSkinController()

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
                .pixelSkinRoot(skinController)
                .task { await NotificationScheduler.shared.requestAuthorization() }
                // Android CloudSyncManager: local edits schedule a debounced upload.
                .onReceive(store.$revision.dropFirst()) { _ in cloudSync.localChanged() }
                .onReceive(courseStore.$book.dropFirst()) { _ in cloudSync.localChanged() }
                .onReceive(calendarStore.$calendars.dropFirst()) { _ in cloudSync.localChanged() }
                .onReceive(calendarStore.$events.dropFirst()) { _ in cloudSync.localChanged() }
                .onReceive(countdownStore.$items.dropFirst()) { _ in cloudSync.localChanged() }
                .onReceive(timerStore.$presets.dropFirst()) { _ in cloudSync.localChanged() }
                .onReceive(timerStore.$sequences.dropFirst()) { _ in cloudSync.localChanged() }
                .onReceive(timerStore.logs.$entries.dropFirst()) { _ in cloudSync.localChanged() }
        }
    }
}

/// Navigation destinations pushed from the reminders home screen.
enum HomeRoute: Hashable {
    case list(String)
    case smart(SmartListKind)
    case group(String)
}

/// App sections in the system TabView (Liquid Glass tab bar on iOS 26). Each root view owns its
/// own NavigationStack; the round "+" floats above the tab bar (see AppChrome).
struct RootTabView: View {
    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var timerStore: TimerStore
    @StateObject private var chrome = AppChrome()
    @SceneStorage("rootTab") private var storedTab = "reminders"
    @AppStorage("app.appearance") private var appearance = "system"
    @AppStorage("app.language") private var appLanguage = "system"
    @AppStorage("navigation.reminders") private var showReminders = true
    @AppStorage("navigation.calendar") private var showCalendar = true
    @AppStorage("navigation.countdown") private var showCountdown = true
    @AppStorage("navigation.quadrant") private var showQuadrant = true
    @AppStorage("navigation.timer") private var showTimer = true
    @AppStorage("navigation.courses") private var showCourses = false
    @AppStorage("startup.tab") private var startupTab = "reminders"
    @AppStorage("startup.timerMode") private var startupTimerMode = "countdown"
    @State private var utility: AppUtility?
    @State private var showTimerSkin = false
    @State private var courseRoute: CourseRoute?
    @State private var moreExpanded = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.appSkin) private var skin

    /// Android order: Reminders, Calendar, Countdown, Timer, Matrix, Courses.
    private var tabs: [AppTab] {
        AppTab.allCases.filter { tab in
            switch tab {
            case .reminders: showReminders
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
                    .chromeSuppressed(tab, "utility-page", chrome.tab == tab && utility != nil)
                    .environment(\.appUtilityDestination, Binding(
                        get: { chrome.tab == tab ? utility : nil },
                        set: { if chrome.tab == tab { utility = $0 } }
                    ))
                    .chromeAddButton(for: tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .toolbar(sizeClass == .compact || skin == .pixel ? .hidden : .visible, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if (sizeClass == .compact || skin == .pixel) && !navigationBarHidden {
                Group {
                    if skin == .pixel {
                        PixelTabNavigation(tabs: tabs, selected: chrome.tab, moreExpanded: $moreExpanded,
                                           onSelect: { chrome.select($0) }, onEdit: { utility = .settings })
                    } else {
                        compactNavigation
                    }
                }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: navigationBarHidden)
        .tint(chrome.tab == .timer ? chrome.navTint[.timer] : nil)
        .environmentObject(chrome)
        .environment(\.appChrome, chrome)
        .environment(\.openAppUtility, { item in
            if item == .timerSkin { showTimerSkin = true } else { utility = item }
        })
        .environment(\.openCourse, { courseRoute = $0 })
        .environment(\.locale, selectedLocale)
        .task {
            NotificationScheduler.shared.configure { reminderId in
                store.toggleCompleted(reminderId)
            }
        }
        .onAppear {
            let restored = AppTab(rawValue: startupTab) ?? .reminders
            chrome.tab = tabs.contains(restored) ? restored : (tabs.first ?? .reminders)
            if chrome.tab == .timer, timerStore.restoredMode == nil,
               let mode = TimerMode(rawValue: startupTimerMode) { timerStore.mode = mode }
        }
        .onChange(of: chrome.tab) { _, tab in
            storedTab = tab.rawValue
            utility = nil
        }
        .preferredColorScheme(appearance == "light" ? .light : (appearance == "dark" ? .dark : nil))
        .onChange(of: tabs) { _, shown in
            if !shown.contains(chrome.tab) { chrome.tab = shown.first ?? .reminders }
            if let startup = AppTab(rawValue: startupTab), !shown.contains(startup) {
                startupTab = (shown.first ?? .reminders).rawValue
            }
        }
        .sheet(isPresented: $showTimerSkin) { TimerSkinSheet() }
        .sheet(item: $courseRoute) { route in
            CourseNavigator(initial: route, inSheet: true)
        }
    }

    private var navigationBarHidden: Bool {
        (chrome.tab == .countdown && !chrome.isAtRoot(.countdown)) ||
        !(chrome.suppressed[chrome.tab] ?? []).isDisjoint(with: [
            "timer-fullscreen", "home-search", "calendar-search", "countdown-search", "timer-search"
        ])
    }

    private var compactNavigation: some View {
        let primary = Array(tabs.prefix(4))
        let extra = Array(tabs.dropFirst(4))
        return VStack(spacing: 12) {
            if moreExpanded && !extra.isEmpty {
                HStack {
                    Text("More").font(.headline)
                    Spacer()
                    Button("Edit") {
                        withAnimation(.snappy) { moreExpanded = false }
                        utility = .settings
                    }
                }
                .padding(.horizontal, 14)
                HStack(spacing: 0) {
                    ForEach(extra) { tab in navigationItem(tab) }
                    ForEach(0..<max(0, 5 - extra.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity).frame(height: 52)
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            HStack(spacing: 0) {
                ForEach(extra.isEmpty ? tabs : primary) { tab in navigationItem(tab) }
                if !extra.isEmpty {
                    Button {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
                            moreExpanded.toggle()
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(extra.contains(chrome.tab) ? (chrome.navTint[chrome.tab] ?? Color.accentColor) : Color.primary)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background {
                                if extra.contains(chrome.tab) {
                                    Capsule().fill(Color.primary.opacity(0.09)).padding(.horizontal, 3)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("More"))
                    .accessibilityAddTraits(moreExpanded ? .isSelected : [])
                }
            }
        }
        .padding(8)
        .navigationGlass()
    }

    private func navigationItem(_ tab: AppTab) -> some View {
        Button {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
                chrome.select(tab)
                moreExpanded = false
            }
        } label: {
            Image(systemName: tab.symbol)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(chrome.tab == tab ? (chrome.navTint[tab] ?? Color.accentColor) : Color.primary)
                .frame(maxWidth: .infinity).frame(height: 52)
                .background {
                    if chrome.tab == tab {
                        Capsule().fill(Color.primary.opacity(0.09)).padding(.horizontal, 3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(tab.title))
        .accessibilityAddTraits(chrome.tab == tab ? .isSelected : [])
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

private extension View {
    @ViewBuilder
    func navigationGlass() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 32))
        } else {
            self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 32))
        }
    }
}
