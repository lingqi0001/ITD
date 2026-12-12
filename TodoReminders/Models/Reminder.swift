import Foundation

// Mirrors com.todo.app.ListReminder / ReminderRepeatRule on Android.
// JSON keys and enum raw values match the Android storage keys so backups stay interchangeable.

enum RepeatPreset: String, Codable, CaseIterable, Identifiable {
    case never, hourly, daily, weekdays, weekends, weekly, biweekly, monthly
    case every3Months = "every_3_months"
    case every6Months = "every_6_months"
    case yearly, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .never: String(localized: "Never")
        case .hourly: String(localized: "Hourly")
        case .daily: String(localized: "Daily")
        case .weekdays: String(localized: "Weekdays")
        case .weekends: String(localized: "Weekends")
        case .weekly: String(localized: "Weekly")
        case .biweekly: String(localized: "Biweekly")
        case .monthly: String(localized: "Monthly")
        case .every3Months: String(localized: "Every 3 Months")
        case .every6Months: String(localized: "Every 6 Months")
        case .yearly: String(localized: "Yearly")
        case .custom: String(localized: "Custom")
        }
    }
}

enum CustomRepeatFrequency: String, Codable, CaseIterable, Identifiable {
    case hourly, daily, weekly, monthly, yearly
    var id: String { rawValue }

    var title: String {
        switch self {
        case .hourly: String(localized: "Hourly")
        case .daily: String(localized: "Daily")
        case .weekly: String(localized: "Weekly")
        case .monthly: String(localized: "Monthly")
        case .yearly: String(localized: "Yearly")
        }
    }
}

enum RepeatEndType: String, Codable, CaseIterable { case never, onDate = "on_date" }

enum RepeatPatternMode: String, Codable, CaseIterable { case each, onThe = "on_the" }

enum RepeatOrdinal: String, Codable, CaseIterable, Identifiable {
    case first, second, third, fourth, fifth, last
    var id: String { rawValue }
    var title: String {
        switch self {
        case .first: String(localized: "first")
        case .second: String(localized: "second")
        case .third: String(localized: "third")
        case .fourth: String(localized: "fourth")
        case .fifth: String(localized: "fifth")
        case .last: String(localized: "last")
        }
    }
}

enum RepeatWeekdayOption: String, Codable, CaseIterable, Identifiable {
    case sunday, monday, tuesday, wednesday, thursday, friday, saturday, day, weekday, weekend
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sunday: String(localized: "Sunday")
        case .monday: String(localized: "Monday")
        case .tuesday: String(localized: "Tuesday")
        case .wednesday: String(localized: "Wednesday")
        case .thursday: String(localized: "Thursday")
        case .friday: String(localized: "Friday")
        case .saturday: String(localized: "Saturday")
        case .day: String(localized: "day")
        case .weekday: String(localized: "weekday")
        case .weekend: String(localized: "weekend day")
        }
    }
}

enum ReminderLocationPreset: String, Codable, CaseIterable {
    case none, current, home
    case gettingIn = "getting_in"
    case gettingOut = "getting_out"
    case custom

    var title: String {
        switch self {
        case .none: ""
        case .current: String(localized: "Current Location")
        case .home: String(localized: "My Home")
        case .gettingIn: String(localized: "Getting in the Car")
        case .gettingOut: String(localized: "Getting out of the Car")
        case .custom: String(localized: "Custom Location")
        }
    }
}

enum LocationTriggerType: String, Codable, CaseIterable {
    case arriving, leaving
    var title: String {
        switch self {
        case .arriving: String(localized: "Arriving")
        case .leaving: String(localized: "Leaving")
        }
    }
}

/// 0 = none, 1 = low, 2 = medium, 3 = high (same as Android).
enum ReminderPriority: Int, CaseIterable, Identifiable {
    case none = 0, low = 1, medium = 2, high = 3
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .none: String(localized: "None")
        case .low: String(localized: "Low")
        case .medium: String(localized: "Medium")
        case .high: String(localized: "High")
        }
    }
    /// "!", "!!", "!!!" prefix shown in rows.
    var marks: String { String(repeating: "!", count: rawValue) }
}

struct ReminderRepeatRule: Codable, Equatable, Hashable {
    var preset: RepeatPreset = .never
    var frequency: CustomRepeatFrequency = .daily
    var interval: Int = 1
    /// ISO weekday 1 = Monday ... 7 = Sunday.
    var weekdays: Set<Int> = []
    /// 1...31
    var monthDays: Set<Int> = []
    /// 0 = January ... 11 = December.
    var yearMonths: Set<Int> = []
    var yearDays: Set<Int> = []
    var patternMode: RepeatPatternMode = .each
    var ordinal: RepeatOrdinal = .first
    var weekdayOption: RepeatWeekdayOption = .sunday
    var endType: RepeatEndType = .never
    /// Days since 1970-01-01 (java.time epochDay).
    var endDateEpochDay: Int64? = nil

