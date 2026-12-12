import Foundation

/// Android's todo-backup format version 1. iOS-only wrappers are deliberately absent at the wire boundary.
struct TodoBackupEnvelope: Codable, Equatable {
    var sourceId: String
    var exportedAt: String
    var data: TodoBackupData
    var mediaIncluded: Bool = false
    var repairedIds: Int = 0
    /// Nil for locally created envelopes; decoded snapshots retain their actual wire fields.
    var presentDataFields: Set<String>?
    /// False when decoded from a legacy payload written before webLinks existed.
    var includesWebLinks: Bool = true

    init(sourceId: String, exportedAt: Date = Date(), data: TodoBackupData, mediaIncluded: Bool = false) {
        self.sourceId = sourceId
        self.exportedAt = BackupJSONCodec.iso(exportedAt)
        self.data = data
        self.mediaIncluded = mediaIncluded
        self.presentDataFields = nil
        self.includesWebLinks = true
    }

    enum CodingKeys: String, CodingKey { case format, formatVersion, sourceId, exportedAt, mediaIncluded, data }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard try c.decode(String.self, forKey: .format) == "todo-backup" else { throw BackupError("Unsupported backup format") }
        guard try c.decode(Int.self, forKey: .formatVersion) == 1 else { throw BackupError("Unsupported backup version") }
        sourceId = try c.decode(String.self, forKey: .sourceId)
        exportedAt = try c.decode(String.self, forKey: .exportedAt)
        guard !sourceId.isEmpty, sourceId.count <= 200, BackupJSONCodec.parseISO(exportedAt) != nil else { throw BackupError("Invalid backup metadata") }
        mediaIncluded = try c.decode(Bool.self, forKey: .mediaIncluded)
        let rawData = try c.decode(BackupJSON.self, forKey: .data)
        presentDataFields = Set(rawData.object?.keys.map { $0 } ?? [])
        let hasSidecar = (rawData["preferences"]?.array ?? []).contains {
            $0["name"]?.string == TodoBackupCodec.webLinksPrefGroupName
        }
        data = try c.decode(TodoBackupData.self, forKey: .data)
        let hasDirectLinks = TodoBackupCodec.containsAnyWebLinks(data)
        includesWebLinks = hasSidecar || hasDirectLinks
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("todo-backup", forKey: .format)
        try c.encode(1, forKey: .formatVersion)
        try c.encode(sourceId, forKey: .sourceId)
        try c.encode(exportedAt, forKey: .exportedAt)
        try c.encode(mediaIncluded, forKey: .mediaIncluded)
        try c.encode(data, forKey: .data)
    }
}

/// `value` is kept as text in memory; on the wire a "set" is a JSON array of strings, as on Android.
struct BackupPreferenceEntry: Codable, Equatable {
    var key: String
    var type: String
    var value: String

    init(key: String, type: String, value: String) {
        self.key = key; self.type = type; self.value = value
    }

    enum CodingKeys: String, CodingKey { case key, type, value }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        type = try c.decode(String.self, forKey: .type)
        if type == "set", let items = try? c.decode([String].self, forKey: .value) {
            value = String(decoding: try JSONEncoder().encode(items), as: UTF8.self)
        } else {
            // Older iOS builds wrote a set as a JSON-encoded string.
            value = try c.decode(String.self, forKey: .value)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
        try c.encode(type, forKey: .type)
        if type == "set", let items = try? JSONDecoder().decode([String].self, from: Data(value.utf8)) {
            try c.encode(items, forKey: .value)
        } else {
            try c.encode(value, forKey: .value)
        }
    }
}

struct BackupPreferenceGroup: Codable, Equatable {
    var name: String
    var entries: [BackupPreferenceEntry]
}

struct BackupCountdown: Codable, Equatable {
    var reminder: Reminder
    var description: String
    var pinned: Bool
    var icon: String
    var color: Int32?
    var imagePath: String?

    init(_ item: CountdownItem) {
        reminder = item.reminder
        description = item.descriptionText
        pinned = item.pinned
        icon = item.icon
        color = item.colorArgb.map { Int32(bitPattern: $0) }
        imagePath = item.imagePath
    }

    var item: CountdownItem {
        CountdownItem(reminder: reminder, descriptionText: description, pinned: pinned, icon: icon,
                      colorArgb: color.map { UInt32(bitPattern: $0) }, imagePath: imagePath)
    }
}

