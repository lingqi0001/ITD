import SwiftUI
#if targetEnvironment(macCatalyst)
import ServiceManagement
#endif
import UIKit

/// Where "Open Settings" goes. On iPhone / iPad it is the app's own page in Settings; the iOS app
/// running on a Mac has no such page, so it opens the matching Privacy & Security pane instead.
/// Height of the app's own window. On a Mac the window is resizable and much smaller than the
/// screen, so layout caps based on `UIScreen.main.bounds` would be far too tall there.
@MainActor
enum WindowMetrics {
    static var height: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        if let window = scene?.keyWindow ?? scene?.windows.first {
            return window.bounds.height
        }
        return UIScreen.main.bounds.height
    }
}

enum SystemSettingsLink {
    enum Pane: String {
        case calendars = "Privacy_Calendars"
        case reminders = "Privacy_Reminders"
    }

    static var runsOnMac: Bool {
        ProcessInfo.processInfo.isiOSAppOnMac || ProcessInfo.processInfo.isMacCatalystApp
    }

    static func url(_ pane: Pane) -> URL? {
        if runsOnMac {
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)")
        }
        return URL(string: UIApplication.openSettingsURLString)
    }
}

/// The product name for "this iPhone / iPad / Mac" in UI text. Product names stay untranslated.
@MainActor
enum DeviceNoun {
    static var current: String {
        if SystemSettingsLink.runsOnMac { return "Mac" }
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }
}

enum AppUtility: String, Identifiable {
    case settings, sync, shared, timerSkin
    var id: String { rawValue }
}

/// Opens a utility page (Settings, Sync…). The root view re-creates this on every render; as a bare closure
/// each new copy counted as an environment change, so every tab's page re-ran on each tab switch (250–900 ms
/// stalls on Mac). It always does the same thing, so all instances compare equal.
struct OpenAppUtilityAction: Equatable {
    private let action: (AppUtility) -> Void
    init(_ action: @escaping (AppUtility) -> Void) { self.action = action }
    func callAsFunction(_ item: AppUtility) { action(item) }
    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

/// The utility page pushed on a tab's stack. Compares by the page shown, so re-creating it on every root
/// render only refreshes the tab whose page actually changed.
struct AppUtilityDestination: Equatable {
    let wrappedValue: AppUtility?
    private let get: () -> AppUtility?
    private let set: (AppUtility?) -> Void

    init(_ value: AppUtility?, get: @escaping () -> AppUtility?, set: @escaping (AppUtility?) -> Void) {
        wrappedValue = value
        self.get = get
        self.set = set
    }

    init(_ binding: Binding<AppUtility?>) {
        self.init(binding.wrappedValue, get: { binding.wrappedValue }, set: { binding.wrappedValue = $0 })
    }

    var binding: Binding<AppUtility?> { Binding(get: get, set: set) }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.wrappedValue == rhs.wrappedValue }
}

private struct OpenAppUtilityKey: EnvironmentKey {
    static let defaultValue = OpenAppUtilityAction { _ in }
}

private struct AppUtilityDestinationKey: EnvironmentKey {
    static let defaultValue = AppUtilityDestination(.constant(nil))
}

extension EnvironmentValues {
    var appUtilityDestination: AppUtilityDestination {
        get { self[AppUtilityDestinationKey.self] }
        set { self[AppUtilityDestinationKey.self] = newValue }
    }
    var openAppUtility: OpenAppUtilityAction {
        get { self[OpenAppUtilityKey.self] }
        set { self[OpenAppUtilityKey.self] = newValue }
    }
}

private struct AppUtilityNavigation: ViewModifier {
    @Environment(\.appUtilityDestination) private var destination

    func body(content: Content) -> some View {
        content.navigationDestination(item: destination.binding) { item in
            Group {
                switch item {
                case .settings: AppSettingsSheet()
                case .sync: AppSyncSheet()
                case .shared: AppSharedSheet()
                case .timerSkin: EmptyView()
                }
            }
            .toolbar(.hidden, for: .tabBar)
        }
    }
}

