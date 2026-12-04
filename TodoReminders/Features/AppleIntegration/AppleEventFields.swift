import EventKit
import Foundation

/// The Apple Calendar fields that Chrono mirrors for one event occurrence, in Chrono's units.
/// Like AppleReminderFields, one value per occurrence is kept as the last synced baseline.
struct AppleEventFields: Codable, Equatable {
    var calendarId: String
    var title: String = ""
    var notes: String = ""
    var url: String = ""
    var allDay: Bool = false
    var startAt: Date
    /// Exclusive end. All-day events end at midnight after their last day.
    var endAt: Date
    /// nil = floating time.
    var timeZoneId: String? = nil
    /// Minutes before the start, in Apple's order.
    var alerts: [Int] = []
    var location: String = ""

    enum Field: String, CaseIterable, Codable {
        case calendar, title, notes, url, time, alerts, location

        var title: String {
            switch self {
            case .calendar: String(localized: "Calendar")
            case .title: String(localized: "Title")
            case .notes: String(localized: "Notes")
            case .url: String(localized: "URL")
            case .time: String(localized: "Date & Time")
            case .alerts: String(localized: "Alert")
            case .location: String(localized: "Location")
            }
        }
    }

    func same(_ field: Field, as other: AppleEventFields) -> Bool {
        switch field {
        case .calendar: calendarId == other.calendarId
        case .title: title == other.title
        case .notes: notes == other.notes
        case .url: url == other.url
        case .time:
            allDay == other.allDay && Self.seconds(startAt) == Self.seconds(other.startAt)
                && Self.seconds(endAt) == Self.seconds(other.endAt)
                && (allDay || timeZoneId == other.timeZoneId)
        case .alerts: Set(alerts) == Set(other.alerts)
        case .location: location == other.location
        }
    }

    mutating func copy(_ field: Field, from other: AppleEventFields) {
        switch field {
        case .calendar: calendarId = other.calendarId
        case .title: title = other.title
        case .notes: notes = other.notes
        case .url: url = other.url
        case .time: allDay = other.allDay; startAt = other.startAt; endAt = other.endAt; timeZoneId = other.timeZoneId
        case .alerts: alerts = other.alerts
        case .location: location = other.location
        }
    }

