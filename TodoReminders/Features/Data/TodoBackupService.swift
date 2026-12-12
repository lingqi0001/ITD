import Foundation
import CryptoKit

/// Everything the iOS app can persist today. Android-only opaque sections are retained verbatim
/// so importing and re-exporting does not silently destroy data the iOS UI does not understand.
struct FullTodoSnapshot: Codable, Equatable {
    var data: TodoBackupData
    var mergeMap: [ImportMergeMapEntry]
}

/// Preserves unrecognized preference groups/keys for Android round-trips while exporting & restoring
/// iOS-supported preference groups (`todo_skin`, `todo_timer`, `quadrant_view`, `countdown_sources`,
/// `countdown_imported_rows`, `todo_user_lists`, `ios_preferences`).
enum PreferencesBackup {
    private enum Mapping {
        case string(group: String, remoteKey: String, localKey: String)
        case bool(group: String, remoteKey: String, localKey: String)
        case stringSet(group: String, remoteKey: String, localKey: String)
    }

    private static let mappings: [Mapping] = [
        .string(group: "todo_skin", remoteKey: "skin", localKey: "todo_skin.skin"),
        .string(group: "todo_skin", remoteKey: "last_glass", localKey: "todo_skin.last_glass"),
        .bool(group: "todo_skin", remoteKey: "welcome_complete", localKey: "todo_skin.welcome_complete"),

        .string(group: "todo_timer", remoteKey: "dial_style", localKey: "timer.style"),
        .string(group: "todo_timer", remoteKey: "palette_id", localKey: "timer.palette"),
        .string(group: "todo_timer", remoteKey: "custom_palette", localKey: "timer.customPalette"),
        .string(group: "todo_timer", remoteKey: "mode", localKey: "timer.mode"),

        .string(group: "quadrant_view", remoteKey: "sort", localKey: "quadrant_view.sort"),
        .bool(group: "quadrant_view", remoteKey: "reverse", localKey: "quadrant_view.reverse"),
        .bool(group: "quadrant_view", remoteKey: "completed", localKey: "quadrant_view.completed"),
        .stringSet(group: "quadrant_view", remoteKey: "excluded_lists", localKey: "quadrant_view.excludedLists"),
        .stringSet(group: "quadrant_view", remoteKey: "excluded_calendars", localKey: "quadrant_view.excludedCalendars"),

        .stringSet(group: "countdown_sources", remoteKey: "source_lists_off", localKey: "countdown.sourceListsOff"),
        .stringSet(group: "countdown_sources", remoteKey: "source_calendars_off", localKey: "countdown.sourceCalendarsOff"),
        .stringSet(group: "countdown_sources", remoteKey: "source_calendars_on", localKey: "countdown.sourceCalendarsOn"),

        .stringSet(group: "countdown_imported_rows", remoteKey: "hidden", localKey: "countdown.hidden"),
        .stringSet(group: "countdown_imported_rows", remoteKey: "pinned", localKey: "countdown.pinnedImported"),
        .bool(group: "countdown_imported_rows", remoteKey: "showHidden", localKey: "countdown.showHidden"),

        .bool(group: "todo_user_lists", remoteKey: "sidebar_expanded", localKey: "app.sidebarExpanded"),
        .bool(group: "todo_user_lists", remoteKey: "sidebar_home_mode", localKey: "home.sidebarMode"),
        .string(group: "todo_user_lists", remoteKey: "sidebar_home_route", localKey: "home.sidebarRoute"),

        .bool(group: "ios_preferences", remoteKey: "nav_reminders", localKey: "navigation.reminders"),
        .bool(group: "ios_preferences", remoteKey: "nav_calendar", localKey: "navigation.calendar"),
        .bool(group: "ios_preferences", remoteKey: "nav_countdown", localKey: "navigation.countdown"),
        .bool(group: "ios_preferences", remoteKey: "nav_quadrant", localKey: "navigation.quadrant"),
        .bool(group: "ios_preferences", remoteKey: "nav_timer", localKey: "navigation.timer"),
        .bool(group: "ios_preferences", remoteKey: "nav_courses", localKey: "navigation.courses"),
        .string(group: "ios_preferences", remoteKey: "nav_order", localKey: "navigation.order"),
        .string(group: "ios_preferences", remoteKey: "startup_tab", localKey: "startup.tab"),
        .string(group: "ios_preferences", remoteKey: "startup_calendarMode", localKey: "startup.calendarMode"),
        .string(group: "ios_preferences", remoteKey: "startup_timerMode", localKey: "startup.timerMode"),
    ]