extension View {
    func appUtilityNavigation() -> some View { modifier(AppUtilityNavigation()) }
}

struct AppUtilityMenuItems: View {
    @Environment(\.openAppUtility) private var open
    var body: some View {
        Button { open(.timerSkin) } label: { Label("Timer Skin", systemImage: "paintpalette") }
        Button { open(.sync) } label: { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
        Button { open(.settings) } label: { Label("Settings", systemImage: "gearshape") }
    }
}

struct AppSettingsSheet: View {
    @EnvironmentObject private var store: ReminderStore
    @ObservedObject private var cloudRegion = CloudServiceRegion.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL
    @Environment(\.isPixel) private var isPixel
    @AppStorage("app.appearance") private var appearance = "system"
    @AppStorage(MacGlass.storageKey) private var macGlassStyle = MacGlass.liquid
    @AppStorage(MacGlass.timerToolbarFitKey) private var macTimerToolbarFit = false
    @AppStorage("app.language") private var appLanguage = "system"
    @AppStorage("navigation.reminders") private var showReminders = true
    @AppStorage("navigation.calendar") private var showCalendar = true
    @AppStorage("navigation.countdown") private var showCountdown = true
    @AppStorage("navigation.quadrant") private var showQuadrant = true
    @AppStorage("navigation.timer") private var showTimer = true
    @AppStorage("navigation.courses") private var showCourses = true
    @AppStorage("navigation.order") private var navigationOrder = ""
    @AppStorage("navigation.maxVisibleTabs") private var maxVisibleTabs = 5
    @AppStorage("startup.tab") private var startupTab = "reminders"
    @AppStorage("startup.calendarMode") private var startupCalendarMode = "month"
    @AppStorage("startup.timerMode") private var startupTimerMode = "countdown"
    @AppStorage("home.sidebarMode") private var sidebarMode = false
    @AppStorage("home.sidebarRoute") private var sidebarRoute = "smart:today"
    @AppStorage("mac.restoreLastPage") private var macRestoreLastPage = true
    #if targetEnvironment(macCatalyst)
    @State private var loginItemEnabled = false
    @State private var loginItemError: String?

