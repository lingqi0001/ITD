import Combine
import CryptoKit
import Foundation
import WatchConnectivity

@MainActor
final class WatchListStore: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var snapshot: WatchListsSnapshot?
    @Published private(set) var lanError: String?
    @Published private var lan: LANConnection?
    private let session: WCSession?
    private let cacheURL: URL
    private static let lanSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 15
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    /// Settings › Demo Data. On by default so every page has something to test with; real data still shows alongside.
    @Published var demoDataEnabled: Bool {
        didSet { UserDefaults.standard.set(demoDataEnabled, forKey: WatchDemoData.enabledKey) }
    }
    /// Demo rows ticked on the Watch; kept in memory only.
    @Published private var demoToggled: Set<String> = []
    /// Reminders added to demo lists on the Watch; kept in memory only.
    @Published private var demoAdded: [String: [WatchReminderRow]] = [:]

    /// Real reminders ticked on the Watch whose change the iPhone hasn't confirmed yet. Shown flipped right away
    /// so a tap answers instantly; dropped when the iPhone replies (its snapshot then carries the real state).
    @Published private var pendingToggles: Set<String> = []

    var lists: [WatchReminderList] {
        var real = snapshot?.lists ?? Self.defaultSmartLists
        if !pendingToggles.isEmpty {
            real = real.map { list in
                var list = list
                list.rows = list.rows.map { row in
                    var row = row
                    if pendingToggles.contains(row.id) { row.completed.toggle() }
                    return row
                }
                return list
            }
        }
        guard demoDataEnabled else { return real }
        return real + WatchDemoData.lists().map { list in
            var list = list
            list.rows = (list.rows + demoAdded[list.id, default: []]).map { row in
                var row = row
                row.completed = demoToggled.contains(row.id)
                return row
            }
            return list
        }
    }
    var countdowns: [WatchCountdown] {
        (snapshot?.countdowns ?? []) + (demoDataEnabled ? WatchDemoData.countdowns() : [])
    }
    var calendarEntries: [WatchCalendarEntry] {
        (snapshot?.calendarEntries ?? []) + (demoDataEnabled ? WatchDemoData.calendarEntries() : [])
    }
    var courses: [WatchCourseOccurrence] {
        ((snapshot?.courses ?? []) + (demoDataEnabled ? WatchDemoData.courses() : []))
            .sorted { $0.startAt < $1.startAt }
    }
    func courses(on day: Date, now: Date = Date()) -> [WatchCourseOccurrence] {
        let calendar = Calendar.current
        let real = (snapshot?.courses ?? []).filter { calendar.isDate($0.day, inSameDayAs: day) }
        let demo = demoDataEnabled
            ? WatchDemoData.courses(now: now).filter { calendar.isDate($0.day, inSameDayAs: day) }
            : []
        return (real + demo).sorted { $0.startAt < $1.startAt }
    }
    var calendarWindow: WatchCalendarWindow? { snapshot?.calendarWindow }
    var lanConnected: Bool { lan != nil }

    private static var defaultSmartLists: [WatchReminderList] {
        [
            WatchReminderList(id: "smart:today", name: String(localized: "Today"),
                              colorArgb: 0xFF7AC6FC, icon: "sun.max.fill", showCompleted: false,
                              rows: [], smartListKind: "today"),
            WatchReminderList(id: "smart:scheduled", name: String(localized: "Upcoming"),
                              colorArgb: 0xFFF59C9C, icon: "clock.fill", showCompleted: false,
                              rows: [], smartListKind: "scheduled"),
            WatchReminderList(id: "smart:all", name: String(localized: "All"),
                              colorArgb: 0xFF686D73, icon: "square.stack.fill", showCompleted: false,
                              rows: [], smartListKind: "all"),
            WatchReminderList(id: "smart:flagged", name: String(localized: "Starred"),
                              colorArgb: 0xFFF8CA97, icon: "star.fill", showCompleted: false,
                              rows: [], smartListKind: "flagged"),
            WatchReminderList(id: "smart:urgent", name: String(localized: "Urgent"),
                              colorArgb: 0xFFF193B4, icon: "bell.fill", showCompleted: false,
                              rows: [], smartListKind: "urgent"),
            WatchReminderList(id: "smart:completed", name: String(localized: "Completed"),
                              colorArgb: 0xFFA8B0B7, icon: "checkmark.circle.fill", showCompleted: true,
                              rows: [], smartListKind: "completed")
        ]
    }

    private struct LANConnection {
        let id = UUID()
        let endpoint: URL
        let key: SymmetricKey

        init?(link: String) {
            guard var parts = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
                  parts.scheme == "http", let host = parts.host, WatchLANWire.isLocalIPv4(host),
                  let port = parts.port, (1...65_535).contains(port), parts.path == WatchLANWire.path,
                  parts.user == nil, parts.password == nil, parts.query == nil,
                  let code = parts.fragment, let secret = Data(base64Encoded: code), secret.count == 16 else { return nil }
            parts.fragment = nil
            guard let endpoint = parts.url else { return nil }
            self.endpoint = endpoint
            key = SymmetricKey(data: secret)
        }
    }

    init(preview: WatchListsSnapshot? = nil) {
        let cache = URL.cachesDirectory.appendingPathComponent("chrono-reminder-lists.json")
        cacheURL = cache
        demoDataEnabled = UserDefaults.standard.object(forKey: WatchDemoData.enabledKey) as? Bool ?? true
        snapshot = preview ?? (try? Data(contentsOf: cache)).flatMap(Self.decodeSnapshot)
        session = preview == nil && WCSession.isSupported() ? .default : nil
        super.init()
        session?.delegate = self
        session?.activate()
    }

    func containsCalendarMonth(_ date: Date) -> Bool {
        guard let window = calendarWindow else { return false }
        let calendar = Calendar.current
        let month = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
        let next = calendar.date(byAdding: .month, value: 1, to: month) ?? month
        return window.start <= month && window.end >= next
    }

    func refresh(calendarMonth: Date? = nil) {
        Task { _ = await submit(WatchListRequest(action: .refresh, calendarMonth: calendarMonth)) }
    }

    func submit(_ request: WatchListRequest) async -> Bool {
        if WatchDemoData.isDemo(request.listID) || WatchDemoData.isDemo(request.row?.sourceListID) {
            // Demo lists live on the Watch only: tick locally, never send to the iPhone.
            if request.action == .toggle, let id = request.row?.id {
                if demoToggled.contains(id) { demoToggled.remove(id) } else { demoToggled.insert(id) }
            } else if request.action == .add, let listID = request.listID, var row = request.row {
                row.sourceListID = listID
                demoAdded[listID, default: []].append(row)
            }
            return true
        }
        let pendingID = request.action == .toggle ? request.row?.id : nil
        if let pendingID { pendingToggles.insert(pendingID) }
        defer { if let pendingID { pendingToggles.remove(pendingID) } }
        if let lan {
            do {
                let reply = try await exchange(request, using: lan)
                guard self.lan?.id == lan.id else { return false }
                lanError = nil
                receiveLAN(reply.snapshot)
                return reply.accepted
            } catch {
                // The iPhone stops sharing as soon as its sharing screen closes, and the link never comes back
                // (new key and port each time). Drop it and carry on over Watch Connectivity rather than staying
                // stuck on a dead link.
                guard self.lan?.id == lan.id else { return false }
                reportLANFailure(error)
                self.lan = nil
            }
        }
        let accepted = await withCheckedContinuation { continuation in
            send(request) { continuation.resume(returning: $0) }
        }
        if accepted { lanError = nil }
        return accepted
    }

    /// One-line Watch Connectivity state for diagnosing sync on the Local Network Sync screen.
    var diagnostics: String {
        guard let session else { return "WatchConnectivity unsupported" }
        let state = switch session.activationState {
        case .activated: "activated"
        case .inactive: "inactive"
        case .notActivated: "notActivated"
        @unknown default: "unknown"
        }
        func mark(_ value: Bool) -> String { value ? "✓" : "✗" }
        return "\(state) · iPhoneApp \(mark(session.isCompanionAppInstalled)) · reachable \(mark(session.isReachable))"
            + " · v\(snapshot?.version ?? 0) · last \(lastSendStatus)"
    }

    private var lastSendStatus = "–"

    func connectToLAN(_ link: String) async -> Bool {
        guard let connection = LANConnection(link: link) else {
            lanError = String(localized: "Paste the full connection link from Chrono on your iPhone.")
            return false
        }
        do {
            let reply = try await exchange(.init(action: .refresh), using: connection)
            guard reply.accepted else { throw URLError(.userAuthenticationRequired) }
            lan = connection
            lanError = nil
            receiveLAN(reply.snapshot, replacing: true)
            return true
        } catch {
            reportLANFailure(error)
            return false
        }
    }

    func disconnectLAN() {
        lan = nil
        lanError = nil
        snapshot = nil
        try? FileManager.default.removeItem(at: cacheURL)
        if let data = session?.receivedApplicationContext[WatchListsMessage.snapshot] as? Data { receive(data) }
        refresh()
    }

    private func exchange(_ action: WatchListRequest, using connection: LANConnection) async throws -> WatchLANWire.Reply {
        let packet = WatchLANWire.Request(action: action)
        var request = URLRequest(url: connection.endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.httpBody = try WatchLANWire.seal(packet, key: connection.key, direction: .request)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (body, response) = try await Self.lanSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 403 { throw URLError(.userAuthenticationRequired) }
        guard http.statusCode == 200 else { throw URLError(.badServerResponse) }
        let reply = try WatchLANWire.open(WatchLANWire.Reply.self, data: body, key: connection.key, direction: .reply)
        guard reply.id == packet.id else { throw URLError(.badServerResponse) }
        return reply
    }

    private func reportLANFailure(_ error: Error) {
        if (error as? URLError)?.code == .userAuthenticationRequired {
            lanError = String(localized: "Connection link expired or was rejected. Start sharing again on the iPhone.")
        } else {
            lanError = String(localized: "Couldn’t reach Chrono on your iPhone. Keep its sharing screen open and check Wi-Fi.")
        }
    }

    private func receiveLAN(_ incoming: WatchListsSnapshot, replacing: Bool = false) {
        guard replacing || (snapshot.map { incoming.version > $0.version } ?? true) else { return }
        snapshot = incoming
        if let data = try? JSONEncoder().encode(incoming) { try? data.write(to: cacheURL, options: .atomic) }
    }

    private func send(_ request: WatchListRequest, completion: @escaping @Sendable (Bool) -> Void) {
        guard let session, session.activationState == .activated, session.isReachable,
              let encoded = try? JSONEncoder().encode(request) else {
            lastSendStatus = self.session?.activationState == .activated ? "iPhone not reachable" : "not activated"
            completion(false)
            return
        }
        session.sendMessage([WatchListsMessage.request: encoded], replyHandler: { [weak self] reply in
            let data = reply[WatchListsMessage.snapshot] as? Data
            let accepted = reply[WatchListsMessage.accepted] as? Bool == true
            Task { @MainActor in
                self?.lastSendStatus = "reply \(accepted ? "ok" : "rejected") \(data?.count ?? 0)B"
                if let data { self?.receive(data) }
                completion(accepted)
            }
        }, errorHandler: { [weak self] error in
            let message = error.localizedDescription
            Task { @MainActor in self?.lastSendStatus = "error: \(message)" }
            completion(false)
        })
    }

    private static func decodeSnapshot(_ data: Data) -> WatchListsSnapshot? {
        try? JSONDecoder().decode(WatchListsSnapshot.self, from: data)
    }

    private func receive(_ data: Data) {
        // Both transports stamp snapshots from the same iPhone counter, so the newer one wins whichever way it came.
        guard let incoming = Self.decodeSnapshot(data),
              snapshot.map({ incoming.version > $0.version }) ?? true else { return }
        snapshot = incoming
        try? data.write(to: cacheURL, options: .atomic)
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        let data = session.receivedApplicationContext[WatchListsMessage.snapshot] as? Data
        Task { @MainActor in
            if let data { self.receive(data) }
            self.refresh()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in self.refresh() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        guard let data = context[WatchListsMessage.snapshot] as? Data else { return }
        Task { @MainActor in self.receive(data) }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // Watch Connectivity removes the incoming file when this delegate call returns.
        guard file.metadata?[WatchListsMessage.snapshot] as? Bool == true,
              let data = try? Data(contentsOf: file.fileURL) else { return }
        Task { @MainActor in self.receive(data) }
    }
}