    static func read(defaults: UserDefaults = .standard, preserving opaque: [BackupPreferenceGroup] = []) -> [BackupPreferenceGroup] {
        var entriesByGroup: [String: [String: BackupPreferenceEntry]] = [:]
        for group in opaque {
            var map: [String: BackupPreferenceEntry] = [:]
            for entry in group.entries { map[entry.key] = entry }
            entriesByGroup[group.name] = map
        }
        for m in mappings {
            switch m {
            case .string(let group, let remoteKey, let localKey):
                if let v = defaults.string(forKey: localKey) {
                    entriesByGroup[group, default: [:]][remoteKey] = BackupPreferenceEntry(key: remoteKey, type: "string", value: v)
                }
            case .bool(let group, let remoteKey, let localKey):
                if defaults.object(forKey: localKey) != nil {
                    entriesByGroup[group, default: [:]][remoteKey] = BackupPreferenceEntry(key: remoteKey, type: "bool", value: defaults.bool(forKey: localKey) ? "true" : "false")
                }
            case .stringSet(let group, let remoteKey, let localKey):
                if let arr = defaults.stringArray(forKey: localKey),
                   let data = try? JSONEncoder().encode(arr.sorted()),
                   let json = String(data: data, encoding: .utf8) {
                    entriesByGroup[group, default: [:]][remoteKey] = BackupPreferenceEntry(key: remoteKey, type: "set", value: json)
                }
            }
        }
        return entriesByGroup.keys.sorted().map { name in
            let entries = (entriesByGroup[name]?.values.sorted { $0.key < $1.key }) ?? []
            return BackupPreferenceGroup(name: name, entries: entries)
        }
    }

    static func write(_ groups: [BackupPreferenceGroup], defaults: UserDefaults = .standard) {
        // Tolerates a group listed twice (e.g. from an older merge): later entries win.
        let byGroup = Dictionary(groups.map { ($0.name, Dictionary($0.entries.map { ($0.key, $0) }, uniquingKeysWith: { _, b in b })) },
                                 uniquingKeysWith: { a, b in a.merging(b) { _, new in new } })
        for m in mappings {
            switch m {
            case .string(let group, let remoteKey, let localKey):
                if let entry = byGroup[group]?[remoteKey], entry.type == "string" {
                    defaults.set(entry.value, forKey: localKey)
                }
            case .bool(let group, let remoteKey, let localKey):
                if let entry = byGroup[group]?[remoteKey], entry.type == "bool" {
                    defaults.set(entry.value == "true", forKey: localKey)
                }
            case .stringSet(let group, let remoteKey, let localKey):
                if let entry = byGroup[group]?[remoteKey], entry.type == "set",
                   let data = entry.value.data(using: .utf8),
                   let arr = try? JSONDecoder().decode([String].self, from: data) {
                    defaults.set(arr, forKey: localKey)
                }
            }
        }
    }

    static func mergeKeepCurrent(current: [BackupPreferenceGroup], imported: [BackupPreferenceGroup]) -> [BackupPreferenceGroup] {
        var byName = Dictionary(current.map { ($0.name, $0) }, uniquingKeysWith: { a, b in
            let have = Set(b.entries.map(\.key))
            return BackupPreferenceGroup(name: a.name, entries: (b.entries + a.entries.filter { !have.contains($0.key) }).sorted { $0.key < $1.key })
        })
        for group in imported {
            if let existing = byName[group.name] {
                let have = Set(existing.entries.map(\.key))
                let combined = (existing.entries + group.entries.filter { !have.contains($0.key) }).sorted { $0.key < $1.key }
                byName[group.name] = BackupPreferenceGroup(name: group.name, entries: combined)
            } else {
                byName[group.name] = group
            }
        }
        return byName.values.sorted { $0.name < $1.name }
    }
}

