import SwiftUI

/// Calendar tab (port of Android TodoCalendarScreen).
///
/// Layout, top to bottom, as on Android:
/// - toolbar: Calendars / Timetable / More / Search, then a red "Today" on the far right; a Y / M / W / D
///   switcher under it;
/// - Month / Week / Day: a 42pt month (or day) title, a 24pt S M T W T F S row, then a month grid
///   that pages horizontally (Week and Day collapse it into a one-row week strip), and under it the
///   selected day's events, countdowns and reminders (Day mode shows the timeline instead);
/// - Year: years, each a header over three-month rows of mini months.
/// Tapping a day selects it in place; tapping a mini month zooms into that month.
struct CalendarRootView: View {
    /// Android CalendarViewMode (Y / M / W / D on the bottom bar).
    enum DisplayMode: String, CaseIterable {
        case year, month, week, day

        var title: LocalizedStringKey {
            switch self {
            case .month: "Month"
            case .week: "Week"
            case .year: "Year"
            case .day: "Day"
            }
        }
    }

    /// Android CalendarDayDisplay: how Day mode lays out its items.
    enum DayDisplay: String, CaseIterable {
        case single, multi, list

        var title: LocalizedStringKey {
            switch self {
            case .single: "Single List"
            case .multi: "Multi List"
            case .list: "List"
            }
        }

