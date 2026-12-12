import Foundation
import Combine
import UIKit

enum CloudSyncMode: String, CaseIterable, Identifiable {
    case bidirectional, downloadOnly, uploadOnly
    var id: String { rawValue }
    var storageKey: String {
        switch self { case .bidirectional: return "bidirectional"; case .downloadOnly: return "download_only"; case .uploadOnly: return "upload_only" }
    }
    var title: String {
        switch self {
        case .bidirectional: String(localized: "Bidirectional")
        case .downloadOnly: String(localized: "Download Only")
        case .uploadOnly: String(localized: "Upload Only")
        }
    }
}

enum CloudSyncStatus: Equatable {
    case idle, pending, syncing, error(String)
}

/// Android-compatible three-way merge. Entity arrays merge by stable id, while scalar/object fields
/// use base/local/remote change detection. Deletion wins only when the other side is unchanged.
enum CloudSnapshotMerger {
    static func merge(base: TodoBackupData?, local: TodoBackupData, remote: TodoBackupData, remoteIsNewer: Bool) throws -> TodoBackupData {
        let baseJSON = try base.map { try BackupJSONCodec.object($0) } ?? .object([:])
        let localJSON = try BackupJSONCodec.object(TodoBackupCodec.withoutMedia(local))
        let remoteJSON = try BackupJSONCodec.object(TodoBackupCodec.withoutMedia(remote))
        let merged = try value(base: .object(baseJSON.object ?? [:]), local: localJSON, remote: remoteJSON,
                               path: "data", remoteIsNewer: remoteIsNewer)
        var mergedData = try BackupJSONCodec.decode(merged, as: TodoBackupData.self)
        for i in mergedData.lists.indices {
            mergedData.lists[i].list.reminders = mergedData.lists[i].list.reminders.map(TodoBackupCodec.reconcileUrlAndWebLinks)
        }
        for i in mergedData.templates.indices {
            mergedData.templates[i].reminders = mergedData.templates[i].reminders.map(TodoBackupCodec.reconcileUrlAndWebLinks)
        }
        for i in mergedData.recentlyDeleted.indices {
            mergedData.recentlyDeleted[i].reminder = TodoBackupCodec.reconcileUrlAndWebLinks(mergedData.recentlyDeleted[i].reminder)
        }
        for i in mergedData.countdowns.indices {
            mergedData.countdowns[i].reminder = TodoBackupCodec.reconcileUrlAndWebLinks(mergedData.countdowns[i].reminder)
        }
        return preserveLocalMedia(mergedData, local: local)
    }

    /// Sections an older or newer peer did not send stay as they are locally.
    static func preserveMissingSections(_ envelope: TodoBackupEnvelope, local: TodoBackupData) -> TodoBackupData {
        guard let fields = envelope.presentDataFields else { return envelope.data }
        var data = envelope.data
        if !fields.contains("lists") { data.lists = local.lists }
        if !fields.contains("pinnedListIds") { data.pinnedListIds = local.pinnedListIds }
        if !fields.contains("smartListPreferences") { data.smartListPreferences = local.smartListPreferences }
        if !fields.contains("templates") { data.templates = local.templates }
        if !fields.contains("recentlyDeleted") { data.recentlyDeleted = local.recentlyDeleted }
        if !fields.contains("tagCatalog") { data.tagCatalog = local.tagCatalog }
        if !fields.contains("todaySectionOrder") { data.todaySectionOrder = local.todaySectionOrder }
        if !fields.contains("groceryPreferences") { data.groceryPreferences = local.groceryPreferences }
        if !fields.contains("calendars") { data.calendars = local.calendars }
        if !fields.contains("events") { data.events = local.events }
        if !fields.contains("countdowns") { data.countdowns = local.countdowns }
        if !fields.contains("timeLogs") { data.timeLogs = local.timeLogs }
        if !fields.contains("deletedEvents") { data.deletedEvents = local.deletedEvents }
        if !fields.contains("courses") { data.courses = local.courses }
        if !fields.contains("intervals") { data.intervals = local.intervals }
        if !fields.contains("timerShortcuts") { data.timerShortcuts = local.timerShortcuts }
        if !fields.contains("deletedCountdowns") { data.deletedCountdowns = local.deletedCountdowns }
        if !fields.contains("preferences") { data.preferences = local.preferences }
        if !envelope.includesWebLinks {
            data = TodoBackupCodec.preserveMissingWebLinks(data, local: local)
        }
        return data
    }

    static func equivalent(_ a: TodoBackupData, _ b: TodoBackupData) -> Bool {
        guard let aj = try? BackupJSONCodec.object(a), let bj = try? BackupJSONCodec.object(b) else { return false }
        return aj.digest == bj.digest
    }

    private static func value(base: BackupJSON?, local: BackupJSON, remote: BackupJSON, path: String, remoteIsNewer: Bool) throws -> BackupJSON {
        if local == remote { return local }
        if let base, local == base { return remote }
        if let base, remote == base { return local }
        if case .object(let l) = local, case .object(let r) = remote {
            let b = base?.object ?? [:]
            let keys = Set(l.keys).union(r.keys).union(b.keys)
            var out: [String: BackupJSON] = [:]
            for key in keys.sorted() {
                let childPath = "\(path).\(key)"
                if let lv = l[key], let rv = r[key] {
                    out[key] = try value(base: b[key], local: lv, remote: rv, path: childPath, remoteIsNewer: remoteIsNewer)
                } else if let lv = l[key] {
                    // Local addition, or remote deletion.
                    if let bv = b[key] {
                        if remoteIsNewer { continue } // remote deleted while local changed
                        out[key] = try value(base: bv, local: lv, remote: .null, path: childPath, remoteIsNewer: remoteIsNewer)
                    } else { out[key] = lv }
                } else if let rv = r[key] {
                    if let bv = b[key] {
                        if !remoteIsNewer { continue }
                        out[key] = try value(base: bv, local: .null, remote: rv, path: childPath, remoteIsNewer: remoteIsNewer)
                    } else { out[key] = rv }
                }
            }
            return .object(out)
        }
        if case .array(let l) = local, case .array(let r) = remote {
            return try array(base: base?.array ?? [], local: l, remote: r, path: path, remoteIsNewer: remoteIsNewer)
        }
        return remoteIsNewer ? remote : local
    }

    private static func array(base: [BackupJSON], local: [BackupJSON], remote: [BackupJSON], path: String, remoteIsNewer: Bool) throws -> BackupJSON {
        // On a first sync neither device is the common ancestor. Keep additions from either side.
        if base.isEmpty && local.isEmpty { return .array(remote) }
        if base.isEmpty && remote.isEmpty { return .array(local) }
        // Preference groups are identified by name and their entries by key (as on Android, which
        // merges preferences per group+key); a union of two versions of one group would duplicate it.
        let identity: (BackupJSON) -> String? = { item in
            if path == "data.preferences" { return item["name"]?.string }
            if path.hasPrefix("data.preferences[") && path.hasSuffix("].entries") { return item["key"]?.string }
            return item.entityId
        }
        let localIDs = local.compactMap(identity)
        let remoteIDs = remote.compactMap(identity)
        let allHaveIDs = !local.isEmpty && !remote.isEmpty && localIDs.count == local.count && remoteIDs.count == remote.count
        if allHaveIDs {
            let baseByID = Dictionary(base.compactMap { item in identity(item).map { ($0, item) } }, uniquingKeysWith: { a, _ in a })
            let localByID = Dictionary(zip(localIDs, local).map { ($0, $1) }, uniquingKeysWith: { a, _ in a })
            let remoteByID = Dictionary(zip(remoteIDs, remote).map { ($0, $1) }, uniquingKeysWith: { a, _ in a })
            let ids = localIDs + remoteIDs.filter { !localIDs.contains($0) } + baseByID.keys.filter { !localIDs.contains($0) && !remoteIDs.contains($0) }
            var out: [BackupJSON] = []
            for id in ids {
                let b = baseByID[id], l = localByID[id], r = remoteByID[id]
                if let l, let r {
                    out.append(try value(base: b, local: l, remote: r, path: "\(path)[\(id)]", remoteIsNewer: remoteIsNewer))
                } else if let l {
                    if b == nil { out.append(l) }
                    else if !remoteIsNewer { out.append(try value(base: b, local: l, remote: .null, path: "\(path)[\(id)]", remoteIsNewer: remoteIsNewer)) }
                } else if let r {
                    if b == nil { out.append(r) }
                    else if remoteIsNewer { out.append(try value(base: b, local: .null, remote: r, path: "\(path)[\(id)]", remoteIsNewer: remoteIsNewer)) }
                }
            }
            return .array(out)
        }
        // Primitive arrays (tags, pins, weekday sets) use convergent union; pure reorder conflicts use the newer side.
        if local.allSatisfy({ identity($0) == nil }) && remote.allSatisfy({ identity($0) == nil }) {
            var out = local
            for item in remote where !out.contains(item) { out.append(item) }
            for item in base where !out.contains(item) { /* deletion retained unless re-added */ }
            return .array(out)
        }
        return .array(remoteIsNewer ? remote : local)
    }

