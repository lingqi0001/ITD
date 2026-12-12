import SwiftUI
import Combine
import UIKit

@main
struct TodoRemindersApp: App {
    @StateObject private var store: ReminderStore
    #if os(iOS) && !targetEnvironment(macCatalyst)
    private let watchReminders: WatchReminderPublisher
    #endif
    @StateObject private var countdownStore: CountdownStore
    @StateObject private var calendarStore: CalendarStore
    /// Held without subscribing: TimerStore publishes every display frame while a timer runs, and a
    /// @StateObject here re-evaluated the whole scene (and every page under it) 60 times a second.
    @State private var timerStore: TimerStore
    @StateObject private var courseStore: CourseStore
    @StateObject private var backupService: TodoBackupService
    @StateObject private var cloudSync: CloudSyncService
    @StateObject private var desktopWidgets: DesktopWidgetPublisher
    @StateObject private var sharing: SharingService
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var notificationScheduler = NotificationScheduler.shared
    @State private var notificationDetail: NotificationScheduler.TappedItem?
    @State private var skinController = AppSkinController()
    @AppStorage(AppLanguage.storageKey) private var appLanguage = "system"

    init() {
        DiagLog.shared.registerMainThread()
        #if targetEnvironment(macCatalyst)
        EscapeKeyDismiss.install()
        #endif
        // Attach the notification delegate before any notification can arrive.
        _ = NotificationScheduler.shared
        let reminders = ReminderStore()
        NotificationScheduler.shared.rescheduleReminders = { [weak reminders] in reminders?.rescheduleAll() }
        let countdowns = CountdownStore()
        let calendars = CalendarStore()
        let timer = TimerStore()
        let courses = CourseStore()
        DemoSeed.apply(reminders: reminders, countdowns: countdowns, calendars: calendars, timer: timer, courses: courses)
        AppLanguage.applySaved()
        StarterContentLocalizer.apply(countdowns: countdowns, calendars: calendars, timer: timer, courses: courses)
        let backup = TodoBackupService(reminders: reminders, calendar: calendars, countdown: countdowns, timer: timer, courses: courses)
        AppleRemindersSync.shared.configure(store: reminders)
        AppleCalendarSync.shared.configure(store: calendars)
        AppleCalendarExport.shared.configure(calendar: calendars, countdowns: countdowns, timer: timer)
        _store = StateObject(wrappedValue: reminders)
        #if os(iOS) && !targetEnvironment(macCatalyst)
        watchReminders = WatchReminderPublisher(store: reminders, countdowns: countdowns, calendar: calendars, courses: courses, timer: timer)
        #endif
        _countdownStore = StateObject(wrappedValue: countdowns)
        _calendarStore = StateObject(wrappedValue: calendars)
        _timerStore = State(initialValue: timer)
        _courseStore = StateObject(wrappedValue: courses)
        _backupService = StateObject(wrappedValue: backup)
        let cloud = CloudSyncService(backup: backup)
        let share = SharingService()
        _cloudSync = StateObject(wrappedValue: cloud)
        _sharing = StateObject(wrappedValue: share)
        AppStores.register(reminders: reminders, countdowns: countdowns, calendars: calendars, timer: timer,
                           courses: courses, backup: backup, cloudSync: cloud, sharing: share)
        let widgets = DesktopWidgetPublisher(reminders: reminders, countdowns: countdowns,
                                             calendar: calendars, courses: courses, timer: timer)
        _desktopWidgets = StateObject(wrappedValue: widgets)
        CompleteDesktopReminderIntent.complete = { id, token in
            await widgets.completeReminder(id: id, token: token)
        }
    }

    @MainActor
    private func openNotification(_ item: NotificationScheduler.TappedItem) {
        guard scenePhase == .active else { return }
        let root = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?.rootViewController
        let show: @MainActor () -> Void = {
            guard notificationScheduler.tappedItem?.id == item.id else { return }
            notificationScheduler.tappedItem = nil
            notificationScheduler.stopActiveUrgentAlarm()
            notificationDetail = item
        }
        if let presented = root?.presentedViewController {
            if presented.isBeingDismissed,
               presented.transitionCoordinator?.animate(alongsideTransition: nil, completion: { _ in show() }) == true {
                return
            }
            root?.dismiss(animated: false, completion: show)
        } else {
            DispatchQueue.main.async(execute: show)
        }
    }

