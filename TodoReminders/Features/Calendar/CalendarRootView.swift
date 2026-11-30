import SwiftUI

/// Calendar tab (port of Android TodoCalendarScreen): a scrolling month grid like Apple
/// Calendar, a day timeline pushed for a tapped date, an upcoming list mode and search.
struct CalendarRootView: View {
    /// Mirrors Android's calendar mode picker.  The former port exposed only the
    /// month and agenda modes even though the Android tab also supports week and
    /// year navigation.
    enum DisplayMode: String, CaseIterable {
        case month, week, year, list

        var title: LocalizedStringKey {
            switch self {
            case .month: "Month"
            case .week: "Week"
            case .year: "Year"
            case .list: "List"
            }
        }

        var symbol: String {
            switch self {
            case .month: "calendar"
            case .week: "rectangle.split.3x1"
            case .year: "calendar.badge.clock"
            case .list: "list.bullet"
            }
        }
    }

    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore

    @State private var path: [CalendarRoute] = []
    @SceneStorage("calendar.pathData") private var pathData = Data()
    @SceneStorage("calendar.selectedDate") private var selectedDateStorage = Date().timeIntervalSince1970
    @State private var sheet: CalendarSheet?
    @SceneStorage("calendarDisplayMode") private var modeRaw = DisplayMode.month.rawValue
    /// Month offset (relative to the current month) at the top of the scroll view.
    @State private var visibleMonth: Int? = 0
    @State private var scrollRequest = 0

    private var selectedDate: Date {
        get { Date(timeIntervalSince1970: selectedDateStorage) }
        nonmutating set { selectedDateStorage = newValue.timeIntervalSince1970 }
    }

    private var pathBinding: Binding<[CalendarRoute]> {
        Binding(get: {
            if path.isEmpty, let restored = try? JSONDecoder().decode([CalendarRoute].self, from: pathData) {
                return restored
            }
            return path
        }, set: {
            path = $0
            pathData = (try? JSONEncoder().encode($0)) ?? Data()
        })
    }

    private var mode: DisplayMode { DisplayMode(rawValue: modeRaw) ?? .month }