/// Flattened Android ListTemplate schema.
struct AndroidBackupTemplate: Codable, Equatable {
    var id: String
    var name: String
    var color: Int32
    var icon: String
    var reminders: [Reminder]
    var sections: [ListSection]

    init(_ template: ListTemplate) {
        id = template.id
        name = template.snapshot.name
        color = Int32(bitPattern: template.snapshot.colorArgb)
        icon = template.snapshot.icon
        reminders = template.snapshot.reminders
        sections = template.snapshot.sections
    }

    var template: ListTemplate {
        var list = ReminderList(id: UUID().uuidString, name: name, colorArgb: UInt32(bitPattern: color), icon: icon)
        list.reminders = reminders
        list.sections = sections
        list.listType = "standard"
        return ListTemplate(id: id, snapshot: list)
    }
}

/// Lists in a backup use colorArgb and count; the live iOS store uses color and a computed count.
struct AndroidBackupList: Codable, Equatable {
    var list: ReminderList
    var colorArgb: Int32
    var count: Int

    init(_ list: ReminderList) {
        self.list = list
        colorArgb = Int32(bitPattern: list.colorArgb)
        count = list.reminders.filter { !$0.completed }.count
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, name, colorArgb, icon, count, reminders, sections, columns, showCompleted,
             othersCollapsed, sort, ascending, isGroup, parentGroupId, templateId, listType, smartFilters
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var map: [String: BackupJSON] = [:]
        for key in CodingKeys.allCases {
            if key == .colorArgb { map["colorArgb"] = .int(Int64(try c.decode(Int32.self, forKey: key))) }
            else if key == .count { _ = try c.decode(Int.self, forKey: key) }
            else if let value = try c.decodeIfPresent(BackupJSON.self, forKey: key) { map[key.rawValue] = value }
        }
        list = try BackupJSONCodec.decode(.object(map), as: ReminderList.self)
        colorArgb = try c.decode(Int32.self, forKey: .colorArgb)
        count = try c.decode(Int.self, forKey: .count)
        if count < 0 { throw BackupError("Invalid list count") }
    }

    func encode(to encoder: Encoder) throws {
        let json = try BackupJSONCodec.object(list).object ?? [:]
        var map = json
        map["color"] = nil
        map["colorArgb"] = .int(Int64(colorArgb))
        map["count"] = .int(Int64(count))
        try BackupJSON.object(map).encode(to: encoder)
    }
}

struct TodoBackupData: Codable, Equatable {
    var lists: [AndroidBackupList]
    var pinnedListIds: [String]
    var smartListPreferences: [SmartListPreference]
    var templates: [AndroidBackupTemplate]
    var recentlyDeleted: [DeletedReminder]
    var tagCatalog: [String]
    var todaySectionOrder: [String]
    var groceryPreferences: [GroceryPreference]
    var calendars: [EventCalendar]
    var events: [CalendarEvent]
    var countdowns: [BackupCountdown]
    var timeLogs: [TimeLogEntry]
    var deletedEvents: [DeletedCalendarEvent]
    var courses: BackupJSON
    var intervals: [IntervalSequence]
    var timerShortcuts: [TimerPreset]
    var deletedCountdowns: [DeletedCountdown]
    var preferences: [BackupPreferenceGroup]

    init(reminders: TodoDataSnapshot, calendars: [EventCalendar] = [], events: [CalendarEvent] = [],
         countdowns: [CountdownItem] = [], timeLogs: [TimeLogEntry] = [], intervals: [IntervalSequence] = [],
         timerShortcuts: [TimerPreset] = [], deletedEvents: [DeletedCalendarEvent] = [], courses: BackupJSON = .object([:]),
         deletedCountdowns: [DeletedCountdown] = [], preferences: [BackupPreferenceGroup] = []) {
        lists = reminders.lists.map(AndroidBackupList.init)
        pinnedListIds = reminders.pinnedListIds
        smartListPreferences = reminders.smartListPreferences
        templates = reminders.templates.map(AndroidBackupTemplate.init)
        recentlyDeleted = reminders.recentlyDeleted
        tagCatalog = reminders.tagCatalog
        todaySectionOrder = reminders.todaySectionOrder.isEmpty ? ["Morning", "Afternoon", "Tonight"] : reminders.todaySectionOrder
        groceryPreferences = reminders.groceryPreferences
        self.calendars = calendars
        self.events = events
        self.countdowns = countdowns.map(BackupCountdown.init)
        self.timeLogs = timeLogs
        self.deletedEvents = deletedEvents
        self.courses = courses
        self.intervals = intervals
        self.timerShortcuts = timerShortcuts
        self.deletedCountdowns = deletedCountdowns
        self.preferences = preferences
    }

