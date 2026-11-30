import SwiftUI
import UIKit

// Android-style app chrome: a floating glass navigation bar at the bottom-left and the round "+"
// button at the bottom-right, living side by side (Android MainActivity TodoNavigationBar +
// ReminderAddButton). The system TabView bar is not used: on iOS 26 it floats over every
// `.bottomBar` toolbar, which made the old bottom "+" buttons impossible to tap.

enum AppTab: String, CaseIterable, Identifiable {
    case reminders, calendar, countdown, timer, quadrant

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .reminders: "Reminders"
        case .calendar: "Calendar"
        case .countdown: "Countdown"
        case .timer: "Timer"
        case .quadrant: "Quadrant"
        }
    }

    var symbol: String {
        switch self {
        case .reminders: "checklist"
        case .calendar: "calendar"
        case .countdown: "clock"
        case .timer: "stopwatch"
        case .quadrant: "square.grid.2x2"
        }
    }
}

/// Shared state of the floating chrome. Every tab root reports how deep its NavigationStack is and
/// registers what the "+" does; pushed screens (a list, a smart list) can stack their own action on top.
@MainActor
final class AppChrome: ObservableObject {
    struct AddAction {
        let id: String
        /// Only shown while the tab sits on its root page (Android: top-level routes only).
        let rootOnly: Bool
        let tint: Color?
        let iconTint: Color
        let label: LocalizedStringKey
        let perform: () -> Void
    }

    @Published var tab: AppTab = .reminders
    @Published private(set) var depth: [AppTab: Int] = [:]
    @Published private(set) var actions: [AppTab: [AddAction]] = [:]
    @Published private(set) var suppressed: [AppTab: Set<String>] = [:]
    /// Bumped when the current tab is tapped again: roots pop back to their first page.
    @Published private(set) var popToRoot: [AppTab: Int] = [:]
    /// Tint of the selected tab item (the Timer tab follows the timer palette, Android TimerNavTint).
    @Published var navTint: [AppTab: Color] = [:]
    /// The calendar tab's view mode (CalendarRootView.DisplayMode raw value), switched from the compact bar.
    @Published var calendarMode: String = "month"

    func setDepth(_ value: Int, for tab: AppTab) {
        if depth[tab] != value { depth[tab] = value }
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

    func select(_ newTab: AppTab) {
        if newTab == tab {
            popToRoot[newTab, default: 0] += 1
        } else {
            tab = newTab
        }
    }

    func isAtRoot(_ tab: AppTab) -> Bool { (depth[tab] ?? 0) == 0 }

    func isSuppressed(_ tab: AppTab) -> Bool { !(suppressed[tab] ?? []).isEmpty }

    var showsNavBar: Bool { isAtRoot(tab) && !isSuppressed(tab) }

    func addAction(for tab: AppTab) -> AddAction? {
        guard !isSuppressed(tab) else { return nil }
        let atRoot = isAtRoot(tab)
        return actions[tab]?.last { !$0.rootOnly || atRoot }
    }

    var currentAdd: AddAction? { addAction(for: tab) }

    /// Space a tab's content keeps clear at the bottom for the floating bar / "+" button.
    func bottomReserve(for tab: AppTab) -> CGFloat {
        let barShown = isAtRoot(tab) && !isSuppressed(tab)
        return (barShown || addAction(for: tab) != nil) ? AppChromeMetrics.reserve : 0
    }
}

enum AppChromeMetrics {
    static let barHeight: CGFloat = 52
    static let addSize: CGFloat = 46
    static let sideMargin: CGFloat = 20
    /// Android keeps a 78 dp slot for the "+" so the bar never slides when a page has no add button.
    static let addReserve: CGFloat = 78
    static let maxBarWidth: CGFloat = 290
    static let reserve: CGFloat = 64
    static let appear = Animation.spring(response: 0.42, dampingFraction: 0.78)
}

// MARK: - Registration helpers

private struct ChromeAddModifier: ViewModifier {
    @EnvironmentObject private var chrome: AppChrome
    let tab: AppTab
    let id: String
    let enabled: Bool
    let rootOnly: Bool
    let tint: Color?
    let iconTint: Color
    let label: LocalizedStringKey
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { sync() }
            .onDisappear { chrome.unregister(id: id, for: tab) }
            .onChange(of: enabled) { _, _ in sync() }
            .onChange(of: tint) { _, _ in sync() }
            .onChange(of: iconTint) { _, _ in sync() }
    }

