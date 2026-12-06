import Foundation
import SwiftUI

// Port of Android CourseModels.kt. Courses live in a "course book" (terms, bell schedule, course
// metadata); every class time is an ordinary calendar event whose `course` field carries the slot,
// so the calendar, sync and backups see classes like any other event. JSON keys match Android.

// MARK: - Model

/// One numbered class period ("第 3 节"); minutes are minutes of the day.
struct BellPeriod: Equatable, Hashable {
    var start: Int
    var end: Int
}

struct BellSchedule: Equatable {
    var periods: [BellPeriod] = BellGenerator().build()

    func startOf(_ period: Int) -> Int? { periods.indices.contains(period - 1) ? periods[period - 1].start : nil }
    func endOf(_ period: Int) -> Int? { periods.indices.contains(period - 1) ? periods[period - 1].end : nil }
}

/// Parameters of the one-tap bell schedule generator.
struct BellGenerator: Equatable {
    var count = 12
    var firstStart = 8 * 60
    var classMinutes = 45
    var breakMinutes = 10
    /// Period after which the lunch break starts (0 = none).
    var lunchAfter = 4
    var afternoonStart = 14 * 60
    /// Period after which the dinner break starts (0 = none).
    var dinnerAfter = 8
    var eveningStart = 19 * 60

    func build() -> [BellPeriod] {
        var out: [BellPeriod] = []
        var cursor = firstStart
        for index in 1...min(max(count, 1), 20) {
            if index == lunchAfter + 1 && lunchAfter > 0 { cursor = max(cursor, afternoonStart) }
            if index == dinnerAfter + 1 && dinnerAfter > 0 { cursor = max(cursor, eveningStart) }
            let end = min(cursor + classMinutes, 24 * 60 - 1)
            out.append(BellPeriod(start: min(cursor, 24 * 60 - 2), end: end))
            cursor = end + breakMinutes
        }
        return out
    }
}

struct TermBreak: Equatable, Hashable {
    var startEpochDay: Int64
    var endEpochDay: Int64
    var name: String = ""
}

/// Days are epoch days of local dates (days since 1970-01-01).
enum CourseDay {
    static func epochDay(_ date: Date) -> Int64 { RepeatEngine.epochDay(for: date, in: .current) }
    static func date(_ epochDay: Int64) -> Date { RepeatEngine.date(fromEpochDay: epochDay, in: .current) }
    static var today: Int64 { epochDay(Date()) }

    /// ISO weekday (1 = Monday … 7 = Sunday). 1970-01-01 was a Thursday.
    static func isoWeekday(_ epochDay: Int64) -> Int {
        Int(((epochDay + 3) % 7 + 7) % 7) + 1
    }

    /// Start of `epochDay` plus `minute` minutes of local time (DST-safe).
    static func time(_ epochDay: Int64, minute: Int) -> Date {
        let day = date(epochDay)
        let clamped = min(max(minute, 0), 24 * 60 - 1)
        return Calendar.current.date(bySettingHour: clamped / 60, minute: clamped % 60, second: 0, of: day) ?? day
    }

