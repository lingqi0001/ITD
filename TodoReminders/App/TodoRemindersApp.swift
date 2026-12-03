import SwiftUI
import UIKit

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
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var notificationScheduler = NotificationScheduler.shared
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
                .onReceive(calendarStore.$deletedEvents.dropFirst()) { _ in cloudSync.localChanged() }
                .onReceive(countdownStore.$items.dropFirst()) { _ in cloudSync.localChanged() }
                .onReceive(countdownStore.$deletedCountdowns.dropFirst()) { _ in cloudSync.localChanged() }
                .onReceive(timerStore.$presets.dropFirst()) { _ in cloudSync.localChanged() }
                .onReceive(timerStore.$sequences.dropFirst()) { _ in cloudSync.localChanged() }
                .onReceive(timerStore.logs.$entries.dropFirst()) { _ in cloudSync.localChanged() }
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active: cloudSync.appBecameActive()
                    case .background: cloudSync.appEnteredBackground()
                    default: break
                    }
                }
                .fullScreenCover(item: $notificationScheduler.activeUrgentAlarm) { alarm in
                    UrgentAlarmView(alarm: alarm)
                }
        }
    }
}

private struct UrgentAlarmView: View {
    let alarm: UrgentAlarmItem

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.14, green: 0.04, blue: 0.05), .black],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 28) {
                Spacer()
                Image(systemName: "alarm.fill")
                    .font(.system(size: 56, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 112, height: 112)
                    .background(Circle().fill(Color.red.opacity(0.88)))
                VStack(spacing: 10) {
                    Text("Urgent Reminder")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.red.opacity(0.9))
                        .textCase(.uppercase)
                    Text(alarm.title.isEmpty ? String(localized: "Reminder") : alarm.title)
                        .font(.largeTitle.weight(.bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    if !alarm.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(alarm.notes)
                            .font(.body)
                            .foregroundStyle(.white.opacity(0.8))
                            .multilineTextAlignment(.center)
                            .lineLimit(4)
                    }
                }
                .padding(.horizontal, 28)
                Spacer()
                VStack(spacing: 12) {
                    Button {
                        NotificationScheduler.shared.snoozeActiveUrgentAlarm()
                    } label: {
                        Text("Snooze 9 Minutes")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)

                    Button {
                        NotificationScheduler.shared.completeActiveUrgentAlarm()
                    } label: {
                        Text("Mark Completed")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)

                    Button(role: .cancel) {
                        NotificationScheduler.shared.stopActiveUrgentAlarm()
                    } label: {
                        Text("Stop")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 28)
            }
        }
    }
}

/// Navigation destinations pushed from the reminders home screen.
enum HomeRoute: Hashable {
    case list(String)
    case smart(SmartListKind)
    case group(String)
    case recentlyDeleted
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
    @State private var isCrossDragging = false
    @State private var dragAnchorTab: AppTab?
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

    private var tabViewTab: AppTab {
        isCrossDragging ? (dragAnchorTab ?? chrome.tab) : chrome.tab
    }

    /// Setter also fires when the selected tab is tapped again, which pops that tab to its root.
    /// An overflow selection shows as "…"; choosing "…" opens the second row instead of switching.
    private var selection: Binding<RootTabTag> {
        Binding(get: { systemOverflow.contains(tabViewTab) ? .more : .tab(tabViewTab) },
                set: { tag in
                    // During a cross-screen drag the TabView is held on the drag's source tab, and
                    // it can write that held tab back (switching to Timer changes the root tint,
                    // which refreshes the bar), which yanked the page back to Reminders. A finger
                    // that is dragging can't tap the bar, so every switch then comes from
                    // spring-loading, which calls `chrome.select` directly.
                    guard !isCrossDragging, CrossScreenDrag.shared.active == nil else { return }
                    switch tag {
                    case .tab(let tab): chrome.select(tab)
                    case .more: openSystemMore()
                    }
                })
    }

