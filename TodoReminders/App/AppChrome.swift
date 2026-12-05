import SwiftUI
import UIKit

// App chrome on top of the native TabView. The tab bar itself is the system one (Liquid Glass on
// iOS 26); this file only manages the round floating "+" each page registers, which sits above the
// system tab bar at the bottom-trailing corner.
//
// Performance note: pages talk to AppChrome through a plain environment reference
// (`\.appChrome`), so registering an action or reporting depth never invalidates the pages
// themselves. Only the small "+" host view observes AppChrome.

enum AppTab: String, CaseIterable, Identifiable {
    case reminders, calendar, countdown, timer, quadrant, courses

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .reminders: "Reminders"
        case .calendar: "Calendar"
        case .countdown: "Countdown"
        case .timer: "Timer"
        case .quadrant: "Quadrant"
        case .courses: "Timetable"
        }
    }

    var symbol: String {
        switch self {
        case .reminders: "checklist"
        // SF Symbols' dated page ("4.calendar"), like the system Calendar app icon.
        case .calendar: "\(Calendar.current.component(.day, from: Date())).calendar"
        case .countdown: "clock"
        case .timer: "stopwatch"
        case .quadrant: "square.grid.2x2"
        case .courses: "book"
        }
    }

    static let defaultOrder: [AppTab] = allCases

    static func ordered(from stored: String) -> [AppTab] {
        let parsed = stored.split(separator: ",").compactMap { AppTab(rawValue: String($0)) }
        var seen = Set<AppTab>()
        let unique = parsed.filter { seen.insert($0).inserted }
        let missing = defaultOrder.filter { !seen.contains($0) }
        return unique + missing
    }

    static func encodeOrder(_ tabs: [AppTab]) -> String {
        tabs.map(\.rawValue).joined(separator: ",")
    }
}

/// Publishes when the calendar day changes so tab bars redraw the dated Calendar icon.
@MainActor
final class TodayClock: ObservableObject {
    static let shared = TodayClock()
    @Published private(set) var day = Calendar.current.component(.day, from: Date())
    private var observers: [NSObjectProtocol] = []

    private init() {
        let names: [Notification.Name] = [.NSCalendarDayChanged, UIApplication.significantTimeChangeNotification,
                                          UIApplication.didBecomeActiveNotification]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { TodayClock.shared.refresh() }
            }
        }
    }

    private func refresh() {
        let now = Calendar.current.component(.day, from: Date())
        if now != day { day = now }
    }
}

@MainActor
final class AppChrome: ObservableObject {
    struct AddAction {
        let id: String
        /// Only shown while the tab sits on its root page (Android: top-level routes only).
        let rootOnly: Bool
        let tint: Color?
        let iconTint: Color?
        let label: LocalizedStringKey
        let perform: () -> Void
    }

    @Published var tab: AppTab = .reminders
    /// Android adaptiveNavigation.sidebarExpanded: the tablet sidebar, remembered between launches.
    @Published var sidebarExpanded: Bool = UserDefaults.standard.bool(forKey: "app.sidebarExpanded") {
        didSet { UserDefaults.standard.set(sidebarExpanded, forKey: "app.sidebarExpanded") }
    }
    /// Set when opening a home widget's detail (countdown / activity) hid the sidebar; going back restores it.
    var sidebarHiddenForWidget = false
    @Published private(set) var depth: [AppTab: Int] = [:]
    @Published private(set) var actions: [AppTab: [AddAction]] = [:]
    @Published private(set) var suppressed: [AppTab: Set<String>] = [:]
    /// Tint of the selected tab item (the Timer tab follows the timer palette).
    @Published private(set) var navTint: [AppTab: Color] = [:]

    /// Called when the already-selected tab is tapped again. Not published: nothing renders it.
    private var popHandlers: [AppTab: () -> Void] = [:]

    func setDepth(_ value: Int, for tab: AppTab) {
        if depth[tab] != value { depth[tab] = value }
    }

    func setNavTint(_ color: Color, for tab: AppTab) {
        if navTint[tab] != color { navTint[tab] = color }
    }

    func setSuppressed(_ reason: String, _ on: Bool, for tab: AppTab) {
        var set = suppressed[tab] ?? []
        if on { set.insert(reason) } else { set.remove(reason) }
        if set != suppressed[tab] ?? [] { suppressed[tab] = set }
    }

