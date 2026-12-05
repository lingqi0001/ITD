import SwiftUI
import UIKit

// Port of Android CourseScreens.kt (CourseScheduleHost / CourseMainScreen / CourseHomePage /
// TimetableGrid). The course pages share one NavigationStack: shown as the Courses tab, or as a
// sheet opened from the calendar, an event's menu or a timer link.

/// Course pages in their own NavigationStack. `inSheet` adds a close button on the root page.
struct CourseNavigator: View {
    @EnvironmentObject private var courseStore: CourseStore
    @Environment(\.dismiss) private var dismiss
    @State private var path: [CourseRoute]
    private let inSheet: Bool

    init(initial: CourseRoute = .home, inSheet: Bool = false) {
        _path = State(initialValue: initial == .home ? [] : [initial])
        self.inSheet = inSheet
    }

    var body: some View {
        NavigationStack(path: $path) {
            CourseHomeView(path: $path)
                .appUtilityNavigation()
                .sidebarToggleButton(enabled: !inSheet)
                .toolbar {
                    if inSheet {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { dismiss() } label: { Image(systemName: "xmark") }
                                .accessibilityLabel(Text("Close"))
                                .tint(.primary)
                        }
                        .pixelHidesGlass()
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { path.append(.settings) } label: { Image(systemName: "gearshape") }
                            .tint(.primary)
                            .accessibilityLabel(Text("Settings"))
                        Button { path.append(.edit(courseId: nil)) } label: { Image(systemName: "plus") }
                            .tint(.primary)
                            .accessibilityLabel(Text("New Course"))
                    }
                    .pixelHidesGlass()
                }
                .navigationDestination(for: CourseRoute.self) { route in
                    CourseDestination(route: route, path: $path)
                }
        }
        .onAppear { courseStore.ensureTerm() }
    }
}

/// Courses tab (Android CourseMainScreen).
struct CourseRootView: View {
    var body: some View {
        let _ = DiagLog.shared.count("CourseRootView.body")
        CourseNavigator()
            .chromeDepth(.courses, 0)
    }
}

struct CourseDestination: View {
    let route: CourseRoute
    @Binding var path: [CourseRoute]

    var body: some View {
        switch route {
        case .home:
            CourseHomeView(path: $path)
        case .settings:
            CourseSettingsView()
        case .detail(let id):
            CourseDetailView(courseId: id, path: $path)
        case .edit(let id, let weekday, let ps, let pe):
            CourseEditView(courseId: id, weekday: weekday, periodStart: ps, periodEnd: pe) { deletedId in
                // Leave the deleted course's pages too.
                if let i = path.firstIndex(of: .detail(deletedId)) {
                    path.removeSubrange(i...)
                } else if !path.isEmpty {
                    path.removeLast()
                }
            }
        case .reschedule(let eventId, let day, let mode):
            CourseRescheduleView(eventId: eventId, epochDay: day, initialMode: mode)
        case .addHoliday(let termId):
            CourseAddHolidayView(termId: termId)
        case .link(let courseId, let kind):
            CourseLinkPickerView(courseId: courseId, kind: kind)
        case .icsImport:
            CourseIcsImportView()
        }
    }
}

// MARK: - Home: weekly timetable + course list

struct CourseHomeView: View {
    @EnvironmentObject private var courseStore: CourseStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @Binding var path: [CourseRoute]
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    @State private var week = 1
    @State private var pendingDelete: Course?
    @State private var shownTermId: String?
    @StateObject private var courseReorder = ListRowReorder()
    @State private var headerPin = TimetableHeaderPin()