    var isActive: Bool { preset != .never }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preset = (try? c.decode(RepeatPreset.self, forKey: .preset)) ?? .never
        frequency = (try? c.decode(CustomRepeatFrequency.self, forKey: .frequency)) ?? .daily
        interval = max(1, (try? c.decode(Int.self, forKey: .interval)) ?? 1)
        weekdays = Set(((try? c.decode([Int].self, forKey: .weekdays)) ?? []).filter { (1...7).contains($0) })
        monthDays = Set(((try? c.decode([Int].self, forKey: .monthDays)) ?? []).filter { (1...31).contains($0) })
        if monthDays.isEmpty, let legacy = try? c.decodeIfPresent(Int.self, forKey: .monthDay), (1...31).contains(legacy) { monthDays = [legacy] }
        yearMonths = Set(((try? c.decode([Int].self, forKey: .yearMonths)) ?? []).filter { (0...11).contains($0) })
        if yearMonths.isEmpty, let legacy = try? c.decodeIfPresent(Int.self, forKey: .yearMonth), (0...11).contains(legacy) { yearMonths = [legacy] }
        yearDays = Set(((try? c.decode([Int].self, forKey: .yearDays)) ?? []).filter { (1...31).contains($0) })
        if yearDays.isEmpty, let legacy = try? c.decodeIfPresent(Int.self, forKey: .yearDay), (1...31).contains(legacy) { yearDays = [legacy] }
        patternMode = (try? c.decode(RepeatPatternMode.self, forKey: .patternMode)) ?? .each
        ordinal = (try? c.decode(RepeatOrdinal.self, forKey: .ordinal)) ?? .first
        weekdayOption = (try? c.decode(RepeatWeekdayOption.self, forKey: .weekdayOption)) ?? .sunday
        endType = (try? c.decode(RepeatEndType.self, forKey: .endType)) ?? .never
        endDateEpochDay = try? c.decodeIfPresent(Int64.self, forKey: .endDateEpochDay)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(preset, forKey: .preset)
        try c.encode(frequency, forKey: .frequency)
        try c.encode(max(1, interval), forKey: .interval)
        try c.encode(weekdays.sorted(), forKey: .weekdays)
        if !monthDays.isEmpty {
            try c.encode(monthDays.sorted(), forKey: .monthDays)
            try c.encode(monthDays.min()!, forKey: .monthDay)
        }
        if !yearMonths.isEmpty {
            try c.encode(yearMonths.sorted(), forKey: .yearMonths)
            try c.encode(yearMonths.min()!, forKey: .yearMonth)
        }
        if !yearDays.isEmpty {
            try c.encode(yearDays.sorted(), forKey: .yearDays)
            try c.encode(yearDays.min()!, forKey: .yearDay)
        }
        try c.encode(patternMode, forKey: .patternMode)
        try c.encode(ordinal, forKey: .ordinal)
        try c.encode(weekdayOption, forKey: .weekdayOption)
        try c.encode(endType, forKey: .endType)
        try c.encodeIfPresent(endDateEpochDay, forKey: .endDateEpochDay)
    }

    private enum CodingKeys: String, CodingKey {
        case preset, frequency, interval, weekdays, monthDays, yearMonths, yearDays
        case patternMode, ordinal, weekdayOption, endType, endDateEpochDay, monthDay, yearMonth, yearDay
    }
}

struct ReminderSubtask: Codable, Identifiable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var title: String
    var completed: Bool = false
    /// Android's nested ListReminder. Its subtasks are intentionally always empty.
    var details: Reminder? = nil

    init(id: String = UUID().uuidString, title: String, completed: Bool = false, details: Reminder? = nil) {
        self.id = id
        self.title = title
        self.completed = completed
        self.details = details
    }

    /// The exact reminder used for this subtask's independent alarm.
    var notificationReminder: Reminder? {
        guard !completed, var detail = details, !detail.completed, detail.dateEnabled, detail.dueAt != nil else { return nil }
        detail.id = id
        detail.title = title
        detail.subtasks = []
        detail.sectionId = nil
        detail.countdownId = nil
        return detail
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = (try? c.decode(String.self, forKey: .id)) ?? ""
        id = rawId.isEmpty ? UUID().uuidString : rawId
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        completed = (try? c.decode(Bool.self, forKey: .completed)) ?? false
        if var detail = try? c.decodeIfPresent(Reminder.self, forKey: .details) {
            detail.subtasks = []
            details = detail
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(completed, forKey: .completed)
        if let details { var detail = details; detail.subtasks = []; try c.encode(detail, forKey: .details) }
    }

    private enum CodingKeys: String, CodingKey { case id, title, completed, details }
}