private struct OpaqueBackupSections: Codable {
    var preferences: [BackupPreferenceGroup]
}

enum ImportMode: String, CaseIterable, Identifiable {
    case replace, merge
    var id: String { rawValue }
    var title: String { self == .replace ? String(localized: "Replace") : String(localized: "Merge") }
}

struct ImportCounts: Equatable {
    var newLists = 0
    var newReminders = 0
    var newTemplates = 0
    var newDeleted = 0
    var newCountdowns = 0
    var duplicatesSkipped = 0
    var conflictCopies = 0
    var settingConflicts = 0
    var expiredDeleted = 0
}

struct ImportPlan: Equatable {
    var mode: ImportMode
    var result: FullTodoSnapshot
    var counts: ImportCounts
    var warnings: [String]
    var newMappings: [ImportMergeMapEntry]
}

@MainActor
final class TodoBackupService: ObservableObject {
    let reminders: ReminderStore
    let calendar: CalendarStore
    let countdown: CountdownStore
    let timer: TimerStore
    let courseStore: CourseStore

    init(reminders: ReminderStore, calendar: CalendarStore, countdown: CountdownStore, timer: TimerStore, courses: CourseStore) {
        self.reminders = reminders; self.calendar = calendar; self.countdown = countdown; self.timer = timer
        self.courseStore = courses
    }

    func capture(sourceId: String? = nil) -> FullTodoSnapshot {
        let id = sourceId ?? UserDefaults.standard.string(forKey: "todo.backup.sourceId") ?? UUID().uuidString
        UserDefaults.standard.set(id, forKey: "todo.backup.sourceId")
        var opaquePrefs: [BackupPreferenceGroup] = []
        if let raw = UserDefaults.standard.data(forKey: "backup.opaqueSections"),
           let saved = try? JSONDecoder().decode(OpaqueBackupSections.self, from: raw) {
            opaquePrefs = saved.preferences.filter { $0.name != TodoBackupCodec.webLinksPrefGroupName }
        }
        let data = TodoBackupData(reminders: reminders.snapshot(includingExternal: false), calendars: calendar.backupCalendars,
            events: calendar.backupEvents, countdowns: countdown.items, timeLogs: timer.logs.entries,
            intervals: timer.sequences, timerShortcuts: timer.presets,
            deletedEvents: calendar.deletedEvents, courses: courseStore.backupValue,
            deletedCountdowns: countdown.deletedCountdowns,
            preferences: PreferencesBackup.read(preserving: opaquePrefs))
        return FullTodoSnapshot(data: data, mergeMap: reminders.mergeMap)
    }

    func preserveOpaqueSections(_ data: TodoBackupData) throws {
        let sections = OpaqueBackupSections(preferences: data.preferences)
        UserDefaults.standard.set(try JSONEncoder().encode(sections), forKey: "backup.opaqueSections")
    }

    func export(includeMedia: Bool = true) throws -> Data {
        try TodoBackupCodec.encode(capture().data, sourceId: sourceId, includeMedia: includeMedia)
    }

    var sourceId: String {
        UserDefaults.standard.string(forKey: "todo.backup.sourceId") ?? UUID().uuidString
    }

    func plan(_ envelope: TodoBackupEnvelope, mode: ImportMode, local: FullTodoSnapshot? = nil) -> ImportPlan {
        let current = local ?? capture()
        let planner = ImportPlanner(sourceId: envelope.sourceId, local: current)
        return mode == .replace ? planner.replace(envelope.data) : planner.merge(envelope.data)
    }

    /// Applies an immutable preview and rolls back every store if any synchronous write fails.
    func commit(_ plan: ImportPlan, expectedRevision: UInt64? = nil) throws {
        if let expectedRevision, reminders.revision != expectedRevision { throw BackupError("Local data changed while the import was being prepared") }
        let before = capture()
        let revision = reminders.revision
        do {
            try apply(plan.result)
        } catch {
            rollback(before, revision: revision)
            throw error
        }
    }