    var reminderSnapshot: TodoDataSnapshot {
        TodoDataSnapshot(lists: lists.map(\.list), recentlyDeleted: recentlyDeleted,
                         templates: templates.map(\.template), groceryPreferences: groceryPreferences,
                         pinnedListIds: pinnedListIds, smartListPreferences: smartListPreferences,
                         tagCatalog: tagCatalog, todaySectionOrder: todaySectionOrder, mergeMap: [])
    }

    enum CodingKeys: String, CodingKey {
        case lists, pinnedListIds, smartListPreferences, templates, recentlyDeleted, tagCatalog,
             todaySectionOrder, groceryPreferences, calendars, events, countdowns, timeLogs,
             deletedEvents, courses, intervals, timerShortcuts, deletedCountdowns, preferences
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lists = try c.decodeIfPresent([AndroidBackupList].self, forKey: .lists) ?? []
        pinnedListIds = try c.decodeIfPresent([String].self, forKey: .pinnedListIds) ?? []
        smartListPreferences = try c.decodeIfPresent([SmartListPreference].self, forKey: .smartListPreferences) ?? []
        templates = try c.decodeIfPresent([AndroidBackupTemplate].self, forKey: .templates) ?? []
        recentlyDeleted = try c.decodeIfPresent([DeletedReminder].self, forKey: .recentlyDeleted) ?? []
        tagCatalog = try c.decodeIfPresent([String].self, forKey: .tagCatalog) ?? []
        todaySectionOrder = try c.decodeIfPresent([String].self, forKey: .todaySectionOrder) ?? ["Morning", "Afternoon", "Tonight"]
        groceryPreferences = try c.decodeIfPresent([GroceryPreference].self, forKey: .groceryPreferences) ?? []
        calendars = try c.decodeIfPresent([EventCalendar].self, forKey: .calendars) ?? []
        events = try c.decodeIfPresent([CalendarEvent].self, forKey: .events) ?? []
        countdowns = try c.decodeIfPresent([BackupCountdown].self, forKey: .countdowns) ?? []
        timeLogs = try c.decodeIfPresent([TimeLogEntry].self, forKey: .timeLogs) ?? []
        deletedEvents = try c.decodeIfPresent([DeletedCalendarEvent].self, forKey: .deletedEvents) ?? []
        courses = try c.decodeIfPresent(BackupJSON.self, forKey: .courses) ?? .object([:])
        intervals = try c.decodeIfPresent([IntervalSequence].self, forKey: .intervals) ?? []
        timerShortcuts = try c.decodeIfPresent([TimerPreset].self, forKey: .timerShortcuts) ?? []
        deletedCountdowns = try c.decodeIfPresent([DeletedCountdown].self, forKey: .deletedCountdowns) ?? []
        let rawPrefs = try c.decodeIfPresent([BackupPreferenceGroup].self, forKey: .preferences) ?? []
        let sidecarEntries = rawPrefs.first { $0.name == TodoBackupCodec.webLinksPrefGroupName }?.entries ?? []
        preferences = rawPrefs.filter { $0.name != TodoBackupCodec.webLinksPrefGroupName }
        let sidecarMap = TodoBackupCodec.parseWebLinksPrefEntries(sidecarEntries)
        if !sidecarMap.isEmpty {
            TodoBackupCodec.applyWebLinksSidecar(
                lists: &lists,
                templates: &templates,
                recentlyDeleted: &recentlyDeleted,
                countdowns: &countdowns,
                byKey: sidecarMap
            )
        }
    }
}

enum TodoBackupCodec {
    static let maxBytes = 10 * 1024 * 1024
    static let webLinksPrefGroupName = "todo_web_links"
    private static let webLinksChunkLimit = 900_000

    static func encode(_ data: TodoBackupData, sourceId: String, includeMedia: Bool = false) throws -> Data {
        var wire = includeMedia ? data : withoutMedia(data)
        let sidecarGroup = encodeWebLinksPrefGroup(wire)
        wire = stripAllReminderWebLinks(wire)
        wire.preferences = wire.preferences.filter { $0.name != webLinksPrefGroupName } + [sidecarGroup]
        let envelope = TodoBackupEnvelope(sourceId: sourceId, data: wire, mediaIncluded: includeMedia)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = BackupJSONCodec.milliseconds; encoder.outputFormatting = [.sortedKeys]
        let encoded = try encoder.encode(envelope)
        guard encoded.count <= maxBytes else { throw BackupError("Backup exceeds the 10 MB limit") }
        return encoded
    }

