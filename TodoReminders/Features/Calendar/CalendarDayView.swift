import SwiftUI
import UIKit

/// Day view (port of Android CalendarDayScreen, single-day display): week strip, all-day row
/// and a 24-hour timeline with events as colored blocks and timed reminders.
struct CalendarDayView: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @Environment(\.isPixel) private var isPixel

    @State private var day: Date
    @State private var sheet: CalendarSheet?

    /// True when shown as the calendar tab's Day mode: the tab owns the toolbar and the "+".
    private let embedded: Bool

    init(day: Date, embedded: Bool = false) {
        _day = State(initialValue: Calendar.current.startOfDay(for: day))
        self.embedded = embedded
    }

    var body: some View {
        let occurrences = calendarStore.occurrences(on: day)
        let dayEnd = CalendarDateMath.addDays(1, to: day)
        let reminders = reminderStore.calendarReminders(from: day, to: dayEnd)
        let allDayOccurrences = occurrences.filter { $0.event.allDay || ($0.start <= day && $0.end >= dayEnd) }
        let timedOccurrences = occurrences.filter { !($0.event.allDay || ($0.start <= day && $0.end >= dayEnd)) }
        let allDayReminders = reminders.filter { !$0.reminder.timeEnabled }
        let timedReminders = reminders.filter(\.reminder.timeEnabled)
        let countdowns = countdownStore.visibleItems.filter { CountdownStore.occurrence(on: day, of: $0) != nil }
        let allDayCountdowns = countdowns.filter { !$0.reminder.timeEnabled }
        let timedCountdowns = countdowns.filter(\.reminder.timeEnabled)

        VStack(spacing: 0) {
            // Embedded in the calendar tab, which already shows the title and the week strip.
            if !embedded {
                CalendarWeekStrip(day: $day)
                    .background(isPixel ? AnyShapeStyle(Color.clear) : AnyShapeStyle(Material.bar))
                CalendarDivider()
            }
            // Android always shows the column title strip above the timeline.
            CalendarAllDayRow(day: day, occurrences: allDayOccurrences, reminders: allDayReminders,
                              countdowns: allDayCountdowns, sheet: $sheet)
            CalendarDivider()
            CalendarTimeline(
                days: [.init(date: day, occurrences: timedOccurrences, reminders: timedReminders,
                             countdowns: timedCountdowns)],
                sheet: $sheet
            )
            .id(day)
        }
        .calendarPixelBackground(ignoresSafeArea: true)
        .navigationTitle(embedded ? "" : day.formatted(.dateTime.month(.wide).year()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !embedded {
            AppToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink(value: CalendarRoute.search) {
                    Image(systemName: "magnifyingglass")
                }
                .tint(.primary)
                .accessibilityLabel(Text("Search"))
                Button {
                    sheet = .newEvent(start: defaultNewStart())
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(Text("New Event"))
            }
            .pixelHidesGlass()
            ToolbarItemGroup(placement: .bottomBar) {
                Button {
                    withAnimation(.snappy) { day = CalendarDateMath.addDays(-1, to: day) }
                } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel(Text("Previous Day"))
                Button("Today") {
                    withAnimation(.snappy) { day = Calendar.current.startOfDay(for: Date()) }
                }
                Button {
                    withAnimation(.snappy) { day = CalendarDateMath.addDays(1, to: day) }
                } label: {
                    Image(systemName: "chevron.right")
                }
                .accessibilityLabel(Text("Next Day"))
                Spacer()
                Button("Calendars") { sheet = .calendars }
                Spacer()
                Color.clear.frame(width: 44, height: 1)
            }
            .pixelHidesGlass()
        }
        }
        .calendarSheets($sheet)
    }

    /// Next full hour on today, 9:00 on other days.
    private func defaultNewStart() -> Date {
        let cal = Calendar.current
        if cal.isDateInToday(day) {
            let hour = min(23, cal.component(.hour, from: Date()) + 1)
            return cal.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        }
        return cal.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
    }
}

// MARK: - Week strip

