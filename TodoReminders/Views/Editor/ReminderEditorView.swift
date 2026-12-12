import SwiftUI
import PhotosUI
import UIKit
import CoreLocation

/// "New Reminder" / "Details" sheet, laid out like Android's NewReminderSheet:
///
/// New Reminder: Title card → collapsible "Notes & URL" card → Date & Time card (Date / Time / Urgent,
/// inline calendar & wheel) → Repeat card (when a date is set) → More Options (List, Details).
/// Details (pushed from New Reminder, or the root when editing): Early Reminder → Organization
/// (List, Section, Tags, Subtasks) → Flagged & Priority → Places & People (Location, When Messaging,
/// Add Image). Editing a reminder additionally shows the title/notes/URL and schedule cards on top.
///
/// Edits a local draft and only writes to the store on the checkmark.
struct ReminderEditorView: View {
    enum Mode: Identifiable {
        case new(listId: String?, preset: SmartListKind?)
        case edit(reminderId: String)
        case editSubtask(parentId: String, subtaskId: String)

        var id: String {
            switch self {
            case .new(let listId, let preset): "new-\(listId ?? "")-\(preset?.rawValue ?? "")"
            case .edit(let reminderId): "edit-\(reminderId)"
            case .editSubtask(let parentId, let subtaskId): "edit-subtask-\(parentId)-\(subtaskId)"
            }
        }
    }

    let mode: Mode
    /// Android calendar tap (`viewOnlyUntilEdit`): opens the main page read-only as "Edit Reminder";
    /// the trailing "Edit" button unlocks it and turns into the checkmark.
    let viewOnlyUntilEdit: Bool
    let startOnDetails: Bool

    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Reminder
    @State private var baseline: Reminder
    @State private var listId: String = ""
    @State private var baselineListId: String = ""
    @State private var loaded = false
    @State private var finished = false
    @State private var showDiscardDialog = false
    @State private var locked: Bool
    @State private var pendingWebLinkUrl: String = ""
    @State private var webLinkAlertMessage: String? = nil
    @FocusState private var titleFocused: Bool

    static let timeZoneIdentifiers = TimeZone.knownTimeZoneIdentifiers.sorted {
        ($0 as NSString).lastPathComponent.localizedCaseInsensitiveCompare(($1 as NSString).lastPathComponent) == .orderedAscending
    }

    init(mode: Mode, viewOnlyUntilEdit: Bool = false, startOnDetails: Bool = false) {
        self.mode = mode
        self.viewOnlyUntilEdit = viewOnlyUntilEdit
        self.startOnDetails = startOnDetails
        _locked = State(initialValue: viewOnlyUntilEdit)
        let initial: Reminder
        if case .new(_, let preset) = mode {
            initial = Self.makeDraft(preset: preset)
        } else {
            initial = Reminder(title: "")
        }
        _draft = State(initialValue: initial)
        _baseline = State(initialValue: initial)
    }

    // MARK: - State helpers

    private var isNew: Bool {
        if case .new = mode { return true }
        return false
    }

    private var isSubtask: Bool {
        if case .editSubtask = mode { return true }
        return false
    }

    private var isDirty: Bool { draft != baseline || listId != baselineListId }