    static func withoutMedia(_ data: TodoBackupData) -> TodoBackupData {
        var clean = data
        clean.lists = clean.lists.map { item in var v = item; v.list.reminders = v.list.reminders.map(stripMedia); return v }
        clean.templates = clean.templates.map { item in var v = item; v.reminders = v.reminders.map(stripMedia); return v }
        clean.recentlyDeleted = clean.recentlyDeleted.map { item in var v = item; v.reminder = stripMedia(v.reminder); return v }
        clean.events = clean.events.map { v in var e = v; e.imageUris = []; return e }
        clean.deletedEvents = clean.deletedEvents.map { v in var d = v; d.event.imageUris = []; return d }
        clean.countdowns = clean.countdowns.map { v in var c = v; c.reminder = stripMedia(c.reminder); c.imagePath = nil; return c }
        clean.deletedCountdowns = clean.deletedCountdowns.map { v in var d = v; d.item.reminder = stripMedia(d.item.reminder); d.item.imagePath = nil; return d }
        clean.intervals = clean.intervals.map { v in var sequence = v; sequence.imagePath = nil; return sequence }
        return clean
    }

    static func decode(_ data: Data) throws -> (envelope: TodoBackupEnvelope, text: String) {
        guard data.count <= maxBytes else { throw BackupError("Backup exceeds the 10 MB limit") }
        let decoder = BackupJSONCodec.decoder()
        let envelope: TodoBackupEnvelope
        do { envelope = try decoder.decode(TodoBackupEnvelope.self, from: data) }
        catch { throw BackupJSONCodec.describe(error) }
        try validate(envelope.data)
        return (envelope, String(decoding: data, as: UTF8.self))
    }

    static func stripMedia(_ reminder: Reminder) -> Reminder {
        var r = reminder
        r.imageUris = []
        r.subtasks = r.subtasks.map { s in var copy = s; copy.details = copy.details.map(stripMedia); return copy }
        return r
    }

    static func stripWebLinks(_ reminder: Reminder) -> Reminder {
        var r = reminder
        r.webLinks = []
        r.subtasks = r.subtasks.map { s in var copy = s; copy.details = copy.details.map(stripWebLinks); return copy }
        return r
    }

    static func stripAllReminderWebLinks(_ data: TodoBackupData) -> TodoBackupData {
        var out = data
        out.lists = out.lists.map { item in var v = item; v.list.reminders = v.list.reminders.map(stripWebLinks); return v }
        out.templates = out.templates.map { item in var v = item; v.reminders = v.reminders.map(stripWebLinks); return v }
        out.recentlyDeleted = out.recentlyDeleted.map { item in var v = item; v.reminder = stripWebLinks(v.reminder); return v }
        out.countdowns = out.countdowns.map { item in var v = item; v.reminder = stripWebLinks(v.reminder); return v }
        return out
    }

    static func containsAnyWebLinks(_ data: TodoBackupData) -> Bool {
        func hasLinks(_ r: Reminder) -> Bool {
            if !r.webLinks.isEmpty { return true }
            return r.subtasks.contains { $0.details.map(hasLinks) ?? false }
        }
        return data.lists.contains { $0.list.reminders.contains(where: hasLinks) } ||
            data.templates.contains { $0.reminders.contains(where: hasLinks) } ||
            data.recentlyDeleted.contains { hasLinks($0.reminder) } ||
            data.countdowns.contains { hasLinks($0.reminder) }
    }