    var body: some View {
        NavigationStack(path: pathBinding) {
            Group {
                switch mode {
                case .month:
                    CalendarMonthsScroll(
                        selectedDate: selectedDate,
                        visibleMonth: $visibleMonth,
                        scrollRequest: scrollRequest
                    ) { day in
                        selectedDate = day
                        navigate(.day(day))
                    }
                case .week:
                    CalendarWeekOverview(selectedDate: selectedDate) { day in
                        selectedDate = day
                        navigate(.day(day))
                    }
                case .year:
                    CalendarYearOverview(selectedDate: selectedDate) { day in
                        selectedDate = day
                        visibleMonth = monthOffset(for: day)
                        withAnimation { modeRaw = DisplayMode.month.rawValue }
                    }
                case .list:
                    CalendarAgendaList(startDate: selectedDate, sheet: $sheet)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .navigationDestination(for: CalendarRoute.self) { route in
                switch route {
                case .day(let day):
                    CalendarDayView(day: day)
                case .event(let id, let start):
                    CalendarEventDetailView(eventId: id, occurrenceStart: start)
                case .countdown(let id):
                    CountdownItemDetailView(route: .own(id))
                case .search:
                    CalendarSearchView()
                }
            }
        }
        .tint(CalendarColors.todayRed)
        .calendarSheets($sheet)
        .task { await calendarStore.refreshStaleSubscriptions() }
    }

    private func navigate(_ route: CalendarRoute) {
        pathBinding.wrappedValue.append(route)
    }

    private func movePeriod(by delta: Int) {
        withAnimation(.snappy) {
            switch mode {
            case .week:
                selectedDate = CalendarDateMath.addDays(delta * 7, to: selectedDate)
            case .year:
                selectedDate = CalendarDateMath.addMonths(delta * 12, to: selectedDate)
            case .month:
                break
            case .list:
                break
            }
        }
    }

    private var title: String {
        switch mode {
        case .month:
            let month = CalendarDateMath.addMonths(visibleMonth ?? 0, to: CalendarDateMath.startOfMonth(Date()))
            return month.formatted(.dateTime.year())
        case .week:
            let days = CalendarDateMath.week(containing: selectedDate)
            let start = days.first ?? selectedDate
            let end = days.last ?? selectedDate
            if Calendar.current.component(.year, from: start) == Calendar.current.component(.year, from: end) {
                return "\(start.formatted(.dateTime.month(.abbreviated).day())) – \(end.formatted(.dateTime.month(.abbreviated).day()))"
            }
            return "\(start.formatted(.dateTime.month(.abbreviated).day().year())) – \(end.formatted(.dateTime.month(.abbreviated).day().year()))"
        case .year:
            return selectedDate.formatted(.dateTime.year())
        case .list:
            return String(localized: "Upcoming")
        }
    }

    private func monthOffset(for date: Date) -> Int {
        let now = CalendarDateMath.startOfMonth(Date())
        let target = CalendarDateMath.startOfMonth(date)
        return Calendar.current.dateComponents([.month], from: now, to: target).month ?? 0
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            if mode == .week || mode == .year {
                Button { movePeriod(by: -1) } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel(Text("Previous"))
                Button { movePeriod(by: 1) } label: {
                    Image(systemName: "chevron.right")
                }
                .accessibilityLabel(Text("Next"))
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                Button {
                    sheet = .importBirthdays
                } label: {
                    Label("Import Birthdays", systemImage: "birthday.cake")
                }
                Divider()
                AppUtilityMenuItems()
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("Options")
            Menu {
                Picker("View", selection: $modeRaw) {
                    ForEach(DisplayMode.allCases, id: \.rawValue) { displayMode in
                        Label(displayMode.title, systemImage: displayMode.symbol).tag(displayMode.rawValue)
                    }
                }
            } label: {
                Image(systemName: mode.symbol)
            }
            .accessibilityLabel(Text("Calendar View"))

            Button {
                navigate(.search)
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .accessibilityLabel(Text("Search"))

            Menu {
                Button {
                    sheet = .newEvent(start: nil)
                } label: {
                    Label("New Event", systemImage: "calendar.badge.plus")
                }
                Button {
                    sheet = .newReminder
                } label: {
                    Label("New Reminder", systemImage: "checklist")
                }
            } label: {
                Image(systemName: "plus")
            } primaryAction: {
                sheet = .newEvent(start: nil)
            }
            .accessibilityLabel(Text("Add"))
        }
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Today") {
                selectedDate = Calendar.current.startOfDay(for: Date())
                withAnimation { visibleMonth = 0 }
                scrollRequest += 1
            }
            Spacer()
            Button("Calendars") { sheet = .calendars }
            Spacer()
            Color.clear.frame(width: 44, height: 1)
        }
    }
}

// MARK: - Week and year navigation

/// A native, compact weekly overview. Tapping a day keeps the same destination
/// used by the month grid, so events, reminders and editing all remain in one
/// place instead of introducing a second timeline implementation.
private struct CalendarWeekOverview: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore

    let selectedDate: Date
    let onSelect: (Date) -> Void