    @ViewBuilder
    private func notificationDestination(_ item: NotificationScheduler.TappedItem) -> some View {
        switch item.target {
        case .event(let id):
            if calendarStore.event(id: id) != nil {
                CalendarEventEditorView(mode: .edit(eventId: id), lockUntilEdit: true)
            } else {
                CalendarRootView()
            }
        case .reminder(let id):
            if store.reminder(id: id) != nil {
                ReminderEditorView(mode: .edit(reminderId: id), viewOnlyUntilEdit: true)
            } else if let parent = store.reminderLists.lazy.flatMap(\.reminders)
                .first(where: { reminder in reminder.subtasks.contains { $0.id == id } }) {
                ReminderEditorView(mode: .editSubtask(parentId: parent.id, subtaskId: id), viewOnlyUntilEdit: true)
            } else if countdownStore.items.contains(where: { $0.id == id }) {
                NavigationStack { CountdownItemDetailView(route: .own(id)) }
            } else {
                ContentUnavailableView("Reminder unavailable", systemImage: "checklist")
            }
        }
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
                // Welcome page or Settings changed the language: rename untouched starter content too.
                .onChange(of: appLanguage) { _, value in
                    AppLanguage.apply(value)
                    StarterContentLocalizer.apply(countdowns: countdownStore, calendars: calendarStore,
                                                  timer: timerStore, courses: courseStore)
                }
                .task { await NotificationScheduler.shared.requestAuthorization() }
                .task { desktopWidgets.refreshAfterLaunch() }
                // Android CloudSyncManager: local edits schedule a debounced upload.
                .onReceive(store.$revision.dropFirst()) { _ in cloudSync.localChanged(); LanSyncService.shared.localChanged() }
                .onReceive(courseStore.$book.dropFirst()) { _ in cloudSync.localChanged(); LanSyncService.shared.localChanged() }
                .onReceive(calendarStore.$calendars.dropFirst()) { _ in cloudSync.localChanged(); LanSyncService.shared.localChanged() }
                .onReceive(calendarStore.$events.dropFirst()) { _ in cloudSync.localChanged(); LanSyncService.shared.localChanged() }
                .onReceive(calendarStore.$deletedEvents.dropFirst()) { _ in cloudSync.localChanged(); LanSyncService.shared.localChanged() }
                .onReceive(countdownStore.$items.dropFirst()) { _ in cloudSync.localChanged(); LanSyncService.shared.localChanged() }
                .onReceive(countdownStore.$deletedCountdowns.dropFirst()) { _ in cloudSync.localChanged(); LanSyncService.shared.localChanged() }
                .onReceive(timerStore.$presets.dropFirst()) { _ in cloudSync.localChanged(); LanSyncService.shared.localChanged() }
                .onReceive(timerStore.$sequences.dropFirst()) { _ in cloudSync.localChanged(); LanSyncService.shared.localChanged() }
                .onReceive(timerStore.logs.$entries.dropFirst()) { _ in cloudSync.localChanged(); LanSyncService.shared.localChanged() }
                .onChange(of: scenePhase) { _, phase in
                    // Leaving: export now, before the app is suspended. Arriving: one deferred export.
                    if phase == .background { desktopWidgets.refreshNow() }
                    if phase == .active { desktopWidgets.refreshAfterLaunch() }
                    switch phase {
                    case .active:
                        cloudSync.appBecameActive()
                        if LanSyncService.shared.discoverable { LanSyncService.shared.start(backup: backupService) }
                        AppleRemindersSync.shared.appBecameActive()
                        AppleCalendarSync.shared.appBecameActive()
                    case .background:
                        cloudSync.appEnteredBackground()
                        LanSyncService.shared.stop()
                    default: break
                    }
                }
                .modifier(LanPairingAlert(lan: LanSyncService.shared))
                .onChange(of: notificationScheduler.tappedItem?.id, initial: true) { _, _ in
                    if let item = notificationScheduler.tappedItem { openNotification(item) }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active, let item = notificationScheduler.tappedItem {
                        openNotification(item)
                    }
                }
                .sheet(item: $notificationDetail) { item in
                    notificationDestination(item).appStores()
                }
                .fullScreenCover(item: $notificationScheduler.activeUrgentAlarm) { alarm in
                    UrgentAlarmView(alarm: alarm)
                        .interactiveDismissDisabled()
                        .appStores()
                }
        }
        .commands { AppCommands(center: AppCommandCenter.shared) }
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

                    Button("Details") {
                        NotificationScheduler.shared.tappedItem = .init(target: .reminder(alarm.id))
                    }
                    .buttonStyle(.bordered)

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
                    .keyboardShortcut(.cancelAction)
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
    /// A home widget's detail page (countdown, interval activity), zooming out of the widget.
    case widget(HomeWidgetRoute)
}

