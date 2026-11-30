import SwiftUI

/// Calendar tab (port of Android TodoCalendarScreen).
///
/// Layout, top to bottom, as on Android:
/// - toolbar: red "Today" on the leading side, Calendars / More / Search on the trailing side;
/// - Month / Week / Day: a 42pt month (or day) title, a 24pt S M T W T F S row, then a month grid
///   that pages horizontally (Week and Day collapse it into a one-row week strip), and under it the
///   selected day's events, countdowns and reminders (Day mode shows the timeline instead);
/// - Year: years with a pinned header, each made of three-month rows of mini months.
/// Tapping a day selects it in place; tapping a mini month zooms into that month.
struct CalendarRootView: View {
    enum DisplayMode: String, CaseIterable {
        case month, week, year, list, day

        var title: LocalizedStringKey {
            switch self {
            case .month: "Month"
            case .week: "Week"
            case .year: "Year"
            case .list: "List"
            case .day: "Day"
            }
        }

        var symbol: String {
            switch self {
            case .month: "calendar"
            case .week: "rectangle.split.3x1"
            case .year: "calendar.badge.clock"
            case .list: "list.bullet"
            case .day: "calendar.day.timeline.left"
            }
        }
    }

    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var chrome: AppChrome

    @State private var path: [CalendarRoute] = []
    @SceneStorage("calendar.pathData") private var pathData = Data()
    @SceneStorage("calendar.selectedDate") private var selectedDateStorage = Date().timeIntervalSince1970
    @State private var sheet: CalendarSheet?
    @SceneStorage("calendarDisplayMode") private var modeRaw = DisplayMode.month.rawValue
    /// Month (offset from the current month) shown by the month pager and the title.
    @State private var activeMonth = 0
    @State private var todayRequest = 0