    static func minuteOfDay(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// "Mon, Dec 1" / "12月1日 周一".
    static func label(_ epochDay: Int64) -> String {
        date(epochDay).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

struct CourseTerm: Identifiable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    /// Any day of the first teaching week; weeks are aligned to `weekStartDay`.
    var startEpochDay: Int64
    var weekCount: Int = 20
    /// ISO day of week the week starts on (1 = Monday, 7 = Sunday).
    var weekStartDay: Int = 1
    var breaks: [TermBreak] = []

    var firstWeekStart: Int64 {
        let back = (CourseDay.isoWeekday(startEpochDay) - weekStartDay + 7) % 7
        return startEpochDay - Int64(back)
    }

    /// Teaching week of `day` (1-based); may be ≤ 0 before term or > weekCount after.
    func weekOf(_ day: Int64) -> Int {
        let diff = day - firstWeekStart
        let floorDiv = diff >= 0 ? diff / 7 : -((-diff + 6) / 7)
        return Int(floorDiv) + 1
    }

    func dateOf(week: Int, isoWeekday: Int) -> Int64 {
        let offset = (isoWeekday - weekStartDay + 7) % 7
        return firstWeekStart + Int64((week - 1) * 7 + offset)
    }

    func isBreak(_ day: Int64) -> Bool {
        breaks.contains { day >= $0.startEpochDay && day <= $0.endEpochDay }
    }

    var lastDay: Int64 { firstWeekStart + Int64(weekCount * 7 - 1) }
}

enum WeekPattern: String, CaseIterable {
    case all, odd, even

    func matches(_ week: Int) -> Bool {
        switch self {
        case .all: true
        case .odd: week % 2 == 1
        case .even: week % 2 == 0
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .all: "Every week"
        case .odd: "Odd weeks"
        case .even: "Even weeks"
        }
    }
}

enum CourseSlotKind: String {
    case regular, rescheduled, makeup
}

/// A different classroom for some teaching weeks ("第 9–16 周在 B 楼 203").
struct RoomRule: Equatable, Hashable {
    var weeks: Set<Int>
    var building: String
    var room: String
}

/// Course data carried by a calendar event. A regular slot is a repeating event (weekly or
/// biweekly between its first and last teaching week); rescheduled and make-up classes are one-off events.
struct CourseSlot: Equatable, Hashable {
    var courseId: String
    var weekday: Int
    /// First and last period; 0 means the slot uses customStart/customEnd instead.
    var periodStart = 1
    var periodEnd = 2
    var customStart = 8 * 60
    var customEnd = 9 * 60 + 35
    var weekPattern: WeekPattern = .all
    var startWeek = 1
    var endWeek = 16
    var building = ""
    var room = ""
    var roomRules: [RoomRule] = []
    /// Epoch days of cancelled classes (停课, and the original date of a rescheduled class).
    var cancelled: Set<Int64> = []
    var kind: CourseSlotKind = .regular
    /// For a rescheduled class: the event and date it replaces.
    var originEventId: String? = nil
    var originEpochDay: Int64? = nil
    /// Nil means every matching week; otherwise only these weeks meet.
    var specificWeeks: Set<Int>? = nil

    var usesPeriods: Bool { periodStart > 0 && periodEnd >= periodStart }

    func roomFor(_ week: Int?) -> String {
        let rule = week.flatMap { w in roomRules.first { $0.weeks.contains(w) } }
        // Blank fields in a rule mean "same as usual".
        let b = rule.map(\.building).flatMap { $0.isBlank ? nil : $0 } ?? building
        let r = rule.map(\.room).flatMap { $0.isBlank ? nil : $0 } ?? room
        return formatRoom(b, r)
    }

    /// Pins the slot to its old times when a new bell schedule no longer has its periods.
    func resolved(against old: BellSchedule, new: BellSchedule) -> CourseSlot {
        guard usesPeriods else { return self }
        if new.startOf(periodStart) != nil && new.endOf(periodEnd) != nil { return self }
        let (s, e) = minutes(old)
        var copy = self
        copy.periodStart = 0; copy.periodEnd = 0; copy.customStart = s; copy.customEnd = e
        return copy
    }

    /// Moves date-based records (cancellations, origin date) along when the term's dates change.
    func remapped(from old: CourseTerm, to new: CourseTerm) -> CourseSlot {
        if old.firstWeekStart == new.firstWeekStart && old.weekStartDay == new.weekStartDay { return self }
        func remap(_ day: Int64) -> Int64 { new.dateOf(week: old.weekOf(day), isoWeekday: CourseDay.isoWeekday(day)) }
        var copy = self
        copy.cancelled = Set(cancelled.map(remap))
        copy.originEpochDay = originEpochDay.map(remap)
        return copy
    }

    func minutes(_ bell: BellSchedule) -> (Int, Int) {
        if usesPeriods, let s = bell.startOf(periodStart), let e = bell.endOf(periodEnd), e > s { return (s, e) }
        return (customStart, max(customEnd, customStart + 5))
    }

    /// Teaching weeks the slot actually meets in, in order.
    func meetingWeeks(_ term: CourseTerm) -> [Int] {
        guard startWeek <= endWeek else { return [] }
        return (startWeek...endWeek).filter {
            $0 >= 1 && $0 <= term.weekCount && weekPattern.matches($0) && (specificWeeks == nil || specificWeeks!.contains($0))
        }
    }
}

func formatRoom(_ building: String, _ room: String) -> String {
    [building.trimmed, room.trimmed].filter { !$0.isEmpty }.joined(separator: " ")
}

struct Course: Identifiable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    var colorArgb: UInt32 = 0xFF007AFF
    var teacher = ""
    var termId: String? = nil
    var notes = ""
    var linkedListIds: [String] = []
    var linkedReminderIds: [String] = []
    var linkedCountdownIds: [String] = []
    var createdAt: Int64 = TimerClock.nowMs()
    var pinned = false
    /// Chosen icon (SF Symbol or "subject.*"); nil picks one from the course name.
    var icon: String? = nil

    var color: Color { Color(argb: colorArgb) }
    /// Icon to show: the chosen one, else a subject icon matched from the name, else a book.
    var displayIcon: String { icon ?? SubjectIcon.match(courseName: name)?.name ?? "book.fill" }
    var displayName: String { name.isBlank ? String(localized: "Untitled") : name }

    var timerLink: TimerLink {
        TimerLink(kind: .course, targetId: id, containerId: courseCalendarId, titleSnapshot: name, colorArgb: colorArgb)
    }
}

extension Array where Element == Course {
    func applyingCourseDrop(_ drop: ListRowDrop) -> [Course]? {
        guard var courses = drop.reordering(self, by: \.id),
              let moving = courses.firstIndex(where: { $0.id == drop.source }),
              let target = courses.first(where: { $0.id == drop.target }) else { return nil }
        courses[moving].pinned = target.pinned
        return courses
    }
}

struct CourseBook: Equatable {
    var coursesForDisplay: [Course] {
        let termID = currentTerm?.id
        let visible = courses.filter { $0.termId == nil || $0.termId == termID }
        return visible.filter(\.pinned) + visible.filter { !$0.pinned }
    }