/// The TabView retains the section stacks while compact glass and Pixel skins supply the bar.
struct RootTabView: View {
    /// Redraws the dated Calendar tab icon when the day changes.
    @ObservedObject private var todayClock = TodayClock.shared
    @EnvironmentObject private var store: ReminderStore
    /// Not observed (see StoreReferences): the root only reads the timer palette, tracked below.
    @Environment(\.timerStoreRef) private var timerStore
    @State private var timerPaletteTint: Color?
    @StateObject private var chrome = AppChrome()
    @State private var sidebarWidget: HomeWidgetRoute?
    @Namespace private var sidebarWidgetZoom
    @SceneStorage("rootTab") private var storedTab = "reminders"
    @AppStorage("app.appearance") private var appearance = "system"
    @AppStorage("app.language") private var appLanguage = "system"
    @AppStorage("navigation.reminders") private var showReminders = true
    @AppStorage("navigation.calendar") private var showCalendar = true
    @AppStorage("navigation.countdown") private var showCountdown = true
    @AppStorage("navigation.quadrant") private var showQuadrant = true
    @AppStorage("navigation.timer") private var showTimer = true
    @AppStorage("navigation.courses") private var showCourses = true
    @AppStorage("navigation.order") private var navigationOrder = ""
    @AppStorage("startup.tab") private var startupTab = "reminders"
    #if targetEnvironment(macCatalyst)
    @AppStorage("mac.restoreLastPage") private var macRestoreLastPage = true
    @AppStorage("mac.lastPage") private var macLastPage = ""
    #endif
    @AppStorage("startup.timerMode") private var startupTimerMode = "countdown"
    /// Tablet sidebar width, dragged on its trailing divider (280–400pt, UIKit's column bounds).
    @AppStorage("app.sidebarWidth") private var sidebarWidth: Double = 360
    @State private var appliedNavigationOrder: String?
    @State private var utility: AppUtility?
    @State private var showTimerSkin = false
    @AppStorage("navigation.maxVisibleTabs") private var maxVisibleTabs = 5
    @State private var courseRoute: CourseRoute?
    @State private var moreExpanded = false
    /// System-bar mode only: the custom bar is standing in for the system bar, while "More" is open
    /// or a drag that may switch tabs is in flight.
    @State private var moreOverlay = false
    /// The current drag brought the custom bar up (it was not already standing in for "More").
    @State private var dragOpenedOverlay = false
    /// System-bar mode only: the system bar is hidden under the custom bar. It trails `moreOverlay`
    /// on both edges (hidden after the custom bar is up, shown before it goes) so there is never a
    /// frame with neither bar on screen.
    @State private var systemBarCovered = false
    /// System-bar mode only: the system bar's measured position and item layout, so the custom bar
    /// covering it lands on exactly the same pixels.
    @State private var nativeBar: NativeTabBarLayout?
    /// The tab-bar overlay's frame in window coordinates (the space `nativeBar` is measured in).
    @State private var barOverlayFrame: CGRect = .zero
    @State private var loadedTabs: Set<AppTab> = []
    @State private var isCrossDragging = false
    /// A drag that may switch tabs is in flight. The custom bar is shown for it, because the system
    /// bar's own drag hover selects through `selection`, which is held during a drag and snaps back.
    @State private var tabDragging = false
    @State private var dragAnchorTab: AppTab?
    @ScaledMetric(relativeTo: .headline) private var moreHeaderHeight = GlassTabNavigation.defaultHeaderHeight
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.appSkin) private var skin
    @Environment(\.layoutDirection) private var layoutDirection
    #if targetEnvironment(macCatalyst)
    @AppStorage(MacGlass.storageKey) private var macGlassStyle = MacGlass.liquid
    #endif

    /// Default order: Reminders, Calendar, Countdown, Timer, Matrix, Courses (customizable in Settings).
    private var tabs: [AppTab] {
        AppTab.ordered(from: appliedNavigationOrder ?? navigationOrder).filter { tab in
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
        let _ = DiagLog.shared.count("RootTabView.body")
        HStack(spacing: 0) {
            if sizeClass == .regular && chrome.sidebarExpanded {
                // Android/UIKit preferred primary column: 360pt by default, user-resizable 280–400pt.
                AppSidebar(widgetZoom: sidebarWidgetZoom, openWidget: { sidebarWidget = $0 })
                    .equatable()
                    .frame(width: CGFloat(min(max(sidebarWidth, 280), 400)))
                    .transition(.move(edge: .leading).combined(with: .opacity))
                Divider()
                    #if targetEnvironment(macCatalyst)
                    .overlay {
                        Color(uiColor: .opaqueSeparator)
                            .allowsHitTesting(false)
                    }
                    .ignoresSafeArea(.container, edges: .top)
                    #endif
                    .overlay {
                        SidebarResizeHandle(width: CGFloat(min(max(sidebarWidth, 280), 400))) { target in
                            withAnimation(.snappy(duration: 0.25)) { sidebarWidth = Double(target) }
                        }
                    }
                    .zIndex(1)
                    .transition(.opacity)
            }
            tabView
                .tint(timerNavTint)
        }
        .fullScreenCover(item: $sidebarWidget) { route in
            SidebarWidgetPreview(route: route)
                .zoomDestination(id: route.widgetId, in: sidebarWidgetZoom)
                .appStores()
        }
        .environmentObject(chrome)
        .environment(\.appChrome, chrome)
        .environment(\.openAppUtility, OpenAppUtilityAction { item in
            if item == .timerSkin { showTimerSkin = true } else { utility = item }
        })
        .environment(\.openCourse, OpenCourseAction { courseRoute = $0 })
        .environment(\.locale, selectedLocale)
        .onAppear {
            AppCommandCenter.shared.attach(chrome: chrome) { item in
                if item == .timerSkin { showTimerSkin = true } else { utility = item }
            }
        }
        .task(id: tabs) { AppCommandCenter.shared.tabs = tabs }
        .onReceive(chrome.$sidebarExpanded) { AppCommandCenter.shared.sidebarShown = $0 }
        .task {
            NotificationScheduler.shared.configure { reminderId in
                store.toggleCompleted(reminderId)
            }
            UrgentAlarms.observeAuthorization { store.rescheduleAll() }
        }
        .onAppear {
            appliedNavigationOrder = navigationOrder
            #if targetEnvironment(macCatalyst)
            let preferredTab = macRestoreLastPage && !macLastPage.isEmpty ? macLastPage : startupTab
            #else
            let preferredTab = startupTab
            #endif
            let restored = AppTab(rawValue: preferredTab) ?? .reminders
            chrome.tab = tabs.contains(restored) ? restored : (tabs.first ?? .reminders)
            if chrome.tab == .timer, let timerStore, timerStore.restoredMode == nil,
               let mode = TimerMode(rawValue: startupTimerMode) { timerStore.mode = mode }
        }
        .onChange(of: navigationOrder) { _, value in
            if utility == nil { appliedNavigationOrder = value }
        }
        .onChange(of: utility) { _, current in
            if current == nil, appliedNavigationOrder != navigationOrder {
                appliedNavigationOrder = navigationOrder
            }
        }
        .onChange(of: chrome.tab) { _, tab in
            storedTab = tab.rawValue
            #if targetEnvironment(macCatalyst)
            macLastPage = tab.rawValue
            #endif
            utility = nil
            if tab == .timer, CrossScreenDrag.shared.active != nil, let timerStore, timerStore.mode == .interval {
                timerStore.mode = .countdown
            }
        }
        .background { CrossScreenRootWindowDropOverlay() }
        .onReceive(timerPaletteChanges) { timerPaletteTint = $0 }
        .onReceive(CrossScreenDrag.shared.$active.map { $0?.canSwitchTabs == true }.removeDuplicates()) { dragging in
            guard usesSystemTabBar else {
                withAnimation(.easeInOut(duration: 0.22)) { tabDragging = dragging }
                // Left system-bar mode mid-drag: clear the stand-in so it can't outlive the drag.
                if !dragging { handBackSystemBar(after: .zero) }
                return
            }
            if dragging {
                dragOpenedOverlay = !moreOverlay
                if bottomBarHidden || systemBarHidden(for: chrome.tab) {
                    // No system bar on screen (a list page): the custom bar slides in over the page.
                    withAnimation(.easeInOut(duration: 0.22)) {
                        tabDragging = true
                        moreOverlay = true
                    }
                    // Only the list page hides the system bar. Spring-loading another tab mid-drag
                    // makes that page show it again, beneath the custom bar: two bars, with the
                    // system lens held on the drag's source tab and the custom lens on the new tab.
                    // Cover it now (it is off screen, so no swap ordering is needed).
                    var swap = Transaction()
                    swap.disablesAnimations = true
                    withTransaction(swap) { systemBarCovered = true }
                } else {
                    // The same swap as "More": the custom bar lands exactly on the system bar.
                    tabDragging = true
                    coverSystemBar()
                }
            } else {
                // Over a list page this slides the custom bar back out with the page's hidden bar.
                withAnimation(.easeInOut(duration: 0.22)) { tabDragging = false }
                if !moreExpanded {
                    handBackSystemBar(after: .zero)
                } else if dragOpenedOverlay {
                    // A "More" row opened by hovering belongs to the drag; fold it, then hand back.
                    withAnimation(GlassTabNavigation.restingSpring) { moreExpanded = false }
                }
            }
        }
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
        // Leaving system-bar mode drops the stand-in too, or a later return would find the new
        // system bar still covered.
        .onChange(of: sizeClass) { _, _ in
            moreExpanded = false
            handBackSystemBar(after: .zero)
        }
        .onChange(of: skin) { _, _ in
            moreExpanded = false
            handBackSystemBar(after: .zero)
        }
        .onChange(of: moreExpanded) { _, open in
            guard moreOverlay else { return }
            if open {
                // Reopened from the custom bar while the hand-back below was in flight (system bar
                // already shown again): cover it once more so it does not show through the panel.
                if !systemBarCovered {
                    var swap = Transaction()
                    swap.disablesAnimations = true
                    withTransaction(swap) { systemBarCovered = true }
                }
                return
            }
            // Hand back to the system bar only once the fold and the lens's slide back have fully
            // come to rest. A fixed 450 ms cut the spring off mid-travel, so the gray lens and the
            // panel jumped the last few points at the swap.
            handBackSystemBar(after: GlassTabNavigation.restingSettleDuration)
        }
        .sheet(isPresented: $showTimerSkin) { TimerSkinSheet().appStores() }
        .sheet(item: $courseRoute) { route in
            CourseNavigator(initial: route, inSheet: true).appStores()
        }
        .modifier(DesktopWidgetNavigationModifier(chrome: chrome, visibleTabs: tabs))
    }

    private func tabPage(_ tab: AppTab) -> some View {
        tabContent(tab)
            .tint(tab == .timer ? timerNavTint : Color.accentColor)
            .chromeSuppressed(tab, "utility-page", chrome.tab == tab && utility != nil)
            .environment(\.appUtilityDestination, AppUtilityDestination(
                chrome.tab == tab ? utility : nil,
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
                        .background(SystemTabBarFade(hidden: systemBarCovered, toolbarHidden: { systemBarHidden(for: chrome.tab) }, primaryTabs: systemPrimaryTabs, hasMore: !systemOverflow.isEmpty, onSelect: { chrome.select($0) }, onMore: openSystemMore, onMeasure: recordNativeBar))
                        .tabItem {
                            Label { Text(tab.title) } icon: {
                                tab == .calendar
                                    ? CalendarTabIcon.image(day: todayClock.day)
                                    : Image(systemName: tab.symbol)
                            }
                        }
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
                    .background(SystemTabBarFade(hidden: systemBarCovered, toolbarHidden: { systemBarHidden(for: chrome.tab) }, primaryTabs: systemPrimaryTabs, hasMore: !systemOverflow.isEmpty, onSelect: { chrome.select($0) }, onMore: openSystemMore, onMeasure: recordNativeBar))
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

    private var clampedMaxVisibleTabs: Int { min(max(maxVisibleTabs, 2), 5) }

    /// With more tabs than `clampedMaxVisibleTabs` the system bar shows `keepCount` plus "…"; otherwise it shows them all.
    private var systemOverflow: [AppTab] {
        let limit = clampedMaxVisibleTabs
        let keepCount = max(1, limit - 1)
        return usesSystemTabBar && tabs.count > limit ? Array(tabs.dropFirst(keepCount)) : []
    }

    private var systemPrimaryTabs: [AppTab] {
        let keepCount = max(1, clampedMaxVisibleTabs - 1)
        return systemOverflow.isEmpty ? tabs : Array(tabs.prefix(keepCount))
    }

    private func systemBarHidden(for tab: AppTab) -> Bool {
        // A list page keeps the system bar hidden even while dragging: the custom bar floats over it,
        // so the list does not shift under the finger.
        usesMacTopTabBar || singleTab || isIntervalPreview(tab) ||
            (usesSystemTabBar && chrome.tab == tab && (bottomBarHidden || onReminderDetail))
    }

    /// Only one section is enabled in Navigation settings: there is nothing to switch to, so no
    /// tab bar is shown in any skin (Android does the same).
    private var singleTab: Bool { tabs.count <= 1 }

    private func recordNativeBar(_ layout: NativeTabBarLayout) {
        if nativeBar != layout { nativeBar = layout }
    }

    /// Padding that puts the custom glass bar where the system bar was measured (system-bar mode),
    /// falling back to the built-in 21pt sides and safe-area bottom gap.
    private func glassBarInsets(bottomGap: CGFloat) -> EdgeInsets {
        let fallback = EdgeInsets(top: 0, leading: 21, bottom: bottomGap, trailing: 21)
        guard usesSystemTabBar, let bar = nativeBar, barOverlayFrame.width > 0 else { return fallback }
        let left = bar.minX - barOverlayFrame.minX
        let right = barOverlayFrame.maxX - bar.maxX
        let bottom = barOverlayFrame.maxY - bar.rowMidY - GlassTabNavigation.collapsedHeight / 2
        // A stale or odd measurement (mid-rotation, bar off screen) must not throw the bar around.
        guard left >= 0, right >= 0, abs(left - right) <= 24, (0...80).contains(bottom) else { return fallback }
        let rtl = layoutDirection == .rightToLeft
        return EdgeInsets(top: 0, leading: rtl ? right : left, bottom: bottom, trailing: rtl ? left : right)
    }

    private func openSystemMore() {
        guard !moreExpanded else {
            withAnimation(GlassTabNavigation.restingSpring) { moreExpanded = false }
            return
        }
        coverSystemBar {
            withAnimation(GlassTabNavigation.restingSpring) { moreExpanded = true }
        }
    }

    /// System-bar mode: brings the custom bar up exactly over the system bar (no animation: it
    /// must land on the same pixels), then hides the system bar beneath it on the next turn, so
    /// no frame shows neither bar.
    private func coverSystemBar(then follow: (() -> Void)? = nil) {
        var swap = Transaction()
        swap.disablesAnimations = true
        withTransaction(swap) { moreOverlay = true }
        DispatchQueue.main.async {
            withTransaction(swap) { systemBarCovered = true }
            follow?()
        }
    }

    /// Hands back to the system bar once neither "More" nor a drag needs the custom bar: the system
    /// bar is shown beneath first, and the custom bar on top is dropped a moment later.
    private func handBackSystemBar(after delay: Duration) {
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            guard moreOverlay, !moreExpanded, !tabDragging else { return }
            var swap = Transaction()
            swap.disablesAnimations = true
            withTransaction(swap) { systemBarCovered = false }
            try? await Task.sleep(for: .milliseconds(80))
            guard !moreExpanded, !tabDragging, !systemBarCovered else { return }
            withTransaction(swap) { moreOverlay = false }
        }
    }

    private var tabView: some View {
        pages
        #if targetEnvironment(macCatalyst)
        .safeAreaInset(edge: .top, spacing: 0) {
            if usesMacTopTabBar && !singleTab && !isIntervalPreview(chrome.tab) {
                GlassTabNavigation(tabs: tabs, selected: chrome.tab, tint: [:],
                                   moreExpanded: .constant(false), headerHeight: moreHeaderHeight,
                                   onSelect: { chrome.select($0) }, onEdit: { utility = .settings },
                                   layout: .macTop(glassStyle: macGlassStyle))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
            }
        }
        #endif
        .overlay {
            GeometryReader { geometry in
                // Read the device inset after excluding the keyboard from this overlay.
                let bottomGap = max(8, geometry.safeAreaInsets.bottom - 12)
                Color.clear
                    .allowsHitTesting(false)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { barOverlayFrame = $0 }
                    .overlay(alignment: .bottom) {
                        if showsPixelTabBar {
                            PixelTabNavigation(tabs: tabs, selected: chrome.tab, moreExpanded: $moreExpanded,
                                               onSelect: { chrome.select($0) }, onEdit: { utility = .settings })
                                .padding(.horizontal, 16)
                                .padding(.bottom, bottomGap)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        } else if showsGlassTabBar {
                            GlassTabNavigation(tabs: tabs, selected: chrome.tab, tint: allTabsNavTint,
                                               moreExpanded: $moreExpanded, headerHeight: moreHeaderHeight,
                                               onSelect: { chrome.select($0) },
                                               onEdit: { utility = .settings },
                                               itemStyle: usesSystemTabBar ? nativeBar?.style : nil,
                                               maxUnfoldedTabs: clampedMaxVisibleTabs)
                                .padding(glassBarInsets(bottomGap: bottomGap))
                                // Slide only, never fade: Liquid Glass that went through an opacity
                                // animation renders stale afterwards. The bar sliding in over a list
                                // page for a drag kept its lens stuck lifted and smeared on the next
                                // tab switch. The padding includes the bottom gap, so the move still
                                // takes the whole bar off screen.
                                .transition(.move(edge: .bottom))
                        }
                    }
                    .ignoresSafeArea(.container, edges: .bottom)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .allowsHitTesting(showsGlassTabBar || showsPixelTabBar)
        }
        .animation(.easeInOut(duration: 0.22), value: bottomBarHidden)
    }

    /// Off: the Mac uses the system tab bar again, as in 1.0.3. The app-drawn top bar (1.0.4) stretched
    /// across the whole content width and dragging its glass moved the window.
    private var usesMacTopTabBar: Bool {
        false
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
        // List pages reserve nothing, also while a drag brings the bar up over them.
        if tab == .reminders && sizeClass == .compact && !chrome.isAtRoot(.reminders) { return 0 }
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
        singleTab ||
        (onReminderDetail && !tabDragging) ||
        (chrome.tab == .countdown && !chrome.isAtRoot(.countdown)) ||
        isIntervalPreview(chrome.tab) ||
        !(chrome.suppressed[chrome.tab] ?? []).isDisjoint(with: [
            "timer-fullscreen", "home-search", "calendar-search", "countdown-search", "timer-search", "countdown-preview", "interval-preview", "utility-page"
        ])
    }

    /// A pushed page of the Reminders tab on a compact screen: no bottom bar unless dragging.
    private var onReminderDetail: Bool {
        sizeClass == .compact && chrome.tab == .reminders && !chrome.isAtRoot(.reminders)
    }

    private func isIntervalPreview(_ tab: AppTab) -> Bool {
        tab == .timer && !chrome.isAtRoot(.timer)
    }

    /// The timer palette's tint, published only when the palette itself changes (not on every tick).
    private var timerPaletteChanges: AnyPublisher<Color, Never> {
        guard let timerStore else { return Empty().eraseToAnyPublisher() }
        return timerStore.$paletteId.combineLatest(timerStore.$activePreset.map { $0?.paletteId })
            .map { base, preset in TimerPalettes.palette(id: preset ?? base).navTint }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    private var timerNavTint: Color {
        chrome.navTint[.timer] ?? timerPaletteTint ?? timerStore?.palette.navTint ?? .accentColor
    }

    private var allTabsNavTint: [AppTab: Color] {
        Dictionary(uniqueKeysWithValues: AppTab.allCases.map { ($0, timerNavTint) })
    }

    @ViewBuilder
    private func tabContent(_ tab: AppTab) -> some View {
        Group {
            switch tab {
            case .reminders: HomeView()
            case .calendar: CalendarRootView()
            case .countdown: CountdownRootView()
            case .timer: TimerRootView()
            case .quadrant: QuadrantRootView()
            case .courses: CourseRootView()
            }
        }
        // Rebuild pages on a language change so computed strings are looked up again.
        .id(appLanguage)
    }

    private var selectedLocale: Locale { AppLanguage.locale(for: appLanguage) }
}

/// TabView tags: a real tab, or the "…" stand-in for the overflow tabs in system-bar mode.
enum RootTabTag: Hashable {
    case tab(AppTab)
    case more
}

/// Hides the system tab bar while the custom bar covers it. Hiding the UITabBar view (rather than
/// the SwiftUI toolbar) keeps the bar's safe-area space, so the page underneath does not jump.
/// Never fade it with `alpha`: Liquid Glass does not render correctly under partial or zero alpha,
/// and coming back from it left the glass/lens stale (an item missing, the selection smeared).
private struct SystemTabBarFade: UIViewControllerRepresentable {
    let hidden: Bool
    /// Whether the current page wants the tab bar hidden (a preview page, a list page…). That also
    /// hides the UITabBar, so the cover must never unhide a bar the page wants hidden. Read when the
    /// async block below runs, not when this view was built: a value captured earlier could be
    /// stale by then and brought the bar back over a countdown / interval preview.
    let toolbarHidden: @MainActor () -> Bool
    let primaryTabs: [AppTab]
    let hasMore: Bool
    let onSelect: @MainActor (AppTab) -> Void
    let onMore: @MainActor () -> Void
    /// Reports the system bar's position and item layout whenever it can be read cleanly.
    let onMeasure: @MainActor (NativeTabBarLayout) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        context.coordinator.parent = self
        let hidden = hidden
        let wantsHidden = toolbarHidden
        // The tab bar controller is only reachable once this child is attached.
        DispatchQueue.main.async {
            guard let tabBarController = controller.tabBarController else { return }
            let toolbarHidden = wantsHidden()
            let tabBar = tabBarController.tabBar
            context.coordinator.controller = tabBarController
            context.coordinator.interceptMore(in: tabBarController)
            context.coordinator.attach(to: tabBar)
            // Every tab page hosts one of these, so who hid the bar is recorded on the bar itself.
            // Only a bar this cover hid is ever unhidden, and only once SwiftUI wants it shown;
            // otherwise each refresh would undo SwiftUI's own hiding.
            if hidden {
                if !tabBar.isHidden { tabBar.isHidden = true }
                CoveredFlag.set(true, on: tabBar)
            } else if CoveredFlag.get(tabBar), !toolbarHidden {
                CoveredFlag.set(false, on: tabBar)
                if tabBar.isHidden {
                    tabBar.isHidden = false
                    context.coordinator.resetItemStates(in: tabBar)
                }
            }
            if !hidden, !toolbarHidden { context.coordinator.reportLayout(of: tabBar) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIDropInteractionDelegate {
        var parent: SystemTabBarFade
        weak var controller: UITabBarController?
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
            let handler: @MainActor (Int) -> Bool = { index in
                guard hasMore, index == moreIndex else { return false }
                onMore()
                return true
            }
            MoreTabDelegateProxy.install(on: controller, handleMore: handler)
        }

        /// Clears a press highlight an item was left in while the bar was hidden. Only the
        /// controls' highlight is touched: stripping layer animations or transforms across the
        /// bar also froze the system's glass lens and item transitions mid-flight.
        func resetItemStates(in tabBar: UITabBar) {
            func clear(_ view: UIView) {
                if let control = view as? UIControl {
                    if control.isHighlighted { control.isHighlighted = false }
                    return
                }
                view.subviews.forEach(clear)
            }
            clear(tabBar)
            tabBar.setNeedsLayout()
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
            let isRTL = tabBar.effectiveUserInterfaceLayoutDirection == .rightToLeft
            if let item = moreItemFrame(in: tabBar, slots: totalSlots, rtl: isRTL) {
                // Cover the real "…" button. The iOS 26 bar floats inset from its bounds, so an
                // even split of the bounds can leave part of "…" uncovered, and a touch there
                // still slides the system lens.
                interceptor.frame = CGRect(x: item.minX, y: 0, width: item.width, height: tabBar.bounds.height)
            } else {
                let slotWidth = tabBar.bounds.width / CGFloat(totalSlots)
                interceptor.frame = CGRect(
                    x: isRTL ? 0 : tabBar.bounds.width - slotWidth,
                    y: 0,
                    width: slotWidth,
                    height: tabBar.bounds.height
                )
            }
            interceptor.isHidden = false
            interceptor.onTap = { [weak self, weak tabBar] in
                guard let self else { return }
                // Measure right before the swap, so the custom bar covers the bar as it is now.
                if let tabBar { self.reportLayout(of: tabBar) }
                self.parent.onMore()
            }
            tabBar.bringSubviewToFront(interceptor)
        }

        /// The system "…" item's frame in bar coordinates. Nil when the item views can't be
        /// matched to the slot count.
        private func moreItemFrame(in tabBar: UITabBar, slots: Int, rtl: Bool) -> CGRect? {
            let items = itemControls(in: tabBar)
            guard items.count == slots, let more = rtl ? items.first : items.last else { return nil }
            return more.convert(more.bounds, to: tabBar)
        }

        /// The bar's item buttons, left to right. The bar can draw an item twice (plain and inside
        /// the selection lens); copies at the same spot count once.
        private func itemControls(in tabBar: UITabBar) -> [UIControl] {
            var found: [(control: UIControl, midX: CGFloat)] = []
            func collect(_ view: UIView) {
                if view is MoreTapInterceptor || view.isHidden || view.alpha < 0.01 { return }
                if let control = view as? UIControl, control.bounds.width > 0 {
                    let midX = control.convert(control.bounds, to: tabBar).midX
                    if !found.contains(where: { abs($0.midX - midX) < 2 }) { found.append((control, midX)) }
                    return
                }
                view.subviews.forEach(collect)
            }
            tabBar.subviews.forEach(collect)
            return found.sorted { $0.midX < $1.midX }.map { $0.control }
        }

        func reportLayout(of tabBar: UITabBar) {
            if let layout = measureLayout(of: tabBar) { parent.onMeasure(layout) }
        }

        /// Reads the system bar's position and item layout in window coordinates. Nil unless the bar
        /// is on screen, settled, and its items match the expected slots.
        private func measureLayout(of tabBar: UITabBar) -> NativeTabBarLayout? {
            guard let window = tabBar.window, !tabBar.isHidden, tabBar.alpha > 0.01,
                  tabBar.layer.animationKeys()?.isEmpty ?? true else { return nil }
            let slots = parent.primaryTabs.count + (parent.hasMore ? 1 : 0)
            let items = itemControls(in: tabBar)
            guard slots > 1, items.count == slots,
                  items.allSatisfy({ $0.transform == .identity && ($0.layer.animationKeys()?.isEmpty ?? true) })
            else { return nil }
            let frames = items.map { $0.convert($0.bounds, to: nil) }
            guard let first = frames.first, let last = frames.last,
                  let span = GlassTabNavigation.platterSpan(firstCenter: first.midX, lastCenter: last.midX,
                                                            slotCount: slots),
                  span.minX >= -1, span.maxX <= window.bounds.width + 1 else { return nil }
            let rowMidY = frames.reduce(CGFloat(0)) { $0 + $1.midY } / CGFloat(frames.count)
            // Tab order: the bar lays items out right to left in RTL.
            let rtl = tabBar.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let ordered: [(control: UIControl, frame: CGRect)] = zip(items, frames).map { (control: $0.0, frame: $0.1) }
            return NativeTabBarLayout(minX: Self.snap(span.minX), maxX: Self.snap(span.maxX),
                                      rowMidY: Self.snap(rowMidY),
                                      style: itemStyle(rtl ? Array(ordered.reversed()) : ordered))
        }

        private func itemStyle(_ items: [(control: UIControl, frame: CGRect)]) -> GlassTabItemStyle? {
            let selected = controller?.selectedIndex ?? -1
            var iconOffsets: [CGFloat] = []
            var labelOffsets: [CGFloat] = []
            var font: UIFont?
            var selectedFont: UIFont?
            for (index, item) in items.enumerated() {
                guard let image = Self.firstDescendant(of: item.control, UIImageView.self, where: { $0.image != nil }),
                      let label = Self.firstDescendant(of: item.control, UILabel.self, where: { !($0.text ?? "").isEmpty })
                else { return nil }
                let iconOffset = image.convert(image.bounds, to: nil).midY - item.frame.midY
                let labelOffset = label.convert(label.bounds, to: nil).midY - item.frame.midY
                guard abs(iconOffset) < 30, abs(labelOffset) < 30 else { return nil }
                iconOffsets.append(Self.snap(iconOffset))
                labelOffsets.append(Self.snap(labelOffset))
                if index == selected {
                    if selectedFont == nil { selectedFont = label.font }
                } else if font == nil {
                    font = label.font
                }
            }
            guard let font, (8...16).contains(font.pointSize) else { return nil }
            let symbols = parent.primaryTabs.map(\.symbol) + (parent.hasMore ? ["ellipsis"] : [])
            return GlassTabItemStyle(iconPointSize: iconPointSize(item: items.last?.control, symbol: symbols.last),
                                     iconOffsets: iconOffsets, labelOffsets: labelOffsets,
                                     font: font, selectedFont: selectedFont ?? font)
        }

        /// Scales the custom bar's 18pt symbol to the system one, compared on the trailing item
        /// ("…" when present), drawn the way the custom bar draws it (fill variant if one exists).
        private func iconPointSize(item: UIControl?, symbol: String?) -> CGFloat {
            let base: CGFloat = 18
            let configuration = UIImage.SymbolConfiguration(pointSize: base, weight: .medium, scale: .large)
            guard let item, let symbol,
                  let imageView = Self.firstDescendant(of: item, UIImageView.self, where: { $0.image != nil }),
                  let image = imageView.image,
                  let reference = UIImage(systemName: symbol + ".fill", withConfiguration: configuration)
                      ?? UIImage(systemName: symbol, withConfiguration: configuration)
            else { return base }
            let shown = imageView.preferredSymbolConfiguration.flatMap { image.applyingSymbolConfiguration($0) } ?? image
            guard reference.size.width > 0, shown.size.width > 0 else { return base }
            let ratio = shown.size.width / reference.size.width
            return (0.75...1.35).contains(ratio) ? Self.snap(base * ratio) : base
        }

        private static func firstDescendant<T: UIView>(of view: UIView, _ type: T.Type,
                                                       where match: (T) -> Bool) -> T? {
            for subview in view.subviews where !subview.isHidden && subview.alpha > 0.01 {
                if let hit = subview as? T, match(hit) { return hit }
                if let hit = firstDescendant(of: subview, type, where: match) { return hit }
            }
            return nil
        }

        /// Half-point rounding keeps repeated measurements identical, so state settles.
        private static func snap(_ value: CGFloat) -> CGFloat { (value * 2).rounded() / 2 }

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

/// Marks a UITabBar as hidden by SystemTabBarFade (shared by all its instances).
private enum CoveredFlag {
    private static var key: UInt8 = 0

    static func get(_ tabBar: UITabBar) -> Bool {
        (objc_getAssociatedObject(tabBar, &key) as? Bool) ?? false
    }

    static func set(_ value: Bool, on tabBar: UITabBar) {
        objc_setAssociatedObject(tabBar, &key, value, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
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

private final class MoreTapInterceptor: UIControl, UIGestureRecognizerDelegate {
    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = false
        backgroundColor = .clear
        // UITabBar's own lens gesture sits on the bar, an ancestor, so it still sees touches that
        // land here and would slide the system lens to "…" while the custom bar slides its own
        // (the lens moved twice). This press recognizer begins on touch-down and makes every other
        // recognizer on that touch wait for it to fail, which it never does, so the system bar
        // stays put and only the custom bar's lens travels.
        let press = UILongPressGestureRecognizer(target: self, action: #selector(handlePress(_:)))
        press.minimumPressDuration = 0
        press.allowableMovement = .greatestFiniteMagnitude
        press.cancelsTouchesInView = false
        press.delegate = self
        addGestureRecognizer(press)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard CrossScreenDrag.shared.active == nil else { return nil }
        return super.hitTest(point, with: event)
    }

    @objc private func handlePress(_ recognizer: UILongPressGestureRecognizer) {
        // Open on touch-down, like a system tab item, so the custom bar takes over at once.
        if recognizer.state == .began { onTap?() }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer.view !== self
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}

/// Grab strip on the tablet sidebar's trailing hairline. Re-laying out the sidebar and the whole
/// tab content on every drag frame stutters and flickers, so the drag only slides a guide line
/// (state local to this view, nothing else re-renders); the columns resize once, on release.
private struct SidebarResizeHandle: View {
    let width: CGFloat
    let commit: (CGFloat) -> Void
    @GestureState private var translation: CGFloat = 0
    @State private var dragging = false

    private var target: CGFloat { min(max(width + translation, 280), 400) }

    var body: some View {
        Color.clear
            .frame(width: 16)
            .contentShape(Rectangle())
            .overlay {
                if dragging {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: 3)
                        .padding(.vertical, 8)
                        .offset(x: target - width)
                        .allowsHitTesting(false)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .updating($translation) { value, state, _ in state = value.translation.width }
                    .onChanged { _ in if !dragging { dragging = true } }
                    .onEnded { value in
                        dragging = false
                        commit(min(max(width + value.translation.width, 280), 400))
                    }
            )
    }
}