    func register(_ action: AddAction, for tab: AppTab) {
        var list = actions[tab] ?? []
        list.removeAll { $0.id == action.id }
        list.append(action)
        actions[tab] = list
    }

    func unregister(id: String, for tab: AppTab) {
        guard var list = actions[tab], list.contains(where: { $0.id == id }) else { return }
        list.removeAll { $0.id == id }
        actions[tab] = list
    }

    func setPopHandler(_ handler: (() -> Void)?, for tab: AppTab) {
        popHandlers[tab] = handler
    }

    func select(_ newTab: AppTab) {
        if newTab == tab {
            if let handler = popHandlers[newTab] { withAnimation(.snappy) { handler() } }
        } else {
            tab = newTab
        }
    }

    func isAtRoot(_ tab: AppTab) -> Bool { (depth[tab] ?? 0) == 0 }

    func isSuppressed(_ tab: AppTab) -> Bool { !(suppressed[tab] ?? []).isEmpty }

    func addAction(for tab: AppTab) -> AddAction? {
        guard !isSuppressed(tab) else { return nil }
        let atRoot = isAtRoot(tab)
        return actions[tab]?.last { !$0.rootOnly || atRoot }
    }
}

enum AppChromeMetrics {
    static let addSize: CGFloat = 52
    static let sideMargin: CGFloat = 20
    static let bottomMargin: CGFloat = 12
    /// Space kept clear under scrolling content so the last row can scroll out from under the "+".
    static let reserve: CGFloat = 64
    static let appear = Animation.spring(response: 0.42, dampingFraction: 0.78)
}

// MARK: - Non-observing environment reference

private struct AppChromeKey: EnvironmentKey {
    static let defaultValue: AppChrome? = nil
}

private struct ChromeBottomReserveKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

private struct ChromeAddHiddenKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// AppChrome without subscribing to its changes. Nil outside the main tab view (e.g. full-screen covers).
    var appChrome: AppChrome? {
        get { self[AppChromeKey.self] }
        set { self[AppChromeKey.self] = newValue }
    }

    /// Height the floating bar and "+" occupy above the device's bottom safe area.
    var chromeBottomReserve: CGFloat {
        get { self[ChromeBottomReserveKey.self] }
        set { self[ChromeBottomReserveKey.self] = newValue }
    }

    /// True while the floating More panel is expanded so the "+" button does not bleed through it.
    var chromeAddHidden: Bool {
        get { self[ChromeAddHiddenKey.self] }
        set { self[ChromeAddHiddenKey.self] = newValue }
    }
}

extension View {
    /// Keeps fixed (non-scrolling) page content clear of the floating bar and "+". The safe-area
    /// padding RootTabView adds outside a page's NavigationStack does not reach the stack's root
    /// content, so this tops the inset up from inside it — only by what is still missing.
    func chromeBottomClearance() -> some View {
        modifier(ChromeBottomClearance())
    }
}

private struct ChromeBottomClearance: ViewModifier {
    @Environment(\.chromeBottomReserve) private var reserve

    func body(content: Content) -> some View {
        GeometryReader { geo in
            let device = UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow?.safeAreaInsets.bottom }
                .first ?? 0
            let inherited = max(0, geo.safeAreaInsets.bottom - device)
            content
                .padding(.bottom, max(0, reserve - inherited))
        }
    }
}

// MARK: - Registration helpers

private struct ChromeAddModifier: ViewModifier {
    @Environment(\.appChrome) private var chrome
    let tab: AppTab
    let id: String
    let enabled: Bool
    let rootOnly: Bool
    let tint: Color?
    let iconTint: Color?
    let label: LocalizedStringKey
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { sync() }
            .onDisappear { chrome?.unregister(id: id, for: tab) }
            .onChange(of: enabled) { _, _ in sync() }
            .onChange(of: tint) { _, _ in sync() }
            .onChange(of: iconTint) { _, _ in sync() }
            .onChange(of: label) { _, _ in sync() }
    }

    private func sync() {
        guard let chrome else { return }
        if enabled {
            chrome.register(.init(id: id, rootOnly: rootOnly, tint: tint, iconTint: iconTint, label: label, perform: action), for: tab)
        } else {
            chrome.unregister(id: id, for: tab)
        }
    }
}

