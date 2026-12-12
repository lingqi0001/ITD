import Foundation
import Network
import CryptoKit
import Security
import UIKit

// Local network ("LAN") sync, in the spirit of LANDrop: devices on the same Wi-Fi find each other
// over Bonjour, pair once by comparing a 6-digit code, then exchange snapshots directly, encrypted,
// without a server. The Android app (Glasmio/todo/.../LanSyncManager.kt) speaks the same protocol
// and documents it in full; keep both sides in step.
//
// Summary of protocol "chrono-lan" v1:
// - Bonjour "_chronosync._tcp", TXT id=<device id> v=1 dt=phone|tablet|computer (missing = phone);
//   TCP port 47321 when free.
// - Frames: 4-byte big-endian length + payload (max 16 MiB).
// - Plaintext hello {"t":"hello","v":1,"id","name","pk":<base64 P-256 SubjectPublicKeyInfo DER>,"nonce"},
//   client first. transcript = SHA-256(clientHello || serverHello). ECDH shared secret feeds
//   HKDF-SHA256(salt: transcript) with infos chrono-lan/c2s, /s2c (32 B AES-GCM keys), /sas (4 B),
//   /pair (32 B). GCM nonce = 4 zero bytes + 8-byte big-endian per-direction counter.
// - Encrypted {"t":"auth","mac"?} (client first): HMAC-SHA256(pairKey, transcript || own role).
//   Trusted only when this side holds a key and the peer's MAC verifies; otherwise both users compare
//   the code and send {"t":"confirm","ok"}. A confirmed code stores the new pair key on both sides.
// - Sync: snapshot (client) -> snapshot (server) -> client merges, applies, sends "merged" -> server
//   merges onto its own concurrent edits, applies, "done". Both keep the merged snapshot as baseline.

struct LanPeer: Identifiable, Hashable {
    let id: String
    let name: String
    let endpoint: NWEndpoint
    /// "phone", "tablet" or "computer", from the TXT record.
    var kind: String = "phone"
}

struct LanConfirmation: Identifiable {
    let id = UUID()
    let peerName: String
    let code: String
}

enum LanSyncError: LocalizedError {
    case closed, cancelled, declined, busy, incompatible, changed, unexpected, peer(String)

    var errorDescription: String? {
        switch self {
        case .closed: return String(localized: "Connection closed")
        case .cancelled: return String(localized: "Pairing cancelled")
        case .declined: return String(localized: "The other device declined pairing")
        case .busy: return String(localized: "The other device is busy syncing. Try again shortly.")
        case .incompatible: return String(localized: "The other device uses an incompatible version. Update the app on both devices.")
        case .changed: return String(localized: "Data on this device changed during sync. Try again.")
        case .unexpected: return String(localized: "Unexpected response from the other device")
        case .peer(let message): return message
        }
    }
}

private enum LanCrypto {
    static func hkdf(_ ikm: Data, salt: Data, info: String, count: Int) -> Data {
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: ikm), salt: salt,
                                         info: Data(info.utf8), outputByteCount: count)
        return key.withUnsafeBytes { Data($0) }
    }

    static func hmac(_ key: Data, _ data: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }

    static func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    static func sas(_ bytes: Data) -> String {
        let value = bytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } % 1_000_000
        return String(format: "%03d %03d", value / 1000, value % 1000)
    }

    static func random(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }
}

/// Length-prefixed frames over an NWConnection; JSON messages are AES-GCM sealed once keys are set.
final class LanFramedConnection {
    static let maxFrame = 16 * 1024 * 1024
    let connection: NWConnection
    private let queue: DispatchQueue
    private var sendKey: SymmetricKey?
    private var receiveKey: SymmetricKey?
    private var sendCounter: UInt64 = 0
    private var receiveCounter: UInt64 = 0

