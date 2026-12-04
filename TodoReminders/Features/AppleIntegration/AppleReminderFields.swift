import EventKit
import CoreLocation
import Foundation

/// The Apple Reminders fields that Chrono mirrors, in Chrono's own units. One value is kept as the
/// last synced baseline per item, so a later sync can tell which side changed which field.
struct AppleReminderFields: Codable, Equatable {
    var calendarId: String
    var title: String = ""
    var notes: String = ""
    var url: String = ""
    var completed: Bool = false
    var completedAt: Date? = nil
    /// Chrono 0...3. Apple's raw 1...9 is only rewritten when this changes.
    var priority: Int = 0
    var dateEnabled: Bool = false
    var timeEnabled: Bool = false
    var dueAt: Date? = nil
    /// nil = floating (follows the device time zone).
    var timeZoneId: String? = nil
    /// Minutes before the due time of the earliest relative alert; nil = only the on-time alert.
    var earlyMinutes: Int? = nil
    var repeatRule: ReminderRepeatRule? = nil
    var locationEnabled: Bool = false
    var locationName: String = ""
    var locationLatitude: Double? = nil
    var locationLongitude: Double? = nil
    var locationLeaving: Bool = false

    /// Field groups that are merged and written back independently.
    enum Field: String, CaseIterable, Codable {
        case list, title, notes, url, completed, priority, due, alerts, repeatRule, location

        var title: String {
            switch self {
            case .list: String(localized: "List")
            case .title: String(localized: "Title")
            case .notes: String(localized: "Notes")
            case .url: String(localized: "URL")
            case .completed: String(localized: "Completed")
            case .priority: String(localized: "Priority")
            case .due: String(localized: "Date & Time")
            case .alerts: String(localized: "Early Reminder")
            case .repeatRule: String(localized: "Repeat")
            case .location: String(localized: "Location")
            }
        }
    }

    func same(_ field: Field, as other: AppleReminderFields) -> Bool {
        switch field {
        case .list: calendarId == other.calendarId
        case .title: title == other.title
        case .notes: notes == other.notes
        case .url: url == other.url
        case .completed: completed == other.completed
        case .priority: priority == other.priority
        case .due: dateEnabled == other.dateEnabled && timeEnabled == other.timeEnabled
            && (!dateEnabled || Self.sameDue(self, other)) && timeZoneId == other.timeZoneId
        case .alerts: earlyMinutes == other.earlyMinutes
        case .repeatRule: (repeatRule?.isActive == true ? repeatRule : nil) == (other.repeatRule?.isActive == true ? other.repeatRule : nil)
        case .location: locationEnabled == other.locationEnabled
            && (!locationEnabled || (locationName == other.locationName && locationLeaving == other.locationLeaving
                && Self.near(locationLatitude, other.locationLatitude) && Self.near(locationLongitude, other.locationLongitude)))
        }
    }

    mutating func copy(_ field: Field, from other: AppleReminderFields) {
        switch field {
        case .list: calendarId = other.calendarId
        case .title: title = other.title
        case .notes: notes = other.notes
        case .url: url = other.url
        case .completed: completed = other.completed; completedAt = other.completedAt
        case .priority: priority = other.priority
        case .due: dateEnabled = other.dateEnabled; timeEnabled = other.timeEnabled; dueAt = other.dueAt; timeZoneId = other.timeZoneId
        case .alerts: earlyMinutes = other.earlyMinutes
        case .repeatRule: repeatRule = other.repeatRule
        case .location:
            locationEnabled = other.locationEnabled; locationName = other.locationName
            locationLatitude = other.locationLatitude; locationLongitude = other.locationLongitude
            locationLeaving = other.locationLeaving
        }
    }