    private var selectedDate: Date {
        get { Calendar.current.startOfDay(for: Date(timeIntervalSince1970: selectedDateStorage)) }
        nonmutating set { selectedDateStorage = Calendar.current.startOfDay(for: newValue).timeIntervalSince1970 }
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
            content
                .background(Color(.systemBackground))
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
                .chromeAddAction(.calendar, id: "calendar", rootOnly: true, label: "New Event") {
                    sheet = .newEvent(start: defaultNewStart())
                }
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
        .chromeDepth(.calendar, pathBinding.wrappedValue.count)
        // Android: on the calendar tab the bar shrinks to a round button beside the Y / M / W / D switcher.
        .onAppear {
            chrome.calendarMode = modeRaw
            activeMonth = CalendarDateMath.monthOffset(for: selectedDate)
        }
        .onChange(of: modeRaw) { _, value in
            if chrome.calendarMode != value { chrome.calendarMode = value }
            if value != DisplayMode.year.rawValue { activeMonth = CalendarDateMath.monthOffset(for: selectedDate) }
        }
        .onChange(of: chrome.calendarMode) { _, value in
            guard value != modeRaw else { return }
            withAnimation(CalendarMetrics.modeSpring) { modeRaw = value }
        }
        .onChromePopToRoot(.calendar) { pathBinding.wrappedValue = [] }
        .tint(CalendarColors.todayRed)
        .calendarSheets($sheet)
        .task { await calendarStore.refreshStaleSubscriptions() }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .year:
            CalendarYearList(todayRequest: todayRequest) { month in
                openMonth(month)
            }
            .transition(.opacity.combined(with: .scale(scale: 1.06)))
        case .list:
            CalendarAgendaList(startDate: selectedDate, sheet: $sheet)
                .transition(.opacity)
        case .month, .week, .day:
            VStack(spacing: 0) {
                titleRow
                CalendarWeekdayRow()
                if mode == .month {
                    CalendarMonthPager(
                        activeMonth: activeMonth,
                        selectedDate: selectedDate,
                        onSelect: { day in select(day) },
                        onSettle: { offset in
                            activeMonth = offset
                            let month = CalendarDateMath.month(offset: offset)
                            if !Calendar.current.isDate(selectedDate, equalTo: month, toGranularity: .month) {
                                selectedDate = offset == 0 ? Date() : month
                            }
                        }
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
                } else {
                    CalendarWeekPager(selectedDate: selectedDate) { day in select(day) }
                        .transition(.opacity)
                }
                Divider().opacity(0.6)
                if mode == .day {
                    CalendarDayView(day: selectedDate, embedded: true)
                        .id(selectedDate)
                        .transition(.opacity)
                } else {
                    CalendarDayItemsList(day: selectedDate, sheet: $sheet)
                        .id(selectedDate)
                        .transition(.opacity)
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            // Android: "back" from Month / Week / Day zooms out to the year; pinching in does it here.
            .simultaneousGesture(
                MagnifyGesture().onEnded { value in
                    guard value.magnification < 0.8 else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(CalendarMetrics.modeSpring) { modeRaw = DisplayMode.year.rawValue }
                }
            )
        }
    }

    /// Android: "December" / "12月" (30pt, red for the current month); Day mode: "Saturday, November 29".
    private var titleRow: some View {
        let text: String
        let red: Bool
        if mode == .day {
            text = selectedDate.formatted(.dateTime.weekday(.wide).month(.wide).day())
            red = true
        } else {
            let month = mode == .month ? CalendarDateMath.month(offset: activeMonth) : selectedDate
            text = month.formatted(.dateTime.month(.wide))
            red = Calendar.current.isDate(month, equalTo: Date(), toGranularity: .month)
        }
        return Text(text)
            .font(.system(size: 30, weight: mode == .day ? .bold : .heavy))
            .foregroundStyle(red ? CalendarColors.todayRed : Color.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .contentTransition(.numericText())
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: CalendarMetrics.titleHeight)
            .padding(.horizontal, 20)
            .animation(.snappy, value: text)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Actions

    private func select(_ day: Date) {
        withAnimation(CalendarMetrics.selectSpring) { selectedDate = day }
        if mode != .month { activeMonth = CalendarDateMath.monthOffset(for: day) }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func openMonth(_ month: Date) {
        let isCurrent = Calendar.current.isDate(month, equalTo: Date(), toGranularity: .month)
        selectedDate = isCurrent ? Date() : month
        activeMonth = CalendarDateMath.monthOffset(for: month)
        withAnimation(CalendarMetrics.modeSpring) { modeRaw = DisplayMode.month.rawValue }
    }

    private func goToToday() {
        withAnimation(CalendarMetrics.selectSpring) {
            selectedDate = Date()
            activeMonth = 0
        }
        todayRequest += 1
    }

    /// Next full hour on today, 9:00 on other days.
    private func defaultNewStart() -> Date {
        let cal = Calendar.current
        let day = selectedDate
        if cal.isDateInToday(day) {
            let hour = min(23, cal.component(.hour, from: Date()) + 1)
            return cal.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        }
        return cal.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
    }

    // MARK: Toolbar

    /// Android: a glass "Today" ("This Year" in Year) pill on the left and a Calendars / More / Search
    /// capsule on the right.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(action: goToToday) {
                Text(mode == .year ? LocalizedStringKey("This Year") : LocalizedStringKey("Today"))
                    .fontWeight(.semibold)
                    .foregroundStyle(CalendarColors.todayRed)
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                sheet = .calendars
            } label: {
                Image(systemName: "calendar")
            }
            .accessibilityLabel(Text("Calendars"))
            Menu {
                Picker("View", selection: $modeRaw) {
                    ForEach(DisplayMode.allCases, id: \.rawValue) { displayMode in
                        Label(displayMode.title, systemImage: displayMode.symbol).tag(displayMode.rawValue)
                    }
                }
                Divider()
                Button {
                    sheet = .newReminder
                } label: {
                    Label("New Reminder", systemImage: "checklist")
                }
                Button {
                    sheet = .importBirthdays
                } label: {
                    Label("Import Birthdays", systemImage: "birthday.cake")
                }
                Divider()
                AppUtilityMenuItems()
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("More")
            Button {
                pathBinding.wrappedValue.append(.search)
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .accessibilityLabel(Text("Search"))
        }
    }
}

// MARK: - Metrics

/// Android TodoCalendarScreen sizes (regular height).
enum CalendarMetrics {
    static let titleHeight: CGFloat = 42
    static let weekdayHeight: CGFloat = 24
    static let cellHeight: CGFloat = 40
    static let circle: CGFloat = 34
    static let sidePadding: CGFloat = 12
    static let selectSpring = Animation.spring(response: 0.34, dampingFraction: 0.68)
    static let modeSpring = Animation.spring(response: 0.46, dampingFraction: 0.88)
}

extension CalendarDateMath {
    /// First day of the month `offset` months from the current one.
    static func month(offset: Int) -> Date {
        addMonths(offset, to: startOfMonth(Date()))
    }

    static func monthOffset(for date: Date) -> Int {
        cal.dateComponents([.month], from: startOfMonth(Date()), to: startOfMonth(date)).month ?? 0
    }

    /// First day of the week `offset` weeks from the current one.
    static func weekStart(offset: Int) -> Date {
        addDays(offset * 7, to: week(containing: Date())[0])
    }

    static func weekOffset(for date: Date) -> Int {
        let start = week(containing: Date())[0]
        let target = week(containing: date)[0]
        let days = cal.dateComponents([.day], from: start, to: target).day ?? 0
        return Int((Double(days) / 7).rounded())
    }
}

/// Days in [start, end) that have an event, an incomplete dated reminder or a countdown
/// (Android collectDatesWithTasks): their numbers are drawn in task blue.
@MainActor
private func calendarItemDays(_ calendarStore: CalendarStore, _ reminderStore: ReminderStore,
                              _ countdownStore: CountdownStore, from start: Date, to end: Date) -> Set<Date> {
    var days = Set(calendarStore.dayColors(from: start, to: end).keys)
    for ref in reminderStore.calendarReminders(from: start, to: end, includeCompleted: false) {
        if let due = ref.reminder.dueAt { days.insert(Calendar.current.startOfDay(for: due)) }
    }
    days.formUnion(countdownStore.countdownsByDay(from: start, to: end).keys)
    return days
}

// MARK: - Weekday row

/// "S M T W T F S" (11pt semibold, weekends dimmer), 24pt high with the grid's 12pt side inset.
private struct CalendarWeekdayRow: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(CalendarDateMath.weekdaySymbols.enumerated()), id: \.offset) { index, symbol in
                let weekend = index == 0 || index == 6
                Text(symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondary.opacity(weekend ? 0.72 : 1))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: CalendarMetrics.weekdayHeight)
        .padding(.horizontal, CalendarMetrics.sidePadding)
        .accessibilityHidden(true)
    }
}