    var bell = BellSchedule()
    var bellGenerator = BellGenerator()
    var terms: [CourseTerm] = []
    var currentTermId: String? = nil
    var courses: [Course] = []
    /// Show ordinary calendar events behind the timetable.
    var overlayEvents = false
    var updatedAt: Int64 = 0

    var currentTerm: CourseTerm? { terms.first { $0.id == currentTermId } ?? terms.first }
    func term(_ id: String?) -> CourseTerm? { id == nil ? currentTerm : terms.first { $0.id == id } }
    func course(_ id: String?) -> Course? { courses.first { $0.id == id } }
    func canDeleteTerm(_ id: String) -> Bool {
        terms.count > 1 && term(id) != nil && !courses.contains { $0.termId == id }
    }
    var isEmpty: Bool { terms.isEmpty && courses.isEmpty && updatedAt == 0 }
}

let courseCalendarId = "courses"

let courseColorChoices: [UInt32] = ListPalette.colors

extension String {
    fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    fileprivate var isBlank: Bool { trimmed.isEmpty }
}

// MARK: - JSON (Android CourseJson)

private extension CalendarJSONValue {
    subscript(key: String) -> CalendarJSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }
    var int64: Int64? {
        switch self {
        case .int(let i): i
        case .double(let d): Int64(d)
        case .string(let s): Int64(s)
        default: nil
        }
    }
    var int: Int? { int64.map { Int(truncatingIfNeeded: $0) } }
    var string: String? {
        if case .string(let s) = self { return s }
        return nil
    }
    var bool: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }
    var array: [CalendarJSONValue] {
        if case .array(let a) = self { return a }
        return []
    }
}

private func clamp(_ v: Int?, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
    min(max(v ?? fallback, range.lowerBound), range.upperBound)
}

private func nonBlank(_ s: String?) -> String? {
    guard let s, !s.isBlank else { return nil }
    return s
}

enum CourseJSON {
    static func slot(from v: CalendarJSONValue?) -> CourseSlot? {
        guard let v, let courseId = nonBlank(v["courseId"]?.string) else { return nil }
        var slot = CourseSlot(courseId: courseId, weekday: clamp(v["weekday"]?.int, 1, 1...7))
        slot.periodStart = clamp(v["periodStart"]?.int, 1, 0...20)
        slot.periodEnd = clamp(v["periodEnd"]?.int, 2, 0...20)
        slot.customStart = clamp(v["customStart"]?.int, 8 * 60, 0...(24 * 60 - 1))
        slot.customEnd = clamp(v["customEnd"]?.int, 9 * 60, 0...(24 * 60 - 1))
        slot.weekPattern = WeekPattern(rawValue: v["weekPattern"]?.string ?? "") ?? .all
        slot.startWeek = clamp(v["startWeek"]?.int, 1, 1...60)
        slot.endWeek = clamp(v["endWeek"]?.int, 16, 1...60)
        if let weeks = v["specificWeeks"], case .array = weeks {
            slot.specificWeeks = Set(weeks.array.compactMap(\.int).filter { (1...60).contains($0) })
        }
        slot.building = v["building"]?.string ?? ""
        slot.room = v["room"]?.string ?? ""
        slot.roomRules = (v["roomRules"]?.array ?? []).map { r in
            RoomRule(weeks: Set((r["weeks"]?.array ?? []).compactMap(\.int).filter { (1...60).contains($0) }),
                     building: r["building"]?.string ?? "", room: r["room"]?.string ?? "")
        }
        slot.cancelled = Set((v["cancelled"]?.array ?? []).compactMap(\.int64))
        slot.kind = CourseSlotKind(rawValue: v["kind"]?.string ?? "") ?? .regular
        slot.originEventId = nonBlank(v["originEventId"]?.string)
        slot.originEpochDay = v["originEpochDay"]?.int64
        return slot
    }

    static func value(of slot: CourseSlot) -> CalendarJSONValue {
        var o: [String: CalendarJSONValue] = [
            "courseId": .string(slot.courseId),
            "weekday": .int(Int64(slot.weekday)),
            "periodStart": .int(Int64(slot.periodStart)),
            "periodEnd": .int(Int64(slot.periodEnd)),
            "customStart": .int(Int64(slot.customStart)),
            "customEnd": .int(Int64(slot.customEnd)),
            "weekPattern": .string(slot.weekPattern.rawValue),
            "startWeek": .int(Int64(slot.startWeek)),
            "endWeek": .int(Int64(slot.endWeek)),
            "building": .string(slot.building),
            "room": .string(slot.room),
            "roomRules": .array(slot.roomRules.map { rule in
                .object([
                    "weeks": .array(rule.weeks.sorted().map { .int(Int64($0)) }),
                    "building": .string(rule.building),
                    "room": .string(rule.room),
                ])
            }),
            "cancelled": .array(slot.cancelled.sorted().map { .int($0) }),
            "kind": .string(slot.kind.rawValue),
        ]
        if let weeks = slot.specificWeeks { o["specificWeeks"] = .array(weeks.sorted().map { .int(Int64($0)) }) }
        if let id = slot.originEventId { o["originEventId"] = .string(id) }
        if let day = slot.originEpochDay { o["originEpochDay"] = .int(day) }
        return .object(o)
    }