    var body: some View {
        let book = courseStore.book
        let term = book.currentTerm
        let today = CourseDay.today
        let todayWeek = term.map { min(max($0.weekOf(today), 1), $0.weekCount) } ?? 1
        let weekCount = term?.weekCount ?? 1
        let currentCourses = book.coursesForDisplay
        let courses = courseReorder.landing.flatMap { currentCourses.applyingCourseDrop($0) } ?? currentCourses
        let dragActions = ListRowDragActions { drop in
            courseStore.reorderCourses(drop, termID: term?.id)
        }
        List {
            Section {
                header(term: term, todayWeek: todayWeek, weekCount: weekCount)
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 6, trailing: 4))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                if let term {
                    TabView(selection: $week) {
                        ForEach(1...max(weekCount, 1), id: \.self) { w in
                            TimetableGrid(book: book, term: term, week: w, path: $path, headerPin: headerPin)
                                .padding(.horizontal, 2)
                                .tag(w)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .frame(height: TimetableGrid.height(periods: book.bell.periods.count))
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { headerPin.gridTop = $0 }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            }
            if !courses.isEmpty {
                Section("Courses") {
                    ForEach(courses) { course in
                        courseRow(course, book: book)
                            .listRowDrag(courseReorder, id: course.id, actions: dragActions)
                            .opacity(courseReorder.source == course.id ? 0 : 1)
                    }
                    .onRowMove(courses.map(\.id)) { _ in dragActions }
                }
            }
        }
        .listStyle(.insetGrouped)
        // Zero-height marker that sits right under the navigation bar.
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear
                .frame(height: 0)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { headerPin.listTop = $0 }
        }
        .scrollContentBackground(isPixel ? .hidden : .automatic)
        .background { if isPixel { px.track.ignoresSafeArea() } }
        .navigationTitle("Timetable")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { syncWeek(term: term, todayWeek: todayWeek) }
        .onChange(of: term?.id) { _, _ in syncWeek(term: term, todayWeek: todayWeek) }
        .alert("Delete this course?", isPresented: Binding(get: { pendingDelete != nil },
                                                           set: { if !$0 { pendingDelete = nil } })) {
            Button("Cancel", role: .cancel) { pendingDelete = nil }
            Button("Delete", role: .destructive) {
                if let course = pendingDelete { courseStore.deleteCourse(course.id, calendars: calendarStore) }
                pendingDelete = nil
            }
        } message: {
            Text("Its class times and changes are removed from the calendar.")
        }
    }

    private func syncWeek(term: CourseTerm?, todayWeek: Int) {
        if shownTermId != term?.id {
            shownTermId = term?.id
            week = todayWeek
        }
    }

    private func header(term: CourseTerm?, todayWeek: Int, weekCount: Int) -> some View {
        let isThisWeek = term.map { week == $0.weekOf(CourseDay.today) } ?? false
        let weekStart = term?.dateOf(week: week, isoWeekday: term?.weekStartDay ?? 1)
        var detail: [String] = []
        if let weekStart { detail.append(weekRange(from: weekStart)) }
        if isThisWeek { detail.append(String(localized: "This week")) }
        return HStack(spacing: 8) {
            AppMenu {
                ForEach(1...max(weekCount, 1), id: \.self) { w in
                    // A Toggle gives the checkmark; the second Text becomes the gray subtitle.
                    Toggle(isOn: Binding(get: { week == w }, set: { _ in withAnimation(.snappy) { week = w } })) {
                        Text("Week \(w)")
                        if let start = term?.dateOf(week: w, isoWeekday: term?.weekStartDay ?? 1) {
                            Text(weekRange(from: start))
                        }
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Week \(week)")
                        .font(.title2.bold())
                        .foregroundStyle(Color.primary)
                        .contentTransition(.numericText())
                    Text(detail.joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .menuOrder(.fixed)
            .buttonStyle(.plain)
            .tint(.primary)
            Spacer(minLength: 4)
            if !isThisWeek {
                Button("This Week") { withAnimation(.snappy) { week = todayWeek } }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
            }
            weekArrow("chevron.left", enabled: week > 1) { week -= 1 }
            weekArrow("chevron.right", enabled: week < weekCount) { week += 1 }
        }
        .animation(.snappy, value: week)
    }

    /// "9/1 – 9/7" for the seven days starting at `start`.
    private func weekRange(from start: Int64) -> String {
        let style = Date.FormatStyle.dateTime.month(.defaultDigits).day()
        return "\(CourseDay.date(start).formatted(style)) – \(CourseDay.date(start + 6).formatted(style))"
    }

    private func weekArrow(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { action() } } label: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 34, height: 34)
                .background {
                    if isPixel { Rectangle().fill(px.panel).pixelBorder() } else { Circle().fill(Color.secondary.opacity(0.12)) }
                }
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.5))
        .disabled(!enabled)
    }