// MARK: - Day cell

/// Android drawCalendarDayCell: 17pt number; today is a red disc (with a soft halo when also
/// selected), the selected day sits on a light grey disc, and days with items are task blue.
struct CalendarDayCircleCell: View {
    @Environment(\.colorScheme) private var colorScheme
    let day: Date
    let isSelected: Bool
    let hasItems: Bool
    let onTap: () -> Void

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day)
        Button(action: onTap) {
            ZStack {
                if isToday {
                    Circle()
                        .fill(CalendarColors.todayRed.opacity(0.22))
                        .frame(width: CalendarMetrics.circle + 6, height: CalendarMetrics.circle + 6)
                        .scaleEffect(isSelected ? 1 : 0.85)
                        .opacity(isSelected ? 1 : 0)
                    Circle()
                        .fill(CalendarColors.todayRed)
                        .frame(width: CalendarMetrics.circle, height: CalendarMetrics.circle)
                } else {
                    Circle()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.12))
                        .frame(width: CalendarMetrics.circle, height: CalendarMetrics.circle)
                        .scaleEffect(isSelected ? 1 : 0.16)
                        .opacity(isSelected ? 1 : 0)
                }
                Text(day.formatted(.dateTime.day()))
                    .font(.system(size: 17, weight: isToday ? .bold : (hasItems || isSelected ? .semibold : .regular)))
                    .foregroundStyle(isToday ? Color.white : (hasItems ? CalendarColors.taskBlue : Color.primary))
            }
            .frame(maxWidth: .infinity)
            .frame(height: CalendarMetrics.cellHeight)
            .contentShape(Rectangle())
            .animation(CalendarMetrics.selectSpring, value: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(day.formatted(date: .complete, time: .omitted)))
        .accessibilityValue(hasItems ? Text("Has events") : Text(""))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

// MARK: - Month pager

/// Month grids paging horizontally (Android HorizontalPager); the height follows the active
/// month's number of week rows with a spring.
private struct CalendarMonthPager: View {
    let activeMonth: Int
    let selectedDate: Date
    let onSelect: (Date) -> Void
    let onSettle: (Int) -> Void

    @State private var position: Int?
    private let range = -240...240