    static func book(from v: CalendarJSONValue?) -> CourseBook {
        guard let v, case .object = v else { return CourseBook() }
        let periods = (v["bell"]?.array ?? []).compactMap { p -> BellPeriod? in
            guard let s = p["start"]?.int, let e = p["end"]?.int, s >= 0, s < 24 * 60, e > s, e < 24 * 60 else { return nil }
            return BellPeriod(start: s, end: e)
        }
        let d = BellGenerator()
        var gen = d
        if let g = v["bellGenerator"], case .object = g {
            gen.count = clamp(g["count"]?.int, d.count, 1...20)
            gen.firstStart = clamp(g["firstStart"]?.int, d.firstStart, 0...(23 * 60))
            gen.classMinutes = clamp(g["classMinutes"]?.int, d.classMinutes, 10...240)
            gen.breakMinutes = clamp(g["breakMinutes"]?.int, d.breakMinutes, 0...120)
            gen.lunchAfter = clamp(g["lunchAfter"]?.int, d.lunchAfter, 0...20)
            gen.afternoonStart = clamp(g["afternoonStart"]?.int, d.afternoonStart, 0...(23 * 60))
            gen.dinnerAfter = clamp(g["dinnerAfter"]?.int, d.dinnerAfter, 0...20)
            gen.eveningStart = clamp(g["eveningStart"]?.int, d.eveningStart, 0...(23 * 60))
        }
        let terms = (v["terms"]?.array ?? []).compactMap { t -> CourseTerm? in
            guard let id = nonBlank(t["id"]?.string) else { return nil }
            return CourseTerm(
                id: id,
                name: normalizedTermName(t["name"]?.string ?? ""),
                startEpochDay: t["startEpochDay"]?.int64 ?? CourseDay.today,
                weekCount: clamp(t["weekCount"]?.int, 20, 1...60),
                weekStartDay: clamp(t["weekStartDay"]?.int, 1, 1...7),
                breaks: (t["breaks"]?.array ?? []).map { b in
                    let s = b["start"]?.int64 ?? 0
                    return TermBreak(startEpochDay: s, endEpochDay: max(s, b["end"]?.int64 ?? s), name: b["name"]?.string ?? "")
                }
            )
        }
        let courses = (v["courses"]?.array ?? []).compactMap { c -> Course? in
            guard let id = nonBlank(c["id"]?.string) else { return nil }
            func strings(_ key: String) -> [String] { (c[key]?.array ?? []).compactMap(\.string).filter { !$0.isBlank } }
            return Course(
                id: id,
                name: c["name"]?.string ?? "",
                colorArgb: c["color"]?.int64.map { UInt32(truncatingIfNeeded: $0) } ?? 0xFF007AFF,
                teacher: c["teacher"]?.string ?? "",
                termId: nonBlank(c["termId"]?.string),
                notes: c["notes"]?.string ?? "",
                linkedListIds: strings("linkedListIds"),
                linkedReminderIds: strings("linkedReminderIds"),
                linkedCountdownIds: strings("linkedCountdownIds"),
                createdAt: c["createdAt"]?.int64 ?? TimerClock.nowMs(),
                pinned: c["pinned"]?.bool ?? false,
                icon: nonBlank(c["icon"]?.string)
            )
        }
        return CourseBook(
            bell: BellSchedule(periods: periods.isEmpty ? gen.build() : periods),
            bellGenerator: gen,
            terms: terms,
            currentTermId: nonBlank(v["currentTermId"]?.string),
            courses: courses,
            overlayEvents: v["overlayEvents"]?.bool ?? false,
            updatedAt: v["updatedAt"]?.int64 ?? 0
        )
    }

    static func value(of book: CourseBook) -> CalendarJSONValue {
        let g = book.bellGenerator
        var o: [String: CalendarJSONValue] = [
            "version": .int(1),
            "bell": .array(book.bell.periods.map { .object(["start": .int(Int64($0.start)), "end": .int(Int64($0.end))]) }),
            "bellGenerator": .object([
                "count": .int(Int64(g.count)), "firstStart": .int(Int64(g.firstStart)),
                "classMinutes": .int(Int64(g.classMinutes)), "breakMinutes": .int(Int64(g.breakMinutes)),
                "lunchAfter": .int(Int64(g.lunchAfter)), "afternoonStart": .int(Int64(g.afternoonStart)),
                "dinnerAfter": .int(Int64(g.dinnerAfter)), "eveningStart": .int(Int64(g.eveningStart)),
            ]),
            "terms": .array(book.terms.map { term in
                .object([
                    "id": .string(term.id),
                    "name": .string(term.name),
                    "startEpochDay": .int(term.startEpochDay),
                    "weekCount": .int(Int64(term.weekCount)),
                    "weekStartDay": .int(Int64(term.weekStartDay)),
                    "breaks": .array(term.breaks.map {
                        .object(["start": .int($0.startEpochDay), "end": .int($0.endEpochDay), "name": .string($0.name)])
                    }),
                ])
            }),
            "courses": .array(book.courses.map { c in
                var co: [String: CalendarJSONValue] = [
                    "id": .string(c.id),
                    "name": .string(c.name),
                    // Android stores the colour as a signed 32-bit Int.
                    "color": .int(Int64(Int32(bitPattern: c.colorArgb))),
                    "teacher": .string(c.teacher),
                    "notes": .string(c.notes),
                    "linkedListIds": .array(c.linkedListIds.map { .string($0) }),
                    "linkedReminderIds": .array(c.linkedReminderIds.map { .string($0) }),
                    "linkedCountdownIds": .array(c.linkedCountdownIds.map { .string($0) }),
                    "createdAt": .int(c.createdAt),
                    "pinned": .bool(c.pinned),
                ]
                if let termId = c.termId { co["termId"] = .string(termId) }
                if let icon = c.icon { co["icon"] = .string(icon) }
                return .object(co)
            }),
            "overlayEvents": .bool(book.overlayEvents),
            "updatedAt": .int(book.updatedAt),
        ]
        if let id = book.currentTermId { o["currentTermId"] = .string(id) }
        return .object(o)
    }
}