    var body: some View {
        HStack(spacing: 0) {
            if sizeClass == .regular && chrome.sidebarExpanded {
                // Android/UIKit preferred primary column: 320pt (two card columns).
                AppSidebar()
                    .frame(width: 320)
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
            if tab == .timer, CrossScreenDrag.shared.active != nil, timerStore.mode == .interval {
                timerStore.mode = .countdown
            }
        }
        .background { CrossScreenRootWindowDropOverlay() }
        .onReceive(CrossScreenDrag.shared.$active.map { $0 != nil }.removeDuplicates()) { dragging in
            isCrossDragging = dragging
            if dragging {
                if dragAnchorTab == nil { dragAnchorTab = chrome.tab }
            } else {
                var swap = Transaction()
                swap.disablesAnimations = true
                withTransaction(swap) { dragAnchorTab = nil }
            }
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
            .environment(\.chromeBottomReserve, tabBarReserve(for: tab)
                         + (chrome.addAction(for: tab) != nil ? AppChromeMetrics.reserve : 0))
            .environment(\.chromeAddHidden, moreExpanded)
            .chromeAddButton(for: tab)
            .safeAreaPadding(.bottom, tabBarReserve(for: tab))
    }

    @ViewBuilder
    private func tabHostPage(_ tab: AppTab) -> some View {
        let showOverlayTab = isCrossDragging && dragAnchorTab == tab && chrome.tab != tab
        ZStack {
            tabPage(tab)
                .opacity(showOverlayTab ? 0.001 : 1)
                .allowsHitTesting(!showOverlayTab)
                .accessibilityHidden(showOverlayTab)
            if showOverlayTab {
                tabPage(chrome.tab)
                    .zIndex(1)
            }
        }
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
                    let keepDragSource = isCrossDragging && dragAnchorTab == tab
                    // Pages load on first visit and then keep their state, like TabView.
                    if active || keepDragSource || loadedTabs.contains(tab) {
                        tabPage(tab)
                            .opacity(active ? 1 : (keepDragSource ? 0.001 : 0))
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
                    tabHostPage(tab)
                        .toolbar(systemBarHidden(for: chrome.tab) ? .hidden : .automatic, for: .tabBar)
                        .background(SystemTabBarFade(hidden: moreOverlay, primaryTabs: systemPrimaryTabs, hasMore: !systemOverflow.isEmpty, onSelect: { chrome.select($0) }, onMore: openSystemMore))
                        .tabItem { Label(tab.title, systemImage: tab.symbol) }
                        .tag(RootTabTag.tab(tab))
                }
                if !systemOverflow.isEmpty {
                    // A fifth "…" item stands in for the overflow tabs. Selecting it never lands:
                    // it opens the custom bar's second row instead (see `selection`).
                    ZStack {
                        ForEach(systemOverflow) { tab in
                            let active = chrome.tab == tab
                            let keepDragSource = isCrossDragging && dragAnchorTab == tab
                            if active || keepDragSource || loadedTabs.contains(tab) {
                                tabPage(tab)
                                    .opacity(active ? 1 : (keepDragSource ? 0.001 : 0))
                                    .animation(nil, value: active)
                                    .allowsHitTesting(active)
                                    .accessibilityHidden(!active)
                                    .zIndex(active ? 1 : 0)
                            }
                        }
                        if isCrossDragging, let anchor = dragAnchorTab, systemOverflow.contains(anchor), !systemOverflow.contains(chrome.tab) {
                            tabPage(chrome.tab)
                                .zIndex(2)
                        }
                    }
                    .toolbar(systemBarHidden(for: chrome.tab) ? .hidden : .automatic, for: .tabBar)
                    .background(SystemTabBarFade(hidden: moreOverlay, primaryTabs: systemPrimaryTabs, hasMore: !systemOverflow.isEmpty, onSelect: { chrome.select($0) }, onMore: openSystemMore))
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
        .overlay {
            GeometryReader { geometry in
                // Read the device inset after excluding the keyboard from this overlay.
                let bottomGap = max(8, geometry.safeAreaInsets.bottom - 12)
                Color.clear
                    .allowsHitTesting(false)
                    .overlay(alignment: .bottom) {
                        if showsPixelTabBar {
                            PixelTabNavigation(tabs: tabs, selected: chrome.tab, moreExpanded: $moreExpanded,
                                               onSelect: { chrome.select($0) }, onEdit: { utility = .settings })
                                .padding(.horizontal, 16)
                                .padding(.bottom, bottomGap)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        } else if showsGlassTabBar {
                            GlassTabNavigation(tabs: tabs, selected: chrome.tab, tint: chrome.navTint,
                                               moreExpanded: $moreExpanded, headerHeight: moreHeaderHeight,
                                               onSelect: { chrome.select($0) },
                                               onEdit: { utility = .settings })
                                .padding(.horizontal, 21)
                                .padding(.bottom, bottomGap)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .ignoresSafeArea(.container, edges: .bottom)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .allowsHitTesting(showsGlassTabBar || showsPixelTabBar)
        }
        .animation(.easeInOut(duration: 0.22), value: bottomBarHidden)
    }

    private var usesCustomTabBar: Bool {
        (sizeClass == .compact || skin == .pixel) && !usesSystemTabBar
    }

    private var showsGlassTabBar: Bool {
        (usesCustomTabBar || (usesSystemTabBar && moreOverlay)) && skin != .pixel && !bottomBarHidden
    }

    private var showsPixelTabBar: Bool {
        skin == .pixel && !bottomBarHidden
    }

    private func tabBarReserve(for tab: AppTab) -> CGFloat {
        if showsPixelTabBar {
            return PixelTabNavigation.height(expanded: tab == .timer && moreExpanded && tabs.count > 4) + 8
        }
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
            "timer-fullscreen", "home-search", "calendar-search", "countdown-search", "timer-search", "countdown-preview", "utility-page"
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
    let primaryTabs: [AppTab]
    let hasMore: Bool
    let onSelect: @MainActor (AppTab) -> Void
    let onMore: @MainActor () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        context.coordinator.parent = self
        let hidden = hidden
        // The tab bar controller is only reachable once this child is attached.
        DispatchQueue.main.async {
            guard let tabBarController = controller.tabBarController else { return }
            let tabBar = tabBarController.tabBar
            context.coordinator.interceptMore(in: tabBarController)
            context.coordinator.attach(to: tabBar)
            let wasHidden = tabBar.alpha < 0.5
            tabBar.alpha = hidden ? 0 : 1
            if wasHidden && !hidden { context.coordinator.resetItemStates(in: tabBar) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIDropInteractionDelegate {
        var parent: SystemTabBarFade
        private weak var attachedTabBar: UITabBar?
        private var interaction: UIDropInteraction?
        private var hoveredSlot: Int?
        private var hoverTask: Task<Void, Never>?

        init(parent: SystemTabBarFade) { self.parent = parent }

        /// Vetoes "…" at the UIKit level. Letting SwiftUI select it and then snapping the
        /// selection back interrupted the system bar's press animation while the bar was
        /// faded out, which left the selected item stuck magnified (~1.14×) until tapped.
        func interceptMore(in controller: UITabBarController) {
            // Every tab page hosts one of these; they share a single proxy on the controller,
            // and whichever updated last supplies the handler.
            let hasMore = parent.hasMore
            let moreIndex = parent.primaryTabs.count
            let onMore = parent.onMore
            let handler: @MainActor (Int) -> Bool = { [weak controller] index in
                guard hasMore, index == moreIndex else { return false }
                controller?.tabBar.alpha = 0
                onMore()
                return true
            }
            MoreTabDelegateProxy.install(on: controller, handleMore: handler)
        }

        /// Clears any press/highlight/magnification state an item was left in while the bar was
        /// hidden, the same reset a tap on the item performs.
        func resetItemStates(in tabBar: UITabBar) {
            func resetControlTree(_ view: UIView) {
                view.layer.removeAllAnimations()
                if view.transform != .identity { view.transform = .identity }
                view.subviews.forEach(resetControlTree)
            }
            func clear(_ view: UIView) {
                view.layer.removeAllAnimations()
                if let control = view as? UIControl {
                    if control.isHighlighted { control.isHighlighted = false }
                    resetControlTree(control)
                    return
                }
                view.subviews.forEach(clear)
            }
            UIView.performWithoutAnimation {
                clear(tabBar)
                tabBar.setNeedsLayout()
                tabBar.layoutIfNeeded()
            }
        }

        func attach(to tabBar: UITabBar) {
            if attachedTabBar !== tabBar {
                if let old = attachedTabBar, let interaction { old.removeInteraction(interaction) }
                let drop = UIDropInteraction(delegate: self)
                tabBar.addInteraction(drop)
                attachedTabBar = tabBar
                interaction = drop
            }
            syncMoreInterceptor(in: tabBar)
        }

        /// Covers the system "…" slot with a transparent control so tapping it never triggers
        /// UITabBar's touch-down lens slide to "…"; only the custom bar's lens animates once.
        private func syncMoreInterceptor(in tabBar: UITabBar) {
            let existing = tabBar.subviews.first { $0 is MoreTapInterceptor } as? MoreTapInterceptor
            guard parent.hasMore, tabBar.bounds.width > 0 else {
                existing?.isHidden = true
                return
            }
            let interceptor = existing ?? {
                let control = MoreTapInterceptor()
                tabBar.addSubview(control)
                return control
            }()
            let totalSlots = parent.primaryTabs.count + 1
            let slotWidth = tabBar.bounds.width / CGFloat(totalSlots)
            let isRTL = tabBar.effectiveUserInterfaceLayoutDirection == .rightToLeft
            interceptor.frame = CGRect(
                x: isRTL ? 0 : tabBar.bounds.width - slotWidth,
                y: 0,
                width: slotWidth,
                height: tabBar.bounds.height
            )
            interceptor.isHidden = false
            let onMore = parent.onMore
            interceptor.onTap = { [weak tabBar] in
                tabBar?.alpha = 0
                onMore()
            }
            tabBar.bringSubviewToFront(interceptor)
        }

        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
            CrossScreenDrag.shared.active?.canSwitchTabs == true
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
            guard let tabBar = attachedTabBar else { return UIDropProposal(operation: .cancel) }
            if let window = tabBar.window {
                CrossScreenDrag.shared.updatePoint(session.location(in: window))
            }
            let totalSlots = parent.primaryTabs.count + (parent.hasMore ? 1 : 0)
            guard totalSlots > 0, tabBar.bounds.width > 0 else { return UIDropProposal(operation: .cancel) }
            let x = session.location(in: tabBar).x
            let slot = min(max(Int((x / tabBar.bounds.width) * CGFloat(totalSlots)), 0), totalSlots - 1)
            if hoveredSlot != slot {
                hoveredSlot = slot
                hoverTask?.cancel()
                hoverTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled, let self, self.hoveredSlot == slot else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    if slot < self.parent.primaryTabs.count {
                        self.parent.onSelect(self.parent.primaryTabs[slot])
                    } else if self.parent.hasMore {
                        self.parent.onMore()
                    }
                }
            }
            return UIDropProposal(operation: .copy)
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
            hoveredSlot = nil
            hoverTask?.cancel()
            hoverTask = nil
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
            hoveredSlot = nil
            hoverTask?.cancel()
            hoverTask = nil
        }
    }
}

/// Wraps SwiftUI's own tab bar controller delegate: answers "should select" for the "…" item
/// (returning false so UIKit never selects it) and forwards everything else unchanged.
private final class MoreTabDelegateProxy: NSObject, UITabBarControllerDelegate {
    private static var retainKey: UInt8 = 0

    private weak var original: UITabBarControllerDelegate?
    /// Given the tapped item's index, returns true when it was "…" and has been handled.
    private var handleMore: @MainActor (Int) -> Bool

    private init(original: UITabBarControllerDelegate?, handleMore: @escaping @MainActor (Int) -> Bool) {
        self.original = original
        self.handleMore = handleMore
    }

    /// Installs one proxy per controller (kept alive by the controller, since `delegate` is
    /// weak), re-wrapping only if SwiftUI has since replaced the delegate.
    @MainActor
    static func install(on controller: UITabBarController, handleMore: @escaping @MainActor (Int) -> Bool) {
        if let proxy = controller.delegate as? MoreTabDelegateProxy {
            proxy.handleMore = handleMore
            return
        }
        let proxy = MoreTabDelegateProxy(original: controller.delegate, handleMore: handleMore)
        objc_setAssociatedObject(controller, &retainKey, proxy, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        controller.delegate = proxy
    }

    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        original?.responds(to: aSelector) == true ? original : super.forwardingTarget(for: aSelector)
    }

    func tabBarController(_ tabBarController: UITabBarController,
                          shouldSelect viewController: UIViewController) -> Bool {
        if let index = tabBarController.viewControllers?.firstIndex(of: viewController),
           MainActor.assumeIsolated({ handleMore(index) }) {
            return false
        }
        return original?.tabBarController?(tabBarController, shouldSelect: viewController) ?? true
    }

    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        if let index = tabBarController.tabs.firstIndex(of: tab),
           MainActor.assumeIsolated({ handleMore(index) }) {
            return false
        }
        return original?.tabBarController?(tabBarController, shouldSelectTab: tab) ?? true
    }
}

private final class MoreTapInterceptor: UIControl {
    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = false
        backgroundColor = .clear
        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard CrossScreenDrag.shared.active == nil else { return nil }
        return super.hitTest(point, with: event)
    }

    @objc private func handleTap() {
        onTap?()
    }
}
