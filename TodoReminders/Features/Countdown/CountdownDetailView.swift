import SwiftUI

/// Full-screen "lifted card" for one countdown (Android CountdownDetailScreen / CoverDetailScreen):
/// cover photo or color gradient with a big icon, the title, the big number and the date lines.
struct CountdownItemDetailView: View {
    let route: CountdownRoute

    @EnvironmentObject private var store: CountdownStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.displayScale) private var displayScale

    @State private var now = Date()
    @State private var showInfo = false
    @State private var editAfterInfo = false
    @State private var editorTarget: CountdownEditorTarget?
    @State private var shareImage: UIImage?

    private var resolved: CountdownItem? {
        switch route {
        case .own(let id):
            return store.item(id: id)
        case .imported(let id):
            return store.importedItems(
                from: reminderStore.lists,
                events: calendarStore.events,
                calendars: calendarStore.calendars,
                now: now
            ).first { $0.id == id }?.item
        }
    }

    private var isImported: Bool {
        if case .imported = route { return true }
        return false
    }

    var body: some View {
        Group {
            if let item = resolved {
                content(item)
            } else {
                ContentUnavailableView("Countdown Not Found", systemImage: "hourglass")
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
    }

    private func content(_ item: CountdownItem) -> some View {
        let cover = CountdownCoverStore.image(for: item.imagePath, maxPixel: 1400)
        let pageDark = cover != nil || CountdownPalette.pageIsDark(item.resolvedArgb)
        return ZStack {
            CountdownDetailBackdrop(argb: item.resolvedArgb, cover: cover)
                .ignoresSafeArea()
            CountdownDetailCard(item: item, now: now, cover: cover)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 26)
                .liftedCardEntrance()
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(pageDark ? .dark : .light, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // Android shares the rendered card directly (text only until the image is ready).
                if let shareImage {
                    let image = Image(uiImage: shareImage)
                    ShareLink(item: image, preview: SharePreview(item.title, image: image)) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                } else {
                    ShareLink(item: CountdownFormat.shareText(for: item, now: now)) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                }
            }
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            #endif
            ToolbarItem(placement: .topBarTrailing) {
                Button("Details") { showInfo = true }
            }
        }
        .sheet(isPresented: $showInfo, onDismiss: {
            if editAfterInfo {
                editAfterInfo = false
                if let current = resolved, !isImported { editorTarget = CountdownEditorTarget(item: current) }
            }
        }) {
            if isImported {
                CountdownInfoSheet(item: item, isImported: true)
            } else {
                CountdownInfoSheet(item: item, isImported: false, onEdit: {
                    editAfterInfo = true
                    showInfo = false
                })
            }
        }
        .sheet(item: $editorTarget) { target in
            CountdownItemEditor(original: target.item)
        }
        .task(id: renderKey(item)) {
            await renderShareImage(item, cover: cover)
        }
    }

    private func renderKey(_ item: CountdownItem) -> String {
        "\(item.hashValue)-\(Int(now.timeIntervalSince1970 / 60))"
    }

    /// Renders the card for "Share as Image" (Android shareCountdownImage()).
    @MainActor
    private func renderShareImage(_ item: CountdownItem, cover: UIImage?) async {
        let card = CountdownDetailCard(item: item, now: now, cover: cover)
            .frame(width: 360, height: 640)
        let renderer = ImageRenderer(content: card)
        renderer.scale = displayScale
        shareImage = renderer.uiImage
    }
}

// MARK: - Card

/// The portrait card itself. Light gradients get dark text, photos and dark gradients white text.
struct CountdownDetailCard: View {
    let item: CountdownItem
    let now: Date
    let cover: UIImage?

    var body: some View {
        let argb = item.resolvedArgb
        let gradient = CountdownPalette.gradient(for: argb)
        let lightCard = cover == nil && CountdownPalette.isLight(argb)
        let textColor = lightCard ? Color(argb: 0xFF0B0F14) : Color.white
        let subText = textColor.opacity(0.78)
        let phrase = CountdownFormat.detailPhrase(for: item, now: now)
        let lines = CountdownFormat.dateLines(for: item, now: now)
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)