    /// Short text for the conflict screen.
    func display(_ field: Field, listName: (String) -> String) -> String {
        let none = String(localized: "None")
        switch field {
        case .list: return listName(calendarId)
        case .title: return title.isEmpty ? none : title
        case .notes: return notes.isEmpty ? none : notes
        case .url: return url.isEmpty ? none : url
        case .completed: return completed ? String(localized: "Completed") : String(localized: "Not Completed")
        case .priority: return (ReminderPriority(rawValue: priority) ?? .none).title
        case .due:
            var r = Reminder(title: "")
            r.dateEnabled = dateEnabled; r.timeEnabled = timeEnabled; r.dueAt = dueAt; r.timeZoneId = timeZoneId
            return ReminderFormatting.dueText(r) ?? none
        case .alerts: return EarlyReminder.label(earlyMinutes)
        case .repeatRule: return repeatRule.flatMap { $0.isActive ? RepeatEngine.summary($0) : nil } ?? String(localized: "Never")
        case .location: return locationEnabled ? (locationName.isEmpty ? String(localized: "Location") : locationName) : none
        }
    }

    private static func sameDue(_ a: AppleReminderFields, _ b: AppleReminderFields) -> Bool {
        guard let x = a.dueAt, let y = b.dueAt else { return a.dueAt == nil && b.dueAt == nil }
        return abs(x.timeIntervalSince(y)) < 1
    }

    private static func near(_ a: Double?, _ b: Double?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return abs(a - b) < 0.00001
    }
}

// MARK: - Chrono reminder <-> fields

extension AppleReminderFields {
    init(reminder r: Reminder, calendarId: String) {
        self.calendarId = calendarId
        title = r.title
        notes = r.notes
        url = r.url.trimmingCharacters(in: .whitespacesAndNewlines)
        completed = r.completed
        completedAt = r.completedAt
        priority = r.priority
        dateEnabled = r.dateEnabled && r.dueAt != nil
        timeEnabled = dateEnabled && r.timeEnabled
        dueAt = dateEnabled ? r.dueAt : nil
        timeZoneId = timeEnabled ? r.timeZoneId : nil
        earlyMinutes = timeEnabled ? r.earlyReminderMinutes.flatMap { $0 > 0 ? $0 : nil } : nil
        repeatRule = (r.repeatRule?.isActive == true) ? r.repeatRule : nil
        let hasPlace = r.locationEnabled && r.locationLatitude != nil && r.locationLongitude != nil
        locationEnabled = hasPlace
        locationName = hasPlace ? r.locationName : ""
        locationLatitude = hasPlace ? r.locationLatitude : nil
        locationLongitude = hasPlace ? r.locationLongitude : nil
        locationLeaving = hasPlace && r.locationTrigger == .leaving
    }

    /// Writes one field group into a Chrono reminder, leaving Chrono-only properties alone.
    func apply(_ field: Field, to r: inout Reminder) {
        switch field {
        case .list: break
        case .title: r.title = title
        case .notes: r.notes = notes
        case .url: r.url = url
        case .completed: r.completed = completed; r.completedAt = completed ? (completedAt ?? r.completedAt ?? Date()) : nil
        case .priority: r.priority = priority
        case .due:
            r.dateEnabled = dateEnabled
            r.timeEnabled = timeEnabled
            r.dueAt = dueAt
            r.timeZoneId = timeZoneId
        case .alerts:
            // An on-time alert is implied by a due time on both sides; keep Chrono's explicit "On Time".
            if earlyMinutes == nil && r.earlyReminderMinutes == 0 { break }
            r.earlyReminderMinutes = earlyMinutes
        case .repeatRule: r.repeatRule = repeatRule
        case .location:
            if locationEnabled {
                r.locationEnabled = true
                if r.locationPreset == .none || r.locationPreset == .gettingIn || r.locationPreset == .gettingOut {
                    r.locationPreset = .custom
                }
                r.locationName = locationName
                r.locationLatitude = locationLatitude
                r.locationLongitude = locationLongitude
                r.locationTrigger = locationLeaving ? .leaving : .arriving
            } else if r.locationLatitude != nil || r.locationEnabled {
                // Car presets have no coordinates and no Apple counterpart: they stay Chrono-only.
                if r.locationPreset != .gettingIn && r.locationPreset != .gettingOut {
                    r.locationEnabled = false
                    r.locationPreset = .none
                    r.locationName = ""
                    r.locationLatitude = nil
                    r.locationLongitude = nil
                }
            }
        }
    }

