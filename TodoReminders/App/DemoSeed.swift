import UIKit

/// First-launch starter content (Android DemoSeed / HomeLayoutDefaults):
///  - countdowns: "2027" on the fireworks photo, the finished gaokao as a past record, and "First met" on the
///    masks photo, dated the first-open day;
///  - two calendar events on the first-open day: an all-day "Plan this week", and a one-hour "Try Timer" from the first-open minute;
///  - a 35-minute interval: 5 warm-up + (25 work + 5 rest) x1 (last rest skipped) + 5 cool-down;
///  - the default home layout below.
/// Each part is written once, so deleting it sticks. The quadrant view starts empty for the user to fill in.
@MainActor
enum DemoSeed {
    static let newYearId = "demo-countdown-2027"
    static let gaokaoId = "demo-countdown-gaokao"
    static let firstMeetId = "demo-countdown-first-meet"
    static let intervalId = "demo-interval-35"
    static let courseTermId = "demo-course-term"

    private enum Keys {
        static let firstOpen = "demo.firstOpenAt"
        static let countdowns = "demo.countdownsSeeded"
        static let firstMeet = "demo.firstMeetSeeded"
        static let events = "demo.eventsSeeded"
        static let interval = "demo.intervalSeeded"
        static let courses = "demo.coursesSeeded"
        static let layout = "demo.layoutSeeded"
    }

    private static var zh: Bool { Bundle.main.preferredLocalizations.first?.hasPrefix("zh") ?? false }

    static func apply(reminders: ReminderStore, countdowns: CountdownStore, calendars: CalendarStore,
                      timer: TimerStore, courses: CourseStore) {
        let d = UserDefaults.standard
        if d.object(forKey: Keys.firstOpen) == nil { d.set(Date().timeIntervalSince1970, forKey: Keys.firstOpen) }
        let firstOpen = Date(timeIntervalSince1970: d.double(forKey: Keys.firstOpen))

        if !d.bool(forKey: Keys.countdowns) {
            seedCountdowns(countdowns)
            d.set(true, forKey: Keys.countdowns)
        }
        if !d.bool(forKey: Keys.firstMeet) {
            seedFirstMeet(countdowns, firstOpen: firstOpen)
            d.set(true, forKey: Keys.firstMeet)
        }
        if !d.bool(forKey: Keys.events) {
            seedEvents(calendars, firstOpen: firstOpen)
            d.set(true, forKey: Keys.events)
        }
        if !d.bool(forKey: Keys.interval) {
            if timer.sequences.isEmpty { timer.saveSequence(interval()) }
            d.set(true, forKey: Keys.interval)
        }
        if !d.bool(forKey: Keys.courses) {
            seedCourses(courses, calendars: calendars, countdowns: countdowns, firstOpen: firstOpen)
            d.set(true, forKey: Keys.courses)
        }
        if !d.bool(forKey: Keys.layout) {
            HomeLayoutDefaults.apply(reminders: reminders)
            d.set(true, forKey: Keys.layout)
        }
    }