    var body: some View {
        let rows = CalendarDateMath.monthSlots(CalendarDateMath.month(offset: activeMonth)).count / 7
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(range, id: \.self) { offset in
                    CalendarMonthPage(
                        monthStart: CalendarDateMath.month(offset: offset),
                        selectedDate: selectedDate,
                        onSelect: onSelect
                    )
                    .containerRelativeFrame(.horizontal)
                    .id(offset)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $position)
        .frame(height: CalendarMetrics.cellHeight * 6)
        .frame(height: CalendarMetrics.cellHeight * CGFloat(rows), alignment: .top)
        .clipped()
        .contentShape(Rectangle())
        .animation(.spring(response: 0.42, dampingFraction: 0.92), value: rows)
        .onAppear { position = activeMonth }
        .onChange(of: position) { _, value in
            if let value, value != activeMonth { onSettle(value) }
        }
        .onChange(of: activeMonth) { _, value in
            if position != value { withAnimation(.snappy) { position = value } }
        }
    }
}

private struct CalendarMonthPage: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore

    let monthStart: Date
    let selectedDate: Date
    let onSelect: (Date) -> Void

    var body: some View {
        let slots = CalendarDateMath.monthSlots(monthStart)
        let itemDays = calendarItemDays(calendarStore, reminderStore, countdownStore,
                                        from: monthStart, to: CalendarDateMath.addMonths(1, to: monthStart))
        VStack(spacing: 0) {
            ForEach(0..<(slots.count / 7), id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        if let day = slots[row * 7 + column] {
                            CalendarDayCircleCell(
                                day: day,
                                isSelected: Calendar.current.isDate(day, inSameDayAs: selectedDate),
                                hasItems: itemDays.contains(day)
                            ) { onSelect(day) }
                        } else {
                            Color.clear
                                .frame(maxWidth: .infinity)
                                .frame(height: CalendarMetrics.cellHeight)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, CalendarMetrics.sidePadding)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(monthStart.formatted(.dateTime.month(.wide).year())))
    }
}

// MARK: - Week pager

/// One-row week strip paging horizontally (Week and Day modes). Swiping keeps the weekday.
private struct CalendarWeekPager: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore

    let selectedDate: Date
    let onSelect: (Date) -> Void

    @State private var position: Int?
    private let range = -1040...1040

    var body: some View {
        let active = CalendarDateMath.weekOffset(for: selectedDate)
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(range, id: \.self) { offset in
                    let start = CalendarDateMath.weekStart(offset: offset)
                    let itemDays = calendarItemDays(calendarStore, reminderStore, countdownStore,
                                                    from: start, to: CalendarDateMath.addDays(7, to: start))
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { index in
                            let day = CalendarDateMath.addDays(index, to: start)
                            CalendarDayCircleCell(
                                day: day,
                                isSelected: Calendar.current.isDate(day, inSameDayAs: selectedDate),
                                hasItems: itemDays.contains(day)
                            ) { onSelect(day) }
                        }
                    }
                    .padding(.horizontal, CalendarMetrics.sidePadding)
                    .containerRelativeFrame(.horizontal)
                    .id(offset)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $position)
        .frame(height: CalendarMetrics.cellHeight)
        .onAppear { position = active }
        .onChange(of: position) { _, value in
            guard let value, value != active else { return }
            let weekday = (CalendarDateMath.week(containing: selectedDate).firstIndex {
                Calendar.current.isDate($0, inSameDayAs: selectedDate)
            }) ?? 0
            onSelect(CalendarDateMath.addDays(weekday, to: CalendarDateMath.weekStart(offset: value)))
        }
        .onChange(of: active) { _, value in
            if position != value { withAnimation(.snappy) { position = value } }
        }
    }
}

// MARK: - Selected day's items

/// Android CalendarDayRemindersSection: the selected day's events (all-day first), countdowns
/// and reminders under the grid.
private struct CalendarDayItemsList: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore

    let day: Date
    @Binding var sheet: CalendarSheet?
    @State private var pendingDelete: EventOccurrence?

    var body: some View {
        let start = Calendar.current.startOfDay(for: day)
        let end = CalendarDateMath.addDays(1, to: start)
        let occurrences = calendarStore.occurrences(on: start).sorted { a, b in
            if a.event.allDay != b.event.allDay { return a.event.allDay }
            return a.start < b.start
        }
        let countdowns = countdownStore.visibleItems.filter { CountdownStore.occurrence(on: start, of: $0) != nil }
        let reminders = reminderStore.calendarReminders(from: start, to: end)

        List {
            if occurrences.isEmpty && countdowns.isEmpty && reminders.isEmpty {
                Text("No Events or Reminders")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 28)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(occurrences) { occ in
                CalendarEventRow(occurrence: occ, day: start) { pendingDelete = $0 } onDetails: { sheet = .editEvent(id: $0.event.id) }
            }
            ForEach(countdowns) { item in
                CalendarCountdownRow(item: item)
                    .padding(.vertical, 4)
                    .listRowSeparator(.hidden)
            }
            ForEach(reminders) { ref in
                CalendarReminderRow(ref: ref, sheet: $sheet)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color(.systemBackground))
        .calendarDeleteConfirmation($pendingDelete)
    }
}

