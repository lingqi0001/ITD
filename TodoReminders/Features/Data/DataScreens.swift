import SwiftUI
import UIKit

// UI entry points for the Data services (account, cloud sync, backup, sharing, printing).
// Mirrors Android TodoSyncScreen / AccountSheet / ShareListSheet / ShareTemplateSheet.

// MARK: - Sync page

struct AppSyncSheet: View {
    private enum AuthMode { case signIn, signUp }

    @EnvironmentObject private var cloud: CloudSyncService
    @EnvironmentObject private var backup: TodoBackupService
    @StateObject private var lan = LanSyncService()

    @State private var server = UserDefaults.standard.string(forKey: "cloud.sync.lastServer") ?? "https://todo.lmo2027.xyz"
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var showPassword = false
    @State private var authMode: AuthMode = .signIn
    @State private var busy = false
    @State private var showBackup = false
    @State private var message: String?
    @State private var diagnostic: SignInDiagnostic?
    @State private var showDiagnosticSheet = false
    @State private var confirmSignOut = false
    @State private var pendingAccountSwitch = false

    var body: some View {
            Form {
                accountSection
                if cloud.isAvailable, cloud.session != nil { syncSection }
                Section {
                    Button { showBackup = true } label: { Label("Backup & Restore", systemImage: "externaldrive") }
                } footer: {
                    Text("This is a manual file backup. It does not sync devices automatically. The JSON file can contain private content, so store it safely.")
                }
                LanSyncSection(lan: lan)
            }
            .navigationTitle("Sync")
            .menusPixelPage(title: "Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .disabled(busy && cloud.isAvailable)
            .overlay { if busy && cloud.isAvailable { ProgressView() } }
            .onChange(of: cloud.isAvailable) { _, available in
                if !available {
                    password = ""; confirmPassword = ""; message = nil; diagnostic = nil
                    pendingAccountSwitch = false; confirmSignOut = false; showDiagnosticSheet = false
                }
            }
            .onAppear {
                if cloud.session == nil && !cloud.hasSignedInBefore && email.isEmpty {
                    authMode = .signUp
                }
            }
            .sheet(isPresented: $showBackup) { BackupToolsView() }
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
            .sheet(isPresented: $showDiagnosticSheet) {
                if let diagnostic { AccountDiagnosticSheet(diagnostic: diagnostic) }
            }
            .alert("Sync", isPresented: Binding(get: { message != nil && diagnostic == nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { message = nil }
            } message: { Text(message ?? "") }
            .confirmationDialog("Switch Sync Account?", isPresented: $pendingAccountSwitch, titleVisibility: .visible) {
                Button("Keep Cloud Sync Off") { cloud.setEnabled(false) }
                Button("Continue & Enable Sync") {
                    if let s = cloud.session { cloud.recordSyncedAccount(s) }
                    cloud.setEnabled(true)
                }
            } message: {
                Text("This device previously synced with another account. Choose whether to enable cloud sync for this account.")
            }
            .confirmationDialog("Sign Out", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Keep Local Data & Sign Out") { cloud.signOut(removeLocalData: false) }
                Button("Remove Synced Data & Sign Out", role: .destructive) { cloud.signOut(removeLocalData: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Choose whether to keep your reminders and events on this device or remove local synced data.")
            }
    }

    @ViewBuilder private var accountSection: some View {
        if !cloud.isAvailable {
            Section { CloudServiceAvailabilityMessage() }
        } else if let session = cloud.session {
            Section("Account") {
                LabeledContent("Email", value: session.email)
                Button("Sign Out", role: .destructive) { confirmSignOut = true }
            }
        } else {
            let isSignUp = authMode == .signUp
            Section {
                TextField("Server", text: $server)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Email", text: $email)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                HStack {
                    Group {
                        if showPassword { TextField("Password", text: $password) }
                        else { SecureField("Password", text: $password) }
                    }
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(showPassword ? "Hide" : "Show") { showPassword.toggle() }
                        .font(.subheadline)
                }
                if isSignUp {
                    Group {
                        if showPassword { TextField("Confirm Password", text: $confirmPassword) }
                        else { SecureField("Confirm Password", text: $confirmPassword) }
                    }
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                if cloud.sessionExpired {
                    Text("Your sign-in has expired. Sign in again to resume cloud sync.")
                        .font(.footnote).foregroundStyle(.red)
                }
                if let message, diagnostic != nil {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(message).font(.footnote).foregroundStyle(.red)
                        if let diagnostic {
                            Button("\(diagnostic.summary) · View Diagnostics") { showDiagnosticSheet = true }
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Button(isSignUp ? "Sign Up" : "Sign In") { submitAuth() }
                    .disabled(server.isEmpty || email.isEmpty || password.isEmpty || (isSignUp && confirmPassword.isEmpty))
                Button(isSignUp ? "Already have an account? Sign In" : "Create a New Account") {
                    authMode = isSignUp ? .signIn : .signUp
                    password = ""; confirmPassword = ""; message = nil; diagnostic = nil
                }
                .font(.subheadline)
            } header: {
                Text(isSignUp ? "Create Account" : "Account")
            } footer: {
                Text("Sign in or register on your PocketBase server to sync and share lists.")
            }
        }
    }

    private var syncSection: some View {
        Section {
            Toggle("Cloud Sync", isOn: Binding(get: { cloud.enabled }, set: { cloud.setEnabled($0) }))
            Picker("Sync Mode", selection: Binding(get: { cloud.mode }, set: { cloud.setMode($0) })) {
                ForEach(CloudSyncMode.allCases) { Text($0.title).tag($0) }
            }
            LabeledContent("Last Synced", value: cloud.lastSyncedAt?.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "Never"))
            switch cloud.status {
            case .idle: LabeledContent("Status", value: String(localized: "Synced"))
            case .pending: LabeledContent("Status", value: String(localized: "Pending"))
            case .syncing: LabeledContent("Status", value: String(localized: "Syncing…"))
            case .error: LabeledContent("Status") { Text(String(localized: "Failed")).foregroundStyle(.red) }
            }
            Button("Sync Now") { Task { await cloud.syncNow() } }
                .disabled(!cloud.enabled || cloud.status == .syncing)
        } header: {
            Text("Cloud Sync")
        } footer: {
            switch cloud.mode {
            case .bidirectional: Text("Auto-sync every 10s after edits.")
            case .downloadOnly: Text("Only downloads updates from the cloud. Local edits are not uploaded.")
            case .uploadOnly: Text("Only uploads local changes to the cloud.")
            }
        }
    }

    private func submitAuth() {
        guard cloud.isAvailable else { return }
        message = nil; diagnostic = nil
        if authMode == .signUp {
            guard password.count >= 8 else {
                message = String(localized: "Password must be at least 8 characters.")
                return
            }
            guard password == confirmPassword else {
                message = String(localized: "Passwords do not match.")
                return
            }
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                if authMode == .signUp {
                    try await cloud.signUp(server: server, email: email, password: password, passwordConfirm: confirmPassword)
                } else {
                    try await cloud.signIn(server: server, email: email, password: password)
                }
                UserDefaults.standard.set(server, forKey: "cloud.sync.lastServer")
                password = ""; confirmPassword = ""
                if let s = cloud.session, cloud.hasSyncedWithDifferentAccount(s) {
                    pendingAccountSwitch = true
                }
            } catch let pb as PocketBaseError {
                guard cloud.isAvailable else { return }
                message = pb.localizedDescription
                diagnostic = pb.diagnostic
            } catch {
                guard cloud.isAvailable else { return }
                message = error.localizedDescription
                diagnostic = SignInDiagnostic(
                    stage: "Unexpected Error",
                    summary: error.localizedDescription,
                    details: String(describing: error)
                )
            }
        }
    }

}

private struct AccountDiagnosticSheet: View {
    let diagnostic: SignInDiagnostic
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Stage") { Text(diagnostic.stage).textSelection(.enabled) }
                Section("Summary") { Text(diagnostic.summary).textSelection(.enabled) }
                Section("Details") {
                    Text(diagnostic.details)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Section {
                    Button(copied ? "Copied" : "Copy Diagnostics") {
                        UIPasteboard.general.string = "Stage: \(diagnostic.stage)\nSummary: \(diagnostic.summary)\n\n\(diagnostic.details)"
                        copied = true
                    }
                }
            }
            .navigationTitle("Sign-In Diagnostics")
            .menusPixelPage(title: "Sign-In Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.appConfirmationButton() }
            .pixelHidesGlass() }
        }
    }
}

struct AppSharedSheet: View {
    @EnvironmentObject private var cloud: CloudSyncService
    @EnvironmentObject private var sharing: SharingService
    @EnvironmentObject private var store: ReminderStore
    @State private var joinInput = ""
    @State private var templateInput = ""
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        Form {
            if !cloud.isAvailable {
                Section { CloudServiceAvailabilityMessage() }
            } else {
                if cloud.session == nil {
                    Section {
                        NavigationLink("Not signed in (Tap to sign in)") { AppSyncSheet() }
                    } footer: { Text("Please sign in first to create or sync a share link.") }
                }
                Section {
                    TextField("Shared list link or token", text: $joinInput)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Join Shared List") { joinList() }
                        .disabled(joinInput.isEmpty || cloud.session == nil)
                    TextField("Shared template link", text: $templateInput)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Add Shared Template") { importTemplate() }
                        .disabled(templateInput.isEmpty)
                } footer: { Text("Paste a shared list link or token to join.") }
            }
        }
        .navigationTitle("Shared")
        .menusPixelPage(title: "Shared")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy && cloud.isAvailable)
        .overlay { if busy && cloud.isAvailable { ProgressView() } }
        .alert("Shared", isPresented: Binding(get: { cloud.isAvailable && message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }

    private func joinList() {
        guard let session = cloud.session, let client = cloud.activeClient else { message = String(localized: "Please sign in first to create or sync a share link."); return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await sharing.joinList(joinInput, client: client, session: session, reminders: store)
                joinInput = ""
                message = String(localized: "Joined shared list.")
            } catch { message = error.localizedDescription }
        }
    }

    private func importTemplate() {
        guard cloud.isAvailable else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                _ = try await sharing.importTemplate(templateInput, server: cloud.session?.server, client: cloud.activeClient, reminders: store)
                templateInput = ""
                message = String(localized: "Shared template added to your templates.")
            } catch { message = error.localizedDescription }
        }
    }
}

// MARK: - Share list

struct ListShareSheet: View {
    let listId: String
    @EnvironmentObject private var cloud: CloudSyncService
    @EnvironmentObject private var sharing: SharingService
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openAppUtility) private var openUtility

