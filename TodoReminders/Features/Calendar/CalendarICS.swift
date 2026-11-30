import Foundation

/// Port of Android IcsSubscription.kt: fetches an iCalendar feed and parses its VEVENTs.
enum CalendarICS {
    struct Feed {
        var calendarName: String?
        var events: [CalendarEvent]
    }

    enum FetchError: LocalizedError {
        case badURL
        case http(Int)
        case unreadable

        var errorDescription: String? {
            switch self {
            case .badURL: String(localized: "Invalid subscription URL")
            case .http(let code): String(localized: "HTTP \(code)")
            case .unreadable: String(localized: "The calendar data could not be read")
            }
        }
    }

    /// webcal:// and bare hosts become https:// (normalizeSubscriptionUrl).
    static func normalizeURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("webcal://") { return "https://" + trimmed.dropFirst("webcal://".count) }
        if lower.hasPrefix("webcals://") { return "https://" + trimmed.dropFirst("webcals://".count) }
        if !trimmed.isEmpty && !trimmed.contains("://") { return "https://" + trimmed }
        return trimmed
    }

    static func fetch(_ rawURL: String) async throws -> Feed {
        guard let url = URL(string: normalizeURL(rawURL)), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { throw FetchError.badURL }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("text/calendar, text/plain, */*", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw FetchError.http(http.statusCode)
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw FetchError.unreadable
        }
        return parse(text)
    }

    // MARK: - Parsing

    private typealias Property = (params: [String: String], value: String)

    static func parse(_ raw: String, zone: TimeZone = .current) -> Feed {
        var calendarName: String?
        var events: [CalendarEvent] = []
        var inEvent = false
        var inAlarm = false
        var props: [String: Property] = [:]
        var exdates: [Property] = []
        var alarms: [Int] = []

        for line in unfold(raw) {
            let upper = line.uppercased()
            if upper == "BEGIN:VEVENT" {
                inEvent = true
                inAlarm = false
                props = [:]
                exdates = []
                alarms = []
            } else if inEvent && upper == "BEGIN:VALARM" {
                inAlarm = true
            } else if inEvent && upper == "END:VALARM" {
                inAlarm = false
            } else if upper == "END:VEVENT" {
                if inEvent, let e = buildEvent(props, exdates: exdates, alarms: alarms, zone: zone) { events.append(e) }
                inEvent = false
                props = [:]
            } else if !inEvent {
                guard let (name, _, value) = split(line) else { continue }
                if name.uppercased() == "X-WR-CALNAME", calendarName == nil {
                    let n = unescape(value).trimmingCharacters(in: .whitespaces)
                    if !n.isEmpty { calendarName = n }
                }
            } else {
                guard let (name, params, value) = split(line) else { continue }
                let key = name.uppercased()
                if inAlarm {
                    if key == "TRIGGER", params["RELATED"]?.uppercased() != "END", let m = triggerMinutes(value) { alarms.append(m) }
                } else if key == "EXDATE" {
                    exdates.append((params, value))
                } else {
                    props[key] = (params, value)
                }
            }
        }
        return Feed(calendarName: calendarName, events: events)
    }

    private static func unfold(_ raw: String) -> [String] {
        let physical = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var result: [String] = []
        for line in physical {
            if (line.hasPrefix(" ") || line.hasPrefix("\t")), !result.isEmpty {
                result[result.count - 1] += String(line.dropFirst())
            } else if !line.isEmpty {
                result.append(line)
            }
        }
        return result
    }

    private static func split(_ line: String) -> (String, [String: String], String)? {
        guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { return nil }
        let head = line[..<colon]
        let value = String(line[line.index(after: colon)...])
        let parts = head.split(separator: ";", omittingEmptySubsequences: false)
        guard let first = parts.first else { return nil }
        var params: [String: String] = [:]
        for part in parts.dropFirst() {
            guard let eq = part.firstIndex(of: "="), eq != part.startIndex else { continue }
            let k = part[..<eq].trimmingCharacters(in: .whitespaces).uppercased()
            let v = part[part.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            params[k] = v
        }
        return (first.trimmingCharacters(in: .whitespaces), params, value)
    }

    private static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\,", with: ",")
            .replacingOccurrences(of: "\\;", with: ";")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    private struct Moment {
        let date: Date
        let allDay: Bool
        let timeZone: TimeZone?
    }

    private static func gregorian(_ tz: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tz
        return c
    }

    private static func parseDate(_ params: [String: String], _ rawValue: String, zone: TimeZone) -> Moment? {
        let value = rawValue.trimmingCharacters(in: .whitespaces)
        let digits = Array(value)
        let dateOnly = params["VALUE"]?.uppercased() == "DATE" || (value.count == 8 && value.allSatisfy(\.isNumber))
        func num(_ from: Int, _ len: Int) -> Int? {
            guard digits.count >= from + len else { return nil }
            return Int(String(digits[from..<(from + len)]))
        }
        guard let y = num(0, 4), let mo = num(4, 2), let d = num(6, 2) else { return nil }
        if dateOnly {
            guard let date = gregorian(zone).date(from: DateComponents(year: y, month: mo, day: d)) else { return nil }
            return Moment(date: date, allDay: true, timeZone: nil)
        }
        guard digits.count >= 15, digits[8] == "T" || digits[8] == "t",
              let h = num(9, 2), let mi = num(11, 2), let s = num(13, 2) else { return nil }
        let isUtc = value.hasSuffix("Z") || value.hasSuffix("z")
        let tz: TimeZone
        if isUtc {
            tz = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        } else {
            tz = params["TZID"].flatMap(TimeZone.init(identifier:)) ?? zone
        }
        guard let date = gregorian(tz).date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s)) else { return nil }
        return Moment(date: date, allDay: false, timeZone: tz)
    }

    private static func buildEvent(_ props: [String: Property], exdates: [Property], alarms: [Int], zone: TimeZone) -> CalendarEvent? {
        guard let startProp = props["DTSTART"], let start = parseDate(startProp.params, startProp.value, zone: zone) else { return nil }
        let end = props["DTEND"].flatMap { parseDate($0.params, $0.value, zone: zone) }
        let endDate: Date
        if let end {
            endDate = max(end.date, start.date)
        } else if start.allDay {
            endDate = gregorian(zone).date(byAdding: .day, value: 1, to: start.date) ?? start.date.addingTimeInterval(86_400)
        } else {
            endDate = start.date.addingTimeInterval(3600)
        }

        func text(_ key: String) -> String {
            props[key].map { unescape($0.value).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        }
        let summary = text("SUMMARY")
        var e = CalendarEvent(title: summary.isEmpty ? String(localized: "Untitled Event") : summary,
                              startAt: start.date, endAt: endDate, allDay: start.allDay)
        e.notes = text("DESCRIPTION")
        e.url = props["URL"]?.value.trimmingCharacters(in: .whitespaces) ?? ""
        let location = text("LOCATION")
        if !location.isEmpty {
            e.locationEnabled = true
            e.locationPreset = .custom
            e.locationName = location
        }
        let uid = props["UID"]?.value.trimmingCharacters(in: .whitespaces) ?? ""
        e.externalUid = uid.isEmpty ? nil : uid
        e.timeZoneId = start.timeZone?.identifier
        e.repeatRule = props["RRULE"].flatMap { parseRRule($0.value) }
        if e.isRepeating {
            var skips: Set<Int64> = []
            let exclusionZone = e.timeZone ?? zone
            for (params, raw) in exdates {
                for v in raw.split(separator: ",") {
                    if let m = parseDate(params, String(v), zone: zone) {
                        skips.insert(RepeatEngine.epochDay(for: m.date, in: exclusionZone))
                    }
                }
            }
            e.skipDates = skips
        }
        var uniqueAlarms: [Int] = []
        for a in alarms where !uniqueAlarms.contains(a) { uniqueAlarms.append(a) }
        e.alertMinutes = uniqueAlarms.first
        e.extraAlertMinutes = Array(uniqueAlarms.dropFirst().prefix(eventMaxExtraAlerts))
        return e
    }

    /// Port of parseIcsRrule.
    static func parseRRule(_ raw: String) -> ReminderRepeatRule? {
        var parts: [String: String] = [:]
        for token in raw.split(separator: ";") {
            guard let eq = token.firstIndex(of: "="), eq != token.startIndex else { continue }
            parts[token[..<eq].trimmingCharacters(in: .whitespaces).uppercased()] =
                token[token.index(after: eq)...].trimmingCharacters(in: .whitespaces).uppercased()
        }
        guard let freq = parts["FREQ"] else { return nil }
        let interval = max(1, Int(parts["INTERVAL"] ?? "") ?? 1)

        var rule = ReminderRepeatRule()
        switch freq {
        case "HOURLY": rule.frequency = .hourly
        case "DAILY": rule.frequency = .daily
        case "WEEKLY": rule.frequency = .weekly
        case "MONTHLY": rule.frequency = .monthly
        case "YEARLY": rule.frequency = .yearly
        default: return nil
        }
        let byDay = parts["BYDAY"]
        let byMonthDay = parts["BYMONTHDAY"]
        switch true {
        case interval == 1 && freq == "DAILY": rule.preset = .daily
        case interval == 1 && freq == "WEEKLY" && byDay == nil: rule.preset = .weekly
        case interval == 2 && freq == "WEEKLY" && byDay == nil: rule.preset = .biweekly
        case interval == 1 && freq == "MONTHLY" && byDay == nil && byMonthDay == nil: rule.preset = .monthly
        case interval == 3 && freq == "MONTHLY": rule.preset = .every3Months
        case interval == 6 && freq == "MONTHLY": rule.preset = .every6Months
        case interval == 1 && freq == "YEARLY": rule.preset = .yearly
        default: rule.preset = .custom
        }
        rule.interval = interval
        let isoDays: [String: Int] = ["MO": 1, "TU": 2, "WE": 3, "TH": 4, "FR": 5, "SA": 6, "SU": 7]
        rule.weekdays = Set((byDay ?? "").split(separator: ",").compactMap { isoDays[String($0.suffix(2))] })
        rule.monthDays = Set((byMonthDay ?? "").split(separator: ",").compactMap { Int($0) }.filter { (1...31).contains($0) })
        if let until = parts["UNTIL"], let m = parseDate([:], until, zone: .current) {
            rule.endType = .onDate
            rule.endDateEpochDay = RepeatEngine.epochDay(for: m.date, in: .current)
        }
        return rule
    }

    /// Minutes before start for a VALARM TRIGGER such as -PT15M, -P1D or -PT1H30M.
    static func triggerMinutes(_ raw: String) -> Int? {
        let v = raw.trimmingCharacters(in: .whitespaces).uppercased()
        let negative = v.hasPrefix("-")
        if !negative && v != "PT0S" && v != "P0D" && v != "PT0M" { return nil }
        var body = Substring(v)
        if body.hasPrefix("-") || body.hasPrefix("+") { body = body.dropFirst() }
        guard body.hasPrefix("P") else { return nil }
        body = body.dropFirst()
        var total = 0
        var number = ""
        var inTime = false
        for ch in body {
            if ch.isNumber {
                number.append(ch)
                continue
            }
            if ch == "T" { inTime = true; continue }
            let n = Int(number) ?? 0
            number = ""
            switch (ch, inTime) {
            case ("W", false): total += n * 10_080
            case ("D", false): total += n * 1_440
            case ("H", true): total += n * 60
            case ("M", true): total += n
            case ("S", true): total += n / 60
            default: return nil
            }
        }
        guard number.isEmpty, (0...100_000).contains(total) else { return nil }
        return total
    }
}
