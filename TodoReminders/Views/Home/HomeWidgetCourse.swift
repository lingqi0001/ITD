import SwiftUI

// Course widget (port of Android HomeWidgetCourse.kt): a state-aware timetable card.
//
// States: in class (name, room, minutes left, end time, progress), upcoming (next class today with its start
// time / minutes until), done for today and no class today (next class day's first class, or a term break),
// and an empty state when there are no courses. Back-to-back meetings of one course merge into one block.
// The surface is the pastel list-card gradient of the current / next course's color.
//
// HomeWidgetContent redraws every minute (TimelineView(.everyMinute)); classes start and end on whole minutes,
// so the state flips on time.

/// One class on the widget: back-to-back meetings of the same course are merged into a single block.
private struct ClassBlock: Identifiable {
    let courseId: String
    let name: String
    let argb: UInt32
    let startAt: Date
    var endAt: Date
    /// 0 when the slot uses custom times instead of periods.
    var periodStart: Int
    var periodEnd: Int
    var room: String

    var id: String { "\(courseId)@\(startAt.timeIntervalSince1970)" }
    var color: Color { Color(argb: argb) }
}

private enum CourseWidgetState {
    case empty
    case inClass(block: ClassBlock, minutesLeft: Int, progress: Double)
    case upcoming(block: ClassBlock, minutesUntil: Int)
    /// Today's classes are over; `day` is the next day with classes (nil if none soon).
    case done(day: Int64?, dayBlocks: [ClassBlock])
    /// No class today (maybe a term break); `day` is the next day with classes.
    case noClass(day: Int64?, dayBlocks: [ClassBlock], breakName: String?)

    var isLive: Bool {
        switch self {
        case .inClass, .upcoming: true
        default: false
        }
    }

    var isNoClass: Bool {
        if case .noClass = self { return true }
        return false
    }

    var isDone: Bool {
        if case .done = self { return true }
        return false
    }

    /// Next class day of the off-day states.
    var offDay: (day: Int64?, blocks: [ClassBlock]) {
        switch self {
        case .done(let day, let blocks): return (day: day, blocks: blocks)
        case .noClass(let day, let blocks, _): return (day: day, blocks: blocks)
        default: return (day: nil, blocks: [])
        }
    }
}

private let defaultCourseArgb: UInt32 = 0xFF34C759
private let mergeGap: TimeInterval = 30 * 60
private let lookaheadDays = 60

private func classBlocks(on day: Int64, events: [CalendarEvent], book: CourseBook) -> [ClassBlock] {
    var out: [ClassBlock] = []
    for o in courseOccurrences(on: day, events: events, book: book) {
        let course = book.course(o.slot.courseId)
        let usesP = o.slot.usesPeriods
        let courseName = course?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let b = ClassBlock(
            courseId: o.slot.courseId,
            name: courseName.isEmpty ? o.event.title : (course?.name ?? o.event.title),
            argb: course?.colorArgb ?? defaultCourseArgb,
            startAt: o.start,
            endAt: o.end,
            periodStart: usesP ? o.slot.periodStart : 0,
            periodEnd: usesP ? o.slot.periodEnd : 0,
            room: o.room
        )
        if var last = out.last, last.courseId == b.courseId,
           b.startAt >= last.endAt.addingTimeInterval(-60),
           b.startAt.timeIntervalSince(last.endAt) <= mergeGap {
            let periods = last.periodStart > 0 && b.periodStart > 0
            let mergedStart = periods ? min(last.periodStart, b.periodStart) : 0
            let mergedEnd = periods ? max(last.periodEnd, b.periodEnd) : 0
            last.endAt = max(last.endAt, b.endAt)
            last.periodStart = mergedStart
            last.periodEnd = mergedEnd
            if last.room.trimmingCharacters(in: .whitespaces).isEmpty { last.room = b.room }
            out[out.count - 1] = last
        } else {
            out.append(b)
        }
    }
    return out
}

private func nextClassDay(after day: Int64, events: [CalendarEvent], book: CourseBook) -> (day: Int64, blocks: [ClassBlock])? {
    var d = day + 1
    for _ in 0..<lookaheadDays {
        let blocks = classBlocks(on: d, events: events, book: book)
        if !blocks.isEmpty { return (d, blocks) }
        d += 1
    }
    return nil
}