    static func preserveLocalMedia(_ remote: TodoBackupData, local: TodoBackupData) -> TodoBackupData {
        var result = remote
        var localReminders: [String: Reminder] = [:]
        func collect(_ reminder: Reminder) {
            localReminders[reminder.id] = reminder
            for subtask in reminder.subtasks { if let details = subtask.details { collect(details) } }
        }
        for reminder in local.lists.flatMap({ $0.list.reminders }) { collect(reminder) }
        for reminder in local.templates.flatMap(\.reminders) { collect(reminder) }
        for item in local.recentlyDeleted { collect(item.reminder) }
        for item in local.countdowns { collect(item.reminder) }
        func attach(_ r: Reminder) -> Reminder {
            var r = r
            if r.imageUris.isEmpty, let mine = localReminders[r.id] { r.imageUris = mine.imageUris }
            r.subtasks = r.subtasks.map { s in var s = s; if var d = s.details { d = attach(d); s.details = d }; return s }
            return r
        }
        result.lists = result.lists.map { w in var w = w; w.list.reminders = w.list.reminders.map(attach); return w }
        result.templates = result.templates.map { template in var template = template; template.reminders = template.reminders.map(attach); return template }
        result.recentlyDeleted = result.recentlyDeleted.map { item in var item = item; item.reminder = attach(item.reminder); return item }
        let localEvents = Dictionary(local.events.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        result.events = result.events.map { e in var e = e; if e.imageUris.isEmpty { e.imageUris = localEvents[e.id]?.imageUris ?? [] }; return e }
        let localDeletedEvents = Dictionary(local.deletedEvents.map { ($0.event.id, $0.event) }, uniquingKeysWith: { a, _ in a })
        result.deletedEvents = result.deletedEvents.map { d in var d = d; if d.event.imageUris.isEmpty { d.event.imageUris = localDeletedEvents[d.event.id]?.imageUris ?? [] }; return d }
        let localCountdowns = Dictionary(local.countdowns.map { ($0.reminder.id, $0) }, uniquingKeysWith: { a, _ in a })
        result.countdowns = result.countdowns.map { c in var c = c; if c.imagePath == nil { c.imagePath = localCountdowns[c.reminder.id]?.imagePath }; c.reminder = attach(c.reminder); return c }
        let localDeletedCountdowns = Dictionary(local.deletedCountdowns.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        result.deletedCountdowns = result.deletedCountdowns.map { d in var d = d; if d.item.imagePath == nil { d.item.imagePath = localDeletedCountdowns[d.id]?.item.imagePath }; d.item.reminder = attach(d.item.reminder); return d }
        let localIntervals = Dictionary(local.intervals.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        result.intervals = result.intervals.map { item in var item = item; if item.imagePath == nil { item.imagePath = localIntervals[item.id]?.imagePath }; return item }
        return result
    }
}

private extension BackupJSON {
    var entityId: String? {
        if let id = self["id"]?.string { return id }
        if let reminder = self["reminder"], let id = reminder["id"]?.string { return id }
        if let event = self["event"], let id = event["id"]?.string { return id }
        if let payload = self["payload"]?.string,
           let data = payload.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(CountdownPayload.self, from: data),
           let id = decoded.items.first?.id {
            return id
        }
        return nil
    }

    var orderIndex: Int? {
        switch self {
        case .int(let i): return Int(exactly: i)
        case .double(let d) where d.isFinite: return Int(d)
        default: return nil
        }
    }
}

struct PendingSyncChange: Codable, Equatable {
    var kind: String
    var entityId: String
    var op: String
    var baseVersion: Int?
    var clientUpdatedAt: Int64
    var payload: BackupJSON?
    var digest: String?
}

struct IncrementalSyncState: Codable, Equatable {
    var accountKey: String?
    var seq: Int64 = 0
    var checkedLegacySnapshot: Bool = false
    var versions: [String: Int] = [:]
    var digests: [String: String] = [:]
    var outbox: [String: PendingSyncChange] = [:]
}

private enum IncrementalEntityCodec {
    struct ExtractedEntity {
        let kind: String
        let entityId: String
        let payload: BackupJSON
        let digest: String
    }

    private static let courseMetaKeys = ["version", "bell", "bellGenerator", "currentTermId", "overlayEvents", "updatedAt"]

    static func entityKey(_ kind: String, _ entityId: String) -> String {
        "\(kind)|\(entityId)"
    }

    static func emptyData() -> TodoBackupData {
        TodoBackupData(
            reminders: TodoDataSnapshot(
                lists: [],
                recentlyDeleted: [],
                templates: [],
                groceryPreferences: [],
                pinnedListIds: [],
                smartListPreferences: SmartListKind.defaultOrder.map { SmartListPreference(id: $0.rawValue, isVisible: true) },
                tagCatalog: [],
                todaySectionOrder: ["Morning", "Afternoon", "Tonight"],
                mergeMap: []
            ),
            calendars: [],
            events: [],
            countdowns: [],
            timeLogs: [],
            intervals: [],
            timerShortcuts: [],
            deletedEvents: [],
            courses: .object([:]),
            deletedCountdowns: [],
            preferences: []
        )
    }

    static func hasMeaningfulLocalData(_ data: TodoBackupData) -> Bool {
        if data.lists.contains(where: { !$0.list.isExternal && ($0.list.id != "reminders" || !$0.list.reminders.isEmpty || !$0.list.sections.isEmpty) }) {
            return true
        }
        if !data.templates.isEmpty || !data.recentlyDeleted.isEmpty { return true }
        if !data.events.isEmpty || !data.deletedEvents.isEmpty { return true }
        if data.calendars.contains(where: { !$0.isExternal && $0.id != EventCalendar.personalId && $0.id != EventCalendar.workId }) {
            return true
        }
        if !data.countdowns.isEmpty || !data.deletedCountdowns.isEmpty { return true }
        if !data.intervals.isEmpty || !data.timerShortcuts.isEmpty || !data.timeLogs.isEmpty { return true }
        if !(data.courses.object?.isEmpty ?? true) { return true }
        if !data.pinnedListIds.isEmpty || !data.tagCatalog.isEmpty || !data.groceryPreferences.isEmpty { return true }
        return false
    }

    static func extractAll(from data: TodoBackupData) throws -> [String: ExtractedEntity] {
        var out: [String: ExtractedEntity] = [:]
        func put(_ kind: String, _ id: String, _ payload: BackupJSON) {
            guard !id.isEmpty else { return }
            out[entityKey(kind, id)] = ExtractedEntity(kind: kind, entityId: id, payload: payload, digest: payload.digest)
        }

        var localListIndex = 0
        for wrapper in data.lists where !wrapper.list.isExternal {
            var listMap = (try BackupJSONCodec.object(wrapper)).object ?? [:]
            listMap.removeValue(forKey: "reminders")
            listMap.removeValue(forKey: "count")
            listMap["order"] = .int(Int64(localListIndex))
            put("list", wrapper.list.id, .object(listMap))
            localListIndex += 1

            for (idxInList, reminder) in wrapper.list.reminders.enumerated() {
                let clean = TodoBackupCodec.stripMedia(reminder)
                var rMap = (try BackupJSONCodec.object(clean)).object ?? [:]
                rMap["listId"] = .string(wrapper.list.id)
                rMap["order"] = .int(Int64(idxInList))
                put("reminder", reminder.id, .object(rMap))
            }
        }

        for template in data.templates {
            var clean = template
            clean.reminders = clean.reminders.map(TodoBackupCodec.stripMedia)
            put("template", template.id, try BackupJSONCodec.object(clean))
        }

        for del in data.recentlyDeleted {
            var clean = del
            clean.reminder = TodoBackupCodec.stripMedia(del.reminder)
            put("deleted_reminder", del.reminder.id, try BackupJSONCodec.object(clean))
        }

        for cal in data.calendars where !cal.isExternal {
            put("calendar", cal.id, try BackupJSONCodec.object(cal))
        }

        for ev in data.events where ev.external == nil {
            var clean = ev
            clean.imageUris = []
            put("event", ev.id, try BackupJSONCodec.object(clean))
        }

        for delEv in data.deletedEvents {
            var clean = delEv
            clean.event.imageUris = []
            put("deleted_event", delEv.event.id, try BackupJSONCodec.object(clean))
        }

        for (idx, cd) in data.countdowns.enumerated() {
            var clean = cd
            clean.reminder = TodoBackupCodec.stripMedia(cd.reminder)
            clean.imagePath = nil
            var cdMap = (try BackupJSONCodec.object(clean)).object ?? [:]
            cdMap["order"] = .int(Int64(idx))
            put("countdown", cd.reminder.id, .object(cdMap))
        }

        for delCd in data.deletedCountdowns {
            var clean = delCd
            clean.item.reminder = TodoBackupCodec.stripMedia(delCd.item.reminder)
            clean.item.imagePath = nil
            put("deleted_countdown", delCd.item.reminder.id, try BackupJSONCodec.object(clean))
        }

        if let coursesArray = data.courses["courses"]?.array {
            for (idx, item) in coursesArray.enumerated() {
                guard let id = item["id"]?.string, !id.isEmpty else { continue }
                var map = item.object ?? [:]
                map["order"] = .int(Int64(idx))
                put("course", id, .object(map))
            }
        }

        if let termsArray = data.courses["terms"]?.array {
            for (idx, item) in termsArray.enumerated() {
                guard let id = item["id"]?.string, !id.isEmpty else { continue }
                var map = item.object ?? [:]
                map["order"] = .int(Int64(idx))
                put("course_term", id, .object(map))
            }
        }

        for (idx, interval) in data.intervals.enumerated() {
            var clean = interval
            clean.imagePath = nil
            var map = (try BackupJSONCodec.object(clean)).object ?? [:]
            map["order"] = .int(Int64(idx))
            put("interval", interval.id, .object(map))
        }

        for (idx, shortcut) in data.timerShortcuts.enumerated() {
            var map = (try BackupJSONCodec.object(shortcut)).object ?? [:]
            map["order"] = .int(Int64(idx))
            put("timer_shortcut", shortcut.id, .object(map))
        }

        for entry in data.timeLogs {
            put("time_log", entry.id, try BackupJSONCodec.object(entry))
        }

        let remindersMeta: BackupJSON = .object([
            "pinnedListIds": try BackupJSONCodec.object(data.pinnedListIds),
            "smartListPreferences": try BackupJSONCodec.object(data.smartListPreferences),
            "tagCatalog": try BackupJSONCodec.object(data.tagCatalog),
            "todaySectionOrder": try BackupJSONCodec.object(data.todaySectionOrder),
            "groceryPreferences": try BackupJSONCodec.object(data.groceryPreferences),
        ])
        put("singleton_prefs", "reminders_meta", remindersMeta)

        if let coursesObj = data.courses.object, !coursesObj.isEmpty {
            var metaObj: [String: BackupJSON] = [:]
            for key in courseMetaKeys {
                if let v = coursesObj[key] { metaObj[key] = v }
            }
            if !metaObj.isEmpty {
                put("singleton_prefs", "course_meta", .object(metaObj))
            }
        }

        for group in data.preferences where group.name != TodoBackupCodec.webLinksPrefGroupName {
            put("singleton_prefs", "pref_group:\(group.name)", try BackupJSONCodec.object(group))
        }

        return out
    }

    static func applyItems(_ items: [SyncItemRecord], onto baseData: TodoBackupData, reset: Bool) -> TodoBackupData {
        var data = reset ? emptyData() : baseData
        guard !items.isEmpty else {
            sanitize(&data)
            return data
        }

        // Apply structural containers before children (templates -> lists -> reminders; calendars -> events; terms -> courses).
        func phaseRank(_ kind: String) -> Int {
            switch kind {
            case "singleton_prefs": return 0
            case "template": return 1
            case "list": return 2
            case "reminder": return 3
            case "calendar": return 4
            case "event": return 5
            case "course_term": return 6
            case "course": return 7
            default: return 8
            }
        }
        let orderedItems = items.enumerated().sorted { a, b in
            let ra = phaseRank(a.element.kind)
            let rb = phaseRank(b.element.kind)
            if ra != rb { return ra < rb }
            if a.element.server_seq != b.element.server_seq { return a.element.server_seq < b.element.server_seq }
            return a.offset < b.offset
        }.map(\.element)

        var listOrders: [String: Int] = [:]
        var reminderOrders: [String: Int] = [:]
        var countdownOrders: [String: Int] = [:]
        var courseOrders: [String: Int] = [:]
        var termOrders: [String: Int] = [:]
        var intervalOrders: [String: Int] = [:]
        var shortcutOrders: [String: Int] = [:]

        for item in orderedItems {
            let isDelete = item.deleted || item.payload == nil
            switch item.kind {
            case "list":
                if isDelete {
                    data.lists.removeAll { $0.list.id == item.entity_id }
                } else if let payload = item.payload {
                    var map = payload.object ?? [:]
                    if let ord = map["order"]?.orderIndex { listOrders[item.entity_id] = ord }
                    map.removeValue(forKey: "order")
                    if var list = try? BackupJSONCodec.decode(.object(map), as: ReminderList.self) {
                        list.id = item.entity_id
                        list.externalSource = nil
                        if let i = data.lists.firstIndex(where: { $0.list.id == item.entity_id }) {
                            list.reminders = data.lists[i].list.reminders
                            data.lists[i] = AndroidBackupList(list)
                        } else {
                            list.reminders = []
                            data.lists.append(AndroidBackupList(list))
                        }
                    }
                }

            case "reminder":
                for i in data.lists.indices {
                    data.lists[i].list.reminders.removeAll { $0.id == item.entity_id }
                }
                if !isDelete, let payload = item.payload {
                    let listId = payload["listId"]?.string
                    if let ord = payload["order"]?.orderIndex { reminderOrders[item.entity_id] = ord }
                    if var reminder = try? BackupJSONCodec.decode(payload, as: Reminder.self) {
                        reminder.id = item.entity_id
                        reminder = TodoBackupCodec.reconcileUrlAndWebLinks(reminder)
                        if let listId, !listId.isEmpty {
                            if let idx = data.lists.firstIndex(where: { $0.list.id == listId }) {
                                data.lists[idx].list.reminders.append(reminder)
                            }
                        } else if let idx = data.lists.firstIndex(where: { !$0.list.isExternal }) {
                            data.lists[idx].list.reminders.append(reminder)
                        }
                    }
                }

            case "template":
                if isDelete {
                    data.templates.removeAll { $0.id == item.entity_id }
                } else if let payload = item.payload {
                    var map = payload.object ?? [:]
                    if case .int(let c)? = map["color"] {
                        map["color"] = .int(Int64(Int32(truncatingIfNeeded: c)))
                    }
                    if var tpl = try? BackupJSONCodec.decode(.object(map), as: AndroidBackupTemplate.self) {
                        tpl.id = item.entity_id
                        tpl.reminders = tpl.reminders.map(TodoBackupCodec.reconcileUrlAndWebLinks)
                        if let i = data.templates.firstIndex(where: { $0.id == item.entity_id }) {
                            data.templates[i] = tpl
                        } else {
                            data.templates.append(tpl)
                        }
                    }
                }

            case "deleted_reminder":
                if isDelete {
                    data.recentlyDeleted.removeAll { $0.reminder.id == item.entity_id }
                } else if let payload = item.payload,
                          var del = try? BackupJSONCodec.decode(payload, as: DeletedReminder.self) {
                    del.reminder.id = item.entity_id
                    del.reminder = TodoBackupCodec.reconcileUrlAndWebLinks(del.reminder)
                    if let i = data.recentlyDeleted.firstIndex(where: { $0.reminder.id == item.entity_id }) {
                        data.recentlyDeleted[i] = del
                    } else {
                        data.recentlyDeleted.append(del)
                    }
                }

            case "calendar":
                if isDelete {
                    data.calendars.removeAll { $0.id == item.entity_id }
                } else if let payload = item.payload,
                          var cal = try? BackupJSONCodec.decode(payload, as: EventCalendar.self) {
                    cal.id = item.entity_id
                    cal.externalSource = nil
                    if let i = data.calendars.firstIndex(where: { $0.id == item.entity_id }) {
                        data.calendars[i] = cal
                    } else {
                        data.calendars.append(cal)
                    }
                }

            case "event":
                if isDelete {
                    data.events.removeAll { $0.id == item.entity_id }
                } else if let payload = item.payload,
                          var ev = try? BackupJSONCodec.decode(payload, as: CalendarEvent.self) {
                    ev.id = item.entity_id
                    ev.external = nil
                    if let i = data.events.firstIndex(where: { $0.id == item.entity_id }) {
                        data.events[i] = ev
                    } else {
                        data.events.append(ev)
                    }
                }

            case "deleted_event":
                if isDelete {
                    data.deletedEvents.removeAll { $0.event.id == item.entity_id }
                } else if let payload = item.payload,
                          var delEv = try? BackupJSONCodec.decode(payload, as: DeletedCalendarEvent.self) {
                    delEv.event.id = item.entity_id
                    if let i = data.deletedEvents.firstIndex(where: { $0.event.id == item.entity_id }) {
                        data.deletedEvents[i] = delEv
                    } else {
                        data.deletedEvents.append(delEv)
                    }
                }

            case "countdown":
                if isDelete {
                    data.countdowns.removeAll { $0.reminder.id == item.entity_id }
                } else if let payload = item.payload {
                    var map = payload.object ?? [:]
                    if let ord = map["order"]?.orderIndex { countdownOrders[item.entity_id] = ord }
                    map.removeValue(forKey: "order")
                    if case .int(let c)? = map["color"] {
                        map["color"] = .int(Int64(Int32(truncatingIfNeeded: c)))
                    }
                    if var cd = try? BackupJSONCodec.decode(.object(map), as: BackupCountdown.self) {
                        cd.reminder.id = item.entity_id
                        cd.reminder = TodoBackupCodec.reconcileUrlAndWebLinks(cd.reminder)
                        if let i = data.countdowns.firstIndex(where: { $0.reminder.id == item.entity_id }) {
                            data.countdowns[i] = cd
                        } else {
                            data.countdowns.append(cd)
                        }
                    }
                }

            case "deleted_countdown":
                if isDelete {
                    data.deletedCountdowns.removeAll { $0.item.reminder.id == item.entity_id }
                } else if let payload = item.payload,
                          var delCd = try? BackupJSONCodec.decode(payload, as: DeletedCountdown.self) {
                    delCd.item.reminder.id = item.entity_id
                    if let i = data.deletedCountdowns.firstIndex(where: { $0.item.reminder.id == item.entity_id }) {
                        data.deletedCountdowns[i] = delCd
                    } else {
                        data.deletedCountdowns.append(delCd)
                    }
                }

            case "course":
                var coursesObj = data.courses.object ?? [:]
                var arr = coursesObj["courses"]?.array ?? []
                if isDelete {
                    arr.removeAll { $0["id"]?.string == item.entity_id }
                } else if let payload = item.payload {
                    var map = payload.object ?? [:]
                    if let ord = map["order"]?.orderIndex { courseOrders[item.entity_id] = ord }
                    map.removeValue(forKey: "order")
                    map["id"] = .string(item.entity_id)
                    let clean = BackupJSON.object(map)
                    if let i = arr.firstIndex(where: { $0["id"]?.string == item.entity_id }) {
                        arr[i] = clean
                    } else {
                        arr.append(clean)
                    }
                }
                coursesObj["courses"] = .array(arr)
                data.courses = .object(coursesObj)

            case "course_term":
                var coursesObj = data.courses.object ?? [:]
                var arr = coursesObj["terms"]?.array ?? []
                if isDelete {
                    arr.removeAll { $0["id"]?.string == item.entity_id }
                } else if let payload = item.payload {
                    var map = payload.object ?? [:]
                    if let ord = map["order"]?.orderIndex { termOrders[item.entity_id] = ord }
                    map.removeValue(forKey: "order")
                    map["id"] = .string(item.entity_id)
                    let clean = BackupJSON.object(map)
                    if let i = arr.firstIndex(where: { $0["id"]?.string == item.entity_id }) {
                        arr[i] = clean
                    } else {
                        arr.append(clean)
                    }
                }
                coursesObj["terms"] = .array(arr)
                data.courses = .object(coursesObj)

            case "interval":
                if isDelete {
                    data.intervals.removeAll { $0.id == item.entity_id }
                } else if let payload = item.payload {
                    var map = payload.object ?? [:]
                    if let ord = map["order"]?.orderIndex { intervalOrders[item.entity_id] = ord }
                    map.removeValue(forKey: "order")
                    if var interval = try? BackupJSONCodec.decode(.object(map), as: IntervalSequence.self) {
                        interval.id = item.entity_id
                        if let i = data.intervals.firstIndex(where: { $0.id == item.entity_id }) {
                            data.intervals[i] = interval
                        } else {
                            data.intervals.append(interval)
                        }
                    }
                }

            case "timer_shortcut":
                if isDelete {
                    data.timerShortcuts.removeAll { $0.id == item.entity_id }
                } else if let payload = item.payload {
                    var map = payload.object ?? [:]
                    if let ord = map["order"]?.orderIndex { shortcutOrders[item.entity_id] = ord }
                    map.removeValue(forKey: "order")
                    if var preset = try? BackupJSONCodec.decode(.object(map), as: TimerPreset.self) {
                        preset.id = item.entity_id
                        if let i = data.timerShortcuts.firstIndex(where: { $0.id == item.entity_id }) {
                            data.timerShortcuts[i] = preset
                        } else {
                            data.timerShortcuts.append(preset)
                        }
                    }
                }

            case "time_log":
                if isDelete {
                    data.timeLogs.removeAll { $0.id == item.entity_id }
                } else if let payload = item.payload,
                          var entry = try? BackupJSONCodec.decode(payload, as: TimeLogEntry.self) {
                    entry.id = item.entity_id
                    if let i = data.timeLogs.firstIndex(where: { $0.id == item.entity_id }) {
                        data.timeLogs[i] = entry
                    } else {
                        data.timeLogs.append(entry)
                    }
                }

            case "singleton_prefs":
                if item.entity_id == "reminders_meta" {
                    if isDelete {
                        data.pinnedListIds = []
                        data.smartListPreferences = SmartListKind.defaultOrder.map { SmartListPreference(id: $0.rawValue, isVisible: true) }
                        data.tagCatalog = []
                        data.todaySectionOrder = ["Morning", "Afternoon", "Tonight"]
                        data.groceryPreferences = []
                    } else if let payload = item.payload {
                        if let v = payload["pinnedListIds"], let decoded = try? BackupJSONCodec.decode(v, as: [String].self) {
                            data.pinnedListIds = decoded
                        }
                        if let v = payload["smartListPreferences"], let decoded = try? BackupJSONCodec.decode(v, as: [SmartListPreference].self) {
                            data.smartListPreferences = decoded
                        }
                        if let v = payload["tagCatalog"], let decoded = try? BackupJSONCodec.decode(v, as: [String].self) {
                            data.tagCatalog = decoded
                        }
                        if let v = payload["todaySectionOrder"], let decoded = try? BackupJSONCodec.decode(v, as: [String].self) {
                            data.todaySectionOrder = decoded
                        }
                        if let v = payload["groceryPreferences"], let decoded = try? BackupJSONCodec.decode(v, as: [GroceryPreference].self) {
                            data.groceryPreferences = decoded
                        }
                    }
                } else if item.entity_id == "course_meta" {
                    var coursesObj = data.courses.object ?? [:]
                    if isDelete {
                        for key in courseMetaKeys { coursesObj.removeValue(forKey: key) }
                        let hasCourses = !(coursesObj["courses"]?.array?.isEmpty ?? true)
                        let hasTerms = !(coursesObj["terms"]?.array?.isEmpty ?? true)
                        data.courses = (hasCourses || hasTerms) ? .object(coursesObj) : .object([:])
                    } else if let payload = item.payload {
                        for key in courseMetaKeys {
                            if let v = payload[key], v != .null {
                                coursesObj[key] = v
                            } else if key == "currentTermId" {
                                coursesObj.removeValue(forKey: "currentTermId")
                            }
                        }
                        data.courses = .object(coursesObj)
                    }
                } else if item.entity_id.hasPrefix("pref_group:") {
                    let groupName = String(item.entity_id.dropFirst("pref_group:".count))
                    guard groupName != TodoBackupCodec.webLinksPrefGroupName else { continue }
                    if isDelete {
                        data.preferences.removeAll { $0.name == groupName }
                    } else if let payload = item.payload,
                              var group = try? BackupJSONCodec.decode(payload, as: BackupPreferenceGroup.self) {
                        group.name = groupName
                        if let i = data.preferences.firstIndex(where: { $0.name == groupName }) {
                            data.preferences[i] = group
                        } else {
                            data.preferences.append(group)
                        }
                        data.preferences.sort { $0.name < $1.name }
                    }
                }

            default:
                continue
            }
        }

        data.lists = sortByOrder(data.lists, id: { $0.list.id }, orders: listOrders)
        for i in data.lists.indices {
            data.lists[i].list.reminders = sortByOrder(data.lists[i].list.reminders, id: \.id, orders: reminderOrders)
            data.lists[i] = AndroidBackupList(data.lists[i].list)
        }
        data.countdowns = sortByOrder(data.countdowns, id: { $0.reminder.id }, orders: countdownOrders)
        data.intervals = sortByOrder(data.intervals, id: \.id, orders: intervalOrders)
        data.timerShortcuts = sortByOrder(data.timerShortcuts, id: \.id, orders: shortcutOrders)
        if var coursesObj = data.courses.object {
            if let coursesArr = coursesObj["courses"]?.array, !courseOrders.isEmpty {
                coursesObj["courses"] = .array(sortByOrder(coursesArr, id: { $0["id"]?.string ?? "" }, orders: courseOrders))
            }
            if let termsArr = coursesObj["terms"]?.array, !termOrders.isEmpty {
                coursesObj["terms"] = .array(sortByOrder(termsArr, id: { $0["id"]?.string ?? "" }, orders: termOrders))
            }
            data.courses = .object(coursesObj)
        }

        sanitize(&data)
        return data
    }

    static func applyOrders(from items: [SyncItemRecord], onto data: TodoBackupData) -> TodoBackupData {
        var out = data
        var listOrders: [String: Int] = [:]
        var reminderOrders: [String: Int] = [:]
        var countdownOrders: [String: Int] = [:]
        var courseOrders: [String: Int] = [:]
        var termOrders: [String: Int] = [:]
        var intervalOrders: [String: Int] = [:]
        var shortcutOrders: [String: Int] = [:]

        for item in items where !item.deleted {
            guard let ord = item.payload?["order"]?.orderIndex else { continue }
            switch item.kind {
            case "list": listOrders[item.entity_id] = ord
            case "reminder": reminderOrders[item.entity_id] = ord
            case "countdown": countdownOrders[item.entity_id] = ord
            case "course": courseOrders[item.entity_id] = ord
            case "course_term": termOrders[item.entity_id] = ord
            case "interval": intervalOrders[item.entity_id] = ord
            case "timer_shortcut": shortcutOrders[item.entity_id] = ord
            default: break
            }
        }

        out.lists = sortByOrder(out.lists, id: { $0.list.id }, orders: listOrders)
        for i in out.lists.indices {
            out.lists[i].list.reminders = sortByOrder(out.lists[i].list.reminders, id: \.id, orders: reminderOrders)
            out.lists[i] = AndroidBackupList(out.lists[i].list)
        }
        out.countdowns = sortByOrder(out.countdowns, id: { $0.reminder.id }, orders: countdownOrders)
        out.intervals = sortByOrder(out.intervals, id: \.id, orders: intervalOrders)
        out.timerShortcuts = sortByOrder(out.timerShortcuts, id: \.id, orders: shortcutOrders)
        if var coursesObj = out.courses.object {
            if let coursesArr = coursesObj["courses"]?.array, !courseOrders.isEmpty {
                coursesObj["courses"] = .array(sortByOrder(coursesArr, id: { $0["id"]?.string ?? "" }, orders: courseOrders))
            }
            if let termsArr = coursesObj["terms"]?.array, !termOrders.isEmpty {
                coursesObj["terms"] = .array(sortByOrder(termsArr, id: { $0["id"]?.string ?? "" }, orders: termOrders))
            }
            out.courses = .object(coursesObj)
        }
        sanitize(&out)
        return out
    }

    static func overlayDirtyLocal(dirtyKeys: Set<String>, localEntities: [String: ExtractedEntity], onto data: TodoBackupData) -> TodoBackupData {
        let dirtyRecords: [SyncItemRecord] = dirtyKeys.compactMap { key in
            guard let ent = localEntities[key] else { return nil }
            return SyncItemRecord(kind: ent.kind, entity_id: ent.entityId, payload: ent.payload, deleted: false)
        }
        return applyItems(dirtyRecords, onto: data, reset: false)
    }

    static func sanitize(_ data: inout TodoBackupData) {
        let groupIds = Set(data.lists.filter { $0.list.isGroup }.map { $0.list.id })
        let templateIds = Set(data.templates.map(\.id))
        for i in data.lists.indices {
            if let parent = data.lists[i].list.parentGroupId,
               data.lists[i].list.isGroup || !groupIds.contains(parent) {
                data.lists[i].list.parentGroupId = nil
            }
            if let tplId = data.lists[i].list.templateId, !templateIds.contains(tplId) {
                data.lists[i].list.templateId = nil
            }
        }
        let validCalendars = Set((data.calendars.isEmpty ? EventCalendar.defaults : data.calendars).map(\.id))
        data.events.removeAll { !validCalendars.contains($0.calendarId) }
        if data.todaySectionOrder.count != 3 || Set(data.todaySectionOrder) != Set(["Morning", "Afternoon", "Tonight"]) {
            data.todaySectionOrder = ["Morning", "Afternoon", "Tonight"]
        }
        data.tagCatalog = Array(NSOrderedSet(array: data.tagCatalog).compactMap { $0 as? String })
        data.pinnedListIds = Array(NSOrderedSet(array: data.pinnedListIds).compactMap { $0 as? String })
    }

    static func mergeEntityConflict(
        kind: String,
        entityId: String,
        localPayload: BackupJSON,
        remotePayload: BackupJSON,
        localUpdatedAt: Int64,
        remoteUpdatedAt: Int64
    ) -> (merged: BackupJSON, matchesRemote: Bool) {
        if localPayload.digest == remotePayload.digest {
            return (remotePayload, true)
        }
        let remoteIsNewer = remoteUpdatedAt > localUpdatedAt
        if kind == "singleton_prefs" {
            if entityId.hasPrefix("pref_group:") {
                let lEntries = localPayload["entries"]?.array ?? []
                let rEntries = remotePayload["entries"]?.array ?? []
                var byKey: [String: BackupJSON] = [:]
                for entry in lEntries {
                    if let k = entry["key"]?.string { byKey[k] = entry }
                }
                for entry in rEntries {
                    guard let k = entry["key"]?.string else { continue }
                    if byKey[k] == nil || remoteIsNewer {
                        byKey[k] = entry
                    }
                }
                let sortedEntries = byKey.keys.sorted().compactMap { byKey[$0] }
                let groupName = remotePayload["name"] ?? localPayload["name"] ?? .string(String(entityId.dropFirst("pref_group:".count)))
                let merged = BackupJSON.object(["name": groupName, "entries": .array(sortedEntries)])
                return (merged, merged.digest == remotePayload.digest)
            }
            if entityId == "reminders_meta" {
                var out = (remoteIsNewer ? remotePayload : localPayload).object ?? [:]
                let lTags = localPayload["tagCatalog"]?.array?.compactMap(\.string) ?? []
                let rTags = remotePayload["tagCatalog"]?.array?.compactMap(\.string) ?? []
                var unionTags = remoteIsNewer ? rTags : lTags
                for t in (remoteIsNewer ? lTags : rTags) where !unionTags.contains(t) { unionTags.append(t) }
                out["tagCatalog"] = .array(unionTags.map { .string($0) })
                let merged = BackupJSON.object(out)
                return (merged, merged.digest == remotePayload.digest)
            }
        }
        let winner = remoteIsNewer ? remotePayload : localPayload
        return (winner, winner.digest == remotePayload.digest)
    }

    static func orderedForBatch(_ changes: [PendingSyncChange]) -> [PendingSyncChange] {
        func rank(_ c: PendingSyncChange) -> Int {
            let isDelete = c.op == "delete"
            switch (c.kind, isDelete) {
            case ("singleton_prefs", false): return 0
            case ("template", false): return 1
            case ("list", false): return 2
            case ("reminder", false): return 3
            case ("calendar", false): return 4
            case ("event", false): return 5
            case ("course_term", false): return 6
            case ("course", false): return 7
            case (_, false): return 8
            case ("reminder", true): return 9
            case ("list", true): return 10
            case ("event", true): return 11
            case ("calendar", true): return 12
            case ("course", true): return 13
            case ("course_term", true): return 14
            default: return 15
            }
        }
        return changes.sorted { a, b in
            let ra = rank(a)
            let rb = rank(b)
            if ra != rb { return ra < rb }
            if a.kind != b.kind { return a.kind < b.kind }
            return a.entityId < b.entityId
        }
    }

    private static func sortByOrder<T>(_ items: [T], id: (T) -> String, orders: [String: Int]) -> [T] {
        guard !orders.isEmpty else { return items }
        return items.enumerated().sorted { a, b in
            let oa = orders[id(a.element)]
            let ob = orders[id(b.element)]
            let keyA = oa ?? a.offset
            let keyB = ob ?? b.offset
            if keyA != keyB { return keyA < keyB }
            if (oa != nil) != (ob != nil) { return oa != nil }
            return a.offset < b.offset
        }.map(\.element)
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0, !isEmpty else { return isEmpty ? [] : [self] }
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}

@MainActor
final class CloudSyncService: ObservableObject {
    @Published private(set) var availability: CloudServiceAvailability = .checking
    var isAvailable: Bool { availability == .available }
    @Published private(set) var session: PocketBaseSession?
    @Published private(set) var mode: CloudSyncMode { didSet { UserDefaults.standard.set(mode.storageKey, forKey: "cloud.sync.mode") } }
    @Published private(set) var enabled = false { didSet { UserDefaults.standard.set(enabled, forKey: "cloud.sync.enabled") } }
    @Published private(set) var status: CloudSyncStatus = .idle
    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var remoteRecordId: String?
    @Published var errorMessage: String?
    /// True when sync is switched on but this device no longer holds a usable session (token expired,
    /// revoked, or the Keychain item did not survive a device restore). Sync resumes after signing in.
    @Published private(set) var sessionExpired = false

    private let backup: TodoBackupService
    private var client: PocketBaseClient?
    /// Authenticated transport shared with list/template sharing.
    var activeClient: PocketBaseClient? { isAvailable ? client : nil }
    private var regionObservation: AnyCancellable?
    private var debounce: Task<Void, Never>?
    private var poll: Task<Void, Never>?
    private var syncing = false
    private var applyingRemote = false
    private var changesDuringSync = false
    private var resyncRequested = false
    private var isLegacyServer = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private let defaults = UserDefaults.standard
    /// Persisted so edits made just before the app was suspended or killed are still uploaded later.
    private let pendingUploadKey = "cloud.sync.pendingUpload"

    init(backup: TodoBackupService) {
        self.backup = backup
        session = KeychainSessionStore.load()
        let storedMode = defaults.string(forKey: "cloud.sync.mode") ?? ""
        mode = CloudSyncMode.allCases.first { $0.storageKey == storedMode || $0.rawValue == storedMode } ?? .bidirectional
        enabled = defaults.bool(forKey: "cloud.sync.enabled")
        remoteRecordId = defaults.string(forKey: "cloud.sync.remoteRecordId")
        lastSyncedAt = defaults.object(forKey: "cloud.sync.lastSyncedAt") as? Date
        if let session { client = PocketBaseClient(session) }
        regionObservation = CloudServiceRegion.shared.$availability.sink { [weak self] value in
            self?.regionDidChange(value)
        }
    }

    private func regionDidChange(_ value: CloudServiceAvailability) {
        availability = value
        guard isAvailable else {
            debounce?.cancel(); debounce = nil
            poll?.cancel(); poll = nil
            client?.cancelRequests(); client = nil
            resyncRequested = false
            endBackgroundTask()
            status = .idle; errorMessage = nil
            // Keep local data and the saved session, so a region change never deletes reminders.
            return
        }
        if client == nil, let session { client = PocketBaseClient(session) }
        guard enabled else { return }
        if session == nil { markSessionExpired(); return }
        startPolling()
        if syncing { resyncRequested = true }
        else { Task { await syncNow() } }
    }

    private static var signInAgainMessage: String {
        String(localized: "Your sign-in has expired. Sign in again to resume cloud sync.")
    }

    private func markSessionExpired() {
        sessionExpired = true
        status = .error(Self.signInAgainMessage)
        errorMessage = Self.signInAgainMessage
    }

    /// Drops an unusable session but keeps the sync switch, mode, baseline and record id, so signing
    /// back in to the same account continues the same three-way merge instead of starting over.
    private func expireSession() {
        debounce?.cancel(); debounce = nil
        poll?.cancel(); poll = nil
        KeychainSessionStore.clear()
        session = nil; client = nil
        markSessionExpired()
    }

    var hasSignedInBefore: Bool { defaults.bool(forKey: "cloud.sync.hasSignedInBefore") }

    /// Date of the scheduled deletion of an account that just signed in; the sign-in only completes
    /// after `restorePendingAccount()` (or is dropped by `discardPendingAccount()`).
    @Published private(set) var pendingDeletionDate: String?
    private var pendingRestore: (session: PocketBaseSession, transport: PocketBaseClient)?

    func signIn(server: String, email: String, password: String) async throws {
        try CloudServiceRegion.shared.requireAvailable()
        let transport = PocketBaseClient(PocketBaseSession(userId: "", email: email, server: server, token: ""))
        let newSession = try await transport.signIn(server: server, email: email, password: password)
        if let deleteAfter = newSession.deleteAfter {
            pendingRestore = (newSession, transport)
            pendingDeletionDate = deleteAfter
            return
        }
        try applySignedInSession(newSession, transport: transport)
    }

    func restorePendingAccount() async throws {
        guard let pending = pendingRestore else { return }
        try await pending.transport.restoreAccount()
        var restored = pending.session
        restored.deleteAfter = nil
        await pending.transport.update(restored)
        pendingRestore = nil
        pendingDeletionDate = nil
        try applySignedInSession(restored, transport: pending.transport)
    }

    func discardPendingAccount() {
        pendingRestore = nil
        pendingDeletionDate = nil
    }

    /// Schedules this account for deletion in 7 days. The server signs out every device; the caller
    /// signs this device out (keeping local data) once the user has seen the date.
    func requestAccountDeletion(password: String) async throws -> String {
        try CloudServiceRegion.shared.requireAvailable()
        guard let client, session != nil else { throw PocketBaseError.expiredSession }
        return try await client.requestAccountDeletion(password: password)
    }

    func signUp(server: String, email: String, password: String, passwordConfirm: String) async throws {
        try CloudServiceRegion.shared.requireAvailable()
        let transport = PocketBaseClient(PocketBaseSession(userId: "", email: email, server: server, token: ""))
        let newSession = try await transport.signUp(server: server, email: email, password: password, passwordConfirm: passwordConfirm)
        try applySignedInSession(newSession, transport: transport)
    }

    /// Changes the account password and keeps this device signed in with the token issued afterwards.
    func changePassword(current: String, new: String) async throws {
        try CloudServiceRegion.shared.requireAvailable()
        guard let client, session != nil else { throw PocketBaseError.expiredSession }
        let updated = try await client.changePassword(oldPassword: current, newPassword: new)
        _ = KeychainSessionStore.save(updated)
        session = updated
    }

    private func applySignedInSession(_ newSession: PocketBaseSession, transport: PocketBaseClient) throws {
        try CloudServiceRegion.shared.requireAvailable()
        guard KeychainSessionStore.save(newSession) else {
            throw PocketBaseError.diagnosed(
                message: String(localized: "Could not save the session in Keychain."),
                diagnostic: SignInDiagnostic(stage: "Local Session Storage", summary: "Keychain write failed", details: "Could not persist session for \(newSession.email)")
            )
        }
        defaults.set(true, forKey: "cloud.sync.hasSignedInBefore")
        session = newSession; client = transport; errorMessage = nil; isLegacyServer = false
        if let existing = try? readIncrementalState(), let existingKey = existing.accountKey, existingKey != newSession.accountKey {
            try? FileManager.default.removeItem(at: incrementalStateURL)
        }
        let wasExpired = sessionExpired
        sessionExpired = false
        if case .error = status { status = .idle }
        guard enabled else { return }
        if hasSyncedWithDifferentAccount(newSession) {
            // The sync screen asks before merging into another account's data.
            enabled = false
            status = .idle
        } else {
            startPolling()
            if wasExpired || defaults.bool(forKey: pendingUploadKey) || mode != .uploadOnly {
                Task { await syncNow() }
            }
        }
    }

    func hasSyncedWithDifferentAccount(_ target: PocketBaseSession) -> Bool {
        guard let previous = defaults.string(forKey: "cloud.sync.accountKey"), !previous.isEmpty else { return false }
        return previous != target.accountKey
    }

    func recordSyncedAccount(_ target: PocketBaseSession) {
        defaults.set(target.accountKey, forKey: "cloud.sync.accountKey")
    }

    func signOut(removeLocalData: Bool = false) {
        debounce?.cancel(); poll?.cancel()
        KeychainSessionStore.clear()
        session = nil; client = nil; enabled = false; remoteRecordId = nil; lastSyncedAt = nil
        sessionExpired = false
        defaults.removeObject(forKey: "cloud.sync.remoteRecordId")
        defaults.removeObject(forKey: pendingUploadKey)
        defaults.removeObject(forKey: "cloud.sync.lastSyncedAt")
        status = .idle
        isLegacyServer = false
        try? FileManager.default.removeItem(at: baselineURL)
        try? FileManager.default.removeItem(at: incrementalStateURL)
        if removeLocalData {
            defaults.removeObject(forKey: "cloud.sync.accountKey")
            let defaultLists = [ReminderList(id: "reminders", name: String(localized: "Reminders"), colorArgb: ListPalette.defaultArgb, icon: "list.bullet")]
            let cleared = TodoBackupData(
                reminders: TodoDataSnapshot(lists: defaultLists, recentlyDeleted: [],
                                            templates: [], groceryPreferences: [], pinnedListIds: [],
                                            smartListPreferences: SmartListKind.defaultOrder.map { SmartListPreference(id: $0.rawValue, isVisible: true) },
                                            tagCatalog: [], todaySectionOrder: ["Morning", "Afternoon", "Tonight"], mergeMap: []),
                calendars: EventCalendar.defaults,
                events: [],
                countdowns: []
            )
            try? backup.apply(FullTodoSnapshot(data: cleared, mergeMap: []))
        }
    }

    func setEnabled(_ value: Bool) {
        guard !value || isAvailable else { return }
        enabled = value
        debounce?.cancel(); poll?.cancel()
        if value, session != nil {
            startPolling()
            if syncing { resyncRequested = true }
            else { Task { await syncNow() } }
        } else {
            status = .idle
            sessionExpired = false
        }
    }

    func setMode(_ value: CloudSyncMode) {
        mode = value
        if value == .downloadOnly { debounce?.cancel() }
        if syncing { resyncRequested = true }
        else if enabled, session != nil { Task { await syncNow() } }
    }

    func localChanged() {
        guard isAvailable, enabled, session != nil, mode != .downloadOnly else { return }
        guard !applyingRemote else { return }
        defaults.set(true, forKey: pendingUploadKey)
        if syncing { changesDuringSync = true; return }
        debounce?.cancel(); status = .pending
        let delay: UInt64 = isLegacyServer ? 10_000_000_000 : 2_000_000_000
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, let self else { return }
            self.debounce = nil
            await self.syncNow()
        }
    }

    func syncNow() async {
        guard isAvailable, enabled, let startingSession = session, let client else { return }
        if syncing { return }
        let syncMode = mode
        syncing = true; debounce?.cancel(); status = .syncing; errorMessage = nil
        changesDuringSync = false
        defer {
            syncing = false
            if resyncRequested {
                resyncRequested = false
                changesDuringSync = false
                if enabled, session != nil { Task { await syncNow() } }
            } else if changesDuringSync { changesDuringSync = false; localChanged() }
        }
        do {
            if isLegacyServer {
                try await syncLegacySnapshot(startingSession: startingSession, client: client, syncMode: syncMode)
            } else {
                do {
                    try await syncIncremental(startingSession: startingSession, client: client, syncMode: syncMode)
                } catch PocketBaseError.http(404, _) {
                    isLegacyServer = true
                    try await syncLegacySnapshot(startingSession: startingSession, client: client, syncMode: syncMode)
                }
            }
            guard isAvailable, self.client === client, enabled, mode == syncMode, session?.accountKey == startingSession.accountKey else { return }
            lastSyncedAt = Date(); defaults.set(lastSyncedAt, forKey: "cloud.sync.lastSyncedAt")
            defaults.set(startingSession.accountKey, forKey: "cloud.sync.accountKey")
            let remainingOutbox = (try? readIncrementalState())?.outbox.isEmpty ?? true
            if !changesDuringSync && (isLegacyServer || remainingOutbox || syncMode == .downloadOnly) {
                defaults.set(false, forKey: pendingUploadKey)
            }
            // A 401/403 retry inside the client may have rotated the token; keep the Keychain copy current.
            let latestSession = await client.currentSession()
            guard isAvailable, self.client === client else { return }
            if latestSession.accountKey == startingSession.accountKey, latestSession.token != session?.token {
                session = latestSession; _ = KeychainSessionStore.save(latestSession)
            }
            status = .idle
        } catch PocketBaseError.expiredSession {
            guard isAvailable, self.client === client else { return }
            expireSession()
        } catch {
            guard isAvailable, self.client === client else { return }
            status = .error(error.localizedDescription); errorMessage = error.localizedDescription
        }
    }

    private func syncIncremental(startingSession: PocketBaseSession, client: PocketBaseClient, syncMode: CloudSyncMode) async throws {
        var activeSession = startingSession
        if PocketBaseClient.expiresSoon(activeSession.token) || activeSession.userId.isEmpty {
            activeSession = try await client.refresh()
            guard isAvailable, self.client === client, enabled, mode == syncMode, session?.accountKey == startingSession.accountKey else { return }
            session = activeSession; await client.update(activeSession); _ = KeychainSessionStore.save(activeSession)
        }

        var state = loadIncrementalState(for: activeSession.accountKey)
        let initialState = state
        let local = backup.capture()
        var expectedLocal = local.data
        var workingData = local.data
        let localEntities = try IncrementalEntityCodec.extractAll(from: local.data)
        let nowMs = Int64((Date().timeIntervalSince1970 * 1000.0).rounded())

        if syncMode == .uploadOnly {
            updateOutbox(&state, localEntities: localEntities, nowMs: nowMs)
            if state.outbox.isEmpty {
                if state.seq == 0 && !state.checkedLegacySnapshot {
                    let probe = try await client.syncChanges(sinceSeq: 0, limit: 1)
                    guard isAvailable, self.client === client, enabled, mode == syncMode, session?.accountKey == startingSession.accountKey else { return }
                    state.checkedLegacySnapshot = true
                    if probe.latest_seq > 0 { state.seq = probe.latest_seq }
                }
            } else {
                guard CloudSnapshotMerger.equivalent(backup.capture().data, expectedLocal) else {
                    changesDuringSync = true
                    throw BackupError("Local data changed during sync; trying again.")
                }
                var unusedCommit = false
                try await pushOutbox(&state, client: client, syncMode: syncMode, startingSession: startingSession, workingData: &workingData, needsCommit: &unusedCommit)
            }
            if state != initialState { try saveIncrementalState(state) }
            return
        }

        let isFirstSync = (state.seq == 0 && state.digests.isEmpty && state.outbox.isEmpty)
        if syncMode == .bidirectional && !isFirstSync {
            updateOutbox(&state, localEntities: localEntities, nowMs: nowMs)
        }

        var pulledItems: [SyncItemRecord] = []
        var cursor = state.seq
        var latestSeq = state.seq
        var didReset = false
        var allowedReset = true

        while true {
            let page = try await client.syncChanges(sinceSeq: cursor, limit: 500)
            guard isAvailable, self.client === client, enabled, mode == syncMode, session?.accountKey == startingSession.accountKey else { return }
            if page.reset_required && allowedReset {
                allowedReset = false
                didReset = true
                pulledItems.removeAll()
                cursor = 0
                latestSeq = 0
                state.seq = 0
                state.versions = [:]
                state.digests = [:]
                for k in state.outbox.keys {
                    state.outbox[k]?.baseVersion = nil
                }
                continue
            }
            pulledItems.append(contentsOf: page.items)
            latestSeq = max(latestSeq, page.latest_seq)
            if !page.has_more || page.next_seq <= cursor {
                break
            }
            cursor = page.next_seq
        }

        var migratedLegacy = false
        if isFirstSync && pulledItems.isEmpty && latestSeq == 0 && !state.checkedLegacySnapshot {
            state.checkedLegacySnapshot = true
            if let legacy = try await fetchLatestLegacySnapshot(client: client) {
                guard isAvailable, self.client === client, enabled, mode == syncMode, session?.accountKey == startingSession.accountKey else { return }
                let baseline = try? readBaseline()
                if syncMode == .bidirectional {
                    let compatibleRemote = preserveMissingSections(legacy.envelope, local: local.data)
                    let compatibleBase = baseline.map { base in
                        var envelope = legacy.envelope
                        envelope.data = base
                        return preserveMissingSections(envelope, local: local.data)
                    }
                    workingData = try CloudSnapshotMerger.merge(
                        base: compatibleBase,
                        local: local.data,
                        remote: compatibleRemote,
                        remoteIsNewer: legacy.date >= (lastSyncedAt ?? .distantPast)
                    )
                } else {
                    var migrated = preserveMissingSections(legacy.envelope, local: local.data)
                    migrated = CloudSnapshotMerger.preserveLocalMedia(migrated, local: local.data)
                    workingData = migrated
                }
                migratedLegacy = true
            }
        } else if !pulledItems.isEmpty || latestSeq > 0 {
            state.checkedLegacySnapshot = true
        }

        if isFirstSync && !pulledItems.isEmpty {
            let remoteHasLists = pulledItems.contains { $0.kind == "list" && !$0.deleted }
            if syncMode == .downloadOnly || !IncrementalEntityCodec.hasMeaningfulLocalData(local.data) {
                let remoteApplied = IncrementalEntityCodec.applyItems(pulledItems, onto: workingData, reset: remoteHasLists)
                workingData = CloudSnapshotMerger.preserveLocalMedia(remoteApplied, local: local.data)
            } else {
                let remoteOnly = IncrementalEntityCodec.applyItems(pulledItems, onto: IncrementalEntityCodec.emptyData(), reset: true)
                var merged = try CloudSnapshotMerger.merge(base: nil, local: local.data, remote: remoteOnly, remoteIsNewer: true)
                merged = IncrementalEntityCodec.applyOrders(from: pulledItems, onto: merged)
                workingData = merged
            }
            for item in pulledItems {
                let k = IncrementalEntityCodec.entityKey(item.kind, item.entity_id)
                state.versions[k] = item.version
                if item.deleted {
                    state.digests.removeValue(forKey: k)
                }
            }
        } else if !pulledItems.isEmpty || didReset {
            let dirtyKeys = (syncMode == .bidirectional) ? Set(state.outbox.keys) : Set<String>()
            let itemsToApply = pulledItems.filter { !dirtyKeys.contains(IncrementalEntityCodec.entityKey($0.kind, $0.entity_id)) }
            if didReset {
                var rebuilt = IncrementalEntityCodec.applyItems(itemsToApply, onto: IncrementalEntityCodec.emptyData(), reset: true)
                if !dirtyKeys.isEmpty {
                    rebuilt = IncrementalEntityCodec.overlayDirtyLocal(dirtyKeys: dirtyKeys, localEntities: localEntities, onto: rebuilt)
                }
                workingData = CloudSnapshotMerger.preserveLocalMedia(rebuilt, local: local.data)
            } else if !itemsToApply.isEmpty {
                let updated = IncrementalEntityCodec.applyItems(itemsToApply, onto: workingData, reset: false)
                workingData = CloudSnapshotMerger.preserveLocalMedia(updated, local: local.data)
            }
            for item in itemsToApply {
                let k = IncrementalEntityCodec.entityKey(item.kind, item.entity_id)
                state.versions[k] = item.version
                if item.deleted {
                    state.digests.removeValue(forKey: k)
                }
            }
        }

        if !CloudSnapshotMerger.equivalent(workingData, local.data) {
            guard CloudSnapshotMerger.equivalent(backup.capture().data, expectedLocal) else {
                changesDuringSync = true
                throw BackupError("Local data changed during sync; trying again.")
            }
            try commitRemoteWorkingData(workingData, mergeMap: local.mergeMap)
            expectedLocal = backup.capture().data
            workingData = expectedLocal
        }

        let postPullEntities = try IncrementalEntityCodec.extractAll(from: workingData)
        if !pulledItems.isEmpty || didReset {
            let dirtyKeys = (syncMode == .bidirectional) ? Set(state.outbox.keys) : Set<String>()
            for item in pulledItems {
                let k = IncrementalEntityCodec.entityKey(item.kind, item.entity_id)
                guard !dirtyKeys.contains(k) else { continue }
                if item.deleted {
                    state.digests.removeValue(forKey: k)
                } else if let committedDigest = postPullEntities[k]?.digest {
                    state.digests[k] = committedDigest
                } else {
                    state.digests.removeValue(forKey: k)
                }
            }
        }
        state.seq = max(state.seq, latestSeq)

        if syncMode == .bidirectional {
            if isFirstSync || migratedLegacy {
                updateOutbox(&state, localEntities: postPullEntities, nowMs: nowMs)
            }
            if !state.outbox.isEmpty {
                guard CloudSnapshotMerger.equivalent(backup.capture().data, expectedLocal) else {
                    try? saveIncrementalState(state)
                    changesDuringSync = true
                    throw BackupError("Local data changed during sync; trying again.")
                }
                var needsCommitFromConflicts = false
                try await pushOutbox(&state, client: client, syncMode: syncMode, startingSession: startingSession, workingData: &workingData, needsCommit: &needsCommitFromConflicts)
                if needsCommitFromConflicts && !CloudSnapshotMerger.equivalent(workingData, expectedLocal) {
                    guard CloudSnapshotMerger.equivalent(backup.capture().data, expectedLocal) else {
                        try? saveIncrementalState(state)
                        changesDuringSync = true
                        throw BackupError("Local data changed during sync; trying again.")
                    }
                    try commitRemoteWorkingData(workingData, mergeMap: local.mergeMap)
                    expectedLocal = backup.capture().data
                    let postConflictEntities = try IncrementalEntityCodec.extractAll(from: expectedLocal)
                    for (k, ent) in postConflictEntities where state.outbox[k] == nil && state.digests[k] != nil {
                        state.digests[k] = ent.digest
                    }
                }
            }
        }

        if state != initialState {
            try saveIncrementalState(state)
        }
    }

    private func commitRemoteWorkingData(_ workingData: TodoBackupData, mergeMap: [ImportMergeMapEntry]) throws {
        applyingRemote = true
        defer { applyingRemote = false }
        let target = FullTodoSnapshot(data: workingData, mergeMap: mergeMap)
        try backup.commit(ImportPlan(mode: .replace, result: target, counts: ImportCounts(), warnings: [], newMappings: []))
    }

    private func updateOutbox(
        _ state: inout IncrementalSyncState,
        localEntities: [String: IncrementalEntityCodec.ExtractedEntity],
        nowMs: Int64
    ) {
        for (key, entity) in localEntities {
            if state.digests[key] != entity.digest {
                if let existing = state.outbox[key], existing.op == "upsert", existing.digest == entity.digest {
                    continue
                }
                state.outbox[key] = PendingSyncChange(
                    kind: entity.kind,
                    entityId: entity.entityId,
                    op: "upsert",
                    baseVersion: state.versions[key],
                    clientUpdatedAt: nowMs,
                    payload: entity.payload,
                    digest: entity.digest
                )
            } else {
                state.outbox.removeValue(forKey: key)
            }
        }

        for key in Array(state.digests.keys) where localEntities[key] == nil {
            if let existing = state.outbox[key], existing.op == "delete" {
                continue
            }
            let parts = key.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            state.outbox[key] = PendingSyncChange(
                kind: String(parts[0]),
                entityId: String(parts[1]),
                op: "delete",
                baseVersion: state.versions[key],
                clientUpdatedAt: nowMs,
                payload: nil,
                digest: nil
            )
        }
    }

    private func pushOutbox(
        _ state: inout IncrementalSyncState,
        client: PocketBaseClient,
        syncMode: CloudSyncMode,
        startingSession: PocketBaseSession,
        workingData: inout TodoBackupData,
        needsCommit: inout Bool
    ) async throws {
        let ordered = IncrementalEntityCodec.orderedForBatch(Array(state.outbox.values))
        var retryChanges: [PendingSyncChange] = []

        for chunk in ordered.chunked(into: 200) {
            let batchPayload = chunk.map {
                SyncBatchChange(
                    kind: $0.kind,
                    entity_id: $0.entityId,
                    op: $0.op,
                    base_version: $0.baseVersion,
                    client_updated_at: $0.clientUpdatedAt,
                    payload: $0.payload
                )
            }
            let previousSeq = state.seq
            let resp = try await client.syncBatch(sourceId: backup.sourceId, changes: batchPayload)
            guard isAvailable, self.client === client, enabled, mode == syncMode, session?.accountKey == startingSession.accountKey else { return }

            applyBatchApplied(resp.applied, previousSeq: previousSeq, latestSeq: resp.latest_seq, state: &state)
            resolveBatchConflicts(
                resp.conflicts,
                syncMode: syncMode,
                state: &state,
                workingData: &workingData,
                needsCommit: &needsCommit,
                retryChanges: &retryChanges
            )
            try? saveIncrementalState(state)
        }

        if !retryChanges.isEmpty {
            for chunk in IncrementalEntityCodec.orderedForBatch(retryChanges).chunked(into: 200) {
                let batchPayload = chunk.map {
                    SyncBatchChange(
                        kind: $0.kind,
                        entity_id: $0.entityId,
                        op: $0.op,
                        base_version: $0.baseVersion,
                        client_updated_at: $0.clientUpdatedAt,
                        payload: $0.payload
                    )
                }
                let previousSeq = state.seq
                let resp = try await client.syncBatch(sourceId: backup.sourceId, changes: batchPayload)
                guard isAvailable, self.client === client, enabled, mode == syncMode, session?.accountKey == startingSession.accountKey else { return }

                applyBatchApplied(resp.applied, previousSeq: previousSeq, latestSeq: resp.latest_seq, state: &state)
                for conflict in resp.conflicts {
                    let k = IncrementalEntityCodec.entityKey(conflict.kind, conflict.entity_id)
                    if let serverItem = conflict.server_item {
                        state.outbox[k]?.baseVersion = serverItem.version
                    }
                }
                try? saveIncrementalState(state)
            }
        }
    }

    private func applyBatchApplied(
        _ applied: [SyncAppliedItem],
        previousSeq: Int64,
        latestSeq: Int64,
        state: inout IncrementalSyncState
    ) {
        for item in applied {
            let k = IncrementalEntityCodec.entityKey(item.kind, item.entity_id)
            state.versions[k] = item.version
            if item.deleted {
                state.digests.removeValue(forKey: k)
            } else if let pending = state.outbox[k], let d = pending.digest {
                state.digests[k] = d
            }
            state.outbox.removeValue(forKey: k)
        }
        if latestSeq > previousSeq && !applied.isEmpty {
            let seqs = Set(applied.map(\.server_seq))
            let expectedCount = Int(latestSeq - previousSeq)
            if seqs.count == expectedCount && seqs.min() == previousSeq + 1 && seqs.max() == latestSeq {
                state.seq = latestSeq
            }
        }
    }

    private func resolveBatchConflicts(
        _ conflicts: [SyncConflictItem],
        syncMode: CloudSyncMode,
        state: inout IncrementalSyncState,
        workingData: inout TodoBackupData,
        needsCommit: inout Bool,
        retryChanges: inout [PendingSyncChange]
    ) {
        for conflict in conflicts {
            let key = IncrementalEntityCodec.entityKey(conflict.kind, conflict.entity_id)
            guard var pending = state.outbox[key] else { continue }

            guard let serverItem = conflict.server_item else {
                if pending.op == "delete" && conflict.reason == "not_found" {
                    state.versions.removeValue(forKey: key)
                    state.digests.removeValue(forKey: key)
                    state.outbox.removeValue(forKey: key)
                }
                continue
            }

            if syncMode == .uploadOnly {
                if pending.op == "delete" && serverItem.deleted {
                    state.versions[key] = serverItem.version
                    state.digests.removeValue(forKey: key)
                    state.outbox.removeValue(forKey: key)
                } else {
                    pending.baseVersion = serverItem.version
                    state.outbox[key] = pending
                    retryChanges.append(pending)
                }
                continue
            }

            // Bidirectional conflict resolution per entity
            if pending.op == "delete" && serverItem.deleted {
                state.versions[key] = serverItem.version
                state.digests.removeValue(forKey: key)
                state.outbox.removeValue(forKey: key)
            } else if pending.op == "delete", !serverItem.deleted, let remotePayload = serverItem.payload {
                let remoteTs = serverItem.client_updated_at ?? 0
                if pending.clientUpdatedAt > remoteTs {
                    pending.baseVersion = serverItem.version
                    state.outbox[key] = pending
                    retryChanges.append(pending)
                } else {
                    let applied = IncrementalEntityCodec.applyItems([serverItem], onto: workingData, reset: false)
                    workingData = CloudSnapshotMerger.preserveLocalMedia(applied, local: workingData)
                    needsCommit = true
                    state.versions[key] = serverItem.version
                    state.digests[key] = remotePayload.digest
                    state.outbox.removeValue(forKey: key)
                }
            } else if pending.op == "upsert", serverItem.deleted {
                let remoteTs = serverItem.deleted_at ?? serverItem.client_updated_at ?? 0
                if pending.clientUpdatedAt >= remoteTs {
                    pending.baseVersion = serverItem.version
                    state.outbox[key] = pending
                    retryChanges.append(pending)
                } else {
                    let applied = IncrementalEntityCodec.applyItems([serverItem], onto: workingData, reset: false)
                    workingData = CloudSnapshotMerger.preserveLocalMedia(applied, local: workingData)
                    needsCommit = true
                    state.versions[key] = serverItem.version
                    state.digests.removeValue(forKey: key)
                    state.outbox.removeValue(forKey: key)
                }
            } else if pending.op == "upsert", !serverItem.deleted,
                      let localPayload = pending.payload,
                      let remotePayload = serverItem.payload {
                let remoteTs = serverItem.client_updated_at ?? 0
                let (merged, matchesRemote) = IncrementalEntityCodec.mergeEntityConflict(
                    kind: conflict.kind,
                    entityId: conflict.entity_id,
                    localPayload: localPayload,
                    remotePayload: remotePayload,
                    localUpdatedAt: pending.clientUpdatedAt,
                    remoteUpdatedAt: remoteTs
                )
                if matchesRemote {
                    let applied = IncrementalEntityCodec.applyItems([serverItem], onto: workingData, reset: false)
                    workingData = CloudSnapshotMerger.preserveLocalMedia(applied, local: workingData)
                    needsCommit = true
                    state.versions[key] = serverItem.version
                    state.digests[key] = remotePayload.digest
                    state.outbox.removeValue(forKey: key)
                } else {
                    if merged.digest != localPayload.digest {
                        let mergedRecord = SyncItemRecord(
                            kind: conflict.kind,
                            entity_id: conflict.entity_id,
                            payload: merged,
                            deleted: false,
                            version: serverItem.version,
                            server_seq: serverItem.server_seq
                        )
                        let applied = IncrementalEntityCodec.applyItems([mergedRecord], onto: workingData, reset: false)
                        workingData = CloudSnapshotMerger.preserveLocalMedia(applied, local: workingData)
                        needsCommit = true
                    }
                    pending.baseVersion = serverItem.version
                    pending.payload = merged
                    pending.digest = merged.digest
                    state.outbox[key] = pending
                    retryChanges.append(pending)
                }
            } else {
                pending.baseVersion = serverItem.version
                state.outbox[key] = pending
                retryChanges.append(pending)
            }
        }
    }

    private func fetchLatestLegacySnapshot(client: PocketBaseClient) async throws -> (id: String, date: Date, envelope: TodoBackupEnvelope)? {
        let records = try await client.list("todo_snapshots")
        var latest: (id: String, date: Date, envelope: TodoBackupEnvelope)?
        for record in records {
            // The collection is shared with the web app (app = reminders-html) and may hold records
            // from newer clients. Like Android, skip anything that is not a readable todo-backup
            // snapshot instead of halting sync for every device on the account.
            guard let raw = record.snapshot, let data = raw.data(using: .utf8),
                  let decoded = try? TodoBackupCodec.decode(data), decoded.envelope.mediaIncluded == false,
                  let date = BackupJSONCodec.parseISO(decoded.envelope.exportedAt) else { continue }
            if latest == nil || date > latest!.date { latest = (record.id, date, decoded.envelope) }
        }
        return latest
    }

    private func syncLegacySnapshot(startingSession: PocketBaseSession, client: PocketBaseClient, syncMode: CloudSyncMode) async throws {
        let local = backup.capture()
        var expectedLocal = local.data
        let latest = try await fetchLatestLegacySnapshot(client: client)
        guard isAvailable, self.client === client, enabled, mode == syncMode, session?.accountKey == startingSession.accountKey else { return }
        var target = local
        var shouldUpload = false
        var activeSession = startingSession
        if PocketBaseClient.expiresSoon(activeSession.token) || activeSession.userId.isEmpty {
            activeSession = try await client.refresh()
            guard isAvailable, self.client === client, enabled, mode == syncMode, session?.accountKey == startingSession.accountKey else { return }
            session = activeSession; await client.update(activeSession); _ = KeychainSessionStore.save(activeSession)
        }
        if syncMode == .uploadOnly {
            if let latest {
                let remote = preserveMissingSections(latest.envelope, local: local.data)
                target.data.deletedEvents = remote.deletedEvents
                target.data.deletedCountdowns = remote.deletedCountdowns
                target.data.preferences = remote.preferences
            }
            shouldUpload = true
        } else if let latest {
            let baseline = try? readBaseline()
            if syncMode == .bidirectional {
                let compatibleRemote = preserveMissingSections(latest.envelope, local: local.data)
                let compatibleBase = baseline.map { base in
                    var envelope = latest.envelope
                    envelope.data = base
                    return preserveMissingSections(envelope, local: local.data)
                }
                target.data = try CloudSnapshotMerger.merge(base: compatibleBase, local: local.data,
                    remote: compatibleRemote, remoteIsNewer: latest.date >= (lastSyncedAt ?? .distantPast))
                target.mergeMap = local.mergeMap
                shouldUpload = !CloudSnapshotMerger.equivalent(TodoBackupCodec.withoutMedia(target.data), latest.envelope.data)
            } else {
                target.data = preserveMissingSections(latest.envelope, local: local.data)
                target.data = CloudSnapshotMerger.preserveLocalMedia(target.data, local: local.data)
                target.mergeMap = local.mergeMap
            }
            if !CloudSnapshotMerger.equivalent(target.data, local.data) {
                guard CloudSnapshotMerger.equivalent(backup.capture().data, local.data) else {
                    changesDuringSync = true
                    throw BackupError("Local data changed during sync; trying again.")
                }
                applyingRemote = true
                defer { applyingRemote = false }
                try backup.commit(ImportPlan(mode: .replace, result: target, counts: ImportCounts(), warnings: [], newMappings: []))
                expectedLocal = backup.capture().data
            }
        } else if syncMode != .downloadOnly { shouldUpload = true }

        if shouldUpload {
            guard CloudSnapshotMerger.equivalent(backup.capture().data, expectedLocal) else {
                changesDuringSync = true
                throw BackupError("Local data changed during sync; trying again.")
            }
            let snapshot = try TodoBackupCodec.encode(target.data, sourceId: backup.sourceId, includeMedia: false)
            let body: BackupJSON = .object(["user": .string(activeSession.userId), "sourceId": .string(backup.sourceId),
                                            "snapshot": .string(String(decoding: snapshot, as: UTF8.self))])
            let record: PocketBaseRecord
            if let id = remoteRecordId {
                do { record = try await client.update("todo_snapshots", id: id, body) }
                catch PocketBaseError.http(404, _) { record = try await client.create("todo_snapshots", body) }
            } else { record = try await client.create("todo_snapshots", body) }
            guard isAvailable, self.client === client, enabled, mode == syncMode, session?.accountKey == startingSession.accountKey else { return }
            remoteRecordId = record.id
            defaults.set(record.id, forKey: "cloud.sync.remoteRecordId")
        }
        if syncMode == .uploadOnly, latest != nil { try backup.preserveOpaqueSections(target.data) }
        try writeBaseline(target)
    }

    /// Scene became active (launch or return from background): catch up with the cloud and upload
    /// edits that were left pending when the app was suspended or killed.
    func appBecameActive() {
        Task {
            let wasAvailable = isAvailable
            await CloudServiceRegion.shared.refresh(showChecking: false)
            // Transitioning into .available fires regionDidChange, which already starts polling and syncNow().
            guard wasAvailable, isAvailable, enabled, session != nil else { return }
            startPolling()
            if !syncing { await syncNow() }
        }
    }

    /// Scene moved to the background: flush a pending debounced upload now, inside a background task,
    /// instead of waiting for a timer that iOS will suspend.
    func appEnteredBackground() {
        guard isAvailable, enabled, session != nil, mode != .downloadOnly, !syncing,
              debounce != nil || defaults.bool(forKey: pendingUploadKey) else { return }
        debounce?.cancel(); debounce = nil
        endBackgroundTask()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "CloudSync") { [weak self] in
            // iOS calls this on the main thread and terminates the app unless the task is ended before
            // the handler returns, so end it synchronously instead of hopping through a Task.
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
        Task {
            await syncNow()
            endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private var baselineURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("cloud_sync_baseline.json")
    }

    private var incrementalStateURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("cloud_sync_incremental.json")
    }

    private func loadIncrementalState(for accountKey: String) -> IncrementalSyncState {
        if var existing = try? readIncrementalState() {
            if let savedKey = existing.accountKey, savedKey != accountKey {
                return IncrementalSyncState(accountKey: accountKey)
            }
            existing.accountKey = accountKey
            return existing
        }
        return IncrementalSyncState(accountKey: accountKey)
    }

    private func readIncrementalState() throws -> IncrementalSyncState? {
        guard let data = try? Data(contentsOf: incrementalStateURL) else { return nil }
        return try JSONDecoder().decode(IncrementalSyncState.self, from: data)
    }

    private func saveIncrementalState(_ state: IncrementalSyncState) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: incrementalStateURL, options: .atomic)
    }

    private func readBaseline() throws -> TodoBackupData? {
        guard let data = try? Data(contentsOf: baselineURL) else { return nil }
        return try TodoBackupCodec.decode(data).envelope.data
    }

    private func writeBaseline(_ snapshot: FullTodoSnapshot) throws {
        let data = try TodoBackupCodec.encode(snapshot.data, sourceId: "baseline", includeMedia: false)
        try data.write(to: baselineURL, options: .atomic)
    }

    private func startPolling() {
        guard isAvailable else { return }
        poll?.cancel()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled, let self, self.enabled, self.mode != .uploadOnly else { continue }
                await self.syncNow()
            }
        }
    }

    private func preserveMissingSections(_ envelope: TodoBackupEnvelope, local: TodoBackupData) -> TodoBackupData {
        CloudSnapshotMerger.preserveMissingSections(envelope, local: local)
    }
}
