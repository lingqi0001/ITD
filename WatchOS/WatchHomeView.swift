import SwiftUI

struct WatchExternalAccountRoute: Hashable {
    let id: String
    let title: String
}

struct WatchHomeView: View {
    @EnvironmentObject private var listStore: WatchListStore
    @EnvironmentObject private var timerStore: WatchTimerStore

    private let accent = Color(red: 242 / 255, green: 131 / 255, blue: 79 / 255)
    private let subtitleColor = Color(red: 161 / 255, green: 161 / 255, blue: 166 / 255)

    var body: some View {
        NavigationStack {
            WatchCardStack(minimumTop: 32) { layout in
                ForEach(listStore.orderedTabs) { tab in
                    if tab == .reminders {
                        NavigationLink(value: WatchHomeSection.lists) {
                            card(title: Text(WatchHomeSection.lists.title),
                                 subtitle: nil,
                                 symbol: WatchHomeSection.lists.symbol,
                                 layout: layout)
                        }
                        .buttonStyle(.plain)
                        .watchCardScrollEffect(layout)

                        ForEach(listStore.externalAccountGroups) { group in
                            NavigationLink(value: WatchExternalAccountRoute(id: group.id, title: group.title)) {
                                card(title: Text("List From \(group.title)"),
                                     subtitle: nil,
                                     symbol: AppTab.reminders.symbol,
                                     layout: layout)
                            }
                            .buttonStyle(.plain)
                            .watchCardScrollEffect(layout)
                        }
                    } else if tab == .timer {
                        NavigationLink(value: WatchHomeSection.timers) {
                            if hasActiveTimer {
                                TimelineView(.periodic(from: .now, by: 1)) { _ in
                                    card(title: Text(WatchHomeSection.timers.title),
                                         subtitle: timerSubtitle,
                                         symbol: WatchHomeSection.timers.symbol,
                                         layout: layout)
                                }
                            } else {
                                card(title: Text(WatchHomeSection.timers.title),
                                     subtitle: nil,
                                     symbol: WatchHomeSection.timers.symbol,
                                     layout: layout)
                            }
                        }
                        .buttonStyle(.plain)
                        .watchCardScrollEffect(layout)
                    } else if let section = WatchHomeSection.from(tab) {
                        NavigationLink(value: section) {
                            card(title: Text(section.title),
                                 subtitle: subtitle(for: section),
                                 symbol: section.symbol,
                                 layout: layout)
                        }
                        .buttonStyle(.plain)
                        .watchCardScrollEffect(layout)
                    }
                }

                NavigationLink(value: WatchHomeSection.settings) {
                    card(title: Text(WatchHomeSection.settings.title),
                         subtitle: subtitle(for: .settings),
                         symbol: WatchHomeSection.settings.symbol,
                         layout: layout)
                }
                .buttonStyle(.plain)
                .watchCardScrollEffect(layout)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationDestination(for: WatchExternalAccountRoute.self) { route in
                WatchExternalListsView(accountID: route.id, title: route.title)
            }
            .navigationDestination(for: WatchHomeSection.self) { section in
                if section == .lists {
                    WatchMyListsView()
                } else if section == .calendar {
                    WatchCalendarView()
                } else if section == .countdown {
                    WatchCountdownView()
                } else if section == .timers {
                    WatchTimerHomeView()
                } else if section == .quadrant {
                    WatchQuadrantView()
                } else if section == .courses {
                    WatchCourseView()
                } else if section == .settings {
                    WatchSettingsView()
                }
            }
        }
        .tint(accent)
    }

    private func card(title: Text, subtitle: Text?, symbol: String, layout: WatchCardLayout) -> some View {
        let shape = RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius)

        return HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 26)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                title
                    .font(.headline)
                    .foregroundStyle(.white)
                if let subtitle {
                    subtitle
                        .font(.caption2)
                        .foregroundStyle(subtitleColor)
                }
            }
            .lineLimit(layout.largeText ? nil : 1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .watchCardSize(layout)
        .background(WatchCardLayout.surface, in: shape)
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }

    private var hasActiveTimer: Bool {
        timerStore.countdownPhase == .running || timerStore.countdownPhase == .paused
            || timerStore.intervalStatus == .running || timerStore.intervalStatus == .paused
            || timerStore.stopwatchRunning
    }

    private var timerSubtitle: Text? {
        if timerStore.countdownPhase == .running || timerStore.countdownPhase == .paused {
            return Text(TimerFormat.clock(timerStore.currentCountdownSeconds)).monospacedDigit()
        }
        if timerStore.intervalStatus == .running || timerStore.intervalStatus == .paused {
            return Text(TimerFormat.clock(timerStore.intervalRemainingSeconds)).monospacedDigit()
        }
        if timerStore.stopwatchRunning {
            return Text(TimerFormat.stopwatchMain(timerStore.stopwatchElapsedMs)).monospacedDigit()
        }
        return nil
    }

    private func subtitle(for section: WatchHomeSection) -> Text? {
        if section == .lists || section == .quadrant || section == .timers || section == .settings {
            return nil
        }
        if section == .countdown, !listStore.countdowns.isEmpty {
            return Text("\(listStore.countdowns.count) upcoming dates")
        }
        if section == .calendar, !listStore.calendarEntries.isEmpty {
            let today = Calendar.current.startOfDay(for: Date())
            let count = listStore.calendarEntries.filter { Calendar.current.isDate($0.day, inSameDayAs: today) }.count
            if count > 0 { return Text("\(count) events today") }
        }
        if section == .courses {
            let now = Date()
            let todayCourses = listStore.courses(on: now, now: now)
            if let current = todayCourses.first(where: { $0.startAt <= now && now < $0.endAt }) {
                let detail = [current.name, current.room]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                return Text("In class · \(detail)")
            }
            if let next = todayCourses.first(where: { $0.startAt > now }) {
                let detail = [next.name, next.room]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                return Text("Next · \(detail)")
            }
        }
        return Text(section.subtitle)
    }
}

private enum WatchHomeSection: String, CaseIterable, Identifiable {
    case lists, calendar, countdown, timers, quadrant, courses, settings

    static func from(_ tab: AppTab) -> WatchHomeSection? {
        switch tab {
        case .reminders: .lists
        case .calendar: .calendar
        case .countdown: .countdown
        case .timer: .timers
        case .quadrant: .quadrant
        case .courses: .courses
        }
    }

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .lists: "My Lists"
        case .calendar: "Calendar"
        case .countdown: "Countdown"
        case .timers: "Timers"
        case .quadrant: "Quadrant"
        case .courses: "Course Schedule"
        case .settings: "Settings"
        }
    }

    var subtitle: LocalizedStringKey {
        switch self {
        case .lists: "Reminders and lists"
        case .calendar: "Upcoming events"
        case .countdown: "Upcoming dates"
        case .timers: "Stopwatch, timer, interval"
        case .quadrant: "Importance and urgency"
        case .courses: "Classes and periods"
        case .settings: "Local Network Sync"
        }
    }

    var symbol: String {
        switch self {
        case .lists: AppTab.reminders.symbol
        case .calendar: AppTab.calendar.symbol
        case .countdown: AppTab.countdown.symbol
        case .timers: AppTab.timer.symbol
        case .quadrant: AppTab.quadrant.symbol
        case .courses: AppTab.courses.symbol
        case .settings: "gearshape"
        }
    }
}

#if DEBUG
#Preview("46 mm design") {
    WatchHomeView()
        .environmentObject(WatchListStore(preview: .init(version: 0, lists: [])))
        .environmentObject(WatchTimerStore())
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.dark)
}
#endif