        ZStack(alignment: .bottom) {
            if let cover {
                CountdownPhotoCardBackground(image: cover, tint: gradient[2])
            } else {
                LinearGradient(
                    stops: [
                        .init(color: gradient[0], location: 0),
                        .init(color: gradient[1], location: 0.55),
                        .init(color: gradient[2], location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [Color.white.opacity(0.28), Color.clear], center: .center, startRadius: 0, endRadius: 130))
                        .frame(width: 260, height: 260)
                    Image(systemName: item.icon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 168, height: 168)
                        .foregroundStyle(Color.black.opacity(0.28))
                        .blur(radius: 14)
                        .offset(y: 14)
                    Image(systemName: item.icon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 168, height: 168)
                        .foregroundStyle(Color.white)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 140)
                .accessibilityHidden(true)
            }

            VStack(spacing: 0) {
                Text(item.title)
                    .font(.system(size: 22, weight: .medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text(phrase.value)
                        .font(.system(size: phrase.value.count > 4 ? 56 : 84, weight: .heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    if !phrase.unit.isEmpty {
                        Text(phrase.unit)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(textColor.opacity(0.9))
                    }
                }
                Text(lines.0)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(subText)
                Text(lines.1)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(subText)
                if item.hasDescription {
                    Text(item.descriptionText)
                        .font(.system(size: 15))
                        .foregroundStyle(subText.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.top, 8)
                }
            }
            .foregroundStyle(textColor)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.bottom, 30)
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: Color.white.opacity(0.10), location: 0),
                        .init(color: Color.white.opacity(0.06), location: 0.55),
                        .init(color: CountdownPalette.mix(gradient[0], Color.white, 0.55).opacity(0.75), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1.2
            )
        }
        .shadow(color: gradient[0].opacity(0.7), radius: 30)
        .accessibilityElement(children: .combine)
    }
}

/// Full-bleed photo whose bottom third melts into a blurred, color-tinted band for the text.
struct CountdownPhotoCardBackground: View {
    let image: UIImage
    let tint: Color