    func apply(_ snapshot: FullTodoSnapshot) throws {
        // ReminderStore is the transactional anchor: a failed atomic write prevents other stores changing.
        try reminders.applyThrowing(snapshot.data.reminderSnapshot.mergingMappings(snapshot.mergeMap))
        reminders.rescheduleAll()

        let oldCountdowns = countdown.exportData()
        guard countdown.importData(try BackupJSONCodec.encodeData(CountdownPayload(items: snapshot.data.countdowns.map(\.item)), dates: true)) else {
            if let oldCountdowns { _ = countdown.importData(oldCountdowns) }
            throw BackupError("Could not restore countdowns")
        }
        countdown.restoreDeletedCountdowns(snapshot.data.deletedCountdowns)
        try restoreCalendar(snapshot.data.calendars, events: snapshot.data.events, deletedEvents: snapshot.data.deletedEvents)
        try restoreTimer(snapshot.data)
        restoreCourses(snapshot.data.courses)
        PreferencesBackup.write(snapshot.data.preferences)
        try preserveOpaqueSections(snapshot.data)
    }

    /// Android backups without a "courses" section keep the local timetable.
    private func restoreCourses(_ json: BackupJSON) {
        if case .object(let o) = json, o.isEmpty { return }
        courseStore.restore(from: json)
    }

    private func restoreCalendar(_ calendars: [EventCalendar], events: [CalendarEvent], deletedEvents: [DeletedCalendarEvent]) throws {
        calendar.restoreSnapshot(calendars: calendars, events: events, deletedEvents: deletedEvents)
    }

    private func restoreTimer(_ data: TodoBackupData) throws {
        timer.restoreLibrary(presets: data.timerShortcuts, sequences: data.intervals)
        timer.logs.replaceEntries(data.timeLogs)
    }

    func rollback(_ snapshot: FullTodoSnapshot, revision: UInt64) {
        reminders.rollback(snapshot.data.reminderSnapshot.mergingMappings(snapshot.mergeMap), revision: revision)
        if let data = try? BackupJSONCodec.encodeData(CountdownPayload(items: snapshot.data.countdowns.map(\.item)), dates: true) { _ = countdown.importData(data) }
        countdown.restoreDeletedCountdowns(snapshot.data.deletedCountdowns)
        try? restoreCalendar(snapshot.data.calendars, events: snapshot.data.events, deletedEvents: snapshot.data.deletedEvents)
        try? restoreTimer(snapshot.data)
        restoreCourses(snapshot.data.courses)
        PreferencesBackup.write(snapshot.data.preferences)
        try? preserveOpaqueSections(snapshot.data)
    }
}

private extension TodoDataSnapshot {
    func mergingMappings(_ mappings: [ImportMergeMapEntry]) -> TodoDataSnapshot {
        var value = self
        value.mergeMap = mappings
        return value
    }
}

extension BackupJSONCodec {
    static func encodeData<T: Encodable>(_ value: T, dates: Bool) throws -> Data {
        let encoder = JSONEncoder()
        if dates { encoder.dateEncodingStrategy = milliseconds }
        return try encoder.encode(value)
    }
}

/// Conservative Android-style merge: identical entities are skipped, changed imports become copies,
/// and persistent mappings prevent repeated imports from creating duplicate copies.
struct ImportPlanner {
    let sourceId: String
    let local: FullTodoSnapshot

    func replace(_ imported: TodoBackupData) -> ImportPlan {
        var data = imported
        let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        let expired = data.recentlyDeleted.filter { $0.deletedAt <= cutoff }.count
        data.recentlyDeleted.removeAll { $0.deletedAt <= cutoff }
        let result = FullTodoSnapshot(data: data, mergeMap: [])
        return ImportPlan(mode: .replace, result: result,
            counts: ImportCounts(newLists: data.lists.count, newReminders: data.lists.reduce(0) { $0 + $1.list.reminders.count },
                newTemplates: data.templates.count, newDeleted: data.recentlyDeleted.count,
                newCountdowns: data.countdowns.count, expiredDeleted: expired),
            warnings: expired > 0 ? ["Expired Recently Deleted items were omitted."] : [], newMappings: [])
    }