private struct ChromeDepthModifier: ViewModifier {
    @Environment(\.appChrome) private var chrome
    let tab: AppTab
    let depth: Int

    func body(content: Content) -> some View {
        content
            .onAppear { chrome?.setDepth(depth, for: tab) }
            .onChange(of: depth) { _, value in
                withAnimation(AppChromeMetrics.appear) { chrome?.setDepth(value, for: tab) }
            }
    }
}

private struct ChromeSuppressModifier: ViewModifier {
    @Environment(\.appChrome) private var chrome
    let tab: AppTab
    let reason: String
    let active: Bool

    func body(content: Content) -> some View {
        content
            .onAppear { chrome?.setSuppressed(reason, active, for: tab) }
            .onDisappear { chrome?.setSuppressed(reason, false, for: tab) }
            .onChange(of: active) { _, value in
                withAnimation(AppChromeMetrics.appear) { chrome?.setSuppressed(reason, value, for: tab) }
            }
    }
}

private struct ChromePopModifier: ViewModifier {
    @Environment(\.appChrome) private var chrome
    let tab: AppTab
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { chrome?.setPopHandler(action, for: tab) }
    }
}

private struct ChromeInteractivePopModifier: ViewModifier {
    @Environment(\.appChrome) private var chrome
    let tab: AppTab?
    let clearingReason: String?

    func body(content: Content) -> some View {
        content.background {
            InteractivePopObserver(chrome: chrome, tab: tab, clearingReason: clearingReason)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
    }
}

private struct InteractivePopObserver: UIViewControllerRepresentable {
    let chrome: AppChrome?
    let tab: AppTab?
    let clearingReason: String?

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        update(controller)
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        update(controller)
    }

    private func update(_ controller: Controller) {
        controller.chrome = chrome
        controller.observedTab = tab
        controller.clearingReason = clearingReason
    }

    final class Controller: UIViewController {
        weak var chrome: AppChrome?
        var observedTab: AppTab?
        var clearingReason: String?

        private var didCommitPop = false
        private var savedDepth: Int?
        private var savedSuppressed: Bool?
        private var poppedTab: AppTab?
        /// The tab whose stack holds this page, fixed when it first appears. Reading `chrome.tab` at
        /// pop time was wrong when the pop also switched tabs (e.g. countdown → "open timer"): the
        /// pop then decremented the *new* tab's depth and the bar showed on its preview page.
        private var homeTab: AppTab?

        private var resolvedTab: AppTab? { observedTab ?? homeTab ?? chrome?.tab }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            if homeTab == nil { homeTab = observedTab ?? chrome?.tab }
            cancelPop()
            // A pushed page is on screen, so its tab is not at root. Heals a depth that went stale.
            if isPushedPage, let chrome, let tab = resolvedTab, (chrome.depth[tab] ?? 0) == 0 {
                chrome.setDepth(1, for: tab)
            }
        }

        /// True only for a page pushed onto a stack (not a stack's root, not a sheet's root).
        private var isPushedPage: Bool {
            // A stack inside a sheet/cover has a presenter; only the main window's tab stacks count.
            guard let nav = navigationController, nav.presentingViewController == nil else { return false }
            var current: UIViewController? = self
            while let vc = current {
                if let index = nav.viewControllers.firstIndex(where: { $0 === vc }) { return index > 0 }
                current = vc.parent
            }
            return false
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard let coordinator = transitionCoordinator,
                  isPoppingFromNavigationStack(via: coordinator) else { return }
            // Wait until the transition finishes (including interactive zoom dismiss) before restoring the
            // bottom bar & safe-area reserve, so RootTabView never re-layouts the source page mid-zoom.
            coordinator.animate(alongsideTransition: nil) { [weak self] context in
                guard let self, !context.isCancelled else { return }
                self.commitPop()
            }
        }

        private func isPoppingFromNavigationStack(via coordinator: UIViewControllerTransitionCoordinator) -> Bool {
            guard let fromVC = coordinator.viewController(forKey: .from) else { return false }
            var current: UIViewController? = self
            var isInsideFromVC = false
            while let vc = current {
                if vc === fromVC {
                    isInsideFromVC = true
                    break
                }
                current = vc.parent
            }
            guard isInsideFromVC else { return false }
            let removedFromStack = navigationController.map { nav in
                !nav.viewControllers.contains { $0 === fromVC }
            } ?? false
            return (fromVC.isMovingFromParent || removedFromStack) && !fromVC.isBeingDismissed
        }

