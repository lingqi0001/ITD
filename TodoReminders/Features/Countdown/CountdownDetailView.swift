import SwiftUI
import UIKit

/// Full-screen "lifted card" for one countdown (Android CountdownDetailScreen / CoverDetailScreen):
/// cover photo or color gradient with a big icon, the title, the big number and the date lines.
struct CountdownItemDetailView: View {
    let route: CountdownRoute

    @EnvironmentObject private var store: CountdownStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appChrome) private var chrome
    @AppStorage("navigation.timer") private var showTimerTab = true
    @Environment(\.colorScheme) private var appColorScheme

    @State private var now = Date()
    @State private var showSkin = false
    @State private var showPosterEditor = false
    @State private var showInfo = false
    @State private var sourceSheet: CalendarSheet?
    @State private var openTimerAfterDetails = false
    @State private var showingTimer = false
    @State private var pager = CountdownPreviewPager()
    @State private var cardFrame: CGRect = .zero
    @State private var pageFrame: CGRect = .zero

    private var resolved: CountdownItem? {
        switch route {
        case .own(let id):
            return store.item(id: id)
        case .imported(let id):
            return importedItem(id: id)?.item
        }
    }

    private func importedItem(id: String) -> CountdownImportedItem? {
        store.importedItems(
            from: reminderStore.lists,
            events: calendarStore.events,
            calendars: calendarStore.calendars,
            now: now
        ).first { $0.id == id }
    }

    /// Calendar event behind an imported row: "Add to Reminders Home" pins it into Countdowns first.
    private var homeWidgetEventId: String? {
        guard case .imported(let id) = route else { return nil }
        return importedItem(id: id)?.eventId
    }

    private func showDetails() {
        switch route {
        case .own:
            showInfo = true
        case .imported(let id):
            guard let source = importedItem(id: id)?.source else { return }
            switch source {
            case .reminder(_, let reminderId):
                sourceSheet = .viewReminder(id: reminderId)
            case .event(let eventId):
                sourceSheet = .viewEvent(id: eventId)
            }
        }
    }

    private func infoDismissed() {
        guard openTimerAfterDetails else { return }
        openTimerAfterDetails = false
        if showTimerTab, let chrome {
            dismiss()
            if chrome.tab != .timer { chrome.select(.timer) }
        } else {
            showingTimer = true
        }
    }

    var body: some View {
        Group {
            if let item = resolved {
                content(item)
            } else {
                ContentUnavailableView("Countdown Not Found", systemImage: "hourglass")
            }
        }
        .sheet(isPresented: $showInfo, onDismiss: infoDismissed) {
            Group {
                if case .own(let id) = route, let item = store.item(id: id) {
                    CountdownInfoSheet(item: item) {
                        openTimerAfterDetails = true
                        showInfo = false
                    }
                }
            }
            .appStores()
        }
        .calendarSheets($sourceSheet)
        .linkedTimerScreen(isPresented: $showingTimer)
        .sheet(isPresented: $showSkin) {
            CountdownSkinSheet {
                showSkin = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    showPosterEditor = true
                }
            }
        }
        .sheet(isPresented: $showPosterEditor) {
            if let item = resolved {
                EditorialEditorSheet(
                    item: item,
                    data: CountdownStyleData(item: item, now: now),
                    photo: CountdownCoverStore.image(for: item.imagePath, maxPixel: 1400)
                )
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .restoreTabBarOnInteractivePop(clearing: "countdown-preview")
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
    }

    private func content(_ item: CountdownItem) -> some View {
        let cover = CountdownCoverStore.image(for: item.imagePath, maxPixel: 1400)
        let pageDark = cover != nil || item.isTransparent || CountdownPalette.pageIsDark(item.resolvedArgb)
        let palette = CountdownStylePalette(argb: item.resolvedArgb)
        let data = CountdownStyleData(item: item, now: now)
        let appearance = CountdownPreviewAppearance(argb: item.resolvedArgb, cover: cover, transparent: item.isTransparent)
        let styles = CountdownPreviewStyle.allCases
        let selectedPage = pager.selectedPage
        let backdrop = CountdownDetailBackdrop(argb: item.resolvedArgb, cover: cover, transparent: item.isTransparent)
        return VStack(spacing: 0) {
            CountdownPreviewViewport(pager: pager, appearance: appearance) { style in
                CountdownDetailFace(style: style, item: item, now: now, cover: cover, palette: palette, data: data)
            }
            .background(GeometryReader { geometry in
                Color.clear.preference(key: PreviewCardFrameKey.self, value: geometry.frame(in: .global))
            })
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            CountdownPreviewPagerControls(pager: pager)
                .padding(.bottom, 6)
        }
        .liftedCardEntrance()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            backdrop.ignoresSafeArea()
                .background(GeometryReader { geometry in
                    Color.clear.preference(key: PreviewPageFrameKey.self, value: geometry.frame(in: .global))
                })
        }
        .onPreferenceChange(PreviewCardFrameKey.self) { frame in
            if let frame { cardFrame = frame }
        }
        .onPreferenceChange(PreviewPageFrameKey.self) { pageFrame = $0 }
        .onChange(of: item.id, initial: true) { _, id in
            let saved = CountdownPreviewStyleStore.get(id)
            pager.reset(to: styles.firstIndex(of: saved) ?? 0)
        }
        .onChange(of: selectedPage) { _, page in
            CountdownPreviewStyleStore.set(item.id, styles[page])
        }
        .onDisappear { pager.reset(to: pager.selectedPage) }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(pageDark ? .dark : .light, for: .navigationBar)
        // The Skin button comes and goes with the system's own toolbar item animation.
        .animation(.smooth, value: selectedPage != 0)
        .toolbar {
            if selectedPage != 0 {
                AppToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showSkin = true } label: {
                        Label("Editorial.skin", systemImage: "paintpalette")
                    }
                    .tint(.primary)
                }
                .pixelHidesGlass()
            }
            AppToolbarItemGroup(placement: .topBarTrailing) {
                PreviewCardShareMenu(size: pageFrame.size, menuColorScheme: appColorScheme) {
                    ZStack(alignment: .topLeading) {
                        backdrop
                        CountdownDetailFace(
                            style: styles[selectedPage], item: item, now: now, cover: cover, palette: palette, data: data
                        )
                        .modifier(appearance.frame(at: CGFloat(selectedPage)))
                        .frame(width: cardFrame.width, height: cardFrame.height)
                        .offset(x: cardFrame.minX - pageFrame.minX, y: cardFrame.minY - pageFrame.minY)
                    }
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .foregroundStyle(pageDark ? Color.white : Color.black)
                }
                .tint(.primary)
            }
            .pixelHidesGlass()
            // "Add to Home" was removed from the detail toolbar (Android); it stays in the list's long-press menu.
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            #endif
            AppToolbarItemGroup(placement: .topBarTrailing) {
                Button("Details", action: showDetails).tint(.primary)
            }
            .pixelHidesGlass()
        }
    }
}


