import SwiftUI

/// Local network sync on the Sync page: nearby devices as a list with a Sync action, discovery
/// and auto-sync switches, and Sync All. The service itself is app-wide (LanSyncService.shared).
struct LanSyncSection: View {
    @ObservedObject var lan: LanSyncService
    @State private var forgetTarget: LanPeer?

    var body: some View {
        let _ = lan.autoRevision
        Section {
            if lan.peers.isEmpty {
                Text("Device not found. Please make sure all devices have been updated and the sync page is opened.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else {
                ForEach(lan.peers) { peer in
                    LanDeviceRow(lan: lan, peer: peer)
                        .contextMenu {
                            if lan.isPaired(peer.id) {
                                Button(role: .destructive) { forgetTarget = peer } label: {
                                    Label("Forget", systemImage: "xmark.circle")
                                }
                            }
                        }
                }
                .id(lan.pairRevision)
            }
        } header: {
            Text("Local Network Sync")
        } footer: {
            if let status = lan.statusText {
                HStack(spacing: 6) {
                    if lan.busy { ProgressView().controlSize(.mini) }
                    Text(status).foregroundStyle(lan.statusIsError ? Color.red : Color.secondary)
                }
            }
        }
        .pixelFormSection()
        .alert(
            Text(String(format: String(localized: "Forget “%@”?"), forgetTarget.map { lan.peerName($0.id) ?? $0.name } ?? "")),
            isPresented: Binding(get: { forgetTarget != nil }, set: { if !$0 { forgetTarget = nil } }),
            presenting: forgetTarget
        ) { peer in
            Button("Cancel", role: .cancel) {}
            Button("Forget", role: .destructive) { lan.forget(peer.id) }
        } message: { _ in
            Text("You'll need to check the pairing code again next time.")
        }

        Section {
            Toggle("Allow Discovery", isOn: Binding(get: { lan.discoverable }, set: { lan.discoverable = $0 }))
            Toggle("Sync Images", isOn: Binding(get: { lan.syncImages }, set: { lan.syncImages = $0 }))
            Toggle("Auto Sync on Changes", isOn: Binding(get: { lan.autoSyncEnabled }, set: { lan.autoSyncEnabled = $0 }))
            if lan.autoSyncEnabled {
                NavigationLink {
                    LanAutoDevicesView(lan: lan)
                } label: {
                    LabeledContent("Auto Sync Devices", value: autoSummary)
                }
            }
        } footer: {
            Text("After you edit, changes sync to the chosen devices on the same Wi-Fi. Devices that are away get them when they come back. Images sync only with updated devices that also have Sync Images on.")
        }
        .pixelFormSection()

        if lan.peers.contains(where: { lan.isPaired($0.id) }) {
            Section {
                ChronoPrimaryButton("Sync All", busy: lan.busy) { lan.syncAll() }
                    .disabled(lan.busy)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } footer: {
                Text("Connect both devices to the same Wi-Fi and open this page on both. Data goes directly between them, encrypted, without the cloud.")
            }
        }
    }

    private var autoSummary: String {
        let paired = Set(lan.pairedDevices().map(\.id))
        let count = lan.autoPeers.intersection(paired).count
        return count == 0 ? String(localized: "None") : String(format: String(localized: "%lld devices"), count)
    }
}

private func lanSymbol(_ kind: String) -> String {
    switch kind {
    case "tablet": return "ipad"
    case "computer": return "laptopcomputer"
    default: return "iphone"
    }
}

private func lanTime(_ date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
    return date.formatted(date: .abbreviated, time: calendar.isDate(date, equalTo: .now, toGranularity: .year) ? .shortened : .omitted)
}

/// One nearby device: kind icon, name, last sync, and a clay Sync action.
private struct LanDeviceRow: View {
    @ObservedObject var lan: LanSyncService
    let peer: LanPeer

    var body: some View {
        let paired = lan.isPaired(peer.id)
        Button { lan.sync(with: peer) } label: {
            HStack(spacing: 14) {
                Image(systemName: lanSymbol(peer.kind))
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(lan.peerName(peer.id) ?? peer.name).foregroundStyle(.primary).lineLimit(1)
                    Group {
                        if !paired {
                            Text("Not paired · tap to pair")
                        } else if let last = lan.lastSync(peer.id) {
                            Text(String(format: String(localized: "Last synced %@"), lanTime(last)))
                        } else {
                            Text("Never synced")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Text("Sync").foregroundStyle(ChronoBrand.clay).opacity(lan.busy ? 0.45 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(lan.busy)
    }
}

/// Picks which paired devices get automatic syncs; devices that are away are listed too.
struct LanAutoDevicesView: View {
    @ObservedObject var lan: LanSyncService

    var body: some View {
        let _ = lan.autoRevision
        let devices = lan.pairedDevices()
        let chosen = lan.autoPeers
        AppForm {
            if devices.isEmpty {
                Section {
                    Text("No paired devices yet. Sync with a device once to pair it.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }.pixelFormSection()
            } else {
                Section {
                    ForEach(devices, id: \.id) { device in
                        let nearby = lan.peers.first { $0.id == device.id }
                        Button {
                            var next = chosen
                            if next.contains(device.id) { next.remove(device.id) } else { next.insert(device.id) }
                            lan.autoPeers = next
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: lanSymbol(nearby?.kind ?? lan.peerKind(device.id)))
                                    .font(.system(size: 20))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(device.name).foregroundStyle(.primary).lineLimit(1)
                                    Group {
                                        if nearby == nil {
                                            Text("Not nearby")
                                        } else if let last = lan.lastSync(device.id) {
                                            Text(String(format: String(localized: "Last synced %@"), lanTime(last)))
                                        } else {
                                            Text("Never synced")
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if chosen.contains(device.id) {
                                    Image(systemName: "checkmark").foregroundStyle(ChronoBrand.clay)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text("Only paired devices can be chosen.")
                }.pixelFormSection()
            }
        }
        .navigationTitle("Auto Sync Devices")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Pairing prompt, attached at the app root because syncs can arrive on any page now.
struct LanPairingAlert: ViewModifier {
    @ObservedObject var lan: LanSyncService

    func body(content: Content) -> some View {
        content.alert(
            Text(String(format: String(localized: "Pair with %@?"), lan.confirmation?.peerName ?? "")),
            isPresented: Binding(get: { lan.confirmation != nil }, set: { if !$0 { lan.respond(false) } }),
            presenting: lan.confirmation
        ) { _ in
            Button("Cancel", role: .cancel) { lan.respond(false) }
            Button("Codes Match") { lan.respond(true) }
        } message: { confirmation in
            Text(String(format: String(localized: "Make sure both devices show the same code:\n\n%@"), confirmation.code))
        }
    }
}
