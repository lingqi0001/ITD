import SwiftUI

/// Calendars sheet (port of Android CalendarManagerSheet): show / hide calendars, edit their
/// name, color and alerts, add local, subscription (ICS) and holiday calendars.
struct CalendarManagerSheet: View {
    enum AddKind: String, Identifiable {
        case calendar, subscription, holiday
        var id: String { rawValue }
    }

    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.dismiss) private var dismiss
    @State private var adding: AddKind?
    @State private var editingId: String?
    @State private var importingFile = false
    @State private var exportingFile = false
    @State private var importMessage: String?
    /// Android SwipeableListRow on calendars: left swipe shows Info · Delete (delete asks first).
    @State private var pendingDeleteId: String?

    private var exportDocumentValue: CalendarICSDocument {
        CalendarICSInterchange.document(name: String(localized: "Calendar"), events: calendarStore.events)
    }

    var body: some View {
        let local = calendarStore.calendars.filter { !$0.isSubscription }
        let subscribed = calendarStore.calendars.filter(\.isSubscription)
        let allVisible = calendarStore.calendars.allSatisfy(\.isVisible)
        NavigationStack {
            List {
                Section("My Calendars") {
                    ForEach(local) { cal in row(cal) }
                }
                if !subscribed.isEmpty {
                    Section("Subscribed") {
                        ForEach(subscribed) { cal in row(cal) }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Calendars")
            .menusPixelPage(title: "Calendars")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $editingId) { id in
                CalendarEditView(calendarId: id)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(allVisible ? "Hide All" : "Show All") {
                        calendarStore.setAllVisible(!allVisible)
                    }
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .bottomBar) {
                    Menu {
                        Button { importingFile = true } label: { Label("Import .ics File", systemImage: "square.and.arrow.down") }
                        ShareLink(item: exportDocumentValue, preview: SharePreview(exportDocumentValue.fileName)) {
                            Label("Share Calendar (.ics)", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            exportingFile = true
                        } label: {
                            Label("Export Calendar (.ics)", systemImage: "square.and.arrow.down")
                        }
                        Divider()
                        Button { adding = .calendar } label: { Label("Add Calendar", systemImage: "calendar.badge.plus") }
                        Button { adding = .subscription } label: { Label("Add Subscription Calendar", systemImage: "link") }
                        Button { adding = .holiday } label: { Label("Add Holiday Calendar", systemImage: "globe") }
                    } label: {
                        Text("Import, Export & Add")
                    }
                }
                .pixelHidesGlass()
            }
            .fileImporter(isPresented: $importingFile, allowedContentTypes: [CalendarICSInterchange.fileType, .plainText, .data]) { result in
                switch result {
                case .success(let url):
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let data = try Data(contentsOf: url)
                        let imported = calendarStore.importICS(data)
                        importMessage = imported.added == 0 && imported.updated == 0
                            ? String(localized: "No events found in this file")
                            : String(localized: "Imported \(imported.added) new, updated \(imported.updated)")
                    } catch {
                        importMessage = error.localizedDescription
                    }
                case .failure(let error):
                    importMessage = error.localizedDescription
                }
            }
            .fileExporter(isPresented: $exportingFile, document: exportDocumentValue,
                          contentType: CalendarICSInterchange.fileType,
                          defaultFilename: "calendar.ics", onCompletion: { _ in })
            .confirmationDialog(
                "Are you sure you want to delete this calendar? All of its events will be deleted.",
                isPresented: Binding(get: { pendingDeleteId != nil }, set: { if !$0 { pendingDeleteId = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete Calendar", role: .destructive) {
                    if let id = pendingDeleteId { withAnimation { calendarStore.deleteCalendar(id: id) } }
                    pendingDeleteId = nil
                }
                Button("Cancel", role: .cancel) { pendingDeleteId = nil }
            }
            .alert("Import Calendar", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
                Button("OK", role: .cancel) { importMessage = nil }
            } message: {
                Text(importMessage ?? "")
            }
            .sheet(item: $adding) { kind in
                switch kind {
                case .calendar: CalendarNewView()
                case .subscription: CalendarSubscriptionView()
                case .holiday: CalendarHolidaySheet()
                }
            }
        }
    }

    private func row(_ cal: EventCalendar) -> some View {
        HStack(spacing: 12) {
            Button {
                calendarStore.setVisible(!cal.isVisible, calendarId: cal.id)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: cal.isVisible ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(cal.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(cal.name).foregroundStyle(.primary)
                        if cal.isSubscription {
                            syncStatus(cal)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(cal.isVisible ? .isSelected : [])

            Button {
                editingId = cal.id
            } label: {
                Image(systemName: "info.circle").font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Calendar Info"))
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if calendarStore.canDelete(cal) {
                Button(role: .destructive) { pendingDeleteId = cal.id } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
            Button { editingId = cal.id } label: {
                Label("Info", systemImage: "info.circle")
            }
            .tint(.gray)
        }
    }

    @ViewBuilder
    private func syncStatus(_ cal: EventCalendar) -> some View {
        if calendarStore.syncingCalendarIds.contains(cal.id) {
            Text("Syncing…").font(.caption).foregroundStyle(.secondary)
        } else if let error = cal.lastSyncError {
            Text(error).font(.caption).foregroundStyle(CalendarColors.todayRed).lineLimit(1)
        } else if let synced = cal.lastSyncedAt {
            Text("Updated \(synced.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Color grid

/// Apple Reminders list palette (same as Android newListPalette) plus a custom color well.
struct CalendarColorGrid: View {
    @Binding var argb: UInt32

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 12) {
            ForEach(ListPalette.colors, id: \.self) { color in
                Button {
                    argb = color
                } label: {
                    Circle()
                        .fill(Color(argb: color))
                        .frame(width: 36, height: 36)
                        .padding(4)
                        .overlay {
                            if argb == color {
                                Circle().strokeBorder(Color.secondary.opacity(0.5), lineWidth: 3)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(argb == color ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
        ColorPicker("Custom", selection: customColor, supportsOpacity: false)
    }

    private var customColor: Binding<Color> {
        Binding {
            Color(argb: argb)
        } set: { color in
            argb = CalendarColorGrid.argb(of: color)
        }
    }

    static func argb(of color: Color) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return 0xFF00_0000 | (byte(r) << 16) | (byte(g) << 8) | byte(b)
    }
}

// MARK: - Edit calendar

struct CalendarEditView: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.dismiss) private var dismiss

    let calendarId: String
    @State private var draft: EventCalendar?
    @State private var confirmDelete = false

    var body: some View {
        Form {
            if let binding = draftBinding {
                Section {
                    TextField("Calendar Name", text: binding.name)
                }
                if let url = binding.wrappedValue.subscriptionUrl {
                    Section {
                        LabeledContent("URL") {
                            Text(url).lineLimit(2).textSelection(.enabled)
                        }
                        if let synced = binding.wrappedValue.lastSyncedAt {
                            LabeledContent("Last Updated", value: synced.formatted(date: .abbreviated, time: .shortened))
                        }
                        Button {
                            Task { await calendarStore.refreshSubscription(id: calendarId) }
                        } label: {
                            HStack {
                                Text("Refresh")
                                Spacer()
                                if calendarStore.syncingCalendarIds.contains(calendarId) { ProgressView() }
                            }
                        }
                        .disabled(calendarStore.syncingCalendarIds.contains(calendarId))
                    } header: {
                        Text("Subscription")
                    } footer: {
                        if let error = calendarStore.calendar(id: calendarId)?.lastSyncError {
                            Text(error).foregroundStyle(CalendarColors.todayRed)
                        }
                    }
                }
                Section("Color") {
                    CalendarColorGrid(argb: binding.colorArgb)
                }
                Section {
                    Toggle("Event Alerts", isOn: binding.eventAlerts)
                } footer: {
                    Text("Alerts are shown only for events with an alert time.")
                }
                if calendarStore.canDelete(binding.wrappedValue) {
                    Section {
                        Button("Delete Calendar", role: .destructive) { confirmDelete = true }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .navigationTitle("Edit Calendar")
        .menusPixelPage(title: "Edit Calendar")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if draft == nil { draft = calendarStore.calendar(id: calendarId) }
        }
        .onChange(of: draft) { _, newValue in
            guard var cal = newValue else { return }
            if cal.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                cal.name = calendarStore.calendar(id: calendarId)?.name ?? cal.name
            }
            // Sync fields are owned by the store.
            if let live = calendarStore.calendar(id: calendarId) {
                cal.lastSyncedAt = live.lastSyncedAt
                cal.lastSyncError = live.lastSyncError
            }
            calendarStore.updateCalendar(cal)
        }
        .confirmationDialog(
            "Are you sure you want to delete this calendar? All of its events will be deleted.",
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button("Delete Calendar", role: .destructive) {
                calendarStore.deleteCalendar(id: calendarId)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var draftBinding: Binding<EventCalendar>? {
        guard let draft else { return nil }
        return Binding {
            self.draft ?? draft
        } set: { newValue in
            self.draft = newValue
        }
    }
}

// MARK: - New calendar

struct CalendarNewView: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var colorArgb: UInt32 = EventCalendar.personalArgb
    @State private var eventAlerts = true
    @State private var confirmDiscard = false

    private var hasChanges: Bool {
        !name.isEmpty || colorArgb != EventCalendar.personalArgb || !eventAlerts
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Calendar Name", text: $name)
                }
                Section("Color") {
                    CalendarColorGrid(argb: $colorArgb)
                }
                Section {
                    Toggle("Event Alerts", isOn: $eventAlerts)
                }
            }
            .navigationTitle("Add Calendar")
            .menusPixelPage(title: "Add Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if hasChanges { confirmDiscard = true } else { dismiss() } } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Close"))
                        .discardChangesPopover(isPresented: $confirmDiscard) { dismiss() }
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        calendarStore.addCalendar(name: name, colorArgb: colorArgb, eventAlerts: eventAlerts)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .pixelHidesGlass()
            }
        }
        .interactiveDismissDisabled(hasChanges)
    }
}

// MARK: - Subscription

/// Subscribe to an ICS / webcal feed (Android IcsSubscription). The feed is validated first.
struct CalendarSubscriptionView: View {
    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.dismiss) private var dismiss

    @State private var url = ""
    @State private var name = ""
    @State private var colorArgb: UInt32 = 0xFF34C759
    @State private var eventAlerts = false
    @State private var checking = false
    @State private var error: String?
    @State private var confirmDiscard = false

    private var hasChanges: Bool {
        !url.isEmpty || !name.isEmpty || colorArgb != 0xFF34C759 || eventAlerts
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("webcal://example.com/calendar.ics", text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Subscription URL")
                } footer: {
                    if let error {
                        Text(error).foregroundStyle(CalendarColors.todayRed)
                    } else {
                        Text("Subscribed calendars are read-only and refresh automatically.")
                    }
                }
                Section {
                    TextField("Calendar Name", text: $name)
                }
                Section("Color") {
                    CalendarColorGrid(argb: $colorArgb)
                }
                Section {
                    Toggle("Event Alerts", isOn: $eventAlerts)
                }
            }
            .navigationTitle("Add Subscription")
            .menusPixelPage(title: "Add Subscription")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(checking)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if hasChanges { confirmDiscard = true } else { dismiss() } } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Close"))
                        .discardChangesPopover(isPresented: $confirmDiscard) { dismiss() }
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    if checking {
                        ProgressView()
                    } else {
                        Button("Subscribe") { Task { await subscribe() } }
                            .fontWeight(.semibold)
                            .disabled(url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .pixelHidesGlass()
            }
        }
        .interactiveDismissDisabled(hasChanges || checking)
    }

    private func subscribe() async {
        checking = true
        error = nil
        defer { checking = false }
        do {
            let feed = try await CalendarICS.fetch(url)
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let host = URL(string: CalendarICS.normalizeURL(url))?.host ?? String(localized: "Subscription")
            let finalName = trimmed.isEmpty ? (feed.calendarName ?? host) : trimmed
            calendarStore.addCalendar(name: finalName, colorArgb: colorArgb, eventAlerts: eventAlerts, subscriptionUrl: url)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Holidays

/// Pick a country's public holiday feed (port of Android HolidayCalendarSheet).
struct CalendarHolidaySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let countries = CalendarHolidayCountry.all
            .filter { q.isEmpty || $0.displayName.localizedCaseInsensitiveContains(q) || $0.name.localizedCaseInsensitiveContains(q) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        NavigationStack {
            List {
                if countries.isEmpty {
                    ContentUnavailableView.search(text: q)
                        .listRowBackground(Color.clear)
                }
                Section {
                    ForEach(countries) { country in
                        NavigationLink(country.displayName) {
                            CalendarHolidayPreview(country: country) { dismiss() }
                        }
                    }
                } footer: {
                    Text("Holiday calendars are read-only feeds from external sources. Events are updated by the provider.")
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search countries or regions"))
            .navigationTitle("Add Holiday Calendar")
            .menusPixelPage(title: "Add Holiday Calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                .pixelHidesGlass()
            }
        }
    }
}

struct CalendarHolidayPreview: View {
    @EnvironmentObject private var calendarStore: CalendarStore

    let country: CalendarHolidayCountry
    let onAdded: () -> Void

    @State private var title = ""
    @State private var colorArgb: UInt32 = 0xFFFF3B30
    @State private var eventAlerts = false
    @State private var preview: [CalendarEvent]?
    @State private var previewError: String?

    var body: some View {
        Form {
            Section("Title") {
                TextField("Title", text: $title)
            }
            Section("Preview") {
                if let previewError {
                    Text(previewError).foregroundStyle(CalendarColors.todayRed)
                } else if let preview {
                    if preview.isEmpty {
                        Text("No events").foregroundStyle(.secondary)
                    }
                    ForEach(preview.prefix(5)) { e in
                        HStack {
                            Text(e.title)
                            Spacer()
                            Text(e.startAt.formatted(date: .abbreviated, time: .omitted))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if preview.count > 5 {
                        Text("\(preview.count - 5) more events…").foregroundStyle(.secondary)
                    }
                } else {
                    HStack { Spacer(); ProgressView(); Spacer() }
                }
            }
            Section("Color") {
                CalendarColorGrid(argb: $colorArgb)
            }
            Section {
                Toggle("Event Alerts", isOn: $eventAlerts)
            } header: {
                Text("Notifications")
            } footer: {
                Text("Alerts are shown only for events with an alert time.")
            }
        }
        .navigationTitle(country.displayName)
        .menusPixelPage()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    calendarStore.addCalendar(
                        name: name.isEmpty ? defaultTitle : name,
                        colorArgb: colorArgb,
                        eventAlerts: eventAlerts,
                        subscriptionUrl: country.url
                    )
                    onAdded()
                }
                .fontWeight(.semibold)
            }
            .pixelHidesGlass()
        }
        .onAppear { if title.isEmpty { title = defaultTitle } }
        .task { await loadPreview() }
    }

    private var defaultTitle: String { String(localized: "\(country.displayName) Holidays") }

    private func loadPreview() async {
        guard preview == nil else { return }
        do {
            let feed = try await CalendarICS.fetch(country.url)
            let today = Calendar.current.startOfDay(for: Date())
            preview = feed.events.filter { $0.endAt >= today }.sorted { $0.startAt < $1.startAt }
        } catch {
            previewError = error.localizedDescription
        }
    }
}

#Preview("Calendars") {
    CalendarManagerSheet()
        .environmentObject(CalendarStore(preview: true))
}
