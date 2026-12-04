import SwiftUI

// Mirrors com.todo.app.TodoCalendar / CalendarEvent / CalendarPayload on Android
// (CalendarEventModels.kt). JSON keys match CalendarStore.writeCalendars / writeCalendarEvents
// so payloads stay interchangeable. Dates are encoded as epoch milliseconds.

// MARK: - Calendar

struct EventCalendar: Codable, Identifiable, Equatable, Hashable {
    static let personalId = "personal"
    static let workId = "work"
    static let personalArgb: UInt32 = 0xFF007AFF
    static let workArgb: UInt32 = 0xFFAF52DE

    var id: String = UUID().uuidString
    var name: String
    /// ARGB packed like Android Color.toArgb().
    var colorArgb: UInt32 = EventCalendar.personalArgb
    var eventAlerts: Bool = true
    var isVisible: Bool = true
    var subscriptionUrl: String? = nil
    var lastSyncedAt: Date? = nil
    var lastSyncError: String? = nil
    /// Set for calendars mirrored from Apple Calendar (never backed up or synced elsewhere).
    var externalSource: ExternalListSource? = nil

    var isExternal: Bool { externalSource != nil }

    init(
        id: String = UUID().uuidString,
        name: String,
        colorArgb: UInt32 = EventCalendar.personalArgb,
        eventAlerts: Bool = true,
        isVisible: Bool = true,
        subscriptionUrl: String? = nil
    ) {
        self.id = id
        self.name = name
        self.colorArgb = colorArgb
        self.eventAlerts = eventAlerts
        self.isVisible = isVisible
        self.subscriptionUrl = subscriptionUrl
    }

    var color: Color { Color(argb: colorArgb) }

    var isDefault: Bool { id == EventCalendar.personalId || id == EventCalendar.workId }

    var isSubscription: Bool {
        !(subscriptionUrl?.trimmingCharacters(in: .whitespaces).isEmpty ?? true)
    }

    static var defaults: [EventCalendar] {
        [
            EventCalendar(id: personalId, name: String(localized: "Personal"), colorArgb: personalArgb),
            EventCalendar(id: workId, name: String(localized: "Work"), colorArgb: workArgb),
        ]
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        if let signed = try? c.decode(Int64.self, forKey: .colorArgb) {
            colorArgb = UInt32(truncatingIfNeeded: signed)
        } else {
            colorArgb = EventCalendar.personalArgb
        }
        eventAlerts = (try? c.decode(Bool.self, forKey: .eventAlerts)) ?? true
        isVisible = (try? c.decode(Bool.self, forKey: .isVisible)) ?? true
        let sub = (try? c.decodeIfPresent(String.self, forKey: .subscriptionUrl)) ?? nil
        subscriptionUrl = (sub?.trimmingCharacters(in: .whitespaces).isEmpty ?? true) ? nil : sub
        lastSyncedAt = (try? c.decodeIfPresent(Date.self, forKey: .lastSyncedAt)) ?? nil
        let err = (try? c.decodeIfPresent(String.self, forKey: .lastSyncError)) ?? nil
        lastSyncError = (err?.isEmpty ?? true) ? nil : err
        externalSource = (try? c.decodeIfPresent(ExternalListSource.self, forKey: .externalSource)) ?? nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        // Android stores the color as a signed 32-bit Int.
        try c.encode(Int32(bitPattern: colorArgb), forKey: .colorArgb)
        try c.encode(eventAlerts, forKey: .eventAlerts)
        try c.encode(isVisible, forKey: .isVisible)
        if isSubscription { try c.encodeIfPresent(subscriptionUrl, forKey: .subscriptionUrl) }
        try c.encodeIfPresent(lastSyncedAt, forKey: .lastSyncedAt)
        if let lastSyncError, !lastSyncError.isEmpty { try c.encode(lastSyncError, forKey: .lastSyncError) }
        try c.encodeIfPresent(externalSource, forKey: .externalSource)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, colorArgb, eventAlerts, isVisible, subscriptionUrl, lastSyncedAt, lastSyncError, externalSource
    }
}