        var symbol: String {
            switch self {
            case .single: "rectangle"
            case .multi: "rectangle.split.2x1"
            case .list: "list.bullet"
            }
        }
    }

    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.openAppUtility) private var openUtility
    @Environment(\.openCourse) private var openCourse
    @Environment(\.isPixel) private var isPixel

    @State private var path: [CalendarRoute] = []
    @SceneStorage("calendar.pathData") private var pathData = Data()
    @SceneStorage("calendar.selectedDate") private var selectedDateStorage = Date().timeIntervalSince1970
    @State private var sheet: CalendarSheet?
    @SceneStorage("calendarDisplayMode") private var modeRaw = DisplayMode.month.rawValue
    @AppStorage("startup.tab") private var startupTab = "reminders"
    @AppStorage("startup.calendarMode") private var startupCalendarMode = "month"
    @State private var appliedStartupMode = false
    @SceneStorage("calendarDayDisplay") private var dayDisplayRaw = DayDisplay.single.rawValue
    @State private var importingICS = false
    @State private var importMessage: String?
    /// Month (offset from the current month) shown by the month pager and the title.
    @State private var activeMonth = 0
    @State private var todayRequest = 0
    /// Tapped / active mini month grid the Year <-> Month zoom pivots on (Android frozenMorphSrcGrid).
    @State private var zoomSource = CalendarZoomSource.fallback
    @State private var miniFrames = CalendarMiniFrameStore()
    /// Year the Year list opens on when zooming back out (Android scrolls the active month's quarter into view).
    @State private var yearListStart: Int?
    /// True only while transitioning to or from Year mode so Week <-> Day(List) cross-fades cleanly.
    @State private var isYearTransition = false
    @Namespace private var zoom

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
    private var dayDisplay: DayDisplay { DayDisplay(rawValue: dayDisplayRaw) ?? .single }

    private var dayDisplayBinding: Binding<String> {
        Binding(get: { dayDisplayRaw }, set: { newValue in
            withAnimation(CalendarTransitionSpecs.weekSpring) {
                dayDisplayRaw = newValue
            }
        })
    }

    private var isCountdownPreviewActive: Bool {
        pathBinding.wrappedValue.contains {
            if case .countdown = $0 { return true }
            return false
        }
    }

    var body: some View {
        let _ = DiagLog.shared.count("CalendarRootView.body")
        NavigationStack(path: pathBinding) {
            VStack(spacing: 0) {
                modePicker
                    .zIndex(1)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .calendarPageBackground(ignoresSafeArea: true)
                .navigationTitle("")
                .appUtilityNavigation()
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(isPixel ? Visibility.hidden : Visibility.automatic, for: .navigationBar)
                .toolbar { toolbar }
                .sidebarToggleButton()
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
                            .zoomDestination(id: route, in: zoom)
                    case .search:
                        CalendarSearchView()
                    }
                }
        }
        .environment(\.openCalendarCountdown) { id in
            pathBinding.wrappedValue.append(.countdown(id: id))
        }
        .environment(\.zoomNamespace, zoom)
        .chromeDepth(.calendar, pathBinding.wrappedValue.count)
        .chromeSuppressed(.calendar, "countdown-preview", isCountdownPreviewActive)
        .onAppear {
            if !appliedStartupMode {
                appliedStartupMode = true
                if startupTab == "calendar", DisplayMode(rawValue: startupCalendarMode) != nil {
                    modeRaw = startupCalendarMode
                }
            }
            // Older builds stored a top-level "list" mode; it is Day mode's List display now.
            if modeRaw == "list" {
                modeRaw = DisplayMode.day.rawValue
                dayDisplayRaw = DayDisplay.list.rawValue
            }
            activeMonth = CalendarDateMath.monthOffset(for: selectedDate)
        }
        .onChange(of: modeRaw) { _, value in
            if value != DisplayMode.year.rawValue { activeMonth = CalendarDateMath.monthOffset(for: selectedDate) }
        }
        .onChromePopToRoot(.calendar) { pathBinding.wrappedValue = [] }
        .tint(CalendarColors.todayRed)
        .calendarSheets($sheet)
        .task { await calendarStore.refreshStaleSubscriptions() }
        .fileImporter(isPresented: $importingICS,
                      allowedContentTypes: [CalendarICSInterchange.fileType, .plainText, .data]) { result in
            importICS(result)
        }
        .alert("Import Events (.ics)", isPresented: Binding(get: { importMessage != nil },
                                                            set: { if !$0 { importMessage = nil } })) {
            Button("OK", role: .cancel) { importMessage = nil }
        } message: {
            Text(importMessage ?? "")
        }
    }

    /// Android's Y / M / W / D switcher (its bottom bar; the system tab bar sits there on iOS).
    @ViewBuilder
    private var modePicker: some View {
        let selection = Binding(get: { modeRaw }, set: { (value: String) in
            if let next = DisplayMode(rawValue: value) { setMode(next) }
        })
        if isPixel {
            // Android TodoTabBar in the pixel skin: a sunken track with a hopping accent block, Y / M / W / D.
            let labels: [DisplayMode: String] = [
                .year: String(localized: "Calendar.ViewShort.Year"),
                .month: String(localized: "Calendar.ViewShort.Month"),
                .week: String(localized: "Calendar.ViewShort.Week"),
                .day: String(localized: "Calendar.ViewShort.Day"),
            ]
            PixelSegmentedControl(
                DisplayMode.allCases.map { PixelSegment($0.rawValue, labels[$0] ?? "") },
                selection: selection,
                height: 52
            )
            .frame(width: 46 * 4 + 8)
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
            .padding(.bottom, 6)
            .calendarPageBackground()
        } else {
            Picker("View", selection: selection) {
                ForEach(DisplayMode.allCases, id: \.rawValue) { displayMode in
                    Text(displayMode.title).tag(displayMode.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 6)
            .calendarPageBackground()
        }
    }

    // MARK: Content

    private var content: some View {
        GeometryReader { geo in
            zoomContent(width: geo.size.width)
        }
        .coordinateSpace(name: "calendarContent")
    }

    /// Row (0-based) of the selected day inside the active month's grid (Android selectedWeekRowInMonth).
    private var selectedGridRow: Int {
        let slots = CalendarDateMath.monthSlots(CalendarDateMath.month(offset: activeMonth))
        let index = slots.firstIndex { slot in
            slot.map { Calendar.current.isDate($0, inSameDayAs: selectedDate) } ?? false
        }
        return (index ?? 0) / 7
    }

    @ViewBuilder
    private func zoomContent(width: CGFloat) -> some View {
        let rows = CalendarDateMath.monthSlots(CalendarDateMath.month(offset: activeMonth)).count / 7
        let gridHeight = CalendarMetrics.cellHeight * CGFloat(rows)
        let shift = CalendarMetrics.cellHeight * CGFloat(selectedGridRow)
        switch mode {
        case .year:
            CalendarYearList(todayRequest: todayRequest, initialYear: yearListStart) { month in
                openMonth(month)
            }
            .onPreferenceChange(CalendarMiniFrameKey.self) { miniFrames.frames = $0 }
            .transition(.modifier(
                active: CalendarYearZoomEffect(p: 1, source: zoomSource, rows: rows, width: width),
                identity: CalendarYearZoomEffect(p: 0, source: zoomSource, rows: rows, width: width)
            ))
        case .day where dayDisplay == .list:
            // Android: the List display drops the title and the week strip.
            CalendarAgendaList(startDate: selectedDate, todayRequest: todayRequest, sheet: $sheet)
                .transition(.opacity)
        case .month, .week, .day:
            VStack(spacing: 0) {
                titleRow
                    .modifier(CalendarZoomHeaderFade())
                CalendarWeekdayRow()
                    .modifier(CalendarZoomHeaderFade())
                VStack(spacing: 0) {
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
                        .transition(.modifier(
                            active: CalendarWeekCollapseEffect(q: 1, shift: shift, height: gridHeight),
                            identity: CalendarWeekCollapseEffect(q: 0, shift: shift, height: gridHeight)
                        ))
                    } else {
                        CalendarWeekPager(selectedDate: selectedDate) { day in select(day) }
                            .transition(.modifier(
                                active: CalendarWeekStripReveal(q: 1),
                                identity: CalendarWeekStripReveal(q: 0)
                            ))
                    }
                    CalendarDivider(opacity: 0.6)
                    if mode == .day && dayDisplay == .multi {
                        CalendarMultiDayView(day: selectedDate)
                            .id(selectedDate)
                            .transition(.opacity)
                    } else if mode == .day {
                        CalendarDayView(day: selectedDate, embedded: true)
                            .id(selectedDate)
                            .transition(.opacity)
                    } else {
                        CalendarDayItemsList(day: selectedDate, sheet: $sheet)
                            .id(selectedDate)
                            .transition(.opacity)
                    }
                }
                .modifier(CalendarZoomBodyEffect())
            }
            .transition(isYearTransition
                ? AnyTransition.modifier(
                    active: CalendarMonthZoomEnter(p: 0, source: zoomSource, rows: rows, width: width),
                    identity: CalendarMonthZoomEnter(p: 1, source: zoomSource, rows: rows, width: width)
                  )
                : .opacity)
            // Android: "back" from Month / Week / Day zooms out to the year; pinching in does it here.
            .simultaneousGesture(
                MagnifyGesture().onEnded { value in
                    guard value.magnification < 0.8 else { return }
                    setMode(.year)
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
        if isPixel {
            // Android pixel: the title in the bitmap font (28 for the day title, 30 for the month), no cross-fade.
            return AnyView(
                CalendarPixelLabel(text, color: red ? CalendarColors.todayRed : Color.primary,
                                   fontSize: mode == .day ? 28 : 30, fit: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: CalendarMetrics.titleHeight)
                    .padding(.horizontal, 20)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(text))
                    .accessibilityAddTraits(.isHeader)
            )
        }
        return AnyView(Text(text)
            .font(.system(size: 30, weight: mode == .day ? .bold : .heavy))
            .foregroundStyle(red ? CalendarColors.todayRed : Color.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .contentTransition(.numericText())
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: CalendarMetrics.titleHeight)
            .padding(.horizontal, 20)
            .animation(.snappy, value: text)
            .accessibilityAddTraits(.isHeader))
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
        setMode(.month)
    }

    /// Mode switch: Year <-> Month/Week/Day runs the zoom spring; Month <-> Week <-> Day runs the
    /// week/content spring so the segmented picker, Day display toolbar button and content animate natively.
    private func setMode(_ next: DisplayMode) {
        let old = mode
        guard next != old else { return }
        if old == .year || next == .year {
            isYearTransition = true
            if next != .year { activeMonth = CalendarDateMath.monthOffset(for: selectedDate) }
            let month = CalendarDateMath.month(offset: activeMonth)
            if old == .year,
               let rect = miniFrames.frames.first(where: {
                   Calendar.current.isDate($0.key, equalTo: month, toGranularity: .month)
               })?.value {
                // MiniMonthCard: 4pt padding, 15pt title, 4pt gap, then the 96pt grid inset 2pt.
                zoomSource = CalendarZoomSource(gridRect: CGRect(x: rect.minX + 2, y: rect.minY + 26,
                                                                 width: rect.width - 4, height: 96))
            } else {
                zoomSource = .fallback
            }
            if next == .year { yearListStart = Calendar.current.component(.year, from: month) }
            // Publish the pivot first so the outgoing layer's transition uses it, then switch.
            DispatchQueue.main.async {
                withAnimation(CalendarTransitionSpecs.zoomSpring) { modeRaw = next.rawValue }
            }
        } else {
            isYearTransition = false
            withAnimation(CalendarTransitionSpecs.weekSpring) { modeRaw = next.rawValue }
        }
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

    /// "Today" ("This Year" in Year mode) leads the calendar toolbar.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if isPixel {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                AppToolbarItemGroup(placement: .topBarTrailing) {
                    pixelToolbarGroup
                }
                .sharedBackgroundVisibility(.hidden)
                AppToolbarItemGroup(placement: .topBarLeading) {
                    CalendarPixelTodayButton(
                        title: mode == .year ? String(localized: "This Year") : String(localized: "Today"),
                        action: goToToday
                    )
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                AppToolbarItemGroup(placement: .topBarTrailing) {
                    pixelToolbarGroup
                }
                .pixelHidesGlass()
                AppToolbarItemGroup(placement: .topBarLeading) {
                    CalendarPixelTodayButton(
                        title: mode == .year ? String(localized: "This Year") : String(localized: "Today"),
                        action: goToToday
                    )
                }
                .pixelHidesGlass()
            }
            #else
            AppToolbarItemGroup(placement: .topBarTrailing) {
                pixelToolbarGroup
            }
            .pixelHidesGlass()
            AppToolbarItemGroup(placement: .topBarLeading) {
                CalendarPixelTodayButton(
                    title: mode == .year ? String(localized: "This Year") : String(localized: "Today"),
                    action: goToToday
                )
            }
            .pixelHidesGlass()
            #endif
        } else {
            AppToolbarItemGroup(placement: .topBarTrailing) {
                if mode == .day {
                    AppMenu {
                        AppMenuPicker("Display", selection: dayDisplayBinding) {
                            ForEach(DayDisplay.allCases, id: \.rawValue) { display in
                                Label(display.title, systemImage: display.symbol).appMenuTag(display.rawValue)
                            }
                        }
                    } label: {
                        Image(systemName: dayDisplay.symbol)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .tint(.primary)
                    .accessibilityLabel(Text("Display"))
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
                Button {
                    sheet = .calendars
                } label: {
                    Image(systemName: "calendar")
                }
                .tint(.primary)
                .accessibilityLabel(Text("Calendars"))
                Button {
                    openCourse(.home)
                } label: {
                    Image(systemName: "book")
                }
                .tint(.primary)
                .accessibilityLabel(Text("Timetable"))
                AppMenu {
                    moreMenuItems
                } label: {
                    Image(systemName: "ellipsis")
                }
                .tint(.primary)
                .accessibilityLabel("More")
                Button {
                    pathBinding.wrappedValue.append(.search)
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .tint(.primary)
                .accessibilityLabel(Text("Search"))
            }
            .pixelHidesGlass()
            AppToolbarItemGroup(placement: .topBarLeading) {
                Button(action: goToToday) {
                    Text(mode == .year ? LocalizedStringKey("This Year") : LocalizedStringKey("Today"))
                        .fontWeight(.semibold)
                        .foregroundStyle(CalendarColors.todayRed)
                }
            }
            .pixelHidesGlass()
        }
    }

    @ViewBuilder
    private var moreMenuItems: some View {
        Button { openUtility(.timerSkin) } label: { Label("Skin", systemImage: "paintpalette") }
        Button { importingICS = true } label: {
            Label("Import Events (.ics)", systemImage: "square.and.arrow.down")
        }
        exportEventsItem
        Button { sheet = .importBirthdays } label: {
            Label("Import Birthdays", systemImage: "birthday.cake")
        }
        AppMenuDivider()
        Button { openUtility(.sync) } label: { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
        Button { openUtility(.settings) } label: { Label("Settings", systemImage: "gearshape") }
    }

    /// Android PixelCalendarToolbar: day display / calendars / timetable / more / search as one raised pixel panel.
    private var pixelToolbarGroup: some View {
        CalendarPixelToolbarBar {
            if mode == .day {
                AppMenu {
                    AppMenuPicker("Display", selection: dayDisplayBinding) {
                        ForEach(DayDisplay.allCases, id: \.rawValue) { display in
                            Label(display.title, systemImage: display.symbol).appMenuTag(display.rawValue)
                        }
                    }
                } label: {
                    CalendarPixelToolbarCell(symbol: dayDisplay.symbol)
                }
                .accessibilityLabel(Text("Display"))
                .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
            Button { sheet = .calendars } label: { CalendarPixelToolbarCell(symbol: "calendar") }
                .buttonStyle(CalendarPixelCellButtonStyle())
                .accessibilityLabel(Text("Calendars"))
            Button { openCourse(.home) } label: { CalendarPixelToolbarCell(symbol: "book") }
                .buttonStyle(CalendarPixelCellButtonStyle())
                .accessibilityLabel(Text("Timetable"))
            AppMenu {
                moreMenuItems
            } label: {
                CalendarPixelToolbarCell(symbol: "ellipsis")
            }
            .accessibilityLabel("More")
            Button { pathBinding.wrappedValue.append(.search) } label: { CalendarPixelToolbarCell(symbol: "magnifyingglass") }
                .buttonStyle(CalendarPixelCellButtonStyle())
                .accessibilityLabel(Text("Search"))
        }
    }

    /// Android exports the events of the visible calendars and shares them.
    @ViewBuilder
    private var exportEventsItem: some View {
        let visible = calendarStore.visibleCalendarIds
        let events = calendarStore.events.filter { visible.contains($0.calendarId) }
        if events.isEmpty {
            Button {
                importMessage = String(localized: "No events to export")
            } label: {
                Label("Export Events (.ics)", systemImage: "square.and.arrow.up")
            }
        } else {
            AppMenuShareLink(item: CalendarICSInterchange.document(name: "events", events: events)) {
                Label("Export Events (.ics)", systemImage: "square.and.arrow.up")
            }
        }
    }

    private func importICS(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let imported = calendarStore.importICS(try Data(contentsOf: url))
                importMessage = imported.added == 0 && imported.updated == 0
                    ? String(localized: "No events found in this file")
                    : String(localized: "Imported \(imported.added) new, updated \(imported.updated)")
            } catch {
                importMessage = error.localizedDescription
            }
        case .failure(let error):
            importMessage = error.localizedDescription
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
    static let modeSpring = CalendarTransitionSpecs.zoomSpring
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
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(CalendarDateMath.weekdaySymbols.enumerated()), id: \.offset) { index, symbol in
                let weekend = index == 0 || index == 6
                if isPixel {
                    CalendarPixelLabel(symbol, color: Color.secondary.opacity(weekend ? 0.72 : 1), fontSize: 11)
                        .frame(maxWidth: .infinity)
                } else {
                    Text(symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.secondary.opacity(weekend ? 0.72 : 1))
                        .frame(maxWidth: .infinity)
                }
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
    @Environment(\.isPixel) private var isPixel
    let day: Date
    let isSelected: Bool
    let hasItems: Bool
    let onTap: () -> Void

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day)
        let dayNumber = String(Calendar.current.component(.day, from: day))
        Button(action: onTap) {
            ZStack {
                if isPixel {
                    // Android pixel: notched tiles instead of circles, 5 x 7 digits instead of text.
                    CalendarPixelDayCanvas(progress: isSelected ? 1 : 0,
                                           number: dayNumber,
                                           isToday: isToday, hasItems: hasItems)
                } else if isToday {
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
                if !isPixel {
                    Text(verbatim: dayNumber)
                        .font(.system(size: 17, weight: isToday ? .bold : (hasItems || isSelected ? .semibold : .regular)))
                        .foregroundStyle(isToday ? Color.white : (hasItems ? CalendarColors.taskBlue : Color.primary))
                }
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
        .animation(CalendarTransitionSpecs.pagerHeightSpring, value: rows)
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
    @Environment(\.isPixel) private var isPixel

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
                Group {
                    if isPixel {
                        CalendarPixelLabel(String(localized: "No Events or Reminders"), color: .secondary, fontSize: 15)
                    } else {
                        Text("No Events or Reminders")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 28)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            ForEach(countdowns) { item in
                CalendarCountdownRow(item: item, elevatedOnPlain: true)
            }
            ForEach(occurrences) { occ in
                CalendarEventRow(occurrence: occ, day: start) { pendingDelete = $0 } onDetails: { sheet = .editEvent(id: $0.event.id) } onOpen: { sheet = .viewEvent(id: $0.event.id) }
            }
            ForEach(reminders) { ref in
                CalendarReminderRow(ref: ref, sheet: $sheet)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .calendarPageBackground(ignoresSafeArea: true)
        .calendarDeleteConfirmation($pendingDelete)
    }
}

// MARK: - Year

/// Android year layer: years with a sticky 34pt header; each year is four rows of three mini months.
private struct CalendarYearList: View {
    let todayRequest: Int
    var initialYear: Int? = nil
    let onOpenMonth: (Date) -> Void

    private let currentYear = Calendar.current.component(.year, from: Date())
    @State private var position: Int?
    /// Sticky header year; trails `position` by a frame so the slide direction is known (Android AnimatedContent).
    @State private var headerYear = Calendar.current.component(.year, from: Date())
    @State private var headerDirection = 1
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        VStack(spacing: 0) {
            let visibleYear = position ?? currentYear
            ZStack(alignment: .leading) {
                yearTitle
                    .id(headerYear)
                    .transition(.asymmetric(
                        insertion: .offset(y: CGFloat(headerDirection) * 14).combined(with: .opacity),
                        removal: .offset(y: CGFloat(-headerDirection) * 14).combined(with: .opacity)
                    ))
            }
            .animation(CalendarTransitionSpecs.yearHeaderSlide, value: headerYear)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .padding(.horizontal, 20)
            .calendarPageBackground()
            .accessibilityAddTraits(.isHeader)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach((currentYear - 30)...(currentYear + 30), id: \.self) { year in
                        CalendarYearBlock(year: year, isCurrent: year == currentYear,
                                          isVisibleYear: year == visibleYear, onOpenMonth: onOpenMonth)
                            .id(year)
                    }
                }
                .scrollTargetLayout()
                .padding(.bottom, 24)
            }
            .scrollPosition(id: $position, anchor: .top)
        }
        .onAppear {
            if position == nil {
                position = initialYear ?? currentYear
                headerYear = position ?? currentYear
            }
        }
        .onChange(of: position) { _, newValue in
            guard let newValue, newValue != headerYear else { return }
            headerDirection = newValue > headerYear ? 1 : -1
            DispatchQueue.main.async { headerYear = newValue }
        }
        .onChange(of: todayRequest) {
            withAnimation(.snappy) { position = currentYear }
        }
    }

    /// Sticky year: 34pt heavy text, or 5 x 7 digits (3.25 pt cells) in the pixel skin.
    @ViewBuilder
    private var yearTitle: some View {
        let color = headerYear == currentYear ? CalendarColors.todayRed : Color.primary
        if isPixel {
            PixelDigits(String(headerYear), color: color, cell: 3.25)
        } else {
            Text(verbatim: String(headerYear))
                .font(.system(size: 34, weight: .heavy))
                .foregroundStyle(color)
        }
    }
}

/// One year: a 34pt header over four rows of three mini months. A single view per year keeps the
/// lazy stack's size estimates exact, so every year below the first renders.
private struct CalendarYearBlock: View {
    let year: Int
    let isCurrent: Bool
    let isVisibleYear: Bool
    let onOpenMonth: (Date) -> Void
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            yearHeader
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .overlay(alignment: .bottom) {
                    if isPixel {
                        EmptyView()
                    } else {
                        Divider().opacity(0.6).offset(y: 6)
                    }
                }
                .opacity(isVisibleYear ? 0 : 1)
                .accessibilityHidden(isVisibleYear)
                .accessibilityAddTraits(.isHeader)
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
        }
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var yearHeader: some View {
        let color = isCurrent ? CalendarColors.todayRed : Color.primary
        if isPixel {
            // Android: dotted rule, a 10 pt gap, then the year in 5 x 7 digits (2.75 pt cells).
            VStack(alignment: .leading, spacing: 10) {
                PixelDottedRule(color: Color.secondary.opacity(0.35))
                PixelDigits(String(year), color: color, cell: 2.75)
            }
        } else {
            Text(verbatim: String(year))
                .font(.system(size: 34, weight: .heavy))
                .foregroundStyle(color)
        }
    }
}

/// Android MiniMonthCard: 15pt bold month name (red for the current month) over a 96pt grid of
/// six rows; 10pt numbers, task blue when the day has items, today on a red disc.
private struct CalendarMiniMonth: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @Environment(\.isPixel) private var isPixel

    let monthStart: Date
    let onTap: () -> Void

    var body: some View {
        let slots = CalendarDateMath.monthSlots(monthStart)
        let itemDays = calendarItemDays(calendarStore, reminderStore, countdownStore,
                                        from: monthStart, to: CalendarDateMath.addMonths(1, to: monthStart))
        let isCurrent = Calendar.current.isDate(monthStart, equalTo: Date(), toGranularity: .month)
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 4) {
                if isPixel {
                    // Fixed 18 pt line so the zoom pivot (title + gap) matches the smooth title's height.
                    CalendarPixelLabel(monthStart.formatted(.dateTime.month(.abbreviated)),
                                       color: isCurrent ? CalendarColors.todayRed : Color.primary, fontSize: 15)
                        .frame(height: 18, alignment: .leading)
                } else {
                    Text(monthStart.formatted(.dateTime.month(.abbreviated)))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(isCurrent ? CalendarColors.todayRed : Color.primary)
                        .lineLimit(1)
                }
                if isPixel {
                    CalendarPixelMiniGrid(slots: slots, itemDays: itemDays)
                        .frame(height: 96)
                } else {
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
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: CalendarMiniFrameKey.self,
                                       value: [monthStart: geo.frame(in: .named("calendarContent"))])
            }
        )
        .accessibilityLabel(Text(monthStart.formatted(.dateTime.month(.wide).year())))
    }
}

// MARK: - Shared pieces used by other calendar screens

/// "S M T W T F S" row ordered from the calendar's first weekday.
struct CalendarWeekdayHeader: View {
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(CalendarDateMath.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                if isPixel {
                    CalendarPixelLabel(symbol, color: .secondary, fontSize: 11)
                        .frame(maxWidth: .infinity)
                } else {
                    Text(symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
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
