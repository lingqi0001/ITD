import SwiftUI
import WatchKit

struct WatchSettingsView: View {
    @EnvironmentObject private var store: WatchListStore
    @State private var showsResetDone = false
    @State private var syncing = false
    @State private var showsSyncError = false

    var body: some View {
        List {
            Section {
                connectionCard
            }
            Section {
                Button {
                    guard !syncing else { return }
                    syncing = true
                    Task {
                        defer { syncing = false }
                        let accepted = await store.refreshOverWatchConnectivity()
                        showsSyncError = !accepted
                    }
                } label: {
                    if syncing {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("Syncing…")
                        }
                    } else {
                        Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .disabled(syncing)
                .alert("Couldn’t sync with iPhone", isPresented: $showsSyncError) {
                    Button("OK", role: .cancel) {}
                }
            }
            Section {
                NavigationLink {
                    WatchLANSettingsView()
                } label: {
                    Label("Local Network Sync", systemImage: "wifi")
                }
            }
            Section {
                Toggle("Demo Data", isOn: $store.demoDataEnabled)
                if store.demoDataEnabled {
                    Button("Reset Demo Data", role: .destructive) {
                        WKInterfaceDevice.current().play(.click)
                        store.resetDemoData()
                        showsResetDone = true
                    }
                }
            } footer: {
                Text("Shows sample lists, countdowns and events alongside your iPhone data.")
            }
        }
        .watchWhiteTitle("Settings")
        .alert("Demo Data Reset", isPresented: $showsResetDone) {
            Button("OK", role: .cancel) {}
        }
    }

    private var connectionCard: some View {
        let connected = store.phoneReachable
        let tint: Color = connected ? .green : .red
        return VStack(spacing: 6) {
            HStack(spacing: 3) {
                Image(systemName: "iphone").foregroundStyle(tint)
                Path { path in
                    path.move(to: CGPoint(x: 0, y: 2))
                    path.addLine(to: CGPoint(x: 25, y: 2))
                }
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: connected ? [] : [3, 4]))
                .frame(width: 25, height: 4)
                Image(systemName: "applewatch").foregroundStyle(.primary)
            }
            .font(.system(size: 29, weight: .regular))
            .accessibilityHidden(true)
            Text(connected ? LocalizedStringKey("Connected") : LocalizedStringKey("Temporarily Unreachable"))
                .font(.headline)
                .foregroundStyle(tint)
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text("Last sync: \(lastSyncDescription(at: context.date))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func lastSyncDescription(at now: Date) -> String {
        guard let date = store.lastPhoneSync else { return String(localized: "Never synced") }
        guard now.timeIntervalSince(date) >= 60 else { return String(localized: "Just now") }
        return RelativeDateTimeFormatter().localizedString(for: date, relativeTo: now)
    }
}

struct WatchLANSettingsView: View {
    @EnvironmentObject private var store: WatchListStore
    @State private var link = ""
    @State private var working = false

    var body: some View {
        List {
            Section {
                TextField("Connection Link", text: $link)
                Button("Connect", action: connect)
                    .disabled(working || link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } footer: {
                Text("On your iPhone, open Sync with iWatch in Chrono’s Sync screen and start sharing under Watch Local Network Sync. Enter the full link here.")
            }

            if working { ProgressView() }
            if let error = store.lanError {
                Text(error).foregroundStyle(.red)
            } else if store.lanConnected {
                Label("Connected to iPhone", systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            }

            if store.lanConnected {
                Button("Sync Now", action: sync)
                    .disabled(working)
                Button("Disconnect", role: .destructive) { store.disconnectLAN() }
                    .disabled(working)
            }

            Section("Watch Connectivity") {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(store.diagnostics)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                if !store.lanConnected {
                    Button("Sync Now", action: sync)
                        .disabled(working)
                }
            }
        }
        .watchWhiteTitle("Local Network Sync")
    }

    private func connect() {
        working = true
        Task {
            defer { working = false }
            if await store.connectToLAN(link) { link = "" }
        }
    }

    private func sync() {
        working = true
        Task {
            defer { working = false }
            _ = await store.submit(.init(action: .refresh))
        }
    }
}