    func makeReminder(createdAt: Date?) -> Reminder {
        var r = Reminder(title: title)
        if let createdAt { r.createdAt = createdAt }
        for field in Field.allCases { apply(field, to: &r) }
        return r
    }
}

// MARK: - EventKit <-> fields

extension AppleReminderFields {
    init(ek: EKReminder) {
        calendarId = ek.calendar?.calendarIdentifier ?? ""
        title = ek.title ?? ""
        notes = ek.notes ?? ""
        url = ek.url?.absoluteString ?? ""
        completed = ek.isCompleted
        completedAt = ek.completionDate
        priority = Self.chronoPriority(ek.priority)

        if let comps = ek.dueDateComponents, let date = Self.date(from: comps) {
            dateEnabled = true
            timeEnabled = comps.hour != nil
            timeZoneId = timeEnabled ? comps.timeZone?.identifier : nil
            dueAt = date
        }

        let alarms = ek.alarms ?? []
        let early = alarms.compactMap { alarm -> Int? in
            guard alarm.structuredLocation == nil, alarm.absoluteDate == nil, alarm.relativeOffset < 0 else { return nil }
            return Int((-alarm.relativeOffset / 60).rounded())
        }.max()
        earlyMinutes = timeEnabled ? early.flatMap { $0 > 0 ? $0 : nil } : nil

        if let place = alarms.first(where: { $0.structuredLocation?.geoLocation != nil && $0.proximity != .none }),
           let location = place.structuredLocation, let geo = location.geoLocation {
            locationEnabled = true
            locationName = location.title ?? ""
            locationLatitude = geo.coordinate.latitude
            locationLongitude = geo.coordinate.longitude
            locationLeaving = place.proximity == .leave
        }

        if let rule = ek.recurrenceRules?.first {
            repeatRule = AppleRecurrence.chronoRule(from: rule)
        }
    }

    /// Writes only the listed groups, so fields Chrono does not model (start date, extra
    /// absolute alerts, Apple-only organisation) stay exactly as Apple has them.
    func write(_ fields: Set<Field>, to ek: EKReminder, calendars: [String: EKCalendar]) throws {
        if fields.contains(.list), let calendar = calendars[calendarId], ek.calendar?.calendarIdentifier != calendarId {
            ek.calendar = calendar
        }
        if fields.contains(.title) { ek.title = title }
        if fields.contains(.notes) { ek.notes = notes.isEmpty ? nil : notes }
        if fields.contains(.url) { ek.url = url.isEmpty ? nil : URL(string: url) }
        if fields.contains(.priority) { ek.priority = Self.applePriority(priority) }
        if fields.contains(.due) {
            ek.dueDateComponents = dateEnabled ? dueComponents() : nil
        }
        if fields.contains(.repeatRule) {
            for rule in ek.recurrenceRules ?? [] { ek.removeRecurrenceRule(rule) }
            if let rule = repeatRule, rule.isActive {
                guard let ekRule = AppleRecurrence.ekRule(from: rule) else { throw AppleSyncError.unsupportedRepeat }
                guard dateEnabled else { throw AppleSyncError.repeatNeedsDate }
                ek.addRecurrenceRule(ekRule)
            }
        }
        if fields.contains(.alerts) || fields.contains(.due) {
            for alarm in ek.alarms ?? [] where alarm.structuredLocation == nil && alarm.absoluteDate == nil {
                ek.removeAlarm(alarm)
            }
            if timeEnabled {
                ek.addAlarm(EKAlarm(relativeOffset: 0))
                if let early = earlyMinutes, early > 0 { ek.addAlarm(EKAlarm(relativeOffset: -TimeInterval(early * 60))) }
            }
        }
        if fields.contains(.location) {
            for alarm in ek.alarms ?? [] where alarm.structuredLocation != nil { ek.removeAlarm(alarm) }
            if locationEnabled, let lat = locationLatitude, let lon = locationLongitude {
                let place = EKStructuredLocation(title: locationName.isEmpty ? String(localized: "Location") : locationName)
                place.geoLocation = CLLocation(latitude: lat, longitude: lon)
                place.radius = 150
                let alarm = EKAlarm()
                alarm.structuredLocation = place
                alarm.proximity = locationLeaving ? .leave : .enter
                ek.addAlarm(alarm)
            }
        }
        // Completion last: Apple advances repeating reminders when they are completed.
        if fields.contains(.completed) { ek.isCompleted = completed }
    }

