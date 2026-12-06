import SwiftUI
import UIKit

// Apple Calendar pages: same layout as the Apple Reminders pages, plus the section that writes
// Chrono's own content (courses, countdowns, timer logs) into Apple Calendar.

struct AppleCalendarPage: View {
    @ObservedObject private var sync = AppleCalendarSync.shared
    @State private var showScope = false

    var body: some View {
        Group {
            if sync.connected {
                AppleCalendarDetailView()
            } else {
                AppleCalendarIntroView(showScope: $showScope)
            }
        }
        .navigationDestination(isPresented: $showScope) {
            AppleCalendarScopeView(onDone: { showScope = false })
        }
        .onAppear { sync.refreshAccess() }
    }
}

// MARK: - Intro

private struct AppleCalendarIntroView: View {
    @ObservedObject private var sync = AppleCalendarSync.shared
    @Binding var showScope: Bool
    @Environment(\.openURL) private var openURL
    @State private var requesting = false

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Image(systemName: "calendar")
                    .font(.system(size: 54, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .padding(.top, 36)
                Text("Connect Apple Calendar")
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 10) {
                    bullet("See the calendars on this \(DeviceNoun.current), including subscribed, holiday and birthday calendars, in Chrono")
                    bullet("Only view them, or also change them in Chrono")
                    bullet("Your data stays on this device and is not uploaded")
                    bullet("Pause or disconnect at any time without deleting anything in Apple Calendar")
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 26, style: .continuous).pixelFill(Color(uiColor: .secondarySystemGroupedBackground)))

