import SwiftUI
import UniformTypeIdentifiers

/// Native .ics interchange shared by calendar management and event details.
enum CalendarICSInterchange {
    struct ImportResult: Equatable {
        var added: Int
        var updated: Int
    }

    private static let utc: TimeZone = TimeZone(secondsFromGMT: 0)!
    static let fileType = UTType(filenameExtension: "ics") ?? .plainText

    static func document(name: String, events: [CalendarEvent]) -> CalendarICSDocument {
        CalendarICSDocument(text: serialize(events), name: safeName(name))
    }

    static func safeName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let safe = trimmed.replacingOccurrences(of: "[\\\\/:*?\"<>|]", with: "_", options: .regularExpression)
        return (safe.isEmpty ? "calendar" : safe) + ".ics"
    }

    /// RFC 5545 export matching Android eventsToIcs(): UTC timed values, DATE all-day values,
    /// stable UIDs, recurrence exclusions and VALARMs. Lines are folded at 75 UTF-8 bytes.
    static func serialize(_ events: [CalendarEvent]) -> String {
        var lines: [String] = []
        func stamp(_ date: Date) -> String {
            let c = utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            return String(format: "%04d%02d%02dT%02d%02d%02dZ", c.year ?? 1970, c.month ?? 1, c.day ?? 1, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        }
        func day(_ date: Date) -> String {
            let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d%02d%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
        }
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: ";", with: "\\;")
                .replacingOccurrences(of: ",", with: "\\,")
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "")
                .replacingOccurrences(of: "\n", with: "\\n")
        }
        func emit(_ line: String) {
            // Fold without splitting a UTF-8 code point.
            var rest = Array(line.unicodeScalars)
            var chunk = ""
            var bytes = 0
            var first = true
            for scalar in rest {
                let size = String(scalar).utf8.count
                if bytes + size > (first ? 75 : 74) {
                    lines.append((first ? "" : " ") + chunk)
                    chunk = ""
                    bytes = 0
                    first = false
                }
                chunk.unicodeScalars.append(scalar)
                bytes += size
            }
            lines.append((first ? "" : " ") + chunk)
        }
        emit("BEGIN:VCALENDAR")
        emit("VERSION:2.0")
        emit("PRODID:-//Todo//Calendar//EN")
        emit("CALSCALE:GREGORIAN")
        for event in events {
            emit("BEGIN:VEVENT")
            emit("UID:\(event.externalUid ?? (event.id + "@todo"))")
            emit("DTSTAMP:\(stamp(event.createdAt))")
            if event.allDay {
                emit("DTSTART;VALUE=DATE:\(day(event.startAt))")
                emit("DTEND;VALUE=DATE:\(day(event.endAt))")
            } else {
                emit("DTSTART:\(stamp(event.startAt))")
                emit("DTEND:\(stamp(event.endAt))")
            }
            emit("SUMMARY:\(escape(event.title))")
            if !event.notes.isEmpty { emit("DESCRIPTION:\(escape(event.notes))") }
            if !event.location.isEmpty { emit("LOCATION:\(escape(event.location))") }
            if !event.url.isEmpty { emit("URL:\(event.url)") }
            if let rule = rrule(event.repeatRule) { emit("RRULE:\(rule)") }
            for epochDay in event.skipDates.sorted() {
                var c = Calendar.current
                c.timeZone = event.timeZone
                let dayDelta = Int(epochDay - RepeatEngine.epochDay(for: event.startAt, in: event.timeZone))
                if let occurrence = c.date(byAdding: .day, value: dayDelta, to: event.startAt) {
                    emit("EXDATE:\(stamp(occurrence))")
                }
            }
            for minutes in event.allAlertMinutes {
                emit("BEGIN:VALARM")
                emit("ACTION:DISPLAY")
                emit("DESCRIPTION:\(escape(event.title))")
                emit("TRIGGER:-PT\(max(0, minutes))M")
                emit("END:VALARM")
            }
            emit("END:VEVENT")
        }
        emit("END:VCALENDAR")
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar
    }

    private static func rrule(_ rule: ReminderRepeatRule?) -> String? {
        guard let rule, rule.isActive else { return nil }
        var parts: [String] = []
        let isoDays = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"]
        switch rule.preset {
        case .hourly: parts.append("FREQ=HOURLY")
        case .daily: parts.append("FREQ=DAILY")
        case .weekdays: parts += ["FREQ=WEEKLY", "BYDAY=MO,TU,WE,TH,FR"]
        case .weekends: parts += ["FREQ=WEEKLY", "BYDAY=SA,SU"]
        case .weekly: parts.append("FREQ=WEEKLY")
        case .biweekly: parts += ["FREQ=WEEKLY", "INTERVAL=2"]
        case .monthly: parts.append("FREQ=MONTHLY")
        case .every3Months: parts += ["FREQ=MONTHLY", "INTERVAL=3"]
        case .every6Months: parts += ["FREQ=MONTHLY", "INTERVAL=6"]
        case .yearly: parts.append("FREQ=YEARLY")
        case .custom:
            parts.append("FREQ=" + rule.frequency.rawValue.uppercased())
            if rule.interval > 1 { parts.append("INTERVAL=\(rule.interval)") }
            if !rule.weekdays.isEmpty {
                parts.append("BYDAY=" + rule.weekdays.sorted().compactMap { $0 >= 1 && $0 <= 7 ? isoDays[$0 - 1] : nil }.joined(separator: ","))
            }
            if !rule.monthDays.isEmpty { parts.append("BYMONTHDAY=" + rule.monthDays.sorted().map(String.init).joined(separator: ",")) }
        case .never: return nil
        }
        if rule.endType == .onDate, let epochDay = rule.endDateEpochDay {
            let end = RepeatEngine.date(fromEpochDay: epochDay + 1, in: utc).addingTimeInterval(-1)
            let c = utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: end)
            parts.append(String(format: "UNTIL=%04d%02d%02dT%02d%02d%02dZ", c.year ?? 1970, c.month ?? 1, c.day ?? 1, c.hour ?? 0, c.minute ?? 0, c.second ?? 0))
        }
        return parts.joined(separator: ";")
    }
}

/// Transferable document for both fileExporter and ShareLink.
struct CalendarICSDocument: FileDocument {
    static var readableContentTypes: [UTType] { [CalendarICSInterchange.fileType] }

    var text: String
    var name: String

    init(text: String, name: String) {
        self.text = text
        self.name = name
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.text = text
        self.name = configuration.file.filename ?? "Calendar.ics"
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }

    var fileName: String {
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let safe = (base.isEmpty ? "Calendar" : base).replacingOccurrences(of: "/", with: "-")
        return safe.lowercased().hasSuffix(".ics") ? safe : safe + ".ics"
    }
}

extension CalendarICSDocument: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: CalendarICSInterchange.fileType) { document in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(document.fileName)
            try Data(document.text.utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