private struct PreviewCardFrameKey: PreferenceKey {
    static var defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) { value = nextValue() ?? value }
}

private struct PreviewPageFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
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
        .activityShare(isPresented: $showingShare) { image.map { [$0] } ?? [] }
    }
}

/// Share menu for a countdown card (Android detail share menu): Save to Photos, or Share Image. The image is the
/// card exactly as shown in the preview. The menu itself follows the app's light / dark appearance.
struct PreviewCardShareMenu<Card: View, Label: View>: View {
    let size: CGSize
    let menuColorScheme: ColorScheme
    @ViewBuilder let card: () -> Card
    @ViewBuilder let label: () -> Label
    @Environment(\.displayScale) private var displayScale
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var image: UIImage?
    @State private var showingShare = false
    @State private var saveFailed = false

    var body: some View {
        Menu {
            Button {
                guard let rendered = render() else { return }
                PhotoLibrarySaver.save(rendered) { ok in
                    if ok {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        UIAccessibility.post(notification: .announcement, argument: String(localized: "CountdownShare.saved"))
                    } else {
                        saveFailed = true
                    }
                }
            } label: {
                SwiftUI.Label("CountdownShare.saveToPhotos", systemImage: "square.and.arrow.down")
            }
            Button {
                guard let rendered = render() else { return }
                image = rendered
                showingShare = true
            } label: {
                SwiftUI.Label("CountdownShare.shareImage", systemImage: "square.and.arrow.up")
            }
        } label: {
            label()
        }
        .environment(\.colorScheme, menuColorScheme)
        .disabled(size.width <= 0 || size.height <= 0)
        .activityShare(isPresented: $showingShare) { image.map { [$0] } ?? [] }
        .alert("CountdownShare.saveFailed", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func render() -> UIImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        let renderer = ImageRenderer(content: card()
            .frame(width: size.width, height: size.height)
            .environment(\.locale, locale)
            .environment(\.colorScheme, colorScheme)
            .environment(\.dynamicTypeSize, dynamicTypeSize)
            .environment(\.layoutDirection, layoutDirection))
        renderer.scale = displayScale
        return renderer.uiImage
    }
}

/// UIImageWriteToSavedPhotosAlbum needs an Objective-C target for its completion callback.
private final class PhotoLibrarySaver: NSObject {
    private let completion: (Bool) -> Void
    private static var pending: Set<PhotoLibrarySaver> = []

