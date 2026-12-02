import SwiftUI

/// Local network sync, shown inline on the Sync page: nearby devices appear as circles, tap one to
/// sync. Like LANDrop, both devices keep the Sync page open. The page owns the service and starts
/// and stops it, so scrolling this section out of view does not stop discovery.
struct LanSyncSection: View {
    @ObservedObject var lan: LanSyncService

    var body: some View {
        Section {
            if lan.peers.isEmpty {
                Text("Device not found. Please make sure all devices have been updated and are opened on the screen.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(lan.peers) { peer in
                            LanDeviceBubble(peer: peer, paired: lan.isPaired(peer.id)) { lan.sync(with: peer) }
                                .disabled(lan.busy)
                                .opacity(lan.busy ? 0.45 : 1)
                        }
                    }
                    .padding(.vertical, 8)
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
            } else {
                Text("Connect both devices to the same Wi-Fi and open this page on both. Data goes directly between them, encrypted, without the cloud.")
            }
        }
    }
}

/// One nearby device: a circle with its kind (phone, tablet, computer) and its name below.
private struct LanDeviceBubble: View {
    let peer: LanPeer
    let paired: Bool
    let action: () -> Void

    private var symbol: String {
        switch peer.kind {
        case "tablet": return "ipad"
        case "computer": return "laptopcomputer"
        default: return "iphone"
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 60, height: 60)
                    .background(Circle().fill(Color.accentColor.opacity(0.14)))
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: paired ? 1.5 : 0))
                Text(peer.name)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(width: 76)
        }
        .buttonStyle(.plain)
    }
}