    static func encodeWebLinksPrefGroup(_ data: TodoBackupData) -> BackupPreferenceGroup {
        var byKey: [String: [ReminderWebLink]] = [:]
        func collect(_ r: Reminder, prefix: String) {
            if !r.webLinks.isEmpty { byKey["\(prefix)\(r.id)"] = r.webLinks }
            for sub in r.subtasks {
                if let details = sub.details, !details.webLinks.isEmpty {
                    byKey["\(prefix)sub:\(sub.id)"] = details.webLinks
                }
            }
        }
        for wrapper in data.lists {
            for r in wrapper.list.reminders { collect(r, prefix: "") }
        }
        for del in data.recentlyDeleted { collect(del.reminder, prefix: "") }
        for cd in data.countdowns { collect(cd.reminder, prefix: "") }
        for tpl in data.templates {
            let prefix = "tpl:\(tpl.id):"
            for r in tpl.reminders { collect(r, prefix: prefix) }
        }

        var entries = [BackupPreferenceEntry(key: "v", type: "string", value: "1")]
        guard !byKey.isEmpty else { return BackupPreferenceGroup(name: webLinksPrefGroupName, entries: entries) }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var chunkIndex = 0
        var chunkMap: [String: [ReminderWebLink]] = [:]
        var chunkBytes = 2

        for key in byKey.keys.sorted() {
            guard let links = byKey[key], !links.isEmpty,
                  let itemData = try? encoder.encode(links) else { continue }
            let approx = key.utf8.count + itemData.count + 6
            if !chunkMap.isEmpty && chunkBytes + approx > webLinksChunkLimit,
               let chunkData = try? encoder.encode(chunkMap),
               let chunkJson = String(data: chunkData, encoding: .utf8) {
                entries.append(BackupPreferenceEntry(key: "links_\(chunkIndex)", type: "string", value: chunkJson))
                chunkIndex += 1
                chunkMap = [:]
                chunkBytes = 2
            }
            chunkMap[key] = links
            chunkBytes += approx
        }
        if !chunkMap.isEmpty,
           let chunkData = try? encoder.encode(chunkMap),
           let chunkJson = String(data: chunkData, encoding: .utf8) {
            entries.append(BackupPreferenceEntry(key: "links_\(chunkIndex)", type: "string", value: chunkJson))
        }
        return BackupPreferenceGroup(name: webLinksPrefGroupName, entries: entries)
    }

    static func parseWebLinksPrefEntries(_ entries: [BackupPreferenceEntry]) -> [String: [ReminderWebLink]] {
        var out: [String: [ReminderWebLink]] = [:]
        let decoder = JSONDecoder()
        for entry in entries where entry.key != "v" && entry.type == "string" {
            guard let rawData = entry.value.data(using: .utf8),
                  let map = try? decoder.decode([String: [ReminderWebLink]].self, from: rawData) else { continue }
            for (k, links) in map where !links.isEmpty {
                out[k] = links
            }
        }
        return out
    }

    static func applyWebLinksSidecar(
        lists: inout [AndroidBackupList],
        templates: inout [AndroidBackupTemplate],
        recentlyDeleted: inout [DeletedReminder],
        countdowns: inout [BackupCountdown],
        byKey: [String: [ReminderWebLink]]
    ) {
        func hydrate(_ r: Reminder, prefix: String) -> Reminder {
            var copy = r
            if let found = byKey["\(prefix)\(r.id)"] ?? byKey[r.id], !found.isEmpty {
                copy.webLinks = found
            }
            copy.subtasks = copy.subtasks.map { sub in
                var s = sub
                if var details = s.details {
                    if let subFound = byKey["\(prefix)sub:\(sub.id)"] ?? byKey["sub:\(sub.id)"], !subFound.isEmpty {
                        details.webLinks = subFound
                    }
                    s.details = details
                }
                return s
            }
            return copy
        }
        for i in lists.indices {
            lists[i].list.reminders = lists[i].list.reminders.map { hydrate($0, prefix: "") }
        }
        for i in templates.indices {
            let prefix = "tpl:\(templates[i].id):"
            templates[i].reminders = templates[i].reminders.map { hydrate($0, prefix: prefix) }
        }
        for i in recentlyDeleted.indices {
            recentlyDeleted[i].reminder = hydrate(recentlyDeleted[i].reminder, prefix: "")
        }
        for i in countdowns.indices {
            countdowns[i].reminder = hydrate(countdowns[i].reminder, prefix: "")
        }
    }

    static func normalizeWebUrl(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        let hasScheme = trimmed.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*://"#, options: .regularExpression) != nil
        let candidate = hasScheme ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              (components.user ?? "").isEmpty,
              (components.password ?? "").isEmpty,
              let host = components.host, !host.isEmpty else {
            return nil
        }
        if !hasScheme && !host.contains(".") && host.lowercased() != "localhost" && !host.hasPrefix("[") {
            return nil
        }
        guard let href = components.url?.absoluteString, href.count <= 8_192 else { return nil }
        return href
    }