    private static func day(_ y: Int, _ m: Int, _ dd: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: dd)) ?? Date()
    }

    private static func coverPath(_ asset: String = "demo_firework") -> String? {
        let url = CountdownCoverStore.directory.appendingPathComponent("\(asset).jpg")
        if FileManager.default.fileExists(atPath: url.path) { return url.path }
        guard let data = UIImage(named: asset)?.jpegData(compressionQuality: 0.9),
              (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return url.path
    }

    private static func seedCountdowns(_ store: CountdownStore) {
        func reminder(_ id: String, _ title: String, _ due: Date) -> Reminder {
            var r = Reminder(title: title)
            r.id = id
            r.dueAt = due
            r.dateEnabled = true
            return r
        }
        if !store.items.contains(where: { $0.id == newYearId }) {
            store.save(CountdownItem(
                reminder: reminder(newYearId, "2027", day(2027, 1, 1)),
                descriptionText: zh ? "新年烟花" : "New Year fireworks",
                pinned: true,
                colorArgb: 0xFFFF_A000,
                imagePath: coverPath()
            ))
        }
        if !store.items.contains(where: { $0.id == gaokaoId }) {
            store.save(CountdownItem(
                reminder: reminder(gaokaoId, zh ? "高考结束" : "Gaokao finished", day(2026, 6, 8)),
                descriptionText: zh ? "过往记录" : "Past record",
                colorArgb: 0xFF34_C759
            ))
        }
    }

    /// "First met" on the masks photo, dated the day the app was first opened (Android DemoSeed).
    private static func seedFirstMeet(_ store: CountdownStore, firstOpen: Date) {
        guard !store.items.contains(where: { $0.id == firstMeetId }) else { return }
        var r = Reminder(title: zh ? "初次见面" : "First met")
        r.id = firstMeetId
        r.dueAt = Calendar.current.startOfDay(for: firstOpen)
        r.dateEnabled = true
        store.save(CountdownItem(
            reminder: r,
            descriptionText: zh ? "从这天开始，一起把事情做完" : "The day we started getting things done",
            colorArgb: 0xFF8B_A446,
            imagePath: coverPath("demo_mask")
        ))
    }

    private static func seedEvents(_ store: CalendarStore, firstOpen: Date) {
        let cal = Calendar.current
        let title = zh ? "体验计时器" : "Try Timer"
        let start = cal.startOfDay(for: firstOpen)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let minute = cal.dateInterval(of: .minute, for: firstOpen)?.start ?? firstOpen
        store.saveEvent(CalendarEvent(id: "demo-event-first-day", title: zh ? "规划这一周" : "Plan this week", startAt: start, endAt: end, allDay: true))
        store.saveEvent(CalendarEvent(id: "demo-event-first-open", title: title, startAt: minute, endAt: minute.addingTimeInterval(3600)))
    }

    static func interval() -> IntervalSequence {
        let stage = IntervalStage(
            id: "\(intervalId):stage",
            warmupSeconds: 5 * 60,
            focusSeconds: 25 * 60,
            restSeconds: 5 * 60,
            rounds: 1,
            cooldownSeconds: 5 * 60,
            skipLastRest: true
        ).withEditableSteps()
        return IntervalSequence(id: intervalId, title: zh ? "专注 35 分钟" : "Focus 35 min", stages: [stage])
    }

    /// Starter timetable using palette 1 (Milk Pastel) with short course titles.
    private static func seedCourses(_ store: CourseStore, calendars: CalendarStore, countdowns: CountdownStore, firstOpen: Date) {
        guard store.book.courses.isEmpty && !calendars.events.contains(where: { $0.courseSlot != nil }) else { return }
        let term: CourseTerm
        if let existing = store.book.currentTerm {
            term = existing
        } else {
            var built = defaultTerm(today: CourseDay.epochDay(firstOpen))
            built.id = courseTermId
            store.update { $0.terms = [built]; $0.currentTermId = built.id }
            term = built
        }
        let palette = ColorPaletteCatalog.palettes[1]
        let endWeek = min(16, max(term.weekCount, 1))
        let specs: [(id: String, name: String, teacher: String, color: UInt32, slots: [(wd: Int, ps: Int, pe: Int, b: String, r: String)])] = [
            ("demo-course-calculus", zh ? "高数" : "Calculus", zh ? "陈教授" : "Prof. Chen", palette[0], [(1, 1, 2, "A", "101"), (3, 1, 2, "A", "101")]),
            ("demo-course-english", zh ? "英语" : "English", zh ? "林老师" : "Ms. Lin", palette[5], [(1, 3, 4, "B", "204"), (4, 1, 2, "B", "204")]),
            ("demo-course-physics", zh ? "物理" : "Physics", zh ? "周教授" : "Prof. Zhou", palette[7], [(1, 5, 6, "B", "108"), (5, 1, 2, "B", "108")]),
            ("demo-course-coding", zh ? "编程" : "Coding", zh ? "张老师" : "Mr. Zhang", palette[4], [(2, 1, 2, "E", "302"), (5, 3, 4, "E", "302")]),
            ("demo-course-algebra", zh ? "线代" : "Algebra", zh ? "吴老师" : "Dr. Wu", palette[6], [(2, 5, 6, "A", "203"), (4, 5, 6, "A", "203")]),
            ("demo-course-psych", zh ? "心理" : "Psych", zh ? "苏老师" : "Ms. Su", palette[2], [(2, 9, 10, "C", "102")]),
            ("demo-course-design", zh ? "设计" : "Design", zh ? "许老师" : "Ms. Xu", palette[1], [(3, 5, 6, "D", "105")]),
            ("demo-course-pe", zh ? "体育" : "PE", zh ? "刘教练" : "Coach Liu", palette[3], [(4, 7, 8, "", zh ? "体育馆" : "Gym")]),
        ]
        let calId = store.calendarId(calendars)
        // New users: class meetings show in Calendar but stay out of Countdown until turned on there.
        countdowns.excludeCalendarByDefault(calId)
        let bell = store.book.bell
        for spec in specs {
            let course = Course(id: spec.id, name: spec.name, colorArgb: spec.color, teacher: spec.teacher, termId: term.id)
            store.setCourse(course)
            for (index, s) in spec.slots.enumerated() {
                let slot = CourseSlot(courseId: course.id, weekday: s.wd, periodStart: s.ps, periodEnd: s.pe,
                                      startWeek: 1, endWeek: endWeek, building: s.b, room: s.r)
                let seedEvent = CalendarEvent(id: "\(course.id)-\(index + 1)", calendarId: calId, title: course.name,
                                              startAt: firstOpen, endAt: firstOpen)
                if let built = buildCourseEvent(existing: seedEvent, course: course, slot: slot, term: term, bell: bell, calendarId: calId) {
                    calendars.saveEvent(built)
                }
            }
        }
    }
}