    private init(_ completion: @escaping (Bool) -> Void) {
        self.completion = completion
    }

    @MainActor
    static func save(_ image: UIImage, completion: @escaping (Bool) -> Void) {
        let saver = PhotoLibrarySaver(completion)
        pending.insert(saver)
        UIImageWriteToSavedPhotosAlbum(image, saver, #selector(saved(_:didFinishSavingWithError:contextInfo:)), nil)
    }

    @objc private func saved(_ image: UIImage, didFinishSavingWithError error: Error?, contextInfo: UnsafeRawPointer?) {
        let ok = error == nil
        DispatchQueue.main.async {
            self.completion(ok)
            PhotoLibrarySaver.pending.remove(self)
        }
    }
}

private struct CountdownTitleGeometryReportKey: EnvironmentKey {
    static let defaultValue: ((CGRect) -> Void)? = nil
}

extension EnvironmentValues {
    var countdownTitleGeometryReport: ((CGRect) -> Void)? {
        get { self[CountdownTitleGeometryReportKey.self] }
        set { self[CountdownTitleGeometryReportKey.self] = newValue }
    }
}

// MARK: - Card

/// The portrait card itself. Light gradients get dark text, photos and dark gradients white text.
struct CountdownDetailCard: View {
    let item: CountdownItem
    let now: Date
    let cover: UIImage?

    @Environment(\.countdownTitleGeometryReport) private var reportTitleGeometry