    private var weekDays: [Date] {
        let cal = Calendar.current
        let start = cal.dateInterval(of: .weekOfYear, for: selectedDate)?.start
            ?? cal.startOfDay(for: selectedDate)
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(selectedDate.formatted(.dateTime.month(.wide).year()))
                    .font(.title2.weight(.bold))
                    .padding(.horizontal, 20)
                    .padding(.top, 12)

                ForEach(weekDays, id: \.self) { day in
                    let items = itemCount(on: day)
                    Button { onSelect(day) } label: {
                        HStack(spacing: 14) {
                            VStack(spacing: 2) {
                                Text(day.formatted(.dateTime.weekday(.short)))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(day.formatted(.dateTime.day()))
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(Calendar.current.isDateInToday(day) ? .white : .primary)
                                    .frame(width: 38, height: 38)
                                    .background {
                                        Circle().fill(Calendar.current.isDateInToday(day) ? CalendarColors.todayRed : Color.clear)
                                    }
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(items == 0 ? String(localized: "No Events") : String(localized: "\(items) items"))
                                    .font(.headline)
                                Text(day.formatted(date: .complete, time: .omitted))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .reminderGlass(cornerRadius: 16)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func itemCount(on day: Date) -> Int {
        let cal = Calendar.current
        let start = cal.startOfDay(for: day)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? start
        let events = calendarStore.occurrences(on: start).count
        let reminders = reminderStore.calendarReminders(from: start, to: end, includeCompleted: false).count
        let countdowns = countdownStore.visibleItems.filter { CountdownStore.occurrence(on: start, of: $0) != nil }.count
        return events + reminders + countdowns
    }
}

/// Twelve compact month grids. This supplies the Android year-level navigation
/// while keeping the platform's normal tap-to-open-day interaction.
private struct CalendarYearOverview: View {
    let selectedDate: Date
    let onSelect: (Date) -> Void

    private var months: [Date] {
        let cal = Calendar.current
        let year = cal.component(.year, from: selectedDate)
        return (1...12).compactMap { month in
            cal.date(from: DateComponents(year: year, month: month, day: 1))
        }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(months, id: \.self) { month in
                    CalendarMiniMonth(monthStart: month, selectedDate: selectedDate, onSelect: onSelect)
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
    }
}

private struct CalendarMiniMonth: View {
    let monthStart: Date
    let selectedDate: Date
    let onSelect: (Date) -> Void

    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 1), count: 7) }

    var body: some View {
        VStack(spacing: 6) {
            Text(monthStart.formatted(.dateTime.month(.wide)))
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(Array(CalendarDateMath.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol.prefix(1))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                ForEach(Array(CalendarDateMath.monthSlots(monthStart).enumerated()), id: \.offset) { _, day in
                    if let day {
                        Button { onSelect(day) } label: {
                            Text(day.formatted(.dateTime.day()))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Calendar.current.isDateInToday(day) ? .white : .primary)
                                .frame(maxWidth: .infinity, minHeight: 20)
                                .background {
                                    Circle().fill(Calendar.current.isDateInToday(day) ? CalendarColors.todayRed : (Calendar.current.isDate(day, inSameDayAs: selectedDate) ? Color.primary.opacity(0.16) : .clear))
                                }
                        }
                        .buttonStyle(.plain)
                    } else {
                        Color.clear.frame(height: 20)
                    }
                }
            }
        }
        .padding(10)
        .reminderGlass(cornerRadius: 16)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(monthStart.formatted(.dateTime.month(.wide).year()))
    }
}

// MARK: - Month scroll

/// Vertically scrolling months with a pinned weekday header (Apple Calendar month view).
struct CalendarMonthsScroll: View {
    let selectedDate: Date
    @Binding var visibleMonth: Int?
    let scrollRequest: Int
    let onSelect: (Date) -> Void

    /// Months before / after the current month that can be scrolled to.
    private let range = -120...240

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(range, id: \.self) { offset in
                        CalendarMonthGrid(
                            monthStart: CalendarDateMath.addMonths(offset, to: CalendarDateMath.startOfMonth(Date())),
                            selectedDate: selectedDate,
                            onSelect: onSelect
                        )
                        .id(offset)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollPosition(id: $visibleMonth, anchor: .top)
            .safeAreaInset(edge: .top, spacing: 0) {
                CalendarWeekdayHeader()
                    .padding(.vertical, 6)
                    .reminderGlass(cornerRadius: 0)
                    .overlay(alignment: .bottom) { Divider() }
            }
            .onAppear { proxy.scrollTo(visibleMonth ?? 0, anchor: .top) }
            .onChange(of: scrollRequest) {
                withAnimation { proxy.scrollTo(0, anchor: .top) }
            }
        }
    }
}

/// "S M T W T F S" row ordered from the locale's first weekday.
struct CalendarWeekdayHeader: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(CalendarDateMath.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 4)
    }
}