    private func refreshLoginItem() {
        loginItemEnabled = SMAppService.mainApp.status == .enabled
        loginItemError = SMAppService.mainApp.status == .requiresApproval
            ? String(localized: "Allow Chrono in System Settings > General > Login Items.") : nil
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            refreshLoginItem()
        } catch {
            refreshLoginItem()
            loginItemError = error.localizedDescription
        }
    }
    #endif
    @State private var orderedTabs: [AppTab] = AppTab.defaultOrder
    @StateObject private var reorderController = NavigationReorderController()
    var body: some View {
            AppForm {
                Section("Account") {
                    if cloudRegion.isAvailable {
                        NavigationLink("Sign In and Sync") { AppSyncSheet() }
                    } else {
                        CloudServiceAvailabilityMessage()
                    }
                }.pixelFormSection()
                if !cloudRegion.isAvailable {
                    Section {
                        NavigationLink("Local Network Sync") { AppSyncSheet() }
                    }.pixelFormSection()
                }
                AppleIntegrationSettingsSection()
                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    SkinSettingsRow()
                    // TEMPORARY Mac glass comparison (see MacGlass); only the glass skin draws glass.
                    if MacGlass.isMac && !isPixel {
                        Picker("Glass Effect (Mac Test)", selection: $macGlassStyle) {
                            Text("Liquid Glass").tag(MacGlass.liquid)
                            Text("Frosted Glass").tag(MacGlass.frosted)
                        }
                    }
                }.pixelFormSection()
                Section {
                    Picker("Language", selection: $appLanguage) {
                        Text("System").tag("system")
                        ForEach(AppLanguage.available, id: \.self) { code in
                            Text(verbatim: AppLanguage.displayName(code)).tag(code)
                        }
                    }
                    .onChange(of: appLanguage) { _, value in AppLanguage.apply(value) }
                } header: {
                    Text("Language")
                } footer: {
                    Text("Some text switches language after the app restarts.")
                }.pixelFormSection()
                Section {
                    ForEach(orderedTabs) { tab in
                        navigationRow(for: tab)
                    }
                    Picker("Visible Tabs", selection: $maxVisibleTabs) {
                        ForEach([2, 3, 4, 5], id: \.self) { count in
                            Text("\(count)").tag(count)
                        }
                    }
                } header: {
                    Text("Navigation")
                } footer: {
                    Text("Choose up to six items. At least one item must remain visible. Press and drag the reorder button to change order.")
                }.pixelFormSection()
                Section {
                    Toggle("List as Home", isOn: $sidebarMode)
                    if sidebarMode || sizeClass == .regular {
                        Picker("Default List", selection: $sidebarRoute) {
                            ForEach(SmartListKind.defaultOrder) { kind in
                                Text(kind.title).tag("smart:\(kind.rawValue)")
                            }
                            ForEach(store.lists.filter { !$0.isGroup }) { list in
                                Text(list.name).tag("list:\(list.id)")
                            }
                            ForEach(store.lists.filter(\.isGroup)) { group in
                                Text("\(group.name) (\(String(localized: "Group")))").tag("group:\(group.id)")
                            }
                        }
                    }
                } footer: {
                    Text("Open Reminders with a sidebar and a default list.")
                }.pixelFormSection()
                #if targetEnvironment(macCatalyst)
                Section("Mac") {
                    Toggle("Launch at Login", isOn: Binding(
                        get: { loginItemEnabled },
                        set: { setLaunchAtLogin($0) }
                    ))
                    Toggle("Restore Last Page", isOn: $macRestoreLastPage)
                    if let loginItemError {
                        Text(loginItemError).font(.footnote).foregroundStyle(.secondary)
                    }
                }.pixelFormSection()
                #endif
                Section("Startup") {
                    Picker("Startup Page", selection: $startupTab) {
                        ForEach(orderedTabs.filter(isTabVisible)) { tab in
                            Text(tab.title).tag(tab.rawValue)
                        }
                    }
                    if startupTab == "calendar" {
                        Picker("Calendar View", selection: $startupCalendarMode) {
                            ForEach(CalendarRootView.DisplayMode.allCases, id: \.rawValue) { mode in
                                Text(mode.title).tag(mode.rawValue)
                            }
                        }
                    }
                    if startupTab == "timer" {
                        Picker("Timer Mode", selection: $startupTimerMode) {
                            ForEach(TimerMode.allCases) { mode in Text(mode.title).tag(mode.rawValue) }
                        }
                    }
                }.pixelFormSection()
                Section("Application") {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                    LabeledContent("Build", value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—")
                }.pixelFormSection()
                Section("Support") {
                    LabeledContent("Created by", value: "Lingqi Mo")
                    Button {
                        if let url = URL(string: "mailto:moss932888@gmail.com") {
                            openURL(url)
                        }
                    } label: {
                        LabeledContent {
                            Text(verbatim: "moss932888@gmail.com")
                                .foregroundStyle(.secondary)
                        } label: {
                            Text("Contact")
                        }
                    }
                    .foregroundStyle(.primary)
                }.pixelFormSection()
                Section("Legal") {
                    NavigationLink("Open Source Licenses") { OpenSourceLicensesView() }
                }.pixelFormSection()
                Section {
                    PerfRecordingButton()
                    DiagExportButton()
                    if MacGlass.isMac {
                        Toggle("Timer Toolbar: Full Width (Test)", isOn: $macTimerToolbarFit)
                    }
                    NavigationLink("Add Widget Log") { DiagLogView() }
                    NavigationLink("Service Availability") { CloudServiceRegionDiagnosticsView() }
                } header: {
                    Text("Diagnostics")
                } footer: {
                    Text("Performance recording runs for 60 seconds: close Settings, use the app where it stutters, then come back and export the log.")
                }.pixelFormSection()
            }
            .navigationTitle("Settings")
            .menusPixelPage(title: "Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .onAppear {
                #if targetEnvironment(macCatalyst)
                refreshLoginItem()
                #endif
                let initial = AppTab.ordered(from: navigationOrder)
                orderedTabs = initial
                reorderController.orderedTabs = initial
                reorderController.isPixel = isPixel
                reorderController.onCommit = { newOrder in
                    withAnimation(.snappy(duration: 0.22)) {
                        orderedTabs = newOrder
                    }
                    navigationOrder = AppTab.encodeOrder(newOrder)
                }
                validateSidebarRoute()
            }
            .onDisappear { reorderController.cancelDrag() }
            #if targetEnvironment(macCatalyst)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                refreshLoginItem()
            }
            #endif
            .onChange(of: isPixel) { _, value in reorderController.isPixel = value }
            .onChange(of: navigationOrder) { _, value in
                guard reorderController.draggedTab == nil else { return }
                let updated = AppTab.ordered(from: value)
                if orderedTabs != updated {
                    orderedTabs = updated
                    reorderController.orderedTabs = updated
                }
            }
            .onChange(of: store.lists.map(\.id)) { _, _ in validateSidebarRoute() }
    }

    private func navigationRow(for tab: AppTab) -> some View {
        let isDragged = reorderController.draggedTab == tab
        return HStack(spacing: 12) {
            Toggle(tab.title, isOn: navigationToggle(for: tab))
                .frame(maxWidth: .infinity, alignment: .leading)
            NavigationReorderHandle(tab: tab, controller: reorderController)
                .accessibilityLabel("Reorder")
                .accessibilityHint(tab.title)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: moveTab(tab, by: -1)
                    case .decrement: moveTab(tab, by: 1)
                    @unknown default: break
                    }
                }
        }
        .opacity(isDragged ? 0 : 1)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            reorderController.rowFrames[tab] = frame
        }
    }

    private func isTabVisible(_ tab: AppTab) -> Bool {
        switch tab {
        case .reminders: showReminders
        case .calendar: showCalendar
        case .countdown: showCountdown
        case .timer: showTimer
        case .quadrant: showQuadrant
        case .courses: showCourses
        }
    }

    private func setTabVisible(_ tab: AppTab, _ visible: Bool) {
        switch tab {
        case .reminders: showReminders = visible
        case .calendar: showCalendar = visible
        case .countdown: showCountdown = visible
        case .timer: showTimer = visible
        case .quadrant: showQuadrant = visible
        case .courses: showCourses = visible
        }
    }

    private func navigationToggle(for tab: AppTab) -> Binding<Bool> {
        Binding(
            get: { isTabVisible(tab) },
            set: { enabled in
                let count = AppTab.allCases.filter(isTabVisible).count
                if enabled || count > 1 { setTabVisible(tab, enabled) }
            }
        )
    }

    private func moveTab(_ tab: AppTab, by delta: Int) {
        guard let index = orderedTabs.firstIndex(of: tab) else { return }
        let target = min(max(index + delta, 0), orderedTabs.count - 1)
        guard target != index else { return }
        var updated = orderedTabs
        let moving = updated.remove(at: index)
        updated.insert(moving, at: target)
        withAnimation(.snappy(duration: 0.22)) {
            orderedTabs = updated
        }
        reorderController.orderedTabs = updated
        navigationOrder = AppTab.encodeOrder(updated)
    }

    private func validateSidebarRoute() {
        if sidebarRoute.hasPrefix("list:") {
            let id = String(sidebarRoute.dropFirst(5))
            if !store.lists.contains(where: { $0.id == id && !$0.isGroup }) { sidebarRoute = "smart:today" }
        } else if sidebarRoute.hasPrefix("group:") {
            let id = String(sidebarRoute.dropFirst(6))
            if !store.lists.contains(where: { $0.id == id && $0.isGroup }) { sidebarRoute = "smart:today" }
        } else if !sidebarRoute.hasPrefix("smart:") || SmartListKind(rawValue: String(sidebarRoute.dropFirst(6))) == nil {
            sidebarRoute = "smart:today"
        }
    }
}