    private var canSave: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && store.list(id: listId) != nil
    }

    private var selectedList: ReminderList? { store.list(id: listId) }

    private var reminderExists: Bool {
        switch mode {
        case .new: true
        case .edit(let id): store.reminder(id: id) != nil
        case .editSubtask(let parentId, let subtaskId): store.subtask(id: subtaskId, inParent: parentId) != nil
        }
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            Group {
                if isNew || (viewOnlyUntilEdit && !startOnDetails) {
                    mainBody
                } else if isSubtask {
                    AppForm {
                        Section {
                            TextField("Title", text: $draft.title, axis: .vertical)
                            TextField("Notes", text: $draft.notes, axis: .vertical)
                                .lineLimit(1...8)
                            ReminderWebLinksEditorRows(url: $draft.url, webLinks: $draft.webLinks, pendingUrl: $pendingWebLinkUrl, editable: !locked)
                        }.pixelFormSection()
                        ReminderDetailFields(draft: $draft)
                        ReminderImagesSection(imageUris: $draft.imageUris)
                    }
                    .scrollDismissesKeyboard(.interactively)
                } else {
                    ReminderDetailsPage(draft: $draft, listId: $listId, pendingWebLinkUrl: $pendingWebLinkUrl, showSchedule: true, editable: !locked)
                }
            }
            .disabled(locked)
            .navigationTitle(isNew ? Text("New Reminder") : isSubtask ? Text("Subtask Details") : viewOnlyUntilEdit && !startOnDetails ? Text("Edit Reminder") : Text("Details"))
            .menusPixelPage()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: cancel) {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                    .tint(.primary)
                    .keyboardShortcut(.cancelAction)
                    .discardChangesPopover(isPresented: $showDiscardDialog) {
                        finished = true
                        dismiss()
                    }
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    if locked {
                        Button("Edit") {
                            withAnimation(.snappy) { locked = false }
                        }
                    } else {
                        Button(action: save) {
                            Image(systemName: "checkmark")
                        }
                        #if targetEnvironment(macCatalyst)
                        .keyboardShortcut(.return, modifiers: .command)
                        #endif
                            .appConfirmationButton()
                        .disabled(!canSave)
                        .accessibilityLabel("Done")
                    }
                }
                .pixelHidesGlass()
            }
        }
        .interactiveDismissDisabled(isDirty || !pendingWebLinkUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .alert(webLinkAlertMessage ?? "", isPresented: Binding(
            get: { webLinkAlertMessage != nil },
            set: { if !$0 { webLinkAlertMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        }
        .onAppear(perform: load)
        .onChange(of: listId) { _, newId in
            // Sections belong to a list: drop the section when it is not in the newly chosen list.
            if let sectionId = draft.sectionId,
               !(store.list(id: newId)?.sections.contains(where: { $0.id == sectionId }) ?? false) {
                draft.sectionId = nil
            }
        }
        .onChange(of: reminderExists) { _, exists in
            if !exists && loaded && !finished {
                finished = true
                dismiss()
            }
        }
    }

    // MARK: - New Reminder main page

    private var mainBody: some View {
        AppForm {
            let appleLocked = !isNew && (selectedList?.isAppleReadOnly ?? false)
            if appleLocked {
                AppleReadOnlyBanner()
            }
            Group {
                // 1. Title card
                Section {
                    TextField("Title or Describe Reminder", text: $draft.title, axis: .vertical)
                        .focused($titleFocused)
                }.pixelFormSection()

                // 2. Notes & URL card (one placeholder row that expands into Notes + URL)
                NotesAndURLSection(notes: $draft.notes, url: $draft.url, webLinks: $draft.webLinks, pendingUrl: $pendingWebLinkUrl)

                // 3 + 4. Date & Time card, then Repeat / End Repeat / Early Reminder when a date is set
                ReminderScheduleSections(draft: $draft)
            }
            .disabled(appleLocked)

            // 5. More Options: List card
            Section {
                NavigationLink {
                    ReminderListChooserView(listId: $listId, lists: store.reminderLists.filter { !$0.isAppleReadOnly || $0.id == listId })
                } label: {
                    ListRowLabel(list: selectedList)
                }
            } header: {
                Text("More Options")
            }.pixelFormSection()

            // Details card
            Section {
                NavigationLink {
                    ReminderDetailsPage(draft: $draft, listId: $listId, pendingWebLinkUrl: $pendingWebLinkUrl, showSchedule: false, editable: !appleLocked && !locked)
                } label: {
                    EditorRowLabel("Details", systemImage: "info.circle")
                }
            }.pixelFormSection()
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Actions

    private func load() {
        guard !loaded else { return }
        switch mode {
        case .new(let givenListId, _):
            let lists = store.reminderLists
            let resolved = lists.first(where: { $0.id == givenListId })?.id ?? lists.first?.id ?? ""
            listId = resolved
            baselineListId = resolved
            baseline = draft
            loaded = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { titleFocused = true }
        case .edit(let reminderId):
            guard let ref = store.reminder(id: reminderId) else {
                loaded = true
                finished = true
                dismiss()
                return
            }
            draft = ref.reminder
            baseline = ref.reminder
            listId = ref.listId
            baselineListId = ref.listId
            loaded = true
        case .editSubtask(let parentId, let subtaskId):
            guard let found = store.subtask(id: subtaskId, inParent: parentId) else {
                loaded = true
                finished = true
                dismiss()
                return
            }
            var initial = found.subtask.details ?? Reminder(title: found.subtask.title)
            initial.id = found.subtask.id
            initial.title = found.subtask.title
            initial.completed = found.subtask.completed
            initial.subtasks = []
            draft = initial
            baseline = initial
            listId = found.listId
            baselineListId = found.listId
            loaded = true
        }
    }

    private func cancel() {
        if isDirty || !pendingWebLinkUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showDiscardDialog = true
        } else {
            finished = true
            dismiss()
        }
    }

    private func save() {
        guard canSave else { return }
        let pendingTrimmed = pendingWebLinkUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pendingTrimmed.isEmpty {
            guard let norm = WebLinkHelper.normalize(pendingTrimmed) else {
                webLinkAlertMessage = String(localized: "Enter a valid URL.")
                return
            }
            var current = WebLinkHelper.resolve(url: draft.url, webLinks: draft.webLinks)
            if current.contains(where: { WebLinkHelper.normalize($0.url) == norm }) {
                webLinkAlertMessage = String(localized: "That URL is already added.")
                return
            }
            current.append(ReminderWebLink(url: norm))
            draft.webLinks = current
            draft.url = current.first?.url ?? ""
            pendingWebLinkUrl = ""
        }
        let reminder = normalized()
        switch mode {
        case .new:
            store.addReminder(reminder, to: listId)
        case .edit:
            store.updateReminder(reminder, in: listId)
        case .editSubtask(let parentId, _):
            store.updateSubtaskReminder(reminder, parentId: parentId, in: listId)
        }
        finished = true
        dismiss()
    }

    /// Cleans the draft before it is stored, keeping the date / time / urgent / repeat fields consistent.
    private func normalized() -> Reminder {
        var r = draft
        r.title = r.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLinks = WebLinkHelper.resolve(url: r.url, webLinks: r.webLinks)
        r.webLinks = resolvedLinks
        r.url = resolvedLinks.first?.url ?? ""
        r.tags = r.tags.map { TagsEditorView.clean($0) }.filter { !$0.isEmpty }
        r.subtasks = r.subtasks.compactMap { sub in
            var s = sub
            s.title = s.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.title.isEmpty else { return nil }
            if var detail = s.details {
                detail.id = s.id
                detail.title = s.title
                detail.subtasks = []
                s.details = detail
            }
            return s
        }
        if r.timeZoneId == nil, r.dateEnabled { r.timeZoneId = TimeZone.current.identifier }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = r.timeZone
        if !r.dateEnabled || r.dueAt == nil {
            r.dateEnabled = false
            r.timeEnabled = false
            r.urgent = false
            r.repeatRule = nil
            r.earlyReminderMinutes = nil
            r.dueAt = nil
        } else if !r.timeEnabled {
            // Android keeps the early reminder for date-only reminders (alerts at 9:00 that day).
            if let due = r.dueAt { r.dueAt = cal.startOfDay(for: due) }
            r.urgent = false
        }
        // Covers drafts that start out urgent (new reminder from the Urgent list).
        if r.urgent { UrgentAlarms.requestAuthorizationIfNeeded() }
        if let rule = r.repeatRule, !rule.isActive { r.repeatRule = nil }
        if r.locationEnabled && r.locationPreset == .none { r.locationPreset = .current }
        if r.locationPreset != .custom { r.locationName = "" }
        if !r.whenMessagingEnabled { r.messagingContactName = "" }
        r.messagingContactName = r.messagingContactName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let sectionId = r.sectionId,
           !(store.list(id: listId)?.sections.contains(where: { $0.id == sectionId }) ?? false) {
            r.sectionId = nil
        }
        return r
    }

    private static func makeDraft(preset: SmartListKind?) -> Reminder {
        var r = Reminder(title: "")
        let today = Calendar.current.startOfDay(for: Date())
        switch preset {
        case .today?, .scheduled?:
            r.dateEnabled = true
            r.dueAt = today
        case .flagged?:
            r.flagged = true
        case .urgent?:
            r.urgent = true
            r.dateEnabled = true
            r.timeEnabled = true
            r.dueAt = EditorDates.nextHour(onDayOf: Date())
        case .all?, .completed?, nil:
            break
        }
        return r
    }
}

// MARK: - Details page

/// Android DetailsSubpage. `showSchedule` is true when it is the root page of an existing reminder.
struct ReminderDetailsPage: View {
    @Binding var draft: Reminder
    @Binding var listId: String
    @Binding var pendingWebLinkUrl: String
    let showSchedule: Bool
    var editable: Bool = true
    @EnvironmentObject private var store: ReminderStore

    /// Apple fields locked (read-only Apple list); Chrono's own fields stay editable.
    private var appleLocked: Bool { store.list(id: listId)?.isAppleReadOnly ?? false }

    var body: some View {
        AppForm {
            if appleLocked {
                AppleReadOnlyBanner()
            }
            Group {
                if showSchedule {
                    Section {
                        TextField("Title", text: $draft.title, axis: .vertical)
                        TextField("Notes", text: $draft.notes, axis: .vertical)
                            .lineLimit(1...8)
                        ReminderWebLinksEditorRows(url: $draft.url, webLinks: $draft.webLinks, pendingUrl: $pendingWebLinkUrl, editable: editable && !appleLocked)
                    }.pixelFormSection()
                    ReminderScheduleSections(draft: $draft)
                } else if draft.dateEnabled {
                    Section {
                        EarlyReminderPicker(minutes: $draft.earlyReminderMinutes)
                    }.pixelFormSection()
                }
            }
            .disabled(appleLocked)

            ReminderOrganizationSection(draft: $draft, listId: $listId)
            ReminderFlagPrioritySection(draft: $draft)
            ReminderLocationSection(draft: $draft, showsHeader: true)
                .disabled(appleLocked)
            ReminderMessagingSection(draft: $draft)
            ReminderImagesSection(imageUris: $draft.imageUris)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Details")
        .menusPixelPage(title: "Details")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Detail fields used by the template and subtask editors

/// Schedule, tags, flag / priority, location and messaging — the Details page without List / Section.
struct ReminderDetailFields: View {
    @Binding var draft: Reminder

    init(draft: Binding<Reminder>) {
        self._draft = draft
    }

    var body: some View {
        ReminderScheduleSections(draft: $draft)
        Section {
            TagsRow(tags: $draft.tags)
        } header: {
            Text("Organization")
        }.pixelFormSection()
        ReminderFlagPrioritySection(draft: $draft)
        ReminderLocationSection(draft: $draft, showsHeader: true)
        ReminderMessagingSection(draft: $draft)
    }
}

// MARK: - Notes & URL

private struct NotesAndURLSection: View {
    @Binding var notes: String
    @Binding var url: String
    @Binding var webLinks: [ReminderWebLink]
    @Binding var pendingUrl: String
    @State private var expanded = false
    @FocusState private var focus: Field?

    private enum Field { case notes, url }

    var body: some View {
        Section {
            if expanded || !notes.isEmpty || !url.isEmpty || !webLinks.isEmpty || !pendingUrl.isEmpty {
                TextField("Notes", text: $notes, axis: .vertical)
                    .lineLimit(1...8)
                    .focused($focus, equals: .notes)
                ReminderWebLinksEditorRows(url: $url, webLinks: $webLinks, pendingUrl: $pendingUrl, focus: $focus, field: .url)
            } else {
                Button {
                    withAnimation(.snappy) { expanded = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focus = .notes }
                } label: {
                    Text("Notes & URL")
                        .foregroundStyle(Color(.placeholderText))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }.pixelFormSection()
        .onChange(of: focus) { _, newFocus in
            // Collapse back to the single placeholder row when both fields are empty and unfocused.
            guard newFocus == nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                if focus == nil && notes.isEmpty && url.isEmpty && webLinks.isEmpty && pendingUrl.isEmpty {
                    withAnimation(.snappy) { expanded = false }
                }
            }
        }
    }
}

// MARK: - Date & Time + Repeat

/// Android DateAndTimeSectionCard + RepeatAndEarlySectionCard.
struct ReminderScheduleSections: View {
    @Binding var draft: Reminder
    @State private var showDatePicker = false
    @State private var showTimePicker = false
    @State private var showCustomRepeat = false

    var body: some View {
        dateTimeSection
        if draft.dateEnabled {
            repeatSection
        }
    }

    // MARK: Date & Time card

    private var dateTimeSection: some View {
        Section {
            ToggleRow(
                title: "Date",
                systemImage: "calendar",
                subtitle: draft.dateEnabled ? draft.dueAt.map(EditorFormat.day) : nil,
                isOn: dateOn,
                onTap: {
                    guard draft.dateEnabled else { return }
                    withAnimation {
                        showDatePicker.toggle()
                        showTimePicker = false
                    }
                }
            )
            if draft.dateEnabled && showDatePicker {
                DatePicker("Date", selection: dateValue, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.timeZone, draft.timeZone)
                    .labelsHidden()
            }

            ToggleRow(
                title: "Time",
                systemImage: "clock",
                subtitle: draft.timeEnabled ? draft.dueAt.map { EditorFormat.time($0, in: draft.timeZone) } : nil,
                isOn: timeOn,
                onTap: {
                    guard draft.timeEnabled else { return }
                    withAnimation {
                        showTimePicker.toggle()
                        showDatePicker = false
                    }
                }
            )
            if draft.timeEnabled && showTimePicker {
                DatePicker("Time", selection: timeValue, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .environment(\.timeZone, draft.timeZone)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                NavigationLink {
                    TimeZonePickerView(selection: $draft.timeZoneId)
                } label: {
                    LabeledContent {
                        Text(EditorFormat.timeZoneCity(draft.timeZoneId))
                    } label: {
                        EditorRowLabel("Time Zone", systemImage: "globe")
                    }
                }
            }

            ToggleRow(
                title: "Urgent",
                systemImage: "alarm",
                subtitle: draft.urgent ? String(localized: "Alarm on: \(SystemSettingsLink.runsOnMac ? "Mac" : UIDevice.current.model)") : nil,
                subtitleIsAccent: false,
                isOn: urgentOn
            )
        } header: {
            Text("Date & Time")
        } footer: {
            if draft.urgent {
                Text("Urgent reminders ring as an alarm on iOS 26 or later when allowed; otherwise they use Time Sensitive notifications.")
            } else {
                Text("Mark this reminder as urgent to set an alarm.")
            }
        }.pixelFormSection()
    }

    private var dateOn: Binding<Bool> {
        Binding(
            get: { draft.dateEnabled },
            set: { on in
                withAnimation {
                    if on {
                        draft.dateEnabled = true
                        if draft.dueAt == nil { draft.dueAt = Calendar.current.startOfDay(for: Date()) }
                        clampEndDate()
                        showDatePicker = true
                        showTimePicker = false
                    } else {
                        draft.dateEnabled = false
                        draft.timeEnabled = false
                        draft.urgent = false
                        draft.repeatRule = nil
                        draft.earlyReminderMinutes = nil
                        showDatePicker = false
                        showTimePicker = false
                    }
                }
            }
        )
    }

    private var timeOn: Binding<Bool> {
        Binding(
            get: { draft.timeEnabled },
            set: { on in
                withAnimation {
                    if on {
                        enableTime()
                        showTimePicker = true
                        showDatePicker = false
                    } else {
                        draft.timeEnabled = false
                        draft.urgent = false
                        var cal = Calendar(identifier: .gregorian)
                        cal.timeZone = draft.timeZone
                        if let due = draft.dueAt { draft.dueAt = cal.startOfDay(for: due) }
                        showTimePicker = false
                    }
                }
            }
        )
    }

    /// Android: switching Urgent on also turns on date + time and collapses both pickers.
    private var urgentOn: Binding<Bool> {
        Binding(
            get: { draft.urgent },
            set: { on in
                withAnimation {
                    if on {
                        UrgentAlarms.requestAuthorizationIfNeeded()
                        enableTime()
                        showDatePicker = false
                        showTimePicker = false
                    }
                    draft.urgent = on
                }
            }
        )
    }

    /// Turns on date + time; keeps the chosen day and uses the next whole hour.
    private func enableTime() {
        guard !draft.timeEnabled else { return }
        let day = (draft.dateEnabled ? draft.dueAt : nil) ?? Date()
        draft.dateEnabled = true
        draft.timeEnabled = true
        draft.dueAt = EditorDates.nextHour(onDayOf: day)
    }

    private var dateValue: Binding<Date> {
        Binding(
            get: { draft.dueAt ?? Calendar.current.startOfDay(for: Date()) },
            set: { newDate in
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = draft.timeZone
                if draft.timeEnabled, let old = draft.dueAt {
                    let t = cal.dateComponents([.hour, .minute], from: old)
                    draft.dueAt = cal.date(bySettingHour: t.hour ?? 9, minute: t.minute ?? 0, second: 0, of: newDate) ?? newDate
                } else {
                    draft.dueAt = cal.startOfDay(for: newDate)
                }
                clampEndDate()
            }
        )
    }

    private var timeValue: Binding<Date> {
        Binding(
            get: { draft.dueAt ?? Date() },
            set: { newTime in
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = draft.timeZone
                let base = draft.dueAt ?? newTime
                let t = cal.dateComponents([.hour, .minute], from: newTime)
                draft.dueAt = cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0, second: 0, of: base) ?? newTime
            }
        )
    }

    /// The repeat end date never lies before the start date.
    private func clampEndDate() {
        guard var rule = draft.repeatRule, let endDay = rule.endDateEpochDay, let due = draft.dueAt else { return }
        let startDay = EpochDay.from(due)
        if endDay < startDay {
            rule.endDateEpochDay = startDay
            draft.repeatRule = rule
        }
    }

    // MARK: Repeat card

    private var currentPreset: RepeatPreset {
        guard let rule = draft.repeatRule, rule.isActive else { return .never }
        return rule.preset
    }

    private var repeatSection: some View {
        Section {
            Picker(selection: presetBinding) {
                Section {
                    ForEach(RepeatPreset.allCases.filter { $0 != .custom }) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                Section {
                    Text(RepeatPreset.custom.title).tag(RepeatPreset.custom)
                }
            } label: {
                EditorRowLabel("Repeat", systemImage: "repeat")
            }
            .pickerStyle(.menu)

            if currentPreset == .custom, let rule = draft.repeatRule {
                Button {
                    showCustomRepeat = true
                } label: {
                    HStack {
                        Text(RepeatEngine.summary(rule))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if currentPreset != .never {
                Picker(selection: endTypeBinding) {
                    Text("Never").tag(RepeatEndType.never)
                    Text("On Date").tag(RepeatEndType.onDate)
                } label: {
                    EditorRowLabel("End Repeat", systemImage: "calendar.badge.checkmark")
                }
                .pickerStyle(.menu)

                if draft.repeatRule?.endType == .onDate {
                    DatePicker(
                        "End Date",
                        selection: endDateBinding,
                        in: Calendar.current.startOfDay(for: draft.dueAt ?? Date())...,
                        displayedComponents: .date
                    )
                }
            }

            EarlyReminderPicker(minutes: $draft.earlyReminderMinutes)
        }.pixelFormSection()
        .sheet(isPresented: $showCustomRepeat) {
            NavigationStack {
                CustomRepeatView(rule: $draft.repeatRule, startDate: draft.dueAt ?? Date())
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button { showCustomRepeat = false } label: { Image(systemName: "checkmark") }
                                .appConfirmationButton()
                                .accessibilityLabel("Done")
                        }
                        .pixelHidesGlass()
                    }
            }
            .appStores()
        }
    }

    /// Picking "Custom" opens the custom repeat sheet instead of changing the rule directly.
    private var presetBinding: Binding<RepeatPreset> {
        Binding(
            get: { currentPreset },
            set: { preset in
                switch preset {
                case .custom:
                    showCustomRepeat = true
                case .never:
                    withAnimation { draft.repeatRule = nil }
                default:
                    var next = ReminderRepeatRule()
                    next.preset = preset
                    if let old = draft.repeatRule {
                        next.endType = old.endType
                        next.endDateEpochDay = old.endDateEpochDay
                    }
                    withAnimation { draft.repeatRule = next }
                }
            }
        )
    }

    private var endTypeBinding: Binding<RepeatEndType> {
        Binding(
            get: { draft.repeatRule?.endType ?? .never },
            set: { newType in
                guard var rule = draft.repeatRule else { return }
                rule.endType = newType
                if newType == .onDate {
                    if rule.endDateEpochDay == nil {
                        let start = draft.dueAt ?? Date()
                        let end = Calendar.current.date(byAdding: .month, value: 1, to: start) ?? start
                        rule.endDateEpochDay = EpochDay.from(end)
                    }
                } else {
                    rule.endDateEpochDay = nil
                }
                withAnimation { draft.repeatRule = rule }
            }
        )
    }

    private var endDateBinding: Binding<Date> {
        Binding(
            get: {
                if let day = draft.repeatRule?.endDateEpochDay { return EpochDay.date(day) }
                return draft.dueAt ?? Date()
            },
            set: { newDate in
                guard var rule = draft.repeatRule else { return }
                rule.endDateEpochDay = EpochDay.from(newDate)
                draft.repeatRule = rule
            }
        )
    }
}

private struct EarlyReminderPicker: View {
    @Binding var minutes: Int?

    var body: some View {
        Picker(selection: $minutes) {
            ForEach(EarlyReminder.options, id: \.self) { option in
                Text(EarlyReminder.label(option)).tag(option)
            }
        } label: {
            EditorRowLabel("Early Reminder", systemImage: "bell")
        }
        .pickerStyle(.menu)
    }
}

// MARK: - Organization (List, Section, Tags, Subtasks)

private struct ReminderOrganizationSection: View {
    @Binding var draft: Reminder
    @Binding var listId: String
    @EnvironmentObject private var store: ReminderStore

    private var list: ReminderList? { store.list(id: listId) }

    private var sectionName: String {
        if let id = draft.sectionId, let section = list?.sections.first(where: { $0.id == id }) {
            return section.title
        }
        return String(localized: "Others")
    }

    var body: some View {
        Section {
            NavigationLink {
                ReminderListChooserView(listId: $listId, lists: store.reminderLists.filter { !$0.isAppleReadOnly || $0.id == listId })
            } label: {
                ListRowLabel(list: list)
            }
            .disabled(list?.isAppleReadOnly ?? false)

            NavigationLink {
                SectionChooserView(sections: list?.sections ?? [], selection: $draft.sectionId)
            } label: {
                LabeledContent {
                    Text(sectionName).lineLimit(1)
                } label: {
                    EditorRowLabel("Section", systemImage: "rectangle.split.1x2")
                }
            }

            TagsRow(tags: $draft.tags)

            NavigationLink {
                AppForm {
                    SubtasksSection(subtasks: $draft.subtasks)
                }
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle("Subtasks")
                .menusPixelPage(title: "Subtasks")
                .navigationBarTitleDisplayMode(.inline)
            } label: {
                LabeledContent {
                    Text("\(draft.subtasks.count)")
                } label: {
                    EditorRowLabel("Subtasks", systemImage: "list.bullet.indent")
                }
            }
        } header: {
            Text("Organization")
        }.pixelFormSection()
    }
}

private struct TagsRow: View {
    @Binding var tags: [String]

    var body: some View {
        NavigationLink {
            TagsEditorView(tags: $tags)
        } label: {
            LabeledContent {
                if !tags.isEmpty {
                    Text(tags.map { "#" + $0 }.joined(separator: " "))
                        .lineLimit(1)
                }
            } label: {
                EditorRowLabel("Tags", systemImage: "number")
            }
        }
    }
}

// MARK: - Flagged & Priority

private struct ReminderFlagPrioritySection: View {
    @Binding var draft: Reminder

    var body: some View {
        Section {
            ToggleRow(title: "Starred", systemImage: "star", isOn: $draft.flagged)

            Picker(selection: $draft.priority) {
                ForEach(ReminderPriority.allCases) { p in
                    Text(p.title).tag(p.rawValue)
                }
            } label: {
                EditorRowLabel("Priority", systemImage: "exclamationmark")
            }
            .pickerStyle(.menu)
        }.pixelFormSection()
    }
}

// MARK: - Places & People

private struct ReminderLocationSection: View {
    @Binding var draft: Reminder
    let showsHeader: Bool
    @State private var locating = false

    private static let presets: [ReminderLocationPreset] = [.current, .home, .gettingIn, .gettingOut, .custom]

    var body: some View {
        Section {
            ToggleRow(title: "Location", systemImage: "location", isOn: locationOn)
            if draft.locationEnabled {
                presetCircles
                if draft.locationPreset == .custom {
                    HStack {
                        TextField("Custom Location", text: $draft.locationName)
                            .onChange(of: draft.locationName) { _, _ in
                                draft.locationLatitude = nil
                                draft.locationLongitude = nil
                            }
                        locateButton
                    }
                } else if draft.locationPreset == .current || draft.locationPreset == .home {
                    HStack {
                        if let lat = draft.locationLatitude, let lon = draft.locationLongitude {
                            Text(String(format: "%.4f, %.4f", lat, lon))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Coordinates not resolved")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        locateButton
                    }
                }
                Picker(selection: $draft.locationTrigger) {
                    ForEach(LocationTriggerType.allCases, id: \.self) { trigger in
                        Text(trigger.title).tag(trigger)
                    }
                } label: {
                    EditorRowLabel(verbatim: locationName, systemImage: "mappin.and.ellipse")
                }
                .pickerStyle(.menu)
            }
        } header: {
            if showsHeader { Text("Places & People") }
        } footer: {
            if draft.locationEnabled {
                if draft.locationLatitude != nil && draft.locationLongitude != nil {
                    Text("Geofence alert enabled for arrival or departure.")
                } else if draft.locationPreset == .gettingIn || draft.locationPreset == .gettingOut {
                    Text("Car-connection location alerts are saved for reference.")
                } else {
                    Text("Tap Locate to resolve coordinates for arrival or departure alerts.")
                }
            }
        }.pixelFormSection()
    }

    @ViewBuilder
    private var locateButton: some View {
        if locating {
            ProgressView()
                .controlSize(.small)
        } else {
            Button("Locate") {
                Task { await resolveLocation() }
            }
            .font(.subheadline.weight(.medium))
            .disabled(draft.locationPreset == .custom && draft.locationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @MainActor
    private func resolveLocation() async {
        locating = true
        defer { locating = false }
        let coord: CLLocationCoordinate2D?
        if draft.locationPreset == .custom {
            let query = draft.locationName.trimmingCharacters(in: .whitespacesAndNewlines)
            coord = query.isEmpty ? nil : await LocationAlertService.shared.geocode(address: query)
        } else {
            coord = await LocationAlertService.shared.requestCurrentCoordinate()
        }
        if let coord {
            draft.locationLatitude = coord.latitude
            draft.locationLongitude = coord.longitude
        }
    }

    private var presetCircles: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Self.presets, id: \.self) { preset in
                    let selected = draft.locationPreset == preset
                    Button {
                        withAnimation(.snappy) {
                            if draft.locationPreset != preset {
                                draft.locationLatitude = nil
                                draft.locationLongitude = nil
                            }
                            draft.locationPreset = preset
                        }
                        if preset == .current {
                            Task { await resolveLocation() }
                        }
                    } label: {
                        VStack(spacing: 6) {
                            Circle()
                                .fill(circleColor(preset, selected: selected))
                                .frame(width: 56, height: 56)
                                .overlay {
                                    Image(systemName: symbol(preset))
                                        .font(.system(size: 22, weight: .semibold))
                                        .foregroundStyle(iconColor(preset, selected: selected))
                                }
                            Text(shortTitle(preset))
                                .font(.caption.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .pixelAwareBackground(selected ? Color.blue : Color.clear, in: Capsule())
                        }
                        .frame(minWidth: 64)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(preset.title))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func symbol(_ preset: ReminderLocationPreset) -> String {
        switch preset {
        case .current: "location.fill"
        case .home: "house.fill"
        case .gettingIn, .gettingOut: "car.fill"
        case .custom, .none: "ellipsis"
        }
    }

    private func shortTitle(_ preset: ReminderLocationPreset) -> String {
        switch preset {
        case .current: String(localized: "Current")
        case .home: String(localized: "Home")
        case .gettingIn: String(localized: "Getting In")
        case .gettingOut: String(localized: "Getting Out")
        case .custom, .none: String(localized: "Custom")
        }
    }

    private func circleColor(_ preset: ReminderLocationPreset, selected: Bool) -> Color {
        if selected { return preset == .home ? Color(argb: 0xFF32ADE6) : .blue }
        if preset == .gettingIn || preset == .gettingOut { return .blue }
        return Color(.systemGray4)
    }

    private func iconColor(_ preset: ReminderLocationPreset, selected: Bool) -> Color {
        selected || preset == .gettingIn || preset == .gettingOut ? .white : .primary
    }

    private var locationName: String {
        if draft.locationPreset == .custom {
            let trimmed = draft.locationName.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? ReminderLocationPreset.custom.title : trimmed
        }
        return draft.locationPreset == .none ? ReminderLocationPreset.current.title : draft.locationPreset.title
    }

    private var locationOn: Binding<Bool> {
        Binding(
            get: { draft.locationEnabled },
            set: { on in
                withAnimation {
                    draft.locationEnabled = on
                    if on && draft.locationPreset == .none { draft.locationPreset = .current }
                    if !on {
                        draft.locationLatitude = nil
                        draft.locationLongitude = nil
                    }
                }
                if on && draft.locationPreset == .current && draft.locationLatitude == nil {
                    Task { await resolveLocation() }
                }
            }
        )
    }
}

private struct ReminderMessagingSection: View {
    @Binding var draft: Reminder

    var body: some View {
        Section {
            ToggleRow(title: "When Messaging", systemImage: "message", isOn: messagingOn)
            if draft.whenMessagingEnabled {
                NavigationLink {
                    ContactNameView(name: $draft.messagingContactName)
                } label: {
                    HStack(spacing: 12) {
                        RowGlyph(systemImage: "person.crop.circle")
                        if draft.messagingContactName.trimmingCharacters(in: .whitespaces).isEmpty {
                            Text("Select Contact...")
                        } else {
                            Text(draft.messagingContactName)
                                .foregroundStyle(Color.blue)
                                .lineLimit(1)
                        }
                    }
                }
            }
        } footer: {
            if draft.whenMessagingEnabled {
                Text("Messaging alerts are not available on this device. The contact name is saved for reference.")
            }
        }.pixelFormSection()
    }

    private var messagingOn: Binding<Bool> {
        Binding(
            get: { draft.whenMessagingEnabled },
            set: { on in withAnimation { draft.whenMessagingEnabled = on } }
        )
    }
}

/// Photo picker and thumbnail strip for reminders and calendar events.
struct ReminderImagesSection: View {
    @Binding var imageUris: [String]
    let allowsEditing: Bool
    let onImportingChanged: (Bool) -> Void
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var photoError = false
    @State private var previewImage: ImagePreview?

    init(imageUris: Binding<[String]>, allowsEditing: Bool = true, onImportingChanged: @escaping (Bool) -> Void = { _ in }) {
        self._imageUris = imageUris
        self.allowsEditing = allowsEditing
        self.onImportingChanged = onImportingChanged
    }

    var body: some View {
        Section {
            if allowsEditing {
                PhotosPicker(selection: $selectedPhotos, maxSelectionCount: 5, matching: .images) {
                    HStack(spacing: 12) {
                        RowGlyph(systemImage: "photo")
                        Text("Add Image...")
                            .foregroundStyle(Color.primary)
                        if importing {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(importing)
            }

            if !imageUris.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(imageUris, id: \.self) { uri in
                            thumbnail(uri)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }.pixelFormSection()
        .onChange(of: selectedPhotos) { _, items in
            guard !items.isEmpty else { return }
            importing = true
            onImportingChanged(true)
            Task {
                var failed = false
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), UIImage(data: data) != nil,
                       let uris = try? ReminderAttachments.save([data]) {
                        for uri in uris where !imageUris.contains(uri) { imageUris.append(uri) }
                    } else {
                        failed = true
                    }
                }
                selectedPhotos = []
                importing = false
                onImportingChanged(false)
                if failed { photoError = true }
            }
        }
        .alert("Unable to Add Photos", isPresented: $photoError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Some photos could not be loaded or saved. Please try again.")
        }
        .sheet(item: $previewImage) { preview in
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                Image(uiImage: preview.image).resizable().scaledToFit()
                    .padding(24)
                Button { previewImage = nil } label: {
                    Image(systemName: "xmark.circle.fill").font(.largeTitle).foregroundStyle(.white)
                }
                .padding(24)
                .accessibilityLabel("Close")
            }
            .appStores()
        }
    }

    private func thumbnail(_ uri: String) -> some View {
        let image = ReminderAttachments.image(for: uri)
        return ZStack(alignment: .topTrailing) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo.badge.exclamationmark")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(.secondarySystemFill))
                }
            }
            .frame(width: 88, height: 68)
            .pixelAwareClip(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onTapGesture { previewImage = image.map(ImagePreview.init) }
            .accessibilityLabel("Preview Photo")

            if allowsEditing {
                Button {
                    withAnimation { imageUris.removeAll { $0 == uri } }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.65))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove Photo")
                .padding(4)
            }
        }
    }
}

// MARK: - Subtasks

struct SubtasksSection: View {
    @Binding var subtasks: [ReminderSubtask]
    @FocusState var focusedId: String?

    init(subtasks: Binding<[ReminderSubtask]>) {
        self._subtasks = subtasks
    }

    var body: some View {
        Section("Subtasks") {
            ForEach($subtasks) { $subtask in
                NavigationLink {
                    SubtaskDetailEditor(subtask: $subtask)
                } label: {
                    HStack(spacing: 12) {
                        Button {
                            $subtask.completed.wrappedValue.toggle()
                        } label: {
                            Image(systemName: subtask.completed ? "largecircle.fill.circle" : "circle")
                                .font(.title3)
                                .foregroundStyle(subtask.completed ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(subtask.completed ? Text("Mark as Incomplete") : Text("Mark as Completed"))

                        TextField("Subtask", text: $subtask.title, axis: .vertical)
                            .focused($focusedId, equals: subtask.id)
                            .foregroundStyle(subtask.completed ? Color.secondary : Color.primary)
                    }
                }
                .buttonStyle(.plain)
            }
            .onDelete { offsets in
                subtasks.remove(atOffsets: offsets)
            }
            .onMove { source, destination in
                subtasks.move(fromOffsets: source, toOffset: destination)
            }

            Button {
                let subtask = ReminderSubtask(title: "")
                subtasks.append(subtask)
                DispatchQueue.main.async { focusedId = subtask.id }
            } label: {
                Label("Add Subtask", systemImage: "plus.circle.fill")
            }
        }.pixelFormSection()
    }
}

// MARK: - Full subtask detail editor

private struct SubtaskDetailEditor: View {
    @Binding var subtask: ReminderSubtask

    private var details: Binding<Reminder> {
        Binding(get: { subtask.details ?? Reminder(title: subtask.title) }, set: { subtask.details = $0 })
    }
    private var photos: Binding<[String]> {
        Binding(get: { subtask.details?.imageUris ?? [] }, set: { uris in
            var detail = subtask.details ?? Reminder(title: subtask.title)
            detail.imageUris = uris
            subtask.details = detail
        })
    }

    var body: some View {
        AppForm {
            Section { TextField("Subtask", text: $subtask.title, axis: .vertical) }.pixelFormSection()
            ReminderDetailFields(draft: details)
            ReminderImagesSection(imageUris: photos)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Subtask Details")
        .menusPixelPage(title: "Subtask Details")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Choosers

private struct ReminderListChooserView: View {
    @Binding var listId: String
    let lists: [ReminderList]
    @Environment(\.dismiss) var dismiss

    init(listId: Binding<String>, lists: [ReminderList]) {
        self._listId = listId
        self.lists = lists
    }

    var body: some View {
        AppForm {
            Section {
                ForEach(lists) { list in
                    Button {
                        listId = list.id
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            ListBadge(list: list)
                            Text(list.name)
                                .foregroundStyle(Color.primary)
                            Spacer()
                            if list.id == listId {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                }
            }.pixelFormSection()
        }
        .navigationTitle("List")
        .menusPixelPage(title: "List")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SectionChooserView: View {
    let sections: [ListSection]
    @Binding var selection: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AppForm {
            Section {
                row(id: nil, title: String(localized: "Others"))
                ForEach(sections) { section in
                    row(id: section.id, title: section.title)
                }
            }.pixelFormSection()
        }
        .navigationTitle("Section")
        .menusPixelPage(title: "Section")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(id: String?, title: String) -> some View {
        Button {
            selection = id
            dismiss()
        } label: {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                if selection == id {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
    }
}

private struct TimeZonePickerView: View {
    @Binding var selection: String?
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [String] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return ReminderEditorView.timeZoneIdentifiers }
        return ReminderEditorView.timeZoneIdentifiers.filter {
            $0.replacingOccurrences(of: "_", with: " ").localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        List {
            if query.isEmpty {
                row(id: nil, title: String(localized: "Current Time Zone"))
            }
            ForEach(filtered, id: \.self) { id in
                row(id: id, title: EditorFormat.timeZoneCity(id), detail: id.replacingOccurrences(of: "_", with: " "))
            }
        }
        .searchable(text: $query)
        .navigationTitle("Time Zone")
        .menusPixelPage(title: "Time Zone")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(id: String?, title: String, detail: String? = nil) -> some View {
        Button {
            selection = id
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.primary)
                    if let detail {
                        Text(detail).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if selection == id {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
    }
}

private struct ContactNameView: View {
    @Binding var name: String
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        AppForm {
            Section {
                TextField("Contact Name", text: $name)
                    .textContentType(.name)
                    .submitLabel(.done)
                    .focused($focused)
                    .onSubmit { dismiss() }
            }.pixelFormSection()
        }
        .navigationTitle("Contacts")
        .menusPixelPage(title: "Contacts")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { focused = true }
    }
}

// MARK: - Row building blocks

/// Monochrome leading glyph, as in Android's reminder sheet rows.
private struct RowGlyph: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17))
            .foregroundStyle(.secondary)
            .frame(width: 26)
            .accessibilityHidden(true)
    }
}

private struct EditorRowLabel: View {
    private let title: Text
    let systemImage: String

    init(_ title: LocalizedStringKey, systemImage: String) {
        self.title = Text(title)
        self.systemImage = systemImage
    }

    init(verbatim: String, systemImage: String) {
        self.title = Text(verbatim)
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 12) {
            RowGlyph(systemImage: systemImage)
            title.foregroundStyle(Color.primary)
        }
    }
}

private struct ListBadge: View {
    let list: ReminderList?

    var body: some View {
        Image(systemName: list?.icon ?? "list.bullet")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(list?.color ?? Color.orange, in: Circle())
            .accessibilityHidden(true)
    }
}

/// "List" row: colored list badge, the label, then the list name.
private struct ListRowLabel: View {
    let list: ReminderList?

    var body: some View {
        LabeledContent {
            Text(list?.name ?? String(localized: "Reminders"))
                .lineLimit(1)
        } label: {
            HStack(spacing: 12) {
                ListBadge(list: list)
                Text("List").foregroundStyle(Color.primary)
            }
        }
    }
}

/// Glyph + title (+ blue subtitle) + switch. Tapping the row (not the switch) runs `onTap`.
private struct ToggleRow: View {
    let title: LocalizedStringKey
    let systemImage: String
    var subtitle: String? = nil
    var subtitleIsAccent: Bool = true
    @Binding var isOn: Bool
    var onTap: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            RowGlyph(systemImage: systemImage)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(subtitleIsAccent ? Color.blue : Color.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Toggle(isOn: $isOn) { Text(title) }
                .labelsHidden()
        }
        .contentShape(Rectangle())
        .onTapGesture { onTap?() }
    }
}

// MARK: - Date helpers

private enum EditorFormat {
    static func day(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return String(localized: "Today") }
        if cal.isDateInTomorrow(date) { return String(localized: "Tomorrow") }
        if cal.isDateInYesterday(date) { return String(localized: "Yesterday") }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }

    static func time(_ date: Date, in zone: TimeZone = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = zone
        return date.formatted(style)
    }

    /// City part of a zone id ("Asia/Shanghai" → "Shanghai"); nil means the device's zone.
    static func timeZoneCity(_ identifier: String?) -> String {
        let id = identifier ?? TimeZone.current.identifier
        return (id as NSString).lastPathComponent.replacingOccurrences(of: "_", with: " ")
    }
}

private enum EditorDates {
    /// The next whole hour of today, placed on `day` (clamped to 23:00).
    static func nextHour(onDayOf day: Date, now: Date = Date()) -> Date {
        let cal = Calendar.current
        let hour = min(cal.component(.hour, from: now) + 1, 23)
        return cal.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
    }
}

/// java.time epochDay <-> local calendar date.
private enum EpochDay {
    private static var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        return c
    }

    private static var local: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    static func from(_ date: Date) -> Int64 {
        let comps = local.dateComponents([.year, .month, .day], from: date)
        let midnightUTC = utc.date(from: comps) ?? date
        return Int64((midnightUTC.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    static func date(_ epochDay: Int64) -> Date {
        let utcDate = Date(timeIntervalSince1970: TimeInterval(epochDay) * 86_400)
        let comps = utc.dateComponents([.year, .month, .day], from: utcDate)
        return local.date(from: comps) ?? utcDate
    }
}

// MARK: - Camera and full-screen preview

struct ImagePreview: Identifiable {
    let image: UIImage
    var id: ObjectIdentifier { ObjectIdentifier(image) }
}

struct CameraCaptureView: UIViewControllerRepresentable {
    let completion: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.mediaTypes = ["public.image"]
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(completion) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let completion: (UIImage?) -> Void
        init(_ completion: @escaping (UIImage?) -> Void) { self.completion = completion }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            completion(info[.editedImage] as? UIImage ?? info[.originalImage] as? UIImage)
            picker.dismiss(animated: true)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { completion(nil); picker.dismiss(animated: true) }
    }
}

// MARK: - Previews

#Preview("New Reminder") {
    ReminderEditorView(mode: .new(listId: nil, preset: nil))
        .environmentObject(ReminderStore())
}

#Preview("New Urgent") {
    ReminderEditorView(mode: .new(listId: nil, preset: .urgent))
        .environmentObject(ReminderStore())
}
