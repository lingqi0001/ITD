import SwiftUI
import WatchKit

struct WatchSettingsView: View {
    @EnvironmentObject private var store: WatchListStore
    @State private var showsResetDone = false

    var body: some View {
        List {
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

            NavigationLink {
                WatchLANSettingsView()
            } label: {
                Label("Local Network Sync", systemImage: "wifi")
            }
        }
        .watchWhiteTitle("Settings")
        .alert("Demo Data Reset", isPresented: $showsResetDone) {
            Button("OK", role: .cancel) {}
        }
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
                Text("On your iPhone, open Chrono’s Sync screen, choose Watch Local Network Sync, and start sharing. Enter the full link here.")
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