// MARK: - Navigation Reorder Handle

@MainActor
private final class NavigationReorderController: ObservableObject {
    @Published var draggedTab: AppTab?

    var rowFrames: [AppTab: CGRect] = [:]
    var orderedTabs: [AppTab] = AppTab.defaultOrder
    var isPixel = false
    var onCommit: (([AppTab]) -> Void)?

    private var sectionMinY: CGFloat = 0
    private var rowPitches: [AppTab: CGFloat] = [:]
    private var dragStartMidY: CGFloat = 0
    private var dragStartTouchY: CGFloat = 0
    private var dragCardCenterX: CGFloat = 0
    private var dragCardOffsetY: CGFloat = 0
    private var floatingCard: UIView?
    private var isFinishing = false

    func beginDrag(tab: AppTab, from view: UIView, touchInWindow: CGPoint) {
        guard draggedTab == nil, !isFinishing,
              let window = view.window,
              let startFrame = rowFrames[tab] else { return }

        let frames = orderedTabs.compactMap { rowFrames[$0] }
        guard frames.count == orderedTabs.count else { return }

        var pitches: [AppTab: CGFloat] = [:]
        let interRowGap: CGFloat = frames.count > 1 ? max(0, frames[1].minY - frames[0].maxY) : 0
        for (index, item) in orderedTabs.enumerated() {
            let current = frames[index]
            if index + 1 < frames.count {
                pitches[item] = max(current.height, frames[index + 1].minY - current.minY)
            } else {
                pitches[item] = current.height + interRowGap
            }
        }
        sectionMinY = frames[0].minY - interRowGap / 2
        rowPitches = pitches

        let cell = enclosingCell(from: view)
        let cardFrame = cell.map { $0.convert($0.bounds, to: window) } ?? startFrame

        let card = UIView(frame: cardFrame)
        card.isUserInteractionEnabled = false
        let radius: CGFloat = isPixel ? 0 : 14
        card.layer.cornerRadius = radius
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0
        card.layer.shadowRadius = 12
        card.layer.shadowOffset = CGSize(width: 0, height: 6)
        card.layer.shadowPath = UIBezierPath(roundedRect: card.bounds, cornerRadius: radius).cgPath

        let dark = window.traitCollection.userInterfaceStyle == .dark
        let body = UIView(frame: card.bounds)
        body.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        body.layer.cornerRadius = radius
        body.layer.cornerCurve = .continuous
        body.clipsToBounds = true
        body.backgroundColor = dark
            ? UIColor(white: 0.23, alpha: 0.96)
            : UIColor.secondarySystemGroupedBackground.withAlphaComponent(0.96)
        if let cell, let snapshot = cell.snapshotView(afterScreenUpdates: false) {
            snapshot.frame = body.bounds
            body.addSubview(snapshot)
        }
        card.addSubview(body)
        window.addSubview(card)

        floatingCard = card
        draggedTab = tab
        dragStartTouchY = touchInWindow.y
        dragStartMidY = slotMidY(for: tab) ?? startFrame.midY
        dragCardCenterX = cardFrame.midX
        dragCardOffsetY = cardFrame.midY - dragStartMidY

        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        UIView.animate(withDuration: 0.18, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
            card.transform = CGAffineTransform(scaleX: 1.02, y: 1.02)
            card.layer.shadowOpacity = dark ? 0.40 : 0.16
        }
    }

