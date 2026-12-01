import SwiftUI
import UIKit

/// Full-screen "lifted card" for one countdown (Android CountdownDetailScreen / CoverDetailScreen):
/// cover photo or color gradient with a big icon, the title, the big number and the date lines.
struct CountdownItemDetailView: View {
    let route: CountdownRoute

    @EnvironmentObject private var store: CountdownStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore

    @State private var now = Date()
    @State private var showInfo = false
    @State private var editAfterInfo = false
    @State private var editorTarget: CountdownEditorTarget?
    @State private var cardSize: CGSize = .zero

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
                .measurePreviewCard($cardSize)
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
                PreviewCardShareButton(size: cardSize) {
                    CountdownDetailCard(item: item, now: now, cover: cover)
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .tint(.primary)
            }
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            #endif
            ToolbarItem(placement: .topBarTrailing) {
                Button("Details") { showInfo = true }.tint(.primary)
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
    }
}


private struct PreviewCardSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}

extension View {
    func measurePreviewCard(_ size: Binding<CGSize>) -> some View {
        background(GeometryReader { geometry in
            Color.clear.preference(key: PreviewCardSizeKey.self, value: geometry.size)
        })
        .onPreferenceChange(PreviewCardSizeKey.self) { size.wrappedValue = $0 }
    }
}

/// Share the same card and dimensions shown in the preview.
struct PreviewCardShareButton<Card: View, Label: View>: View {
    let size: CGSize
    @ViewBuilder let card: () -> Card
    @ViewBuilder let label: () -> Label
    @Environment(\.displayScale) private var displayScale
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var image: UIImage?
    @State private var showingShare = false

    var body: some View {
        Button {
            guard size.width > 0, size.height > 0 else { return }
            let renderer = ImageRenderer(content: card()
                .frame(width: size.width, height: size.height)
                .environment(\.locale, locale)
                .environment(\.colorScheme, colorScheme)
                .environment(\.dynamicTypeSize, dynamicTypeSize)
                .environment(\.layoutDirection, layoutDirection))
            renderer.scale = displayScale
            guard let rendered = renderer.uiImage else { return }
            image = rendered
            showingShare = true
        } label: { label() }
        .disabled(size.width <= 0 || size.height <= 0)
        .sheet(isPresented: $showingShare) {
            if let image { ActivitySheet(items: [image]) }
        }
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
        .shadow(color: (cover?.dominantCoverColor ?? gradient[0]).opacity(0.75), radius: 30)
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
                        .tint(.primary)
                    }
                    if let onEdit {
                        Button("Edit", action: onEdit).tint(.primary)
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

extension UIImage {
    /// Derives the card accent from the average cover color.
    var dominantCoverColor: Color? {
        guard let image = cgImage else { return nil }
        let side = 12
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let rendered = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4, space: colorSpace,
                                          bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard rendered else { return nil }
        var red = 0, green = 0, blue = 0, alpha = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            red += Int(pixels[i])
            green += Int(pixels[i + 1])
            blue += Int(pixels[i + 2])
            alpha += Int(pixels[i + 3])
        }
        guard alpha > 0 else { return nil }
        let weight = CGFloat(alpha)
        let tint = UIColor(red: CGFloat(red) / weight, green: CGFloat(green) / weight, blue: CGFloat(blue) / weight, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        guard tint.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil) else { return nil }
        return Color(hue: Double(hue), saturation: Double(min(saturation * 1.25, 1)),
                     brightness: Double(min(max(brightness, 0.55), 0.95)))
    }
}