    private func courseRow(_ course: Course, book: CourseBook) -> some View {
        let next = nextCourseOccurrence(course.id, events: calendarStore.events, book: book)
        let nextText: String? = next.map { n in
            let days = n.day - CourseDay.today
            let dayText = (0...6).contains(days)
                ? courseWeekdayShort(CourseDay.isoWeekday(n.day))
                : CourseDay.date(n.day).formatted(.dateTime.month(.defaultDigits).day())
            return "\(dayText) \(minuteText(CourseDay.minuteOfDay(n.start)))"
        }
        return Button {
            path.append(.detail(course.id))
        } label: {
            HStack(spacing: 12) {
                if isPixel {
                    PixelCountdownBadge(color: course.color, systemName: "book.fill")
                } else {
                    let badgeInk: Color = HomeCardPalette.luma(of: course.color) > 0.72 ? HomeCardPalette.darkInk : .white
                    Image(systemName: "book.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(badgeInk)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(course.color))
                }
                Text(course.displayName)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if course.pinned {
                    Image(systemName: "pin.fill").font(.caption).foregroundStyle(.orange)
                }
                if let nextText {
                    Text(nextText).foregroundStyle(Color.primary).lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
            }
        }
        .swipeActions(edge: .leading) {
            Button {
                courseStore.updateCourse(course.id) { $0.pinned.toggle() }
            } label: {
                course.pinned ? Label("Unpin", systemImage: "pin.slash") : Label("Pin", systemImage: "pin")
            }
            .tint(.orange)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { pendingDelete = course } label: { Label("Delete", systemImage: "trash") }
            Button { path.append(.detail(course.id)) } label: { Label("Info", systemImage: "info.circle") }
                .tint(.gray)
        }
        .appContextMenu {
            Button { courseStore.updateCourse(course.id) { $0.pinned.toggle() } } label: {
                course.pinned ? Label("Unpin", systemImage: "pin.slash") : Label("Pin", systemImage: "pin")
            }
            Button { path.append(.edit(courseId: course.id)) } label: { Label("Edit", systemImage: "pencil") }
            ContextMenuDeleteButton { pendingDelete = course }
        }
    }
}

// MARK: - Timetable grid

private struct GridBlock: Identifiable {
    let id: String
    let column: Int
    let first: Int
    let last: Int
    let title: String
    let subtitle: String
    let color: Color
    let occurrence: CourseOccurrence?
    var tag: String = ""
}

/// Where the list and the grid are on screen, so the weekday header can stay under the navigation
/// bar. Observable so that scrolling only re-renders the header.
@Observable
final class TimetableHeaderPin {
    var listTop: CGFloat = 0
    var gridTop: CGFloat = .greatestFiniteMagnitude
}

/// Keeps the weekday header visible while the periods below it scroll; it leaves with the last row.
private struct PinnedTimetableHeader<Content: View>: View {
    let pin: TimetableHeaderPin
    let limit: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        content.offset(y: min(max(pin.listTop - pin.gridTop, 0), max(limit, 0)))
    }
}

/// One teaching week: weekday/date header, numbered periods down the side and the classes as
/// blocks. Long-press an empty cell and drag down to add a course for those periods; tap a class
/// for its details; long-press a class to cancel, move or make it up.
struct TimetableGrid: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    let book: CourseBook
    let term: CourseTerm
    let week: Int
    @Binding var path: [CourseRoute]
    let headerPin: TimetableHeaderPin
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    static let rowHeight: CGFloat = 54
    static let labelWidth: CGFloat = 34
    static let headerHeight: CGFloat = 40
    /// Space between the date header, the period column and the class area.
    static let panelGap: CGFloat = 4

    static func height(periods: Int) -> CGFloat { headerHeight + panelGap + rowHeight * CGFloat(max(periods, 1)) }

    @State private var selection: (column: Int, from: Int, to: Int)?