/// One month: title above the first day's column, then week rows with hairlines.
struct CalendarMonthGrid: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore

    let monthStart: Date
    let selectedDate: Date
    let onSelect: (Date) -> Void

    var body: some View {
        let slots = CalendarDateMath.monthSlots(monthStart)
        let markers = dayMarkers()
        let firstOffset = slots.firstIndex { $0 != nil } ?? 0
        let isCurrentMonth = Calendar.current.isDate(monthStart, equalTo: Date(), toGranularity: .month)

        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { column in
                    Color.clear
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .overlay {
                            if column == firstOffset {
                                Text(monthStart.formatted(.dateTime.month(.abbreviated)))
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(isCurrentMonth ? CalendarColors.todayRed : Color.primary)
                                    .fixedSize()
                            }
                        }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(monthStart.formatted(.dateTime.month(.wide).year())))
            .accessibilityAddTraits(.isHeader)

            ForEach(0..<(slots.count / 7), id: \.self) { row in
                VStack(spacing: 0) {
                    Divider()
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { column in
                            let slot = slots[row * 7 + column]
                            if let day = slot {
                                CalendarDayCell(
                                    day: day,
                                    isSelected: Calendar.current.isDate(day, inSameDayAs: selectedDate),
                                    colors: markers[day] ?? []
                                )
                                .contentShape(Rectangle())
                                .onTapGesture { onSelect(day) }
                            } else {
                                Color.clear.frame(maxWidth: .infinity, minHeight: 58)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 12)
    }

    /// Calendar colors per day (events) plus list colors of incomplete dated reminders.
    private func dayMarkers() -> [Date: [Color]] {
        let end = CalendarDateMath.addMonths(1, to: monthStart)
        var result = calendarStore.dayColors(from: monthStart, to: end)
        for ref in reminderStore.calendarReminders(from: monthStart, to: end, includeCompleted: false) {
            guard let due = ref.reminder.dueAt else { continue }
            let day = Calendar.current.startOfDay(for: due)
            result[day, default: []].append(reminderStore.calendarColor(for: ref))
        }
        for (day, items) in countdownStore.countdownsByDay(from: monthStart, to: end) {
            result[day, default: []].append(contentsOf: items.map(\.badgeColor))
        }
        return result
    }
}

/// Day number (red disc for today, filled disc when selected) with up to three dots.
struct CalendarDayCell: View {
    let day: Date
    let isSelected: Bool
    let colors: [Color]

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day)
        let hasItems = !colors.isEmpty
        VStack(spacing: 3) {
            Text(day.formatted(.dateTime.day()))
                .font(.system(size: 18, weight: isToday || isSelected || hasItems ? .semibold : .regular))
                .foregroundStyle(numberColor(isToday: isToday, hasItems: hasItems))
                .frame(width: 34, height: 34)
                .background {
                    if isToday {
                        Circle().fill(CalendarColors.todayRed)
                    } else if isSelected {
                        Circle().fill(Color.primary)
                    }
                }
            HStack(spacing: 3) {
                ForEach(Array(colors.prefix(3).enumerated()), id: \.offset) { _, color in
                    Circle().fill(color).frame(width: 5, height: 5)
                }
            }
            .frame(height: 5)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(day.formatted(date: .complete, time: .omitted)))
        .accessibilityValue(hasItems ? Text("Has events") : Text(""))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func numberColor(isToday: Bool, hasItems: Bool) -> Color {
        if isToday { return .white }
        if isSelected { return Color(uiColor: .systemBackground) }
        if hasItems { return CalendarColors.taskBlue }
        return CalendarDateMath.isWeekend(day) ? .secondary : .primary
    }
}

#Preview("Calendar") {
    CalendarRootView()
        .environmentObject(CalendarStore(preview: true))
        .environmentObject(ReminderStore())
        .environmentObject(CountdownStore())
        .environmentObject(TimerStore())
}

#Preview("Month grid") {
    CalendarMonthGrid(monthStart: CalendarDateMath.startOfMonth(Date()), selectedDate: Date()) { _ in }
        .environmentObject(CalendarStore(preview: true))
        .environmentObject(ReminderStore())
        .environmentObject(CountdownStore())
        .environmentObject(TimerStore())
}