    var body: some View {
        let warm = CountdownPalette.mix(tint, Color(argb: 0xFF2A1408), 0.45)
        ZStack {
            Color.clear
                .overlay { Image(uiImage: image).resizable().scaledToFill() }
                .clipped()
            Color.clear
                .overlay { Image(uiImage: image).resizable().scaledToFill().blur(radius: 22) }
                .clipped()
                .mask {
                    LinearGradient(
                        stops: [.init(color: .clear, location: 0.55), .init(color: .black, location: 0.88)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.58),
                    .init(color: warm.opacity(0.82), location: 0.80),
                    .init(color: warm, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

/// The page behind the card: blurred photo, or the gradient's soft color blobs on #101114.
struct CountdownDetailBackdrop: View {
    let argb: UInt32
    let cover: UIImage?

    var body: some View {
        let g = CountdownPalette.gradient(for: argb)
        let hasPhoto = cover != nil
        ZStack {
            CountdownPalette.detailBackdrop
            if let cover {
                Color.clear
                    .overlay {
                        Image(uiImage: cover)
                            .resizable()
                            .scaledToFill()
                            .scaleEffect(1.5)
                            .blur(radius: 40)
                    }
                    .clipped()
                    .opacity(0.85)
            } else {
                g[2].opacity(0.92)
                GeometryReader { geo in
                    let w = geo.size.width
                    ZStack {
                        RadialGradient(colors: [g[0], g[0].opacity(0.35), Color.clear], center: UnitPoint(x: 0.15, y: 0.18), startRadius: 0, endRadius: w * 1.1)
                        RadialGradient(colors: [g[1], g[1].opacity(0.32), Color.clear], center: UnitPoint(x: 0.95, y: 0.55), startRadius: 0, endRadius: w * 1.05)
                        RadialGradient(colors: [CountdownPalette.mix(g[0], Color.white, 0.25), Color.clear], center: UnitPoint(x: 0.3, y: 1.0), startRadius: 0, endRadius: w * 0.9)
                    }
                }
            }
            LinearGradient(
                colors: [
                    Color.black.opacity(hasPhoto ? 0.34 : 0.18),
                    Color.black.opacity(0.10),
                    Color.black.opacity(hasPhoto ? 0.46 : 0.28),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

// MARK: - Details sheet

/// Read-only details (Android CountdownProjectDetails): info rows plus the reminders linked to it.
struct CountdownInfoSheet: View {
    let item: CountdownItem
    var isImported: Bool = false
    var onEdit: (() -> Void)? = nil

    @EnvironmentObject private var store: CountdownStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var timerStore: TimerStore
    @Environment(\.dismiss) private var dismiss
    @State private var showingReminderLink = false
    @State private var showingTimer = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        CountdownBadgeView(color: item.badgeColor, systemName: item.icon)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.headline)
                            Text(CountdownFormat.targetLabel(for: item))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    if item.hasDescription {
                        CountdownInfoTextRow(title: "Description", text: item.descriptionText)
                    }
                    LabeledContent("Repeat", value: CountdownFormat.repeatLabel(item.reminder.repeatRule))
                    LabeledContent("Early Reminder", value: EarlyReminder.label(item.reminder.earlyReminderMinutes))
                    if !item.reminder.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        CountdownInfoTextRow(title: "Notes", text: item.reminder.notes)
                    }
                    if !item.reminder.url.isEmpty {
                        if let url = URL(string: item.reminder.url) {
                            Link(destination: url) {
                                CountdownInfoTextRow(title: "URL", text: item.reminder.url)
                            }
                        } else {
                            CountdownInfoTextRow(title: "URL", text: item.reminder.url)
                        }
                    }
                }

                if !isImported {
                    linkedSection
                    timingSection
                    timeRecordsSection
                }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Label("Close", systemImage: "xmark")
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if !isImported {
                        Button {
                            showingReminderLink = true
                        } label: {
                            Label("Link Reminder", systemImage: "link.badge.plus")
                        }
                    }
                    if let onEdit {
                        Button("Edit", action: onEdit)
                    }
                }
            }
        }
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showingReminderLink) {
            CountdownReminderLinkView(itemId: item.id)
        }
        .linkedTimerScreen(isPresented: $showingTimer)
    }

    private var timerLink: TimerLink { FeatureTimerLinks.countdown(item) }

    private var timingSection: some View {
        Section("Timing") {
            Button {
                FeatureTimerLinks.open(timerLink, mode: .countdown, in: timerStore)
                showingTimer = true
            } label: {
                Label("Timer", systemImage: "timer")
            }
            Button {
                FeatureTimerLinks.open(timerLink, mode: .stopwatch, in: timerStore)
                showingTimer = true
            } label: {
                Label("Stopwatch", systemImage: "stopwatch")
            }
        }
    }

    private var timeRecordsSection: some View {
        let records = timerStore.logs.activeEntries
            .filter { $0.link.kind == .countdown && $0.link.targetId == item.id }
            .sorted { $0.startedAt > $1.startedAt }
        return Section("Time Records") {
            LabeledContent("Total", value: records.isEmpty
                           ? String(localized: "No records")
                           : timerLogWords(records.reduce(0) { $0 + $1.activeMs }))
            if records.isEmpty {
                Text("Completed timer sessions linked to this countdown appear here.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(records) { record in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(timerLogWords(record.activeMs))
                        Text(Date(timeIntervalSince1970: Double(record.startedAt) / 1000)
                            .formatted(date: .abbreviated, time: .shortened))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    // Android time-record rows: left swipe deletes (full swipe too).
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            // `logs` is a nested store, so tell this view's store to refresh.
                            timerStore.objectWillChange.send()
                            withAnimation { timerStore.logs.undo([record.id]) }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var linkedSection: some View {
        let linked = store.linkedReminders(for: item.id, in: reminderStore.lists)
        let remaining = linked.filter { !$0.reminder.completed }.count
        Section {
            if linked.isEmpty {
                Text("Use Add to Countdown in a reminder’s menu to link it here.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(linked) { ref in
                    linkedRow(ref)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                unlink(ref)
                            } label: {
                                Label("Unlink", systemImage: "link.slash")
                            }
                        }
                }
            }
        } header: {
            Text("Reminders · \(remaining) remaining")
        }
    }

    private func linkedRow(_ ref: ReminderRef) -> some View {
        let r = ref.reminder
        let listName = reminderStore.list(id: ref.listId)?.name ?? ""
        let status = r.completed ? String(localized: "Completed") : String(localized: "Not completed")
        let subtitle = [listName, status].filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 12) {
            Image(systemName: r.completed ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(r.completed ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title)
                    .foregroundStyle(r.completed ? Color.secondary : Color.primary)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let due = ReminderFormatting.dueText(r) {
                    Text(due)
                        .font(.footnote)
                        .foregroundStyle(r.isOverdue ? Color.red : Color.secondary)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    /// Android exposes this action in each linked reminder's detail card.  Keeping the reminder
    /// itself intact is important: only its relation to this countdown is removed.
    private func unlink(_ ref: ReminderRef) {
        var reminder = ref.reminder
        guard reminder.countdownId == item.id else { return }
        reminder.countdownId = nil
        reminderStore.updateReminder(reminder, in: ref.listId)
    }
}

/// Title over a multi-line value.
private struct CountdownInfoTextRow: View {
    let title: LocalizedStringKey
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .foregroundStyle(Color.primary)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

#Preview("Detail card") {
    var r = Reminder(title: "Summer Holiday")
    r.dateEnabled = true
    r.dueAt = Calendar.current.date(byAdding: .day, value: 42, to: Date())
    let item = CountdownItem(reminder: r, descriptionText: "Beach, books and no alarms", icon: "airplane", colorArgb: 0xFF5AC8FA)
    return CountdownDetailCard(item: item, now: Date(), cover: nil)
        .padding()
        .background(Color.black)
}

#Preview("Details sheet") {
    var r = Reminder(title: "Exam")
    r.dateEnabled = true
    r.timeEnabled = true
    r.dueAt = Date().addingTimeInterval(86_400 * 5)
    return CountdownInfoSheet(item: CountdownItem(reminder: r, icon: "graduationcap.fill"))
        .environmentObject(CountdownStore())
        .environmentObject(ReminderStore())
        .environmentObject(CalendarStore(preview: false))
        .environmentObject(TimerStore())
}