// MARK: - Year

/// Android year layer: years with a sticky 34pt header; each year is four rows of three mini months.
private struct CalendarYearList: View {
    let todayRequest: Int
    let onOpenMonth: (Date) -> Void

    private let currentYear = Calendar.current.component(.year, from: Date())

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12, pinnedViews: [.sectionHeaders]) {
                    ForEach((currentYear - 30)...(currentYear + 30), id: \.self) { year in
                        Section {
                            ForEach(0..<4, id: \.self) { quarter in
                                HStack(alignment: .top, spacing: 10) {
                                    ForEach(1...3, id: \.self) { column in
                                        let month = Calendar.current.date(
                                            from: DateComponents(year: year, month: quarter * 3 + column, day: 1)
                                        ) ?? Date()
                                        CalendarMiniMonth(monthStart: month) { onOpenMonth(month) }
                                            .frame(maxWidth: .infinity)
                                    }
                                }
                                .padding(.horizontal, 18)
                            }
                        } header: {
                            Text(verbatim: String(year))
                                .font(.system(size: 34, weight: .heavy))
                                .foregroundStyle(year == currentYear ? CalendarColors.todayRed : Color.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 6)
                                .background(Color(.systemBackground))
                                .overlay(alignment: .bottom) { Divider().opacity(0.6) }
                                .id(year)
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .onAppear { proxy.scrollTo(currentYear, anchor: .top) }
            .onChange(of: todayRequest) {
                withAnimation(.snappy) { proxy.scrollTo(currentYear, anchor: .top) }
            }
        }
    }
}

/// Android MiniMonthCard: 15pt bold month name (red for the current month) over a 96pt grid of
/// six rows; 10pt numbers, task blue when the day has items, today on a red disc.
private struct CalendarMiniMonth: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore

    let monthStart: Date
    let onTap: () -> Void

    var body: some View {
        let slots = CalendarDateMath.monthSlots(monthStart)
        let itemDays = calendarItemDays(calendarStore, reminderStore, countdownStore,
                                        from: monthStart, to: CalendarDateMath.addMonths(1, to: monthStart))
        let isCurrent = Calendar.current.isDate(monthStart, equalTo: Date(), toGranularity: .month)
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 4) {
                Text(monthStart.formatted(.dateTime.month(.abbreviated)))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(isCurrent ? CalendarColors.todayRed : Color.primary)
                    .lineLimit(1)
                Canvas { context, size in
                    let colW = size.width / 7
                    let rowH = size.height / 6
                    let radius = min(colW, rowH) * 0.44
                    for (index, slot) in slots.enumerated() {
                        guard let day = slot else { continue }
                        let center = CGPoint(x: (CGFloat(index % 7) + 0.5) * colW,
                                             y: (CGFloat(index / 7) + 0.5) * rowH)
                        let number = String(Calendar.current.component(.day, from: day))
                        if Calendar.current.isDateInToday(day) {
                            context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                                width: radius * 2, height: radius * 2)),
                                         with: .color(CalendarColors.todayRed))
                            context.draw(Text(number).font(.system(size: 10, weight: .bold)).foregroundColor(.white),
                                         at: center)
                        } else {
                            let has = itemDays.contains(day)
                            context.draw(Text(number)
                                .font(.system(size: 10, weight: has ? .bold : .regular))
                                .foregroundColor(has ? CalendarColors.taskBlue : .primary),
                                         at: center)
                        }
                    }
                }
                .frame(height: 96)
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(monthStart.formatted(.dateTime.month(.wide).year())))
    }
}

// MARK: - Shared pieces used by other calendar screens

/// "S M T W T F S" row ordered from the calendar's first weekday.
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

#Preview("Calendar") {
    CalendarRootView()
        .environmentObject(CalendarStore(preview: true))
        .environmentObject(ReminderStore())
        .environmentObject(CountdownStore())
        .environmentObject(TimerStore())
        .environmentObject(AppChrome())
}
