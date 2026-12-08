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

    @State private var server = UserDefaults.standard.string(forKey: "cloud.sync.lastServer") ?? CloudAccountDefaults.server
    @State private var showCustomServer = (UserDefaults.standard.string(forKey: "cloud.sync.lastServer") ?? CloudAccountDefaults.server) != CloudAccountDefaults.server
    @State private var showForgotPassword = false
    @State private var restoring = false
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
            AppForm {
                accountSection
                if cloud.isAvailable, cloud.session != nil { syncSection }
                Section {
                    Button { showBackup = true } label: { Label("Backup & Restore", systemImage: "externaldrive") }
                } footer: {
                    Text("This is a manual file backup. It does not sync devices automatically. The JSON file can contain private content, so store it safely.")
                }.pixelFormSection()
                LanSyncSection(lan: lan)
                #if os(iOS) && !targetEnvironment(macCatalyst)
                Section {
                    NavigationLink("Watch Local Network Sync") { WatchLANHostView() }
                }.pixelFormSection()
                #endif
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
            .sheet(isPresented: $showBackup) { BackupToolsView().appStores() }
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
                Group {
                    if let diagnostic { AccountDiagnosticSheet(diagnostic: diagnostic) }
                }
                .appStores()
            }
            .onChange(of: authMode) { _, _ in
                password = ""; confirmPassword = ""; message = nil; diagnostic = nil
            }
            .alert("Forgot Password", isPresented: $showForgotPassword) {
                Button("Copy Email") { UIPasteboard.general.string = CloudAccountDefaults.developerEmail }
                Button("OK", role: .cancel) {}
            } message: {
                Text(String(format: String(localized: "To reset your password, contact the developer at %@."), CloudAccountDefaults.developerEmail))
            }
            .alert("Account Scheduled for Deletion", isPresented: Binding(
                get: { cloud.pendingDeletionDate != nil && !busy },
                set: { if !$0 && cloud.pendingDeletionDate != nil && !restoring { cloud.discardPendingAccount() } }
            )) {
                Button("Cancel", role: .cancel) { cloud.discardPendingAccount() }
                Button("Restore Account") { restoreAccount() }
            } message: {
                Text(String(format: String(localized: "This account will be permanently deleted on %@. Restore it to keep using it."),
                            AccountDeletionDate.format(cloud.pendingDeletionDate)))
            }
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
            Section { CloudServiceAvailabilityMessage() }.pixelFormSection()
        } else if let session = cloud.session {
            Section {
                AccountHeader(title: Text(verbatim: session.email), subtitle: Text("Your account is saved on this device."))
            }.pixelFormSection()
            Section("Account") {
                NavigationLink("Change Password") { ChangePasswordView() }
                LabeledContent("Server", value: URL(string: session.server)?.host ?? session.server)
                Button("Sign Out", role: .destructive) { confirmSignOut = true }
            }.pixelFormSection()
            Section {
                NavigationLink { DeleteAccountView() } label: {
                    Text("Delete Account").foregroundStyle(.red)
                }
            }.pixelFormSection()
        } else {
            let isSignUp = authMode == .signUp
            Section {
                VStack(spacing: 0) {
                    AccountHeader(
                        title: isSignUp ? Text("Create Account") : Text("Welcome Back"),
                        subtitle: isSignUp ? Text("Create an account to sync your reminders across devices.")
                                           : Text("Sign in to sync your reminders across devices.")
                    )
                    Picker("Account", selection: $authMode) {
                        Text("Sign In").tag(AuthMode.signIn)
                        Text("Sign Up").tag(AuthMode.signUp)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    // The list row clips its content; leave room for the glass capsule's rounded ends.
                    .padding(.horizontal, 6)
                    .padding(.top, 16)
                    .padding(.bottom, 4)
                }
            }.pixelFormSection()
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            Section {
                TextField("Email", text: $email)
                    .keyboardType(.emailAddress).textContentType(.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                PasswordField(title: "Password", text: $password, reveal: $showPassword,
                              contentType: isSignUp ? .newPassword : .password)
                if isSignUp {
                    PasswordField(title: "Confirm Password", text: $confirmPassword, reveal: $showPassword,
                                  contentType: .newPassword, showsToggle: false)
                }
            } footer: {
                authFooter(isSignUp: isSignUp)
            }.pixelFormSection()
            Section {
                ChronoPrimaryButton(isSignUp ? "Create Account" : "Sign In", busy: busy) { submitAuth() }
                    .disabled(!canSubmit)
                    .listRowBackground(Color.clear)
                    // The list row clips its content; leave room for the glass capsule's rim and shadow.
                    .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
                    .listRowSeparator(.hidden)
                if !isSignUp {
                    Button("Forgot Password?") { showForgotPassword = true }
                        .font(.subheadline)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }.pixelFormSection()
            Section {
                DisclosureGroup("Custom Server", isExpanded: $showCustomServer) {
                    TextField("Server", text: $server)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    // Always offer a way back so a changed address never goes unnoticed.
                    Button("Restore Default Server") {
                        server = CloudAccountDefaults.server
                        withAnimation { showCustomServer = false }
                    }
                    .disabled(busy)
                }
            } footer: {
                if showCustomServer {
                    Text("Enter the HTTPS address of your PocketBase server.") + Text(verbatim: "\n")
                        + Text(String(format: String(localized: "Default server: %@"),
                                      URL(string: CloudAccountDefaults.server)?.host ?? CloudAccountDefaults.server))
                } else if usingCustomServer {
                    Text(String(format: String(localized: "Using custom server: %@"),
                                URL(string: server)?.host ?? server))
                        .foregroundStyle(.orange)
                }
            }.pixelFormSection()
        }
    }

    private var usingCustomServer: Bool {
        let trimmed = server.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/")) != CloudAccountDefaults.server
    }

    private var canSubmit: Bool {
        guard !server.isEmpty, !email.trimmingCharacters(in: .whitespaces).isEmpty, !password.isEmpty else { return false }
        if authMode == .signUp { return password.count >= 8 && confirmPassword == password }
        return true
    }

    @ViewBuilder private func authFooter(isSignUp: Bool) -> some View {
        if let message {
            VStack(alignment: .leading, spacing: 4) {
                Text(message).foregroundStyle(.red)
                #if DEBUG
                if let diagnostic {
                    Button("\(diagnostic.summary) · View Diagnostics") { showDiagnosticSheet = true }
                        .font(.caption).foregroundStyle(.secondary)
                }
                #endif
            }
        } else if cloud.sessionExpired {
            Text("Your sign-in has expired. Sign in again to resume cloud sync.").foregroundStyle(.red)
        } else if isSignUp {
            let tooShort = !password.isEmpty && password.count < 8
            let mismatch = !confirmPassword.isEmpty && confirmPassword != password
            Text(mismatch ? "Passwords do not match." : "At least 8 characters")
                .foregroundStyle(tooShort || mismatch ? Color.red : Color.secondary)
        }
    }

    private var syncSection: some View {
        Section {
            Toggle("Cloud Sync", isOn: Binding(get: { cloud.enabled }, set: { cloud.setEnabled($0) }))
            Picker("Sync Mode", selection: Binding(get: { cloud.mode }, set: { cloud.setMode($0) })) {
                ForEach(CloudSyncMode.allCases) { Text($0.title).tag($0) }
            }
            LabeledContent("Last Synced", value: cloud.lastSyncedAt?.formatted(date: .abbreviated, time: .shortened) ?? String(localized: "Sync.Never"))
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
        }.pixelFormSection()
    }

    private func restoreAccount() {
        restoring = true
        busy = true
        Task {
            defer { busy = false; restoring = false }
            do {
                try await cloud.restorePendingAccount()
                message = nil; diagnostic = nil
                if let s = cloud.session, cloud.hasSyncedWithDifferentAccount(s) {
                    pendingAccountSwitch = true
                }
            } catch {
                cloud.discardPendingAccount()
                message = error.localizedDescription
                diagnostic = (error as? PocketBaseError)?.diagnostic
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
                // An account scheduled for deletion waits for the restore prompt.
                if cloud.pendingDeletionDate == nil, let s = cloud.session, cloud.hasSyncedWithDifferentAccount(s) {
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

enum CloudAccountDefaults {
    static let server = "https://todo.lmo2027.xyz"
    static let developerEmail = "moss932888@gmail.com"
}

/// App icon, title and subtitle at the top of the account screens.
private struct AccountHeader: View {
    let title: Text
    let subtitle: Text

    var body: some View {
        VStack(spacing: 8) {
            Image("ChronoLogo")
                .resizable()
                .scaledToFill()
                .frame(width: 72, height: 72)
                .pixelAwareClip(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityHidden(true)
                .padding(.bottom, 6)
            title
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            subtitle
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .listRowBackground(Color.clear)
    }
}

private struct PasswordField: View {
    let title: LocalizedStringKey
    @Binding var text: String
    @Binding var reveal: Bool
    var contentType: UITextContentType = .password
    var showsToggle = true

    var body: some View {
        HStack {
            Group {
                if reveal { TextField(title, text: $text) } else { SecureField(title, text: $text) }
            }
            .textContentType(contentType)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            if showsToggle {
                Button { reveal.toggle() } label: {
                    Image(systemName: reveal ? "eye.slash" : "eye")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(reveal ? Text("Hide") : Text("Show"))
            }
        }
    }
}

private struct ChangePasswordView: View {
    @EnvironmentObject private var cloud: CloudSyncService
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var newPassword = ""
    @State private var confirm = ""
    @State private var reveal = false
    @State private var busy = false
    @State private var error: String?
    @State private var changed = false

    private var mismatch: Bool { !confirm.isEmpty && confirm != newPassword }
    private var canSubmit: Bool { !current.isEmpty && newPassword.count >= 8 && confirm == newPassword }

    var body: some View {
        AppForm {
            Section {
                PasswordField(title: "Current Password", text: $current, reveal: $reveal, contentType: .password)
            }.pixelFormSection()
            Section {
                PasswordField(title: "New Password", text: $newPassword, reveal: $reveal, contentType: .newPassword, showsToggle: false)
                PasswordField(title: "Confirm New Password", text: $confirm, reveal: $reveal, contentType: .newPassword, showsToggle: false)
            } footer: {
                if let error {
                    Text(error).foregroundStyle(.red)
                } else if mismatch {
                    Text("Passwords do not match.").foregroundStyle(.red)
                } else {
                    Text("Use at least 8 characters. Other devices signed in to this account will need to sign in again.")
                }
            }.pixelFormSection()
            Section {
                ChronoPrimaryButton("Change Password", busy: busy) { submit() }
                    .disabled(!canSubmit || busy)
                    .listRowBackground(Color.clear)
                    // The list row clips its content; leave room for the glass capsule's rim and shadow.
                    .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
            }.pixelFormSection()
        }
        .navigationTitle("Change Password")
        .menusPixelPage(title: "Change Password")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .onChange(of: current) { _, _ in error = nil }
        .onChange(of: newPassword) { _, _ in error = nil }
        .onChange(of: confirm) { _, _ in error = nil }
        .alert("Password changed.", isPresented: $changed) {
            Button("OK") { dismiss() }
        }
    }

    private func submit() {
        if newPassword == current {
            error = String(localized: "New password must be different from the current password.")
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await cloud.changePassword(current: current, new: newPassword)
                current = ""; newPassword = ""; confirm = ""
                changed = true
            } catch PocketBaseError.expiredSession {
                error = String(localized: "Your sign-in has expired. Sign out and sign in again.")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// PocketBase dates look like "2026-12-12 10:00:00.000Z".
enum AccountDeletionDate {
    static func format(_ raw: String?) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let text = (raw ?? "").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "T")
        let plain = ISO8601DateFormatter()
        let date = iso.date(from: text) ?? plain.date(from: text) ?? Date().addingTimeInterval(7 * 24 * 3600)
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct DeleteAccountView: View {
    @EnvironmentObject private var cloud: CloudSyncService
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var reveal = false
    @State private var busy = false
    @State private var error: String?
    @State private var confirm = false
    @State private var scheduledDate: String?

    var body: some View {
        Form {
            Section {
                Text("Reminders, events and other data synced to the cloud")
                Text("Lists and templates you shared. Other participants will lose access.")
                Text("Your account and email address")
            } header: {
                Text("If you delete your account, the following will be permanently deleted after 7 days:")
                    .textCase(nil)
            } footer: {
                Text("Data on this device is kept. Every device will be signed out. Sign in again within 7 days to restore your account.")
            }.pixelFormSection()
            Section {
                PasswordField(title: "Enter Password to Confirm", text: $password, reveal: $reveal, contentType: .password)
            } footer: {
                if let error { Text(error).foregroundStyle(.red) }
            }.pixelFormSection()
            Section {
                Button(role: .destructive) { confirm = true } label: {
                    ZStack {
                        Text("Delete Account").opacity(busy ? 0 : 1)
                        if busy { ProgressView() }
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(password.isEmpty || busy)
            }.pixelFormSection()
        }
        .navigationTitle("Delete Account")
        .menusPixelPage(title: "Delete Account")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .interactiveDismissDisabled(busy)
        .onChange(of: password) { _, _ in error = nil }
        .alert("Delete Account?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { submit() }
        } message: {
            Text("Your account will be permanently deleted in 7 days.")
        }
        .alert("Account Deletion Scheduled", isPresented: Binding(get: { scheduledDate != nil }, set: { _ in })) {
            Button("OK") { finish() }
        } message: {
            Text(String(format: String(localized: "Your account will be deleted on %@."),
                        AccountDeletionDate.format(scheduledDate)))
        }
        .onDisappear { if scheduledDate != nil { cloud.signOut(removeLocalData: false) } }
    }

    private func submit() {
        busy = true
        Task {
            defer { busy = false }
            do {
                scheduledDate = try await cloud.requestAccountDeletion(password: password)
                password = ""
            } catch PocketBaseError.expiredSession {
                error = String(localized: "Your sign-in has expired. Sign out and sign in again.")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func finish() {
        dismiss()
        cloud.signOut(removeLocalData: false)
        scheduledDate = nil
    }
}

private struct AccountDiagnosticSheet: View {
    let diagnostic: SignInDiagnostic
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            AppForm {
                Section("Stage") { Text(diagnostic.stage).textSelection(.enabled) }.pixelFormSection()
                Section("Summary") { Text(diagnostic.summary).textSelection(.enabled) }.pixelFormSection()
                Section("Details") {
                    Text(diagnostic.details)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }.pixelFormSection()
                Section {
                    Button(copied ? "Copied" : "Copy Diagnostics") {
                        UIPasteboard.general.string = "Stage: \(diagnostic.stage)\nSummary: \(diagnostic.summary)\n\n\(diagnostic.details)"
                        copied = true
                    }
                }.pixelFormSection()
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
        AppForm {
            if !cloud.isAvailable {
                Section { CloudServiceAvailabilityMessage() }.pixelFormSection()
            } else {
                if cloud.session == nil {
                    Section {
                        NavigationLink("Not signed in (Tap to sign in)") { AppSyncSheet() }
                    } footer: { Text("Please sign in first to create or sync a share link.") }.pixelFormSection()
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
                } footer: { Text("Paste a shared list link or token to join.") }.pixelFormSection()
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
            AppForm {
                if !cloud.isAvailable {
                    Section { CloudServiceAvailabilityMessage() }.pixelFormSection()
                } else if let list = store.list(id: listId) {
                    if cloud.session == nil {
                        Section {
                            Button("Not signed in (Tap to sign in)") { dismiss(); openUtility(.sync) }
                        } footer: { Text("Please sign in first to create or sync a share link.") }.pixelFormSection()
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
        }.pixelFormSection()
        if state.isOwner {
            Section("Who Can Access") {
                Picker("Who Can Access", selection: Binding(get: { state.accessMode }, set: { mode in update { $0.accessMode = mode } })) {
                    ForEach(ShareAccessMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline).labelsHidden()
            }.pixelFormSection()
            Section("Notify When") {
                Toggle("Adding Reminders", isOn: Binding(get: { state.notifyAdding }, set: { v in update { $0.notifyAdding = v } }))
                Toggle("Completing Reminders", isOn: Binding(get: { state.notifyCompleting }, set: { v in update { $0.notifyCompleting = v } }))
            }.pixelFormSection()
            Section {
                Button { createLink(list, state) } label: { Label("Copy Link", systemImage: "link") }
                if state.links.contains(where: { !$0.used }) {
                    Button("Remove Unused Shared Links") { removeUnused(state) }
                }
            } footer: {
                if !state.links.contains(where: { !$0.used }) { Text("There are no unused shared links.") }
            }.pixelFormSection()
        } else {
            Section {
                Button("Sync Now") { pull(state) }
            }.pixelFormSection()
        }
        if state.isShared {
            Section {
                Button(state.isOwner ? "Stop Sharing" : "Leave Shared List", role: .destructive) { confirmStop = true }
            }.pixelFormSection()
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
            AppForm {
                if !cloud.isAvailable {
                    Section { CloudServiceAvailabilityMessage() }.pixelFormSection()
                } else if cloud.session == nil {
                    Section {
                        Button("Not signed in (Tap to sign in)") { dismiss(); openUtility(.sync) }
                    } footer: { Text("Please sign in first to create or sync a share link.") }.pixelFormSection()
                } else {
                    Section {
                        Toggle("Date & Time", isOn: $config.includeDateAndTime)
                        Toggle("Tags", isOn: $config.includeTags)
                        Toggle("Locations", isOn: $config.includeLocations)
                    } header: {
                        Text("Template.Include")
                    } footer: {
                        Text("Templates sent to others will not contain images.")
                    }.pixelFormSection()
                    Section {
                        Button { share() } label: { Label("Copy Link", systemImage: "link") }
                        if let existing, existing.isShared {
                            Button("Stop Sharing", role: .destructive) { stop(existing) }
                        }
                    }.pixelFormSection()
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
