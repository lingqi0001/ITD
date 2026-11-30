import SwiftUI
import PhotosUI
import UIKit

/// Apple Reminders style "New Reminder" / "Details" sheet. Self-contained: owns its NavigationStack,
/// edits a local draft and only writes to the store on Add / Done.
struct ReminderEditorView: View {
    enum Mode: Identifiable {
        case new(listId: String?, preset: SmartListKind?)
        case edit(reminderId: String)

        var id: String {
            switch self {
            case .new(let listId, let preset): "new-\(listId ?? "")-\(preset?.rawValue ?? "")"
            case .edit(let reminderId): "edit-\(reminderId)"
            }
        }
    }

    let mode: Mode

    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Reminder
    @State private var baseline: Reminder
    @State private var listId: String = ""
    @State private var baselineListId: String = ""
    @State private var loaded = false
    @State private var finished = false
    @State private var showDiscardDialog = false
    @State private var showDeleteDialog = false
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var pendingPhotos: [Data] = []
    @State private var importingPhotos = false
    @State private var photoError = false
    @State private var showCamera = false
    @State private var previewImage: ImagePreview?
    private static let timeZoneIdentifiers = TimeZone.knownTimeZoneIdentifiers.sorted {
        ($0 as NSString).lastPathComponent.localizedCaseInsensitiveCompare(($1 as NSString).lastPathComponent) == .orderedAscending
    }
    @FocusState private var titleFocused: Bool

    init(mode: Mode) {
        self.mode = mode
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

    private var isDirty: Bool { draft != baseline || listId != baselineListId || !pendingPhotos.isEmpty }

    private var canSave: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && store.list(id: listId) != nil && !importingPhotos
    }

    private var selectedList: ReminderList? { store.list(id: listId) }

    private var reminderExists: Bool {
        if case .edit(let id) = mode { return store.reminder(id: id) != nil }
        return true
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            Form {
                textSection

                if isNew {
                    detailsLinkSection
                } else {
                    ReminderDetailFields(draft: $draft)
                }

                organizationSection
                photosSection
                SubtasksSection(subtasks: $draft.subtasks)

                if !isNew {
                    deleteSection
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(isNew ? Text("New Reminder") : Text("Details"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: cancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: save) {
                        isNew ? Text("Add") : Text("Done")
                    }
                    .bold()
                    .disabled(!canSave)
                }
            }
            .confirmationDialog("Discard Changes?", isPresented: $showDiscardDialog, titleVisibility: .hidden) {
                Button("Discard Changes", role: .destructive) {
                    finished = true
                    dismiss()
                }
                Button("Keep Editing", role: .cancel) {}
            }
            .alert("Unable to Add Photos", isPresented: $photoError) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("Some photos could not be loaded or saved. Please try again.")
            }
        }
        .interactiveDismissDisabled(isDirty)
        .sheet(isPresented: $showCamera) {
            CameraCaptureView { image in
                showCamera = false
                guard let data = image?.jpegData(compressionQuality: 0.9) else { photoError = true; return }
                pendingPhotos.append(data)
            }
            .ignoresSafeArea()
        }
        .sheet(item: $previewImage) { preview in
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                Image(uiImage: preview.image).resizable().scaledToFit()
                    .padding(24)
                Button { previewImage = nil } label: {
                    Image(systemName: "xmark.circle.fill").font(.largeTitle).foregroundStyle(.white)
                }.padding(24)
            }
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

    // MARK: - Sections

