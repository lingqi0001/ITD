import Foundation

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
        let baseJSON = try BackupJSONCodec.object(base ?? local)
        let localJSON = try BackupJSONCodec.object(local)
        let remoteJSON = try BackupJSONCodec.object(remote)
        let merged = try value(base: .object(baseJSON.object ?? [:]), local: localJSON, remote: remoteJSON,
                               path: "data", remoteIsNewer: remoteIsNewer)
        let mergedData = try BackupJSONCodec.decode(merged, as: TodoBackupData.self)
        return preserveLocalMedia(mergedData, local: local)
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
        let entityId: (BackupJSON) -> String? = { item in
            if let id = item["id"]?.string { return id }
            if let reminder = item["reminder"], let id = reminder["id"]?.string { return id }
            return nil
        }
        let localIDs = local.compactMap(entityId)
        let remoteIDs = remote.compactMap(entityId)
        let allHaveIDs = !local.isEmpty && !remote.isEmpty && localIDs.count == local.count && remoteIDs.count == remote.count
        if allHaveIDs {
            let baseByID = Dictionary(base.compactMap { item in item.entityId.map { ($0, item) } }, uniquingKeysWith: { a, _ in a })
            let localByID = Dictionary(local.map { ($0.entityId!, $0) }, uniquingKeysWith: { a, _ in a })
            let remoteByID = Dictionary(remote.map { ($0.entityId!, $0) }, uniquingKeysWith: { a, _ in a })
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
        if local.allSatisfy({ $0.entityId == nil }) && remote.allSatisfy({ $0.entityId == nil }) {
            var out = local
            for item in remote where !out.contains(item) { out.append(item) }
            for item in base where !out.contains(item) { /* deletion retained unless re-added */ }
            return .array(out)
        }
        return .array(remoteIsNewer ? remote : local)
    }

    static func preserveLocalMedia(_ remote: TodoBackupData, local: TodoBackupData) -> TodoBackupData {
        var result = remote
        let localReminders = Dictionary(local.lists.flatMap { $0.list.reminders }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func attach(_ r: Reminder) -> Reminder {
            var r = r
            if r.imageUris.isEmpty, let mine = localReminders[r.id] { r.imageUris = mine.imageUris }
            r.subtasks = r.subtasks.map { s in var s = s; if var d = s.details { d = attach(d); s.details = d }; return s }
            return r
        }
        result.lists = result.lists.map { w in var w = w; w.list.reminders = w.list.reminders.map(attach); return w }
        let localEvents = Dictionary(local.events.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        result.events = result.events.map { e in var e = e; if e.imageUris.isEmpty { e.imageUris = localEvents[e.id]?.imageUris ?? [] }; return e }
        let localCountdowns = Dictionary(local.countdowns.map { ($0.reminder.id, $0) }, uniquingKeysWith: { a, _ in a })
        result.countdowns = result.countdowns.map { c in var c = c; if c.imagePath == nil { c.imagePath = localCountdowns[c.reminder.id]?.imagePath }; c.reminder = attach(c.reminder); return c }
        return result
    }
}

private extension BackupJSON {
    var entityId: String? {
        if let id = self["id"]?.string { return id }
        if let reminder = self["reminder"], let id = reminder["id"]?.string { return id }
        return nil
    }
}

@MainActor
final class CloudSyncService: ObservableObject {
    @Published private(set) var session: PocketBaseSession?
    @Published private(set) var mode: CloudSyncMode { didSet { UserDefaults.standard.set(mode.storageKey, forKey: "cloud.sync.mode") } }
    @Published private(set) var enabled = false { didSet { UserDefaults.standard.set(enabled, forKey: "cloud.sync.enabled") } }
    @Published private(set) var status: CloudSyncStatus = .idle
    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var remoteRecordId: String?
    @Published var errorMessage: String?

    private let backup: TodoBackupService
    private var client: PocketBaseClient?
    private var debounce: Task<Void, Never>?
    private var poll: Task<Void, Never>?
    private var syncing = false
    private let defaults = UserDefaults.standard

    init(backup: TodoBackupService) {
        self.backup = backup
        session = KeychainSessionStore.load()
        mode = CloudSyncMode(rawValue: defaults.string(forKey: "cloud.sync.mode") ?? "") ?? .bidirectional
        enabled = defaults.bool(forKey: "cloud.sync.enabled")
        remoteRecordId = defaults.string(forKey: "cloud.sync.remoteRecordId")
        lastSyncedAt = defaults.object(forKey: "cloud.sync.lastSyncedAt") as? Date
        if let session { client = PocketBaseClient(session) }
        if enabled, session != nil { startPolling() }
    }

    func signIn(server: String, email: String, password: String) async throws {
        let transport = PocketBaseClient(PocketBaseSession(userId: "", email: email, server: server, token: ""))
        let newSession = try await transport.signIn(server: server, email: email, password: password)
        guard KeychainSessionStore.save(newSession) else { throw BackupError("Could not save the session in Keychain") }
        session = newSession; client = transport; errorMessage = nil
    }

    func signOut() {
        debounce?.cancel(); poll?.cancel()
        KeychainSessionStore.clear()
        session = nil; client = nil; enabled = false; remoteRecordId = nil; lastSyncedAt = nil
        defaults.removeObject(forKey: "cloud.sync.remoteRecordId")
        defaults.removeObject(forKey: "cloud.sync.lastSyncedAt")
        try? FileManager.default.removeItem(at: baselineURL)
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        debounce?.cancel(); poll?.cancel()
        if value, session != nil { startPolling() }
    }

    func setMode(_ value: CloudSyncMode) {
        mode = value
        if value == .downloadOnly { debounce?.cancel() }
    }

    func localChanged() {
        guard enabled, session != nil, mode != .downloadOnly else { return }
        debounce?.cancel(); status = .pending
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    func syncNow() async {
        guard enabled, session != nil, !syncing, let client else { return }
        syncing = true; debounce?.cancel(); status = .syncing; errorMessage = nil
        let takenRevision = backup.reminders.revision
        defer { syncing = false }
        do {
            let local = backup.capture()
            let records = try await client.list("todo_snapshots")
            var latest: (id: String, date: Date, envelope: TodoBackupEnvelope)?
            for record in records {
                guard let raw = record.snapshot, let data = raw.data(using: .utf8) else { continue }
                guard let decoded = try? TodoBackupCodec.decode(data), decoded.envelope.mediaIncluded == false,
                      let date = BackupJSONCodec.parseISO(decoded.envelope.exportedAt) else { continue }
                if latest == nil || date > latest!.date { latest = (record.id, date, decoded.envelope) }
            }
            var target = local
            var shouldUpload = false
            var activeSession = session!
            if PocketBaseClient.expiresSoon(activeSession.token) || activeSession.userId.isEmpty {
                activeSession = try await client.refresh(); session = activeSession; await client.update(activeSession); _ = KeychainSessionStore.save(activeSession)
            }
            if mode == .uploadOnly {
                shouldUpload = true
            } else if let latest {
                let baseline = try? readBaseline()
                if mode == .bidirectional {
                    let compatibleRemote = preserveMissingSections(latest.envelope.data, local: local.data)
                    let compatibleBase = baseline.map { preserveMissingSections($0, local: local.data) }
                    target.data = try CloudSnapshotMerger.merge(base: compatibleBase, local: local.data,
                        remote: compatibleRemote, remoteIsNewer: latest.date >= (lastSyncedAt ?? .distantPast))
                    target.mergeMap = local.mergeMap
                    shouldUpload = !CloudSnapshotMerger.equivalent(target.data, latest.envelope.data)
                } else {
                    target.data = preserveMissingSections(latest.envelope.data, local: local.data)
                    target.data = CloudSnapshotMerger.preserveLocalMedia(target.data, local: local.data)
                    target.mergeMap = local.mergeMap
                }
                if !CloudSnapshotMerger.equivalent(target.data, local.data) {
                    guard backup.reminders.revision == takenRevision else { throw BackupError("Local data changed during sync") }
                    try backup.apply(target)
                }
            } else if mode != .downloadOnly { shouldUpload = true }

            if shouldUpload {
                let snapshot = try TodoBackupCodec.encode(target.data, sourceId: backup.sourceId, includeMedia: false)
                let body: BackupJSON = .object(["user": .string(activeSession.userId), "sourceId": .string(backup.sourceId),
                                                "snapshot": .string(String(decoding: snapshot, as: UTF8.self))])
                let record: PocketBaseRecord
                if let id = remoteRecordId {
                    do { record = try await client.update("todo_snapshots", id: id, body) }
                    catch PocketBaseError.http(404, _) { record = try await client.create("todo_snapshots", body) }
                } else { record = try await client.create("todo_snapshots", body) }
                remoteRecordId = record.id
                defaults.set(record.id, forKey: "cloud.sync.remoteRecordId")
            }
            try writeBaseline(target)
            lastSyncedAt = Date(); defaults.set(lastSyncedAt, forKey: "cloud.sync.lastSyncedAt")
            defaults.set(activeSession.accountKey, forKey: "cloud.sync.accountKey")
            status = .idle
        } catch {
            status = .error(error.localizedDescription); errorMessage = error.localizedDescription
        }
    }

    private var revisionTaken: UInt64 { 0 } // replaced immediately before network work in syncNow's local capture guard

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
        poll?.cancel()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled, let self, self.enabled, self.mode != .uploadOnly else { continue }
                await self.syncNow()
            }
        }
    }

    private func preserveMissingSections(_ data: TodoBackupData, local: TodoBackupData) -> TodoBackupData {
        // Version 1 encodes all fields. Legacy decoding supplies empty sections, matching Android's reader.
        data
    }
}