    private func dueComponents() -> DateComponents? {
        guard let due = dueAt else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZoneId.flatMap(TimeZone.init(identifier:)) ?? .current
        if timeEnabled {
            var comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            comps.timeZone = timeZoneId.flatMap(TimeZone.init(identifier:))
            return comps
        }
        return cal.dateComponents([.year, .month, .day], from: due)
    }

    static func date(from comps: DateComponents) -> Date? {
        guard let year = comps.year, let month = comps.month, let day = comps.day else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = comps.timeZone ?? .current
        var clean = DateComponents()
        clean.year = year; clean.month = month; clean.day = day
        clean.hour = comps.hour ?? 0
        clean.minute = comps.minute ?? 0
        return cal.date(from: clean)
    }

    /// Apple: 1-4 high, 5 medium, 6-9 low, 0 none.
    static func chronoPriority(_ raw: Int) -> Int {
        switch raw {
        case 1...4: 3
        case 5: 2
        case 6...9: 1
        default: 0
        }
    }

    static func applePriority(_ value: Int) -> Int {
        switch value {
        case 3: 1
        case 2: 5
        case 1: 9
        default: 0
        }
    }
}

enum AppleSyncError: LocalizedError {
    case unsupportedRepeat, repeatNeedsDate, listUnavailable, readOnly

    var errorDescription: String? {
        switch self {
        case .unsupportedRepeat: String(localized: "Apple Reminders does not support this repeat, such as hourly repeats.")
        case .repeatNeedsDate: String(localized: "A repeating reminder needs a date in Apple Reminders.")
        case .listUnavailable: String(localized: "The list is no longer available in Apple Reminders.")
        case .readOnly: String(localized: "This list cannot be changed.")
        }
    }
}

// MARK: - Repeat rules

enum AppleRecurrence {
    /// ISO weekday (1 = Monday) <-> EKWeekday (1 = Sunday).
    static func iso(_ day: EKWeekday) -> Int { (day.rawValue + 5) % 7 + 1 }
    static func ekWeekday(_ iso: Int) -> EKWeekday { EKWeekday(rawValue: iso % 7 + 1) ?? .monday }