extension CalendarEvent {
    /// The class this event stands for (Android `CalendarEvent.course`).
    var courseSlot: CourseSlot? {
        get { CourseJSON.slot(from: course) }
        set { course = newValue.map(CourseJSON.value(of:)) }
    }
}

// MARK: - Engine

private enum TermSeason: Int, CaseIterable {
    case spring, summer, fall, winter

    init?(label: Substring) {
        switch MatchTerms.seasonLabelAliases[String(label)] ?? String(label) {
        case "Spring": self = .spring
        case "Summer": self = .summer
        case "Fall": self = .fall
        case "Winter": self = .winter
        default: return nil
        }
    }

    func localizedName(year: Int) -> String {
        let yearText = String(year)
        switch self {
        case .spring: return String(localized: "\(yearText) Spring")
        case .summer: return String(localized: "\(yearText) Summer")
        case .fall: return String(localized: "\(yearText) Fall")
        case .winter: return String(localized: "\(yearText) Winter")
        }
    }
}

private struct SeasonalTerm {
    let year: Int
    let season: TermSeason

    func next() -> SeasonalTerm {
        if season == .winter { return SeasonalTerm(year: year + 1, season: .spring) }
        return SeasonalTerm(year: year, season: TermSeason.allCases[season.rawValue + 1])
    }
}

private func normalizedTermName(_ name: String) -> String {
    name.replacingOccurrences(of: "^([0-9]{4}) ?(" + MatchTerms.termSeasonWords.joined(separator: "|") + ")" + MatchTerms.termSuffix + "$", with: "$1 $2", options: .regularExpression)
}

private func seasonalTerm(named name: String) -> SeasonalTerm? {
    let parts = normalizedTermName(name).split(whereSeparator: \.isWhitespace)
    guard parts.count == 2 else { return nil }
    let (yearText, label) = Int(parts[0]) != nil ? (parts[0], parts[1]) : (parts[1], parts[0])
    guard let year = Int(yearText), year > 0, year < Int.max, let season = TermSeason(label: label) else { return nil }
    return SeasonalTerm(year: year, season: season)
}

func defaultTerm(today: Int64 = CourseDay.today, existingTerms: [CourseTerm] = []) -> CourseTerm {
    let monday = today - Int64(CourseDay.isoWeekday(today) - 1)
    let latest = existingTerms.compactMap { seasonalTerm(named: $0.name) }.max {
        ($0.year, $0.season.rawValue) < ($1.year, $1.season.rawValue)
    }
    let baseline: SeasonalTerm
    if let latest {
        baseline = latest
    } else {
        let date = CourseDay.date(existingTerms.map(\.startEpochDay).max() ?? today)
        let components = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        let season: TermSeason = (2...7).contains(components.month ?? 9) ? .spring : .fall
        baseline = SeasonalTerm(year: components.year ?? 2026, season: season)
    }
    let term = existingTerms.isEmpty ? baseline : baseline.next()
    return CourseTerm(name: term.season.localizedName(year: term.year), startEpochDay: monday)
}

