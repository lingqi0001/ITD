#if os(iOS) && !targetEnvironment(macCatalyst)
import Combine
import CryptoKit
import Foundation
import Network
import SwiftUI
import WatchConnectivity

@MainActor
private final class WatchLANHost: ObservableObject {
    @Published private(set) var connectionLink: String?
    @Published private(set) var running = false
    @Published private(set) var failed = false

    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private var deadlines: [UUID: Task<Void, Never>] = [:]
    private var seenRequests: [UUID: Date] = [:]
    private var generation = UUID()
    private let headerLimit = 2_048

    func start(store: ReminderStore, countdowns: CountdownStore, calendar: CalendarStore, courses: CourseStore) {
        guard !running else { return }
        failed = false
        guard let address = LanSyncService.localIPv4(), WatchLANWire.isLocalIPv4(address) else {
            failed = true
            return
        }

        let key = SymmetricKey(size: .bits128)
        let code = key.withUnsafeBytes { Data($0).base64EncodedString() }
        let startID = generation
        do {
            let parameters = NWParameters.tcp
            parameters.requiredInterfaceType = .wifi
            let listener = try NWListener(using: parameters)
            self.listener = listener
            running = true
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, self.generation == startID else { return }
                    switch state {
                    case .ready:
                        self.failed = false
                        if let port = listener?.port {
                            self.connectionLink = "http://\(address):\(port.rawValue)\(WatchLANWire.path)#\(code)"
                        }
                    case .waiting:
                        self.failed = true
                    case .failed:
                        self.stop()
                        self.failed = true
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self, weak store, weak countdowns, weak calendar, weak courses] connection in
                Task { @MainActor in
                    guard let self, let store, let countdowns, let calendar, let courses,
                          self.generation == startID else {
                        connection.cancel()
                        return
                    }
                    self.accept(connection, key: key, store: store, countdowns: countdowns,
                                calendar: calendar, courses: courses)
                }
            }
            listener.start(queue: .main)
        } catch {
            stop()
            failed = true
        }
    }

    func stop() {
        generation = UUID()
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        deadlines.values.forEach { $0.cancel() }
        deadlines.removeAll()
        connections.removeAll()
        seenRequests.removeAll()
        connectionLink = nil
        running = false
    }

    private func accept(_ connection: NWConnection, key: SymmetricKey, store: ReminderStore,
                        countdowns: CountdownStore, calendar: CalendarStore, courses: CourseStore) {
        guard connections.count < 8 else { connection.cancel(); return }
        let id = UUID()
        connections[id] = connection
        connection.start(queue: .main)
        deadlines[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { self?.close(id) }
        }
        receive(id, buffer: Data(), key: key, store: store, countdowns: countdowns,
                calendar: calendar, courses: courses)
    }

    private func receive(_ id: UUID, buffer: Data, key: SymmetricKey, store: ReminderStore,
                         countdowns: CountdownStore, calendar: CalendarStore, courses: CourseStore) {
        connections[id]?.receive(minimumIncompleteLength: 1, maximumLength: 4_096) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self, self.connections[id] != nil else { return }
                guard error == nil else { self.close(id); return }

                var packet = buffer
                if let data { packet.append(data) }
                guard packet.count <= self.headerLimit + WatchLANWire.maxRequestSize else { self.close(id); return }
                if let separator = packet.range(of: Data("\r\n\r\n".utf8)) {
                    guard let length = self.bodyLength(packet[..<separator.lowerBound]) else { self.close(id); return }
                    let body = packet[separator.upperBound...]
                    if body.count >= length {
                        self.respond(id, body: Data(body.prefix(length)), key: key, store: store,
                                     countdowns: countdowns, calendar: calendar, courses: courses)
                        return
                    }
                } else if packet.count > self.headerLimit {
                    self.close(id)
                    return
                }
                if complete {
                    self.close(id)
                } else {
                    self.receive(id, buffer: packet, key: key, store: store, countdowns: countdowns,
                                 calendar: calendar, courses: courses)
                }
            }
        }
    }

    private func bodyLength(_ header: Data) -> Int? {
        guard header.count <= headerLimit, let text = String(data: header, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        guard lines.first == "POST \(WatchLANWire.path) HTTP/1.1" else { return nil }
        let lengths = lines.dropFirst().compactMap { line -> String? in
            guard let colon = line.firstIndex(of: ":"), line[..<colon].lowercased() == "content-length" else { return nil }
            return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard lengths.count == 1, let count = Int(lengths[0]), (1...WatchLANWire.maxRequestSize).contains(count) else { return nil }
        return count
    }

    private func respond(_ id: UUID, body: Data, key: SymmetricKey, store: ReminderStore,
                         countdowns: CountdownStore, calendar: CalendarStore, courses: CourseStore) {
        let now = Date()
        seenRequests = seenRequests.filter { $0.value > now }
        guard let request = try? WatchLANWire.open(WatchLANWire.Request.self, data: body, key: key, direction: .request),
              abs(now.timeIntervalSince(request.sentAt)) < WatchLANWire.maximumAge,
              seenRequests.count < 512, seenRequests[request.id] == nil else {
            send(id, status: "403 Forbidden", body: Data())
            return
        }
        seenRequests[request.id] = request.sentAt.addingTimeInterval(WatchLANWire.maximumAge)
        let reply = WatchReminderPublisher.respondToLAN(request, store: store, countdowns: countdowns,
                                                        calendar: calendar, courses: courses)
        guard let data = try? WatchLANWire.seal(reply, key: key, direction: .reply) else {
            send(id, status: "500 Internal Server Error", body: Data())
            return
        }
        send(id, status: "200 OK", body: data)
    }

    private func send(_ id: UUID, status: String, body: Data) {
        var packet = Data("HTTP/1.1 \(status)\r\nContent-Type: application/octet-stream\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n".utf8)
        packet.append(body)
        connections[id]?.send(content: packet, completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in self?.close(id) }
        })
    }

    private func close(_ id: UUID) {
        connections.removeValue(forKey: id)?.cancel()
        deadlines.removeValue(forKey: id)?.cancel()
    }
}