// MARK: - Opaque JSON (keeps Android-only fields such as "course" intact on round-trip)

indirect enum CalendarJSONValue: Codable, Hashable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([CalendarJSONValue])
    case object([String: CalendarJSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? c.decode(Int64.self) {
            self = .int(i)
        } else if let d = try? c.decode(Double.self) {
            self = .double(d)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([CalendarJSONValue].self) {
            self = .array(a)
        } else if let o = try? c.decode([String: CalendarJSONValue].self) {
            self = .object(o)
        } else {
            self = .null
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

// MARK: - Event

/// At most this many alerts beyond `alertMinutes` (Android MAX_EXTRA_EVENT_ALERTS).
let eventMaxExtraAlerts = 3

struct CalendarEvent: Codable, Identifiable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var calendarId: String = EventCalendar.personalId
    var title: String
    var notes: String = ""
    var url: String = ""
    var startAt: Date
    var endAt: Date
    var allDay: Bool = false
    var timeZoneId: String? = nil
    var repeatRule: ReminderRepeatRule? = nil
    var alertMinutes: Int? = nil
    var extraAlertMinutes: [Int] = []
    var flagged: Bool = false
    var travelTimeMinutes: Int? = nil
    var locationEnabled: Bool = false
    var locationPreset: ReminderLocationPreset = .none
    var locationName: String = ""
    var locationTrigger: LocationTriggerType = .arriving
    var whenMessagingEnabled: Bool = false
    var messagingContactName: String = ""
    var imageUris: [String] = []
    var externalUid: String? = nil
    var createdAt: Date = Date()
    /// Android course slot, kept verbatim.
    var course: CalendarJSONValue? = nil
    /// Epoch days (local date of an occurrence's start) on which a repeating event does not occur.
    var skipDates: Set<Int64> = []
    /// Countdown project this event is linked to (Android CalendarEvent.countdownId). A countdown that
    /// no longer exists counts as no link, so recovering a deleted countdown restores it.
    var countdownId: String? = nil
    /// Link to the Apple Calendar occurrence this event mirrors.
    var external: ExternalEventLink? = nil

    init(
        id: String = UUID().uuidString,
        calendarId: String = EventCalendar.personalId,
        title: String,
        startAt: Date,
        endAt: Date,
        allDay: Bool = false
    ) {
        self.id = id
        self.calendarId = calendarId
        self.title = title
        self.startAt = startAt
        self.endAt = max(endAt, startAt)
        self.allDay = allDay
    }

    var isRepeating: Bool { repeatRule?.isActive ?? false }

    /// Zone used to step repeats: the system zone for all-day events, else the event's own zone.
    var timeZone: TimeZone {
        if allDay { return .current }
        return timeZoneId.flatMap(TimeZone.init(identifier:)) ?? .current
    }

    /// Location text shown in rows ("" when no location).
    var location: String { locationEnabled ? locationName.trimmingCharacters(in: .whitespacesAndNewlines) : "" }

    /// All alert lead times (primary first), deduplicated.
    var allAlertMinutes: [Int] {
        guard let alertMinutes else { return [] }
        var out = [alertMinutes]
        for m in extraAlertMinutes where !out.contains(m) { out.append(m) }
        return Array(out.prefix(1 + eventMaxExtraAlerts))
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func opt<T: Decodable>(_ k: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)).flatMap { $0 } }
        func val<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { opt(k) ?? d }
        let rawId: String = val(.id, "")
        id = rawId.isEmpty ? UUID().uuidString : rawId
        let cal: String = val(.calendarId, "")
        calendarId = cal.isEmpty ? EventCalendar.personalId : cal
        title = val(.title, "")
        notes = val(.notes, "")
        url = val(.url, "")
        guard let start = opt(.startAt) as Date? else {
            throw DecodingError.keyNotFound(CodingKeys.startAt, .init(codingPath: c.codingPath, debugDescription: "Missing startAt"))
        }
        startAt = start
        endAt = max(opt(.endAt) as Date? ?? start, start)
        allDay = val(.allDay, false)
        let tz: String? = opt(.timeZoneId) as String?
        timeZoneId = (tz?.isEmpty ?? true) ? nil : tz
        let rule: ReminderRepeatRule? = opt(.repeatRule) as ReminderRepeatRule?
        repeatRule = (rule?.isActive ?? false) ? rule : nil
        alertMinutes = opt(.alertMinutes) as Int?
        extraAlertMinutes = val(.extraAlertMinutes, [Int]())
        flagged = val(.flagged, false)
        travelTimeMinutes = opt(.travelTimeMinutes) as Int?
        locationEnabled = val(.locationEnabled, false)
        locationPreset = val(.locationPreset, ReminderLocationPreset.none)
        locationName = val(.locationName, "")
        locationTrigger = val(.locationTrigger, LocationTriggerType.arriving)
        whenMessagingEnabled = val(.whenMessagingEnabled, false)
        messagingContactName = val(.messagingContactName, "")
        imageUris = val(.imageUris, [String]()).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let uid: String? = opt(.externalUid) as String?
        externalUid = (uid?.isEmpty ?? true) ? nil : uid
        createdAt = val(.createdAt, Date())
        course = opt(.course) as CalendarJSONValue?
        skipDates = Set(val(.skipDates, [Int64]()))
        let cd: String? = opt(.countdownId) as String?
        countdownId = (cd?.isEmpty ?? true) ? nil : cd
        external = opt(.external) as ExternalEventLink?
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(calendarId, forKey: .calendarId)
        try c.encode(title, forKey: .title)
        try c.encode(notes, forKey: .notes)
        try c.encode(url, forKey: .url)
        try c.encode(startAt, forKey: .startAt)
        try c.encode(endAt, forKey: .endAt)
        try c.encode(allDay, forKey: .allDay)
        if let timeZoneId, !timeZoneId.isEmpty { try c.encode(timeZoneId, forKey: .timeZoneId) }
        if let r = repeatRule, r.isActive { try c.encode(r, forKey: .repeatRule) }
        try c.encodeIfPresent(alertMinutes, forKey: .alertMinutes)
        if !extraAlertMinutes.isEmpty { try c.encode(extraAlertMinutes, forKey: .extraAlertMinutes) }
        try c.encode(flagged, forKey: .flagged)
        try c.encodeIfPresent(travelTimeMinutes, forKey: .travelTimeMinutes)
        try c.encode(locationEnabled, forKey: .locationEnabled)
        try c.encode(locationPreset, forKey: .locationPreset)
        try c.encode(locationName, forKey: .locationName)
        try c.encode(locationTrigger, forKey: .locationTrigger)
        try c.encode(whenMessagingEnabled, forKey: .whenMessagingEnabled)
        try c.encode(messagingContactName, forKey: .messagingContactName)
        try c.encode(imageUris, forKey: .imageUris)
        if let externalUid, !externalUid.isEmpty { try c.encode(externalUid, forKey: .externalUid) }
        try c.encode(createdAt, forKey: .createdAt)
        if let course, course != .null { try c.encode(course, forKey: .course) }
        if !skipDates.isEmpty { try c.encode(skipDates.sorted(), forKey: .skipDates) }
        if let countdownId, !countdownId.isEmpty { try c.encode(countdownId, forKey: .countdownId) }
        try c.encodeIfPresent(external, forKey: .external)
    }

    private enum CodingKeys: String, CodingKey {
        case id, calendarId, title, notes, url, startAt, endAt, allDay, timeZoneId, repeatRule
        case alertMinutes, extraAlertMinutes, flagged, travelTimeMinutes
        case locationEnabled, locationPreset, locationName, locationTrigger
        case whenMessagingEnabled, messagingContactName, imageUris, externalUid, createdAt, course, skipDates, countdownId, external
    }
}

/// One occurrence of an Apple Calendar event, as mirrored into Chrono. Apple's repeating events
/// arrive as separate occurrences (repeatRule stays nil) so Apple's exceptions are kept exactly.
struct ExternalEventLink: Codable, Hashable {
    /// EKEvent.eventIdentifier (shared by every occurrence of a series).
    var seriesId: String
    /// Original start of this occurrence (EKEvent.occurrenceDate).
    var occurrenceDate: Date
    var isRecurring: Bool = false
    var isDetached: Bool = false
    /// Human-readable repeat summary of the series, for display.
    var seriesRule: ReminderRepeatRule? = nil
    /// EKEventAvailability raw value (busy, free, tentative, unavailable).
    var availability: Int? = nil
    /// EKEventStatus raw value.
    var status: Int? = nil
    var organizer: String? = nil
    var attendees: [Attendee] = []
    /// Deleted in Apple Calendar; kept struck through until the user picks what to do.
    var removed: Bool = false

    struct Attendee: Codable, Hashable {
        var name: String
        var email: String? = nil
        /// EKParticipantStatus raw value.
        var status: Int = 0
        var isCurrentUser: Bool = false
    }
}

/// Root of Documents/calendar.json: {"version":1,"calendars":[...],"events":[...]}.
struct CalendarPayload: Codable {
    var version: Int = 1
    var calendars: [EventCalendar]
    var events: [CalendarEvent]

    init(calendars: [EventCalendar], events: [CalendarEvent]) {
        self.calendars = calendars
        self.events = events
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decode(Int.self, forKey: .version)) ?? 1
        // Decode element by element so one bad entry does not drop the whole payload.
        let rawCalendars = (try? c.decode([CalendarLossy<EventCalendar>].self, forKey: .calendars)) ?? []
        calendars = rawCalendars.compactMap(\.value).filter { !$0.id.isEmpty && !$0.name.isEmpty }
        let rawEvents = (try? c.decode([CalendarLossy<CalendarEvent>].self, forKey: .events)) ?? []
        events = rawEvents.compactMap(\.value)
    }

    private enum CodingKeys: String, CodingKey { case version, calendars, events }
}