/// Class blocks / next class day, memoized per widget data revision (a 60-day scan of every course event).
private func memoBlocks(_ day: Int64, _ data: HomeWidgetData) -> [ClassBlock] {
    data.memo.value("course.blocks.\(day)") { classBlocks(on: day, events: data.events, book: data.courseBook) }
}

private func memoNextDay(_ day: Int64, _ data: HomeWidgetData) -> (day: Int64, blocks: [ClassBlock])? {
    data.memo.value("course.next.\(day)") { nextClassDay(after: day, events: data.events, book: data.courseBook) }
}

private func minutesCeil(_ interval: TimeInterval) -> Int {
    max(Int((interval / 60).rounded(.up)), 0)
}

/// Localized labels for the widget.
private struct CourseTexts {
    let today: Int64

    func time(_ date: Date) -> String { minuteText(CourseDay.minuteOfDay(date)) }
    func range(_ b: ClassBlock) -> String { "\(time(b.startAt))–\(time(b.endAt))" }

    func periodRange(_ b: ClassBlock) -> String {
        b.periodEnd != b.periodStart ? "\(b.periodStart)-\(b.periodEnd)" : "\(b.periodStart)"
    }

    /// "第3-4节" / "P3-4", or the time range for custom-time classes.
    func period(_ b: ClassBlock) -> String {
        guard b.periodStart > 0 else { return range(b) }
        let p = periodRange(b)
        return String(localized: "P\(p)")
    }

    func shortPeriod(_ b: ClassBlock) -> String {
        b.periodStart <= 0 ? time(b.startAt) : periodRange(b)
    }

    func left(_ m: Int) -> String { String(localized: "\(m) min remaining") }
    func leftShort(_ m: Int) -> String { String(localized: "\(m) min left") }
    func ends(_ b: ClassBlock) -> String {
        let t = time(b.endAt)
        return String(localized: "Ends \(t)")
    }
    func starts(_ b: ClassBlock) -> String {
        let t = time(b.startAt)
        return String(localized: "Starts \(t)")
    }
    func inMinutes(_ m: Int) -> String { String(localized: "Class in \(m) min") }
    func upcomingStatus(_ b: ClassBlock, _ m: Int) -> String {
        let s = starts(b)
        return m <= 60 ? String(localized: "\(s) · in \(m) min") : s
    }
    func upcomingPrimary(_ b: ClassBlock, _ m: Int) -> String { m <= 60 ? inMinutes(m) : starts(b) }

    var done: String { String(localized: "Classes done today") }
    var noClass: String { String(localized: "No classes today") }
    var nothingSoon: String { String(localized: "No upcoming classes") }
    var nextLabel: String { String(localized: "Up next") }
    var nowLabel: String { String(localized: "In class") }
    var laterNone: String { String(localized: "No more classes today") }

    func day(_ d: Int64) -> String {
        let diff = d - today
        if diff == 1 { return String(localized: "Tomorrow") }
        if (2...6).contains(diff) { return courseWeekdayShort(CourseDay.isoWeekday(d)) }
        return CourseDay.date(d).formatted(.dateTime.month(.abbreviated).day())
    }

    func withRoom(_ text: String, _ b: ClassBlock) -> String {
        b.room.trimmingCharacters(in: .whitespaces).isEmpty ? text : "\(text) · \(b.room)"
    }

    /// Title of the off-day states.
    func offDayTitle(_ state: CourseWidgetState) -> String {
        switch state {
        case .done: return done
        case .noClass(_, _, let breakName):
            if let breakName { return String(localized: "\(breakName) · no classes") }
            return noClass
        default: return ""
        }
    }
}

private func hasRoom(_ b: ClassBlock) -> Bool { !b.room.trimmingCharacters(in: .whitespaces).isEmpty }

// MARK: - Widget

struct CourseHomeWidget: View {
    let size: HomeCardSize
    let now: Date
    @Environment(\.homeWidgetData) private var data