    static func chronoRule(from ek: EKRecurrenceRule) -> ReminderRepeatRule {
        var rule = ReminderRepeatRule()
        let interval = max(1, ek.interval)
        let days = ek.daysOfTheWeek ?? []
        let plainDays = days.allSatisfy { $0.weekNumber == 0 }
        let monthDays = (ek.daysOfTheMonth ?? []).map(\.intValue).filter { (1...31).contains($0) }
        let months = (ek.monthsOfTheYear ?? []).map(\.intValue).filter { (1...12).contains($0) }
        let positions = (ek.setPositions ?? []).map(\.intValue)
        let isoDays = Set(days.map { iso($0.dayOfTheWeek) })

        if let end = ek.recurrenceEnd?.endDate {
            rule.endType = .onDate
            rule.endDateEpochDay = AppleEpochDay.from(end)
        }

        let simple = days.isEmpty && monthDays.isEmpty && months.isEmpty && positions.isEmpty
        switch ek.frequency {
        case .daily where simple && interval == 1: rule.preset = .daily; return rule
        case .weekly where simple && interval == 1: rule.preset = .weekly; return rule
        case .weekly where simple && interval == 2: rule.preset = .biweekly; return rule
        case .weekly where interval == 1 && plainDays && isoDays == [1, 2, 3, 4, 5] && monthDays.isEmpty: rule.preset = .weekdays; return rule
        case .weekly where interval == 1 && plainDays && isoDays == [6, 7] && monthDays.isEmpty: rule.preset = .weekends; return rule
        case .monthly where simple && interval == 1: rule.preset = .monthly; return rule
        case .monthly where simple && interval == 3: rule.preset = .every3Months; return rule
        case .monthly where simple && interval == 6: rule.preset = .every6Months; return rule
        case .yearly where simple && interval == 1: rule.preset = .yearly; return rule
        default: break
        }

        rule.preset = .custom
        rule.interval = interval
        switch ek.frequency {
        case .daily: rule.frequency = .daily
        case .weekly: rule.frequency = .weekly
        case .monthly: rule.frequency = .monthly
        case .yearly: rule.frequency = .yearly
        @unknown default: rule.frequency = .daily
        }
        if ek.frequency == .weekly { rule.weekdays = isoDays }
        if ek.frequency == .monthly { rule.monthDays = Set(monthDays) }
        if ek.frequency == .yearly {
            rule.yearMonths = Set(months.map { $0 - 1 })
            rule.yearDays = Set(monthDays)
        }
        // "On the first Monday" / "on the last weekday".
        if ek.frequency == .monthly || ek.frequency == .yearly, !days.isEmpty {
            let number = days.first(where: { $0.weekNumber != 0 })?.weekNumber ?? positions.first ?? 1
            rule.patternMode = .onThe
            rule.ordinal = ordinal(number)
            if isoDays == [1, 2, 3, 4, 5] { rule.weekdayOption = .weekday }
            else if isoDays == [6, 7] { rule.weekdayOption = .weekend }
            else if isoDays.count == 7 { rule.weekdayOption = .day }
            else { rule.weekdayOption = weekdayOption(iso: isoDays.min() ?? 7) }
        }
        return rule
    }

