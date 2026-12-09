import Foundation

/// Demo content shown next to the user's real data while Settings › Demo Data is on.
/// Every id starts with `demo-` so the store can tell it apart and never sends it to the iPhone.
enum WatchDemoData {
    static let idPrefix = "demo-"
    static let enabledKey = "watch.demoData.enabled"

    static func isDemo(_ id: String?) -> Bool { id?.hasPrefix(idPrefix) == true }

    static func lists(now: Date = Date()) -> [WatchReminderList] {
        let calendar = Calendar.current
        func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date? {
            let day = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: now)) ?? now
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
        }
        var work = list("work", "工作", color: 0xFF007AFF, icon: "briefcase.fill",
                        sections: [
                            WatchListSection(id: "demo-sec-focus", title: "本周重点"),
                            WatchListSection(id: "demo-sec-routine", title: "常规待办")
                        ],
                        rows: [
                            ("提交周报", "importantUrgent", at(0, 12)),
                            ("准备周三评审", "importantUrgent", at(2, 10)),
                            ("回复客户邮件", "urgentNotImportant", at(0, 17)),
                            ("预订会议室", "urgentNotImportant", at(1, 9)),
                            ("更新项目文档", "importantNotUrgent", nil),
                            ("约下周一对一", "importantNotUrgent", nil),
                            ("发出反馈", "neither", nil),
                            ("检查设计稿", "importantUrgent", at(0, 15))
                        ])
        if !work.rows.isEmpty {
            work.rows[0].notes = "汇总本周进度、风险点与下周计划。"
            work.rows[0].url = "https://chrono.app/weekly"
            work.rows[0].tags = ["工作", "周报"]
            work.rows[0].flagged = true
            work.rows[0].urgent = true
            work.rows[0].priority = 3
            work.rows[0].sectionID = "demo-sec-focus"
            let firstID = work.rows[0].id
            let sub = WatchReminderRow(id: "\(firstID)-sub-0", parentID: firstID, sourceListID: work.id,
                                       title: "整理本周数据指标", completed: false)
            work.rows.insert(sub, at: 1)
        }
        return [
            work,
            list("groceries", "买菜", color: 0xFF34C759, icon: "cart.fill", rows: [
                ("牛奶", "neither", nil), ("鸡蛋", "neither", nil),
                ("面包", "neither", nil), ("水果", "neither", nil)
            ]),
            list("reading", "读书", color: 0xFFFF9500, icon: "book.fill", rows: [
                ("读完第 6 章", "importantNotUrgent", nil),
                ("整理摘录", "neither", nil),
                ("写读书笔记", "importantNotUrgent", nil)
            ]),
            list("gifts", "生日礼物", color: 0xFFFFCC00, icon: "gift.fill", rows: [
                ("买包装纸", "urgentNotImportant", at(1, 18)),
                ("写生日贺卡", "neither", nil)
            ])
        ]
    }

    static func externalLists(now: Date = Date()) -> [WatchReminderList] {
        let calendar = Calendar.current
        func at(_ dayOffset: Int, _ hour: Int, _ minute: Int = 0) -> Date? {
            let day = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: now)) ?? now
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
        }
        return [
            list("icloud-reminders", "提醒事项", color: 0xFF007AFF, icon: "list.bullet",
                 accountID: "demo-account-icloud", accountTitle: "iCloud", rows: [
                     ("交水电费", "importantUrgent", at(0, 20)),
                     ("取快递", "urgentNotImportant", at(0, 18))
                 ]),
            list("icloud-family", "家庭", color: 0xFF34C759, icon: "house.fill",
                 accountID: "demo-account-icloud", accountTitle: "iCloud", rows: [
                     ("周末大扫除", "importantNotUrgent", at(2, 10)),
                     ("给绿植浇水", "neither", nil)
                 ])
        ]
    }

    static func countdowns(now: Date = Date()) -> [WatchCountdown] {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: now) + 1
        let newYear = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) ?? now
        let firstMeet = calendar.date(byAdding: .day, value: -12, to: now) ?? now
        let gaokaoCandidate = calendar.date(from: DateComponents(year: year - 1, month: 6, day: 8)) ?? now
        let gaokao = gaokaoCandidate <= now
            ? gaokaoCandidate
            : (calendar.date(byAdding: .year, value: -1, to: gaokaoCandidate) ?? gaokaoCandidate)
        let springTrip = calendar.date(byAdding: .day, value: 45, to: now) ?? now
        return [
            countdown("countdown-new-year", "\(year)", target: newYear, ended: false, color: 0xFFFFA000, icon: "sparkles", pinned: true),
            countdown("countdown-spring-trip", "春游旅行", target: springTrip, ended: false, color: 0xFF007AFF, icon: "airplane", pinned: false),
            countdown("countdown-first-meet", "初次见面", target: firstMeet, ended: true, color: 0xFF8BA446, icon: "heart.fill", pinned: true),
            countdown("countdown-gaokao", "高考结束", target: gaokao, ended: true, color: 0xFF34C759, icon: "graduationcap.fill", pinned: false)
        ]
    }

    static func calendarEntries(now: Date = Date()) -> [WatchCalendarEntry] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }
        var entries = [
            WatchCalendarEntry(id: "demo-cal-meeting", day: day(0), kind: .event, title: "项目例会", meta: "10:30 - 11:30"),
            WatchCalendarEntry(id: "demo-cal-weekly-report", day: day(0), kind: .reminder, title: "提交周报", meta: "12:00"),
            WatchCalendarEntry(id: "demo-cal-physics", day: day(0), kind: .reminder, title: "交物理作业", meta: "18:00"),
            WatchCalendarEntry(id: "demo-cal-room", day: day(1), kind: .reminder, title: "预订会议室", meta: ""),
            WatchCalendarEntry(id: "demo-cal-call", day: day(3), kind: .event, title: "客户电话", meta: "14:30")
        ]
        if let newYear = countdowns(now: now).first, let target = newYear.targetDate {
            entries.append(WatchCalendarEntry(id: "demo-cal-new-year", day: calendar.startOfDay(for: target),
                                              kind: .countdown, title: newYear.title, meta: "",
                                              calendarColorArgb: newYear.colorArgb, countdownID: newYear.id))
        }
        return entries
    }

    static func courses(now: Date = Date()) -> [WatchCourseOccurrence] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today

        func at(_ day: Date, minute: Int) -> Date {
            let clamped = min(max(minute, 0), 24 * 60 - 1)
            return calendar.date(bySettingHour: clamped / 60, minute: clamped % 60, second: 0, of: day) ?? day
        }

        func item(_ key: String, _ name: String, _ teacher: String, _ room: String,
                  color: UInt32, day: Date, startMin: Int, endMin: Int) -> WatchCourseOccurrence {
            WatchCourseOccurrence(
                id: idPrefix + "course-" + key,
                courseId: idPrefix + "course-" + key,
                name: name,
                teacher: teacher,
                room: room,
                colorArgb: color,
                startAt: at(day, minute: startMin),
                endAt: at(day, minute: max(endMin, startMin + 5)),
                day: day,
                isPastelColor: true
            )
        }

        let comps = calendar.dateComponents([.hour, .minute], from: now)
        let nowMin = (comps.hour ?? 10) * 60 + (comps.minute ?? 9)
        let m = (nowMin / 5) * 5

        let todaySlots: [(key: String, name: String, teacher: String, room: String, color: UInt32, s: Int, e: Int)]
        if (600...694).contains(nowMin) {
            todaySlots = [
                ("calculus", "高数", "陈教授", "A101", 0xFFF6C9A8, 8 * 60, 9 * 60 + 35),
                ("english", "英语", "林老师", "B204", 0xFFB9DDF2, 10 * 60, 11 * 60 + 35),
                ("physics", "物理", "周教授", "B108", 0xFFCDE6B8, 14 * 60, 15 * 60 + 35),
                ("psych", "心理", "苏老师", "C102", 0xFFF5E2A8, 19 * 60, 20 * 60 + 35),
            ]
        } else if m >= 140 && m + 300 <= 1439 {
            let s = m - 25
            todaySlots = [
                ("calculus", "高数", "陈教授", "A101", 0xFFF6C9A8, s - 115, s - 20),
                ("english", "英语", "林老师", "B204", 0xFFB9DDF2, s, s + 95),
                ("physics", "物理", "周教授", "B108", 0xFFCDE6B8, s + 115, s + 210),
                ("psych", "心理", "苏老师", "C102", 0xFFF5E2A8, s + 230, s + 325),
            ]
        } else if m >= 60 && m + 140 <= 1439 {
            let s = m - 15
            todaySlots = [
                ("calculus", "高数", "陈教授", "A101", 0xFFF6C9A8, s - 55, s - 10),
                ("english", "英语", "林老师", "B204", 0xFFB9DDF2, s, s + 45),
                ("physics", "物理", "周教授", "B108", 0xFFCDE6B8, s + 55, s + 100),
                ("psych", "心理", "苏老师", "C102", 0xFFF5E2A8, s + 110, s + 155),
            ]
        } else if m >= 45 && m + 115 <= 1439 {
            let s = m - 10
            todaySlots = [
                ("calculus", "高数", "陈教授", "A101", 0xFFF6C9A8, s - 45, s - 10),
                ("english", "英语", "林老师", "B204", 0xFFB9DDF2, s, s + 35),
                ("physics", "物理", "周教授", "B108", 0xFFCDE6B8, s + 45, s + 80),
                ("psych", "心理", "苏老师", "C102", 0xFFF5E2A8, s + 90, s + 125),
            ]
        } else if nowMin < 45 {
            todaySlots = [
                ("calculus", "高数", "陈教授", "A101", 0xFFF6C9A8, 0, max(1, nowMin - 5)),
                ("english", "英语", "林老师", "B204", 0xFFB9DDF2, nowMin, nowMin + 95),
                ("physics", "物理", "周教授", "B108", 0xFFCDE6B8, nowMin + 115, nowMin + 210),
                ("psych", "心理", "苏老师", "C102", 0xFFF5E2A8, nowMin + 230, nowMin + 325),
            ]
        } else {
            let s = min(nowMin - 5, 1414)
            var list: [(key: String, name: String, teacher: String, room: String, color: UInt32, s: Int, e: Int)] = [
                ("calculus", "高数", "陈教授", "A101", 0xFFF6C9A8, s - 40, s - 5),
                ("english", "英语", "林老师", "B204", 0xFFB9DDF2, s, min(1439, s + 25)),
            ]
            if s + 30 < 1435 {
                list.append(("physics", "物理", "周教授", "B108", 0xFFCDE6B8, s + 30, min(1439, s + 55)))
            }
            todaySlots = list
        }

        let todayItems = todaySlots.map {
            item($0.key, $0.name, $0.teacher, $0.room, color: $0.color, day: today, startMin: $0.s, endMin: $0.e)
        }
        let tomorrowItems = [
            item("coding", "编程", "张老师", "E302", color: 0xFFD9C8F2, day: tomorrow, startMin: 8 * 60, endMin: 9 * 60 + 35),
            item("design", "设计", "徐老师", "D105", color: 0xFFF7D6E0, day: tomorrow, startMin: 13 * 60, endMin: 14 * 60 + 35),
        ]
        return todayItems + tomorrowItems
    }

    /// Bundled cover art for demo countdowns.
    static func coverImageName(for countdownID: String) -> String? {
        switch countdownID {
        case "demo-countdown-new-year": "demo_firework"
        case "demo-countdown-first-meet": "demo_mask"
        default: nil
        }
    }

    private static func list(_ key: String, _ name: String, color: UInt32, icon: String,
                             accountID: String? = nil, accountTitle: String? = nil,
                             sections: [WatchListSection]? = nil,
                             rows: [(String, String, Date?)]) -> WatchReminderList {
        let listID = idPrefix + "list-" + key
        return WatchReminderList(
            id: listID, name: name, colorArgb: color, icon: icon, showCompleted: true,
            rows: rows.enumerated().map { index, row in
                WatchReminderRow(id: "\(listID)-\(index)", sourceListID: listID, title: row.0,
                                 completed: false, dueAt: row.2, quadrant: row.1,
                                 dateEnabled: row.2 != nil, timeEnabled: row.2 != nil)
            },
            externalAccountID: accountID,
            externalAccountTitle: accountTitle,
            sections: sections)
    }

    private static func countdown(_ key: String, _ title: String, target: Date, ended: Bool,
                                  color: UInt32, icon: String, pinned: Bool = false) -> WatchCountdown {
        let zone = TimeZone.current
        var calendar = Calendar.current
        calendar.timeZone = zone
        let components = calendar.dateComponents([.year, .month, .day, .weekday], from: target)
        let y = components.year ?? 2026
        let m = components.month ?? 1
        let d = components.day ?? 1
        let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let weekdayIndex = (components.weekday ?? 1) - 1
        let weekday = weekdays.indices.contains(weekdayIndex) ? weekdays[weekdayIndex] : ""
        let dateLabel = "\(y).\(m).\(d)"
        let yearWeekdayLabel = "\(y)年\(m)月\(d)日 · \(weekday)"
        return WatchCountdown(id: idPrefix + key, title: title, targetDate: target, ended: ended,
                              timeEnabled: false, timeZoneIdentifier: zone.identifier, colorArgb: color,
                              icon: icon, dateLabel: dateLabel,
                              yearWeekdayLabel: yearWeekdayLabel, coverData: nil,
                              pinned: pinned ? true : nil)
    }
}