/// Decodes to nil instead of throwing.
struct CalendarLossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

// MARK: - Occurrences

/// One concrete appearance of an event (a repeating event yields many).
struct EventOccurrence: Identifiable, Hashable {
    let event: CalendarEvent
    let start: Date
    let end: Date

    var id: String { "\(event.id)@\(Int64(start.timeIntervalSince1970 * 1000))" }
}

enum EventRecurrence {
    /// Local dates (start-of-day in `cal`) covered by the event's first occurrence: start and
    /// inclusive end day (an end exactly at midnight does not cover that day). Port of eventSpanDates.
    static func spanDays(_ e: CalendarEvent, cal: Calendar = .current) -> (start: Date, end: Date) {
        let startDay = cal.startOfDay(for: e.startAt)
        let end = max(e.endAt, e.startAt)
        let rawEndDay = cal.startOfDay(for: end)
        if (e.allDay || end == rawEndDay) && rawEndDay > startDay {
            return (startDay, cal.date(byAdding: .day, value: -1, to: rawEndDay) ?? rawEndDay)
        }
        return (startDay, max(rawEndDay, startDay))
    }

    /// Number of extra days an occurrence spans beyond its first day.
    static func extraSpanDays(_ e: CalendarEvent, cal: Calendar = .current) -> Int {
        let (s, en) = spanDays(e, cal: cal)
        return max(0, cal.dateComponents([.day], from: s, to: en).day ?? 0)
    }