                switch sync.access {
                case .denied, .restricted, .writeOnly:
                    Text(sync.access == .restricted
                         ? LocalizedStringKey("Access to Calendar is restricted on this \(DeviceNoun.current).")
                         : LocalizedStringKey("Chrono needs full access to Calendar. Turn it on in Settings."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if sync.access != .restricted {
                        ChronoPrimaryButton("Open Settings") {
                            if let url = SystemSettingsLink.url(.calendars) { openURL(url) }
                        }
                    }
                default:
                    ChronoPrimaryButton("Connect", busy: requesting) { connect() }
                        .disabled(requesting)
                    Text("After you tap Connect, iOS asks for permission to access Calendar.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 40)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Apple Calendar")
        .menusPixelPage(title: "Apple Calendar")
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
}

// MARK: - Choose calendars and mode

private struct AppleCalendarScopeView: View {
    var onDone: () -> Void
    @ObservedObject private var sync = AppleCalendarSync.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var mode: AppleCalendarSync.Mode = .twoWay
    @State private var userEditedSelection = false

    var body: some View {
        AppForm {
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
                }.pixelFormSection()
            }
            if sync.accounts.contains(where: { $0.calendars.contains { !$0.allowsItemChanges } }) {
                Section {} footer: { Text("Calendars marked with a lock can only be viewed.") }.pixelFormSection()
            }
            Section {
                modeRow(.readOnly, title: "Read Only")
                modeRow(.twoWay, title: "Two-Way Sync")
            } header: {
                Text("Sync Mode")
            } footer: {
                Text("Two-way sync writes your changes in Chrono back to Apple Calendar. Read only lets you view, link and time events.")
            }.pixelFormSection()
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
            }.pixelFormSection()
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

    private func modeRow(_ value: AppleCalendarSync.Mode, title: LocalizedStringKey) -> some View {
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

// MARK: - Connected

private struct AppleCalendarDetailView: View {
    @ObservedObject private var sync = AppleCalendarSync.shared
    @ObservedObject private var export = AppleCalendarExport.shared
    @Environment(\.openURL) private var openURL
    @State private var showDisconnect = false
    @State private var showImportDone = false
    @State private var newCalendarAccount: AppleCalendarSync.AccountInfo?
    @State private var pendingDelete: AppleCalendarSync.CalendarInfo?
    @State private var errorText: String?

    var body: some View {
        AppForm {
            statusSection
            if sync.access == .full {
                ForEach(sync.accounts) { account in
                    Section {
                        ForEach(account.calendars) { calendar in calendarRow(calendar) }
                        if account.canCreateLists {
                            Button {
                                newCalendarAccount = account
                            } label: {
                                Label(String(localized: "New \(account.title) Calendar"), systemImage: "plus")
                            }
                        }
                    } header: {
                        Text("Calendar From \(account.title)")
                    } footer: {
                        if account.id == sync.accounts.first?.id {
                            Text("Turning a calendar off only hides it in Chrono. Swipe left on a calendar to delete it in Apple Calendar.")
                        }
                    }.pixelFormSection()
                }
                Section {
                    ForEach(AppleCalendarExport.Kind.allCases) { kind in
                        NavigationLink {
                            AppleExportTargetView(kind: kind)
                        } label: {
                            LabeledContent(kind.title) {
                                Text(targetName(kind)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let error = export.lastError {
                        Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.subheadline)
                    }
                } header: {
                    Text("Write Chrono Content to Apple Calendar")
                } footer: {
                    Text("When on, these are written as events in the chosen Apple calendar and updated when they change in Chrono. Changes made to these events in Apple Calendar are not copied back.")
                }.pixelFormSection()
            }
            Section {
                Toggle("Also Remind with Chrono", isOn: $sync.extraAlerts)
            } header: {
                Text("Alerts")
            } footer: {
                Text("Apple Calendar already alerts you for these events. Turn this on to also get Chrono alerts; the same event may then alert twice.")
            }.pixelFormSection()
            Section {
                policyRow(.strike, title: "Strike Through")
                policyRow(.recentlyDeleted, title: "Move to Recently Deleted")
            } header: {
                Text("Events Deleted in Apple Calendar")
            } footer: {
                Text("Strike through: the event stays where it is, marked as deleted, and you decide what to do with it. Move to Recently Deleted: it is removed after 30 days.")
            }.pixelFormSection()
            Section {
                Picker("Sync Mode", selection: $sync.mode) {
                    Text("Read Only").tag(AppleCalendarSync.Mode.readOnly)
                    Text("Two-Way").tag(AppleCalendarSync.Mode.twoWay)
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
                Text("A local copy is a separate set of Chrono calendars that no longer follows Apple Calendar.")
            }.pixelFormSection()
        }
        .navigationTitle("Apple Calendar")
        .menusPixelPage(title: "Apple Calendar")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .refreshable { await sync.syncNow() }
        .confirmationDialog("Disconnect Apple Calendar?", isPresented: $showDisconnect, titleVisibility: .visible) {
            Button("Remove from Chrono", role: .destructive) { sync.disconnect(keepCopies: false) }
            Button("Keep as Local Copies") { sync.disconnect(keepCopies: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Nothing is deleted in Apple Calendar.")
        }
        .alert("Local Copy Created", isPresented: $showImportDone) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The calendars were copied to your Chrono calendars.")
        }
        .confirmationDialog(pendingDelete.map { String(localized: "Delete \"\($0.title)\" in Apple Calendar?") } ?? "",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Calendar", role: .destructive) {
                if let calendar = pendingDelete {
                    do { try sync.deleteAppleCalendar(calendar.id) } catch { errorText = error.localizedDescription }
                }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("The calendar and all its events are deleted from Apple Calendar on all your devices.")
        }
        .alert("Could Not Complete", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
        .sheet(item: $newCalendarAccount) { account in
            AppleNewCalendarSheet(account: account) { error in errorText = error }.appStores()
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
                    if let url = SystemSettingsLink.url(.calendars) { openURL(url) }
                } label: {
                    Label("Chrono can no longer access Calendar. Open Settings to allow it.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            if let error = sync.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.subheadline)
            }
            if sync.issueCount > 0 {
                NavigationLink {
                    AppleEventIssuesView()
                } label: {
                    Label(String(localized: "\(sync.issueCount) sync issues need attention"), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Button("Sync Now") { Task { await sync.syncNow() } }
                .disabled(sync.isSyncing || sync.paused || sync.access != .full)
        } footer: {
            Text("Events from the past 6 months to the next 13 months are shown.")
        }.pixelFormSection()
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

    private func targetName(_ kind: AppleCalendarExport.Kind) -> String {
        guard let id = export.target(for: kind) else { return String(localized: "Off") }
        return sync.calendarName(forApple: id)
    }

    private func calendarRow(_ calendar: AppleCalendarSync.CalendarInfo) -> some View {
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

    private func policyRow(_ value: AppleCalendarSync.RemovalPolicy, title: LocalizedStringKey) -> some View {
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

// MARK: - Export target

private struct AppleExportTargetView: View {
    let kind: AppleCalendarExport.Kind
    @ObservedObject private var sync = AppleCalendarSync.shared
    @ObservedObject private var export = AppleCalendarExport.shared

    var body: some View {
        AppForm {
            Section {
                row(nil, title: String(localized: "Off"), color: nil)
            }.pixelFormSection()
            ForEach(sync.accounts) { account in
                let writable = account.calendars.filter(\.allowsItemChanges)
                if !writable.isEmpty {
                    Section(account.title) {
                        ForEach(writable) { calendar in
                            row(calendar.id, title: calendar.title, color: Color(argb: calendar.colorArgb))
                        }
                    }.pixelFormSection()
                }
            }
            Section {} footer: { Text(footer) }.pixelFormSection()
        }
        .navigationTitle(kind.title)
        .menusPixelPage(title: LocalizedStringResource(stringLiteral: kind.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }

    private var footer: LocalizedStringKey {
        switch kind {
        case .courses: "Classes from the past month to the next 6 months are written as events."
        case .countdowns: "Each countdown with a date is written as an all-day event on that date."
        case .timerLogs: "Timer sessions from the past year are written as events with their start and end times."
        }
    }

    private func row(_ id: String?, title: String, color: Color?) -> some View {
        Button {
            export.setTarget(id, for: kind)
        } label: {
            HStack(spacing: 12) {
                if let color { Circle().fill(color).frame(width: 12, height: 12) }
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                if export.target(for: kind) == id {
                    Image(systemName: "checkmark").foregroundStyle(Color.primary).fontWeight(.semibold)
                }
            }
        }
        .tint(Color.primary)
    }
}

// MARK: - New Apple calendar

private struct AppleNewCalendarSheet: View {
    let account: AppleCalendarSync.AccountInfo
    var onError: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var argb: UInt32 = ListPalette.defaultArgb

    var body: some View {
        NavigationStack {
            AppForm {
                Section { TextField("Calendar Name", text: $name) }.pixelFormSection()
                Section { UnifiedColorPickerRows(argb: $argb) }.pixelFormSection()
            }
            .navigationTitle(String(localized: "New \(account.title) Calendar"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Cancel")
                        .tint(.primary)
                        .keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        do {
                            try AppleCalendarSync.shared.createAppleCalendar(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                                                           colorArgb: argb, accountId: account.id)
                        } catch {
                            onError(error.localizedDescription)
                        }
                        dismiss()
                    } label: { Image(systemName: "checkmark") }
                        .appConfirmationButton()
                    .accessibilityLabel("Done")
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - Issues

struct AppleEventIssuesView: View {
    @ObservedObject private var sync = AppleCalendarSync.shared

    var body: some View {
        let conflicts = sync.issues.filter { $0.kind == .conflict }
        let failures = sync.issues.filter { $0.kind == .writeFailed }
        AppForm {
            if sync.issues.isEmpty {
                Section { Text("No sync issues.").foregroundStyle(.secondary) }.pixelFormSection()
            }
            if !conflicts.isEmpty {
                Section {
                    ForEach(conflicts) { issue in conflictCard(issue) }
                } header: {
                    Text("Conflicts · \(conflicts.count)")
                } footer: {
                    Text("These fields were changed both in Chrono and in Apple Calendar. Other changes were merged automatically.")
                }.pixelFormSection()
            }
            if !failures.isEmpty {
                Section {
                    ForEach(failures) { issue in failureCard(issue) }
                } header: {
                    Text("Could Not Write · \(failures.count)")
                } footer: {
                    Text("Your changes are kept until you retry or discard them.")
                }.pixelFormSection()
            }
        }
        .navigationTitle("Sync Issues")
        .menusPixelPage(title: "Sync Issues")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }

    private func conflictCard(_ issue: AppleEventIssue) -> some View {
        let names = Dictionary(sync.accounts.flatMap(\.calendars).map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        let calendarName: (String) -> String = { names[$0] ?? String(localized: "Calendar") }
        return VStack(alignment: .leading, spacing: 10) {
            Text(issue.title.isEmpty ? String(localized: "New Event") : issue.title).font(.headline)
            ForEach(issue.fields, id: \.self) { field in
                VStack(alignment: .leading, spacing: 6) {
                    Text(field.title).font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        choice(label: "Chrono", value: issue.local?.display(field, calendarName: calendarName) ?? "") {
                            sync.resolve(issueId: issue.id, field: field, useApple: false)
                        }
                        choice(label: "Apple Calendar", value: issue.apple?.display(field, calendarName: calendarName) ?? "") {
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
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).pixelStrokeBorder(Color(uiColor: .separator), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func failureCard(_ issue: AppleEventIssue) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(issue.title.isEmpty ? String(localized: "New Event") : issue.title).font(.headline)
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

// MARK: - Event detail pieces

extension ExternalEventLink {
    var isCanceled: Bool { status == 3 } // EKEventStatus.canceled

    /// "Show As" text; nil when the calendar does not support availability.
    var availabilityTitle: String? {
        switch availability {
        case 0: String(localized: "Busy")
        case 1: String(localized: "Free")
        case 2: String(localized: "Tentative")
        case 3: String(localized: "Away")
        default: nil
        }
    }
}

/// Invitees of an Apple Calendar event (read only).
struct AppleAttendeesSection: View {
    let link: ExternalEventLink

    var body: some View {
        Section {
            if let organizer = link.organizer, !link.attendees.contains(where: { $0.name == organizer }) {
                row(name: organizer, detail: String(localized: "Organizer"), symbol: nil)
            }
            ForEach(Array(link.attendees.enumerated()), id: \.offset) { _, person in
                let isOrganizer = person.name == link.organizer
                row(name: person.isCurrentUser ? String(localized: "Me") : person.name,
                    detail: isOrganizer ? String(localized: "Organizer") : Self.statusTitle(person.status),
                    symbol: isOrganizer ? nil : Self.statusSymbol(person.status))
            }
        } header: {
            Text("Invitees · \(link.attendees.count)")
        } footer: {
            Text("Invitees can only be changed in the app the event came from.")
        }.pixelFormSection()
    }

    private func row(name: String, detail: String, symbol: String?) -> some View {
        HStack(spacing: 12) {
            Text(String(name.prefix(1)).uppercased())
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color(uiColor: .tertiarySystemFill)))
            Text(name).lineLimit(1)
            Spacer()
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.caption.weight(.bold)) }
                Text(detail)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    private static func statusTitle(_ raw: Int) -> String {
        switch raw {
        case 1: String(localized: "Pending")
        case 2: String(localized: "Accepted")
        case 3: String(localized: "Declined")
        case 4: String(localized: "Maybe")
        case 5: String(localized: "Delegated")
        default: ""
        }
    }

    private static func statusSymbol(_ raw: Int) -> String? {
        switch raw {
        case 2: "checkmark"
        case 3: "xmark"
        case 4: "questionmark"
        default: nil
        }
    }
}

/// Shown on an event that was deleted in Apple Calendar: the user decides what happens to it.
struct AppleRemovedEventSection: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    let event: CalendarEvent
    let appName: String
    var onDeleted: () -> Void

    var body: some View {
        Section {
            Button {
                AppleCalendarSync.shared.recreateRemoved(event.id)
            } label: {
                Text(String(localized: "Re-create in \(appName)"))
            }
            .tint(Color.primary)
            Button("Keep as Chrono Event") {
                AppleCalendarSync.shared.keepRemovedAsLocal(event.id)
            }
            .tint(Color.primary)
            Button("Delete", role: .destructive) {
                calendarStore.deleteEvent(id: event.id)
                onDeleted()
            }
        } header: {
            Label(String(localized: "This event was deleted in \(appName)"), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .textCase(nil)
        }.pixelFormSection()
    }
}