    private var photosSection: some View {
        Section("Images") {
            PhotosPicker(selection: $selectedPhotos, maxSelectionCount: 10, matching: .images) {
                Label("Add Photos", systemImage: "photo.badge.plus")
            }
            Button { showCamera = true } label: {
                Label("Take Photo", systemImage: "camera")
            }
            .disabled(importingPhotos)
            .onChange(of: selectedPhotos) { _, items in
                guard !items.isEmpty else { return }
                importingPhotos = true
                Task {
                    var failed = false
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self), UIImage(data: data) != nil {
                            pendingPhotos.append(data)
                        } else { failed = true }
                    }
                    selectedPhotos = []
                    importingPhotos = false
                    if failed { photoError = true }
                }
            }
            if importingPhotos { ProgressView() }
            if !draft.imageUris.isEmpty || !pendingPhotos.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(Array(draft.imageUris.enumerated()), id: \.offset) { entry in
                            photoTile(ReminderAttachments.image(for: entry.element)) {
                                draft.imageUris.remove(at: entry.offset)
                            } preview: {
                                previewImage = ReminderAttachments.image(for: entry.element).map(ImagePreview.init)
                            }
                        }
                        ForEach(pendingPhotos.indices, id: \.self) { index in
                            photoTile(UIImage(data: pendingPhotos[index])) {
                                pendingPhotos.remove(at: index)
                            } preview: {
                                previewImage = UIImage(data: pendingPhotos[index]).map(ImagePreview.init)
                            }
                        }
                    }.padding(.vertical, 4)
                }
            }
        }
    }

    private func photoTile(_ image: UIImage?, remove: @escaping () -> Void, preview: @escaping () -> Void) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo.badge.exclamationmark")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(.secondarySystemFill))
                }
            }
            .frame(width: 88, height: 88).clipped()
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .onTapGesture { preview() }
            .accessibilityLabel("Preview Photo")
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.65))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Remove Photo")
            .padding(4)
        }
    }

    private var textSection: some View {
        Section {
            TextField("Title", text: $draft.title, axis: .vertical)
                .font(.body.weight(.medium))
                .focused($titleFocused)
            TextField("Notes", text: $draft.notes, axis: .vertical)
                .lineLimit(1...8)
            TextField("URL", text: $draft.url)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    private var detailsLinkSection: some View {
        Section {
            NavigationLink {
                Form {
                    ReminderDetailFields(draft: $draft)
                }
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle("Details")
                .navigationBarTitleDisplayMode(.inline)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Details")
                    if let summary = detailsSummary {
                        Text(summary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
        }
    }

    private var organizationSection: some View {
        Section {
            NavigationLink {
                ReminderListChooserView(listId: $listId, lists: store.reminderLists)
            } label: {
                LabeledContent {
                    if let list = selectedList {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(list.color)
                                .frame(width: 10, height: 10)
                            Text(list.name)
                        }
                    }
                } label: {
                    Label {
                        Text("List")
                    } icon: {
                        SettingIcon(systemName: selectedList?.icon ?? "list.bullet", color: selectedList?.color ?? .gray)
                    }
                }
            }

            if let list = selectedList, !list.sections.isEmpty {
                Picker(selection: $draft.sectionId) {
                    Text("None").tag(String?.none)
                    ForEach(list.sections) { section in
                        Text(section.title).tag(Optional(section.id))
                    }
                } label: {
                    Label {
                        Text("Section")
                    } icon: {
                        SettingIcon(systemName: "rectangle.split.1x2.fill", color: .gray)
                    }
                }
                .pickerStyle(.menu)
            }
        }
    }

    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                showDeleteDialog = true
            } label: {
                Text("Delete Reminder")
                    .frame(maxWidth: .infinity)
            }
            .confirmationDialog("Delete Reminder?", isPresented: $showDeleteDialog, titleVisibility: .visible) {
                Button("Delete Reminder", role: .destructive, action: delete)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This reminder will be deleted.")
            }
        }
    }

    /// One-line summary under the "Details" row (new mode).
    private var detailsSummary: String? {
        var parts: [String] = []
        if draft.dateEnabled, let due = draft.dueAt {
            var text = EditorFormat.day(due)
            if draft.timeEnabled { text += ", " + EditorFormat.time(due) }
            parts.append(text)
        }
        if draft.urgent { parts.append(String(localized: "Urgent")) }
        if let rule = draft.repeatRule, rule.isActive { parts.append(RepeatEngine.summary(rule)) }
        if !draft.tags.isEmpty { parts.append(draft.tags.map { "#" + $0 }.joined(separator: " ")) }
        if draft.locationEnabled { parts.append(String(localized: "Location")) }
        if draft.whenMessagingEnabled { parts.append(String(localized: "When Messaging")) }
        if draft.flagged { parts.append(String(localized: "Flagged")) }
        if draft.priorityLevel != .none { parts.append(draft.priorityLevel.title) }
        let subtasks = draft.subtasks.filter { !$0.title.trimmingCharacters(in: .whitespaces).isEmpty }.count
        if subtasks > 0 { parts.append(String(localized: "\(subtasks) subtasks")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { titleFocused = true }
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
        }
    }

    private func cancel() {
        if isDirty {
            showDiscardDialog = true
        } else {
            finished = true
            dismiss()
        }
    }

    private func save() {
        guard canSave else { return }
        var reminder = normalized()
        do {
            reminder.imageUris.append(contentsOf: try ReminderAttachments.save(pendingPhotos))
        } catch {
            photoError = true
            return
        }
        switch mode {
        case .new:
            store.addReminder(reminder, to: listId)
        case .edit:
            store.updateReminder(reminder, in: listId)
        }
        finished = true
        dismiss()
    }

    private func delete() {
        guard case .edit(let reminderId) = mode else { return }
        finished = true
        store.deleteReminder(reminderId)
        dismiss()
    }

    /// Cleans the draft before it is stored, keeping the date / time / urgent / repeat fields consistent.
    private func normalized() -> Reminder {
        var r = draft
        r.title = r.title.trimmingCharacters(in: .whitespacesAndNewlines)
        r.url = r.url.trimmingCharacters(in: .whitespacesAndNewlines)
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
        if r.timeZoneId == nil, r.dateEnabled { r.timeZoneId = Time.current.identifier }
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
            if let due = r.dueAt { r.dueAt = cal.startOfDay(for: due) }
            r.urgent = false
            r.earlyReminderMinutes = nil
        }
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

// MARK: - Detail fields (date, time, urgent, repeat, tags, location, messaging, flag, priority)

private struct ReminderDetailFields: View {
    @Binding var draft: Reminder
    @State var showDatePicker = false
    @State var showTimePicker = false

    init(draft: Binding<Reminder>) {
        self._draft = draft
    }

    var body: some View {
        Group {
            dateTimeSection
            urgentSection
            if draft.dateEnabled {
                repeatSection
            }
            tagsSection
            locationSection
            messagingSection
            flagPrioritySection
        }
    }

    // MARK: Date & time

    private var dateTimeSection: some View {
        Section {
            IconToggleRow(
                title: "Date",
                systemName: "calendar",
                color: .red,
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

            IconToggleRow(
                title: "Time",
                systemName: "clock.fill",
                color: .blue,
                subtitle: draft.timeEnabled ? draft.dueAt.map(EditorFormat.time) : nil,
                isOn: timeOn,
                onTap: {
                    guard draft.timeEnabled else { return }
                    withAnimation {
                        showTimePicker.toggle()
                        showDatePicker = false
                    }
                }
            )
            if draft.dateEnabled {
                Picker("Time Zone", selection: $draft.timeZoneId) {
                    Text("Current Time Zone").tag(String?.none)
                    ForEach(ReminderEditorView.timeZoneIdentifiers, id: \.self) { id in
                        Text(id.replacingOccurrences(of: "_", with: " ")).tag(Optional(id))
                    }
                }
                .pickerStyle(.menu)
            }
            if draft.timeEnabled && showTimePicker {
                DatePicker("Time", selection: timeValue, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .environment(\.timeZone, draft.timeZone)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var urgentSection: some View {
        Section {
            IconToggleRow(title: "Urgent", systemName: "alarm.fill", color: .orange, isOn: urgentOn)
        } footer: {
            Text("Urgent reminders use iOS Time Sensitive notifications and can break through Focus modes when allowed.")
        }
    }

    private var dateOn: Binding<Bool> {
        Binding(
            get: { draft.dateEnabled },
            set: { on in
                withAnimation {
                    if on {
                        draft.dateEnabled = true
                        if draft.dueAt == nil { draft.dueAt = Calendar.current.startOfDay(for: Date()) }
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
                        draft.earlyReminderMinutes = nil
                        var cal = Calendar(identifier: .gregorian)
                        cal.timeZone = draft.timeZone
                        if let due = draft.dueAt { draft.dueAt = cal.startOfDay(for: due) }
                        showTimePicker = false
                    }
                }
            }
        )
    }

    private var urgentOn: Binding<Bool> {
        Binding(
            get: { draft.urgent },
            set: { on in
                withAnimation {
                    if on && !draft.timeEnabled { enableTime() }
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
                let cal = Calendar(identifier: .gregorian)
                cal.timeZone = draft.timeZone
                if draft.timeEnabled, let old = draft.dueAt {
                    let t = cal.dateComponents([.hour, .minute], from: old)
                    draft.dueAt = cal.date(bySettingHour: t.hour ?? 9, minute: t.minute ?? 0, second: 0, of: newDate) ?? newDate
                } else {
                    draft.dueAt = cal.startOfDay(for: newDate)
                }
            }
        )
    }

    private var timeValue: Binding<Date> {
        Binding(
            get: { draft.dueAt ?? Date() },
            set: { newTime in
                let cal = Calendar(identifier: .gregorian)
                cal.timeZone = draft.timeZone
                let base = draft.dueAt ?? newTime
                let t = cal.dateComponents([.hour, .minute], from: newTime)
                draft.dueAt = cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0, second: 0, of: base) ?? newTime
            }
        )
    }

    // MARK: Repeat / early reminder

    private var repeatSection: some View {
        Section {
            NavigationLink {
                RepeatPickerView(rule: $draft.repeatRule, startDate: draft.dueAt ?? Date())
            } label: {
                LabeledContent {
                    Text(repeatSummary)
                } label: {
                    Label {
                        Text("Repeat")
                    } icon: {
                        SettingIcon(systemName: "repeat", color: .gray)
                    }
                }
            }

            if let rule = draft.repeatRule, rule.isActive {
                Picker("End Repeat", selection: endTypeBinding) {
                    Text("Never").tag(RepeatEndType.never)
                    Text("On Date").tag(RepeatEndType.onDate)
                }
                .pickerStyle(.menu)

                if rule.endType == .onDate {
                    DatePicker(
                        "End Date",
                        selection: endDateBinding,
                        in: Calendar.current.startOfDay(for: draft.dueAt ?? Date())...,
                        displayedComponents: .date
                    )
                }
            }

            if draft.timeEnabled {
                Picker(selection: $draft.earlyReminderMinutes) {
                    ForEach(EarlyReminder.options, id: \.self) { minutes in
                        Text(EarlyReminder.label(minutes)).tag(minutes)
                    }
                } label: {
                    Label {
                        Text("Early Reminder")
                    } icon: {
                        SettingIcon(systemName: "bell.fill", color: .purple)
                    }
                }
                .pickerStyle(.navigationLink)
            }
        }
    }

    private var repeatSummary: String {
        guard let rule = draft.repeatRule, rule.isActive else { return String(localized: "Never") }
        return RepeatEngine.summary(rule)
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
                draft.repeatRule = rule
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

    // MARK: Tags

    private var tagsSection: some View {
        Section {
            NavigationLink {
                TagsEditorView(tags: $draft.tags)
            } label: {
                LabeledContent {
                    if !draft.tags.isEmpty {
                        Text(draft.tags.map { "#" + $0 }.joined(separator: " "))
                            .lineLimit(1)
                    }
                } label: {
                    Label {
                        Text("Tags")
                    } icon: {
                        SettingIcon(systemName: "number", color: .gray)
                    }
                }
            }
        }
    }

    // MARK: Location

    private static let locationPresets: [ReminderLocationPreset] = [.current, .home, .gettingIn, .gettingOut, .custom]

    private var locationSection: some View {
        Section {
            IconToggleRow(
                title: "Location",
                systemName: "location.fill",
                color: .blue,
                subtitle: locationSubtitle,
                isOn: locationOn
            )
            if draft.locationEnabled {
                ForEach(Self.locationPresets, id: \.self) { preset in
                    Button {
                        draft.locationPreset = preset
                    } label: {
                        HStack {
                            Text(preset.title)
                                .foregroundStyle(Color.primary)
                            Spacer()
                            if draft.locationPreset == preset {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                }
                if draft.locationPreset == .custom {
                    TextField("Location Name", text: $draft.locationName)
                }
                Picker("Trigger", selection: $draft.locationTrigger) {
                    ForEach(LocationTriggerType.allCases, id: \.self) { trigger in
                        Text(trigger.title).tag(trigger)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        } footer: {
            if draft.locationEnabled {
                Text("Location alerts are not yet available. This location is saved for reference.")
            }
        }
    }

    private var locationOn: Binding<Bool> {
        Binding(
            get: { draft.locationEnabled },
            set: { on in
                withAnimation {
                    draft.locationEnabled = on
                    if on && draft.locationPreset == .none { draft.locationPreset = .current }
                }
            }
        )
    }

    private var locationSubtitle: String? {
        guard draft.locationEnabled, draft.locationPreset != .none else { return nil }
        let name: String
        if draft.locationPreset == .custom {
            let trimmed = draft.locationName.trimmingCharacters(in: .whitespacesAndNewlines)
            name = trimmed.isEmpty ? draft.locationPreset.title : trimmed
        } else {
            name = draft.locationPreset.title
        }
        return "\(draft.locationTrigger.title): \(name)"
    }

    // MARK: When messaging

    private var messagingSection: some View {
        Section {
            IconToggleRow(
                title: "When Messaging",
                systemName: "message.fill",
                color: .green,
                isOn: messagingOn
            )
            if draft.whenMessagingEnabled {
                TextField("Contact Name", text: $draft.messagingContactName)
                    .textContentType(.name)
            }
        } footer: {
            if draft.whenMessagingEnabled {
                Text("Messaging alerts are not available on this device. The contact name is saved for reference.")
            }
        }
    }

    private var messagingOn: Binding<Bool> {
        Binding(
            get: { draft.whenMessagingEnabled },
            set: { on in withAnimation { draft.whenMessagingEnabled = on } }
        )
    }

    // MARK: Flag / priority

    private var flagPrioritySection: some View {
        Section {
            IconToggleRow(title: "Flag", systemName: "flag.fill", color: .orange, isOn: $draft.flagged)

            Picker(selection: $draft.priority) {
                ForEach(ReminderPriority.allCases) { p in
                    Text(p.title).tag(p.rawValue)
                }
            } label: {
                Label {
                    Text("Priority")
                } icon: {
                    SettingIcon(systemName: "exclamationmark", color: .red)
                }
            }
            .pickerStyle(.menu)
        }
    }
}

// MARK: - Subtasks

private struct SubtasksSection: View {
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
        }
    }
}

// MARK: - Full subtask detail editor

private struct SubtaskDetailEditor: View {
    @Binding var subtask: ReminderSubtask
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var showCamera = false
    @State private var previewImage: ImagePreview?
    @State private var photoError = false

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
        Form {
            Section { TextField("Subtask", text: $subtask.title, axis: .vertical) }
            ReminderDetailFields(draft: details)
            Section("Images") {
                PhotosPicker(selection: $selectedPhotos, maxSelectionCount: 10, matching: .images) {
                    Label("Add Photos", systemImage: "photo.badge.plus")
                }
                Button { showCamera = true } label: { Label("Take Photo", systemImage: "camera") }
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(photos.wrappedValue, id: \.self) { uri in
                            if let image = ReminderAttachments.image(for: uri) {
                                Image(uiImage: image).resizable().scaledToFill().frame(width: 88, height: 88)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .onTapGesture { previewImage = ImagePreview(image: image) }
                                    .accessibilityLabel("Preview Photo")
                                    .swipeActions { Button(role: .destructive) { photos.wrappedValue.removeAll { $0 == uri } } label: { Text("Delete") } }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Subtask Details")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: selectedPhotos) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), UIImage(data: data) != nil,
                       let uris = try? ReminderAttachments.save([data]) { photos.wrappedValue.append(contentsOf: uris) }
                    else { photoError = true }
                }
                selectedPhotos = []
            }
        }
        .sheet(isPresented: $showCamera) {
            CameraCaptureView { image in
                showCamera = false
                guard let data = image?.jpegData(compressionQuality: 0.9), let uris = try? ReminderAttachments.save([data]) else { photoError = true; return }
                photos.wrappedValue.append(contentsOf: uris)
            }.ignoresSafeArea()
        }
        .sheet(item: $previewImage) { preview in
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                Image(uiImage: preview.image).resizable().scaledToFit().padding(24)
                Button { previewImage = nil } label: { Image(systemName: "xmark.circle.fill").font(.largeTitle).foregroundStyle(.white) }.padding(24)
            }
        }
        .alert("Unable to Add Photos", isPresented: $photoError) { Button("OK", role: .cancel) {} }
    }
}

// MARK: - List chooser

private struct ReminderListChooserView: View {
    @Binding var listId: String
    let lists: [ReminderList]
    @Environment(\.dismiss) var dismiss

    init(listId: Binding<String>, lists: [ReminderList]) {
        self._listId = listId
        self.lists = lists
    }

    var body: some View {
        Form {
            Section {
                ForEach(lists) { list in
                    Button {
                        listId = list.id
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: list.icon)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                                .background(list.color, in: Circle())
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
            }
        }
        .navigationTitle("List")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Toggle row with icon tile

private struct IconToggleRow: View {
    let title: LocalizedStringKey
    let systemName: String
    let color: Color
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var onTap: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            SettingIcon(systemName: systemName, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(Color.blue)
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

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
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
