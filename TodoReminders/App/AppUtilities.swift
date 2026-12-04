import SwiftUI

enum AppUtility: String, Identifiable {
    case settings, sync, shared, timerSkin
    var id: String { rawValue }
}

private struct OpenAppUtilityKey: EnvironmentKey {
    static let defaultValue: (AppUtility) -> Void = { _ in }
}

private struct AppUtilityDestinationKey: EnvironmentKey {
    static let defaultValue: Binding<AppUtility?> = .constant(nil)
}

extension EnvironmentValues {
    var appUtilityDestination: Binding<AppUtility?> {
        get { self[AppUtilityDestinationKey.self] }
        set { self[AppUtilityDestinationKey.self] = newValue }
    }
    var openAppUtility: (AppUtility) -> Void {
        get { self[OpenAppUtilityKey.self] }
        set { self[OpenAppUtilityKey.self] = newValue }
    }
}

private struct AppUtilityNavigation: ViewModifier {
    @Environment(\.appUtilityDestination) private var destination

    func body(content: Content) -> some View {
        content.navigationDestination(item: destination) { item in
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
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL
    @AppStorage("app.appearance") private var appearance = "system"
    @AppStorage("app.language") private var appLanguage = "system"
    @AppStorage("navigation.reminders") private var showReminders = true
    @AppStorage("navigation.calendar") private var showCalendar = true
    @AppStorage("navigation.countdown") private var showCountdown = true
    @AppStorage("navigation.quadrant") private var showQuadrant = true
    @AppStorage("navigation.timer") private var showTimer = true
    @AppStorage("navigation.courses") private var showCourses = true
    @AppStorage("startup.tab") private var startupTab = "reminders"
    @AppStorage("startup.calendarMode") private var startupCalendarMode = "month"
    @AppStorage("startup.timerMode") private var startupTimerMode = "countdown"
    @AppStorage("home.sidebarMode") private var sidebarMode = false
    @AppStorage("home.sidebarRoute") private var sidebarRoute = "smart:today"
    var body: some View {
            Form {
                Section("Account") {
                    NavigationLink("Sign In and Sync") { AppSyncSheet() }
                }
                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    SkinSettingsRow()
                }
                Section {
                    Picker("Language", selection: $appLanguage) {
                        Text("System").tag("system")
                        Text("English").tag("en")
                        Text("Simplified Chinese").tag("zh")
                    }
                    .onChange(of: appLanguage) { _, value in AppLanguage.apply(value) }
                } header: {
                    Text("Language")
                } footer: {
                    Text("Some text switches language after the app restarts.")
                }
                Section {
                    Toggle("Reminders", isOn: navigationToggle($showReminders))
                    Toggle("Calendar", isOn: navigationToggle($showCalendar))
                    Toggle("Countdown", isOn: navigationToggle($showCountdown))
                    Toggle("Timer", isOn: navigationToggle($showTimer))
                    Toggle("Quadrant", isOn: navigationToggle($showQuadrant))
                    Toggle("Courses", isOn: navigationToggle($showCourses))
                } header: {
                    Text("Navigation")
                } footer: {
                    Text("Choose up to six items. At least one item must remain visible.")
                }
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
                }
                Section("Startup") {
                    Picker("Startup Page", selection: $startupTab) {
                        if showReminders { Text("Reminders").tag("reminders") }
                        if showCalendar { Text("Calendar").tag("calendar") }
                        if showCountdown { Text("Countdown").tag("countdown") }
                        if showTimer { Text("Timer").tag("timer") }
                        if showQuadrant { Text("Quadrant").tag("quadrant") }
                        if showCourses { Text("Courses").tag("courses") }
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
                }
                Section {
                    NavigationLink("Add Widget Log") { DiagLogView() }
                } header: {
                    Text("Diagnostics")
                } footer: {
                    Text("Records what the app does while the add-widget sheet opens, even if the app freezes or quits.")
                }
                Section("Application") {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                    LabeledContent("Build", value: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—")
                }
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
                }
                Section("Legal") {
                    NavigationLink("Open Source Licenses") { OpenSourceLicensesView() }
                }
            }
            .navigationTitle("Settings")
            .menusPixelPage(title: "Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .onAppear { validateSidebarRoute() }
            .onChange(of: store.lists.map(\.id)) { _, _ in validateSidebarRoute() }
    }

    private func navigationToggle(_ value: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue }, set: { enabled in
            let count = [showReminders, showCalendar, showCountdown, showTimer, showQuadrant, showCourses]
                .filter { $0 }.count
            if enabled || count > 1 { value.wrappedValue = enabled }
        })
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