struct ReminderWebLink: Codable, Equatable, Hashable, Identifiable {
    var url: String
    var title: String = ""
    var icon: String = ""
    var state: BackupJSON? = nil

    var id: String { url }

    init(url: String, title: String = "", icon: String = "", state: BackupJSON? = nil) {
        self.url = url
        self.title = title
        self.icon = icon
        self.state = state
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        icon = (try? c.decodeIfPresent(String.self, forKey: .icon)) ?? ""
        state = try? c.decodeIfPresent(BackupJSON.self, forKey: .state)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(url, forKey: .url)
        if !title.isEmpty { try c.encode(title, forKey: .title) }
        if !icon.isEmpty { try c.encode(icon, forKey: .icon) }
        try c.encodeIfPresent(state, forKey: .state)
    }

    private enum CodingKeys: String, CodingKey {
        case url, title, icon, state
    }
}

struct Reminder: Codable, Identifiable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var title: String
    var notes: String = ""
    var completed: Bool = false
    var completedAt: Date? = nil
    var sectionId: String? = nil
    var createdAt: Date = Date()
    var dueAt: Date? = nil
    var priority: Int = 0
    var url: String = ""
    var webLinks: [ReminderWebLink] = []
    var dateEnabled: Bool = false
    var timeEnabled: Bool = false
    var timeZoneId: String? = nil
    var urgent: Bool = false
    var flagged: Bool = false
    var repeatRule: ReminderRepeatRule? = nil
    var earlyReminderMinutes: Int? = nil
    var tags: [String] = []
    var subtasks: [ReminderSubtask] = []
    var locationEnabled: Bool = false
    var locationPreset: ReminderLocationPreset = .none
    var locationName: String = ""
    var locationTrigger: LocationTriggerType = .arriving
    var locationLatitude: Double? = nil
    var locationLongitude: Double? = nil
    var whenMessagingEnabled: Bool = false
    var messagingContactName: String = ""
    var imageUris: [String] = []
    var isManualCategory: Bool = false
    var countdownId: String? = nil
    /// Mirrored from Apple Reminders, but the original was deleted there (shown struck through).
    var externalRemoved: Bool = false

    init(title: String) { self.title = title }

    var priorityLevel: ReminderPriority { ReminderPriority(rawValue: priority) ?? .none }

    var timeZone: TimeZone { timeZoneId.flatMap(TimeZone.init(identifier:)) ?? .current }

    /// Due date only when the date toggle is on.
    var effectiveDueAt: Date? { dateEnabled ? dueAt : nil }

    var isOverdue: Bool {
        guard !completed, let due = effectiveDueAt else { return false }
        if timeEnabled { return due < Date() }
        var cal = Calendar.current
        cal.timeZone = timeZone
        return cal.startOfDay(for: due) < cal.startOfDay(for: Date())
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func opt<T: Decodable>(_ k: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)).flatMap { $0 } }
        func val<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { opt(k) ?? d }
        let rawId: String = val(.id, "")
        id = rawId.isEmpty ? UUID().uuidString : rawId
        title = val(.title, "")
        notes = val(.notes, "")
        completed = val(.completed, false)
        completedAt = opt(.completedAt) as Date?
        let sec: String? = opt(.sectionId) as String?
        sectionId = (sec?.isEmpty ?? true) ? nil : sec
        createdAt = val(.createdAt, Date())
        dueAt = opt(.dueAt) as Date?
        priority = val(.priority, 0)
        url = val(.url, "")
        webLinks = val(.webLinks, [ReminderWebLink]())
        dateEnabled = c.contains(.dateEnabled) ? val(.dateEnabled, false) : dueAt != nil
        timeEnabled = val(.timeEnabled, false)
        let tz: String? = opt(.timeZoneId) as String?
        timeZoneId = (tz?.isEmpty ?? true) ? nil : tz
        urgent = val(.urgent, false)
        flagged = val(.flagged, false)
        let rule: ReminderRepeatRule? = opt(.repeatRule) as ReminderRepeatRule?
        repeatRule = (rule?.isActive ?? false) ? rule : nil
        earlyReminderMinutes = opt(.earlyReminderMinutes) as Int?
        tags = val(.tags, [String]()).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        subtasks = val(.subtasks, [ReminderSubtask]()).filter { !$0.title.trimmingCharacters(in: .whitespaces).isEmpty }
        locationEnabled = val(.locationEnabled, false)
        locationPreset = val(.locationPreset, ReminderLocationPreset.none)
        locationName = val(.locationName, "")
        locationTrigger = val(.locationTrigger, LocationTriggerType.arriving)
        locationLatitude = opt(.locationLatitude) as Double?
        locationLongitude = opt(.locationLongitude) as Double?
        whenMessagingEnabled = val(.whenMessagingEnabled, false)
        messagingContactName = val(.messagingContactName, "")
        imageUris = val(.imageUris, [String]())
        isManualCategory = val(.isManualCategory, false)
        countdownId = opt(.countdownId) as String?
        externalRemoved = val(.externalRemoved, false)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(notes, forKey: .notes)
        try c.encode(completed, forKey: .completed)
        try c.encodeIfPresent(completedAt, forKey: .completedAt)
        try c.encode(sectionId, forKey: .sectionId)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(dueAt, forKey: .dueAt)
        try c.encode(priority, forKey: .priority)
        if !url.isEmpty { try c.encode(url, forKey: .url) }
        if !webLinks.isEmpty { try c.encode(webLinks, forKey: .webLinks) }
        try c.encode(dateEnabled, forKey: .dateEnabled)
        try c.encode(timeEnabled, forKey: .timeEnabled)
        try c.encodeIfPresent(timeZoneId, forKey: .timeZoneId)
        try c.encode(urgent, forKey: .urgent)
        try c.encode(flagged, forKey: .flagged)
        if let r = repeatRule, r.isActive { try c.encode(r, forKey: .repeatRule) }
        try c.encodeIfPresent(earlyReminderMinutes, forKey: .earlyReminderMinutes)
        if !tags.isEmpty { try c.encode(tags, forKey: .tags) }
        if !subtasks.isEmpty { try c.encode(subtasks, forKey: .subtasks) }
        if locationEnabled { try c.encode(true, forKey: .locationEnabled) }
        if locationPreset != .none { try c.encode(locationPreset, forKey: .locationPreset) }
        if !locationName.isEmpty { try c.encode(locationName, forKey: .locationName) }
        if locationTrigger != .arriving { try c.encode(locationTrigger, forKey: .locationTrigger) }
        try c.encodeIfPresent(locationLatitude, forKey: .locationLatitude)
        try c.encodeIfPresent(locationLongitude, forKey: .locationLongitude)
        if whenMessagingEnabled { try c.encode(true, forKey: .whenMessagingEnabled) }
        if !messagingContactName.isEmpty { try c.encode(messagingContactName, forKey: .messagingContactName) }
        if !imageUris.isEmpty { try c.encode(imageUris, forKey: .imageUris) }
        if isManualCategory { try c.encode(true, forKey: .isManualCategory) }
        try c.encodeIfPresent(countdownId, forKey: .countdownId)
        if externalRemoved { try c.encode(true, forKey: .externalRemoved) }
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, notes, completed, completedAt, sectionId, createdAt, dueAt, priority, url, webLinks
        case dateEnabled, timeEnabled, timeZoneId, urgent, flagged, repeatRule, earlyReminderMinutes
        case tags, subtasks, locationEnabled, locationPreset, locationName, locationTrigger, locationLatitude, locationLongitude
        case whenMessagingEnabled, messagingContactName, imageUris, isManualCategory, countdownId, externalRemoved
    }
}

/// Early-alert options in minutes (nil = none), same list as Android's earlyReminderOptions().
enum EarlyReminder {
    static let options: [Int?] = [nil, 0, 5, 15, 30, 60, 120, 1440, 2880, 10080, 43200]

    static func label(_ minutes: Int?) -> String {
        switch minutes {
        case nil: String(localized: "None")
        case 0: String(localized: "On Time")
        case 5: String(localized: "5 minutes before")
        case 15: String(localized: "15 minutes before")
        case 30: String(localized: "30 minutes before")
        case 60: String(localized: "1 hour before")
        case 120: String(localized: "2 hours before")
        case 1440: String(localized: "1 day before")
        case 2880: String(localized: "2 days before")
        case 10080: String(localized: "1 week before")
        case 43200: String(localized: "1 month before")
        case let m?: String(localized: "\(m) minutes before")
        }
    }
}
