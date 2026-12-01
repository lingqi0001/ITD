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

/// The TabView retains the section stacks while compact glass and Pixel skins supply the bar.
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
    /// System-bar mode only: the custom bar is standing in for the system bar while "More" is open.
    @State private var moreOverlay = false
    @State private var loadedTabs: Set<AppTab> = []
    @ScaledMetric(relativeTo: .headline) private var moreHeaderHeight = GlassTabNavigation.defaultHeaderHeight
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
    /// An overflow selection shows as "…"; choosing "…" opens the second row instead of switching.
    private var selection: Binding<RootTabTag> {
        Binding(get: { systemOverflow.contains(chrome.tab) ? .more : .tab(chrome.tab) },
                set: { tag in
                    switch tag {
                    case .tab(let tab): chrome.select(tab)
                    case .more: openSystemMore()
                    }
                })
    }

    var body: some View {
        HStack(spacing: 0) {
            if sizeClass == .regular && chrome.sidebarExpanded {
                AppSidebar(tabs: tabs)
                    .frame(width: 280)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                Divider()
            }
            tabView
        }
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
            if shown.count <= 4 { moreExpanded = false }
            if !shown.contains(chrome.tab) { chrome.tab = shown.first ?? .reminders }
            if let startup = AppTab(rawValue: startupTab), !shown.contains(startup) {
                startupTab = (shown.first ?? .reminders).rawValue
            }
        }
        .onChange(of: bottomBarHidden) { _, hidden in
            if hidden { moreExpanded = false }
        }
        .onChange(of: sizeClass) { _, _ in moreExpanded = false }
        .onChange(of: skin) { _, _ in moreExpanded = false }
        .onChange(of: moreExpanded) { _, open in
            guard !open, moreOverlay else { return }
            // Hand back to the system bar once the second row has folded away.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                guard !moreExpanded else { return }
                var swap = Transaction()
                swap.disablesAnimations = true
                withTransaction(swap) { moreOverlay = false }
            }
        }
        .sheet(isPresented: $showTimerSkin) { TimerSkinSheet() }
        .sheet(item: $courseRoute) { route in
            CourseNavigator(initial: route, inSheet: true)
        }
    }

    private func tabPage(_ tab: AppTab) -> some View {
        tabContent(tab)
            .chromeSuppressed(tab, "utility-page", chrome.tab == tab && utility != nil)
            .environment(\.appUtilityDestination, Binding(
                get: { chrome.tab == tab ? utility : nil },
                set: { if chrome.tab == tab { utility = $0 } }
            ))
            .environment(\.chromeBottomReserve, glassTabBarReserve(for: tab)
                         + (chrome.addAction(for: tab) != nil ? AppChromeMetrics.reserve : 0))
            .chromeAddButton(for: tab)
            .safeAreaPadding(.bottom, glassTabBarReserve(for: tab))
    }

    /// With the custom bar the pages are switched here rather than by the system TabView: on iPhone
    /// a TabView with more than five tabs wraps the extra ones in UIKit's "More" navigation
    /// controller, which adds a "More" list and a back button to Matrix and Courses.
    @ViewBuilder
    private var pages: some View {
        if usesCustomTabBar {
            ZStack {
                ForEach(tabs) { tab in
                    let active = chrome.tab == tab
                    // Pages load on first visit and then keep their state, like TabView.
                    if active || loadedTabs.contains(tab) {
                        tabPage(tab)
                            .opacity(active ? 1 : 0)
                            .animation(nil, value: active)
                            .allowsHitTesting(active)
                            .accessibilityHidden(!active)
                            .zIndex(active ? 1 : 0)
                    }
                }
            }
            .onAppear { loadedTabs.insert(chrome.tab) }
            .onChange(of: chrome.tab) { _, tab in loadedTabs.insert(tab) }
        } else {
            TabView(selection: selection) {
                ForEach(systemPrimaryTabs) { tab in
                    tabPage(tab)
                        .toolbar(systemBarHidden(for: tab) ? .hidden : .automatic, for: .tabBar)
                        .background(SystemTabBarFade(hidden: moreOverlay))
                        .tabItem { Label(tab.title, systemImage: tab.symbol) }
                        .tag(RootTabTag.tab(tab))
                }
                if !systemOverflow.isEmpty {
                    // A fifth "…" item stands in for the overflow tabs. Selecting it never lands:
                    // it opens the custom bar's second row instead (see `selection`).
                    ZStack {
                        ForEach(systemOverflow) { tab in
                            let active = chrome.tab == tab
                            if active || loadedTabs.contains(tab) {
                                tabPage(tab)
                                    .opacity(active ? 1 : 0)
                                    .animation(nil, value: active)
                                    .allowsHitTesting(active)
                                    .accessibilityHidden(!active)
                                    .zIndex(active ? 1 : 0)
                            }
                        }
                    }
                    .toolbar(systemBarHidden(for: chrome.tab) ? .hidden : .automatic, for: .tabBar)
                    .background(SystemTabBarFade(hidden: moreOverlay))
                    .tabItem { Label("More", systemImage: "ellipsis") }
                    .tag(RootTabTag.more)
                }
            }
            .onAppear { loadedTabs.insert(chrome.tab) }
            .onChange(of: chrome.tab) { _, tab in loadedTabs.insert(tab) }
        }
    }

    /// iOS 26 Liquid Glass on iPhone: the real system tab bar carries the first row, so tab
    /// switching uses the system lens animation. Only while "More" is open does the custom
    /// bar take its place (the system bar fades out underneath without giving up its space).
    private var usesSystemTabBar: Bool {
        guard #available(iOS 26.0, *) else { return false }
        return sizeClass == .compact && skin == .liquid
    }

    /// With six tabs the system bar shows four plus "…"; with five or fewer it shows them all.
    private var systemOverflow: [AppTab] {
        usesSystemTabBar && tabs.count > 5 ? Array(tabs.dropFirst(4)) : []
    }

    private var systemPrimaryTabs: [AppTab] {
        systemOverflow.isEmpty ? tabs : Array(tabs.prefix(4))
    }

    private func systemBarHidden(for tab: AppTab) -> Bool {
        isIntervalPreview(tab) || (usesSystemTabBar && chrome.tab == tab && bottomBarHidden)
    }

    private func openSystemMore() {
        guard !moreExpanded else {
            withAnimation(GlassTabNavigation.restingSpring) { moreExpanded = false }
            return
        }
        // Swap without animation: the custom bar must appear exactly where the system bar was.
        var swap = Transaction()
        swap.disablesAnimations = true
        withTransaction(swap) { moreOverlay = true }
        DispatchQueue.main.async {
            withAnimation(GlassTabNavigation.restingSpring) { moreExpanded = true }
        }
    }

    private var tabView: some View {
        pages
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if skin == .pixel && !bottomBarHidden {
                PixelTabNavigation(tabs: tabs, selected: chrome.tab, moreExpanded: $moreExpanded,
                                   onSelect: { chrome.select($0) }, onEdit: { utility = .settings })
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay {
            GeometryReader { geometry in
                // Read the device inset after excluding the keyboard from this overlay.
                let bottomGap = max(6, geometry.safeAreaInsets.bottom - 12)
                Color.clear
                    .allowsHitTesting(false)
                    .overlay(alignment: .bottom) {
                        if showsGlassTabBar {
                            GlassTabNavigation(tabs: tabs, selected: chrome.tab, tint: chrome.navTint,
                                               moreExpanded: $moreExpanded, headerHeight: moreHeaderHeight,
                                               onSelect: { chrome.select($0) },
                                               onEdit: { utility = .settings })
                                .padding(.horizontal, 16)
                                .padding(.bottom, bottomGap)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .ignoresSafeArea(.container, edges: .bottom)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .allowsHitTesting(showsGlassTabBar)
        }
        .animation(.easeInOut(duration: 0.22), value: bottomBarHidden)
    }

    private var usesCustomTabBar: Bool {
        (sizeClass == .compact || skin == .pixel) && !usesSystemTabBar
    }

    private var showsGlassTabBar: Bool {
        (usesCustomTabBar || (usesSystemTabBar && moreOverlay)) && skin != .pixel && !bottomBarHidden
    }

    private func glassTabBarReserve(for tab: AppTab) -> CGFloat {
        // In system-bar mode the (faded) system bar keeps reserving its own space.
        guard showsGlassTabBar, usesCustomTabBar else { return 0 }
        return GlassTabNavigation.height(expanded: tab == .timer && moreExpanded && tabs.count > 4,
                                         headerHeight: moreHeaderHeight)
    }

    /// Page transitions can hide the floating bottom bar without changing system toolbar visibility.
    private var bottomBarHidden: Bool {
        (chrome.tab == .countdown && !chrome.isAtRoot(.countdown)) ||
        isIntervalPreview(chrome.tab) ||
        !(chrome.suppressed[chrome.tab] ?? []).isDisjoint(with: [
            "timer-fullscreen", "home-search", "calendar-search", "countdown-search", "timer-search"
        ])
    }

    private func isIntervalPreview(_ tab: AppTab) -> Bool {
        tab == .timer && !chrome.isAtRoot(.timer)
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

/// TabView tags: a real tab, or the "…" stand-in for the overflow tabs in system-bar mode.
enum RootTabTag: Hashable {
    case tab(AppTab)
    case more
}

/// Fades the system tab bar out while the custom bar covers it. Alpha (rather than hiding the
/// toolbar) keeps the bar's safe-area space, so the page underneath does not jump.
private struct SystemTabBarFade: UIViewControllerRepresentable {
    let hidden: Bool

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let alpha: CGFloat = hidden ? 0 : 1
        // The tab bar controller is only reachable once this child is attached.
        DispatchQueue.main.async {
            controller.tabBarController?.tabBar.alpha = alpha
        }
    }
}
