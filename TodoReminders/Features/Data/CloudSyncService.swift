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
        let mergedData = try BackupJSONCodec.decode(merged, as: TodoBackupData.self)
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
        session = newSession; client = transport; errorMessage = nil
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
        try? FileManager.default.removeItem(at: baselineURL)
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
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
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
            let local = backup.capture()
            var expectedLocal = local.data
            let records = try await client.list("todo_snapshots")
            guard isAvailable, self.client === client, enabled, mode == syncMode, session?.accountKey == startingSession.accountKey else { return }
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
            lastSyncedAt = Date(); defaults.set(lastSyncedAt, forKey: "cloud.sync.lastSyncedAt")
            defaults.set(activeSession.accountKey, forKey: "cloud.sync.accountKey")
            if !changesDuringSync { defaults.set(false, forKey: pendingUploadKey) }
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