    var body: some View {
        let periods = book.bell.periods
        let weekdays = (0..<7).map { (term.weekStartDay - 1 + $0) % 7 + 1 }
        let days = weekdays.map { term.dateOf(week: week, isoWeekday: $0) }
        let today = CourseDay.today
        let blocks = buildBlocks(days: days)
        VStack(spacing: 0) {
            PinnedTimetableHeader(pin: headerPin,
                                  limit: Self.rowHeight * CGFloat(max(periods.count, 1) - 1)) {
                HStack(spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                        let isToday = day == today
                        VStack(spacing: 1) {
                            Text(courseWeekdayShort(weekdays[index]))
                                .font(.system(size: 12, weight: isToday ? .bold : .regular))
                            Text(CourseDay.date(day).formatted(.dateTime.month(.defaultDigits).day()))
                                .font(.system(size: 11))
                        }
                        .foregroundStyle(isToday ? CalendarColors.todayRed : Color.primary)
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: Self.headerHeight)
                .background(panelShape.fill(panelFill))
                .padding(.leading, Self.labelWidth + Self.panelGap)
                .padding(.bottom, Self.panelGap)
                // Opaque page colour so rows scrolling underneath don't show through.
                .background(isPixel ? px.track : Color(.systemGroupedBackground))
            }
            .zIndex(1)
            HStack(spacing: Self.panelGap) {
                VStack(spacing: 0) {
                    ForEach(Array(periods.enumerated()), id: \.offset) { index, period in
                        VStack(spacing: 1) {
                            Text(verbatim: "\(index + 1)").font(.system(size: 13, weight: .semibold))
                            Text(minuteText(period.start)).font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                        .frame(width: Self.labelWidth, height: Self.rowHeight)
                    }
                }
                .background(panelShape.fill(panelFill))
                GeometryReader { geo in
                    let colWidth = geo.size.width / 7
                    ZStack(alignment: .topLeading) {
                        // Empty grid: long-press + drag selects periods for a new course while quick drags scroll freely.
                        TimetableLongPressOverlay(
                            onBeganOrChanged: { start, current in
                                handleNewCourseDrag(start: start, current: current, colWidth: colWidth, periods: periods.count)
                            },
                            onEnded: { cancelled in
                                if !cancelled, let s = selection {
                                    path.append(.edit(courseId: nil, weekday: weekdays[s.column], periodStart: s.from, periodEnd: s.to))
                                }
                                selection = nil
                            }
                        )
                        ForEach(Array(periods.indices.dropFirst()), id: \.self) { row in
                            Rectangle()
                                .fill(Color.secondary.opacity(0.15))
                                .frame(height: 0.5)
                                .offset(y: Self.rowHeight * CGFloat(row))
                                .allowsHitTesting(false)
                        }
                        if let selection {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.accentColor.opacity(0.3))
                                .frame(width: colWidth - 2, height: Self.rowHeight * CGFloat(selection.to - selection.from + 1) - 2)
                                .offset(x: colWidth * CGFloat(selection.column) + 1,
                                        y: Self.rowHeight * CGFloat(selection.from - 1) + 1)
                                .allowsHitTesting(false)
                        }
                        ForEach(laidOut(blocks)) { placed in
                            blockView(placed.block)
                                .frame(width: max(colWidth / CGFloat(placed.lanes) - 3, 1),
                                       height: Self.rowHeight * CGFloat(placed.block.last - placed.block.first + 1) - 3)
                                .offset(x: colWidth * CGFloat(placed.block.column) + colWidth / CGFloat(placed.lanes) * CGFloat(placed.lane) + 1.5,
                                        y: Self.rowHeight * CGFloat(placed.block.first - 1) + 1.5)
                        }
                    }
                }
                .frame(height: Self.rowHeight * CGFloat(periods.count))
                .background(panelShape.fill(panelFill))
                .clipShape(panelShape)
            }
        }
    }

