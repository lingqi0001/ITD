import SwiftUI

struct WatchHomeView: View {
    var showsPreviewData = false

    @EnvironmentObject private var listStore: WatchListStore

    private let accent = Color(red: 242 / 255, green: 131 / 255, blue: 79 / 255)
    private let subtitleColor = Color(red: 161 / 255, green: 161 / 255, blue: 166 / 255)

    var body: some View {
        NavigationStack {
            WatchCardStack(minimumTop: 32) { layout in
                ForEach(WatchHomeSection.allCases) { section in
                    NavigationLink(value: section) {
                        card(for: section, layout: layout)
                    }
                    .buttonStyle(.plain)
                    .watchCardScrollEffect(layout)
                }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationDestination(for: WatchHomeSection.self) { section in
                if section == .lists {
                    WatchMyListsView()
                } else if section == .calendar {
                    WatchCalendarView(showsPreviewData: showsPreviewData)
                } else if section == .countdown {
                    WatchCountdownView(showsPreviewData: showsPreviewData)
                } else if section == .timers {
                    WatchTimerHomeView()
                } else if section == .settings {
                    WatchSettingsView()
                } else {
                    WatchSectionPlaceholder(section: section, accent: accent)
                }
            }
        }
        .tint(accent)
    }

    private func card(for section: WatchHomeSection, layout: WatchCardLayout) -> some View {
        let shape = RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius)

        return HStack(spacing: 10) {
            Image(systemName: section.symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 26)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(section.title)
                    .font(.headline)
                    .foregroundStyle(.white)
                subtitle(for: section)
                    .font(.caption2)
                    .foregroundStyle(subtitleColor)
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
    private func subtitle(for section: WatchHomeSection) -> Text {
        if showsPreviewData { return Text(section.previewSubtitle) }
        if section == .lists {
            let lists = listStore.lists.count
            let reminders = listStore.lists.filter { !$0.isSmartList }
                .reduce(0) { $0 + $1.incompleteCount }
            return Text("\(lists) lists · \(reminders) open")
        }
        if section == .countdown, !listStore.countdowns.isEmpty {
            return Text("\(listStore.countdowns.count) upcoming dates")
        }
        if section == .calendar, !listStore.calendarEntries.isEmpty {
            let today = Calendar.current.startOfDay(for: Date())
            let count = listStore.calendarEntries.filter { Calendar.current.isDate($0.day, inSameDayAs: today) }.count
            if count > 0 { return Text("\(count) events today") }
        }
        return Text(section.subtitle)
    }
}

private struct WatchSectionPlaceholder: View {
    let section: WatchHomeSection
    let accent: Color

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: section.symbol)
                    .font(.title2)
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                Text(section.title)
                    .font(.headline)
                Text("Coming to Apple Watch")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding()
        }
        .background(Color.black.ignoresSafeArea())
    }
}

private enum WatchHomeSection: String, CaseIterable, Identifiable {
    case lists, iCloudLists, calendar, countdown, timers, quadrant, courses, settings

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .lists: "My Lists"
        case .iCloudLists: "List From iCloud"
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
        case .iCloudLists: "Apple Reminders"
        case .calendar: "Upcoming events"
        case .countdown: "Upcoming dates"
        case .timers: "Stopwatch, timer, interval"
        case .quadrant: "Importance and urgency"
        case .courses: "Classes and periods"
        case .settings: "Local Network Sync"
        }
    }

    var previewSubtitle: LocalizedStringKey {
        switch self {
        case .lists: "4 lists · 17 items"
        case .iCloudLists: "3 lists · 8 items"
        case .calendar: "3 events today"
        case .countdown: "2027 · 25 days left"
        case .timers: "Focus · 35 min"
        case .quadrant: "Important and urgent · 3 items"
        case .courses: "In progress · English B204"
        case .settings: "Local Network Sync"
        }
    }

    var symbol: String {
        switch self {
        case .lists, .iCloudLists: AppTab.reminders.symbol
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
    WatchHomeView(showsPreviewData: true)
        .environmentObject(WatchListStore(preview: .designPreview))
        .environmentObject(WatchTimerStore())
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.dark)
}
#endif