    func updateDrag(touchInWindow: CGPoint) {
        guard let tab = draggedTab, !isFinishing, let card = floatingCard else { return }
        let dy = touchInWindow.y - dragStartTouchY
        let centerY = dragStartMidY + dy

        let firstMid = orderedTabs.first.flatMap { slotMidY(for: $0) } ?? centerY
        let lastMid = orderedTabs.last.flatMap { slotMidY(for: $0) } ?? centerY
        let clampedY = min(max(centerY, firstMid - 14), lastMid + 14)
        card.center = CGPoint(x: dragCardCenterX, y: clampedY + dragCardOffsetY)

        var updated = orderedTabs
        var swapped = false
        while let currentIdx = updated.firstIndex(of: tab) {
            let slots = slotMidYs(for: updated)
            if currentIdx > 0, centerY < slots[currentIdx - 1] {
                updated.swapAt(currentIdx, currentIdx - 1)
                swapped = true
            } else if currentIdx < updated.count - 1, centerY > slots[currentIdx + 1] {
                updated.swapAt(currentIdx, currentIdx + 1)
                swapped = true
            } else {
                break
            }
        }
        if swapped {
            orderedTabs = updated
            onCommit?(updated)
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    func endDrag() {
        guard let tab = draggedTab, !isFinishing else { return }
        guard let card = floatingCard else {
            draggedTab = nil
            return
        }
        isFinishing = true
        floatingCard = nil
        let targetY = (slotMidY(for: tab) ?? dragStartMidY) + dragCardOffsetY
        UIView.animate(withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0) {
            card.center = CGPoint(x: self.dragCardCenterX, y: targetY)
            card.transform = .identity
            card.layer.shadowOpacity = 0
        } completion: { _ in
            MainActor.assumeIsolated {
                card.removeFromSuperview()
                if self.draggedTab == tab { self.draggedTab = nil }
                self.isFinishing = false
            }
        }
    }

    func cancelDrag() {
        floatingCard?.removeFromSuperview()
        floatingCard = nil
        draggedTab = nil
        isFinishing = false
    }

    private func slotMidY(for tab: AppTab) -> CGFloat? {
        guard let index = orderedTabs.firstIndex(of: tab) else { return nil }
        let slots = slotMidYs(for: orderedTabs)
        return slots.indices.contains(index) ? slots[index] : nil
    }

    private func slotMidYs(for tabs: [AppTab]) -> [CGFloat] {
        var y = sectionMinY
        return tabs.map { item in
            let pitch = rowPitches[item] ?? 44
            let mid = y + pitch / 2
            y += pitch
            return mid
        }
    }

    private func enclosingCell(from view: UIView) -> UIView? {
        var current: UIView? = view.superview
        while let candidate = current {
            if candidate is UICollectionViewCell || candidate is UITableViewCell {
                return candidate
            }
            current = candidate.superview
        }
        return nil
    }
}

private struct NavigationReorderHandle: View {
    let tab: AppTab
    let controller: NavigationReorderController
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(isPixel ? px.inkDim : Color.secondary.opacity(0.65))
            .frame(width: 32, height: 32)
            .contentShape(Rectangle())
            .overlay {
                NavigationReorderTouchBridge(tab: tab, controller: controller)
            }
    }
}

private struct NavigationReorderTouchBridge: UIViewRepresentable {
    let tab: AppTab
    let controller: NavigationReorderController

    func makeCoordinator() -> Coordinator {
        Coordinator(tab: tab, controller: controller)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let press = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handlePress(_:))
        )
        press.minimumPressDuration = 0.04
        press.allowableMovement = .greatestFiniteMagnitude
        press.cancelsTouchesInView = true
        press.delegate = context.coordinator
        view.addGestureRecognizer(press)
        context.coordinator.view = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.tab = tab
        context.coordinator.controller = controller
        context.coordinator.view = uiView
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var tab: AppTab
        var controller: NavigationReorderController
        weak var view: UIView?

        init(tab: AppTab, controller: NavigationReorderController) {
            self.tab = tab
            self.controller = controller
        }

        @MainActor @objc func handlePress(_ recognizer: UILongPressGestureRecognizer) {
            guard let view, let window = view.window else {
                if recognizer.state != .possible {
                    controller.endDrag()
                }
                return
            }
            let point = recognizer.location(in: window)
            switch recognizer.state {
            case .began:
                controller.beginDrag(tab: tab, from: view, touchInWindow: point)
            case .changed:
                controller.updateDrag(touchInWindow: point)
            case .ended, .cancelled, .failed:
                controller.endDrag()
            default:
                break
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer.view !== gestureRecognizer.view
        }
    }
}