        private func commitPop() {
            guard !didCommitPop, let chrome, let targetTab = resolvedTab else { return }
            didCommitPop = true
            let currentDepth = chrome.depth[targetTab] ?? 0
            savedDepth = currentDepth
            savedSuppressed = clearingReason.map { chrome.suppressed[targetTab]?.contains($0) ?? false }
            poppedTab = targetTab
            withAnimation(AppChromeMetrics.appear) {
                if currentDepth > 0 {
                    chrome.setDepth(currentDepth - 1, for: targetTab)
                }
                if let clearingReason {
                    chrome.setSuppressed(clearingReason, false, for: targetTab)
                }
            }
        }

        private func cancelPop() {
            guard didCommitPop else { return }
            didCommitPop = false
            guard let chrome, let targetTab = poppedTab else {
                savedDepth = nil
                savedSuppressed = nil
                poppedTab = nil
                return
            }
            withAnimation(AppChromeMetrics.appear) {
                if let savedDepth {
                    chrome.setDepth(savedDepth, for: targetTab)
                }
                if let clearingReason, let savedSuppressed {
                    chrome.setSuppressed(clearingReason, savedSuppressed, for: targetTab)
                }
            }
            savedDepth = nil
            savedSuppressed = nil
            poppedTab = nil
        }
    }
}

extension View {
    /// Registers what the floating "+" does while this view is on screen.
    func chromeAddAction(
        _ tab: AppTab,
        id: String,
        enabled: Bool = true,
        rootOnly: Bool = false,
        tint: Color? = nil,
        iconTint: Color? = nil,
        label: LocalizedStringKey = "New Reminder",
        perform action: @escaping () -> Void
    ) -> some View {
        modifier(ChromeAddModifier(tab: tab, id: id, enabled: enabled, rootOnly: rootOnly, tint: tint,
                                   iconTint: iconTint, label: label, action: action))
    }

    /// Reports the navigation depth of a tab's stack (root-only "+" actions hide on pushed pages).
    func chromeDepth(_ tab: AppTab, _ depth: Int) -> some View {
        modifier(ChromeDepthModifier(tab: tab, depth: depth))
    }

    /// Hides the "+" while `active` (search, selection, full screen…).
    func chromeSuppressed(_ tab: AppTab, _ reason: String, _ active: Bool) -> some View {
        modifier(ChromeSuppressModifier(tab: tab, reason: reason, active: active))
    }

    /// Runs `action` when the user taps the already-selected tab.
    func onChromePopToRoot(_ tab: AppTab, perform action: @escaping () -> Void) -> some View {
        modifier(ChromePopModifier(tab: tab, action: action))
    }

    /// Restores the bottom bar as soon as an interactive swipe/zoom pop commits, instead of waiting
    /// for SwiftUI's `NavigationStack` path binding to update after the transition finishes.
    func restoreTabBarOnInteractivePop(_ tab: AppTab? = nil, clearing reason: String? = nil) -> some View {
        modifier(ChromeInteractivePopModifier(tab: tab, clearingReason: reason))
    }

    /// Floating "+" for `tab`, above the system tab bar. Applied once per tab by RootTabView.
    func chromeAddButton(for tab: AppTab) -> some View {
        modifier(ChromeAddHost(tab: tab))
    }
}

// MARK: - Floating "+"

/// The only view that observes AppChrome inside a tab: keeps changes to the "+" from re-rendering pages.
private struct ChromeAddHost: ViewModifier {
    let tab: AppTab

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) { ChromeReserve(tab: tab) }
            .overlay(alignment: .bottomTrailing) { ChromeAddOverlay(tab: tab) }
    }
}

private struct ChromeReserve: View {
    @EnvironmentObject private var chrome: AppChrome
    let tab: AppTab

    var body: some View {
        Color.clear
            .frame(height: chrome.addAction(for: tab) != nil ? AppChromeMetrics.reserve : 0)
            .allowsHitTesting(false)
    }
}