private enum PhoneWatchState {
    case checking, unsupported, unpaired, missingApp, unreachable, connected

    static var current: Self {
        guard WCSession.isSupported() else { return .unsupported }
        let session = WCSession.default
        guard session.activationState == .activated else { return .checking }
        guard session.isPaired else { return .unpaired }
        guard session.isWatchAppInstalled else { return .missingApp }
        return session.isReachable ? .connected : .unreachable
    }

    var tint: Color {
        switch self {
        case .connected: .green
        case .unreachable: .orange
        default: .secondary
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .checking: "Checking connection…"
        case .unsupported: "Watch Connectivity unavailable"
        case .unpaired: "Not paired"
        case .missingApp: "Chrono not installed"
        case .unreachable: "Temporarily unreachable"
        case .connected: "Connected"
        }
    }

    var subtitle: LocalizedStringKey? {
        switch self {
        case .connected: "Apple Watch is available for live communication"
        case .missingApp, .unreachable: "Apple Watch is paired"
        case .unpaired: "No paired Apple Watch detected"
        default: nil
        }
    }
}

private struct PhoneWatchStatusCard: View {
    let state: PhoneWatchState
    let now: Date

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 1) {
                Image(systemName: "iphone")
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 2))
                    path.addLine(to: CGPoint(x: 34, y: 2))
                }
                .stroke(state.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round,
                                                       dash: state == .connected ? [] : [3, 4]))
                .frame(width: 34, height: 4)
                Image(systemName: "applewatch")
                    .opacity(state == .unpaired ? 0.3 : 1)
                    .overlay {
                        Image(systemName: state == .connected ? "checkmark" : "circle.fill")
                            .font(.system(size: state == .connected ? 17 : 5, weight: .bold))
                            .foregroundStyle(state.tint)
                    }
            }
            .font(.system(size: 50, weight: .light))
            .accessibilityHidden(true)
            .padding(.bottom, 8)
            Text(state.title).font(.title3.weight(.semibold)).foregroundStyle(state.tint)
            if let subtitle = state.subtitle { Text(subtitle).foregroundStyle(.secondary) }
            if state == .connected || state == .unreachable || state == .missingApp || state == .unpaired {
                Divider().padding(.vertical, 6)
                footer.font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: .infinity)
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.quaternary) }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var footer: some View {
        switch state {
        case .unpaired: Text("Pair an Apple Watch in the Watch app")
        case .missingApp: Text("Install Chrono on your Apple Watch")
        case .connected, .unreachable:
            if let date = WCSession.default.receivedApplicationContext[WatchListsMessage.lastAppliedAt] as? Date {
                let relative = now.timeIntervalSince(date) < 60 ? String(localized: "Just now")
                    : RelativeDateTimeFormatter().localizedString(for: date, relativeTo: now)
                Text("Last sync: \(relative)")
            } else {
                Text("Last sync: Awaiting confirmation")
            }
        default: EmptyView()
        }
    }
}

struct WatchSyncView: View {
    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var courseStore: CourseStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var host = WatchLANHost()

    var body: some View {
        Form {
            Section {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    PhoneWatchStatusCard(state: .current, now: context.date)
                }
                .listRowInsets(EdgeInsets())
            }
            DisclosureGroup("Watch Connectivity") {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(WatchReminderPublisher.diagnostics())
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            Section {
                if let link = host.connectionLink {
                    Text(link).font(.footnote.monospaced()).textSelection(.enabled)
                    ShareLink(item: link) { Label("Share Connection Link", systemImage: "square.and.arrow.up") }
                } else if host.running {
                    ProgressView()
                }
                Button(host.running ? String(localized: "Stop Sharing") : String(localized: "Start Sharing")) {
                    if host.running {
                        host.stop()
                    } else {
                        host.start(store: store, countdowns: countdownStore, calendar: calendarStore,
                                   courses: courseStore)
                    }
                }
                if host.failed { Text("Connect this iPhone to Wi-Fi and allow Local Network access for Chrono.") }
            } header: {
                Text("Watch Local Network Sync")
            } footer: {
                Text("Keep this screen open. Paste the entire connection link into Local Network Sync on your Watch. The link gives access to your reminder lists until you stop sharing.")
            }
        }
        .navigationTitle("Sync with iWatch")
        .onDisappear { host.stop() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { host.stop() } }
    }
}
#endif