    /// End of an occurrence that starts at `start`.
    static func occurrenceEnd(_ e: CalendarEvent, start: Date, cal: Calendar = .current) -> Date {
        if e.allDay {
            let day = cal.startOfDay(for: start)
            return cal.date(byAdding: .day, value: extraSpanDays(e, cal: cal) + 1, to: day) ?? start.addingTimeInterval(86_400)
        }
        return start.addingTimeInterval(max(0, e.endAt.timeIntervalSince(e.startAt)))
    }

    /// Epoch day of the local date of `date` (skipDates key).
    static func epochDay(_ date: Date) -> Int64 {
        RepeatEngine.epochDay(for: date, in: .current)
    }

    /// Presets RepeatEngine computes straight from the anchor (no month-end drift).
    private static func isAnchored(_ rule: ReminderRepeatRule) -> Bool {
        switch rule.preset {
        case .hourly, .daily, .weekly, .biweekly, .monthly, .every3Months, .every6Months, .yearly: return true
        case .custom: return rule.frequency == .hourly || rule.frequency == .daily
        default: return false
        }
    }

    /// Proxy reminder so RepeatEngine can step the event's rule.
    private static func proxy(_ e: CalendarEvent, rule: ReminderRepeatRule) -> Reminder {
        var r = Reminder(title: e.title)
        r.dateEnabled = true
        r.timeEnabled = !e.allDay
        r.dueAt = e.startAt
        r.repeatRule = rule
        r.timeZoneId = e.allDay ? nil : e.timeZone.identifier
        return r
    }

