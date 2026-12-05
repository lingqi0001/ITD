import SwiftUI
import UIKit

// MARK: - Settings rows

/// "Apple Integration" section of Settings.
struct AppleIntegrationSettingsSection: View {
    @ObservedObject private var reminders = AppleRemindersSync.shared
    @ObservedObject private var calendar = AppleCalendarSync.shared

    var body: some View {
        Section {
            NavigationLink {
                AppleCalendarPage()
            } label: {
                AppleIntegrationRow(title: "Apple Calendar", status: calendar.statusTitle,
                                    issues: calendar.connected ? calendar.issueCount : 0)
            }
            NavigationLink {
                AppleRemindersPage()
            } label: {
                AppleIntegrationRow(title: "Apple Reminders", status: reminders.statusTitle,
                                    issues: reminders.connected ? reminders.issueCount : 0)
            }
        } header: {
            Text("Apple Integration")
        } footer: {
            Text("See and manage the calendars and reminders on this iPhone in Chrono.")
        }
    }
}

private struct AppleIntegrationRow: View {
    let title: LocalizedStringKey
    let status: String
    let issues: Int

    var body: some View {
        LabeledContent {
            HStack(spacing: 6) {
                if issues > 0 {
                    Text(issues, format: .number)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 1)
                        .background(Capsule().fill(Color.red))
                }
                Text(status).foregroundStyle(.secondary)
            }
        } label: {
            Text(title)
        }
    }
}

extension AppleCalendarSync {
    var statusTitle: String {
        if !connected { return String(localized: "Not Connected") }
        if access != .full { return String(localized: "Needs Access") }
        if paused { return String(localized: "Paused") }
        return mode == .twoWay ? String(localized: "Two-Way Sync") : String(localized: "Read Only")
    }
}

extension AppleRemindersSync {
    var statusTitle: String {
        if !connected { return String(localized: "Not Connected") }
        if access != .full { return String(localized: "Needs Access") }
        if paused { return String(localized: "Paused") }
        return mode == .twoWay ? String(localized: "Two-Way Sync") : String(localized: "Read Only")
    }
}

// MARK: - Router

struct AppleRemindersPage: View {
    @ObservedObject private var sync = AppleRemindersSync.shared
    @State private var showScope = false

    var body: some View {
        Group {
            if sync.connected {
                AppleRemindersDetailView()
            } else {
                AppleRemindersIntroView(showScope: $showScope)
            }
        }
        .navigationDestination(isPresented: $showScope) {
            AppleRemindersScopeView(onDone: { showScope = false })
        }
        .onAppear { sync.refreshAccess() }
    }
}

// MARK: - First connection: intro

private struct AppleRemindersIntroView: View {
    @ObservedObject private var sync = AppleRemindersSync.shared
    @Binding var showScope: Bool
    @Environment(\.openURL) private var openURL
    @State private var requesting = false

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image(systemName: "checklist")
                    .font(.system(size: 54, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .padding(.top, 36)
                Text("Connect Apple Reminders")
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 10) {
                    bullet("See every Apple Reminders list on this iPhone in Chrono")
                    bullet("Only view them, or also change them in Chrono")
                    bullet("Your data stays on this device and is not uploaded")
                    bullet("Pause or disconnect at any time without deleting anything in Apple Reminders")
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(uiColor: .secondarySystemGroupedBackground)))

