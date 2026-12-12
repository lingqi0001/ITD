import CryptoKit
import Foundation

/// Image sync over local network sync — the same protocol extension as Android's LanMedia.kt and
/// Windows' LanMedia.cs. Runs only when both hellos carried "media": true, after the data sync
/// ({"t":"done"}), so older versions never see it. Covers the images of reminders (key: reminder
/// id), subtasks ("sub:"+id), calendar events ("ev:"+id) and countdown covers ("cd:"+id, at most
/// one), each identified by the SHA-256 of the file bytes:
///   both send {"t":"media-index","items":{key:[sha256]}}   (client first)
///   both send {"t":"media-want","hashes":[...]}            (client first)
///   client sends {"t":"media-blob","h","data"}* + {"t":"media-end"}; then the server does.
/// Each side merges per key against the last agreed index for that peer (an image added or
/// removed on one side wins), stores received files and keeps the agreed index as baseline.
@MainActor
enum LanMedia {
    private static let maxImageBytes = 11 * 1024 * 1024
    // Slot keys, identical on Android, iOS and Windows. Peers ignore keys they don't have.
    private static let subtaskPrefix = "sub:", eventPrefix = "ev:", countdownPrefix = "cd:"

    private static func isCountdown(_ key: String) -> Bool { key.hasPrefix(countdownPrefix) }

    /// Reminder/subtask/event images are attachment references; countdown covers are file paths.
    private static func read(_ ref: String, cover: Bool) -> Data? {
        if cover { return CountdownCoverStore.url(for: ref).flatMap { try? Data(contentsOf: $0) } }
        return ReminderAttachments.data(for: ref)
    }

    private static func save(_ data: Data, hash h: String, cover: Bool) -> String? {
        if !cover { return ReminderAttachments.saveRaw(data, name: "lan_\(h).jpg") }
        let url = CountdownCoverStore.directory.appendingPathComponent("lan_\(h).jpg")
        do { try data.write(to: url, options: .atomic); return url.path } catch { return nil }
    }

