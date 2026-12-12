import CryptoKit
import Foundation

/// Image sync over local network sync — the same protocol extension as Android's LanMedia.kt and
/// Windows' LanMedia.cs. Runs only when both hellos carried "media": true, after the data sync
/// ({"t":"done"}), so older versions never see it. Covers top-level reminder images, keyed by
/// reminder id and identified by the SHA-256 of the file bytes:
///   both send {"t":"media-index","items":{reminderId:[sha256]}}   (client first)
///   both send {"t":"media-want","hashes":[...]}                     (client first)
///   client sends {"t":"media-blob","h","data"}* + {"t":"media-end"}; then the server does.
/// Each side merges per reminder against the last agreed index for that peer (an image added or
/// removed on one side wins), stores received files and keeps the merged index as baseline.
@MainActor
enum LanMedia {
    private static let maxImageBytes = 11 * 1024 * 1024

    static func run(_ connection: LanFramedConnection, isClient: Bool, peerId: String,
                    store: ReminderStore, willApply: () -> Void) async throws {
        var localRefs: [String: (listId: String, refs: [String])] = [:]
        for list in store.lists where !list.isGroup && !list.isSmartList {
            for r in list.reminders { localRefs[r.id] = (list.id, r.imageUris) }
        }
        var refByHash: [String: String] = [:]
        var hashOfRef: [String: String] = [:]
        for ref in Set(localRefs.values.flatMap(\.refs)) {
            guard let data = ReminderAttachments.data(for: ref) else { continue }
            let h = sha256(data)
            hashOfRef[ref] = h
            if refByHash[h] == nil { refByHash[h] = ref }
        }
        var localIdx: [String: [String]] = [:]
        for (id, entry) in localRefs {
            let hs = unique(entry.refs.compactMap { hashOfRef[$0] })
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
            merged[id] = merge(local: localIdx[id] ?? [], remote: remoteIdx[id] ?? [], base: base?[id])
        }
        let want = unique(merged.values.flatMap { $0 }.filter { refByHash[$0] == nil })

        let myWant: [String: Any] = ["t": "media-want", "hashes": want]
        let theirWant: [String: Any]
        if isClient { try await connection.send(myWant); theirWant = try await connection.receive("media-want") }
        else { theirWant = try await connection.receive("media-want"); try await connection.send(myWant) }
        let asked = (theirWant["hashes"] as? [String]) ?? []

        func sendBlobs() async throws {
            for h in asked {
                guard let ref = refByHash[h], let data = ReminderAttachments.data(for: ref),
                      data.count <= maxImageBytes else { continue }
                try await connection.send(["t": "media-blob", "h": h, "data": data.base64EncodedString()])
            }
            try await connection.send(["t": "media-end"])
        }
        func receiveBlobs() async throws {
            let wanted = Set(want)
            while true {
                let m = try await connection.receiveAny()
                switch m["t"] as? String {
                case "media-end": return
                case "media-blob":
                    guard let h = m["h"] as? String, wanted.contains(h),
                          let data = (m["data"] as? String).flatMap({ Data(base64Encoded: $0) }),
                          sha256(data) == h,
                          let ref = ReminderAttachments.saveRaw(data, name: "lan_\(h).jpg") else { continue }
                    refByHash[h] = ref
                default: throw LanSyncError.unexpected
                }
            }
        }
        if isClient { try await sendBlobs(); try await receiveBlobs() }
        else { try await receiveBlobs(); try await sendBlobs() }

        // Only images actually here go into the result and the baseline.
        let result = merged.mapValues { $0.filter { refByHash[$0] != nil } }
        writeBaseline(peerId, result.filter { !$0.value.isEmpty })

        var applied = false
        for (id, entry) in localRefs {
            let kept = entry.refs.filter { hashOfRef[$0] == nil }
            let next = (result[id] ?? []).map { h in entry.refs.first { hashOfRef[$0] == h } ?? refByHash[h]! } + kept
            guard next != entry.refs, var reminder = store.reminder(id: id)?.reminder else { continue }
            if !applied { willApply(); applied = true }
            reminder.imageUris = next
            store.updateReminder(reminder, in: entry.listId)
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