    var body: some View {
        let argb = item.resolvedArgb
        let gradient = CountdownPalette.gradient(for: argb)
        let transparent = item.isTransparent
        let lightCard = cover == nil && !transparent && CountdownPalette.isLight(argb)
        let textColor = lightCard ? Color(argb: 0xFF0B0F14) : Color.white
        let subText = textColor.opacity(0.78)
        let phrase = CountdownFormat.detailPhrase(for: item, now: now)
        let lines = CountdownFormat.dateLines(for: item, now: now)

        ZStack(alignment: .bottom) {
            if let cover {
                CountdownPhotoCardBackground(image: cover, tint: transparent ? nil : gradient[2])
            } else {
                if transparent {
                    // Plain layers rather than a Material so the shared image (ImageRenderer) matches.
                    LinearGradient(
                        colors: [Color.white.opacity(0.16), Color.white.opacity(0.07)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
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
                }
                ZStack {
                    Circle()
                        .fill(RadialGradient(colors: [Color.white.opacity(0.28), Color.clear], center: .center, startRadius: 0, endRadius: 130))
                        .frame(width: 260, height: 260)
                    AppSymbol(item.icon)
                        .frame(width: 168, height: 168)
                        .foregroundStyle(Color.black.opacity(0.28))
                        .blur(radius: 14)
                        .offset(y: 14)
                    AppSymbol(item.icon)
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
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("countdownCard")) } action: { rect in
                        reportTitleGeometry?(rect)
                    }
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
        .coordinateSpace(name: "countdownCard")
        .accessibilityElement(children: .combine)
    }
}

/// Full-bleed photo whose bottom third melts into a blurred, color-tinted band for the text.
/// A nil tint (the "Transparent" color) keeps only the blur and a light neutral scrim.
struct CountdownPhotoCardBackground: View {
    let image: UIImage
    let tint: Color?

    var body: some View {
        let warm = tint.map { CountdownPalette.mix($0, Color(argb: 0xFF2A1408), 0.45) }
            ?? Color.black.opacity(0.38)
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
    var transparent: Bool = false

    var body: some View {
        let g = CountdownPalette.gradient(for: argb)
        let hasPhoto = cover != nil
        ZStack {
            CountdownPalette.detailBackdrop
            if transparent && cover == nil {
                // No color: only a faint white glow on the dark page.
                GeometryReader { geo in
                    RadialGradient(colors: [Color.white.opacity(0.10), Color.clear], center: UnitPoint(x: 0.3, y: 0.2),
                                   startRadius: 0, endRadius: geo.size.width * 1.1)
                }
            } else if let cover {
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
    let onOpenTimer: () -> Void

    @EnvironmentObject private var store: CountdownStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var timerStore: TimerStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var showingReminderLink = false
    @State private var reminderSheet: CalendarSheet?
    @State private var pendingTimerMode: TimerMode?

    var body: some View {
        Group {
            if editing {
                CountdownItemEditor(original: store.item(id: item.id) ?? item)
            } else {
                details
            }
        }
        .presentationDragIndicator(.visible)
    }

    private var details: some View {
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

                linkedSection
                linkedEventsSection
                timingSection
                timeRecordsSection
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
                    .tint(.primary)
                    .keyboardShortcut(.cancelAction)
                }
                .pixelHidesGlass()
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        showingReminderLink = true
                    } label: {
                        Label("Link Reminder", systemImage: "link.badge.plus")
                    }
                    .tint(.primary)
                    Button("Edit") { editing = true }.tint(.primary)
                }
                .pixelHidesGlass()
            }
        }
        .sheet(isPresented: $showingReminderLink) {
            CountdownReminderLinkView(itemId: item.id).appStores()
        }
        .calendarSheets($reminderSheet)
        .alert(
            "End current timer?",
            isPresented: Binding(get: { pendingTimerMode != nil }, set: { if !$0 { pendingTimerMode = nil } }),
            presenting: pendingTimerMode
        ) { mode in
            Button("Cancel", role: .cancel) {}
            Button("Continue") { openTimer(mode) }
        } message: { _ in
            Text("End the current timer and switch to “\(item.title)”?")
        }
    }

    private var timerLink: TimerLink { FeatureTimerLinks.countdown(item) }

    private func requestTimer(_ mode: TimerMode) {
        let running = mode == .countdown ? timerStore.phase == .running : timerStore.stopwatch.running
        if running && timerStore.link(for: mode)?.sameTarget(timerLink) != true {
            pendingTimerMode = mode
        } else {
            openTimer(mode)
        }
    }

    private func openTimer(_ mode: TimerMode) {
        let link = timerLink
        if timerStore.link(for: mode)?.sameTarget(link) != true {
            if mode == .countdown {
                if timerStore.countdownActive { timerStore.cancelCountdown() }
                timerStore.clearActivePreset()
            } else if timerStore.stopwatch.running || timerStore.stopwatch.elapsedMs > 0 {
                timerStore.stopwatchReset()
            }
        }
        FeatureTimerLinks.open(link, mode: mode, in: timerStore)
        onOpenTimer()
    }

    private var timingSection: some View {
        Section("Timing") {
            Button { requestTimer(.countdown) } label: {
                Label("Timer", systemImage: "timer")
            }
            Button { requestTimer(.stopwatch) } label: {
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
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(timerLogWords(record.activeMs))
                            Text(Date(timeIntervalSince1970: Double(record.startedAt) / 1000)
                                .formatted(date: .abbreviated, time: .shortened))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: record.mode == .stopwatch ? "stopwatch" : "timer")
                    }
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
        if linked.isEmpty {
            Section {
                Text("Use Add to Countdown in a reminder’s menu to link it here.")
                    .foregroundStyle(.secondary)
            } header: {
                Text("Reminders · \(remaining) remaining")
            }
        } else {
            ForEach(linked) { ref in
                Section {
                    Button {
                        reminderSheet = .viewReminderDetails(id: ref.reminder.id)
                    } label: {
                        HStack {
                            linkedRow(ref)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            unlink(ref.reminder.id)
                        } label: {
                            Label("Unlink", systemImage: "link.slash")
                        }
                    }
                    Button {
                        unlink(ref.reminder.id)
                    } label: {
                        Label("Unlink", systemImage: "link.slash")
                    }
                } header: {
                    if ref.id == linked.first?.id {
                        Text("Reminders · \(remaining) remaining")
                    }
                }
            }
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

    /// Calendar events linked through an event's "Add to Countdown" menu.
    @ViewBuilder
    private var linkedEventsSection: some View {
        let events = calendarStore.linkedEvents(countdownId: item.id)
        if !events.isEmpty {
            ForEach(events) { event in
                Section {
                    Button {
                        reminderSheet = .viewEvent(id: event.id)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "calendar")
                                .font(.title3)
                                .foregroundStyle(calendarStore.color(for: event))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.title.isEmpty ? String(localized: "New Event") : event.title)
                                    .foregroundStyle(Color.primary)
                                Text(EventLabels.timeRange(EventRecurrence.occurrence(of: event, startingAt: nil), on: nil))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                Text(event.startAt.formatted(date: .abbreviated, time: .omitted))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            calendarStore.setCountdown(eventId: event.id, countdownId: nil)
                        } label: {
                            Label("Unlink", systemImage: "link.slash")
                        }
                    }
                    Button {
                        calendarStore.setCountdown(eventId: event.id, countdownId: nil)
                    } label: {
                        Label("Unlink", systemImage: "link.slash")
                    }
                } header: {
                    if event.id == events.first?.id {
                        Text("Events")
                    }
                }
            }
        }
    }

    private func unlink(_ reminderId: String) {
        guard let ref = reminderStore.reminder(id: reminderId),
              ref.reminder.countdownId == item.id else { return }
        var reminder = ref.reminder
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
        .modifier(CountdownPreviewAppearance(argb: item.resolvedArgb, cover: nil).frame(at: 0))
        .padding()
        .background(Color.black)
}

#Preview("Details sheet") {
    var r = Reminder(title: "Exam")
    r.dateEnabled = true
    r.timeEnabled = true
    r.dueAt = Date().addingTimeInterval(86_400 * 5)
    return CountdownInfoSheet(item: CountdownItem(reminder: r, icon: "graduationcap.fill"), onOpenTimer: {})
        .environmentObject(CountdownStore())
        .environmentObject(ReminderStore())
        .environmentObject(CalendarStore(preview: false))
        .environmentObject(TimerStore())
}

private final class DominantColorBox {
    let color: Color?
    init(_ color: Color?) { self.color = color }
}

private let dominantColorCache = NSCache<UIImage, DominantColorBox>()

extension UIImage {
    /// Derives the card accent from the average cover color. Cached per image: detail pages showing a running
    /// timer re-render every frame, and re-sampling the photo each time froze them.
    var dominantCoverColor: Color? {
        if let hit = dominantColorCache.object(forKey: self) { return hit.color }
        let color = computeDominantCoverColor()
        dominantColorCache.setObject(DominantColorBox(color), forKey: self)
        return color
    }

    private func computeDominantCoverColor() -> Color? {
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
