import Foundation

// Port of Android ListContentStore.kt computeNextOccurrenceMillis / anchoredPeriodMillis /
// anchoredOccurrence / advanceRepeatStep / resolveOnTheDate.
//
// Local (wall-clock) dates are modelled with `RLocalDate` and all pure date arithmetic is done
// in a UTC Gregorian calendar, so it behaves like java.time.LocalDate (no DST effects).
// Converting to / from instants uses a Gregorian calendar in the reminder's time zone,
// like ZonedDateTime.of(date, time, zone).

/// Equivalent of java.time.LocalDate (proleptic Gregorian, no zone).
private struct RLocalDate: Comparable, Hashable {
    var year: Int
    var month: Int // 1...12
    var day: Int   // 1...31

    static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        return c
    }()

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init(utcDate d: Date) {
        let c = RLocalDate.utc.dateComponents([.year, .month, .day], from: d)
        year = c.year ?? 1970
        month = c.month ?? 1
        day = c.day ?? 1
    }

    /// Days since 1970-01-01 (java.time epochDay).
    init(epochDay: Int) {
        self.init(utcDate: Date(timeIntervalSince1970: Double(epochDay) * 86_400))
    }

    static func < (a: RLocalDate, b: RLocalDate) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    /// Midnight UTC of this date.
    var utcDate: Date {
        RLocalDate.utc.date(from: DateComponents(year: year, month: month, day: day))
            ?? Date(timeIntervalSince1970: 0)
    }

    var epochDay: Int {
        Int((utcDate.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    /// ISO day of week: 1 = Monday ... 7 = Sunday.
    var isoWeekday: Int {
        // Calendar weekday: 1 = Sunday ... 7 = Saturday.
        let w = RLocalDate.utc.component(.weekday, from: utcDate)
        return (w + 5) % 7 + 1
    }

    var isWeekend: Bool { isoWeekday >= 6 }

    var lengthOfMonth: Int {
        RLocalDate.utc.range(of: .day, in: .month, for: utcDate)?.count ?? 28
    }

    func plusDays(_ n: Int) -> RLocalDate {
        guard n != 0 else { return self }
        return RLocalDate(utcDate: RLocalDate.utc.date(byAdding: .day, value: n, to: utcDate) ?? utcDate)
    }

    /// Clamps to the last valid day like java.time plusMonths.
    func plusMonths(_ n: Int) -> RLocalDate {
        guard n != 0 else { return self }
        return RLocalDate(utcDate: RLocalDate.utc.date(byAdding: .month, value: n, to: utcDate) ?? utcDate)
    }

    /// Clamps Feb 29 to Feb 28 like java.time plusYears.
    func plusYears(_ n: Int) -> RLocalDate {
        guard n != 0 else { return self }
        return RLocalDate(utcDate: RLocalDate.utc.date(byAdding: .year, value: n, to: utcDate) ?? utcDate)
    }

    /// First day of this date's month (YearMonth equivalent).
    var firstOfMonth: RLocalDate { RLocalDate(year: year, month: month, day: 1) }

    func atDay(_ d: Int) -> RLocalDate { RLocalDate(year: year, month: month, day: d) }

    var atEndOfMonth: RLocalDate { atDay(lengthOfMonth) }
}

/// Wall-clock time of day (java.time.LocalTime) plus the sub-second fraction.
private struct RLocalTime {
    var hour: Int
    var minute: Int
    var second: Int
    var fraction: TimeInterval
}

enum RepeatEngine {

    // MARK: - Public helpers

    /// Days since 1970-01-01 of `date`'s local date in `tz`.
    static func epochDay(for date: Date, in tz: TimeZone) -> Int64 {
        Int64(split(date, calendar(tz)).date.epochDay)
    }

    /// Start of the local day `fromEpochDay` in `tz`.
    static func date(fromEpochDay epochDay: Int64, in tz: TimeZone) -> Date {
        let cal = calendar(tz)
        let d = RLocalDate(epochDay: Int(epochDay))
        let noon = cal.date(from: DateComponents(year: d.year, month: d.month, day: d.day, hour: 12)) ?? d.utcDate
        return cal.startOfDay(for: noon)
    }

    // MARK: - Next occurrence

    /// Next due date strictly after `now` (or `from` itself when it is still in the future),
    /// nil when there is none (no repeat and past, or the repeat has ended).
    static func nextOccurrence(for reminder: Reminder, from: Date, now: Date = Date()) -> Date? {
        guard reminder.dateEnabled else { return nil }
        let cal = calendar(reminder.timeZone)
        let fromMs = millis(from)
        let nowMs = millis(now)

        guard let rule = reminder.repeatRule, rule.isActive else {
            return fromMs > nowMs ? from : nil
        }

        let endLimit: RLocalDate?
        if rule.endType == .onDate, let end = rule.endDateEpochDay {
            endLimit = RLocalDate(epochDay: Int(end))
        } else {
            endLimit = nil
        }

        func isPastEnd(_ candidate: Date) -> Bool {
            guard let endLimit else { return false }
            return split(candidate, cal).date > endLimit
        }

        if fromMs > nowMs && !isPastEnd(from) { return from }

        // Presets with a fixed period are computed straight from the original anchor: it skips
        // millions of steps for old hourly/daily rules and keeps month-end dates from drifting
        // (Jan 31 -> Feb 28 -> Mar 31, not Mar 28).
        if let period = anchoredPeriodMillis(rule) {
            var n = max(1, (nowMs - fromMs) / period - 2)
            var guardCount = 0
            while guardCount < 1000 {
                guardCount += 1
                guard let candidate = anchoredOccurrence(anchor: from, rule: rule, cal: cal, n: Int(n)) else { break }
                if isPastEnd(candidate) { return nil }
                if millis(candidate) > nowMs { return candidate }
                n += 1
            }
            return nil
        }

        var cursor = from
        var guardCount = 0
        while guardCount < 20_000 {
            guardCount += 1
            cursor = advanceRepeatStep(cursor, rule: rule, cal: cal)
            if isPastEnd(cursor) { return nil }
            if millis(cursor) > nowMs { return cursor }
        }
        return nil
    }

    // MARK: - Internals

    private static func calendar(_ tz: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tz
        return c
    }

    private static func millis(_ d: Date) -> Int64 {
        Int64((d.timeIntervalSince1970 * 1000).rounded(.down))
    }

    private static func split(_ d: Date, _ cal: Calendar) -> (date: RLocalDate, time: RLocalTime) {
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        let t = d.timeIntervalSince1970
        let fraction = t - t.rounded(.down)
        return (
            RLocalDate(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1),
            RLocalTime(hour: c.hour ?? 0, minute: c.minute ?? 0, second: c.second ?? 0, fraction: fraction)
        )
    }

    /// ZonedDateTime.of(date, time, zone).
    private static func combine(_ d: RLocalDate, _ t: RLocalTime, _ cal: Calendar) -> Date {
        var c = DateComponents()
        c.year = d.year
        c.month = d.month
        c.day = d.day
        c.hour = t.hour
        c.minute = t.minute
        c.second = t.second
        let base = cal.date(from: c) ?? d.utcDate
        return base.addingTimeInterval(t.fraction)
    }

    /// Upper bound (ms) of one repeat period, so the starting estimate never overshoots; nil if not anchor-computable.
    private static func anchoredPeriodMillis(_ rule: ReminderRepeatRule) -> Int64? {
        let interval = Int64(max(1, rule.interval))
        let hour: Int64 = 3_600_000
        let day: Int64 = 24 * hour
        switch rule.preset {
        case .hourly: return hour
        case .daily: return day
        case .weekly: return 7 * day
        case .biweekly: return 14 * day
        case .monthly: return 31 * day
        case .every3Months: return 92 * day
        case .every6Months: return 184 * day
        case .yearly: return 366 * day
        case .custom:
            switch rule.frequency {
            case .hourly: return hour * interval
            case .daily: return day * interval
            default: return nil
            }
        default: return nil
        }
    }

    /// The `n`th occurrence after `anchor`, always measured from the anchor (never from a clamped step).
    private static func anchoredOccurrence(anchor: Date, rule: ReminderRepeatRule, cal: Calendar, n: Int) -> Date? {
        let interval = max(1, rule.interval)
        let (date, time) = split(anchor, cal)
        switch rule.preset {
        case .hourly: return anchor.addingTimeInterval(3600 * Double(n))
        case .daily: return combine(date.plusDays(n), time, cal)
        case .weekly: return combine(date.plusDays(7 * n), time, cal)
        case .biweekly: return combine(date.plusDays(14 * n), time, cal)
        case .monthly: return combine(date.plusMonths(n), time, cal)
        case .every3Months: return combine(date.plusMonths(3 * n), time, cal)
        case .every6Months: return combine(date.plusMonths(6 * n), time, cal)
        case .yearly: return combine(date.plusYears(n), time, cal)
        case .custom:
            switch rule.frequency {
            case .hourly: return anchor.addingTimeInterval(3600 * Double(n) * Double(interval))
            case .daily: return combine(date.plusDays(n * interval), time, cal)
            default: return nil
            }
        default: return nil
        }
    }

    private static func advanceRepeatStep(_ current: Date, rule: ReminderRepeatRule, cal: Calendar) -> Date {
        let interval = max(1, rule.interval)
        let (curDate, time) = split(current, cal)

        switch rule.preset {
        case .never:
            return current
        case .hourly:
            return current.addingTimeInterval(3600)
        case .daily:
            return combine(curDate.plusDays(1), time, cal)
        case .weekdays:
            var next = curDate.plusDays(1)
            while next.isWeekend { next = next.plusDays(1) }
            return combine(next, time, cal)
        case .weekends:
            var next = curDate.plusDays(1)
            while !next.isWeekend { next = next.plusDays(1) }
            return combine(next, time, cal)
        case .weekly:
            return combine(curDate.plusDays(7), time, cal)
        case .biweekly:
            return combine(curDate.plusDays(14), time, cal)
        case .monthly:
            return combine(curDate.plusMonths(1), time, cal)
        case .every3Months:
            return combine(curDate.plusMonths(3), time, cal)
        case .every6Months:
            return combine(curDate.plusMonths(6), time, cal)
        case .yearly:
            return combine(curDate.plusYears(1), time, cal)
        case .custom:
            switch rule.frequency {
            case .hourly:
                return current.addingTimeInterval(3600 * Double(interval))

            case .daily:
                return combine(curDate.plusDays(interval), time, cal)

            case .weekly:
                let days = rule.weekdays.filter { (1...7).contains($0) }.sorted()
                guard let firstDay = days.first else {
                    return combine(curDate.plusDays(7 * interval), time, cal)
                }
                let currentIso = curDate.isoWeekday
                let nextDate: RLocalDate
                if let nextInSameWeek = days.first(where: { $0 > currentIso }) {
                    nextDate = curDate.plusDays(nextInSameWeek - currentIso)
                } else {
                    let weekStart = curDate.plusDays(-(currentIso - 1)).plusDays(7 * interval)
                    nextDate = weekStart.plusDays(firstDay - 1)
                }
                return combine(nextDate, time, cal)

            case .monthly:
                let nextDate: RLocalDate
                switch rule.patternMode {
                case .onThe:
                    let curYm = curDate.firstOfMonth
                    if let sameMonthTarget = resolveOnTheDate(curYm, rule.ordinal, rule.weekdayOption),
                       sameMonthTarget > curDate {
                        nextDate = sameMonthTarget
                    } else {
                        var ym = curYm.plusMonths(interval)
                        var found = resolveOnTheDate(ym, rule.ordinal, rule.weekdayOption)
                        var step = 0
                        while found == nil && step < 24 {
                            step += 1
                            ym = ym.plusMonths(interval)
                            found = resolveOnTheDate(ym, rule.ordinal, rule.weekdayOption)
                        }
                        nextDate = found ?? ym.atEndOfMonth
                    }
                case .each:
                    var selectedDays = rule.monthDays.filter { (1...31).contains($0) }.sorted()
                    if selectedDays.isEmpty { selectedDays = [curDate.day] }
                    let curYm = curDate.firstOfMonth
                    let curLength = curYm.lengthOfMonth
                    let sameMonthNext = selectedDays
                        .map { min(max($0, 1), curLength) }
                        .first { $0 > curDate.day }
                    if let sameMonthNext {
                        nextDate = curYm.atDay(sameMonthNext)
                    } else {
                        let nextYm = curYm.plusMonths(interval)
                        let nextDay = min(max(selectedDays[0], 1), nextYm.lengthOfMonth)
                        nextDate = nextYm.atDay(nextDay)
                    }
                }
                return combine(nextDate, time, cal)

            case .yearly:
                var targetMonths = rule.yearMonths.filter { (0...11).contains($0) }.map { $0 + 1 }.sorted()
                if targetMonths.isEmpty { targetMonths = [curDate.month] }
                var targetDays = rule.yearDays.filter { (1...31).contains($0) }.sorted()
                if targetDays.isEmpty { targetDays = [curDate.day] }

                func candidatesInYear(_ year: Int) -> [RLocalDate] {
                    var out: [RLocalDate] = []
                    for monthVal in targetMonths {
                        let ym = RLocalDate(year: year, month: monthVal, day: 1)
                        switch rule.patternMode {
                        case .onThe:
                            if let d = resolveOnTheDate(ym, rule.ordinal, rule.weekdayOption) { out.append(d) }
                        case .each:
                            let maxD = ym.lengthOfMonth
                            for d in targetDays where d <= maxD { out.append(ym.atDay(d)) }
                        }
                    }
                    return Array(Set(out)).sorted()
                }

                let nextDate: RLocalDate
                if let sameYearNext = candidatesInYear(curDate.year).first(where: { $0 > curDate }) {
                    nextDate = sameYearNext
                } else {
                    var targetYear = curDate.year + interval
                    var found: RLocalDate? = nil
                    var tries = 0
                    while found == nil && tries < 16 {
                        tries += 1
                        found = candidatesInYear(targetYear).first
                        if found == nil { targetYear += interval }
                    }
                    nextDate = found ?? curDate.plusYears(interval)
                }
                return combine(nextDate, time, cal)
            }
        }
    }

    /// `ym` is any date in the target month (its day is ignored).
    private static func resolveOnTheDate(_ ym: RLocalDate, _ ordinal: RepeatOrdinal, _ option: RepeatWeekdayOption) -> RLocalDate? {
        let first = ym.firstOfMonth
        let days = (1...first.lengthOfMonth).map { first.atDay($0) }.filter { d in
            let iso = d.isoWeekday
            switch option {
            case .sunday: return iso == 7
            case .monday: return iso == 1
            case .tuesday: return iso == 2
            case .wednesday: return iso == 3
            case .thursday: return iso == 4
            case .friday: return iso == 5
            case .saturday: return iso == 6
            case .day: return true
            case .weekday: return iso <= 5
            case .weekend: return iso >= 6
            }
        }
        if days.isEmpty { return nil }
        let index: Int
        switch ordinal {
        case .first: index = 0
        case .second: index = 1
        case .third: index = 2
        case .fourth: index = 3
        case .fifth: index = 4
        case .last: return days.last
        }
        return index < days.count ? days[index] : nil
    }

    // MARK: - Summary text

    private static let ordinalFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .ordinal
        return f
    }()

    private static func ordinalString(_ n: Int) -> String {
        ordinalFormatter.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    /// ISO weekdays (1 = Mon ... 7 = Sun) as localized names, in the locale's week order.
    private static func weekdayNames(_ isoDays: Set<Int>) -> String {
        let cal = Calendar.current
        let symbols = cal.weekdaySymbols // index 0 = Sunday
        let firstWeekday = cal.firstWeekday // 1 = Sunday
        let calDays = isoDays.filter { (1...7).contains($0) }.map { $0 % 7 + 1 } // ISO -> Calendar weekday
        let ordered = calDays.sorted { ($0 - firstWeekday + 7) % 7 < ($1 - firstWeekday + 7) % 7 }
        return ordered.compactMap { $0 - 1 < symbols.count ? symbols[$0 - 1] : nil }.joined(separator: ", ")
    }

    private static func monthNames(_ months: Set<Int>) -> String {
        let symbols = Calendar.current.shortMonthSymbols
        return months.filter { (0...11).contains($0) }.sorted()
            .compactMap { $0 < symbols.count ? symbols[$0] : nil }
            .joined(separator: ", ")
    }

    private static func dayOrdinals(_ days: Set<Int>) -> String {
        days.filter { (1...31).contains($0) }.sorted().map(ordinalString).joined(separator: ", ")
    }

    /// "last weekday", "first Sunday" ...
    private static func onThePhrase(_ rule: ReminderRepeatRule) -> String {
        "\(rule.ordinal.title) \(rule.weekdayOption.title)"
    }

    /// Human readable description like Apple Reminders ("Every 2 weeks on Monday, Friday").
    static func summary(_ rule: ReminderRepeatRule) -> String {
        guard rule.preset == .custom else { return rule.preset.title }
        let n = max(1, rule.interval)

        switch rule.frequency {
        case .hourly:
            return n == 1 ? String(localized: "Hourly") : String(localized: "Every \(n) hours")

        case .daily:
            return n == 1 ? String(localized: "Daily") : String(localized: "Every \(n) days")

        case .weekly:
            let days = weekdayNames(rule.weekdays)
            if days.isEmpty {
                return n == 1 ? String(localized: "Weekly") : String(localized: "Every \(n) weeks")
            }
            return n == 1
                ? String(localized: "Weekly on \(days)")
                : String(localized: "Every \(n) weeks on \(days)")

        case .monthly:
            if rule.patternMode == .onThe {
                let phrase = onThePhrase(rule)
                return n == 1
                    ? String(localized: "Every month on the \(phrase)")
                    : String(localized: "Every \(n) months on the \(phrase)")
            }
            let days = dayOrdinals(rule.monthDays)
            if days.isEmpty {
                return n == 1 ? String(localized: "Monthly") : String(localized: "Every \(n) months")
            }
            return n == 1
                ? String(localized: "Monthly on the \(days)")
                : String(localized: "Every \(n) months on the \(days)")

        case .yearly:
            var text = n == 1 ? String(localized: "Yearly") : String(localized: "Every \(n) years")
            let months = monthNames(rule.yearMonths)
            if !months.isEmpty {
                text = String(localized: "\(text) in \(months)")
            }
            if rule.patternMode == .onThe {
                let phrase = onThePhrase(rule)
                text = String(localized: "\(text) on the \(phrase)")
            } else {
                let days = dayOrdinals(rule.yearDays)
                if !days.isEmpty {
                    text = String(localized: "\(text) on the \(days)")
                }
            }
            return text
        }
    }
}