private struct ChromeAddOverlay: View {
    @EnvironmentObject private var chrome: AppChrome
    @Environment(\.appSkin) private var skin
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.chromeAddHidden) private var addHidden
    let tab: AppTab

    var body: some View {
        let add = chrome.addAction(for: tab)
        let monoFill: Color = colorScheme == .dark ? .white : Color(argb: 0xFF1C1C1E)
        let monoIcon: Color = colorScheme == .dark ? .black : .white
        ZStack {
            if let add {
                let fill = add.tint ?? monoFill
                let iconTint = add.iconTint ?? (add.tint == nil ? monoIcon : .white)
                Group {
                    if skin == .pixel {
                        PixelAddButton(tint: fill, iconTint: iconTint, label: add.label) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            add.perform()
                        }
                    } else {
                        FloatingAddButton(action: add, fill: fill, iconTint: iconTint)
                    }
                }
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                    .id(add.id)
            }
        }
        .padding(.trailing, AppChromeMetrics.sideMargin)
        .padding(.bottom, AppChromeMetrics.bottomMargin)
        .opacity(addHidden ? 0 : 1)
        .allowsHitTesting(!addHidden)
        .animation(AppChromeMetrics.appear, value: add?.id)
        // Hide at once when More opens; come back only once its fold is about over, so the glass
        // "+" does not fade in (and redraw) through the closing panel during the fold's frames.
        .animation(addHidden ? .easeInOut(duration: 0.18) : .easeInOut(duration: 0.18).delay(0.22),
                   value: addHidden)
        .ignoresSafeArea(.keyboard)
    }
}

/// Round "+" button: monochrome on root pages, list-tinted inside detail lists.
private struct FloatingAddButton: View {
    let action: AppChrome.AddAction
    let fill: Color
    let iconTint: Color

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action.perform()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(iconTint)
                .frame(width: AppChromeMetrics.addSize, height: AppChromeMetrics.addSize)
                .modifier(AddButtonBackground(fill: fill))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(action.label))
    }
}

private struct AddButtonBackground: ViewModifier {
    let fill: Color

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(fill).interactive(), in: Circle())
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(Circle().fill(fill))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
    }
}

struct ChromePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Tablet sidebar (Android sidebar-toggle header action + GlasmioAdaptiveNavigation sidebar)

extension Notification.Name {
    /// Posted by the sidebar to open a list / smart list on the Reminders tab.
    static let openHomeRoute = Notification.Name("app.openHomeRoute")
}

private struct SidebarToggleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.appChrome) private var chrome
    let enabled: Bool

    func body(content: Content) -> some View {
        content.toolbar {
            if enabled && sizeClass == .regular {
                AppToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        withAnimation(.snappy) { chrome?.sidebarExpanded.toggle() }
                    } label: { Image(systemName: "sidebar.left").foregroundStyle(colorScheme == .dark ? Color.white : Color.black) }
                        .accessibilityLabel("Show Sidebar")
                }
                .pixelHidesGlass()
            }
        }
    }
}

extension View {
    /// The wide-layout sidebar toggle in the leading toolbar slot of a tab's root page.
    func sidebarToggleButton(enabled: Bool = true) -> some View {
        modifier(SidebarToggleModifier(enabled: enabled))
    }
}

/// Persistent tablet sidebar, as on Android: the reminders home page itself (smart list cards,
/// My Lists, tags). Picking a list opens it on the Reminders tab; the tab bar stays the system one.
struct AppSidebar: View {
    @EnvironmentObject private var chrome: AppChrome

    var body: some View {
        let _ = DiagLog.shared.count("AppSidebar.body")
        HomeView(sidebarOpen: open)
    }

    private func open(_ route: HomeRoute) {
        if chrome.tab != .reminders { chrome.select(.reminders) }
        // A countdown / activity opening from its card takes the content column; hide the sidebar so it
        // gets the full width (Android opens these full screen). Every tap, not only the first.
        if case .widget = route {
            if chrome.sidebarExpanded {
                chrome.sidebarHiddenForWidget = true
                withAnimation(.snappy) { chrome.sidebarExpanded = false }
            }
        } else {
            chrome.sidebarHiddenForWidget = false
        }
        // Let the Reminders tab come on screen before it receives the route.
        DispatchQueue.main.async { NotificationCenter.default.post(name: .openHomeRoute, object: route) }
    }
}