    static func run(_ connection: LanFramedConnection, isClient: Bool, peerId: String,
                    store: ReminderStore, calendar: CalendarStore, countdowns: CountdownStore,
                    willApply: () -> Void) async throws {
        // slot key -> image references
        var localRefs: [String: [String]] = [:]
        for list in store.lists where !list.isGroup && !list.isSmartList {
            for r in list.reminders {
                localRefs[r.id] = r.imageUris
                for s in r.subtasks { localRefs[subtaskPrefix + s.id] = s.details?.imageUris ?? [] }
            }
        }
        for e in calendar.events { localRefs[eventPrefix + e.id] = e.imageUris }
        for c in countdowns.items { localRefs[countdownPrefix + c.id] = c.imagePath.map { [$0] } ?? [] }

        // Hash every readable reference; attachments and covers live in different places.
        var attachmentByHash: [String: String] = [:]
        var coverByHash: [String: String] = [:]
        var hashOfRef: [String: String] = [:]
        for (key, refs) in localRefs {
            let cover = isCountdown(key)
            for ref in refs where hashOfRef[ref] == nil {
                guard let data = read(ref, cover: cover) else { continue }
                let h = sha256(data)
                hashOfRef[ref] = h
                if cover { if coverByHash[h] == nil { coverByHash[h] = ref } }
                else if attachmentByHash[h] == nil { attachmentByHash[h] = ref }
            }
        }
        func bytes(_ h: String) -> Data? {
            if let r = attachmentByHash[h], let d = read(r, cover: false) { return d }
            if let r = coverByHash[h], let d = read(r, cover: true) { return d }
            return nil
        }

        var localIdx: [String: [String]] = [:]
        for (id, refs) in localRefs {
            let hs = unique(refs.compactMap { hashOfRef[$0] })
            if !hs.isEmpty { localIdx[id] = hs }
        }

        let mine: [String: Any] = ["t": "media-index", "items": localIdx]
        let theirs: [String: Any]
        if isClient { try await connection.send(mine); theirs = try await connection.receive("media-index") }
        else { theirs = try await connection.receive("media-index"); try await connection.send(mine) }
        let remoteIdx = (theirs["items"] as? [String: [String]]) ?? [:]

        let base = readBaseline(peerId)
        var merged: [String: [String]] = [:]
        for id in localRefs.keys {
            let m = merge(local: localIdx[id] ?? [], remote: remoteIdx[id] ?? [], base: base?[id])
            merged[id] = isCountdown(id) ? Array(m.prefix(1)) : m
        }
        let want = unique(merged.values.flatMap { $0 }.filter { attachmentByHash[$0] == nil && coverByHash[$0] == nil })

        let myWant: [String: Any] = ["t": "media-want", "hashes": want]
        let theirWant: [String: Any]
        if isClient { try await connection.send(myWant); theirWant = try await connection.receive("media-want") }
        else { theirWant = try await connection.receive("media-want"); try await connection.send(myWant) }
        let asked = (theirWant["hashes"] as? [String]) ?? []

        var sent = Set<String>()
        func sendBlobs() async throws {
            for h in asked {
                guard let data = bytes(h), data.count <= maxImageBytes else { continue }
                try await connection.send(["t": "media-blob", "h": h, "data": data.base64EncodedString()])
                sent.insert(h)
            }
            try await connection.send(["t": "media-end"])
        }
        // A received image goes to the cover store if only countdowns use it, else to attachments.
        let wantedByAttachments = Set(merged.filter { !isCountdown($0.key) }.flatMap(\.value))
        func receiveBlobs() async throws {
            let wanted = Set(want)
            while true {
                let m = try await connection.receiveAny()
                switch m["t"] as? String {
                case "media-end": return
                case "media-blob":
                    guard let h = m["h"] as? String, wanted.contains(h),
                          let data = (m["data"] as? String).flatMap({ Data(base64Encoded: $0) }),
                          sha256(data) == h else { continue }
                    if wantedByAttachments.contains(h) {
                        if let ref = save(data, hash: h, cover: false) { attachmentByHash[h] = ref }
                    } else if let path = save(data, hash: h, cover: true) {
                        coverByHash[h] = path
                    }
                default: throw LanSyncError.unexpected
                }
            }
        }
        if isClient { try await sendBlobs(); try await receiveBlobs() }
        else { try await receiveBlobs(); try await sendBlobs() }

        /// A reference of the right kind for [h], copying between attachment and cover storage if needed.
        func reference(_ h: String, cover: Bool) -> String? {
            if cover {
                if let r = coverByHash[h] { return r }
                guard let d = bytes(h), let r = save(d, hash: h, cover: true) else { return nil }
                coverByHash[h] = r; return r
            }
            if let r = attachmentByHash[h] { return r }
            guard let d = bytes(h), let r = save(d, hash: h, cover: false) else { return nil }
            attachmentByHash[h] = r; return r
        }

        // Only images actually here go into the result. The baseline only keeps images the peer
        // also has now (it listed them, or we sent them): one it never got (too large, unreadable,
        // failed transfer) must not later look like "removed on the peer" and get deleted here.
        var result: [String: [String]] = [:]
        var nextRefs: [String: [String]] = [:]
        for (id, hs) in merged {
            let cover = isCountdown(id)
            var keptHashes: [String] = []
            var refs: [String] = []
            for h in hs {
                let existing = localRefs[id]?.first { hashOfRef[$0] == h }
                guard let r = existing ?? reference(h, cover: cover) else { continue }
                keptHashes.append(h); refs.append(r)
            }
            result[id] = keptHashes
            // Unreadable references (not hashed) stay as they were.
            var next = refs + (localRefs[id] ?? []).filter { hashOfRef[$0] == nil }
            if cover { next = Array(next.prefix(1)) }
            nextRefs[id] = next
        }
        let peerHas = Set(remoteIdx.values.flatMap { $0 }).union(sent)
        writeBaseline(peerId, result.mapValues { $0.filter(peerHas.contains) }.filter { !$0.value.isEmpty })

        let changes = nextRefs.filter { $0.value != (localRefs[$0.key] ?? []) }
        guard !changes.isEmpty else { return }
        willApply()
        for (id, next) in changes {
            if id.hasPrefix(eventPrefix) {
                let eventId = String(id.dropFirst(eventPrefix.count))
                guard var e = calendar.events.first(where: { $0.id == eventId }) else { continue }
                e.imageUris = next
                calendar.saveEvent(e)
            } else if isCountdown(id) {
                let itemId = String(id.dropFirst(countdownPrefix.count))
                guard var c = countdowns.items.first(where: { $0.id == itemId }) else { continue }
                c.imagePath = next.first
                countdowns.save(c)
            }
        }
        // Reminders and their subtasks: one update per top-level reminder.
        for list in store.lists where !list.isGroup && !list.isSmartList {
            for r in list.reminders where changes[r.id] != nil || r.subtasks.contains(where: { changes[subtaskPrefix + $0.id] != nil }) {
                guard var reminder = store.reminder(id: r.id)?.reminder else { continue }
                if let next = changes[r.id] { reminder.imageUris = next }
                reminder.subtasks = reminder.subtasks.map { s in
                    guard let next = changes[subtaskPrefix + s.id] else { return s }
                    var s = s
                    var details = s.details ?? {
                        var d = Reminder(title: s.title)
                        d.id = s.id
                        return d
                    }()
                    details.imageUris = next
                    s.details = details
                    return s
                }
                store.updateReminder(reminder, in: list.id)
            }
        }
    }

    private static func merge(local: [String], remote: [String], base: [String]?) -> [String] {
        let all = unique(local + remote)
        guard let base else { return all }
        return all.filter { h in
            let l = local.contains(h), r = remote.contains(h), b = base.contains(h)
            return (l && r) || (l && !b) || (r && !b)
        }
    }

    private static func unique(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func baselineURL(_ peerId: String) -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("lan_sync", isDirectory: true)
            .appendingPathComponent("media_" + String(sha256(Data(peerId.utf8)).prefix(32)) + ".json")
    }

    private static func readBaseline(_ peerId: String) -> [String: [String]]? {
        guard let data = try? Data(contentsOf: baselineURL(peerId)) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: [String]]
    }

    private static func writeBaseline(_ peerId: String, _ index: [String: [String]]) {
        let url = baselineURL(peerId)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: index) { try? data.write(to: url, options: .atomic) }
    }
}