/// Default home grid (4 columns), same as Android:
///
///     [ Urgent 2x1      ][Done][All ]
///     [ Agenda 4x1                  ]
///     [Today][Flag][ 2027        ]
///     [ 1x2 ][Intv][ countdown 2x2]
@MainActor
enum HomeLayoutDefaults {
    static let countdownWidget = HomeWidgetKind.countdown.id(DemoSeed.newYearId)
    static let intervalWidget = HomeWidgetKind.interval.id(DemoSeed.intervalId)
    static let agendaWidget = HomeWidgetKind.agenda.id()

    static func apply(reminders: ReminderStore) {
        let d = UserDefaults.standard
        let keys = [HomeCardSizeStore.defaultsKey, HomeCardAnchorStore.defaultsKey, HomeWidgetStore.defaultsKey]
        guard keys.allSatisfy({ (d.string(forKey: $0) ?? "").isEmpty }) else { return }
        let sizes: [String: HomeCardSize] = [
            "urgent": HomeCardSize(w: 2, h: 1),
            "completed": HomeCardSize(w: 1, h: 1),
            "all": HomeCardSize(w: 1, h: 1),
            agendaWidget: HomeCardSize(w: 4, h: 1),
            "today": HomeCardSize(w: 1, h: 2),
            "flagged": HomeCardSize(w: 1, h: 1),
            intervalWidget: HomeCardSize(w: 1, h: 1),
            countdownWidget: HomeCardSize(w: 2, h: 2),
        ]
        let anchors: [String: HomeGridCell] = [
            "urgent": HomeGridCell(col: 0, row: 0),
            "completed": HomeGridCell(col: 2, row: 0),
            "all": HomeGridCell(col: 3, row: 0),
            agendaWidget: HomeGridCell(col: 0, row: 1),
            "today": HomeGridCell(col: 0, row: 2),
            "flagged": HomeGridCell(col: 1, row: 2),
            intervalWidget: HomeGridCell(col: 1, row: 3),
            countdownWidget: HomeGridCell(col: 2, row: 2),
        ]
        d.set(HomeCardSizeStore.encode(sizes), forKey: HomeCardSizeStore.defaultsKey)
        d.set(HomeCardAnchorStore.encode(anchors), forKey: HomeCardAnchorStore.defaultsKey)
        d.set(HomeWidgetStore.encode([agendaWidget, intervalWidget, countdownWidget]), forKey: HomeWidgetStore.defaultsKey)
        if reminders.smartListPreferences.isEmpty {
            reminders.reorderSmartLists(["urgent", "completed", "all", "today", "flagged", "scheduled"])
            reminders.setSmartListVisible(.scheduled, visible: false)
        }
    }
}