    init(_ connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var resumed = false
            connection.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true; continuation.resume()
                case .waiting(let error):
                    // Transient (no route yet, Local Network permission alert showing): retry for a while.
                    self.queue.asyncAfter(deadline: .now() + 10) {
                        guard !resumed else { return }
                        resumed = true
                        self.connection.cancel()
                        continuation.resume(throwing: error)
                    }
                case .failed(let error):
                    resumed = true; continuation.resume(throwing: error)
                case .cancelled:
                    resumed = true; continuation.resume(throwing: LanSyncError.closed)
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    func cancel() { connection.cancel() }

    func setKeys(send: Data, receive: Data) {
        sendKey = SymmetricKey(data: send)
        receiveKey = SymmetricKey(data: receive)
    }

    func sendRaw(_ payload: Data) async throws {
        var frame = Data()
        var length = UInt32(payload.count).bigEndian
        frame.append(Data(bytes: &length, count: 4))
        frame.append(payload)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: frame, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    func receiveRaw() async throws -> Data {
        let header = try await receive(exactly: 4)
        let length = header.reduce(0) { ($0 << 8) | Int($1) }
        guard length <= Self.maxFrame else { throw LanSyncError.unexpected }
        return try await receive(exactly: length)
    }

    private func receive(exactly count: Int) async throws -> Data {
        var buffer = Data()
        while buffer.count < count {
            let remaining = count - buffer.count
            let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: remaining) { data, _, isComplete, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else if isComplete {
                        continuation.resume(throwing: LanSyncError.closed)
                    } else {
                        continuation.resume(returning: Data())
                    }
                }
            }
            buffer.append(chunk)
        }
        return buffer
    }

    private func nonce(_ counter: UInt64) throws -> AES.GCM.Nonce {
        var bytes = Data(count: 4)
        var big = counter.bigEndian
        bytes.append(Data(bytes: &big, count: 8))
        return try AES.GCM.Nonce(data: bytes)
    }

    func send(_ message: [String: Any]) async throws {
        guard let sendKey else { throw LanSyncError.unexpected }
        let plain = try JSONSerialization.data(withJSONObject: message)
        let sealed = try AES.GCM.seal(plain, using: sendKey, nonce: nonce(sendCounter))
        sendCounter += 1
        try await sendRaw(sealed.ciphertext + sealed.tag)
    }

    func receive(_ type: String) async throws -> [String: Any] {
        let message = try await receiveAny()
        guard message["t"] as? String == type else { throw LanSyncError.unexpected }
        return message
    }

    func receiveAny() async throws -> [String: Any] {
        guard let receiveKey else { throw LanSyncError.unexpected }
        let raw = try await receiveRaw()
        guard raw.count >= 16 else { throw LanSyncError.unexpected }
        let box = try AES.GCM.SealedBox(nonce: nonce(receiveCounter), ciphertext: raw.prefix(raw.count - 16),
                                        tag: raw.suffix(16))
        receiveCounter += 1
        let plain = try AES.GCM.open(box, using: receiveKey)
        guard let message = try JSONSerialization.jsonObject(with: plain) as? [String: Any] else {
            throw LanSyncError.unexpected
        }
        if message["t"] as? String == "error" { throw LanSyncService.peerError(message["message"] as? String) }
        return message
    }
}

/// The peer's {"t":"confirm"} answer once it arrived; touched only on the main actor.
private final class LanDecisionBox {
    var value: Bool?
}

/// Pair keys live in the Keychain, one item per peer device id.
private enum LanPairStore {
    static let service = "com.todo.reminders.lansync"

    static func key(for peerId: String) -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: peerId,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func save(_ key: Data, for peerId: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: peerId]
        SecItemDelete(query as CFDictionary)
        let attributes: [String: Any] = [kSecValueData as String: key,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
    }

    static func remove(_ peerId: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrService as String: service, kSecAttrAccount as String: peerId] as CFDictionary)
    }

    /// Device ids of every paired peer.
    static func allIds() -> [String] {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }
    }

    static func removeAll() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrService as String: service] as CFDictionary)
    }
}

@MainActor
final class LanSyncService: ObservableObject {
    /// One service for the whole app: it runs while the app is active so edits can reach the
    /// devices chosen for auto sync.
    static let shared = LanSyncService()

    static let serviceType = "_chronosync._tcp"
    static let defaultPort: UInt16 = 47321
    static let protocolVersion = 1

