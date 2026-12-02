import SwiftUI

/// Local network sync page. Like LANDrop, both devices keep this page open while they sync.
struct LanSyncView: View {
    @EnvironmentObject private var backup: TodoBackupService
    @StateObject private var lan = LanSyncService()
    @Environment(\.dismiss) private var dismiss
    @State private var manualAddress = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("This Device", value: lan.localAddress.map { "\($0) · \(lan.listeningPort)" }
                                   ?? String(localized: "Not connected to Wi-Fi"))
                } footer: {
                    Text("Connect both devices to the same Wi-Fi and open this page on both. Data goes directly between them, encrypted, without the cloud.")
                }

                Section("Nearby Devices") {
                    if lan.peers.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Searching for nearby devices…").foregroundStyle(.secondary)
                        }
                    }
                    ForEach(lan.peers) { peer in
                        Button {
                            lan.sync(with: peer)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(peer.name).foregroundStyle(.primary)
                                Text(lan.isPaired(peer.id) ? LocalizedStringKey("Paired · tap to sync")
                                                           : LocalizedStringKey("Not paired · tap to pair and sync"))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(lan.busy)
                    }
                }

                Section("Connect by IP") {
                    HStack {
                        TextField("Other device's IP, e.g. 192.168.1.5", text: $manualAddress)
                            .keyboardType(.numbersAndPunctuation)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.go)
                            .onSubmit { lan.sync(address: manualAddress) }
                        Button("Connect") { lan.sync(address: manualAddress) }
                            .disabled(lan.busy || manualAddress.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                Section {
                    if let status = lan.statusText {
                        HStack(spacing: 10) {
                            if lan.busy { ProgressView() }
                            Text(status)
                                .font(.footnote)
                                .foregroundStyle(lan.statusIsError ? Color.red : Color.secondary)
                        }
                    }
                    Button("Forget Paired Devices", role: .destructive) { lan.forgetPairs() }
                        .disabled(lan.busy)
                }
            }
            .navigationTitle("Local Network Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { lan.start(backup: backup) }
            .onDisappear { lan.stop() }
            .alert(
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
}