    var body: some View {
        let book = data.courseBook
        let today = CourseDay.epochDay(now)
        let todayBlocks = memoBlocks(today, data)
        let state = Self.state(book: book, today: today, todayBlocks: todayBlocks, now: now, data: data)
        let tx = CourseTexts(today: today)
        let focus: ClassBlock? = {
            switch state {
            case .inClass(let b, _, _): return b
            case .upcoming(let b, _): return b
            case .done(_, let blocks): return blocks.first
            case .noClass(_, let blocks, _): return blocks.first
            case .empty: return nil
            }
        }()

        HomeWidgetSurface(argb: focus?.argb ?? defaultCourseArgb) {
            if case .empty = state {
                EmptyCourse(size: size)
            } else if size.w == 1 {
                Course1x1(state: state, tx: tx)
            } else if size.h == 1 && size.w < 4 {
                Course2x1(state: state, tx: tx)
            } else if size.h == 1 {
                Course4x1(state: state, tx: tx, todayBlocks: todayBlocks, now: now)
            } else if size.w < 4 {
                Course2x2(state: state, tx: tx, todayBlocks: todayBlocks)
            } else {
                Course4x2(
                    state: state, tx: tx, todayBlocks: todayBlocks, now: now, book: book,
                    nextDay: memoNextDay(today, data)
                )
            }
        }
    }

    private static func state(book: CourseBook, today: Int64, todayBlocks: [ClassBlock], now: Date,
                              data: HomeWidgetData) -> CourseWidgetState {
        guard !book.courses.isEmpty else { return .empty }
        if let current = todayBlocks.first(where: { now >= $0.startAt && now < $0.endAt }) {
            let total = max(current.endAt.timeIntervalSince(current.startAt), 1)
            let progress = min(max(now.timeIntervalSince(current.startAt) / total, 0), 1)
            return .inClass(block: current, minutesLeft: minutesCeil(current.endAt.timeIntervalSince(now)), progress: progress)
        }
        if let next = todayBlocks.first(where: { $0.startAt > now }) {
            return .upcoming(block: next, minutesUntil: minutesCeil(next.startAt.timeIntervalSince(now)))
        }
        let nextDay = memoNextDay(today, data)
        if !todayBlocks.isEmpty {
            return .done(day: nextDay?.day, dayBlocks: nextDay?.blocks ?? [])
        }
        let brk = book.currentTerm?.breaks.first { today >= $0.startEpochDay && today <= $0.endEpochDay }
        let breakName = brk.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        return .noClass(day: nextDay?.day, dayBlocks: nextDay?.blocks ?? [], breakName: breakName)
    }
}

// MARK: - Building blocks

private struct WText: View {
    let text: String
    let size: CGFloat
    var weight: Font.Weight = .regular
    var alpha: Double = 1
    var color: Color? = nil
    var lines: Int = 1
    var align: TextAlignment = .leading
    @Environment(\.homeCardInk) private var ink

    init(_ text: String, _ size: CGFloat, weight: Font.Weight = .regular, alpha: Double = 1,
         color: Color? = nil, lines: Int = 1, align: TextAlignment = .leading) {
        self.text = text
        self.size = size
        self.weight = weight
        self.alpha = alpha
        self.color = color
        self.lines = lines
        self.align = align
    }

    var body: some View {
        let base = color ?? ink.primary
        let adjustedAlpha = (color == nil && ink.isLight && alpha < 1) ? max(alpha - 0.08, 0.55) : alpha
        Text(verbatim: text)
            .font(.system(size: size, weight: weight))
            .foregroundStyle(base.opacity(adjustedAlpha))
            .lineLimit(lines)
            .truncationMode(.tail)
            .multilineTextAlignment(align)
    }
}

/// Big numerals: pixel digits on the pixel skin, otherwise semibold text.
private struct BigNumber: View {
    let text: String
    let size: CGFloat
    let cell: CGFloat
    @Environment(\.isPixel) private var isPixel
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        if isPixel && !text.isEmpty && text.allSatisfy({ PixelDigitGlyphs[$0] != nil }) {
            PixelDigits(text, color: ink.primary, cell: cell).padding(.vertical, 2)
        } else {
            WText(text, size, weight: .semibold)
        }
    }
}

private struct ProgressLine: View {
    let progress: Double
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(ink.track)
                Rectangle().fill(ink.primary).frame(width: g.size.width * min(max(progress, 0), 1))
            }
        }
        .frame(height: 3)
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}

private struct EmptyCourse: View {
    let size: HomeCardSize