/// Seven days of the selected week; swipe to change week, tap to pick a day.
struct CalendarWeekStrip: View {
    @Binding var day: Date
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        let week = CalendarDateMath.week(containing: day)
        VStack(spacing: 4) {
            CalendarWeekdayHeader()
            HStack(spacing: 0) {
                ForEach(week, id: \.self) { date in
                    let isToday = Calendar.current.isDateInToday(date)
                    let isSelected = Calendar.current.isDate(date, inSameDayAs: day)
                    let dayNumber = String(Calendar.current.component(.day, from: date))
                    Button {
                        withAnimation(.snappy) { day = date }
                    } label: {
                        if isPixel {
                            CalendarPixelDayCanvas(progress: isSelected ? 1 : 0,
                                                   number: dayNumber,
                                                   isToday: isToday, hasItems: false)
                                .frame(maxWidth: .infinity)
                                .frame(height: CalendarMetrics.cellHeight)
                                .contentShape(Rectangle())
                        } else {
                            Text(verbatim: dayNumber)
                                .font(.system(size: 19, weight: isSelected || isToday ? .semibold : .regular))
                                .foregroundStyle(isSelected ? Color(uiColor: .systemBackground) : (isToday ? CalendarColors.todayRed : Color.primary))
                                .frame(width: 36, height: 36)
                                .background {
                                    if isSelected { Circle().fill(isToday ? CalendarColors.todayRed : Color.primary) }
                                }
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(date.formatted(date: .complete, time: .omitted)))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 4)
            Group {
                if isPixel {
                    CalendarPixelLabel(day.formatted(.dateTime.weekday(.wide).month(.wide).day().year()),
                                       color: .secondary, fontSize: 15, fit: true)
                        .padding(.horizontal, 12)
                } else {
                    Text(day.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 6)
        }
        .padding(.top, 4)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 30).onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > abs(value.translation.height) else { return }
                withAnimation(.snappy) { day = CalendarDateMath.addDays(dx < 0 ? 7 : -7, to: day) }
            }
        )
    }
}

// MARK: - All-day row

