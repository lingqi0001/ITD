import SwiftUI
import PhotosUI

/// New / Edit Countdown sheet (Android NewReminderSheet in countdown mode): title, description,
/// notes & URL, cover photo, icon, color, date & time, repeat and early reminder.
struct CountdownItemEditor: View {
    let original: CountdownItem?

    @EnvironmentObject private var store: CountdownStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: CountdownItem
    @State private var initialDraft: CountdownItem
    @State private var showDatePicker: Bool
    @State private var showTimePicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var loadingPhoto = false
    /// Cover files written by this sheet; the unused ones are removed on close.
    @State private var createdImagePaths: [String] = []
    @State private var confirmDiscard = false

    /// Icon library: the countdown default plus the New List icons.
    private static let icons: [String] = {
        var out = [CountdownItem.defaultIcon, "hourglass", "calendar", "airplane", "heart.fill", "star.fill"]
        for name in ListPalette.icons where !out.contains(name) { out.append(name) }
        return out
    }()

    /// `prefill` seeds a new countdown (Android "Add to Countdown → New Countdown" from a reminder).
    init(original: CountdownItem?, prefill: CountdownItem? = nil) {
        self.original = original
        let start: CountdownItem
        if let original {
            start = original
        } else if let prefill {
            start = prefill
        } else {
            // New countdowns start dated tomorrow (Android NewReminderDraft for countdown mode).
            var r = Reminder(title: "")
            r.dateEnabled = true
            let today = Calendar.current.startOfDay(for: Date())
            r.dueAt = Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today
            start = CountdownItem(reminder: r)
        }
        _draft = State(initialValue: start)
        _initialDraft = State(initialValue: start)
        _showDatePicker = State(initialValue: original == nil)
    }

    private var canSave: Bool {
        !draft.reminder.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !loadingPhoto
    }

    private var hasChanges: Bool { draft != initialDraft }

    /// Calendar in the countdown's own zone, so pickers and saved dates agree.
    private var editCalendar: Calendar {
        var c = Calendar.current
        c.timeZone = draft.reminder.timeZone
        return c
    }

    private var icons: [String] {
        Self.icons.contains(draft.icon) ? Self.icons : Self.icons + [draft.icon]
    }

    var body: some View {
        NavigationStack {
            Form {
                titleSection
                notesSection
                coverSection
                iconSection
                colorSection
                dateSection
                if draft.reminder.dateEnabled {
                    repeatSection
                }
            }
            .navigationTitle(original == nil ? "New Countdown" : "Edit Countdown")
            .menusPixelPage()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if hasChanges { confirmDiscard = true } else { close() }
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(Text("Close"))
                    .discardChangesPopover(isPresented: $confirmDiscard) { close() }
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    Button(original == nil ? "Add" : "Done") { save() }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                }
                .pixelHidesGlass()
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .onChange(of: photoItem) { _, newItem in
            guard let newItem else { return }
            Task { await loadPhoto(newItem) }
        }
    }

    // MARK: - Sections

    private var titleSection: some View {
        Section {
            TextField("Title for this countdown", text: $draft.reminder.title, axis: .vertical)
                .font(.body)
            TextField("Description", text: $draft.descriptionText, axis: .vertical)
        }
    }