    /// Next occurrence start strictly after `after`, nil when the repeat ended.
    static func nextStart(of e: CalendarEvent, after: Date) -> Date? {
        guard let rule = e.repeatRule, rule.isActive else { return e.startAt > after ? e.startAt : nil }
        if e.startAt > after { return e.startAt }
        let r = proxy(e, rule: rule)
        return RepeatEngine.nextOccurrence(for: r, from: e.startAt, now: after)
    }

    /// Occurrences overlapping [rangeStart, rangeEnd), sorted by start. Skipped dates excluded.
    static func occurrences(of e: CalendarEvent, from rangeStart: Date, to rangeEnd: Date, cal: Calendar = .current, limit: Int = 1000) -> [EventOccurrence] {
        guard rangeEnd > rangeStart else { return [] }

        func overlaps(_ s: Date, _ en: Date) -> Bool {
            if en > s { return s < rangeEnd && en > rangeStart }
            return s >= rangeStart && s < rangeEnd
        }

        guard let rule = e.repeatRule, rule.isActive else {
            let en = occurrenceEnd(e, start: e.startAt, cal: cal)
            guard overlaps(e.startAt, en), !e.skipDates.contains(epochDay(e.startAt)) else { return [] }
            return [EventOccurrence(event: e, start: e.startAt, end: en)]
        }

        let r = proxy(e, rule: rule)
        let anchored = isAnchored(rule)
        // Longest possible occurrence, so the fast-forward never skips one still overlapping the range.
        let maxLength = occurrenceEnd(e, start: e.startAt, cal: cal).timeIntervalSince(e.startAt) + 7_200
        let threshold = rangeStart.addingTimeInterval(-maxLength)

        var cursor: Date?
        if e.startAt >= threshold {
            cursor = e.startAt
        } else {
            cursor = RepeatEngine.nextOccurrence(for: r, from: e.startAt, now: threshold)
        }

        var out: [EventOccurrence] = []
        var guardCount = 0
        while let s = cursor, s < rangeEnd, guardCount < 2_000, out.count < limit {
            guardCount += 1
            let en = occurrenceEnd(e, start: s, cal: cal)
            if overlaps(s, en) && !e.skipDates.contains(epochDay(s)) {
                out.append(EventOccurrence(event: e, start: s, end: en))
            }
            let next: Date?
            if anchored {
                next = RepeatEngine.nextOccurrence(for: r, from: e.startAt, now: s)
            } else {
                var stepper = r
                stepper.dueAt = s
                next = RepeatEngine.nextOccurrence(for: stepper, from: s, now: s)
            }
            guard let next, next > s else { break }
            cursor = next
        }
        return out
    }

    /// Occurrence of `e` that starts at `start` (or the base event when none matches).
    static func occurrence(of e: CalendarEvent, startingAt start: Date?) -> EventOccurrence {
        if let start {
            return EventOccurrence(event: e, start: start, end: occurrenceEnd(e, start: start))
        }
        return EventOccurrence(event: e, start: e.startAt, end: occurrenceEnd(e, start: e.startAt))
    }
}