    private func sync() {
        if enabled {
            chrome.register(.init(id: id, rootOnly: rootOnly, tint: tint, iconTint: iconTint, label: label, perform: action), for: tab)
        } else {
            chrome.unregister(id: id, for: tab)
        }
    }
}

private struct ChromeDepthModifier: ViewModifier {
    @EnvironmentObject private var chrome: AppChrome
    let tab: AppTab
    let depth: Int

    func body(content: Content) -> some View {
        content
            .onAppear { chrome.setDepth(depth, for: tab) }
            .onChange(of: depth) { _, value in
                withAnimation(AppChromeMetrics.appear) { chrome.setDepth(value, for: tab) }
            }
    }
}

private struct ChromeSuppressModifier: ViewModifier {
    @EnvironmentObject private var chrome: AppChrome
    let tab: AppTab
    let reason: String
    let active: Bool

    func body(content: Content) -> some View {
        content
            .onAppear { chrome.setSuppressed(reason, active, for: tab) }
            .onDisappear { chrome.setSuppressed(reason, false, for: tab) }
            .onChange(of: active) { _, value in
                withAnimation(AppChromeMetrics.appear) { chrome.setSuppressed(reason, value, for: tab) }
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
        iconTint: Color = .white,
        label: LocalizedStringKey = "New Reminder",
        perform action: @escaping () -> Void
    ) -> some View {
        modifier(ChromeAddModifier(tab: tab, id: id, enabled: enabled, rootOnly: rootOnly, tint: tint,
                                   iconTint: iconTint, label: label, action: action))
    }

    /// Reports the navigation depth of a tab's stack: the bar only shows on the first page.
    func chromeDepth(_ tab: AppTab, _ depth: Int) -> some View {
        modifier(ChromeDepthModifier(tab: tab, depth: depth))
    }

    /// Hides both the bar and the "+" while `active` (search, selection, full screen…).
    func chromeSuppressed(_ tab: AppTab, _ reason: String, _ active: Bool) -> some View {
        modifier(ChromeSuppressModifier(tab: tab, reason: reason, active: active))
    }

    /// Runs `action` when the user taps the already-selected tab.
    func onChromePopToRoot(_ tab: AppTab, perform action: @escaping () -> Void) -> some View {
        modifier(ChromePopModifier(tab: tab, action: action))
    }
}

private struct ChromePopModifier: ViewModifier {
    @EnvironmentObject private var chrome: AppChrome
    let tab: AppTab
    let action: () -> Void

    func body(content: Content) -> some View {
        content.onChange(of: chrome.popToRoot[tab] ?? 0) { _, _ in
            withAnimation(.snappy) { action() }
        }
    }
}

// MARK: - Floating bar + "+"

struct FloatingAppChrome: View {
    @EnvironmentObject private var chrome: AppChrome
    let tabs: [AppTab]