struct CalendarAllDayRow: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore

    var day: Date = Date()
    let occurrences: [EventOccurrence]
    let reminders: [ReminderRef]
    var countdowns: [CountdownItem] = []
    @Binding var sheet: CalendarSheet?
    var leading: CGFloat = CalendarTimeline.gutter
    @Environment(\.isPixel) private var isPixel
    @Environment(\.zoomNamespace) private var zoom

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Color.clear.frame(width: leading, height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    // Android: the column title ("Sat, Nov 29") over the all-day chips.
                    Group {
                        if isPixel {
                            CalendarPixelLabel(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
                                               color: .secondary, fontSize: 13)
                        } else {
                            Text(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 5)
                    ForEach(countdowns) { item in
                        NavigationLink(value: CalendarRoute.countdown(id: item.id)) {
                            if isPixel {
                                DayAllDayCountdownChip(item: item)
                            } else {
                                CalendarCountdownCardContent(item: item, elevatedOnPlain: true)
                            }
                        }
                        .buttonStyle(.plain)
                        .zoomSourceIfAvailable(id: CalendarRoute.countdown(id: item.id), in: zoom, cornerRadius: isPixel ? 0 : 18)
                    }
                    ForEach(occurrences) { occ in
                        let color = calendarStore.color(for: occ.event)
                        Button { sheet = .viewEvent(id: occ.event.id) } label: {
                            Group {
                                if isPixel {
                                    CalendarPixelLabel(occ.event.title, color: .primary, fontSize: 15, fit: true)
                                } else {
                                    Text(occ.event.title)
                                        .font(.system(size: 15))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, isPixel ? 6 : 5)
                            .calendarChipBackground(color: color, opacity: 0.2)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(reminders) { ref in
                        CalendarReminderChip(ref: ref, sheet: $sheet)
                    }
                }
                .padding(.vertical, 4)
                .padding(.trailing, 8)
            }
            .frame(height: min(CGFloat(countdowns.count) * (isPixel ? 32 : 76) + CGFloat(occurrences.count + reminders.count) * 32 + 36,
                               WindowMetrics.height * 0.3))
        }
    }
}

/// Compact pixel chip for an all-day countdown inside the narrow Day/Multi-Day header strip.
private struct DayAllDayCountdownChip: View {
    let item: CountdownItem

    var body: some View {
        let now = Date()
        let phrase = CountdownFormat.rowPhrase(for: item, now: now)
        let badge = item.badgeColor
        HStack(spacing: 6) {
            PixelSymbol(item.icon, color: badge, rows: 7, cell: 1.5)
                .frame(width: 14, height: 14)
            CalendarPixelLabel(item.title, color: .primary, fontSize: 15, fit: true)
            Spacer(minLength: 4)
            CalendarPixelLabel(phrase.unit.isEmpty ? phrase.value : "\(phrase.value)\(phrase.unit)",
                               color: .secondary, fontSize: 12)
                .fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .calendarChipBackground(color: badge, opacity: 0.2)
    }
}

/// Reminder chip: completion circle in the list color + title.
struct CalendarReminderChip: View {
    @EnvironmentObject private var reminderStore: ReminderStore
    let ref: ReminderRef
    @Binding var sheet: CalendarSheet?
    var showsTime = false
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        let color = reminderStore.calendarColor(for: ref)
        HStack(spacing: 6) {
            Button {
                reminderStore.toggleCompleted(ref.reminder.id)
            } label: {
                if isPixel {
                    PixelCheckBox(isOn: ref.reminder.completed,
                                  ring: ref.reminder.completed ? color : Color.secondary.opacity(0.65),
                                  fill: color, cell: 1.25)
                } else {
                    Image(systemName: ref.reminder.completed ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(color)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ref.reminder.completed ? Text("Mark as incomplete") : Text("Mark as completed"))
            if showsTime, let due = ref.reminder.dueAt {
                // The title comes first: the time only shows when both fit (its position already says it).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        titleLabel(fit: false)
                        if isPixel {
                            CalendarPixelLabel(EventLabels.time(due), color: .secondary, fontSize: 11)
                        } else {
                            Text(EventLabels.time(due))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    titleLabel(fit: true)
                }
            } else {
                titleLabel(fit: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, isPixel ? 6 : 5)
        .calendarChipBackground(color: color, opacity: 0.15)
        .contentShape(Rectangle())
        .onTapGesture { sheet = .viewReminder(id: ref.reminder.id) }
    }

    @ViewBuilder
    private func titleLabel(fit: Bool) -> some View {
        if isPixel {
            CalendarPixelLabel(ref.reminder.title,
                               color: ref.reminder.completed ? .secondary : .primary, fontSize: 15, fit: fit)
        } else {
            Text(ref.reminder.title)
                .font(.footnote.weight(.medium))
                .strikethrough(ref.reminder.completed)
                .foregroundStyle(ref.reminder.completed ? .secondary : .primary)
                .lineLimit(1)
        }
    }
}

// MARK: - Timeline

/// One positioned block of the timeline (port of Android TimedBlock).
struct CalendarTimedBlock: Identifiable {
    let id: String
    let occurrence: EventOccurrence?
    let reminder: ReminderRef?
    /// Minutes since the start of the day.
    var start: Int
    var end: Int
    var lane: Int = 0
    var lanes: Int = 1
    var countdown: CountdownItem? = nil

    /// Lane layout: each block takes the first lane free at its start; overlapping blocks share the width.
    static func layout(day: Date, occurrences: [EventOccurrence], reminders: [ReminderRef], countdowns: [CountdownItem] = []) -> [CalendarTimedBlock] {
        let dayEnd = CalendarDateMath.addDays(1, to: day)
        func minutes(_ d: Date) -> Int { Int((d.timeIntervalSince(day) / 60).rounded(.down)) }
        var raw: [CalendarTimedBlock] = occurrences.map { occ -> CalendarTimedBlock in
            let s = occ.start <= day ? 0 : minutes(occ.start)
            let e = occ.end >= dayEnd ? 1440 : minutes(occ.end)
            let start = min(max(s, 0), 1439)
            return CalendarTimedBlock(id: "e:" + occ.id, occurrence: occ, reminder: nil, start: start, end: min(max(e, start + 1), 1440))
        }
        raw += reminders.compactMap { ref -> CalendarTimedBlock? in
            guard let due = ref.reminder.dueAt else { return nil }
            let start = min(max(minutes(due), 0), 1439)
            return CalendarTimedBlock(id: "r:" + ref.listId + ":" + ref.id, occurrence: nil, reminder: ref, start: start, end: min(start + 30, 1440))
        }
        raw += countdowns.compactMap { item -> CalendarTimedBlock? in
            guard let target = CountdownStore.occurrence(on: day, of: item) else { return nil }
            let start = min(max(minutes(target), 0), 1439)
            return CalendarTimedBlock(id: "c:" + item.id, occurrence: nil, reminder: nil,
                                      start: start, end: min(start + 30, 1440), countdown: item)
        }
        raw.sort { $0.start != $1.start ? $0.start < $1.start : $0.end > $1.end }

        var laneEnds: [Int] = []
        for i in raw.indices {
            if let free = laneEnds.firstIndex(where: { $0 <= raw[i].start }) {
                laneEnds[free] = raw[i].end
                raw[i].lane = free
            } else {
                laneEnds.append(raw[i].end)
                raw[i].lane = laneEnds.count - 1
            }
        }
        for i in raw.indices {
            let overlapping = raw.filter { $0.start < raw[i].end && $0.end > raw[i].start }
            raw[i].lanes = (overlapping.map(\.lane).max() ?? 0) + 1
        }
        return raw
    }
}

private struct CalendarTimeline: View {
    struct Day {
        let date: Date
        let occurrences: [EventOccurrence]
        let reminders: [ReminderRef]
        let countdowns: [CountdownItem]
    }

    private enum DragMode { case move, resizeStart, resizeEnd }

    private struct BlockID: Hashable {
        let column: Int
        let item: String
    }

    private struct PositionedBlock: Identifiable {
        let column: Int
        let block: CalendarTimedBlock

        var id: BlockID { BlockID(column: column, item: block.id) }
    }

    private struct DragPreview {
        let id: BlockID
        let mode: DragMode
        let translation: CGSize
    }

    static let gutter: CGFloat = 54
    private static let hourHeight: CGFloat = 60
    private static let perMinute = hourHeight / 60
    private static let snapMinutes = 15
    private static let dayMinutes = 1440

    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore

    let days: [Day]
    @Binding var sheet: CalendarSheet?
    @Environment(\.isPixel) private var isPixel
    @Environment(\.zoomNamespace) private var zoom

    @Namespace private var timelineSpace
    @State private var selected: BlockID?
    @GestureState private var drag: DragPreview?

    var body: some View {
        let blocks = days.enumerated().flatMap { index, day in
            CalendarTimedBlock.layout(day: day.date, occurrences: day.occurrences,
                                      reminders: day.reminders, countdowns: day.countdowns)
                .map { PositionedBlock(column: index, block: $0) }
        }
        ScrollViewReader { proxy in
            ScrollView {
                hourGrid
                    .overlay(alignment: .topLeading) {
                        GeometryReader { geometry in
                            let width = max(0, geometry.size.width - Self.gutter) / CGFloat(max(1, days.count))
                            timelineLayer(blocks, columnWidth: width)
                        }
                    }
                    .coordinateSpace(name: timelineSpace)
                    .padding(.vertical, 10)
            }
            .onAppear { proxy.scrollTo(7, anchor: .top) }
        }
    }

    private var hourGrid: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                HStack(alignment: .top, spacing: 0) {
                    if isPixel {
                        CalendarPixelLabel(minuteTime(hour * 60), color: .secondary, fontSize: 11)
                            .padding(.leading, 4)
                            .padding(.top, 2)
                            .frame(width: Self.gutter, alignment: .leading)
                        PixelDottedRule(color: Color.secondary.opacity(0.35))
                    } else {
                        Text(minuteTime(hour * 60))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.leading, 4)
                            .padding(.top, 2)
                            .frame(width: Self.gutter, alignment: .leading)
                        Rectangle().fill(Color.secondary.opacity(0.22)).frame(height: 0.5)
                    }
                }
                .frame(height: Self.hourHeight, alignment: .top)
                .id(hour)
            }
        }
    }

    private func timelineLayer(_ blocks: [PositionedBlock], columnWidth: CGFloat) -> some View {
        let height = Self.hourHeight * 24
        return ZStack(alignment: .topLeading) {
            ForEach(days.indices, id: \.self) { index in
                let day = days[index].date
                Color.clear
                    .frame(width: columnWidth, height: height)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { location in createEvent(on: day, atY: location.y) }
                    .onTapGesture { selected = nil }
                    .gesture(
                        LongPressGesture(minimumDuration: 0.45)
                            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(timelineSpace)))
                            .onEnded { value in
                                guard case .second(true, let touch?) = value else { return }
                                createEvent(on: day, atY: touch.startLocation.y)
                            }
                    )
                    .overlay(alignment: .leading) {
                        if index > 0 {
                            Rectangle().fill(Color.secondary.opacity(0.22)).frame(width: 0.5)
                                .allowsHitTesting(false)
                        }
                    }
                    .offset(x: Self.gutter + CGFloat(index) * columnWidth)
            }

            ForEach(blocks) { item in
                let preview = drag?.id == item.id ? drag : nil
                let target = adjusted(item, for: preview, columnWidth: columnWidth)
                let laneWidth = columnWidth / CGFloat(target.block.lanes)
                blockView(item, displayed: target.block, preview: preview, columnWidth: columnWidth)
                    .frame(width: max(0, laneWidth - 4),
                           height: max(CGFloat(target.block.end - target.block.start) * Self.perMinute, 24))
                    .offset(x: Self.gutter + CGFloat(target.column) * columnWidth + CGFloat(target.block.lane) * laneWidth + 2,
                            y: CGFloat(target.block.start) * Self.perMinute)
                    .zIndex(selected == item.id ? 2 : 1)
            }

            if days.contains(where: { Calendar.current.isDateInToday($0.date) }) {
                TimelineView(.everyMinute) { context in
                    let parts = Calendar.current.dateComponents([.hour, .minute], from: context.date)
                    let minutes = CGFloat((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
                    HStack(spacing: 0) {
                        Circle().fill(CalendarColors.todayRed).frame(width: 8, height: 8)
                        Rectangle().fill(CalendarColors.todayRed).frame(height: 1.5)
                    }
                    .frame(width: columnWidth * CGFloat(days.count) + 4)
                    .offset(x: Self.gutter - 4, y: minutes * Self.perMinute - 4)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .zIndex(3)
            }
        }
    }

    @ViewBuilder
    private func blockView(_ item: PositionedBlock, displayed block: CalendarTimedBlock,
                           preview: DragPreview?, columnWidth: CGFloat) -> some View {
        let day = days[item.column].date
        if let occurrence = block.occurrence {
            let event = occurrence.event
            let color = calendarStore.color(for: event)
            let editable = !calendarStore.isReadOnly(event)
            let isSelected = selected == item.id
            let span = EventRecurrence.spanDays(event)
            movable(item, enabled: editable, columnWidth: columnWidth) {
                Button {
                    selected = nil
                    sheet = .viewEvent(id: event.id)
                } label: {
                    eventLabel(occurrence, displayed: block, on: day, mode: preview?.mode)
                        .calendarBlockBackground(color: color, selected: isSelected)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("\(event.title), \(EventLabels.timeRange(occurrence, on: day))"))
            }
            .overlay(alignment: .topTrailing) {
                if isSelected && editable && (event.isRepeating || day == span.start) {
                    resizeHandle(item, mode: .resizeStart, color: color, columnWidth: columnWidth)
                        .offset(x: 4, y: -5)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if isSelected && editable && (event.isRepeating || day == span.end) {
                    resizeHandle(item, mode: .resizeEnd, color: color, columnWidth: columnWidth)
                        .offset(x: -4, y: 5)
                }
            }
        } else if let ref = block.reminder {
            movable(item, enabled: true, columnWidth: columnWidth) {
                CalendarReminderChip(ref: ref, sheet: $sheet, showsTime: preview == nil)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .overlay(alignment: .topTrailing) {
                        if preview != nil {
                            Group {
                                if isPixel {
                                    CalendarPixelLabel(minuteTime(block.start), color: .primary, fontSize: 12)
                                } else {
                                    Text(minuteTime(block.start)).font(.caption2.weight(.semibold))
                                }
                            }
                            .padding(4)
                            .pixelAwareBackground(.bar, in: isPixel ? AnyShape(Rectangle()) : AnyShape(Capsule()))
                            .allowsHitTesting(false)
                        }
                    }
            }
        } else if let countdown = block.countdown {
            NavigationLink(value: CalendarRoute.countdown(id: countdown.id)) {
                HStack(spacing: 5) {
                    Group {
                        if let subject = SubjectIcon.named(countdown.icon) {
                            SubjectGlyph(icon: subject).frame(width: 16, height: 16)
                        } else {
                            Image(systemName: countdown.icon)
                        }
                    }.foregroundStyle(countdown.badgeColor)
                    VStack(alignment: .leading, spacing: 0) {
                        if isPixel {
                            CalendarPixelLabel(countdown.title, color: .primary, fontSize: 13, fit: true)
                            CalendarPixelLabel(minuteTime(block.start), color: .secondary, fontSize: 11)
                        } else {
                            Text(countdown.title).font(.caption.weight(.semibold)).lineLimit(1)
                            Text(minuteTime(block.start)).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .calendarChipBackground(color: countdown.badgeColor, opacity: 0.20)
            }
            .buttonStyle(.plain)
            .zoomSourceIfAvailable(id: CalendarRoute.countdown(id: countdown.id), in: zoom, cornerRadius: 8)
        }
    }

    private func eventLabel(_ occurrence: EventOccurrence, displayed block: CalendarTimedBlock,
                            on day: Date, mode: DragMode?) -> some View {
        let title = occurrence.event.title
        let tall = block.end - block.start >= 44
        return ZStack(alignment: mode == .resizeEnd ? .bottomTrailing : .topLeading) {
            if let mode {
                if tall {
                    blockText(title, size: 13, weight: .medium)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
                blockText(editTime(block, mode: mode), size: 12, weight: .semibold)
            } else if tall {
                VStack(alignment: .leading, spacing: 1) {
                    blockText(title, size: 13, weight: .medium)
                    blockText(EventLabels.timeRange(occurrence, on: day), size: 11, secondary: true)
                    if !occurrence.event.location.isEmpty {
                        blockText(occurrence.event.location, size: 11, secondary: true)
                    }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    blockText("\(minuteTime(block.start))  \(title)", size: 13, weight: .medium, fit: false)
                    blockText(title, size: 13, weight: .medium)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: mode == .resizeEnd ? .bottomTrailing : (tall || mode != nil ? .topLeading : .leading))
        .foregroundStyle(.primary)
    }

    /// One line of block text: system text normally, bitmap text in the pixel skin (Android `CalendarPixelLabel`).
    @ViewBuilder
    private func blockText(_ string: String, size: CGFloat, weight: Font.Weight = .regular,
                           secondary: Bool = false, fit: Bool = true) -> some View {
        if isPixel {
            CalendarPixelLabel(string, color: secondary ? .secondary : .primary, fontSize: size, fit: fit)
        } else if secondary {
            Text(string).font(.system(size: size, weight: weight)).foregroundStyle(.secondary).lineLimit(1)
        } else {
            Text(string).font(.system(size: size, weight: weight)).lineLimit(1)
        }
    }

    @ViewBuilder
    private func movable<Content: View>(_ item: PositionedBlock, enabled: Bool, columnWidth: CGFloat,
                                        @ViewBuilder content: () -> Content) -> some View {
        if enabled {
            content()
                .gesture(
                    LongPressGesture(minimumDuration: 0.45)
                        .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(timelineSpace)))
                        .updating($drag) { value, state, _ in
                            guard case .second(true, let motion) = value else { return }
                            state = DragPreview(id: item.id, mode: .move, translation: motion?.translation ?? .zero)
                        }
                        .onChanged { value in
                            guard case .second(true, _) = value else { return }
                            select(item.id)
                        }
                        .onEnded { value in
                            switch value {
                            case .first(true):
                                select(item.id)
                            case .second(true, let motion):
                                select(item.id)
                                finish(item, mode: .move, translation: motion?.translation ?? .zero, columnWidth: columnWidth)
                            default:
                                break
                            }
                        }
                )
        } else {
            content()
        }
    }

    private func resizeHandle(_ item: PositionedBlock, mode: DragMode, color: Color, columnWidth: CGFloat) -> some View {
        Circle()
            .fill(.white)
            .overlay(Circle().strokeBorder(color, lineWidth: 2))
            .frame(width: 11, height: 11)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named(timelineSpace))
                    .updating($drag) { motion, state, _ in
                        state = DragPreview(id: item.id, mode: mode, translation: motion.translation)
                    }
                    .onEnded { motion in
                        finish(item, mode: mode, translation: motion.translation, columnWidth: columnWidth)
                    }
            )
            .accessibilityLabel(mode == .resizeStart ? Text("Resize Start") : Text("Resize End"))
    }

    private func select(_ id: BlockID) {
        guard selected != id else { return }
        selected = id
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func adjusted(_ item: PositionedBlock, for preview: DragPreview?, columnWidth: CGFloat) -> PositionedBlock {
        guard let preview else { return item }
        var block = item.block
        var column = item.column
        let delta = Int((preview.translation.height / Self.perMinute / CGFloat(Self.snapMinutes)).rounded()) * Self.snapMinutes
        switch preview.mode {
        case .move:
            let minutes = min(max(delta, -block.start), Self.dayMinutes - block.end)
            block.start += minutes
            block.end += minutes
            let isRepeating = block.occurrence?.event.isRepeating == true || block.reminder?.reminder.repeatRule?.isActive == true
            if !isRepeating && columnWidth > 0 {
                let shift = Int((preview.translation.width / columnWidth).rounded())
                column = min(max(item.column + shift, 0), days.count - 1)
            }
        case .resizeStart:
            if delta != 0 {
                block.start = min(max(block.start + delta, 0), max(0, block.end - Self.snapMinutes))
            }
        case .resizeEnd:
            if delta != 0 {
                block.end = max(min(block.end + delta, Self.dayMinutes), min(block.start + Self.snapMinutes, Self.dayMinutes))
            }
        }
        return PositionedBlock(column: column, block: block)
    }

    private func finish(_ item: PositionedBlock, mode: DragMode, translation: CGSize, columnWidth: CGFloat) {
        let preview = DragPreview(id: item.id, mode: mode, translation: translation)
        let target = adjusted(item, for: preview, columnWidth: columnWidth)
        let startDelta = target.block.start - item.block.start
        let endDelta = target.block.end - item.block.end
        let dayDelta = target.column - item.column
        guard startDelta != 0 || endDelta != 0 || dayDelta != 0 else { return }

        func shift(_ date: Date, minutes: Int) -> Date {
            let adjustedTime = date.addingTimeInterval(TimeInterval(minutes * 60))
            return dayDelta == 0 ? adjustedTime : CalendarDateMath.addDays(dayDelta, to: adjustedTime)
        }

        if let occurrence = item.block.occurrence {
            guard var event = calendarStore.event(id: occurrence.event.id), !calendarStore.isReadOnly(event) else { return }
            event.startAt = shift(event.startAt, minutes: startDelta)
            event.endAt = max(event.startAt, shift(event.endAt, minutes: endDelta))
            let edited = EventOccurrence(event: event, start: shift(occurrence.start, minutes: startDelta),
                                         end: shift(occurrence.end, minutes: endDelta))
            selected = BlockID(column: target.column, item: "e:" + edited.id)
            calendarStore.saveEvent(event)
        } else if let id = item.block.reminder?.reminder.id,
                  let ref = reminderStore.reminder(id: id), let due = ref.reminder.dueAt {
            var reminder = ref.reminder
            reminder.dueAt = shift(due, minutes: startDelta)
            selected = BlockID(column: target.column, item: item.block.id)
            reminderStore.updateReminder(reminder, in: ref.listId)
        }
    }

    private func editTime(_ block: CalendarTimedBlock, mode: DragMode) -> String {
        switch mode {
        case .move: "\(minuteTime(block.start)) – \(minuteTime(block.end))"
        case .resizeStart: minuteTime(block.start)
        case .resizeEnd: minuteTime(block.end)
        }
    }

    private func minuteTime(_ minute: Int) -> String {
        let calendar = Calendar(identifier: .gregorian)
        // Use a reference day so the label does not depend on the date being edited.
        let components = DateComponents(year: 2001, month: 1, day: 15, hour: (minute / 60) % 24, minute: minute % 60)
        let date = calendar.date(from: components) ?? .now
        return EventLabels.time(date)
    }

    private func createEvent(on day: Date, atY y: CGFloat) {
        selected = nil
        let minute = Int(y / Self.perMinute) / Self.snapMinutes * Self.snapMinutes
        let clamped = min(max(minute, 0), Self.dayMinutes - 60)
        let start = Calendar.current.date(byAdding: .minute, value: clamped, to: day) ?? day
        sheet = .newEvent(start: start)
    }
}

#Preview {
    NavigationStack {
        CalendarDayView(day: Date())
    }
    .environmentObject(CalendarStore(preview: true))
    .environmentObject(ReminderStore())
    .environmentObject(CountdownStore())
    .environmentObject(TimerStore())
}

// MARK: - Multi-day columns

/// Android Day mode "Multi List": the selected day and the next one side by side, sharing one
/// hour gutter and one vertical scroll.
struct CalendarMultiDayView: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore

    let day: Date
    var dayCount = 2
    @State private var sheet: CalendarSheet?

    private struct Column {
        let day: Date
        let allDay: [EventOccurrence]
        let timed: [EventOccurrence]
        let allDayReminders: [ReminderRef]
        let timedReminders: [ReminderRef]
        let allDayCountdowns: [CountdownItem]
        let timedCountdowns: [CountdownItem]
    }

    private func column(_ offset: Int) -> Column {
        let start = CalendarDateMath.addDays(offset, to: Calendar.current.startOfDay(for: day))
        let end = CalendarDateMath.addDays(1, to: start)
        let occurrences = calendarStore.occurrences(on: start)
        let isAllDay: (EventOccurrence) -> Bool = { $0.event.allDay || ($0.start <= start && $0.end >= end) }
        let reminders = reminderStore.calendarReminders(from: start, to: end)
        let countdowns = countdownStore.visibleItems.filter { CountdownStore.occurrence(on: start, of: $0) != nil }
        return Column(
            day: start,
            allDay: occurrences.filter(isAllDay),
            timed: occurrences.filter { !isAllDay($0) },
            allDayReminders: reminders.filter { !$0.reminder.timeEnabled },
            timedReminders: reminders.filter(\.reminder.timeEnabled),
            allDayCountdowns: countdowns.filter { !$0.reminder.timeEnabled },
            timedCountdowns: countdowns.filter(\.reminder.timeEnabled)
        )
    }

    var body: some View {
        let columns = (0..<dayCount).map { column($0) }
        GeometryReader { geo in
            // Every column gets the same event width; the first one also carries the hour labels.
            let width = max(0, (geo.size.width - CalendarTimeline.gutter) / CGFloat(max(1, dayCount)))
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(columns.enumerated()), id: \.offset) { index, col in
                        CalendarAllDayRow(day: col.day, occurrences: col.allDay, reminders: col.allDayReminders,
                                          countdowns: col.allDayCountdowns, sheet: $sheet,
                                          leading: index == 0 ? CalendarTimeline.gutter : 0)
                            .frame(width: index == 0 ? width + CalendarTimeline.gutter : width)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                CalendarDivider()
                CalendarTimeline(days: columns.map { column in
                    .init(date: column.day, occurrences: column.timed, reminders: column.timedReminders,
                          countdowns: column.timedCountdowns)
                }, sheet: $sheet)
            }
        }
        .calendarSheets($sheet)
    }
}