    @State private var state: ListShareState?
    @State private var newParticipant = ""
    @State private var busy = false
    @State private var message: String?
    @State private var confirmStop = false

    var body: some View {
        NavigationStack {
            Form {
                if !cloud.isAvailable {
                    Section { CloudServiceAvailabilityMessage() }
                } else if let list = store.list(id: listId) {
                    if cloud.session == nil {
                        Section {
                            Button("Not signed in (Tap to sign in)") { dismiss(); openUtility(.sync) }
                        } footer: { Text("Please sign in first to create or sync a share link.") }
                    } else if let state {
                        content(list, state)
                    }
                }
            }
            .navigationTitle("Share List")
            .menusPixelPage(title: "Share List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.appConfirmationButton() }
            .pixelHidesGlass() }
            .disabled(busy && cloud.isAvailable)
            .overlay { if busy && cloud.isAvailable { ProgressView() } }
            .task { await load() }
            .alert("Share List", isPresented: Binding(get: { cloud.isAvailable && message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { message = nil }
            } message: { Text(message ?? "") }
            .confirmationDialog(state?.isOwner == false ? "Leave Shared List?" : "Stop Sharing?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button(state?.isOwner == false ? "Leave Shared List" : "Stop Sharing", role: .destructive) { stop() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(state?.isOwner == false ? "You will no longer have access to this shared list." : "Participants will lose access and all shared links will be deactivated.")
            }
        }
    }

    @ViewBuilder private func content(_ list: ReminderList, _ state: ListShareState) -> some View {
        Section("Participants") {
            LabeledContent(state.ownerEmail.isEmpty ? (cloud.session?.email ?? "") : state.ownerEmail, value: String(localized: "Owner"))
            ForEach(state.participants, id: \.email) { p in
                LabeledContent(p.email, value: p.status == "joined" ? String(localized: "Joined") : String(localized: "Invited"))
                    .swipeActions {
                        if state.isOwner {
                            Button("Remove", role: .destructive) { update { $0.participants.removeAll { $0.email == p.email } } }
                        }
                    }
            }
            if state.isOwner {
                HStack {
                    TextField("Enter the participant's account email.", text: $newParticipant)
                        .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Add Participant") { addParticipant(state) }.disabled(newParticipant.isEmpty)
                }
            }
        }
        if state.isOwner {
            Section("Who Can Access") {
                Picker("Who Can Access", selection: Binding(get: { state.accessMode }, set: { mode in update { $0.accessMode = mode } })) {
                    ForEach(ShareAccessMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline).labelsHidden()
            }
            Section("Notify When") {
                Toggle("Adding Reminders", isOn: Binding(get: { state.notifyAdding }, set: { v in update { $0.notifyAdding = v } }))
                Toggle("Completing Reminders", isOn: Binding(get: { state.notifyCompleting }, set: { v in update { $0.notifyCompleting = v } }))
            }
            Section {
                Button { createLink(list, state) } label: { Label("Copy Link", systemImage: "link") }
                if state.links.contains(where: { !$0.used }) {
                    Button("Remove Unused Shared Links") { removeUnused(state) }
                }
            } footer: {
                if !state.links.contains(where: { !$0.used }) { Text("There are no unused shared links.") }
            }
        } else {
            Section {
                Button("Sync Now") { pull(state) }
            }
        }
        if state.isShared {
            Section {
                Button(state.isOwner ? "Stop Sharing" : "Leave Shared List", role: .destructive) { confirmStop = true }
            }
        }
    }

    private func load() async {
        guard let list = store.list(id: listId) else { return }
        let local = sharing.listState(list, session: cloud.session)
        state = local
        guard local.isShared, let session = cloud.session, let client = cloud.activeClient else { return }
        if let refreshed = try? await sharing.refreshList(local, client: client, session: session) { state = refreshed }
    }

    /// Applies a local edit and pushes it when the list is already shared.
    private func update(_ change: (inout ListShareState) -> Void) {
        guard var next = state else { return }
        change(&next)
        state = next
        sharing.saveList(next)
        guard next.isShared, let list = store.list(id: listId), let session = cloud.session, let client = cloud.activeClient else { return }
        run { state = try await sharing.upsertList(list, next, client: client, session: session) }
    }

    private func addParticipant(_ current: ListShareState) {
        let email = newParticipant.trimmingCharacters(in: .whitespaces).lowercased()
        guard email.contains("@"), email.contains(".") else { message = String(localized: "Please enter a valid email address."); return }
        guard email != cloud.session?.email.lowercased() else { message = String(localized: "You are already the owner of this list."); return }
        newParticipant = ""
        guard !current.participants.contains(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) else { return }
        guard let list = store.list(id: listId), let session = cloud.session, let client = cloud.activeClient else { return }
        var next = current
        next.participants.append(ShareParticipant(email: email))
        run { state = try await sharing.upsertList(list, next, client: client, session: session) }
    }

    private func createLink(_ list: ReminderList, _ current: ListShareState) {
        guard let session = cloud.session, let client = cloud.activeClient else { return }
        run {
            let (next, link) = try await sharing.createListLink(list, current, client: client, session: session)
            state = next
            UIPasteboard.general.string = link.url
            message = String(localized: "Share link copied to clipboard.")
        }
    }

    private func removeUnused(_ current: ListShareState) {
        guard let session = cloud.session, let client = cloud.activeClient else { return }
        run {
            state = try await sharing.removeUnusedLinks(current, client: client, session: session)
            message = String(localized: "Unused shared links removed.")
        }
    }

    private func pull(_ current: ListShareState) {
        guard let session = cloud.session, let client = cloud.activeClient else { return }
        run { try await sharing.pullSharedList(current, client: client, session: session, reminders: store) }
    }

    private func stop() {
        guard let current = state, let session = cloud.session, let client = cloud.activeClient else { return }
        run {
            try await sharing.stopListSharing(current, client: client, session: session)
            if let list = store.list(id: listId) { state = sharing.listState(list, session: session) }
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do { try await work() } catch { message = error.localizedDescription }
        }
    }
}

// MARK: - Share template

struct TemplateShareSheet: View {
    let template: ListTemplate
    @EnvironmentObject private var cloud: CloudSyncService
    @EnvironmentObject private var sharing: SharingService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openAppUtility) private var openUtility

    @State private var config = TemplateShareConfig()
    @State private var busy = false
    @State private var message: String?

    private var existing: TemplateShareState? { sharing.templateStates[template.id] }

    var body: some View {
        NavigationStack {
            Form {
                if !cloud.isAvailable {
                    Section { CloudServiceAvailabilityMessage() }
                } else if cloud.session == nil {
                    Section {
                        Button("Not signed in (Tap to sign in)") { dismiss(); openUtility(.sync) }
                    } footer: { Text("Please sign in first to create or sync a share link.") }
                } else {
                    Section {
                        Toggle("Date & Time", isOn: $config.includeDateAndTime)
                        Toggle("Tags", isOn: $config.includeTags)
                        Toggle("Locations", isOn: $config.includeLocations)
                    } header: {
                        Text("Include")
                    } footer: {
                        Text("Templates sent to others will not contain images.")
                    }
                    Section {
                        Button { share() } label: { Label("Copy Link", systemImage: "link") }
                        if let existing, existing.isShared {
                            Button("Stop Sharing", role: .destructive) { stop(existing) }
                        }
                    }
                }
            }
            .navigationTitle("Share Template")
            .menusPixelPage(title: "Share Template")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.appConfirmationButton() }
            .pixelHidesGlass() }
            .disabled(busy && cloud.isAvailable)
            .overlay { if busy && cloud.isAvailable { ProgressView() } }
            .onAppear { if let existing { config = existing.config } }
            .alert("Share Template", isPresented: Binding(get: { cloud.isAvailable && message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { message = nil }
            } message: { Text(message ?? "") }
        }
    }

    private func share() {
        guard let session = cloud.session, let client = cloud.activeClient else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let state = try await sharing.shareTemplate(template, config: config, existing: existing, client: client, session: session)
                UIPasteboard.general.string = state.url
                message = String(localized: "Template link copied to clipboard.")
            } catch { message = error.localizedDescription }
        }
    }

    private func stop(_ state: TemplateShareState) {
        guard let client = cloud.activeClient else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await sharing.stopTemplateSharing(state, client: client) } catch { message = error.localizedDescription }
        }
    }
}