    var body: some View {
        GeometryReader { geo in
            let safeBottom = geo.safeAreaInsets.bottom
            // Sit just above the home indicator; devices without one get a fixed margin.
            let bottomPad = safeBottom > 0 ? max(safeBottom - 12, 8) : 16
            let width = geo.size.width
            let barWidth = min(AppChromeMetrics.maxBarWidth,
                               max(180, width - AppChromeMetrics.sideMargin - AppChromeMetrics.addReserve))
            let centered = (width - barWidth) / 2
            let maxRight = width - AppChromeMetrics.addReserve - barWidth
            let barX = max(AppChromeMetrics.sideMargin, min(centered, maxRight))
            let add = chrome.currentAdd

            ZStack(alignment: .bottomLeading) {
                Color.clear.allowsHitTesting(false)
                if chrome.showsNavBar && chrome.tab == .calendar {
                    // Android calendar: the bar collapses into a round Reminders button and the
                    // Year / Month / Week / Day switcher grows beside it.
                    CalendarCompactBar(maxWidth: barWidth - AppChromeMetrics.barHeight - 10)
                        .offset(x: AppChromeMetrics.sideMargin)
                        .transition(.scale(scale: 0.72, anchor: .bottomLeading).combined(with: .opacity))
                } else if chrome.showsNavBar {
                    FloatingTabBar(tabs: tabs)
                        .frame(width: barWidth, height: AppChromeMetrics.barHeight)
                        .offset(x: barX)
                        .transition(.scale(scale: 0.9, anchor: .bottom).combined(with: .opacity))
                }
                if let add {
                    FloatingAddButton(action: add, accent: chrome.navTint[.reminders] ?? .accentColor)
                        .frame(width: AppChromeMetrics.addSize, height: AppChromeMetrics.addSize)
                        .offset(x: width - AppChromeMetrics.sideMargin - AppChromeMetrics.addSize,
                                y: -(AppChromeMetrics.barHeight - AppChromeMetrics.addSize) / 2)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                        .id(add.id)
                }
            }
            .padding(.bottom, bottomPad)
            .frame(width: width, height: geo.size.height, alignment: .bottomLeading)
            .animation(AppChromeMetrics.appear, value: chrome.showsNavBar)
            .animation(.spring(response: 0.45, dampingFraction: 0.85), value: chrome.tab == .calendar)
            .animation(AppChromeMetrics.appear, value: add?.id)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .ignoresSafeArea(.keyboard)
    }
}

/// Glass capsule with one item per tab; the selected item sits on a tinted platter that slides
/// between items (Android GlasmioTabBar).
private struct FloatingTabBar: View {
    @EnvironmentObject private var chrome: AppChrome
    @Namespace private var platter
    let tabs: [AppTab]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
                let selected = chrome.tab == tab
                let tint = chrome.navTint[tab] ?? Color.accentColor
                Button {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) { chrome.select(tab) }
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 17, weight: .semibold))
                            .symbolVariant(selected ? .fill : .none)
                        Text(tab.title)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(selected ? tint : Color.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background {
                        if selected {
                            Capsule(style: .continuous)
                                .fill(tint.opacity(0.14))
                                .padding(4)
                                .matchedGeometryEffect(id: "platter", in: platter)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(tab.title))
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(.horizontal, 2)
        .reminderGlass(cornerRadius: AppChromeMetrics.barHeight / 2)
        .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
    }
}

/// Round 52 pt button standing for the collapsed bar, then the Y / M / W / D capsule (Android compactItem + TodoTabBar).
private struct CalendarCompactBar: View {
    @EnvironmentObject private var chrome: AppChrome
    @Namespace private var platter
    let maxWidth: CGFloat

    private struct Mode: Identifiable {
        let id: String
        let label: String
    }

    private static let modes: [Mode] = [
        Mode(id: "year", label: String(localized: "calendar.mode.year.short", defaultValue: "Y")),
        Mode(id: "month", label: String(localized: "calendar.mode.month.short", defaultValue: "M")),
        Mode(id: "week", label: String(localized: "calendar.mode.week.short", defaultValue: "W")),
        Mode(id: "day", label: String(localized: "calendar.mode.day.short", defaultValue: "D")),
    ]

    var body: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { chrome.select(.reminders) }
            } label: {
                Image(systemName: AppTab.reminders.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .frame(width: AppChromeMetrics.barHeight, height: AppChromeMetrics.barHeight)
                    .contentShape(Circle())
            }
            .buttonStyle(ChromePressStyle())
            .reminderGlass(cornerRadius: AppChromeMetrics.barHeight / 2)
            .accessibilityLabel(Text(AppTab.reminders.title))

            HStack(spacing: 0) {
                ForEach(Self.modes) { mode in
                    let selected = chrome.calendarMode == mode.id
                    Button {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) { chrome.calendarMode = mode.id }
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        Text(mode.label)
                            .font(.system(size: 15, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Color(argb: 0xFFFF3B30) : Color.primary)
                            .frame(width: 52, height: AppChromeMetrics.barHeight)
                            .background {
                                if selected {
                                    Capsule(style: .continuous)
                                        .fill(Color(argb: 0xFFFF3B30).opacity(0.14))
                                        .padding(5)
                                        .matchedGeometryEffect(id: "mode", in: platter)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.horizontal, 2)
            .fixedSize()
            .reminderGlass(cornerRadius: AppChromeMetrics.barHeight / 2)
        }
        .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
    }
}

/// The 46 pt round "+" (Android ReminderAddButton): prominent glass in the page's colour.
private struct FloatingAddButton: View {
    let action: AppChrome.AddAction
    let accent: Color

    var body: some View {
        let fill = action.tint ?? accent
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action.perform()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(action.iconTint)
                .frame(width: AppChromeMetrics.addSize, height: AppChromeMetrics.addSize)
                .background(Circle().fill(fill))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.7))
                .contentShape(Circle())
                .shadow(color: fill.opacity(0.35), radius: 10, y: 4)
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: fill)
        }
        .buttonStyle(ChromePressStyle())
        .accessibilityLabel(Text(action.label))
    }
}

struct ChromePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