    static func reconcileUrlAndWebLinks(_ reminder: Reminder) -> Reminder {
        guard !reminder.webLinks.isEmpty else { return reminder }
        let normUrl = normalizeWebUrl(reminder.url)
        let firstNorm = reminder.webLinks.first.flatMap { normalizeWebUrl($0.url) }
        guard let normUrl, firstNorm != normUrl else { return reminder }
        var out = reminder
        var seen: Set<String> = [normUrl]
        var next: [ReminderWebLink] = [ReminderWebLink(url: normUrl)]
        for link in reminder.webLinks {
            guard let norm = normalizeWebUrl(link.url), seen.insert(norm).inserted else { continue }
            next.append(ReminderWebLink(url: norm, title: link.title, icon: link.icon, state: link.state))
        }
        out.webLinks = next
        return out
    }

    static func preserveMissingWebLinks(_ data: TodoBackupData, local: TodoBackupData) -> TodoBackupData {
        var localByKey: [String: Reminder] = [:]
        func index(_ r: Reminder, prefix: String) {
            localByKey["\(prefix)\(r.id)"] = r
            for sub in r.subtasks {
                if let details = sub.details { localByKey["\(prefix)sub:\(sub.id)"] = details }
            }
        }
        for wrapper in local.lists {
            for r in wrapper.list.reminders { index(r, prefix: "") }
        }
        for del in local.recentlyDeleted { index(del.reminder, prefix: "") }
        for cd in local.countdowns { index(cd.reminder, prefix: "") }
        for tpl in local.templates {
            let prefix = "tpl:\(tpl.id):"
            for r in tpl.reminders { index(r, prefix: prefix) }
        }
        guard !localByKey.isEmpty else { return data }

        func mergeLinks(_ remote: Reminder, mine: Reminder?) -> [ReminderWebLink] {
            guard remote.webLinks.isEmpty, let mine, !mine.webLinks.isEmpty else { return remote.webLinks }
            let normRemote = normalizeWebUrl(remote.url)
            let normLocal = normalizeWebUrl(mine.url) ?? mine.webLinks.first.flatMap { normalizeWebUrl($0.url) }
            if normRemote == normLocal { return mine.webLinks }
            if let normRemote {
                var seen: Set<String> = [normRemote]
                var next: [ReminderWebLink] = [ReminderWebLink(url: normRemote)]
                for link in mine.webLinks.dropFirst() {
                    guard let norm = normalizeWebUrl(link.url), seen.insert(norm).inserted else { continue }
                    next.append(ReminderWebLink(url: norm, title: link.title, icon: link.icon, state: link.state))
                }
                return next
            }
            return mine.webLinks.count > 1 ? Array(mine.webLinks.dropFirst()) : []
        }

        func restore(_ r: Reminder, prefix: String) -> Reminder {
            var copy = r
            let mine = localByKey["\(prefix)\(r.id)"] ?? localByKey[r.id]
            copy.webLinks = mergeLinks(r, mine: mine)
            copy.subtasks = copy.subtasks.map { sub in
                var s = sub
                if var details = s.details {
                    let subMine = localByKey["\(prefix)sub:\(sub.id)"] ?? localByKey["sub:\(sub.id)"]
                    details.webLinks = mergeLinks(details, mine: subMine)
                    s.details = details
                }
                return s
            }
            return copy
        }

        var result = data
        for i in result.lists.indices {
            result.lists[i].list.reminders = result.lists[i].list.reminders.map { restore($0, prefix: "") }
        }
        for i in result.templates.indices {
            let prefix = "tpl:\(result.templates[i].id):"
            result.templates[i].reminders = result.templates[i].reminders.map { restore($0, prefix: prefix) }
        }
        for i in result.recentlyDeleted.indices {
            result.recentlyDeleted[i].reminder = restore(result.recentlyDeleted[i].reminder, prefix: "")
        }
        for i in result.countdowns.indices {
            result.countdowns[i].reminder = restore(result.countdowns[i].reminder, prefix: "")
        }
        return result
    }