    func merge(_ imported: TodoBackupData) -> ImportPlan {
        var result = local
        var counts = ImportCounts()
        var mappings: [ImportMergeMapEntry] = []
        var warnings: [String] = []

        var templateMap: [String: String] = [:]
        for template in imported.templates {
            let digest = backupDigest(template)
            if let same = result.data.templates.first(where: { $0.id == template.id && backupDigest($0) == digest }) {
                counts.duplicatesSkipped += 1; templateMap[template.id] = same.id; continue
            }
            if let existing = result.data.templates.first(where: { $0.id == template.id }) {
                var copy = template; copy.id = newCopyId("template", template.id, digest)
                result.data.templates.append(copy); templateMap[template.id] = copy.id
                counts.conflictCopies += 1; warnings.append("Conflicting templates were copied.")
            } else {
                result.data.templates.append(template); templateMap[template.id] = template.id; counts.newTemplates += 1
            }
            mappings.append(map("template", source: template.id, digest: digest, local: templateMap[template.id]!, localValue: result.data.templates.last!))
        }

        var listMap: [String: String] = [:]
        for wrapper in imported.lists {
            let list = wrapper.list
            let digest = backupDigest(wrapper)
            if let same = result.data.lists.first(where: { $0.list.id == list.id && backupDigest($0) == digest }) {
                counts.duplicatesSkipped += 1; listMap[list.id] = same.list.id; continue
            }
            var candidate = remapList(list, templates: templateMap)
            if let existing = result.data.lists.first(where: { $0.list.id == list.id }) {
                candidate.id = newCopyId("list", list.id, digest)
                counts.conflictCopies += 1; warnings.append("Conflicting lists were copied.")
            } else { counts.newLists += 1 }
            counts.newReminders += candidate.reminders.count
            let added = AndroidBackupList(candidate)
            result.data.lists.append(added); listMap[list.id] = candidate.id
            mappings.append(map("list", source: list.id, digest: digest, local: candidate.id, localValue: added))
        }
        remapListReferences(&result.data.lists, listMap: listMap)

        for deleted in imported.recentlyDeleted where deleted.deletedAt > Date().addingTimeInterval(-30 * 24 * 60 * 60) {
            if result.data.recentlyDeleted.contains(where: { $0.id == deleted.id && $0 == deleted }) { counts.duplicatesSkipped += 1; continue }
            if result.data.recentlyDeleted.contains(where: { $0.id == deleted.id }) {
                var copy = deleted; copy.reminder.id = newCopyId("deleted", deleted.id, backupDigest(deleted))
                copy.originalListId = copy.originalListId.flatMap { listMap[$0] }
                result.data.recentlyDeleted.append(copy); counts.conflictCopies += 1
            } else {
                var copy = deleted; copy.originalListId = copy.originalListId.flatMap { listMap[$0] } ?? copy.originalListId
                result.data.recentlyDeleted.append(copy); counts.newDeleted += 1
            }
        }
        counts.expiredDeleted = imported.recentlyDeleted.filter { $0.deletedAt <= Date().addingTimeInterval(-30 * 24 * 60 * 60) }.count

        mergeCountdowns(&result.data.countdowns, imported.countdowns, counts: &counts)
        mergeDeletedEvents(&result.data.deletedEvents, imported.deletedEvents)
        mergeDeletedCountdowns(&result.data.deletedCountdowns, imported.deletedCountdowns)
        result.data.preferences = PreferencesBackup.mergeKeepCurrent(current: result.data.preferences, imported: imported.preferences)
        result.data.tagCatalog = Array(Set(result.data.tagCatalog + imported.tagCatalog)).sorted()
        if result.data.pinnedListIds != imported.pinnedListIds { counts.settingConflicts += 1 }
        result.data.pinnedListIds = result.data.pinnedListIds.map { listMap[$0] ?? $0 } + imported.pinnedListIds.compactMap { listMap[$0] }.filter { !result.data.pinnedListIds.contains($0) }
        if result.data.smartListPreferences != imported.smartListPreferences { counts.settingConflicts += 1 }
        if result.data.todaySectionOrder != imported.todaySectionOrder { counts.settingConflicts += 1 }
        result.mergeMap = mergeMappings(result.mergeMap, mappings)
        return ImportPlan(mode: .merge, result: result, counts: counts,
                          warnings: Array(Set(warnings)) + (counts.expiredDeleted > 0 ? ["Expired Recently Deleted items were omitted."] : []),
                          newMappings: mappings)
    }