    var body: some View {
        VStack(spacing: 2) {
            WText(String(localized: "Add timetable"), size.w == 1 ? 12 : 15, weight: .semibold, lines: 2, align: .center)
            if size.w > 1 {
                WText(String(localized: "Tap to set up your classes"), 12, alpha: 0.8, align: .center)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One row of a class list: color bar, period (or start time), name, room.
private struct ClassRow: View {
    let block: ClassBlock
    let tx: CourseTexts
    let height: CGFloat
    var past = false
    var current = false
    var periodWidth: CGFloat = 44
    var showTime = false
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        let b = block
        GeometryReader { g in
            let hPad: CGFloat = current ? 4 : 0
            // Room takes at most 0.7 / 1.7 of what is left after the bar and period (Android weight 0.7, fill = false).
            let avail = max(g.size.width - hPad * 2 - 3 - 5 - periodWidth - 4, 0)
            HStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(current ? ink.primary : b.color)
                    .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(ink.primary.opacity(ink.isLight ? 0.25 : 0.6), lineWidth: 0.5) }
                    .frame(width: 3, height: max(height - 6, 1))
                Spacer().frame(width: 5)
                WText(showTime ? tx.time(b.startAt) : tx.shortPeriod(b), 11, alpha: 0.8)
                    .frame(width: periodWidth, alignment: .leading)
                WText(b.name, 12, weight: .semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if hasRoom(b) {
                    Spacer().frame(width: 4)
                    WText(b.room, 11, alpha: 0.8, align: .trailing)
                        .frame(maxWidth: avail * 0.7 / 1.7, alignment: .trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, hPad)
            .frame(width: g.size.width, height: height)
            .background {
                if current {
                    RoundedRectangle(cornerRadius: 5).fill(ink.primary.opacity(ink.isLight ? 0.10 : 0.20))
                }
            }
        }
        .frame(height: height)
        .opacity(past ? 0.45 : 1)
    }
}

/// Today's blocks on a time axis, with a "now" marker (4×1).
private struct CourseTimeline: View {
    let blocks: [ClassBlock]
    let now: Date
    let showMarker: Bool
    let dimPast: Bool
    let tx: CourseTexts
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        let start = blocks.map(\.startAt).min() ?? now
        let end = max(blocks.map(\.endAt).max() ?? now, start.addingTimeInterval(0.001))
        let span = end.timeIntervalSince(start)
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .topLeading) {
                ForEach(blocks) { b in
                    let x = w * CGFloat(b.startAt.timeIntervalSince(start) / span)
                    let bw = max(w * CGFloat(b.endAt.timeIntervalSince(b.startAt) / span) - 2, 4)
                    let current = showMarker && now >= b.startAt && now < b.endAt
                    let past = dimPast && now >= b.endAt
                    let idleBlockText: Color = HomeCardPalette.luma(of: b.color) > 0.72 ? HomeCardPalette.darkInk : .white
                    let blockText: Color = current ? b.color : idleBlockText
                    ZStack {
                        RoundedRectangle(cornerRadius: 4).fill(current ? ink.primary : b.color)
                        RoundedRectangle(cornerRadius: 4).strokeBorder(ink.primary.opacity(current ? 1 : 0.55), lineWidth: 1)
                        if bw > 26 {
                            WText(b.name, 10, weight: .semibold, color: blockText)
                                .padding(.horizontal, 3)
                        } else if bw > 12 {
                            WText(tx.shortPeriod(b), 9, color: blockText)
                        }
                    }
                    .frame(width: bw, height: 18)
                    .opacity(past ? 0.45 : 1)
                    .offset(x: x + 1)
                }
                if showMarker && now >= start && now <= end {
                    let x = w * CGFloat(now.timeIntervalSince(start) / span)
                    Rectangle().fill(ink.isLight ? Color.white.opacity(0.6) : Color.black.opacity(0.35)).frame(width: 4, height: 18).offset(x: max(x - 2, 0))
                    Rectangle().fill(ink.primary).frame(width: 2, height: 18).offset(x: max(x - 1, 1))
                }
            }
            .frame(width: w, height: 18, alignment: .topLeading)
        }
        .frame(height: 18)
        .background(ink.primary.opacity(ink.isLight ? 0.10 : 0.14))
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

// MARK: - 1×1

private struct Course1x1: View {
    let state: CourseWidgetState
    let tx: CourseTexts

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch state {
            case .inClass(let b, let minutesLeft, _):
                WText(b.name, 11, weight: .medium, alpha: 0.9)
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 2) {
                    BigNumber(text: "\(minutesLeft)", size: 28, cell: 3)
                    WText(String(localized: "min"), 12, weight: .semibold).padding(.bottom, 3)
                }
                Spacer(minLength: 0)
                WText(tx.ends(b), 11, alpha: 0.9)
            case .upcoming(let b, let minutesUntil):
                WText(minutesUntil <= 60 ? String(localized: "In \(minutesUntil) min") : tx.nextLabel, 11, weight: .medium, alpha: 0.9)
                Spacer(minLength: 0)
                BigNumber(text: tx.time(b.startAt), size: 20, cell: 2)
                Spacer(minLength: 0)
                WText(b.name, 12, weight: .semibold)
            default:
                let off = state.offDay
                if let day = off.day, let first = off.blocks.first {
                    WText(tx.day(day), 11, weight: .medium, alpha: 0.9)
                    Spacer(minLength: 0)
                    BigNumber(text: tx.time(first.startAt), size: 20, cell: 2)
                    Spacer(minLength: 0)
                    WText(first.name, 12, weight: .semibold)
                } else {
                    Spacer(minLength: 0)
                    WText(tx.offDayTitle(state), 12, weight: .semibold, lines: 2)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - 2×1

private struct Course2x1: View {
    let state: CourseWidgetState
    let tx: CourseTexts

    private func detail(_ b: ClassBlock) -> String {
        hasRoom(b) ? "\(b.room) · \(tx.range(b))" : "\(tx.period(b)) · \(tx.range(b))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch state {
            case .inClass(let b, let minutesLeft, let progress):
                WText(b.name, 15, weight: .semibold)
                Spacer(minLength: 0)
                WText(detail(b), 12, alpha: 0.85)
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 3) {
                    WText("\(tx.leftShort(minutesLeft)) · \(tx.ends(b))", 12, weight: .semibold)
                    ProgressLine(progress: progress)
                }
            case .upcoming(let b, let minutesUntil):
                WText(b.name, 15, weight: .semibold)
                Spacer(minLength: 0)
                WText(detail(b), 12, alpha: 0.85)
                Spacer(minLength: 0)
                WText(tx.upcomingStatus(b, minutesUntil), 12, weight: .semibold)
            default:
                let off = state.offDay
                WText(tx.offDayTitle(state), 14, weight: .semibold)
                Spacer(minLength: 0)
                if let day = off.day, let first = off.blocks.first {
                    WText("\(tx.day(day)) \(tx.time(first.startAt)) · \(first.name)", 12, alpha: 0.9)
                    Spacer(minLength: 0)
                    WText(hasRoom(first) ? "\(tx.period(first)) · \(first.room)" : tx.period(first), 12, alpha: 0.75)
                } else {
                    WText(tx.nothingSoon, 12, alpha: 0.85)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - 4×1

private struct Course4x1: View {
    let state: CourseWidgetState
    let tx: CourseTexts
    let todayBlocks: [ClassBlock]
    let now: Date

    private struct Lines {
        var l1 = "", r1 = "", l2 = "", r2 = ""
        var timeline: [ClassBlock] = []
        var marker = false
    }

    private var lines: Lines {
        var out = Lines()
        switch state {
        case .inClass(let b, let minutesLeft, _):
            out.l1 = b.name
            out.r1 = tx.left(minutesLeft)
            out.l2 = hasRoom(b) ? "\(b.room) · \(tx.period(b))" : tx.period(b)
            out.r2 = tx.ends(b)
            out.timeline = todayBlocks
            out.marker = true
        case .upcoming(let b, let minutesUntil):
            out.l1 = b.name
            out.r1 = tx.upcomingPrimary(b, minutesUntil)
            out.l2 = hasRoom(b) ? "\(b.room) · \(tx.period(b))" : tx.period(b)
            out.r2 = tx.range(b)
            out.timeline = todayBlocks
            out.marker = true
        default:
            let off = state.offDay
            out.l1 = tx.offDayTitle(state)
            out.r1 = off.day.map { tx.day($0) } ?? ""
            if let first = off.blocks.first {
                out.l2 = tx.withRoom(first.name, first)
                out.r2 = first.periodStart <= 0 ? tx.range(first) : "\(tx.time(first.startAt)) · \(tx.period(first))"
            } else {
                out.l2 = tx.nothingSoon
                out.r2 = ""
            }
            out.timeline = state.isDone ? todayBlocks : off.blocks
            out.marker = false
        }
        return out
    }

    var body: some View {
        let l = lines
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    WText(l.l1, 15, weight: .semibold).frame(maxWidth: .infinity, alignment: .leading)
                    if !l.r1.isEmpty {
                        Spacer().frame(width: 8)
                        WText(l.r1, 14, weight: .semibold).fixedSize()
                    }
                }
                HStack(spacing: 0) {
                    WText(l.l2, 12, alpha: 0.85).frame(maxWidth: .infinity, alignment: .leading)
                    if !l.r2.isEmpty {
                        Spacer().frame(width: 8)
                        WText(l.r2, 12, alpha: 0.85).fixedSize()
                    }
                }
            }
            Spacer(minLength: 0)
            if !l.timeline.isEmpty {
                CourseTimeline(blocks: l.timeline, now: now, showMarker: l.marker, dimPast: !state.isNoClass, tx: tx)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - 2×2

private struct Course2x2: View {
    let state: CourseWidgetState
    let tx: CourseTexts
    let todayBlocks: [ClassBlock]
    @Environment(\.homeCardInk) private var ink

    private var rest: [ClassBlock] {
        switch state {
        case .inClass(let b, _, _): return todayBlocks.filter { $0.startAt >= b.endAt }
        case .upcoming(let b, _): return todayBlocks.filter { $0.startAt > b.startAt }
        default:
            let off = state.offDay
            return off.day == nil ? [] : Array(off.blocks.dropFirst())
        }
    }

    @ViewBuilder private var focusCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch state {
            case .inClass(let b, let minutesLeft, let progress):
                WText("\(tx.nowLabel) · \(tx.period(b))", 11, weight: .medium, alpha: 0.85)
                WText(b.name, 16, weight: .semibold)
                WText(hasRoom(b) ? b.room : tx.range(b), 12, alpha: 0.9)
                WText("\(tx.leftShort(minutesLeft)) · \(tx.ends(b))", 12, weight: .semibold)
                ProgressLine(progress: progress).padding(.top, 4)
            case .upcoming(let b, let minutesUntil):
                WText("\(tx.nextLabel) · \(tx.period(b))", 11, weight: .medium, alpha: 0.85)
                WText(b.name, 16, weight: .semibold)
                WText(hasRoom(b) ? b.room : tx.range(b), 12, alpha: 0.9)
                WText(tx.upcomingStatus(b, minutesUntil), 12, weight: .semibold)
            default:
                let off = state.offDay
                WText(tx.offDayTitle(state), 11, weight: .medium, alpha: 0.85)
                if let day = off.day, let first = off.blocks.first {
                    WText(first.name, 16, weight: .semibold)
                    WText(hasRoom(first) ? first.room : tx.period(first), 12, alpha: 0.9)
                    WText("\(tx.day(day)) \(tx.starts(first))", 12, weight: .semibold)
                } else {
                    WText(tx.nothingSoon, 15, weight: .semibold, lines: 2)
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(ink.primary.opacity(ink.isLight ? 0.08 : 0.16)))
    }

    var body: some View {
        let rest = self.rest
        VStack(alignment: .leading, spacing: 0) {
            focusCard
            Spacer().frame(height: 6)
            GeometryReader { g in
                let rowH: CGFloat = 18
                let fit = max(Int(g.size.height / rowH), 0)
                if rest.isEmpty {
                    if state.isLive {
                        WText(tx.laterNone, 12, alpha: 0.75)
                            .frame(width: g.size.width, height: g.size.height, alignment: .leading)
                    }
                } else {
                    let shown = rest.count > fit ? Array(rest.prefix(max(fit - 1, 0))) : rest
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(shown) { b in
                            ClassRow(block: b, tx: tx, height: rowH)
                        }
                        if rest.count > shown.count && fit > 0 {
                            let more = rest.count - shown.count
                            WText(String(localized: "+\(more) more classes"), 11, alpha: 0.7)
                                .frame(height: rowH)
                        }
                    }
                    .frame(width: g.size.width, alignment: .leading)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - 4×2

private struct Course4x2: View {
    let state: CourseWidgetState
    let tx: CourseTexts
    let todayBlocks: [ClassBlock]
    let now: Date
    let book: CourseBook
    let nextDay: (day: Int64, blocks: [ClassBlock])?
    @Environment(\.homeCardInk) private var ink

    private var header: String {
        let today = tx.today
        let dayName = courseWeekdayShort(CourseDay.isoWeekday(today))
        if case .noClass(_, _, let breakName) = state, let breakName { return "\(breakName) · \(dayName)" }
        if let term = book.currentTerm {
            let week = term.weekOf(today)
            if (1...max(term.weekCount, 1)).contains(week) {
                return "\(String(localized: "Week \(week)")) · \(dayName)"
            }
        }
        return dayName
    }

    private var status: String {
        switch state {
        case .inClass(let b, let minutesLeft, _): "\(tx.leftShort(minutesLeft)) · \(tx.ends(b))"
        case .upcoming(let b, let minutesUntil): tx.upcomingStatus(b, minutesUntil)
        case .done: tx.done
        case .noClass: tx.noClass
        case .empty: ""
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                WText(header, 14, weight: .semibold).frame(maxWidth: .infinity, alignment: .leading)
                WText(status, 12, weight: .medium, alpha: 0.9)
            }
            if case .inClass(_, _, let progress) = state {
                ProgressLine(progress: progress).padding(.top, 4)
            }
            Spacer().frame(height: 6)
            GeometryReader { g in
                let total = max(g.size.width - 21, 0)
                HStack(spacing: 0) {
                    todayColumn(height: g.size.height)
                        .frame(width: total * 1.6 / 2.6, height: g.size.height, alignment: .topLeading)
                    Spacer().frame(width: 10)
                    Rectangle().fill(ink.divider).frame(width: 1, height: g.size.height)
                    Spacer().frame(width: 10)
                    nextColumn(height: g.size.height)
                        .frame(width: total * 1 / 2.6, height: g.size.height, alignment: .topLeading)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Today's classes from the first one not yet over; the current one is highlighted, past ones dimmed.
    @ViewBuilder private func todayColumn(height: CGFloat) -> some View {
        let rowH: CGFloat = 19
        let fit = max(Int(height / rowH), 1)
        if todayBlocks.isEmpty {
            WText(tx.noClass, 13, alpha: 0.8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            let firstOpen = todayBlocks.firstIndex { $0.endAt > now } ?? todayBlocks.count
            let from = max(min(firstOpen, max(todayBlocks.count - fit, 0)), 0)
            let shown = Array(todayBlocks[from..<min(from + fit, todayBlocks.count)])
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { b in
                    ClassRow(
                        block: b, tx: tx, height: rowH,
                        past: now >= b.endAt,
                        current: now >= b.startAt && now < b.endAt,
                        periodWidth: 34
                    )
                }
            }
        }
    }

    /// The next class day (tomorrow when it has classes).
    @ViewBuilder private func nextColumn(height: CGFloat) -> some View {
        let rowH: CGFloat = 17
        let totalRows = Int(height / rowH)
        VStack(alignment: .leading, spacing: 0) {
            WText(nextDay.map { tx.day($0.day) } ?? String(localized: "Tomorrow"), 12, weight: .semibold, alpha: 0.85)
                .frame(height: rowH)
            if let nextDay {
                let notTomorrow = nextDay.day != tx.today + 1
                if notTomorrow {
                    WText(String(localized: "No classes tomorrow"), 11, alpha: 0.7).frame(height: rowH)
                }
                let fit = max(totalRows - (notTomorrow ? 2 : 1), 0)
                ForEach(Array(nextDay.blocks.prefix(fit))) { b in
                    HStack(spacing: 0) {
                        WText(tx.time(b.startAt), 11, alpha: 0.8).frame(width: 36, alignment: .leading)
                        WText(b.name, 12, weight: .medium).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: rowH)
                }
            } else {
                WText(tx.nothingSoon, 11, alpha: 0.75)
            }
        }
    }
}
