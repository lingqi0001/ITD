import SwiftUI

/// Calendar tab (port of Android TodoCalendarScreen): a scrolling month grid like Apple
/// Calendar, a day timeline pushed for a tapped date, an upcoming list mode and search.
struct CalendarRootView: View {
    enum DisplayMode: String { case month, list }

    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore

    @State private var path: [CalendarRoute] = []
    @State private var sheet: CalendarSheet?
    @SceneStorage("calendarDisplayMode") private var modeRaw = DisplayMode.month.rawValue
    @State private var selectedDate = Calendar.current.startOfDay(for: Date())
    /// Month offset (relative to the current month) at the top of the scroll view.
    @State private var visibleMonth: Int? = 0
    @State private var scrollRequest = 0

    private var mode: DisplayMode { DisplayMode(rawValue: modeRaw) ?? .month }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch mode {
                case .month:
                    CalendarMonthsScroll(
                        selectedDate: selectedDate,
                        visibleMonth: $visibleMonth,
                        scrollRequest: scrollRequest
                    ) { day in
                        selectedDate = day
                        path.append(.day(day))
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
                case .search:
                    CalendarSearchView()
                }
            }
        }
        .tint(CalendarColors.todayRed)
        .calendarSheets($sheet)
        .task { await calendarStore.refreshStaleSubscriptions() }
    }

    private var title: String {
        guard mode == .month else { return String(localized: "Upcoming") }
        let month = CalendarDateMath.addMonths(visibleMonth ?? 0, to: CalendarDateMath.startOfMonth(Date()))
        return month.formatted(.dateTime.year())
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                withAnimation { modeRaw = (mode == .month ? DisplayMode.list : DisplayMode.month).rawValue }
            } label: {
                Image(systemName: mode == .month ? "list.bullet.below.rectangle" : "calendar")
            }
            .accessibilityLabel(mode == .month ? Text("List") : Text("Month"))

            Button {
                path.append(.search)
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
                    .background(.bar)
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
}

#Preview("Month grid") {
    CalendarMonthGrid(monthStart: CalendarDateMath.startOfMonth(Date()), selectedDate: Date()) { _ in }
        .environmentObject(CalendarStore(preview: true))
        .environmentObject(ReminderStore())
}