    /// nil when Apple has no equivalent (hourly).
    static func ekRule(from rule: ReminderRepeatRule) -> EKRecurrenceRule? {
        let end: EKRecurrenceEnd? = rule.endType == .onDate
            ? rule.endDateEpochDay.map { EKRecurrenceEnd(end: AppleEpochDay.date($0)) } : nil
        func simple(_ f: EKRecurrenceFrequency, _ n: Int) -> EKRecurrenceRule {
            EKRecurrenceRule(recurrenceWith: f, interval: n, end: end)
        }
        func weekly(_ isoDays: [Int]) -> EKRecurrenceRule {
            EKRecurrenceRule(recurrenceWith: .weekly, interval: 1,
                             daysOfTheWeek: isoDays.map { EKRecurrenceDayOfWeek(ekWeekday($0)) },
                             daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil,
                             daysOfTheYear: nil, setPositions: nil, end: end)
        }
        switch rule.preset {
        case .never: return nil
        case .hourly: return nil
        case .daily: return simple(.daily, 1)
        case .weekdays: return weekly([1, 2, 3, 4, 5])
        case .weekends: return weekly([6, 7])
        case .weekly: return simple(.weekly, 1)
        case .biweekly: return simple(.weekly, 2)
        case .monthly: return simple(.monthly, 1)
        case .every3Months: return simple(.monthly, 3)
        case .every6Months: return simple(.monthly, 6)
        case .yearly: return simple(.yearly, 1)
        case .custom: break
        }
        let interval = max(1, rule.interval)
        var days: [EKRecurrenceDayOfWeek]? = nil
        var monthDays: [NSNumber]? = nil
        var months: [NSNumber]? = nil
        var positions: [NSNumber]? = nil
        let frequency: EKRecurrenceFrequency
        switch rule.frequency {
        case .hourly: return nil
        case .daily: frequency = .daily
        case .weekly:
            frequency = .weekly
            if !rule.weekdays.isEmpty { days = rule.weekdays.sorted().map { EKRecurrenceDayOfWeek(ekWeekday($0)) } }
        case .monthly:
            frequency = .monthly
            if rule.patternMode == .each, !rule.monthDays.isEmpty { monthDays = rule.monthDays.sorted().map { NSNumber(value: $0) } }
        case .yearly:
            frequency = .yearly
            if !rule.yearMonths.isEmpty { months = rule.yearMonths.sorted().map { NSNumber(value: $0 + 1) } }
            if rule.patternMode == .each, !rule.yearDays.isEmpty { monthDays = rule.yearDays.sorted().map { NSNumber(value: $0) } }
        }
        if rule.patternMode == .onThe, rule.frequency == .monthly || rule.frequency == .yearly {
            let number = weekNumber(rule.ordinal)
            switch rule.weekdayOption {
            case .day:
                days = (1...7).map { EKRecurrenceDayOfWeek(ekWeekday($0)) }
                positions = [NSNumber(value: number)]
            case .weekday:
                days = (1...5).map { EKRecurrenceDayOfWeek(ekWeekday($0)) }
                positions = [NSNumber(value: number)]
            case .weekend:
                days = [6, 7].map { EKRecurrenceDayOfWeek(ekWeekday($0)) }
                positions = [NSNumber(value: number)]
            default:
                days = [EKRecurrenceDayOfWeek(ekWeekday(isoOf(rule.weekdayOption)), weekNumber: number)]
            }
        }
        return EKRecurrenceRule(recurrenceWith: frequency, interval: interval, daysOfTheWeek: days,
                                daysOfTheMonth: monthDays, monthsOfTheYear: months, weeksOfTheYear: nil,
                                daysOfTheYear: nil, setPositions: positions, end: end)
    }

    private static func ordinal(_ n: Int) -> RepeatOrdinal {
        switch n {
        case 1: .first
        case 2: .second
        case 3: .third
        case 4: .fourth
        case 5: .fifth
        default: .last
        }
    }

    private static func weekNumber(_ o: RepeatOrdinal) -> Int {
        switch o {
        case .first: 1
        case .second: 2
        case .third: 3
        case .fourth: 4
        case .fifth: 5
        case .last: -1
        }
    }

    private static func weekdayOption(iso: Int) -> RepeatWeekdayOption {
        switch iso {
        case 1: .monday
        case 2: .tuesday
        case 3: .wednesday
        case 4: .thursday
        case 5: .friday
        case 6: .saturday
        default: .sunday
        }
    }

    private static func isoOf(_ option: RepeatWeekdayOption) -> Int {
        switch option {
        case .monday: 1
        case .tuesday: 2
        case .wednesday: 3
        case .thursday: 4
        case .friday: 5
        case .saturday: 6
        default: 7
        }
    }
}

/// Days since 1970-01-01 for a local calendar day (same encoding as ReminderRepeatRule.endDateEpochDay).
enum AppleEpochDay {
    private static var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        return c
    }

    static func from(_ date: Date) -> Int64 {
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let midnight = utc.date(from: comps) ?? date
        return Int64((midnight.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    static func date(_ day: Int64) -> Date {
        let utcDate = Date(timeIntervalSince1970: TimeInterval(day) * 86_400)
        let comps = utc.dateComponents([.year, .month, .day], from: utcDate)
        var local = Calendar(identifier: .gregorian)
        local.timeZone = .current
        let start = local.date(from: comps) ?? utcDate
        return local.date(byAdding: DateComponents(hour: 23, minute: 59), to: start) ?? start
    }
}