    private func mergeCountdowns(_ current: inout [BackupCountdown], _ imported: [BackupCountdown], counts: inout ImportCounts) {
        for value in imported {
            if current.contains(where: { $0 == value }) { counts.duplicatesSkipped += 1; continue }
            if current.contains(where: { $0.reminder.id == value.reminder.id }) {
                var copy = value; copy.reminder.id = newCopyId("countdown", value.reminder.id, backupDigest(value))
                current.append(copy); counts.conflictCopies += 1
            } else { current.append(value); counts.newCountdowns += 1 }
        }
    }

    private func mergeDeletedEvents(_ current: inout [DeletedCalendarEvent], _ imported: [DeletedCalendarEvent]) {
        var map = Dictionary(current.map { ($0.event.id, $0) }, uniquingKeysWith: { a, _ in a })
        for incoming in imported {
            if let existing = map[incoming.event.id] {
                let inVer = max(incoming.deletedAt, incoming.resolvedAt ?? .distantPast)
                let curVer = max(existing.deletedAt, existing.resolvedAt ?? .distantPast)
                if inVer > curVer || (inVer == curVer && incoming.permanentlyDeleted && !existing.permanentlyDeleted) {
                    map[incoming.event.id] = incoming
                }
            } else {
                map[incoming.event.id] = incoming
            }
        }
        current = map.values.sorted { $0.deletedAt > $1.deletedAt }
    }

    private func mergeDeletedCountdowns(_ current: inout [DeletedCountdown], _ imported: [DeletedCountdown]) {
        let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        for incoming in imported where incoming.deletedAt > cutoff {
            if !current.contains(where: { $0.id == incoming.id }) {
                current.append(incoming)
            }
        }
    }

    private func remapList(_ list: ReminderList, templates: [String: String]) -> ReminderList {
        var list = list
        list.parentGroupId = nil
        list.templateId = list.templateId.flatMap { templates[$0] }
        return list
    }

    private func remapListReferences(_ lists: inout [AndroidBackupList], listMap: [String: String]) {
        for i in lists.indices {
            lists[i].list.parentGroupId = lists[i].list.parentGroupId.flatMap { listMap[$0] }
            if let filters = lists[i].list.smartFilters {
                lists[i].list.smartFilters?.selectedListIds = (filters.selectedListIds ?? []).map { listMap[$0] ?? $0 }
            }
        }
    }

    private func mergeMappings(_ old: [ImportMergeMapEntry], _ added: [ImportMergeMapEntry]) -> [ImportMergeMapEntry] {
        var result = old
        for entry in added {
            if let i = result.firstIndex(where: { $0.sourceId == entry.sourceId && $0.kind == entry.kind && $0.sourceEntityId == entry.sourceEntityId && $0.digest == entry.digest }) {
                result[i] = entry
            } else { result.append(entry) }
        }
        return result.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    private func map(_ kind: String, source: String, digest: String, local: String, localValue: some Encodable) -> ImportMergeMapEntry {
        ImportMergeMapEntry(sourceId: sourceId, kind: kind, sourceEntityId: source, digest: digest,
                            localId: local, localDigest: backupDigest(localValue))
    }

    private func newCopyId(_ kind: String, _ id: String, _ digest: String) -> String {
        "copy:\(kind):\(BackupJSON.string("\(sourceId)|\(id)|\(digest)").digest.prefix(24))"
    }
}

private extension String {
    var digestValue: String { SHA256.hash(data: Data(utf8)).map { String(format: "%02x", $0) }.joined() }
}

private func backupDigest<T: Encodable>(_ value: T) -> String {
    (try? BackupJSONCodec.object(value))?.digest ?? ""
}