/// Builds (or rebuilds) the calendar event for `slot`. A regular slot repeats weekly — or every two
/// weeks for odd/even patterns — from its first to last meeting week; cancelled dates and term
/// breaks become the event's skip dates. Nil when the slot never meets.
func buildCourseEvent(existing: CalendarEvent?, course: Course, slot: CourseSlot, term: CourseTerm,
                      bell: BellSchedule, calendarId: String) -> CalendarEvent? {
    // Keep the original schedule so extending a shortened term restores its classes.
    guard slot.startWeek <= slot.endWeek else { return nil }
    let weeks = (slot.startWeek...slot.endWeek).filter {
        $0 >= 1 && slot.weekPattern.matches($0) && (slot.specificWeeks == nil || slot.specificWeeks!.contains($0))
    }
    guard let firstWeek = weeks.first, let lastWeek = weeks.last else { return nil }
    let firstDate = term.dateOf(week: firstWeek, isoWeekday: slot.weekday)
    let lastDate = term.dateOf(week: lastWeek, isoWeekday: slot.weekday)
    let (startMin, endMin) = slot.minutes(bell)
    let start = CourseDay.time(firstDate, minute: startMin)
    let end = CourseDay.time(firstDate, minute: endMin >= 24 * 60 ? 24 * 60 - 1 : endMin)
    var rule: ReminderRepeatRule? = nil
    if weeks.count > 1 {
        var r = ReminderRepeatRule()
        r.preset = slot.weekPattern == .all ? .weekly : .biweekly
        r.frequency = .weekly
        r.interval = slot.weekPattern == .all ? 1 : 2
        r.endType = .onDate
        r.endDateEpochDay = lastDate
        rule = r
    }
    let weekSet = Set(weeks)
    let breakDays = (firstWeek...lastWeek).filter { week in
        let day = term.dateOf(week: week, isoWeekday: slot.weekday)
        return slot.weekPattern.matches(week) && (!weekSet.contains(week) || week > term.weekCount || term.isBreak(day))
    }.map { term.dateOf(week: $0, isoWeekday: slot.weekday) }

    var event = existing ?? CalendarEvent(title: course.name, startAt: start, endAt: end)
    event.calendarId = calendarId
    event.title = course.name
    event.startAt = start
    event.endAt = max(end, start)
    event.allDay = false
    event.timeZoneId = TimeZone.current.identifier
    event.repeatRule = rule
    let room = slot.roomFor(firstWeek)
    event.locationName = room
    event.locationEnabled = !room.isEmpty
    event.courseSlot = slot
    event.skipDates = slot.cancelled.union(breakDays)
    return event
}

func courseEvents(of courseId: String, in events: [CalendarEvent]) -> [CalendarEvent] {
    events.filter { $0.courseSlot?.courseId == courseId }
}

/// One concrete class meeting.
struct CourseOccurrence: Identifiable, Hashable {
    let event: CalendarEvent
    let slot: CourseSlot
    let day: Int64
    let start: Date
    let end: Date
    let week: Int?

    var id: String { "\(event.id)@\(day)" }
    var room: String { slot.roomFor(week) }
}

private func occurrences(of event: CalendarEvent, slot: CourseSlot, book: CourseBook,
                         from: Date, to: Date, limit: Int = 1000) -> [CourseOccurrence] {
    let term = book.term(book.course(slot.courseId)?.termId)
    return EventRecurrence.occurrences(of: event, from: from, to: to, limit: limit).map { occ in
        let day = CourseDay.epochDay(occ.start)
        return CourseOccurrence(event: event, slot: slot, day: day, start: occ.start, end: occ.end, week: term?.weekOf(day))
    }
}

func courseOccurrences(on day: Int64, events: [CalendarEvent], book: CourseBook) -> [CourseOccurrence] {
    let from = CourseDay.date(day)
    let to = CourseDay.date(day + 1)
    return events.compactMap { e in e.courseSlot.map { (e, $0) } }
        .flatMap { occurrences(of: $0.0, slot: $0.1, book: book, from: from, to: to) }
        .sorted { $0.start < $1.start }
}

/// Last possible day of an event, including its repeat end.
private func lastDay(of event: CalendarEvent) -> Int64 {
    if let rule = event.repeatRule, rule.isActive {
        return rule.endDateEpochDay ?? CourseDay.epochDay(event.startAt) + 366
    }
    return CourseDay.epochDay(event.endAt)
}

/// Upcoming meetings of a slot event from `day` on, at most `limit`.
func upcomingOccurrences(_ event: CalendarEvent, book: CourseBook, from day: Int64, limit: Int = 40) -> [CourseOccurrence] {
    guard let slot = event.courseSlot else { return [] }
    let first = max(day, CourseDay.epochDay(event.startAt))
    let last = lastDay(of: event)
    guard last >= first else { return [] }
    return occurrences(of: event, slot: slot, book: book, from: CourseDay.date(first), to: CourseDay.date(last + 1), limit: limit)
}

/// All meetings of a slot event across its whole range (cancelled ones excluded).
func allOccurrences(_ event: CalendarEvent, book: CourseBook) -> [CourseOccurrence] {
    upcomingOccurrences(event, book: book, from: CourseDay.epochDay(event.startAt), limit: 400)
}

func nextCourseOccurrence(_ courseId: String, events: [CalendarEvent], book: CourseBook, now: Date = Date()) -> CourseOccurrence? {
    let today = CourseDay.epochDay(now)
    return courseEvents(of: courseId, in: events)
        .flatMap { upcomingOccurrences($0, book: book, from: today, limit: 3) }
        .filter { $0.end > now }
        .min { $0.start < $1.start }
}

/// What else happens during one class: overlapping event titles (conflicts) and timed reminders.
struct ClassOverlap {
    var eventTitles: [String]
    var reminderCount: Int
}

