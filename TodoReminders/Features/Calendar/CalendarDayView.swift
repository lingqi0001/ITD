import SwiftUI
import UIKit

/// Day view (port of Android CalendarDayScreen, single-day display): week strip, all-day row
/// and a 24-hour timeline with events as colored blocks and timed reminders.
struct CalendarDayView: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore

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
                    .background(.bar)
                Divider()
            }
            // Android always shows the column title strip above the timeline.
            CalendarAllDayRow(day: day, occurrences: allDayOccurrences, reminders: allDayReminders,
                              countdowns: allDayCountdowns, sheet: $sheet)
            Divider()
            CalendarTimeline(
                day: day,
                occurrences: timedOccurrences,
                reminders: timedReminders,
                countdowns: timedCountdowns,
                sheet: $sheet
            )
            .id(day)
        }
        .navigationTitle(embedded ? "" : day.formatted(.dateTime.month(.wide).year()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !embedded {
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink(value: CalendarRoute.search) {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityLabel(Text("Search"))
                Button {
                    sheet = .newEvent(start: defaultNewStart())
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(Text("New Event"))
            }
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

    var body: some View {
        let week = CalendarDateMath.week(containing: day)
        VStack(spacing: 4) {
            CalendarWeekdayHeader()
            HStack(spacing: 0) {
                ForEach(week, id: \.self) { date in
                    let isToday = Calendar.current.isDateInToday(date)
                    let isSelected = Calendar.current.isDate(date, inSameDayAs: day)
                    Button {
                        withAnimation(.snappy) { day = date }
                    } label: {
                        Text(date.formatted(.dateTime.day()))
                            .font(.system(size: 19, weight: isSelected || isToday ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Color(uiColor: .systemBackground) : (isToday ? CalendarColors.todayRed : Color.primary))
                            .frame(width: 36, height: 36)
                            .background {
                                if isSelected { Circle().fill(isToday ? CalendarColors.todayRed : Color.primary) }
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(date.formatted(date: .complete, time: .omitted)))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 4)
            Text(day.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
                .font(.subheadline)
                .foregroundStyle(.secondary)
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

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Color.clear.frame(width: leading, height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    // Android: the column title ("Sat, Nov 29") over the all-day chips.
                    Text(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 5)
                    ForEach(countdowns) { item in
                        NavigationLink(value: CalendarRoute.countdown(id: item.id)) {
                            CountdownItemRow(item: item, now: Date(), height: 52)
                                .background(item.badgeColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(occurrences) { occ in
                        let color = calendarStore.color(for: occ.event)
                        Button { sheet = .viewEvent(id: occ.event.id) } label: {
                            Text(occ.event.title)
                                .font(.system(size: 15))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(color.opacity(0.2), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
            .frame(height: min(CGFloat(countdowns.count) * 56 + CGFloat(occurrences.count + reminders.count) * 32 + 36,
                               UIScreen.main.bounds.height * 0.3))
        }
    }
}

/// Reminder chip: completion circle in the list color + title.
struct CalendarReminderChip: View {
    @EnvironmentObject private var reminderStore: ReminderStore
    let ref: ReminderRef
    @Binding var sheet: CalendarSheet?
    var showsTime = false

    var body: some View {
        let color = reminderStore.calendarColor(for: ref)
        HStack(spacing: 6) {
            Button {
                reminderStore.toggleCompleted(ref.reminder.id)
            } label: {
                Image(systemName: ref.reminder.completed ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(color)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ref.reminder.completed ? Text("Mark as incomplete") : Text("Mark as completed"))
            Text(ref.reminder.title)
                .font(.footnote.weight(.medium))
                .strikethrough(ref.reminder.completed)
                .foregroundStyle(ref.reminder.completed ? .secondary : .primary)
                .lineLimit(1)
            if showsTime, let due = ref.reminder.dueAt {
                Text(EventLabels.time(due))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { sheet = .viewReminder(id: ref.reminder.id) }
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
            return CalendarTimedBlock(id: "r:" + ref.id, occurrence: nil, reminder: ref, start: start, end: min(start + 30, 1440))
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

struct CalendarTimeline: View {
    enum DragMode: Equatable { case move, resizeStart, resizeEnd }

    static let hourHeight: CGFloat = 60
    static let gutter: CGFloat = 54

    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore

    let day: Date
    let occurrences: [EventOccurrence]
    let reminders: [ReminderRef]
    var countdowns: [CountdownItem] = []
    @Binding var sheet: CalendarSheet?
    /// False when a parent scroll view holds several day columns (Day mode "Multi List").
    var scrolls = true
    /// False for the second column of "Multi List": the first column shows the hour labels.
    var showsHours = true

    @State private var draggingId: String?
    @State private var dragMode: DragMode = .move
    @State private var dragTranslation: CGFloat = 0
    @State private var dragHorizontal: CGFloat = 0
    @State private var timelineWidth: CGFloat = 300

    private var perMinute: CGFloat { Self.hourHeight / 60 }
    private var dragMinutes: Int { Int((dragTranslation / perMinute / 15).rounded()) * 15 }
    private var dragDays: Int {
        guard timelineWidth > 0 else { return 0 }
        return max(-1, min(1, Int((dragHorizontal / timelineWidth).rounded())))
    }

    var body: some View {
        if scrolls {
            ScrollViewReader { proxy in
                ScrollView {
                    timelineContent
                }
                .onAppear {
                    // Android DayTimeline scrolls to 7:00 when it opens.
                    proxy.scrollTo(7, anchor: .top)
                }
            }
        } else {
            timelineContent
        }
    }

    private var leading: CGFloat { showsHours ? Self.gutter : 0 }

    private var timelineContent: some View {
        let originalBlocks = CalendarTimedBlock.layout(day: day, occurrences: occurrences, reminders: reminders, countdowns: countdowns)
        let blocks = originalBlocks.map { adjusted($0) }
        return ZStack(alignment: .topLeading) {
                    hourGrid
                    GeometryReader { geo in
                        let width = max(0, geo.size.width - leading - 6)
                        ZStack(alignment: .topLeading) {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { location in
                                    createEvent(atY: location.y)
                                }
                                // Android DayTimeline: long-pressing an empty slot creates an event there.
                                .gesture(
                                    LongPressGesture(minimumDuration: 0.45)
                                        .sequenced(before: DragGesture(minimumDistance: 0))
                                        .onEnded { value in
                                            guard case .second(true, let drag) = value, let drag else { return }
                                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                            createEvent(atY: drag.location.y)
                                        }
                                )
                            ForEach(blocks) { block in
                                let laneX = width / CGFloat(block.lanes) * CGFloat(block.lane)
                                let moveX = block.id == draggingId && dragMode == .move ? dragHorizontal : 0
                                blockView(block, original: originalBlocks.first { $0.id == block.id } ?? block)
                                    .frame(
                                        width: max(0, width / CGFloat(block.lanes) - 2),
                                        height: max(CGFloat(block.end - block.start) * perMinute - 1, 22)
                                    )
                                    .offset(x: laneX + moveX,
                                            y: CGFloat(block.start) * perMinute)
                            }
                            if Calendar.current.isDateInToday(day) {
                                TimelineView(.everyMinute) { context in
                                    nowLine(context.date)
                                }
                            }
                        }
                        .frame(width: width, height: Self.hourHeight * 24, alignment: .topLeading)
                        .offset(x: leading + 2)
                        .onAppear { timelineWidth = geo.size.width }
                        .onChange(of: geo.size.width) { _, width in timelineWidth = width }
                    }
                    .frame(height: Self.hourHeight * 24)
                }
                .padding(.vertical, 10)
    }

    private func adjusted(_ block: CalendarTimedBlock) -> CalendarTimedBlock {
        guard block.id == draggingId else { return block }
        var result = block
        switch dragMode {
        case .move:
            let delta = min(max(dragMinutes, -block.start), 1440 - block.end)
            result.start = block.start + delta
            result.end = block.end + delta
        case .resizeStart:
            result.start = min(max(block.start + dragMinutes, 0), max(0, block.end - 15))
        case .resizeEnd:
            result.end = max(min(block.end + dragMinutes, 1440), min(block.start + 15, 1440))
        }
        return result
    }

    private var hourGrid: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                HStack(alignment: .top, spacing: 0) {
                    if showsHours {
                        Text(hourLabel(hour))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.leading, 4)
                            .padding(.top, 2)
                            .frame(width: Self.gutter, alignment: .leading)
                    }
                    VStack(spacing: 0) {
                        Rectangle().fill(Color.secondary.opacity(0.22)).frame(height: 0.5)
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: Self.hourHeight)
                .id(hour)
            }
        }
    }

    private func hourLabel(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        return date.formatted(.dateTime.hour())
    }

    private func minuteTime(_ minute: Int) -> String {
        let date = Calendar.current.date(byAdding: .minute, value: minute, to: day) ?? day
        return EventLabels.time(date)
    }

    private func nowLine(_ now: Date) -> some View {
        let minutes = CGFloat(now.timeIntervalSince(day) / 60)
        return HStack(spacing: 0) {
            Circle().fill(CalendarColors.todayRed).frame(width: 8, height: 8)
            Rectangle().fill(CalendarColors.todayRed).frame(height: 1.5)
        }
        .offset(x: -4, y: minutes * perMinute - 4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func blockView(_ block: CalendarTimedBlock, original: CalendarTimedBlock) -> some View {
        if let occ = block.occurrence {
            let color = calendarStore.color(for: occ.event)
            let tall = CGFloat(block.end - block.start) * perMinute >= 44
            let editable = !calendarStore.isReadOnly(occ.event)
            Button { sheet = .viewEvent(id: occ.event.id) } label: {
                eventLabel(occ, block: block, color: color, tall: tall)
                    .background(color.opacity((draggingId == block.id ? 0.42 : 0.20)))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        if draggingId == block.id {
                            RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(color, lineWidth: 2)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(occ.event.title), \(EventLabels.timeRange(occ, on: day))"))
            .gesture(
                LongPressGesture(minimumDuration: 0.45)
                    .sequenced(before: DragGesture(minimumDistance: 0))
                    .onChanged { value in
                        guard editable, case .second(true, let drag) = value else { return }
                        if draggingId != block.id { beginDrag(block, mode: .move) }
                        dragTranslation = drag?.translation.height ?? 0
                        dragHorizontal = drag?.translation.width ?? 0
                    }
                    .onEnded { value in
                        guard editable, case .second(true, _) = value else { return }
                        commitDrag(original)
                        resetDrag()
                    }
            )
            .overlay(alignment: .top) {
                if editable {
                    resizeHandle(color: color) {
                        if draggingId != block.id { beginDrag(block, mode: .resizeStart) }
                    } changed: { dragTranslation = $0 } ended: {
                        commitDrag(original)
                        resetDrag()
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if editable {
                    resizeHandle(color: color) {
                        if draggingId != block.id { beginDrag(block, mode: .resizeEnd) }
                    } changed: { dragTranslation = $0 } ended: {
                        commitDrag(original)
                        resetDrag()
                    }
                }
            }
            if draggingId == block.id {
                Text(momentLabel(block))
                    .font(.caption2.weight(.semibold))
                    .padding(4)
                    .background(.bar, in: Capsule())
                    .offset(y: dragMode == .resizeEnd ? -24 : 4)
                    .allowsHitTesting(false)
                    .zIndex(3)
            }
        } else if let ref = block.reminder {
            CalendarReminderChip(ref: ref, sheet: $sheet, showsTime: true)
                .frame(maxHeight: .infinity, alignment: .top)
                .gesture(
                    LongPressGesture(minimumDuration: 0.45)
                        .sequenced(before: DragGesture(minimumDistance: 0))
                        .onChanged { value in
                            guard case .second(true, let drag) = value else { return }
                            if draggingId != block.id { beginDrag(block, mode: .move) }
                            dragTranslation = drag?.translation.height ?? 0
                            dragHorizontal = drag?.translation.width ?? 0
                        }
                        .onEnded { value in
                            guard case .second(true, _) = value else { return }
                            commitDrag(original)
                            resetDrag()
                        }
                )
        } else if let item = block.countdown {
            NavigationLink(value: CalendarRoute.countdown(id: item.id)) {
                HStack(spacing: 5) {
                    Image(systemName: item.icon).foregroundStyle(item.badgeColor)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.title).font(.caption.weight(.semibold)).lineLimit(1)
                        Text(minuteTime(block.start)).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(item.badgeColor.opacity(0.20), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    /// Android block text: tall blocks show a 13pt title over an 11pt time range, short ones
    /// "9:00  Title" on one line.
    private func eventLabel(_ occ: EventOccurrence, block: CalendarTimedBlock, color: Color, tall: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if tall {
                Text(occ.event.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(draggingId == block.id ? momentLabel(block) : EventLabels.timeRange(occ, on: day))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !occ.event.location.isEmpty {
                    Text(occ.event.location).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                Text("\(draggingId == block.id ? minuteTime(block.start) : EventLabels.time(occ.start))  \(occ.event.title)")
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: tall ? .topLeading : .leading)
        .foregroundStyle(.primary)
    }

    private func resizeHandle(color: Color, onStart: @escaping () -> Void,
                              changed: @escaping (CGFloat) -> Void, ended: @escaping () -> Void) -> some View {
        Capsule()
            .fill(.white)
            .overlay(Capsule().strokeBorder(color, lineWidth: 2))
            .frame(width: 20, height: 6)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle().inset(by: -8))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { onStart(); changed($0.translation.height) }
                .onEnded { _ in ended() })
            .accessibilityLabel(Text("Resize Event"))
    }

    private func momentLabel(_ block: CalendarTimedBlock) -> String {
        switch dragMode {
        case .resizeStart: return minuteTime(block.start)
        case .resizeEnd: return minuteTime(block.end)
        case .move: return "\(minuteTime(block.start)) – \(minuteTime(block.end))"
        }
    }

    private func beginDrag(_ block: CalendarTimedBlock, mode: DragMode) {
        draggingId = block.id
        dragMode = mode
        dragTranslation = 0
        dragHorizontal = 0
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func resetDrag() {
        draggingId = nil
        dragTranslation = 0
        dragHorizontal = 0
    }

    /// Applies a completed long-press move/resize with the same 15-minute snapping as Android.
    private func commitDrag(_ block: CalendarTimedBlock) {
        let delta = dragMinutes
        let dayDelta = dragMode == .move ? dragDays : 0
        guard delta != 0 || dayDelta != 0 else { return }
        if let occ = block.occurrence {
            guard !calendarStore.isReadOnly(occ.event) else { return }
            var event = occ.event
            switch dragMode {
            case .move:
                let clamped = min(max(delta, -block.start), 1440 - block.end)
                event.startAt = event.startAt.addingTimeInterval(TimeInterval(clamped * 60))
                event.endAt = event.endAt.addingTimeInterval(TimeInterval(clamped * 60))
                if !event.isRepeating, dayDelta != 0 {
                    event.startAt = CalendarDateMath.addDays(dayDelta, to: event.startAt)
                    event.endAt = CalendarDateMath.addDays(dayDelta, to: event.endAt)
                }
            case .resizeStart:
                let target = min(max(block.start + delta, 0), max(0, block.end - 15))
                event.startAt = event.startAt.addingTimeInterval(TimeInterval((target - block.start) * 60))
            case .resizeEnd:
                let target = max(min(block.end + delta, 1440), min(block.start + 15, 1440))
                event.endAt = event.endAt.addingTimeInterval(TimeInterval((target - block.end) * 60))
            }
            event.endAt = max(event.endAt, event.startAt)
            calendarStore.saveEvent(event)
        } else if let ref = block.reminder {
            var reminder = ref.reminder
            guard let due = reminder.dueAt else { return }
            let clamped = min(max(delta, -block.start), 1440 - block.end)
            reminder.dueAt = due.addingTimeInterval(TimeInterval(clamped * 60))
            if reminder.repeatRule?.isActive != true, dayDelta != 0 {
                reminder.dueAt = CalendarDateMath.addDays(dayDelta, to: reminder.dueAt ?? due)
            }
            reminderStore.updateReminder(reminder, in: ref.listId)
        }
    }

    /// Double-tap on an empty slot creates an event there, snapped to 15 minutes.
    private func createEvent(atY y: CGFloat) {
        let minute = Int(y / perMinute) / 15 * 15
        let clamped = min(max(minute, 0), 1440 - 60)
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
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(Array(columns.enumerated()), id: \.offset) { index, col in
                                CalendarTimeline(day: col.day, occurrences: col.timed, reminders: col.timedReminders,
                                                 countdowns: col.timedCountdowns, sheet: $sheet,
                                                 scrolls: false, showsHours: index == 0)
                                    .frame(width: index == 0 ? width + CalendarTimeline.gutter : width)
                                    .overlay(alignment: .leading) {
                                        if index > 0 {
                                            Rectangle().fill(Color.secondary.opacity(0.22)).frame(width: 0.5)
                                        }
                                    }
                            }
                        }
                    }
                    .onAppear { proxy.scrollTo(7, anchor: .top) }
                }
            }
        }
        .calendarSheets($sheet)
    }
}