    static func validate(_ data: TodoBackupData) throws {
        guard data.lists.count <= 500, data.templates.count <= 500, data.recentlyDeleted.count <= 5_000,
              data.tagCatalog.count <= 2_000, data.groceryPreferences.count <= 20_000,
              data.calendars.count <= 200, data.events.count <= 20_000, data.countdowns.count <= 2_000,
              data.deletedEvents.count <= 20_000, data.deletedCountdowns.count <= 2_000,
              data.timeLogs.count <= 20_000, data.intervals.count <= 2_000, data.timerShortcuts.count <= 1_000,
              data.preferences.count <= 32 else { throw BackupError("Backup contains too many items") }
        let listIds = Set(data.lists.map { $0.list.id })
        let templateIds = Set(data.templates.map(\.id))
        guard listIds.count == data.lists.count, templateIds.count == data.templates.count else { throw BackupError("Duplicate list or template identifier") }
        guard Set(data.pinnedListIds).count == data.pinnedListIds.count else { throw BackupError("Duplicate pinned list identifier") }
        guard Set(data.tagCatalog).count == data.tagCatalog.count else { throw BackupError("Duplicate tag") }
        guard data.todaySectionOrder.count == 3, Set(data.todaySectionOrder) == Set(["Morning", "Afternoon", "Tonight"]) else { throw BackupError("Invalid Today section order") }
        var activeReminderIds = Set<String>()
        var subtaskIds = Set<String>()
        var reminderCount = 0
        for wrapper in data.lists {
            let list = wrapper.list
            guard !list.id.isEmpty, !list.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !list.icon.isEmpty, list.sections.count <= 500 else { throw BackupError("Invalid list") }
            guard Set(list.sections.map(\.id)).count == list.sections.count else { throw BackupError("Duplicate section identifier") }
            if let parent = list.parentGroupId, let p = data.lists.first(where: { $0.list.id == parent })?.list {
                guard p.isGroup, !list.isGroup else { throw BackupError("Invalid list group") }
            } else if list.parentGroupId != nil { throw BackupError("Unknown parent group") }
            if let template = list.templateId, !templateIds.contains(template) { throw BackupError("Unknown template") }
            reminderCount += list.reminders.count
            for reminder in list.reminders { try validateReminder(reminder, active: &activeReminderIds, subtasks: &subtaskIds, depth: 0) }
        }
        guard reminderCount <= 20_000 else { throw BackupError("Backup contains too many reminders") }
        for template in data.templates {
            guard !template.id.isEmpty, !template.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  template.reminders.count <= 20_000 else { throw BackupError("Invalid template") }
            for reminder in template.reminders { try validateReminder(reminder, active: &activeReminderIds, subtasks: &subtaskIds, depth: 0) }
        }
        for deleted in data.recentlyDeleted { try validateReminder(deleted.reminder, active: &activeReminderIds, subtasks: &subtaskIds, depth: 0) }
        for countdown in data.countdowns { try validateReminder(countdown.reminder, active: &activeReminderIds, subtasks: &subtaskIds, depth: 0) }
        let calendarIds = Set(data.calendars.map(\.id))
        guard calendarIds.count == data.calendars.count else { throw BackupError("Duplicate calendar identifier") }
        guard data.events.allSatisfy({ calendarIds.contains($0.calendarId) }) else { throw BackupError("Event references an unknown calendar") }
        guard Set(data.timeLogs.map(\.id)).count == data.timeLogs.count, data.timeLogs.allSatisfy({ $0.activeMs >= 0 }) else { throw BackupError("Invalid time logs") }
    }

    private static func validateReminder(_ r: Reminder, active: inout Set<String>, subtasks: inout Set<String>, depth: Int) throws {
        guard depth <= 6, !r.id.isEmpty, r.title.count <= 2_000, r.notes.count <= 20_000,
              r.url.count <= 8_192, r.webLinks.count <= 200,
              r.webLinks.allSatisfy({ $0.url.count <= 8_192 && $0.title.count <= 2_000 && $0.icon.count <= 24_000 }),
              (0...3).contains(r.priority), r.tags.count <= 100,
              Set(r.tags).count == r.tags.count, r.subtasks.count <= 200 else { throw BackupError("Invalid reminder") }
        if let zone = r.timeZoneId, TimeZone(identifier: zone) == nil { throw BackupError("Unknown time zone") }
        if depth == 0 {
            guard active.insert(r.id).inserted else { throw BackupError("Duplicate reminder identifier") }
        }
        for subtask in r.subtasks {
            guard !subtask.id.isEmpty, !subtask.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  subtasks.insert(subtask.id).inserted else { throw BackupError("Invalid or duplicate subtask") }
            if let detail = subtask.details { try validateReminder(detail, active: &active, subtasks: &subtasks, depth: depth + 1) }
        }
    }
}
