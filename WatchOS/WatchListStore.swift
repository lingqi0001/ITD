import Combine
import CryptoKit
import Foundation
import WatchConnectivity

struct WatchExternalAccountGroup: Identifiable, Hashable {
    let id: String
    let title: String
    var lists: [WatchReminderList]

    var openCount: Int {
        lists.reduce(0) { $0 + $1.incompleteCount }
    }
}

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
    /// Reminders edited in demo lists on the Watch; kept in memory only.
    @Published private var demoUpdated: [String: WatchReminderRow] = [:]
    /// Demo reminders moved to another demo list (`rowID -> destinationListID`).
    @Published private var demoMoved: [String: String] = [:]
    /// Subtasks added to demo reminders (`parentID -> subtasks`).
    @Published private var demoSubtasks: [String: [WatchReminderRow]] = [:]
    /// Demo reminders or subtasks deleted on the Watch; kept in memory only.
    @Published private var demoDeleted: Set<String> = []
    /// Demo top-level reminders indented into a parent (`rowID -> parentID`).
    @Published private var demoIndented: [String: String] = [:]
    /// Built-in demo subtasks that were outdented to top-level.
    @Published private var demoOutdented: Set<String> = []

    func resetDemoData() {
        demoToggled.removeAll()
        demoAdded.removeAll()
        demoUpdated.removeAll()
        demoMoved.removeAll()
        demoSubtasks.removeAll()
        demoDeleted.removeAll()
        demoIndented.removeAll()
        demoOutdented.removeAll()
    }

    /// Real reminders ticked on the Watch whose change the iPhone hasn't confirmed yet. Shown flipped right away
    /// so a tap answers instantly; dropped when the iPhone replies (its snapshot then carries the real state).
    @Published private var pendingToggles: Set<String> = []
    /// Real reminders edited on the Watch whose update hasn't been confirmed yet.
    @Published private var pendingUpdates: [String: WatchReminderRow] = [:]
    /// Real reminders deleted on the Watch whose deletion hasn't been confirmed yet.
    @Published private var pendingDeletes: Set<String> = []

    var onTimerStateReceived: ((WatchTimerSyncState) -> Void)?

    var lists: [WatchReminderList] {
        var real = snapshot?.lists ?? Self.defaultSmartLists
        if !pendingToggles.isEmpty || !pendingUpdates.isEmpty || !pendingDeletes.isEmpty {
            real = real.map { list in
                var list = list
                list.rows = list.rows.compactMap { rawRow in
                    if pendingDeletes.contains(rawRow.id) || pendingDeletes.contains(rawRow.parentID ?? "") {
                        return nil
                    }
                    var row = pendingUpdates[rawRow.id] ?? rawRow
                    if pendingToggles.contains(row.id) { row.completed.toggle() }
                    return row
                }
                return list
            }
        }
        guard demoDataEnabled else { return real }
        let rawDemo = WatchDemoData.lists() + WatchDemoData.externalLists()
        let movedInto: [String: [WatchReminderRow]] = rawDemo.reduce(into: [:]) { acc, list in
            for row in list.rows + demoAdded[list.id, default: []] {
                if let dest = demoMoved[row.id], dest != list.id {
                    var copy = demoUpdated[row.id] ?? row
                    copy.sourceListID = dest
                    acc[dest, default: []].append(copy)
                }
            }
        }
        return real + rawDemo.map { list in
            var list = list
            let baseRows = (list.rows + demoAdded[list.id, default: []]).filter {
                guard !demoDeleted.contains($0.id) else { return false }
                let dest = demoMoved[$0.id]
                return dest == nil || dest == list.id
            } + movedInto[list.id, default: []]

            // Separate rows indented into a parent within this list.
            var indentedUnder: [String: [WatchReminderRow]] = [:]
            var topRows: [WatchReminderRow] = []
            for rawRow in baseRows {
                if let newParent = demoIndented[rawRow.id] {
                    var child = demoUpdated[rawRow.id] ?? rawRow
                    child.parentID = newParent
                    child.completed = demoToggled.contains(child.id)
                    indentedUnder[newParent, default: []].append(child)
                } else {
                    var copy = rawRow
                    if demoOutdented.contains(copy.id) { copy.parentID = nil }
                    topRows.append(copy)
                }
            }

            list.rows = topRows.flatMap { rawRow -> [WatchReminderRow] in
                var row = demoUpdated[rawRow.id] ?? rawRow
                row.completed = demoToggled.contains(row.id)
                let subs = (demoSubtasks[row.id, default: []] + indentedUnder[row.id, default: []])
                    .filter { !demoDeleted.contains($0.id) }
                    .map { sub in
                        var sub = demoUpdated[sub.id] ?? sub
                        sub.completed = demoToggled.contains(sub.id)
                        return sub
                    }
                return [row] + subs
            }
            return list
        }
    }

    /// All non-smart lists (for moving a reminder to another list).
    var regularLists: [WatchReminderList] {
        lists.filter { !$0.isSmartList }
    }

    /// All unique tags currently present across lists.
    var allTags: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for list in lists where !list.isSmartList {
            for row in list.rows {
                for tag in row.tags ?? [] where seen.insert(tag).inserted {
                    ordered.append(tag)
                }
            }
        }
        return ordered
    }

    /// Local Chrono lists + smart lists (shown under My Lists).
    var myLists: [WatchReminderList] {
        lists.filter { !$0.isExternal }
    }

    /// Home tab order synced from iPhone's `navigation.order` (left-to-right, row 1 to row 2).
    var orderedTabs: [AppTab] {
        guard let raw = snapshot?.tabOrder, !raw.isEmpty else { return AppTab.defaultOrder }
        return AppTab.ordered(from: raw.joined(separator: ","))
    }

    /// External Apple Reminders accounts ("List From iCloud", "List From Exchange"...), sorted with iCloud first.
    var externalAccountGroups: [WatchExternalAccountGroup] {
        var order: [String] = []
        var byAccount: [String: WatchExternalAccountGroup] = [:]
        for list in lists where list.isExternal {
            guard let title = list.externalAccountTitle, !title.isEmpty else { continue }
            // Merge demo iCloud lists into the real iCloud group if one already exists, otherwise key by accountID.
            let existingSameTitle = byAccount.values.first { $0.title == title }?.id
            let key = existingSameTitle ?? list.externalAccountID ?? title
            if byAccount[key] == nil {
                order.append(key)
                byAccount[key] = WatchExternalAccountGroup(id: key, title: title, lists: [])
            }
            byAccount[key]?.lists.append(list)
        }
        return order.compactMap { byAccount[$0] }.sorted { ($0.title == "iCloud" ? 0 : 1) < ($1.title == "iCloud" ? 0 : 1) }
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

    func sendTimerState(_ state: WatchTimerSyncState) {
        Task { _ = await submit(WatchListRequest(action: .timerSync, timerState: state)) }
    }

    func refresh(calendarMonth: Date? = nil) {
        Task { _ = await submit(WatchListRequest(action: .refresh, calendarMonth: calendarMonth)) }
    }

    func submit(_ request: WatchListRequest) async -> Bool {
        if WatchDemoData.isDemo(request.listID) || WatchDemoData.isDemo(request.row?.sourceListID) {
            // Demo lists live on the Watch only: mutate locally, never send to the iPhone.
            switch request.action {
            case .refresh, .timerSync:
                break
            case .toggle:
                if let id = request.row?.id {
                    if demoToggled.contains(id) { demoToggled.remove(id) } else { demoToggled.insert(id) }
                }
            case .add:
                if let listID = request.listID, var row = request.row {
                    row.sourceListID = listID
                    demoAdded[listID, default: []].append(row)
                }
            case .update:
                if var row = request.row {
                    if let targetListID = request.targetListID, WatchDemoData.isDemo(targetListID) {
                        demoMoved[row.id] = targetListID
                        row.sourceListID = targetListID
                    }
                    demoUpdated[row.id] = row
                }
            case .addSubtask:
                if let row = request.row, let parentID = row.parentID {
                    demoSubtasks[parentID, default: []].append(row)
                }
            case .delete:
                if let id = request.row?.id {
                    demoDeleted.insert(id)
                }
            case .indent:
                if let id = request.row?.id, let targetParentID = request.targetParentID {
                    demoIndented[id] = targetParentID
                }
            case .outdent:
                if let row = request.row, let parentID = row.parentID {
                    if demoIndented[row.id] != nil {
                        demoIndented.removeValue(forKey: row.id)
                    } else if var listSubs = demoSubtasks[parentID],
                              let idx = listSubs.firstIndex(where: { $0.id == row.id }) {
                        var promoted = listSubs.remove(at: idx)
                        promoted.parentID = nil
                        demoSubtasks[parentID] = listSubs
                        let destListID = row.sourceListID ?? request.listID ?? ""
                        demoAdded[destListID, default: []].append(promoted)
                    } else {
                        demoOutdented.insert(row.id)
                    }
                }
            }
            return true
        }
        let pendingToggleID = request.action == .toggle ? request.row?.id : nil
        let pendingUpdateRow = request.action == .update ? request.row : nil
        let pendingDeleteID = request.action == .delete ? request.row?.id : nil
        if let pendingToggleID { pendingToggles.insert(pendingToggleID) }
        if let pendingUpdateRow { pendingUpdates[pendingUpdateRow.id] = pendingUpdateRow }
        if let pendingDeleteID { pendingDeletes.insert(pendingDeleteID) }
        defer {
            if let pendingToggleID { pendingToggles.remove(pendingToggleID) }
            if let pendingUpdateRow { pendingUpdates.removeValue(forKey: pendingUpdateRow.id) }
            if let pendingDeleteID { pendingDeletes.remove(pendingDeleteID) }
        }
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
        if let timerState = incoming.timerState { onTimerStateReceived?(timerState) }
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
        if let timerState = incoming.timerState { onTimerStateReceived?(timerState) }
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