// MARK: - Labels

enum EventLabels {
    /// Alert options (minutes before start; nil = none), same list as Android earlyReminderOptions().
    static let alertOptions: [Int?] = EarlyReminder.options

    static func alert(_ minutes: Int?) -> String {
        minutes == 0 ? String(localized: "At time of event") : EarlyReminder.label(minutes)
    }

    /// Port of travelTimeOptions().
    static let travelOptions: [Int?] = [nil, 5, 15, 30, 60, 90, 120]

    static func travel(_ minutes: Int?) -> String {
        switch minutes {
        case nil: String(localized: "None")
        case 5: String(localized: "5 minutes")
        case 15: String(localized: "15 minutes")
        case 30: String(localized: "30 minutes")
        case 60: String(localized: "1 hour")
        case 90: String(localized: "1 hour, 30 minutes")
        case 120: String(localized: "2 hours")
        case let m?: String(localized: "\(m) minutes")
        }
    }

    static func repeatText(_ rule: ReminderRepeatRule?) -> String? {
        guard let rule, rule.isActive else { return nil }
        return RepeatEngine.summary(rule)
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// "all-day", "9:00 AM – 10:00 AM" or, for an occurrence crossing midnight on `day`,
    /// "Starts 11:00 PM" / "Ends 1:00 AM" like Apple Calendar.
    static func timeRange(_ occ: EventOccurrence, on day: Date? = nil, cal: Calendar = .current) -> String {
        if occ.event.allDay { return String(localized: "all-day") }
        if let day {
            let dayStart = cal.startOfDay(for: day)
            let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
            let startsBefore = occ.start < dayStart
            let endsAfter = occ.end > dayEnd
            if startsBefore && endsAfter { return String(localized: "all-day") }
            if startsBefore { return String(localized: "Ends \(time(occ.end))") }
            if endsAfter { return String(localized: "Starts \(time(occ.start))") }
        }
        if occ.end <= occ.start { return time(occ.start) }
        return "\(time(occ.start)) – \(time(occ.end))"
    }

    /// Detail-page date lines: ("Saturday, Nov 29, 2026", "from 9:00 AM to 10:00 AM").
    static func detailLines(_ occ: EventOccurrence, cal: Calendar = .current) -> (String, String?) {
        let fullDay = Date.FormatStyle().weekday(.wide).month(.abbreviated).day().year()
        if occ.event.allDay {
            let lastDay = cal.date(byAdding: .day, value: -1, to: occ.end) ?? occ.start
            if cal.isDate(lastDay, inSameDayAs: occ.start) || lastDay < occ.start {
                return (occ.start.formatted(fullDay), String(localized: "all-day"))
            }
            return (
                String(localized: "from \(occ.start.formatted(fullDay))"),
                String(localized: "to \(lastDay.formatted(fullDay))")
            )
        }
        if cal.isDate(occ.start, inSameDayAs: occ.end) || occ.end <= occ.start {
            return (occ.start.formatted(fullDay), String(localized: "from \(time(occ.start)) to \(time(occ.end))"))
        }
        let withTime = Date.FormatStyle().month(.abbreviated).day().year().hour().minute()
        return (
            String(localized: "from \(occ.start.formatted(withTime))"),
            String(localized: "to \(occ.end.formatted(withTime))")
        )
    }
}

/// Apple Calendar colors used by the calendar screens.
enum CalendarColors {
    /// Today red (FF3B30 light / FF453A dark).
    static let todayRed = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 1, green: 0x45 / 255, blue: 0x3A / 255, alpha: 1)
        : UIColor(red: 1, green: 0x3B / 255, blue: 0x30 / 255, alpha: 1) })

    /// Task blue (007AFF light / 0A84FF dark) used for day numbers that have items.
    static let taskBlue = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0x0A / 255, green: 0x84 / 255, blue: 1, alpha: 1)
        : UIColor(red: 0, green: 0x7A / 255, blue: 1, alpha: 1) })
}