                switch sync.access {
                case .denied, .restricted:
                    Text(sync.access == .restricted
                         ? LocalizedStringKey("Access to Reminders is restricted on this iPhone.")
                         : LocalizedStringKey("Chrono is not allowed to access Reminders. Turn it on in Settings."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if sync.access == .denied {
                        primaryButton("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                default:
                    primaryButton("Connect") { connect() }
                        .disabled(requesting)
                    Text("After you tap Connect, iOS asks for permission to access Reminders.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 40)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Apple Reminders")
        .menusPixelPage(title: "Apple Reminders")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }

    private func connect() {
        if sync.access == .full { showScope = true; return }
        requesting = true
        Task {
            let granted = await sync.requestAccess()
            requesting = false
            if granted { showScope = true }
        }
    }

    private func bullet(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "·").fontWeight(.bold)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
    }

    private func primaryButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        ChronoPrimaryButton(title, action: action)
    }
}

// MARK: - First connection: choose lists and mode

private struct AppleRemindersScopeView: View {
    var onDone: () -> Void
    @ObservedObject private var sync = AppleRemindersSync.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var mode: AppleRemindersSync.Mode = .twoWay
    @State private var userEditedSelection = false

    var body: some View {
        Form {
            ForEach(sync.accounts) { account in
                Section(account.title) {
                    ForEach(account.calendars) { calendar in
                        Button {
                            userEditedSelection = true
                            if selected.contains(calendar.id) { selected.remove(calendar.id) } else { selected.insert(calendar.id) }
                        } label: {
                            HStack(spacing: 12) {
                                Circle().fill(Color(argb: calendar.colorArgb)).frame(width: 12, height: 12)
                                Text(calendar.title).foregroundStyle(Color.primary)
                                if !calendar.allowsItemChanges {
                                    Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selected.contains(calendar.id) {
                                    Image(systemName: "checkmark").foregroundStyle(Color.primary).fontWeight(.semibold)
                                }
                            }
                        }
                        .tint(Color.primary)
                    }
                }
            }
            if sync.accounts.contains(where: { $0.calendars.contains { !$0.allowsItemChanges } }) {
                Section {} footer: { Text("Lists marked with a lock can only be viewed.") }
            }
            Section {
                modeRow(.readOnly, title: "Read Only")
                modeRow(.twoWay, title: "Two-Way Sync")
            } header: {
                Text("Sync Mode")
            } footer: {
                Text("Two-way sync writes your changes in Chrono back to Apple Reminders. Read only lets you view, link and time them; tags and other Chrono features still work.")
            }
            Section {
                Button {
                    let all = Set(sync.accounts.flatMap(\.calendars).map(\.id))
                    sync.connect(mode: mode, hidden: all.subtracting(selected))
                    onDone()
                    dismiss()
                } label: {
                    Text("Done")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .tint(Color.primary)
            }
        }
        .navigationTitle("Choose What to Show")
        .menusPixelPage(title: "Choose What to Show")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            sync.refreshAccess()
            if !userEditedSelection {
                selected = Set(sync.accounts.flatMap(\.calendars).map(\.id))
            }
        }
        .onChange(of: sync.accounts) { _, accounts in
            if !userEditedSelection {
                selected = Set(accounts.flatMap(\.calendars).map(\.id))
            }
        }
    }

    private func modeRow(_ value: AppleRemindersSync.Mode, title: LocalizedStringKey) -> some View {
        Button { mode = value } label: {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                if mode == value { Image(systemName: "checkmark").foregroundStyle(Color.primary).fontWeight(.semibold) }
            }
        }
        .tint(Color.primary)
    }
}

// MARK: - Connected: detail page

private struct AppleRemindersDetailView: View {
    @ObservedObject private var sync = AppleRemindersSync.shared
    @Environment(\.openURL) private var openURL
    @State private var showDisconnect = false
    @State private var showImportDone = false
    @State private var newListAccount: AppleRemindersSync.AccountInfo?
    @State private var pendingDelete: AppleRemindersSync.CalendarInfo?
    @State private var errorText: String?

    var body: some View {
        Form {
            statusSection
            if sync.access == .full {
                ForEach(sync.accounts) { account in
                    Section {
                        ForEach(account.calendars) { calendar in
                            calendarRow(calendar)
                        }
                        if account.canCreateLists {
                            Button {
                                newListAccount = account
                            } label: {
                                Label(String(localized: "New \(account.title) List"), systemImage: "plus")
                            }
                        }
                    } header: {
                        Text("List From \(account.title)")
                    } footer: {
                        if account.id == sync.accounts.first?.id {
                            Text("Turning a list off only hides it in Chrono. Swipe left on a list to delete it in Apple Reminders.")
                        }
                    }
                }
            }
            Section {
                Toggle("Also Remind with Chrono", isOn: $sync.extraAlerts)
            } header: {
                Text("Alerts")
            } footer: {
                Text("Apple Reminders already alerts you for these reminders. Turn this on to also get Chrono alerts; the same reminder may then alert twice.")
            }
            Section {
                policyRow(.strike, title: "Strike Through")
                policyRow(.recentlyDeleted, title: "Move to Recently Deleted")
            } header: {
                Text("Reminders Deleted in Apple Reminders")
            } footer: {
                Text("Strike through: the reminder stays where it is, marked as deleted, and you decide what to do with it. Move to Recently Deleted: it is removed after 30 days.")
            }
            Section {
                Picker("Sync Mode", selection: $sync.mode) {
                    Text("Read Only").tag(AppleRemindersSync.Mode.readOnly)
                    Text("Two-Way").tag(AppleRemindersSync.Mode.twoWay)
                }
                .pickerStyle(.segmented)
                Button("Import a Local Copy…") {
                    sync.importLocalCopy()
                    showImportDone = true
                }
                .tint(Color.primary)
                Button(sync.paused ? LocalizedStringKey("Resume Sync") : LocalizedStringKey("Pause Sync")) { sync.paused.toggle() }
                    .tint(Color.primary)
                Button("Disconnect", role: .destructive) { showDisconnect = true }
            } header: {
                Text("Manage")
            } footer: {
                Text("A local copy is a separate set of Chrono lists that no longer follows Apple Reminders.")
            }
        }
        .navigationTitle("Apple Reminders")
        .menusPixelPage(title: "Apple Reminders")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .refreshable { await sync.syncNow() }
        .confirmationDialog("Disconnect Apple Reminders?", isPresented: $showDisconnect, titleVisibility: .visible) {
            Button("Remove from Chrono", role: .destructive) { sync.disconnect(keepCopies: false) }
            Button("Keep as Local Copies") { sync.disconnect(keepCopies: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Nothing is deleted in Apple Reminders.")
        }
        .alert("Local Copy Created", isPresented: $showImportDone) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The lists were copied to My Lists.")
        }
        .confirmationDialog(pendingDelete.map { String(localized: "Delete \"\($0.title)\" in Apple Reminders?") } ?? "",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete List", role: .destructive) {
                if let calendar = pendingDelete {
                    do { try sync.deleteAppleList(calendar.id) } catch { errorText = error.localizedDescription }
                }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("The list and all its reminders are deleted from Apple Reminders on all your devices.")
        }
        .alert("Could Not Complete", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .sheet(item: $newListAccount) { account in
            AppleNewListSheet(account: account) { error in errorText = error }
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        Section {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusHeadline).font(.headline)
                    Text(lastSyncText).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                if sync.isSyncing { ProgressView() }
            }
            if sync.access == .denied || sync.access == .restricted || sync.access == .writeOnly {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Label("Chrono can no longer access Reminders. Open Settings to allow it.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            if let error = sync.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.subheadline)
            }
            if sync.issueCount > 0 {
                NavigationLink {
                    AppleSyncIssuesView()
                } label: {
                    Label(String(localized: "\(sync.issueCount) sync issues need attention"), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Button("Sync Now") { Task { await sync.syncNow() } }
                .disabled(sync.isSyncing || sync.paused || sync.access != .full)
        }
    }

    private var statusHeadline: String {
        if sync.paused { return String(localized: "Sync Paused") }
        if sync.access != .full { return String(localized: "Needs Access") }
        return sync.mode == .twoWay ? String(localized: "Two-Way Sync On") : String(localized: "Read Only")
    }

    private var lastSyncText: String {
        guard let date = sync.lastSync else { return String(localized: "Not synced yet") }
        let text = date.formatted(.relative(presentation: .named))
        return String(localized: "Last synced \(text)")
    }

    private func calendarRow(_ calendar: AppleRemindersSync.CalendarInfo) -> some View {
        Toggle(isOn: Binding(get: { !sync.hiddenCalendarIds.contains(calendar.id) },
                             set: { sync.setVisible(calendar.id, $0) })) {
            HStack(spacing: 12) {
                Circle().fill(Color(argb: calendar.colorArgb)).frame(width: 12, height: 12)
                Text(calendar.title).foregroundStyle(Color.primary)
                if !calendar.allowsItemChanges {
                    Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .swipeActions(edge: .trailing) {
            if calendar.allowsListChanges {
                Button(role: .destructive) { pendingDelete = calendar } label: { Label("Delete", systemImage: "trash") }
            }
        }
    }

    private func policyRow(_ value: AppleRemindersSync.RemovalPolicy, title: LocalizedStringKey) -> some View {
        Button { sync.removalPolicy = value } label: {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                if sync.removalPolicy == value { Image(systemName: "checkmark").foregroundStyle(Color.primary).fontWeight(.semibold) }
            }
        }
        .tint(Color.primary)
    }
}

// MARK: - New Apple list

private struct AppleNewListSheet: View {
    let account: AppleRemindersSync.AccountInfo
    var onError: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var argb: UInt32 = ListPalette.defaultArgb

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("List Name", text: $name)
                }
                Section {
                    UnifiedColorPickerRows(argb: $argb)
                }
            }
            .navigationTitle(String(localized: "New \(account.title) List"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        do {
                            try AppleRemindersSync.shared.createAppleList(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                                                        colorArgb: argb, accountId: account.id)
                        } catch {
                            onError(error.localizedDescription)
                        }
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - Sync issues

struct AppleSyncIssuesView: View {
    @ObservedObject private var sync = AppleRemindersSync.shared

    var body: some View {
        let conflicts = sync.issues.filter { $0.kind == .conflict }
        let failures = sync.issues.filter { $0.kind == .writeFailed }
        Form {
            if sync.issues.isEmpty {
                Section { Text("No sync issues.").foregroundStyle(.secondary) }
            }
            if !conflicts.isEmpty {
                Section {
                    ForEach(conflicts) { issue in conflictCard(issue) }
                } header: {
                    Text("Conflicts · \(conflicts.count)")
                } footer: {
                    Text("These fields were changed both in Chrono and in Apple Reminders. Other changes were merged automatically.")
                }
            }
            if !failures.isEmpty {
                Section {
                    ForEach(failures) { issue in failureCard(issue) }
                } header: {
                    Text("Could Not Write · \(failures.count)")
                } footer: {
                    Text("Your changes are kept until you retry or discard them.")
                }
            }
        }
        .navigationTitle("Sync Issues")
        .menusPixelPage(title: "Sync Issues")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }

    private func conflictCard(_ issue: AppleSyncIssue) -> some View {
        let names = Dictionary(sync.accounts.flatMap(\.calendars).map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        let listName: (String) -> String = { names[$0] ?? String(localized: "List") }
        return VStack(alignment: .leading, spacing: 10) {
            Text(issue.title.isEmpty ? String(localized: "New Reminder") : issue.title).font(.headline)
            ForEach(issue.fields, id: \.self) { field in
                VStack(alignment: .leading, spacing: 6) {
                    Text(field.title).font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        choice(label: "Chrono", value: issue.local?.display(field, listName: listName) ?? "") {
                            sync.resolve(issueId: issue.id, field: field, useApple: false)
                        }
                        choice(label: "Apple Reminders", value: issue.apple?.display(field, listName: listName) ?? "") {
                            sync.resolve(issueId: issue.id, field: field, useApple: true)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func choice(label: LocalizedStringKey, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.caption2).foregroundStyle(.secondary)
                Text(value).font(.subheadline).foregroundStyle(.primary).lineLimit(3).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(uiColor: .separator), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func failureCard(_ issue: AppleSyncIssue) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(issue.title.isEmpty ? String(localized: "New Reminder") : issue.title).font(.headline)
            Text(issue.message).font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 24) {
                Button("Retry") { sync.retry(issueId: issue.id) }
                    .tint(Color.primary)
                Button("Discard Changes", role: .destructive) { sync.discard(issueId: issue.id) }
            }
            .buttonStyle(.borderless)
            .padding(.top, 4)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Read-only banner

/// Top of the editor for a reminder in a read-only Apple list.
struct AppleReadOnlyBanner: View {
    var body: some View {
        Section {
            Label {
                Text("Read only. Tags, subtasks and other Chrono details can still be edited.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "lock.fill").foregroundStyle(.secondary)
            }
        }
    }
}