    private var panelShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: isPixel ? 0 : 10, style: .continuous)
    }

    private var panelFill: Color { Color.secondary.opacity(0.06) }

    private func buildBlocks(days: [Int64]) -> [GridBlock] {
        let periods = book.bell.periods
        var out: [GridBlock] = []
        for (column, day) in days.enumerated() {
            for occ in courseOccurrences(on: day, events: calendarStore.events, book: book) {
                guard let course = book.course(occ.slot.courseId) else { continue }
                if let termId = course.termId, termId != term.id { continue }
                let range: ClosedRange<Int>
                if occ.slot.usesPeriods {
                    range = occ.slot.periodStart...max(occ.slot.periodStart, occ.slot.periodEnd)
                } else if let r = periodsOverlapping(book.bell, start: CourseDay.minuteOfDay(occ.start), end: CourseDay.minuteOfDay(occ.end)) {
                    range = r
                } else { continue }
                guard range.lowerBound <= periods.count else { continue }
                let tag: String
                switch occ.slot.kind {
                case .regular: tag = ""
                case .rescheduled: tag = String(localized: "Moved")
                case .makeup: tag = String(localized: "Make-up")
                }
                out.append(GridBlock(id: occ.id, column: column, first: range.lowerBound,
                                     last: min(range.upperBound, periods.count), title: course.name,
                                     subtitle: occ.room, color: course.color, occurrence: occ, tag: tag))
            }
            if book.overlayEvents {
                let from = CourseDay.date(day)
                let to = CourseDay.date(day + 1)
                for event in calendarStore.events where event.course == nil && !event.allDay {
                    for occ in EventRecurrence.occurrences(of: event, from: from, to: to) {
                        guard let r = periodsOverlapping(book.bell, start: CourseDay.minuteOfDay(occ.start),
                                                         end: CourseDay.minuteOfDay(occ.end)) else { continue }
                        out.append(GridBlock(id: occ.id, column: column, first: r.lowerBound, last: r.upperBound,
                                             title: event.title, subtitle: "", color: .secondary, occurrence: nil))
                    }
                }
            }
        }
        return out
    }

    private struct Placed: Identifiable {
        let block: GridBlock
        let lane: Int
        let lanes: Int
        var id: String { block.id }
    }

    /// Blocks that overlap in the same column sit side by side.
    private func laidOut(_ blocks: [GridBlock]) -> [Placed] {
        var out: [Placed] = []
        for column in Set(blocks.map(\.column)) {
            var laneEnds: [Int] = []
            var placed: [(GridBlock, Int)] = []
            for b in blocks.filter({ $0.column == column }).sorted(by: { $0.first < $1.first }) {
                if let lane = laneEnds.firstIndex(where: { $0 < b.first }) {
                    laneEnds[lane] = b.last
                    placed.append((b, lane))
                } else {
                    laneEnds.append(b.last)
                    placed.append((b, laneEnds.count - 1))
                }
            }
            let lanes = max(laneEnds.count, 1)
            out += placed.map { Placed(block: $0.0, lane: $0.1, lanes: lanes) }
        }
        return out
    }

    @ViewBuilder
    private func blockView(_ b: GridBlock) -> some View {
        let isLight = b.occurrence != nil && HomeCardPalette.luma(of: b.color) > 0.72
        let ink: Color = b.occurrence == nil ? .secondary : (isLight ? HomeCardPalette.darkInk : .white)
        let content = VStack(alignment: .leading, spacing: 1) {
            if !b.tag.isEmpty {
                Text(b.tag)
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 3)
                    .background(RoundedRectangle(cornerRadius: 3).fill(isLight ? HomeCardPalette.darkInk.opacity(0.12) : Color.white.opacity(0.25)))
            }
            Text(b.title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(3)
            if !b.subtitle.isEmpty {
                Text(b.subtitle)
                    .font(.system(size: 10))
                    .opacity(0.85)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(ink)
        .padding(3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            if isPixel {
                PixelNotchedRect(cell: 2).fill(b.occurrence == nil ? b.color.opacity(0.14) : b.color.opacity(0.85))
            } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(b.occurrence == nil ? b.color.opacity(0.14) : b.color.opacity(0.85))
            }
        }
        .contentShape(Rectangle())

        if let occ = b.occurrence {
            content
                .onTapGesture { path.append(.detail(occ.slot.courseId)) }
                .appContextMenu {
                    Button { path.append(.detail(occ.slot.courseId)) } label: {
                        Label("Course Info", systemImage: "info.circle")
                    }
                    Button { path.append(.reschedule(eventId: occ.event.id, epochDay: occ.day, mode: .cancel)) } label: {
                        Label("Cancel Class", systemImage: "calendar.badge.minus")
                    }
                    Button { path.append(.reschedule(eventId: occ.event.id, epochDay: occ.day, mode: .move)) } label: {
                        Label("Move Class", systemImage: "arrow.triangle.swap")
                    }
                    Button { path.append(.reschedule(eventId: occ.event.id, epochDay: occ.day, mode: .makeup)) } label: {
                        Label("Make-up Class", systemImage: "calendar.badge.plus")
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
        } else {
            content.allowsHitTesting(false)
        }
    }

    private func handleNewCourseDrag(start: CGPoint, current: CGPoint, colWidth: CGFloat, periods: Int) {
        guard periods > 0 else { return }
        let column = min(max(Int(start.x / max(colWidth, 1)), 0), 6)
        let a = min(max(Int(start.y / Self.rowHeight), 0), periods - 1) + 1
        let b = min(max(Int(current.y / Self.rowHeight), 0), periods - 1) + 1
        if selection == nil { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        selection = (column, min(a, b), max(a, b))
    }
}

/// UIKit long-press recognizer that stays passive during quick vertical/horizontal drags so the
/// enclosing `List` and `TabView(.page)` scroll freely, then locks scroll views once a 0.4s
/// long press begins to select a period range.
private struct TimetableLongPressOverlay: UIViewRepresentable {
    var onBeganOrChanged: (_ start: CGPoint, _ current: CGPoint) -> Void
    var onEnded: (_ cancelled: Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onBeganOrChanged: onBeganOrChanged, onEnded: onEnded)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
        press.minimumPressDuration = 0.4
        press.allowableMovement = 10
        press.delaysTouchesBegan = false
        press.delaysTouchesEnded = false
        press.cancelsTouchesInView = true
        press.delegate = context.coordinator
        view.addGestureRecognizer(press)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onBeganOrChanged = onBeganOrChanged
        context.coordinator.onEnded = onEnded
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.restoreScrollViews()
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private struct LockedScroll {
            weak var scrollView: UIScrollView?
            let wasEnabled: Bool
        }

        var onBeganOrChanged: (_ start: CGPoint, _ current: CGPoint) -> Void
        var onEnded: (_ cancelled: Bool) -> Void
        private var startPoint: CGPoint?
        private var lockedScrolls: [LockedScroll] = []

        init(onBeganOrChanged: @escaping (_ start: CGPoint, _ current: CGPoint) -> Void,
             onEnded: @escaping (_ cancelled: Bool) -> Void) {
            self.onBeganOrChanged = onBeganOrChanged
            self.onEnded = onEnded
        }

        @objc func handle(_ recognizer: UILongPressGestureRecognizer) {
            guard let view = recognizer.view else { return }
            let location = recognizer.location(in: view)
            switch recognizer.state {
            case .began:
                lockAncestorScrollViews(from: view)
                startPoint = location
                onBeganOrChanged(location, location)
            case .changed:
                let start = startPoint ?? location
                onBeganOrChanged(start, location)
            case .ended:
                restoreScrollViews()
                startPoint = nil
                onEnded(false)
            case .cancelled, .failed:
                restoreScrollViews()
                startPoint = nil
                onEnded(true)
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let view = gestureRecognizer.view else { return false }
            return !hasDraggingAncestorScrollView(from: view)
        }

        private func hasDraggingAncestorScrollView(from view: UIView) -> Bool {
            var node = view.superview
            while let current = node {
                if let scrollView = current as? UIScrollView, scrollView.isDragging || scrollView.isDecelerating {
                    return true
                }
                node = current.superview
            }
            return false
        }

        private func lockAncestorScrollViews(from view: UIView) {
            restoreScrollViews()
            var node = view.superview
            while let current = node {
                if let scrollView = current as? UIScrollView {
                    lockedScrolls.append(LockedScroll(scrollView: scrollView, wasEnabled: scrollView.isScrollEnabled))
                    scrollView.isScrollEnabled = false
                }
                node = current.superview
            }
        }

        func restoreScrollViews() {
            for entry in lockedScrolls {
                entry.scrollView?.isScrollEnabled = entry.wasEnabled
            }
            lockedScrolls.removeAll()
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // Allow scroll and page pan gestures to win immediately unless the long press has engaged.
            gestureRecognizer.state == .possible
        }
    }
}