    private var notesSection: some View {
        Section {
            TextField("Notes", text: $draft.reminder.notes, axis: .vertical)
                .lineLimit(1...6)
            TextField("URL", text: $draft.reminder.url)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    private var coverSection: some View {
        Section("Cover Photo") {
            PhotosPicker(selection: $photoItem, matching: .images) {
                HStack(spacing: 12) {
                    if let thumb = CountdownCoverStore.image(for: draft.imagePath, maxPixel: 200) {
                        Image(uiImage: thumb)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 40, height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    if draft.imagePath == nil {
                        Text("Add Photo")
                    } else {
                        Text("Change Photo")
                    }
                    Spacer()
                    if loadingPhoto {
                        ProgressView()
                    }
                }
            }
            if draft.imagePath != nil {
                Button("Remove Photo", role: .destructive) {
                    withAnimation { draft.imagePath = nil }
                }
            }
        }
    }

    private var iconSection: some View {
        Section("Icon") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 12) {
                ForEach(icons, id: \.self) { name in
                    let selected = draft.icon == name
                    Button {
                        draft.icon = name
                    } label: {
                        Image(systemName: name)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .frame(width: 42, height: 42)
                            .background(Circle().fill(selected ? draft.badgeColor : Color(uiColor: .tertiarySystemFill)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(name))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 6)
        }
    }

    private var colorSection: some View {
        Section {
            colorChoiceRow("Automatic", subtitle: "Picks a color from the cover photo", value: nil)
            colorChoiceRow("Transparent", subtitle: "No color, only a light glass effect", value: CountdownPalette.transparentArgb)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 14) {
                ForEach(ListPalette.colors, id: \.self) { argb in
                    let selected = draft.colorArgb == argb
                    Button {
                        draft.colorArgb = argb
                    } label: {
                        Circle()
                            .fill(Color(argb: argb))
                            .frame(width: 32, height: 32)
                            .padding(4)
                            .overlay {
                                if selected {
                                    Circle().strokeBorder(Color.secondary.opacity(0.6), lineWidth: 3)
                                }
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 6)
            ColorPicker("Custom", selection: customColor, supportsOpacity: false)
        } header: {
            Text("Color")
        }
    }

    private func colorChoiceRow(_ title: LocalizedStringKey, subtitle: LocalizedStringKey, value: UInt32?) -> some View {
        Button {
            draft.colorArgb = value
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(Color.primary)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
                Spacer()
                if draft.colorArgb == value {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
    }

    private var customColor: Binding<Color> {
        Binding(
            get: { draft.badgeColor },
            set: { draft.colorArgb = CountdownPalette.argb(of: $0) | 0xFF00_0000 }
        )
    }

    private var dateSection: some View {
        Section {
            toggleRow(
                "Date",
                systemName: "calendar",
                color: .red,
                subtitle: draft.reminder.dateEnabled ? draft.reminder.dueAt.map(dayText) : nil,
                isOn: dateOn
            ) {
                guard draft.reminder.dateEnabled else { return }
                withAnimation {
                    showDatePicker.toggle()
                    showTimePicker = false
                }
            }
            if draft.reminder.dateEnabled && showDatePicker {
                DatePicker("Date", selection: dateValue, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .environment(\.timeZone, draft.reminder.timeZone)
            }

            toggleRow(
                "Time",
                systemName: "clock.fill",
                color: .blue,
                subtitle: draft.reminder.timeEnabled ? draft.reminder.dueAt.map(timeText) : nil,
                isOn: timeOn
            ) {
                guard draft.reminder.timeEnabled else { return }
                withAnimation {
                    showTimePicker.toggle()
                    showDatePicker = false
                }
            }
            if draft.reminder.timeEnabled && showTimePicker {
                DatePicker("Time", selection: timeValue, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    .environment(\.timeZone, draft.reminder.timeZone)
            }
        } header: {
            Text("Date & Time")
        } footer: {
            if !draft.reminder.dateEnabled {
                Text("A countdown without a date shows “No date”.")
            }
        }
    }

    private var repeatSection: some View {
        Section {
            NavigationLink {
                RepeatPickerView(rule: $draft.reminder.repeatRule, startDate: draft.reminder.dueAt ?? Date())
            } label: {
                LabeledContent {
                    Text(CountdownFormat.repeatLabel(draft.reminder.repeatRule))
                } label: {
                    Label {
                        Text("Repeat")
                    } icon: {
                        SettingIcon(systemName: "repeat", color: .gray)
                    }
                }
            }

            if let rule = draft.reminder.repeatRule, rule.isActive {
                Picker("End Repeat", selection: endTypeBinding) {
                    Text("Never").tag(RepeatEndType.never)
                    Text("On Date").tag(RepeatEndType.onDate)
                }
                .pickerStyle(.menu)

                if rule.endType == .onDate {
                    DatePicker(
                        "End Date",
                        selection: endDateBinding,
                        in: editCalendar.startOfDay(for: draft.reminder.dueAt ?? Date())...,
                        displayedComponents: .date
                    )
                    .environment(\.timeZone, draft.reminder.timeZone)
                }
            }

            if draft.reminder.timeEnabled {
                Picker(selection: $draft.reminder.earlyReminderMinutes) {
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
        } footer: {
            if draft.reminder.repeatRule?.isActive == true {
                Text("Repeating countdowns roll over to the next date. Ended ones move to Days Since.")
            }
        }
    }

    private func toggleRow(
        _ title: LocalizedStringKey,
        systemName: String,
        color: Color,
        subtitle: String?,
        isOn: Binding<Bool>,
        onTap: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            SettingIcon(systemName: systemName, color: color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Color.accentColor)
                }
            }
            Spacer()
            Toggle(isOn: isOn) { Text(title) }
                .labelsHidden()
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }

    // MARK: - Bindings

    private var dateOn: Binding<Bool> {
        Binding(
            get: { draft.reminder.dateEnabled },
            set: { on in
                withAnimation {
                    if on {
                        draft.reminder.dateEnabled = true
                        if draft.reminder.dueAt == nil {
                            let today = editCalendar.startOfDay(for: Date())
                            draft.reminder.dueAt = editCalendar.date(byAdding: .day, value: 1, to: today) ?? today
                        }
                        showDatePicker = true
                        showTimePicker = false
                    } else {
                        draft.reminder.dateEnabled = false
                        draft.reminder.timeEnabled = false
                        draft.reminder.repeatRule = nil
                        draft.reminder.earlyReminderMinutes = nil
                        showDatePicker = false
                        showTimePicker = false
                    }
                }
            }
        )
    }

    private var timeOn: Binding<Bool> {
        Binding(
            get: { draft.reminder.timeEnabled },
            set: { on in
                withAnimation {
                    if on {
                        enableTime()
                        showTimePicker = true
                        showDatePicker = false
                    } else {
                        // Keep the same calendar day as a date-only countdown in the current zone.
                        if let due = draft.reminder.dueAt {
                            let d = editCalendar.dateComponents([.year, .month, .day], from: due)
                            draft.reminder.dueAt = Calendar.current.date(from: d) ?? Calendar.current.startOfDay(for: due)
                        }
                        draft.reminder.timeEnabled = false
                        draft.reminder.timeZoneId = nil
                        draft.reminder.earlyReminderMinutes = nil
                        showTimePicker = false
                    }
                }
            }
        )
    }

    /// Turns on time: keeps the chosen day and uses the next whole hour.
    private func enableTime() {
        guard !draft.reminder.timeEnabled else { return }
        let cal = Calendar.current
        let day = (draft.reminder.dateEnabled ? draft.reminder.dueAt : nil) ?? Date()
        let nextHour = (cal.component(.hour, from: Date()) + 1) % 24
        draft.reminder.dateEnabled = true
        draft.reminder.timeEnabled = true
        draft.reminder.timeZoneId = TimeZone.current.identifier
        draft.reminder.dueAt = cal.date(bySettingHour: nextHour, minute: 0, second: 0, of: cal.startOfDay(for: day)) ?? day
    }

    private var dateValue: Binding<Date> {
        Binding(
            get: { draft.reminder.dueAt ?? editCalendar.startOfDay(for: Date()) },
            set: { newDate in
                let cal = editCalendar
                if draft.reminder.timeEnabled, let old = draft.reminder.dueAt {
                    let t = cal.dateComponents([.hour, .minute], from: old)
                    draft.reminder.dueAt = cal.date(bySettingHour: t.hour ?? 9, minute: t.minute ?? 0, second: 0, of: newDate) ?? newDate
                } else {
                    draft.reminder.dueAt = cal.startOfDay(for: newDate)
                }
            }
        )
    }

    private var timeValue: Binding<Date> {
        Binding(
            get: { draft.reminder.dueAt ?? Date() },
            set: { newTime in
                let cal = editCalendar
                let base = draft.reminder.dueAt ?? newTime
                let t = cal.dateComponents([.hour, .minute], from: newTime)
                draft.reminder.dueAt = cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0, second: 0, of: base) ?? newTime
            }
        )
    }

    private var endTypeBinding: Binding<RepeatEndType> {
        Binding(
            get: { draft.reminder.repeatRule?.endType ?? .never },
            set: { newType in
                guard var rule = draft.reminder.repeatRule else { return }
                rule.endType = newType
                if newType == .onDate {
                    if rule.endDateEpochDay == nil {
                        let start = draft.reminder.dueAt ?? Date()
                        let end = editCalendar.date(byAdding: .month, value: 1, to: start) ?? start
                        rule.endDateEpochDay = RepeatEngine.epochDay(for: end, in: draft.reminder.timeZone)
                    }
                } else {
                    rule.endDateEpochDay = nil
                }
                draft.reminder.repeatRule = rule
            }
        )
    }

    private var endDateBinding: Binding<Date> {
        Binding(
            get: {
                if let day = draft.reminder.repeatRule?.endDateEpochDay {
                    return RepeatEngine.date(fromEpochDay: day, in: draft.reminder.timeZone)
                }
                return draft.reminder.dueAt ?? Date()
            },
            set: { newDate in
                guard var rule = draft.reminder.repeatRule else { return }
                rule.endDateEpochDay = RepeatEngine.epochDay(for: newDate, in: draft.reminder.timeZone)
                draft.reminder.repeatRule = rule
            }
        )
    }

    private func dayText(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .complete, time: .omitted, timeZone: draft.reminder.timeZone))
    }

    private func timeText(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: draft.reminder.timeZone))
    }

    // MARK: - Actions

    @MainActor
    private func loadPhoto(_ item: PhotosPickerItem) async {
        loadingPhoto = true
        defer {
            loadingPhoto = false
            photoItem = nil
        }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let path = CountdownCoverStore.save(imageData: data) else { return }
        createdImagePaths.append(path)
        withAnimation { draft.imagePath = path }
    }

    private func save() {
        guard canSave else { return }
        var item = draft
        var r = item.reminder
        r.title = r.title.trimmingCharacters(in: .whitespacesAndNewlines)
        r.url = Self.normalizedURL(r.url)
        item.descriptionText = item.descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !r.dateEnabled || r.dueAt == nil {
            r.dateEnabled = false
            r.timeEnabled = false
            r.timeZoneId = nil
            r.dueAt = nil
            r.repeatRule = nil
            r.earlyReminderMinutes = nil
        } else if !r.timeEnabled, let due = r.dueAt {
            // Date-only countdowns target 23:59 that day, so "Today" lasts the whole day (Android computeDueMillis()).
            let d = editCalendar.dateComponents([.year, .month, .day], from: due)
            var c = DateComponents(year: d.year, month: d.month, day: d.day, hour: 23, minute: 59)
            c.second = 0
            r.dueAt = Calendar.current.date(from: c) ?? due
            r.timeZoneId = nil
            r.earlyReminderMinutes = nil
        } else {
            if r.timeZoneId == nil { r.timeZoneId = TimeZone.current.identifier }
        }
        if let rule = r.repeatRule, !rule.isActive { r.repeatRule = nil }
        item.reminder = r
        store.save(item)

        // Drop cover files this sheet wrote but did not keep, and a replaced old cover.
        for path in createdImagePaths where path != item.imagePath {
            CountdownCoverStore.deleteFile(path)
        }
        if let old = original?.imagePath, old != item.imagePath, !store.items.contains(where: { $0.imagePath == old }) {
            CountdownCoverStore.deleteFile(old)
        }
        dismiss()
    }

    private func close() {
        for path in createdImagePaths where path != original?.imagePath {
            CountdownCoverStore.deleteFile(path)
        }
        dismiss()
    }

    /// Adds https:// to a bare host, like Android normalizeUrlWithHttps().
    static func normalizedURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) != nil { return trimmed }
        return "https://" + trimmed
    }
}

#Preview("New") {
    CountdownItemEditor(original: nil)
        .environmentObject(CountdownStore())
}

#Preview("Edit") {
    var r = Reminder(title: "Anniversary")
    r.dateEnabled = true
    r.dueAt = Calendar.current.date(byAdding: .day, value: 30, to: Date())
    var rule = ReminderRepeatRule()
    rule.preset = .yearly
    r.repeatRule = rule
    return CountdownItemEditor(original: CountdownItem(reminder: r, descriptionText: "Since 2019", icon: "heart.fill", colorArgb: 0xFFFF5C7C))
        .environmentObject(CountdownStore())
}