@MainActor
func classOverlap(start: Date, end: Date, events: [CalendarEvent], reminders: ReminderStore,
                  excluding: Set<String>) -> ClassOverlap {
    let day = CourseDay.epochDay(start)
    let from = CourseDay.date(day)
    let to = CourseDay.date(day + 1)
    var titles: [String] = []
    for event in events where !excluding.contains(event.id) && !event.allDay {
        let hit = EventRecurrence.occurrences(of: event, from: from, to: to).contains { $0.start < end && $0.end > start }
        let title = event.title.trimmed
        if hit && !titles.contains(title) { titles.append(title) }
    }
    let count = reminders.reminderLists.reduce(0) { sum, list in
        sum + list.reminders.filter { r in
            guard !r.completed, r.timeEnabled, let due = r.dueAt else { return false }
            return due >= start && due < end
        }.count
    }
    return ClassOverlap(eventTitles: titles, reminderCount: count)
}

/// Reminders linked to a course: whole lists plus individually linked reminders.
@MainActor
func courseReminders(_ course: Course, store: ReminderStore) -> [ReminderRef] {
    var seen = Set<String>()
    var out: [ReminderRef] = []
    for list in store.reminderLists where course.linkedListIds.contains(list.id) {
        for r in list.reminders where seen.insert(r.id).inserted { out.append(ReminderRef(listId: list.id, reminder: r)) }
    }
    if !course.linkedReminderIds.isEmpty {
        let wanted = Set(course.linkedReminderIds)
        for list in store.reminderLists {
            for r in list.reminders where wanted.contains(r.id) && seen.insert(r.id).inserted {
                out.append(ReminderRef(listId: list.id, reminder: r))
            }
        }
    }
    return out
}

func courseCountdowns(_ course: Course, items: [CountdownItem]) -> [CountdownItem] {
    items.filter { course.linkedCountdownIds.contains($0.id) }
}

struct CourseStudyTime {
    var totalMs: Int64
    var weekMs: Int64
}

@MainActor
func courseStudyTime(_ course: Course, logs: [TimeLogEntry], events: [CalendarEvent],
                     reminders: ReminderStore, countdowns: [CountdownItem]) -> CourseStudyTime {
    let eventIds = Set(courseEvents(of: course.id, in: events).map(\.id))
    let reminderIds = Set(courseReminders(course, store: reminders).map(\.reminder.id))
    let countdownIds = Set(courseCountdowns(course, items: countdowns).map(\.id))
    let today = CourseDay.today
    let weekStartMs = Int64(CourseDay.date(today - Int64(CourseDay.isoWeekday(today) - 1)).timeIntervalSince1970 * 1000)
    // A shortcut can credit the same timer segment to the course and several related items: count it once.
    var segments: [String: (start: Int64, ms: Int64)] = [:]
    for log in logs where log.deletedAt == nil {
        let link = log.link
        let related = (link.kind == .course && link.targetId == course.id)
            || (link.kind == .event && eventIds.contains(link.targetId))
            || (link.kind == .reminder && reminderIds.contains(link.targetId))
            || (link.kind == .countdown && countdownIds.contains(link.targetId))
        guard related else { continue }
        let key = "\(log.mode.rawValue):\(log.startedAt):\(log.endedAt)"
        segments[key] = (log.startedAt, max(segments[key]?.ms ?? 0, log.activeMs))
    }
    let total = segments.values.reduce(0) { $0 + $1.ms }
    let week = segments.values.filter { $0.start >= weekStartMs }.reduce(0) { $0 + $1.ms }
    return CourseStudyTime(totalMs: total, weekMs: week)
}

