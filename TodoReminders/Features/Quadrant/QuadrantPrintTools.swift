import UIKit

/// Print the complete filtered data, independently of the overview's preview limit and scroll bounds.
@MainActor
enum QuadrantPrintTools {
    static func print(_ items: [QuadrantItem], quadrant: Quadrant? = nil,
                      reminders: ReminderStore, calendars: CalendarStore) {
        let title = quadrant?.title ?? String(localized: "Eisenhower Matrix")
        let formatter = UIMarkupTextPrintFormatter(markupText: html(items, quadrant: quadrant,
                                                                 reminders: reminders, calendars: calendars))
        formatter.perPageContentInsets = UIEdgeInsets(top: 36, left: 36, bottom: 36, right: 36)
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = title
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.showsPageRange = true
        controller.printFormatter = formatter
        controller.present(animated: true, completionHandler: nil)
    }

    static func html(_ items: [QuadrantItem], quadrant: Quadrant? = nil,
                     reminders: ReminderStore, calendars: CalendarStore) -> String {
        let title = quadrant?.title ?? String(localized: "Eisenhower Matrix")
        let groups = Dictionary(grouping: items, by: \.quadrant)
        let quadrants = quadrant.map { [$0] } ?? Quadrant.allCases
        var body = "<h1>\(escape(title))</h1>"
        for group in quadrants {
            let rows = groups[group] ?? []
            body += "<h2>\(escape(group.title)) <span class=\"count\">(\(rows.count))</span></h2>"
            if rows.isEmpty {
                body += "<p class=\"meta\">\(escape(String(localized: "No Reminders")))</p>"
            } else {
                body += "<ul>"
                for item in rows {
                    if let reminder = item.reminder {
                        let source = item.listId.flatMap { reminders.list(id: $0)?.name }
                        body += reminderHTML(reminder, source: source)
                    } else if let event = item.event {
                        body += eventHTML(event, source: calendars.calendar(id: event.calendarId)?.name)
                    }
                }
                body += "</ul>"
            }
        }
        // A flowing document lets a single long note or subtask list continue onto later pages.
        // Do not constrain this to the screen's 2×2 cards or keep whole items on one page.
        return """
        <!doctype html><html><head><meta charset="utf-8"><title>\(escape(title))</title><style>
        body { font-family: -apple-system, sans-serif; font-size: 11pt; line-height: 1.4; color: #111; }
        h1 { font-size: 22pt; margin: 0 0 16pt; }
        h2 { font-size: 14pt; margin: 16pt 0 6pt; page-break-after: avoid; break-after: avoid; }
        ul { list-style: none; padding: 0; margin: 0; }
        ul ul { padding-left: 18pt; }
        li { margin: 0 0 10pt; page-break-inside: auto; break-inside: auto; }
        .title { font-weight: 600; } .done { color: #666; text-decoration: line-through; }
        .meta, .count { color: #555; font-size: 9.5pt; font-weight: normal; }
        .notes { margin: 3pt 0; }
        h1, h2, li, div, span { overflow-wrap: anywhere; word-wrap: break-word; word-break: break-word; }
        </style></head><body>\(body)</body></html>
        """
    }

    private static func reminderHTML(_ reminder: Reminder, source: String? = nil) -> String {
        var metadata: [String] = []
        if let source { metadata.append("\(String(localized: "List")): \(source)") }
        if let due = reminder.effectiveDueAt {
            metadata.append(date(due, time: reminder.timeEnabled, timeZone: reminder.timeZone))
        }
        if reminder.flagged { metadata.append(String(localized: "Flagged")) }
        if reminder.urgent { metadata.append(String(localized: "Urgent")) }
        if reminder.priority > 0 {
            metadata.append("\(String(localized: "Priority")): \(reminder.priorityLevel.title)")
        }
        if let rule = reminder.repeatRule, rule.isActive { metadata.append(RepeatEngine.summary(rule)) }
        if !reminder.tags.isEmpty { metadata.append(reminder.tags.map { "#\($0)" }.joined(separator: " ")) }
        if reminder.locationEnabled {
            let location = reminder.locationName.isEmpty ? reminder.locationPreset.title : reminder.locationName
            if !location.isEmpty { metadata.append("\(String(localized: "Location")): \(location)") }
        }
        if !reminder.url.isEmpty { metadata.append(reminder.url) }
        let children = reminder.subtasks.map { subtask in
            var detail = subtask.details ?? Reminder(title: subtask.title)
            detail.title = subtask.title
            detail.completed = subtask.completed
            return reminderHTML(detail)
        }.joined()
        return itemHTML(title: reminder.title, completed: reminder.completed, metadata: metadata,
                        notes: reminder.notes, children: children)
    }

    private static func eventHTML(_ event: CalendarEvent, source: String?) -> String {
        var metadata: [String] = []
        if let source { metadata.append("\(String(localized: "Calendar")): \(source)") }
        let timeZone = event.timeZoneId.flatMap(TimeZone.init(identifier:)) ?? .current
        var period = date(event.startAt, time: !event.allDay, timeZone: timeZone)
        // Calendar all-day end dates are exclusive; show the last included day.
        let end = event.allDay && event.endAt > event.startAt ? event.endAt.addingTimeInterval(-1) : event.endAt
        var calendar = Calendar.current
        calendar.timeZone = timeZone
        if end > event.startAt && (!event.allDay || !calendar.isDate(end, inSameDayAs: event.startAt)) {
            period += " – " + date(end, time: !event.allDay, timeZone: timeZone)
        }
        metadata.append(period)
        if event.flagged { metadata.append(String(localized: "Flagged")) }
        if event.alertMinutes != nil { metadata.append(String(localized: "Urgent")) }
        if let rule = event.repeatRule, rule.isActive { metadata.append(RepeatEngine.summary(rule)) }
        if event.locationEnabled {
            let location = event.locationName.isEmpty ? event.locationPreset.title : event.locationName
            if !location.isEmpty { metadata.append("\(String(localized: "Location")): \(location)") }
        }
        if !event.url.isEmpty { metadata.append(event.url) }
        return itemHTML(title: event.title, completed: nil, metadata: metadata, notes: event.notes)
    }

    private static func itemHTML(title: String, completed: Bool?, metadata: [String], notes: String,
                                 children: String = "") -> String {
        let mark = completed.map { $0 ? "☑ " : "☐ " } ?? ""
        var html = "<li><div class=\"title\(completed == true ? " done" : "")\">\(mark)\(escape(title))</div>"
        for line in metadata { html += "<div class=\"meta\">\(escape(line))</div>" }
        if !notes.isEmpty { html += "<div class=\"notes\">\(escape(notes))</div>" }
        if !children.isEmpty { html += "<ul>\(children)</ul>" }
        return html + "</li>"
    }

    private static func date(_ value: Date, time: Bool, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = time ? .short : .none
        return formatter.string(from: value)
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\n", with: "<br>")
    }
}