    private static func seconds(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970.rounded()) }

    // MARK: Chrono

    init(event e: CalendarEvent, calendarId: String) {
        self.calendarId = calendarId
        title = e.title
        notes = e.notes
        url = e.url.trimmingCharacters(in: .whitespacesAndNewlines)
        allDay = e.allDay
        if e.allDay {
            let cal = Calendar.current
            let span = EventRecurrence.spanDays(e, cal: cal)
            startAt = span.start
            endAt = cal.date(byAdding: .day, value: 1, to: span.end) ?? span.end.addingTimeInterval(86_400)
            timeZoneId = nil
        } else {
            startAt = e.startAt
            endAt = max(e.endAt, e.startAt)
            timeZoneId = e.timeZoneId
        }
        alerts = e.allAlertMinutes
        location = e.location
    }

    func apply(_ field: Field, to e: inout CalendarEvent) {
        switch field {
        case .calendar: break // mapped to a Chrono calendar by the caller
        case .title: e.title = title
        case .notes: e.notes = notes
        case .url: e.url = url
        case .time:
            e.allDay = allDay
            e.startAt = startAt
            e.endAt = max(endAt, startAt)
            e.timeZoneId = allDay ? nil : timeZoneId
        case .alerts:
            e.alertMinutes = alerts.first
            e.extraAlertMinutes = Array(alerts.dropFirst().prefix(eventMaxExtraAlerts))
        case .location:
            let trimmed = location.trimmingCharacters(in: .whitespacesAndNewlines)
            e.locationEnabled = !trimmed.isEmpty
            e.locationName = trimmed
            e.locationPreset = trimmed.isEmpty ? .none : .custom
        }
    }

    func makeEvent(calendarId chronoCalendarId: String, createdAt: Date?) -> CalendarEvent {
        var e = CalendarEvent(calendarId: chronoCalendarId, title: title, startAt: startAt, endAt: endAt, allDay: allDay)
        for field in Field.allCases { apply(field, to: &e) }
        if let createdAt { e.createdAt = createdAt }
        return e
    }

    // MARK: EventKit

    init(ek: EKEvent) {
        calendarId = ek.calendar?.calendarIdentifier ?? ""
        title = ek.title ?? ""
        notes = ek.notes ?? ""
        url = ek.url?.absoluteString ?? ""
        allDay = ek.isAllDay
        let start: Date = ek.startDate ?? Date()
        let end: Date = ek.endDate ?? start
        if ek.isAllDay {
            let cal = Calendar.current
            startAt = cal.startOfDay(for: start)
            // EventKit ends all-day events at 23:59:59 of the last day.
            let lastDay = cal.startOfDay(for: max(start, end.addingTimeInterval(-1)))
            endAt = cal.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay.addingTimeInterval(86_400)
            timeZoneId = nil
        } else {
            startAt = start
            endAt = max(end, start)
            timeZoneId = ek.timeZone?.identifier
        }
        alerts = (ek.alarms ?? []).compactMap { alarm in
            guard alarm.absoluteDate == nil, alarm.structuredLocation == nil else { return nil }
            return max(0, Int((-alarm.relativeOffset / 60).rounded()))
        }
        location = (ek.location ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func write(_ fields: Set<Field>, to ek: EKEvent, calendars: [String: EKCalendar]) throws {
        if fields.contains(.calendar) {
            guard let calendar = calendars[calendarId] else { throw AppleSyncError.listUnavailable }
            guard calendar.allowsContentModifications else { throw AppleSyncError.readOnly }
            ek.calendar = calendar
        }
        if fields.contains(.title) { ek.title = title }
        if fields.contains(.notes) { ek.notes = notes.isEmpty ? nil : notes }
        if fields.contains(.url) { ek.url = url.isEmpty ? nil : URL(string: url) }
        if fields.contains(.time) {
            ek.isAllDay = allDay
            ek.startDate = startAt
            ek.endDate = allDay ? max(startAt, endAt.addingTimeInterval(-1)) : max(endAt, startAt)
            ek.timeZone = allDay ? nil : timeZoneId.flatMap(TimeZone.init(identifier:))
        }
        if fields.contains(.alerts) {
            let kept = (ek.alarms ?? []).filter { $0.absoluteDate != nil || $0.structuredLocation != nil }
            var alarms = kept
            for minutes in alerts { alarms.append(EKAlarm(relativeOffset: -TimeInterval(max(0, minutes) * 60))) }
            ek.alarms = alarms
        }
        if fields.contains(.location), (ek.location ?? "") != location {
            ek.structuredLocation = nil
            ek.location = location.isEmpty ? nil : location
        }
    }

    // MARK: Display

    func display(_ field: Field, calendarName: (String) -> String) -> String {
        switch field {
        case .calendar: return calendarName(calendarId)
        case .title: return title.isEmpty ? "—" : title
        case .notes: return notes.isEmpty ? "—" : notes
        case .url: return url.isEmpty ? "—" : url
        case .time:
            if allDay {
                return startAt.formatted(date: .abbreviated, time: .omitted)
            }
            return startAt.formatted(date: .abbreviated, time: .shortened) + " – " + endAt.formatted(date: .omitted, time: .shortened)
        case .alerts:
            guard !alerts.isEmpty else { return String(localized: "None") }
            return alerts.map { String(localized: "\($0) min before") }.joined(separator: ", ")
        case .location: return location.isEmpty ? "—" : location
        }
    }
}

extension ExternalEventLink {
    /// Meta details of an EventKit occurrence (series, attendees, availability).
    init(ek: EKEvent) {
        let recurring = ek.hasRecurrenceRules || ek.isDetached
        self.init(
            seriesId: ek.eventIdentifier ?? ek.calendarItemIdentifier,
            occurrenceDate: ek.occurrenceDate ?? ek.startDate ?? Date(),
            isRecurring: recurring,
            isDetached: ek.isDetached,
            seriesRule: ek.recurrenceRules?.first.map(AppleRecurrence.chronoRule(from:)),
            availability: ek.availability.rawValue,
            status: ek.status.rawValue,
            organizer: ek.organizer.map(Self.name(of:)),
            attendees: (ek.attendees ?? []).map { p in
                Attendee(name: Self.name(of: p), email: Self.email(of: p), status: p.participantStatus.rawValue, isCurrentUser: p.isCurrentUser)
            },
            removed: false
        )
    }

    private static func email(of p: EKParticipant) -> String? {
        let raw = p.url.absoluteString
        guard raw.lowercased().hasPrefix("mailto:") else { return nil }
        return String(raw.dropFirst(7))
    }

    private static func name(of p: EKParticipant) -> String {
        if let name = p.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return name }
        return email(of: p) ?? p.url.absoluteString
    }

    /// Key of one occurrence: the series id plus the original date for repeating events.
    var syncKey: String {
        isRecurring ? "\(seriesId)|\(Int64(occurrenceDate.timeIntervalSince1970.rounded()))" : seriesId
    }
}