/// "1-8, 10, 12-16" ⇄ week set.
func parseWeekList(_ text: String, max maxWeek: Int = 60) -> Set<Int> {
    var out = Set<Int>()
    let parts = text.split(whereSeparator: { ",，、 ".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
    for part in parts where !part.isEmpty {
        let range = part.split(whereSeparator: { "-–~—".contains($0) }).map { Int($0.trimmingCharacters(in: .whitespaces)) }
        if range.count >= 2, let a = range[0], let b = range[1] {
            for w in min(a, b)...max(a, b) where (1...maxWeek).contains(w) { out.insert(w) }
        } else if let a = range.first ?? nil, (1...maxWeek).contains(a) {
            out.insert(a)
        }
    }
    return out
}

func formatWeekList(_ weeks: Set<Int>) -> String {
    let sorted = weeks.sorted()
    guard var runStart = sorted.first else { return "" }
    var prev = runStart
    var parts: [String] = []
    for w in sorted.dropFirst() + [Int.max] {
        if w == prev + 1 { prev = w; continue }
        parts.append(runStart == prev ? "\(runStart)" : "\(runStart)-\(prev)")
        runStart = w; prev = w
    }
    return parts.joined(separator: ", ")
}

func minuteText(_ minute: Int) -> String { String(format: "%d:%02d", minute / 60, minute % 60) }

/// "Mon" / "周一" for an ISO weekday.
func courseWeekdayShort(_ iso: Int) -> String {
    let index = min(max(iso, 1), 7)
    // Calendar.shortWeekdaySymbols starts on Sunday.
    return Calendar.current.shortWeekdaySymbols[index % 7]
}

func courseWeekdayNarrow(_ iso: Int) -> String {
    Calendar.current.veryShortWeekdaySymbols[min(max(iso, 1), 7) % 7]
}

func slotSummary(_ slot: CourseSlot, bell: BellSchedule) -> String {
    let (s, e) = slot.minutes(bell)
    let periods: String
    if slot.usesPeriods {
        let range = slot.periodEnd != slot.periodStart ? "\(slot.periodStart)-\(slot.periodEnd)" : "\(slot.periodStart)"
        periods = String(localized: "P\(range)")
    } else {
        periods = "\(minuteText(s))–\(minuteText(e))"
    }
    var weeks = ""
    if slot.kind == .regular {
        weeks = " · " + String(localized: "Wk \(slot.startWeek)-\(slot.endWeek)")
        switch slot.weekPattern {
        case .all: break
        case .odd: weeks += " " + String(localized: "odd")
        case .even: weeks += " " + String(localized: "even")
        }
    }
    let room = slot.roomFor(nil)
    return "\(courseWeekdayShort(slot.weekday)) \(periods)\(weeks)\(room.isEmpty ? "" : " · \(room)")"
}

/// Period indexes (1-based) overlapping a time range, for drawing one-off classes on the grid.
func periodsOverlapping(_ bell: BellSchedule, start: Int, end: Int) -> ClosedRange<Int>? {
    let hits = bell.periods.enumerated().compactMap { i, p in p.start < end && p.end > start ? i + 1 : nil }
    guard let first = hits.first, let last = hits.last else { return nil }
    return first...last
}

/// Turns the ICS events of one course into class times (Android icsEventsToSlots). Weekly rules
/// become one slot per BYDAY weekday; one-off events sharing a weekday, time and room merge into
/// one slot with their teaching weeks.
func icsEventsToSlots(courseId: String, events: [CalendarEvent], term: CourseTerm, bell: BellSchedule) -> [(CourseSlot, CalendarEvent)] {
    struct Timing: Hashable { let weekday: Int; let start: Int; let end: Int; let room: String }
    func baseSlot(_ weekday: Int, _ s: Int, _ e: Int, _ room: String) -> CourseSlot {
        let ps = (bell.periods.firstIndex { $0.start == s } ?? -1) + 1
        let pe = (bell.periods.firstIndex { $0.end == e } ?? -1) + 1
        let byPeriod = ps > 0 && pe >= ps
        var slot = CourseSlot(courseId: courseId, weekday: weekday)
        slot.periodStart = byPeriod ? ps : 0
        slot.periodEnd = byPeriod ? pe : 0
        slot.customStart = s
        slot.customEnd = max(e, s + 5)
        slot.room = room
        return slot
    }
    var out: [(CourseSlot, CalendarEvent)] = []
    var singles: [(Timing, Set<Int>, CalendarEvent)] = []
    for ev in events where !ev.allDay {
        let s = CourseDay.minuteOfDay(ev.startAt)
        let startDay = CourseDay.epochDay(ev.startAt)
        let e = CourseDay.epochDay(ev.endAt) > startDay ? 24 * 60 - 1 : CourseDay.minuteOfDay(ev.endAt)
        let weekday = CourseDay.isoWeekday(startDay)
        guard let rule = ev.repeatRule, rule.isActive else {
            let week = term.weekOf(startDay)
            guard week >= 1 else { continue }
            let key = Timing(weekday: weekday, start: s, end: e, room: ev.locationName)
            if let i = singles.firstIndex(where: { $0.0 == key }) {
                singles[i].1.insert(week)
            } else {
                singles.append((key, [week], ev))
            }
            continue
        }
        let biweekly = rule.preset == .biweekly || (rule.frequency == .weekly && rule.interval == 2)
        let weekdays: [Int] = {
            let iso = rule.weekdays.filter { (1...7).contains($0) }.sorted()
            return iso.isEmpty ? [weekday] : iso
        }()
        let lastDate = rule.endDateEpochDay ?? term.dateOf(week: term.weekCount, isoWeekday: weekday)
        let firstWeek = max(term.weekOf(startDay), 1)
        for wd in weekdays {
            // A BYDAY weekday earlier in the week than DTSTART first meets the week after.
            let startWeek = term.weekOf(startDay) >= 1 && term.dateOf(week: firstWeek, isoWeekday: wd) < startDay ? firstWeek + 1 : firstWeek
            var slot = baseSlot(wd, s, e, ev.locationName)
            slot.weekPattern = !biweekly ? .all : (firstWeek % 2 == 1 ? .odd : .even)
            slot.startWeek = min(max(startWeek, 1), 60)
            slot.endWeek = min(max(term.weekOf(lastDate), slot.startWeek), 60)
            slot.cancelled = ev.skipDates
            out.append((slot, ev))
        }
    }
    for (timing, weeks, ev) in singles {
        let first = min(weeks.min() ?? 1, 60)
        let last = min(weeks.max() ?? 1, 60)
        var slot = baseSlot(timing.weekday, timing.start, timing.end, timing.room)
        slot.startWeek = first
        slot.endWeek = last
        slot.specificWeeks = weeks.count == last - first + 1 ? nil : weeks.filter { (1...60).contains($0) }
        out.append((slot, ev))
    }
    return out
}