    @Published private(set) var running = false
    @Published private(set) var peers: [LanPeer] = []
    @Published private(set) var localAddress: String?
    @Published private(set) var listeningPort: UInt16 = 47321
    @Published private(set) var busy = false
    @Published private(set) var statusText: String?
    @Published private(set) var statusIsError = false
    @Published private(set) var confirmation: LanConfirmation?
    @Published private(set) var pairRevision = 0
    /// Bumped when auto-sync settings or per-device records change.
    @Published private(set) var autoRevision = 0

    // MARK: Auto sync and paired-device records

    private let defaults = UserDefaults.standard
    private var pendingPeers = Set<String>()
    private var ignoreChangesUntil = Date.distantPast
    private var autoTask: Task<Void, Never>?

    var discoverable: Bool {
        get { defaults.object(forKey: "lan.discoverable") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "lan.discoverable"); autoRevision += 1 }
    }
    var syncImages: Bool {
        get { defaults.object(forKey: "lan.syncImages") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "lan.syncImages"); autoRevision += 1 }
    }
    var autoSyncEnabled: Bool {
        get { defaults.bool(forKey: "lan.autoSync") }
        set { defaults.set(newValue, forKey: "lan.autoSync"); autoRevision += 1 }
    }
    var autoPeers: Set<String> {
        get { Set(defaults.stringArray(forKey: "lan.autoPeers") ?? []) }
        set { defaults.set(Array(newValue), forKey: "lan.autoPeers"); autoRevision += 1 }
    }
    func lastSync(_ peerId: String) -> Date? { defaults.object(forKey: "lan.time.\(peerId)") as? Date }
    func peerName(_ peerId: String) -> String? { defaults.string(forKey: "lan.name.\(peerId)") }
    func peerKind(_ peerId: String) -> String { defaults.string(forKey: "lan.kind.\(peerId)") ?? "phone" }

    /// Every device paired before, nearby or not.
    func pairedDevices() -> [(id: String, name: String)] {
        LanPairStore.allIds().map { id in
            (id, peerName(id) ?? peers.first { $0.id == id }?.name ?? String(id.prefix(8)))
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func forget(_ peerId: String) {
        LanPairStore.remove(peerId)
        try? FileManager.default.removeItem(at: baselineURL(peerId))
        autoPeers.remove(peerId)
        pairRevision += 1
    }

    /// Local edits: every chosen device owes a sync; ones that are away get it when they show up.
    func localChanged() {
        guard autoSyncEnabled, Date() > ignoreChangesUntil else { return }
        pendingPeers.formUnion(autoPeers)
        scheduleAuto(after: 3)
    }

    /// Syncs every nearby paired device in turn.
    func syncAll() {
        pendingPeers.formUnion(peers.filter { isPaired($0.id) }.map(\.id))
        scheduleAuto(after: 0)
    }

    private func scheduleAuto(after seconds: Double) {
        autoTask?.cancel()
        autoTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            while self.sessionActive { try? await Task.sleep(nanoseconds: 1_000_000_000) }
            let due = self.peers.filter { self.pendingPeers.contains($0.id) && self.isPaired($0.id) }
            guard let next = due.first else { return }
            self.sync(with: next)
            if due.count > 1 { self.scheduleAuto(after: 1.5) }
        }
    }

    private weak var backup: TodoBackupService?
    private let queue = DispatchQueue(label: "com.todo.reminders.lansync")
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var sessionActive = false
    private var confirmContinuation: CheckedContinuation<Bool, Never>?
    private var activeDecision: LanDecisionBox?

    private var deviceId: String {
        if let id = UserDefaults.standard.string(forKey: "todo.backup.sourceId"), !id.isEmpty { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: "todo.backup.sourceId")
        return id
    }

    private var deviceName: String { UIDevice.current.name }

    private static var deviceKind: String {
        // Mac Catalyst scaled to iPad reports the `.pad` idiom, and `isiOSAppOnMac` is false for it.
        if ProcessInfo.processInfo.isiOSAppOnMac || ProcessInfo.processInfo.isMacCatalystApp { return "computer" }
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: return "tablet"
        case .mac: return "computer"
        default: return "phone"
        }
    }

    nonisolated static func peerError(_ message: String?) -> LanSyncError {
        switch message {
        case "busy": return .busy
        case "declined": return .declined
        default: return .peer(message ?? "")
        }
    }

    // MARK: Lifecycle

    func start(backup: TodoBackupService) {
        self.backup = backup
        guard !running else { return }
        running = true
        if !busy { statusText = nil; statusIsError = false }
        localAddress = Self.localIPv4()
        startListener(port: NWEndpoint.Port(rawValue: Self.defaultPort) ?? .any)
        startBrowser()
    }

    func stop() {
        guard running else { return }
        running = false
        listener?.cancel(); listener = nil
        browser?.cancel(); browser = nil
        peers = []
        respond(false)
        if !busy { statusText = nil; statusIsError = false }
    }

    func respond(_ ok: Bool) {
        confirmation = nil
        let continuation = confirmContinuation
        confirmContinuation = nil
        continuation?.resume(returning: ok)
    }

    func isPaired(_ peerId: String) -> Bool { LanPairStore.key(for: peerId) != nil }

    func forgetPairs() {
        LanPairStore.removeAll()
        try? FileManager.default.removeItem(at: baselineDirectory)
        pairRevision += 1
    }

    func sync(with peer: LanPeer) {
        connect(NWConnection(to: peer.endpoint, using: .tcp), label: peer.name)
    }

    /// Accepts "192.168.1.5" or "192.168.1.5:47321".
    func sync(address input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var host = text
        var port = Self.defaultPort
        if let colon = text.lastIndex(of: ":"), text.firstIndex(of: ":") == colon {
            host = String(text[..<colon])
            port = UInt16(text[text.index(after: colon)...]) ?? Self.defaultPort
        }
        guard !host.isEmpty, let nwPort = NWEndpoint.Port(rawValue: port) else {
            showError(String(format: String(localized: "Could not connect to %@"), text))
            return
        }
        connect(NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp), label: host)
    }

    // MARK: Networking

    private func startListener(port: NWEndpoint.Port) {
        do {
            let listener = try NWListener(using: .tcp, on: port)
            listener.service = NWListener.Service(name: deviceName, type: Self.serviceType, domain: nil,
                                                  txtRecord: NWTXTRecord(["id": deviceId, "v": "\(Self.protocolVersion)", "dt": Self.deviceKind]))
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, self.running else { return }
                    switch state {
                    case .ready:
                        if let value = listener?.port?.rawValue { self.listeningPort = value }
                    case .failed:
                        listener?.cancel()
                        if port != .any { self.startListener(port: .any) }
                        else { self.showError(String(localized: "Could not start local network sync")) }
                    default:
                        break
                    }
                }
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            if port != .any { startListener(port: .any) }
            else { showError(String(localized: "Could not start local network sync")) }
        }
    }

    private func startBrowser() {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in self?.updatePeers(results) }
        }
        self.browser = browser
        browser.start(queue: queue)
    }

    private func updatePeers(_ results: Set<NWBrowser.Result>) {
        guard running else { return }
        let ownId = deviceId
        var found: [LanPeer] = []
        for result in results {
            guard case let .service(name, _, _, _) = result.endpoint else { continue }
            var peerId = ""
            var kind = "phone"
            if case let .bonjour(record) = result.metadata {
                peerId = record["id"] ?? ""
                if let dt = record["dt"], dt == "tablet" || dt == "computer" { kind = dt }
            }
            guard !peerId.isEmpty, peerId != ownId, !found.contains(where: { $0.id == peerId }) else { continue }
            found.append(LanPeer(id: peerId, name: name, endpoint: result.endpoint, kind: kind))
        }
        peers = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if autoSyncEnabled, found.contains(where: { pendingPeers.contains($0.id) }) {
            scheduleAuto(after: 1)
        }
    }

    private func accept(_ connection: NWConnection) {
        guard running else { connection.cancel(); return }
        let framed = LanFramedConnection(connection, queue: queue)
        if sessionActive {
            Task {
                try? await framed.start()
                if let busy = try? JSONSerialization.data(withJSONObject: ["t": "error", "message": "busy"]) {
                    try? await framed.sendRaw(busy)
                }
                framed.cancel()
            }
            return
        }
        sessionActive = true
        busy = true
        statusIsError = false
        statusText = String(localized: "Incoming sync request…")
        Task { await runSessionUI(framed, isClient: false) }
    }

    private func connect(_ connection: NWConnection, label: String) {
        guard !sessionActive else { return }
        sessionActive = true
        busy = true
        statusIsError = false
        statusText = String(format: String(localized: "Connecting to %@…"), label)
        let framed = LanFramedConnection(connection, queue: queue)
        Task {
            do {
                try await framed.start()
            } catch {
                framed.cancel()
                busy = false
                sessionActive = false
                showError(String(format: String(localized: "Could not connect to %@"), label))
                return
            }
            await runSessionUI(framed, isClient: true)
        }
    }

    private func runSessionUI(_ connection: LanFramedConnection, isClient: Bool) async {
        // A session that hangs (peer vanished mid-sync) is torn down instead of blocking new ones.
        let watchdog = Task { [connection] in
            try? await Task.sleep(nanoseconds: 180_000_000_000)
            connection.cancel()
        }
        do {
            if !isClient { try await connection.start() }
            let peerName = try await runSession(connection, isClient: isClient)
            statusIsError = false
            statusText = String(format: String(localized: "Synced with %@ at %@"), peerName,
                                Date().formatted(date: .omitted, time: .shortened))
        } catch {
            let lanError = error as? LanSyncError
            var fromPeer = false
            if let lanError, case .peer = lanError { fromPeer = true }
            if !fromPeer {
                // Best effort: lets the other device stop waiting instead of timing out.
                try? await connection.send(["t": "error", "message": error.localizedDescription])
            }
            if let lanError, case .cancelled = lanError {
                showError(String(localized: "Pairing cancelled"))
            } else if error is NWError {
                showError(LanSyncError.closed.localizedDescription)
            } else if error is LanSyncError {
                showError(error.localizedDescription)
            } else {
                showError(String(format: String(localized: "Sync failed: %@"), error.localizedDescription))
            }
        }
        watchdog.cancel()
        connection.cancel()
        respond(false)
        busy = false
        sessionActive = false
        pairRevision += 1
    }

    /// Returns the peer's display name.
    private func runSession(_ connection: LanFramedConnection, isClient: Bool) async throws -> String {
        guard let backup else { throw LanSyncError.unexpected }
        let myId = deviceId
        let privateKey = P256.KeyAgreement.PrivateKey()
        var helloFields: [String: Any] = [
            "t": "hello", "v": Self.protocolVersion, "id": myId, "name": deviceName,
            "pk": privateKey.publicKey.derRepresentation.base64EncodedString(),
            "nonce": LanCrypto.random(16).base64EncodedString(),
        ]
        // Older peers ignore unknown hello fields, so image sync only runs when both offer it.
        if syncImages { helloFields["media"] = true }
        let mine = try JSONSerialization.data(withJSONObject: helloFields)
        let theirs: Data
        if isClient {
            try await connection.sendRaw(mine)
            theirs = try await connection.receiveRaw()
        } else {
            theirs = try await connection.receiveRaw()
            try await connection.sendRaw(mine)
        }
        guard let hello = try JSONSerialization.jsonObject(with: theirs) as? [String: Any] else { throw LanSyncError.unexpected }
        if hello["t"] as? String == "error" { throw Self.peerError(hello["message"] as? String) }
        guard hello["t"] as? String == "hello" else { throw LanSyncError.unexpected }
        guard (hello["v"] as? Int) == Self.protocolVersion else { throw LanSyncError.incompatible }
        guard let peerId = hello["id"] as? String, !peerId.isEmpty, peerId != myId,
              let pk = (hello["pk"] as? String).flatMap({ Data(base64Encoded: $0) }) else { throw LanSyncError.unexpected }
        let peerName = (hello["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? String(peerId.prefix(8))

        let peerKey = try P256.KeyAgreement.PublicKey(derRepresentation: pk)
        let shared = try privateKey.sharedSecretFromKeyAgreement(with: peerKey).withUnsafeBytes { Data($0) }
        let transcript = LanCrypto.sha256(isClient ? mine + theirs : theirs + mine)
        let c2s = LanCrypto.hkdf(shared, salt: transcript, info: "chrono-lan/c2s", count: 32)
        let s2c = LanCrypto.hkdf(shared, salt: transcript, info: "chrono-lan/s2c", count: 32)
        let code = LanCrypto.sas(LanCrypto.hkdf(shared, salt: transcript, info: "chrono-lan/sas", count: 4))
        let newPairKey = LanCrypto.hkdf(shared, salt: transcript, info: "chrono-lan/pair", count: 32)
        if isClient { connection.setKeys(send: c2s, receive: s2c) } else { connection.setKeys(send: s2c, receive: c2s) }

        let myRole = isClient ? "client" : "server"
        let peerRole = isClient ? "server" : "client"
        let storedKey = LanPairStore.key(for: peerId)
        var auth: [String: Any] = ["t": "auth"]
        if let storedKey { auth["mac"] = LanCrypto.hmac(storedKey, transcript + Data(myRole.utf8)).base64EncodedString() }
        let peerAuth: [String: Any]
        if isClient {
            try await connection.send(auth)
            peerAuth = try await connection.receive("auth")
        } else {
            peerAuth = try await connection.receive("auth")
            try await connection.send(auth)
        }
        var trusted = false
        if let storedKey, let mac = (peerAuth["mac"] as? String).flatMap({ Data(base64Encoded: $0) }) {
            trusted = mac == LanCrypto.hmac(storedKey, transcript + Data(peerRole.utf8))
        }

        // The peer's decision is read while this user still looks at the code: a decline from the
        // other side closes the prompt at once, and its message is consumed before the socket closes.
        let peerDecision = LanDecisionBox()
        let reader = Task { () throws -> Bool in
            try await connection.receive("confirm")["ok"] as? Bool == true
        }
        Task { @MainActor [weak self] in
            guard let ok = try? await reader.value else { return }
            peerDecision.value = ok
            if !ok, self?.activeDecision === peerDecision { self?.respond(false) }
        }
        activeDecision = peerDecision
        defer { activeDecision = nil }

        var accepted = true
        if !trusted {
            statusText = String(localized: "Check the pairing code on both devices…")
            accepted = await requestConfirmation(peerName: peerName, code: code)
        }
        // Decided before sending, so whoever declined first is reported as the one who declined.
        let peerDeclinedFirst = peerDecision.value == false
        var sendError: Error?
        do { try await connection.send(["t": "confirm", "ok": accepted]) } catch { sendError = error }
        if peerDeclinedFirst { throw LanSyncError.declined }
        guard accepted else { throw LanSyncError.cancelled }
        if let sendError {
            // The peer may have declined and closed the connection while this side was sending.
            for _ in 0..<20 where peerDecision.value == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
            if peerDecision.value == false { throw LanSyncError.declined }
            throw sendError
        }
        guard try await reader.value else { throw LanSyncError.declined }
        if !trusted { LanPairStore.save(newPairKey, for: peerId) }
        defaults.set(peerName, forKey: "lan.name.\(peerId)")
        if let kind = peers.first(where: { $0.id == peerId })?.kind { defaults.set(kind, forKey: "lan.kind.\(peerId)") }

        statusText = String(format: String(localized: "Syncing with %@…"), peerName)
        let local = backup.capture()
        let localWire = try TodoBackupCodec.encode(local.data, sourceId: myId)
        if isClient {
            try await connection.send(["t": "snapshot", "data": String(decoding: localWire, as: UTF8.self)])
            let remoteMessage = try await connection.receive("snapshot")
            let remote = try Self.envelope(remoteMessage)
            let target = try mergeForPeer(base: readBaseline(peerId), local: local, remote: remote, remoteIsNewer: false)
            try applyIfNeeded(target, local: local, backup: backup)
            let mergedWire = try TodoBackupCodec.encode(target.data, sourceId: myId)
            try await connection.send(["t": "merged", "data": String(decoding: mergedWire, as: UTF8.self)])
            _ = try await connection.receive("done")
            writeBaseline(mergedWire, peerId: peerId)
        } else {
            _ = try await connection.receive("snapshot")
            try await connection.send(["t": "snapshot", "data": String(decoding: localWire, as: UTF8.self)])
            let mergedMessage = try await connection.receive("merged")
            let merged = try Self.envelope(mergedMessage)
            let current = backup.capture()
            let base = try TodoBackupCodec.decode(localWire).envelope.data
            let target = try mergeForPeer(base: base, local: current, remote: merged, remoteIsNewer: true)
            try applyIfNeeded(target, local: current, backup: backup)
            if let text = mergedMessage["data"] as? String { writeBaseline(Data(text.utf8), peerId: peerId) }
            try await connection.send(["t": "done"])
        }
        // Both hellos offered images (older versions never do): exchange them after the data sync.
        if syncImages, (hello["media"] as? Bool) == true {
            statusText = String(format: String(localized: "Syncing images with %@…"), peerName)
            try await LanMedia.run(connection, isClient: isClient, peerId: peerId, store: backup.reminders,
                                     calendar: backup.calendar, countdowns: backup.countdown) { [weak self] in
                self?.ignoreChangesUntil = Date().addingTimeInterval(2)
            }
        }
        defaults.set(Date(), forKey: "lan.time.\(peerId)")
        pendingPeers.remove(peerId)
        autoRevision += 1
        return peerName
    }

    private func requestConfirmation(peerName: String, code: String) async -> Bool {
        respond(false)
        return await withCheckedContinuation { continuation in
            confirmContinuation = continuation
            confirmation = LanConfirmation(peerName: peerName, code: code)
        }
    }

    // MARK: Merge

    private static func envelope(_ message: [String: Any]) throws -> TodoBackupEnvelope {
        guard let text = message["data"] as? String else { throw LanSyncError.unexpected }
        let envelope = try TodoBackupCodec.decode(Data(text.utf8)).envelope
        guard !envelope.mediaIncluded else { throw LanSyncError.unexpected }
        return envelope
    }

    private func mergeForPeer(base: TodoBackupData?, local: FullTodoSnapshot, remote: TodoBackupEnvelope,
                              remoteIsNewer: Bool) throws -> FullTodoSnapshot {
        let compatibleRemote = CloudSnapshotMerger.preserveMissingSections(remote, local: local.data)
        let compatibleBase = base.map { data -> TodoBackupData in
            var envelope = remote
            envelope.data = data
            return CloudSnapshotMerger.preserveMissingSections(envelope, local: local.data)
        }
        var target = local
        target.data = try CloudSnapshotMerger.merge(base: compatibleBase, local: local.data,
                                                    remote: compatibleRemote, remoteIsNewer: remoteIsNewer)
        return target
    }

    private func applyIfNeeded(_ target: FullTodoSnapshot, local: FullTodoSnapshot, backup: TodoBackupService) throws {
        guard !CloudSnapshotMerger.equivalent(target.data, local.data) else { return }
        guard CloudSnapshotMerger.equivalent(backup.capture().data, local.data) else { throw LanSyncError.changed }
        // Applying through the stores also triggers a cloud upload of the merged result; it is the
        // peer's data, so it must not trigger an auto sync back out.
        ignoreChangesUntil = Date().addingTimeInterval(2)
        try backup.commit(ImportPlan(mode: .replace, result: target, counts: ImportCounts(), warnings: [], newMappings: []))
    }

    // MARK: Baselines

    private var baselineDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("lan_sync", isDirectory: true)
    }

    private func baselineURL(_ peerId: String) -> URL {
        let name = LanCrypto.sha256(Data(peerId.utf8)).map { String(format: "%02x", $0) }.joined().prefix(32)
        return baselineDirectory.appendingPathComponent("\(name).json")
    }

    private func readBaseline(_ peerId: String) -> TodoBackupData? {
        guard let data = try? Data(contentsOf: baselineURL(peerId)) else { return nil }
        return try? TodoBackupCodec.decode(data).envelope.data
    }

    private func writeBaseline(_ wire: Data, peerId: String) {
        try? FileManager.default.createDirectory(at: baselineDirectory, withIntermediateDirectories: true)
        try? wire.write(to: baselineURL(peerId), options: .atomic)
    }

    // MARK: Helpers

    private func showError(_ message: String) {
        statusIsError = true
        statusText = message
    }

    static func localIPv4() -> String? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0, let first = addresses else { return nil }
        defer { freeifaddrs(addresses) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            guard let address = interface.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: interface.ifa_name).hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: host)
            }
        }
        return nil
    }
}
