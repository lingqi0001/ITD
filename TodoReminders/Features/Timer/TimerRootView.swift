import SwiftUI
import UIKit
import AudioToolbox

// The Timer tab (Android TodoTimerScreen / StandardTimerContent / TimerStage / TimerButtons).
// Native chrome: NavigationStack, a segmented mode picker, Apple Clock style round buttons and sheets.

@MainActor
struct TimerRootView: View {
    /// A linked Focus presentation has its own exit; the main Timer tab has none.
    var onClose: (() -> Void)? = nil
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @Environment(\.appChrome) private var chrome
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openAppUtility) private var openUtility
    @State private var presetRequest: TimerPresetRequest?
    @State private var shortcutPage = 0
    @State private var sequenceRequest: IntervalEditorRequest?
    @State private var previewPreset: TimerPreset?
    @SceneStorage("timer.path") private var pathData = Data()
    @State private var presentedPath: [String] = []
    @State private var isFullscreen = false
    @State private var searchPresented = false
    @State private var searchText = ""
    @State private var editingReminderId: String?
    @Namespace private var zoom
    @Environment(\.appSkin) private var skin
    private static let modeRailInset: CGFloat = 12

    /// Android pixelStyle: the Pixel skin, or a shortcut whose own dial is a pixel one.
    private var pixelOn: Bool { store.pixelSkin(base: skin) == .pixel }

    private var pathBinding: Binding<[String]> {
        if onClose != nil { return $presentedPath }
        return Binding(get: { (try? JSONDecoder().decode([String].self, from: pathData)) ?? [] },
                       set: { pathData = (try? JSONEncoder().encode($0)) ?? Data() })
    }

    /// Android TimerModeRail: the three modes stacked on the left of wide pages.
    private func modeRail(_ palette: TimerPalette) -> some View {
        VStack(spacing: 6) {
            ForEach(TimerMode.allCases) { mode in
                let selected = store.mode == mode
                if pixelOn {
                    TimerPixelRailRow(title: mode.title, selected: selected) {
                        withAnimation(.easeOut(duration: 0.24)) { store.mode = mode }
                    }
                } else {
                Button { withAnimation(.easeOut(duration: 0.24)) { store.mode = mode } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: mode == .stopwatch ? "stopwatch" : (mode == .interval ? "arrow.triangle.2.circlepath" : "timer"))
                            .frame(width: 24)
                        Text(mode.title).font(.system(size: 17, weight: selected ? .semibold : .regular))
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 48)
                    .foregroundStyle(selected ? palette.navTint : .primary)
                    .pixelAwareBackground(selected ? Color(uiColor: .secondarySystemFill) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                }
            }
            Spacer()
        }.padding(.horizontal, Self.modeRailInset)
    }

    private func pageContent(palette: TimerPalette, pageColor: Color, dark: Bool) -> some View {
        ZStack {
            switch store.mode {
            case .countdown:
                CountdownPage(palette: palette, pageColor: pageColor, dark: dark,
                              onOpenPreset: openPreset,
                              onEditPreset: { presetRequest = TimerPresetRequest(preset: $0, isNew: false) },
                              onAddPreset: addPreset, shortcutPage: $shortcutPage)
            case .stopwatch:
                StopwatchPage(palette: TimerPalettes.palette(id: store.paletteId), pageColor: pageColor, dark: dark)
            case .interval:
                IntervalModePage(palette: TimerPalettes.palette(id: store.paletteId), pageColor: pageColor, dark: dark,
                                 onEdit: { sequenceRequest = IntervalEditorRequest(sequence: $0, isNew: false) })
            }
        }
        .id(store.mode)
        .transition(.identity)
    }

    /// Android onOpenShortcut: start right away, or show the lifted preview card first.
    private func openPreset(_ preset: TimerPreset) {
        if preset.startsImmediately {
            store.openPreset(preset)
        } else {
            previewPreset = preset
        }
    }

    private func addPreset() {
        var preset = TimerPreset(seconds: store.model.totalSeconds)
        preset.startsImmediately = false
        presetRequest = TimerPresetRequest(preset: preset, isNew: true)
    }

    private func performAddAction() {
        if store.mode == .interval {
            sequenceRequest = IntervalEditorRequest(sequence: .makeDefault(), isNew: true)
        } else {
            addPreset()
        }
    }

    @ToolbarContentBuilder
    private var legacyTrailingToolbar: some ToolbarContent {
        AppToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                openUtility(.timerSkin)
            } label: {
                TimerPixelToolbarIcon(systemName: "paintpalette", grid: PixelIconGrids.palette)
            }
            .tint(.primary)
            .accessibilityLabel("Skin")
            AppMenu {
                Button { openUtility(.sync) } label: { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
                Button { openUtility(.settings) } label: { Label("Settings", systemImage: "gearshape") }
            } label: { Image(systemName: "ellipsis") }
                .tint(.primary)
                .accessibilityLabel("More")
            Button {
                searchPresented = true
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .tint(.primary)
            .accessibilityLabel(Text("Search"))
            if addEnabled {
                Button(action: performAddAction) {
                    Image(systemName: "plus")
                }
                .tint(.primary)
                .accessibilityLabel(Text(store.mode == .interval ? "New Interval Timer" : "New Timer Shortcut"))
            }
        }
        .pixelHidesGlass()
        AppToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                isFullscreen = true
            } label: {
                TimerPixelToolbarIcon(systemName: "arrow.up.left.and.arrow.down.right", grid: PixelIconGrids.enterFullscreen)
            }
            .tint(.primary)
            .accessibilityLabel("Enter Full Screen")
            .disabled(store.mode == .interval && !store.interval.active)
        }
        .pixelHidesGlass()
    }

    private var forcedScheme: ColorScheme? {
        guard store.mode == .countdown, let theme = store.activePreset?.theme else { return nil }
        switch theme { case .system: return nil; case .light: return .light; case .dark: return .dark }
    }

    /// Android shows a running shortcut's name as the page title.
    private var screenTitle: String {
        if store.mode == .countdown, let preset = store.activePreset {
            return preset.displayTitle(String(localized: "Timer"))
        }
        return String(localized: "Timer")
    }

    private var usesContentTitle: Bool {
        #if targetEnvironment(macCatalyst)
        onClose == nil
        #else
        false
        #endif
    }

    /// What the floating "+" adds here: a shortcut on the Timer page, a routine on the Interval list.
    private var addEnabled: Bool {
        switch store.mode {
        case .countdown: return true
        case .interval: return !store.interval.active
        case .stopwatch: return false
        }
    }

    var body: some View {
        let _ = DiagLog.shared.count("TimerRootView.body")
        let dark = colorScheme == .dark
        let palette = store.palette
        let pageColor = TimerChrome.pageColor(dark: dark)
        NavigationStack(path: pathBinding) {
            ZStack {
            GeometryReader { geo in
                let sidebarOpen = sizeClass == .regular && (chrome?.sidebarExpanded == true)
                // Only keep the side mode rail when enough width remains for both the rail and the two-pane stage.
                let wide = sidebarOpen ? geo.size.width >= 890 : geo.size.width >= 700
                let windowLandscape = (geo.size.width + (sidebarOpen ? 321 : 0)) > geo.size.height
                ZStack {
                    TimerPageBackground(palette: palette, dark: dark)
                    if wide {
                        HStack(spacing: 0) {
                            modeRail(palette)
                                .frame(width: 190)
                                .padding(.top, 12)
                            pageContent(palette: palette, pageColor: pageColor, dark: dark)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .chromeBottomClearance()
                    } else {
                        VStack(spacing: 8) {
                            Group {
                                if pixelOn {
                                    TimerPixelModeSwitch(selection: $store.mode)
                                } else {
                                    TimerModeSwitch(selection: $store.mode, tint: palette.navTint)
                                }
                            }
                                .frame(maxWidth: 480)
                                .padding(.horizontal, 16)
                            pageContent(palette: palette, pageColor: pageColor, dark: dark)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        // Keeps Start/Stop above the floating tab bar and "+".
                        .chromeBottomClearance()
                    }
                }
                .environment(\.timerWindowLandscape, windowLandscape)
                .animation(.easeOut(duration: 0.24), value: store.mode)
            }
                if searchPresented && !searchText.isEmpty {
                    HomeSearchResults(query: searchText) { editingReminderId = $0 }
                        .scrollContentBackground(.hidden)
                        .background(Color(.systemBackground))
                        .transition(.opacity)
                }
            }
            #if targetEnvironment(macCatalyst)
            .safeAreaInset(edge: .top, spacing: 0) {
                if usesContentTitle {
                    Text(screenTitle)
                        .font(.largeTitle.bold())
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Self.modeRailInset)
                        .padding(.vertical, 4)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            #endif
            .animation(.easeOut(duration: 0.2), value: searchPresented && !searchText.isEmpty)
            .bottomSearchBar(isPresented: $searchPresented, text: $searchText)
            .chromeSuppressed(.timer, "timer-search", searchPresented)
            .navigationTitle(usesContentTitle ? "" : screenTitle)
            .appUtilityNavigation()
            .navigationBarTitleDisplayMode(usesContentTitle ? .inline : .large)
            .toolbar {
                if let onClose {
                    AppToolbarItemGroup(placement: .topBarLeading) {
                        Button(action: onClose) { Image(systemName: "xmark") }
                            .tint(.primary)
                            .accessibilityLabel(Text("Close"))
                            .keyboardShortcut(.cancelAction)
                    }
                    .pixelHidesGlass()
                }
                #if compiler(>=6.2)
                if #available(iOS 26.0, *) {
                    // Keep the trailing bar as one stable ToolbarItem with shared background hidden so
                    // UINavigationBar never runs Liquid Glass platter morphing across the left pill and
                    // the fullscreen button; the left pill expands/collapses "+" itself.
                    ToolbarItem(placement: .topBarTrailing) {
                        TimerTrailingGlassBar(
                            addEnabled: addEnabled,
                            addLabel: store.mode == .interval ? "New Interval Timer" : "New Timer Shortcut",
                            fullscreenDisabled: store.mode == .interval && !store.interval.active,
                            onSkin: { openUtility(.timerSkin) },
                            onSync: { openUtility(.sync) },
                            onSettings: { openUtility(.settings) },
                            onSearch: { searchPresented = true },
                            onAdd: performAddAction,
                            onFullscreen: { isFullscreen = true }
                        )
                        .modifier(MacTimerToolbarFit())
                    }
                    .sharedBackgroundVisibility(.hidden)
                } else {
                    legacyTrailingToolbar
                }
                #else
                legacyTrailingToolbar
                #endif
            }
            .navigationDestination(for: String.self) { id in
                IntervalDetailView(sequenceId: id, onEdit: { sequenceRequest = IntervalEditorRequest(sequence: $0, isNew: false) })
                    .zoomDestination(id: id, in: zoom)
            }
            .environment(\.zoomNamespace, zoom)
            .sidebarToggleButton(enabled: onClose == nil && chrome != nil)
        }
        .tint(palette.navTint)
        .preferredColorScheme(forcedScheme)
        .chromeDepth(.timer, pathBinding.wrappedValue.count)
        .chromeSuppressed(.timer, "timer-fullscreen", isFullscreen)
        .onChromePopToRoot(.timer) { pathBinding.wrappedValue = [] }
        .onChange(of: palette.navTint, initial: true) { _, tint in chrome?.setNavTint(tint, for: .timer) }
        .onAppear { store.attachReminderStore(reminderStore) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.processPendingReminderCompletions() }
        }
        .sheet(item: Binding(get: { editingReminderId.map(TimerSearchEdit.init) },
                             set: { editingReminderId = $0?.id })) { edit in
            ReminderEditorView(mode: .edit(reminderId: edit.id)).appStores()
        }
        .sheet(item: $presetRequest) { req in
            TimerPresetEditor(
                original: req.preset, isNew: req.isNew,
                onSave: { preset in
                    store.savePreset(preset)
                    if req.isNew, let index = store.presets.firstIndex(where: { $0.id == preset.id }) {
                        shortcutPage = index / TimerShortcutGrid.pageSize
                    }
                },
                onDelete: { store.deletePreset(req.preset) }
            )
            .environmentObject(store)
            .appStores()
        }
        .sheet(item: $sequenceRequest) { req in
            IntervalEditorView(
                original: req.sequence, isNew: req.isNew,
                onSave: { store.saveSequence($0) },
                onDelete: {
                    store.deleteSequence(req.sequence)
                    pathBinding.wrappedValue.removeAll()
                }
            )
            .appStores()
        }
        .fullScreenCover(item: $previewPreset) { preset in
            TimerPresetPreview(
                preset: preset,
                palette: preset.paletteId.map { TimerPalettes.palette(id: $0) } ?? store.palette,
                onStart: {
                    previewPreset = nil
                    var started = preset
                    started.startsImmediately = true
                    store.openPreset(started)
                },
                onEdit: {
                    previewPreset = nil
                    presetRequest = TimerPresetRequest(preset: preset, isNew: false)
                },
                onClose: { previewPreset = nil }
            )
            .appStores()
        }
        .fullScreenCover(isPresented: $isFullscreen) {
            TimerFullscreenView(onDismiss: { isFullscreen = false })
                .environmentObject(store)
                .environmentObject(reminderStore)
                .environmentObject(calendarStore)
                .environmentObject(countdownStore)
                .preferredColorScheme(forcedScheme)
                .appStores()
        }
        .alert("Timer", isPresented: $store.doneAlertPending) {
            Button("Repeat") { store.startCountdown() }
            Button("OK", role: .cancel) {}
        } message: {
            Text("Time's Up")
        }
        // Done: repeat the alarm sound (and vibration) until the alert is dismissed.
        .task(id: store.doneAlertPending) {
            guard store.doneAlertPending else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            for _ in 0..<24 {
                if Task.isCancelled || !store.doneAlertPending { break }
                AudioServicesPlayAlertSound(SystemSoundID(1005))
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }
        }
        // While setting a time: let the dial's angular speed decay every frame (Android model.tick loop).
        .task(id: store.phase == .setup) {
            guard store.phase == .setup else { return }
            while !Task.isCancelled {
                store.model.tick(nowMs: TimerClock.nowMs())
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
        }
        .onChange(of: store.intervalPhaseChange) { _, _ in
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            AudioServicesPlayAlertSound(SystemSoundID(1005))
        }
        .onChange(of: store.keepScreenOn, initial: true) { _, on in
            UIApplication.shared.isIdleTimerDisabled = on
        }
        // A shortcut may opt into Android's auto-fullscreen behaviour. Only enter after
        // the run has actually begun, so choosing a non-starting preset remains editable.
        .onChange(of: store.phase) { _, phase in
            guard phase == .running, store.activePreset?.autoFullscreen == true else { return }
            isFullscreen = true
        }
        // Pixel: the whole page, its sheets and covers follow the palette and the effective skin (a shortcut may force one).
        .environment(\.pixelPalette, palette)
        .environment(\.appSkin, store.pixelSkin(base: skin))
    }
}

/// Stopwatch / Timer / Interval as a glass capsule with a sliding platter (Android TimerModeSwitch, 36 dp).
struct TimerModeSwitch: View {
    @Binding var selection: TimerMode
    let tint: Color
    @Namespace private var platter

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TimerMode.allCases) { mode in
                let selected = selection == mode
                Button {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) { selection = mode }
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    Text(mode.title)
                        .font(.system(size: 14, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? tint : Color.primary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if selected {
                                Capsule(style: .continuous)
                                    .pixelFill(Color(uiColor: .secondarySystemFill))
                                    .padding(3)
                                    .matchedGeometryEffect(id: "mode", in: platter)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .frame(height: 36)
        .reminderGlass(cornerRadius: 18)
    }
}

#if compiler(>=6.2)
/// Mac test switch (`MacGlass.timerToolbarFitKey`): when on, the strip keeps its full content width instead
/// of taking whatever width the title bar offers. Off, and on iPhone / iPad, nothing changes.
private struct MacTimerToolbarFit: ViewModifier {
    @AppStorage(MacGlass.timerToolbarFitKey) private var fit = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if MacGlass.isMac && fit {
            content.fixedSize()
        } else {
            content
        }
    }
}

/// Self-contained iOS 26 trailing toolbar: keeps the left action pill and the fullscreen button in
/// separate glass layers so adding/removing "+" smoothly expands the left pill without merging across the gap.
@available(iOS 26.0, *)
private struct TimerTrailingGlassBar: View {
    let addEnabled: Bool
    let addLabel: LocalizedStringKey
    let fullscreenDisabled: Bool
    let onSkin: () -> Void
    let onSync: () -> Void
    let onSettings: () -> Void
    let onSearch: () -> Void
    let onAdd: () -> Void
    let onFullscreen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showPlus = false
    @State private var reservePlusSlot = false

    private let slotWidth: CGFloat = 38
    private let pillPadding: CGFloat = 4
    private let barHeight: CGFloat = 44
    private var expandedPillWidth: CGFloat { slotWidth * 4 + pillPadding * 2 }

    var body: some View {
        HStack(spacing: 8) {
            leftPill
            Button(action: onFullscreen) {
                TimerPixelToolbarIcon(systemName: "arrow.up.left.and.arrow.down.right", grid: PixelIconGrids.enterFullscreen)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: barHeight, height: barHeight)
                    .contentShape(Circle())
            }
            .buttonStyle(AppToolbarCellStyle())
            .opacity(fullscreenDisabled ? 0.38 : 1)
            .disabled(fullscreenDisabled)
            .glassOrPixel(in: Circle(), interactive: !fullscreenDisabled)
            .accessibilityLabel("Enter Full Screen")
        }
        .onAppear {
            showPlus = addEnabled
            reservePlusSlot = addEnabled
        }
        .onChange(of: addEnabled) { _, on in
            if reduceMotion {
                showPlus = on
                reservePlusSlot = on
                return
            }
            if on {
                reservePlusSlot = true
                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                    showPlus = true
                }
            } else {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                    showPlus = false
                }
            }
        }
        .task(id: addEnabled) {
            guard !addEnabled, reservePlusSlot, !reduceMotion else { return }
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled, !addEnabled else { return }
            reservePlusSlot = false
        }
    }

    private var leftPill: some View {
        HStack(spacing: 0) {
            Button(action: onSkin) {
                TimerPixelToolbarIcon(systemName: "paintpalette", grid: PixelIconGrids.palette)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: slotWidth, height: barHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AppToolbarCellStyle())
            .accessibilityLabel("Skin")

            AppMenu {
                Button(action: onSync) { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
                Button(action: onSettings) { Label("Settings", systemImage: "gearshape") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: slotWidth, height: barHeight)
                    .contentShape(Rectangle())
            }
            .tint(.primary)
            .accessibilityLabel("More")

            Button(action: onSearch) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: slotWidth, height: barHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AppToolbarCellStyle())
            .accessibilityLabel(Text("Search"))

            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: slotWidth, height: barHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AppToolbarCellStyle())
            .scaleEffect(showPlus ? 1 : 0.35)
            .opacity(showPlus ? 1 : 0)
            .frame(width: showPlus ? slotWidth : 0, height: barHeight)
            .clipped()
            .disabled(!showPlus)
            .accessibilityHidden(!showPlus)
            .accessibilityLabel(Text(addLabel))
        }
        .padding(.horizontal, pillPadding)
        .frame(height: barHeight)
        .pixelAwareClip(Capsule())
        .glassOrPixel(in: Capsule())
        .pixelToolbarScope(cellWidth: slotWidth)
        // Hold the expanded slot width while shrinking so UIKit doesn't clip the left edge mid-animation.
        .frame(minWidth: reservePlusSlot ? expandedPillWidth : nil, alignment: .trailing)
        .animation(nil, value: reservePlusSlot)
    }
}
#endif

/// A native full-screen presentation that keeps the same state and controls while
/// removing navigation chrome; the Close button deliberately remains discoverable.
@MainActor
private struct TimerFullscreenView: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isPixel) private var isPixel
    let onDismiss: () -> Void

    var body: some View {
        let dark = colorScheme == .dark
        let palette = store.palette
        let pageColor = TimerChrome.pageColor(dark: dark)
        ZStack(alignment: .topTrailing) {
            TimerPageBackground(palette: palette, dark: dark)
            Group {
                switch store.mode {
                case .countdown:
                    CountdownPage(palette: palette, pageColor: pageColor, dark: dark,
                                  onOpenPreset: { _ in }, onEditPreset: { _ in }, onAddPreset: {},
                                  shortcutPage: .constant(0), fullscreen: true)
                case .stopwatch:
                    StopwatchPage(palette: TimerPalettes.palette(id: store.paletteId), pageColor: pageColor, dark: dark, fullscreen: true)
                case .interval:
                    IntervalModePage(palette: TimerPalettes.palette(id: store.paletteId), pageColor: pageColor, dark: dark, onEdit: { _ in })
                }
            }
            .padding(.top, 24)
            Group {
                if isPixel {
                    PixelIconButton(grid: PixelIconGrids.exitFullscreen, size: CGSize(width: 48, height: 46),
                                    label: "Exit Full Screen", action: onDismiss)
                } else {
                    Button(action: onDismiss) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.headline.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                    .reminderGlass(cornerRadius: 22)
                    .accessibilityLabel("Exit Full Screen")
                }
            }
            .padding(.top, 18)
            .padding(.trailing, 20)
        }
        .ignoresSafeArea()
        .persistentSystemOverlays(.hidden)
        .statusBarHidden(true)
    }
}

// MARK: - Timer stage

private struct TimerWindowLandscapeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var timerWindowLandscape: Bool {
        get { self[TimerWindowLandscapeKey.self] }
        set { self[TimerWindowLandscapeKey.self] = newValue }
    }
}

/// Keeps the action row visible while the dial and shortcuts share the remaining space.
@MainActor
private struct TimerStage<Dial: View, Shortcuts: View, Controls: View>: View {
    let mode: TimerMode
    let fullscreen: Bool
    let dial: (CGFloat, CGFloat) -> Dial
    @ViewBuilder let shortcuts: () -> Shortcuts
    @ViewBuilder let controls: () -> Controls
    @Environment(\.timerWindowLandscape) private var windowLandscape

    private var linkHeader: some View {
        TimerLinkHeader(mode: mode, fullscreen: fullscreen)
    }

    var body: some View {
        GeometryReader { area in
            let width = area.size.width
            let height = area.size.height
            if width >= 700 || (width >= 480 && (width > height || windowLandscape)) {
                let compactTwoPane = width < 700
                let gap: CGFloat = compactTwoPane ? 16 : 32
                let trailingPad: CGFloat = compactTwoPane ? 12 : 24
                let dialWidth = min((width - (compactTwoPane ? 28 : 56)) * (compactTwoPane ? 0.50 : 0.55), 720)
                HStack(spacing: gap) {
                    dial(dialWidth, height)
                    ScrollView {
                        VStack(spacing: 10) {
                            linkHeader
                            footer
                        }
                        .frame(minHeight: height, alignment: .center)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxWidth: 420)
                    .padding(.trailing, trailingPad)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { viewport in
                    let minHeight: CGFloat = fullscreen ? 160 : 220
                    let content = VStack(spacing: 10) {
                        linkHeader
                        GeometryReader { dialArea in
                            dial(dialArea.size.width, dialArea.size.height)
                        }
                    }
                    .frame(height: max(viewport.size.height, minHeight))
                    if viewport.size.height < minHeight {
                        ScrollView {
                            content
                        }
                        .scrollBounceBehavior(.basedOnSize)
                    } else {
                        content
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 10) { footer }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            shortcuts()
            controls()
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 16)
    }
}

// MARK: - Countdown page

@MainActor
private struct CountdownPage: View {
    @EnvironmentObject private var store: TimerStore
    let palette: TimerPalette
    let pageColor: Color
    let dark: Bool
    let onOpenPreset: (TimerPreset) -> Void
    let onEditPreset: (TimerPreset) -> Void
    let onAddPreset: () -> Void
    @Binding var shortcutPage: Int
    var fullscreen = false

    /// Shortcuts only make sense before a run (Android shownShortcuts).
    private var showsShortcuts: Bool {
        !fullscreen && (store.phase == .setup || store.phase == .done)
    }

    var body: some View {
        TimerStage(mode: .countdown, fullscreen: fullscreen, dial: dial) {
            // No shortcuts → show nothing; new shortcuts are added from the top bar "+".
            if showsShortcuts && !store.presets.isEmpty {
                TimerShortcutGrid(onOpen: onOpenPreset, onEdit: onEditPreset, page: $shortcutPage)
                    .transition(.opacity)
            }
        } controls: {
            controls
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: showsShortcuts)
    }

    private func dial(width: CGFloat, height: CGFloat) -> some View {
        TimerLive(clock: store.frames) { liveDial(width: width, height: height) }
    }

    @ViewBuilder private func liveDial(width: CGFloat, height: CGFloat) -> some View {
        let dialSize = TimerChrome.fitDial(width: width, height: height, minSize: 200)
        let ctx = TimerFaceContext(
            dialSize: dialSize, availableWidth: width, phase: store.phase,
            progress: store.countdownProgress, runGeneration: store.runGeneration,
            restartedFromDone: store.restartedFromDone, remainingMs: store.remainingMs,
            configuredSeconds: store.configuredSeconds, animated: false,
            seconds: store.shownSeconds, palette: palette, pageColor: pageColor, dark: dark
        )
        TimerFaceView(style: store.activeStyle, ctx: ctx, model: store.model,
                      onPrimary: { store.countdownPrimary() }, onTick: { TimerHaptics.tick($0) })
            .frame(width: width, height: height)
            .id(store.activeStyle)
            // Android: new face fades + springs in from 0.9, the old one fades out shrinking to 0.94.
            .transition(.asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.9)),
                removal: .opacity.combined(with: .scale(scale: 0.94))
            ))
            .animation(.spring(response: 0.45, dampingFraction: 0.78), value: store.activeStyle)
    }

    /// Start / Pause / Resume / Restart plus the round Stop (Android StandardTimerContent controls).
    private var controls: some View {
        let (icon, label) = primary(store.phase)
        return TimerButtons(accent: palette.accent, icon: icon, label: label, onPrimary: {
            store.countdownPrimary(); TimerHaptics.tap()
        }, trailing: {
            TimerIconButton(icon: "stop.fill",
                            label: store.phase == .setup ? LocalizedStringKey("Reset") : LocalizedStringKey("Cancel")) {
                store.cancelCountdown(); TimerHaptics.tap()
            }
        })
    }

    private func primary(_ phase: TimerPhase) -> (String, String) {
        switch phase {
        case .setup: ("play.fill", String(localized: "Start"))
        case .running: ("pause.fill", String(localized: "Pause"))
        case .paused: ("play.fill", String(localized: "Resume"))
        case .done: ("arrow.counterclockwise", String(localized: "Restart"))
        }
    }
}

// MARK: - Stopwatch page

@MainActor
private struct StopwatchPage: View {
    @EnvironmentObject private var store: TimerStore
    let palette: TimerPalette
    let pageColor: Color
    let dark: Bool
    var fullscreen = false

    var body: some View {
        TimerStage(mode: .stopwatch, fullscreen: fullscreen, dial: dial) {
            lapsList
        } controls: {
            controls
        }
    }

    @ViewBuilder private var lapsList: some View {
        let sw = store.stopwatch
        StopwatchLapsList(
            laps: sw.laps,
            hasActivity: sw.running || sw.elapsedMs > 0,
            accent: palette.accent,
            dark: dark
        )
        .equatable()
    }

    private func dial(width: CGFloat, height: CGFloat) -> some View {
        TimerLive(clock: store.frames) {
            let size = TimerChrome.fitDial(width: width, height: height, minSize: 180)
            StopwatchFace(face: store.style, elapsedMs: store.stopwatch.elapsedMs, running: store.stopwatch.running,
                          dialSize: size, availableWidth: width, palette: palette, pageColor: pageColor, dark: dark)
                .frame(width: width, height: height)
        }
    }

    /// Android: Start / Pause / Resume plus Lap while running or Reset when paused.
    private var controls: some View {
        let sw = store.stopwatch
        let (icon, label): (String, String) = sw.running ? ("pause.fill", String(localized: "Pause"))
            : (sw.elapsedMs > 0 ? ("play.fill", String(localized: "Resume")) : ("play.fill", String(localized: "Start")))
        let trailingIcon = sw.running ? "flag.fill" : "stop.fill"
        let trailingLabel: LocalizedStringKey = sw.running ? "Lap" : "Reset"
        return TimerButtons(accent: palette.accent, icon: icon, label: label, onPrimary: {
            store.stopwatchToggle(); TimerHaptics.tap()
        }, trailing: {
            TimerIconButton(icon: trailingIcon, label: trailingLabel, enabled: sw.running || sw.elapsedMs > 0) {
                store.stopwatchLapOrReset(); TimerHaptics.tap()
            }
        })
    }
}

/// Equatable lap list so 60 fps stopwatch ticks never re-render the ScrollView or completed rows.
@MainActor
private struct StopwatchLapsList: View, Equatable {
    let laps: [Int64]
    let hasActivity: Bool
    let accent: Color
    let dark: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.laps == rhs.laps && lhs.hasActivity == rhs.hasActivity && lhs.accent == rhs.accent && lhs.dark == rhs.dark
    }

    var body: some View {
        if !laps.isEmpty && hasActivity {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(laps.indices.reversed(), id: \.self) { index in
                        let prev = index > 0 ? laps[index - 1] : 0
                        let split = max(laps[index] - prev, 0)
                        let latest = index == laps.count - 1
                        HStack {
                            Text("Lap \(index + 1)")
                                .font(.subheadline.weight(latest ? .semibold : .regular))
                                .foregroundStyle(latest ? accent : .primary)
                            Spacer()
                            Text(TimerFormat.stopwatchMain(split) + TimerFormat.stopwatchFraction(split))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(latest ? accent : .secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                    }
                }
                .padding(.vertical, 6)
            }
            .frame(maxHeight: 112)
            .pixelAwareBackground(Color.primary.opacity(dark ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 24)
        }
    }
}

// MARK: - Shortcuts (Android TimerShortcutGrid)

/// Two columns, at most two rows per page, swiping between pages of four (Android TimerShortcutGrid):
/// flat 44 pt tiles with the title and the duration. Long-press for Move to Front / Edit / Delete.
@MainActor
private struct TimerShortcutGrid: View {
    @EnvironmentObject private var store: TimerStore
    let onOpen: (TimerPreset) -> Void
    let onEdit: (TimerPreset) -> Void
    @Binding var page: Int
    @State private var pendingDelete: TimerPreset?
    @StateObject private var shortcutReorder = ListRowReorder(isGrid: true)
    @Environment(\.isPixel) private var isPixel

    private static let rowHeight: CGFloat = 44
    static let pageSize = 4

    var body: some View {
        let items = shortcutReorder.landing.flatMap { $0.reordering(store.presets, by: \.id) } ?? store.presets
        let pages = stride(from: 0, to: items.count, by: Self.pageSize).map {
            Array(items[$0..<min($0 + Self.pageSize, items.count)])
        }
        let rows = min(2, (items.count + 1) / 2)
        let gridHeight = CGFloat(rows) * Self.rowHeight + CGFloat(max(rows - 1, 0)) * 4
        VStack(spacing: 7) {
            if pages.count == 1, let first = pages.first {
                shortcutPage(first, height: gridHeight, active: true)
            } else if pages.count > 1 {
                TabView(selection: $page) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, pageItems in
                        shortcutPage(pageItems, height: gridHeight, active: index == page)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: gridHeight)
                HStack(spacing: 4) {
                    ForEach(0..<pages.count, id: \.self) { i in
                        TimerPageDot(selected: i == page)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: page)
            }
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .onChange(of: pages.count, initial: true) { _, count in
            if page >= count { page = max(0, count - 1) }
        }
        .confirmationDialog("Delete Timer Shortcut?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { item in
            Button("Delete", role: .destructive) { store.deletePreset(item); pendingDelete = nil }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { item in
            Text(item.displayTitle(String(localized: "Timer")))
        }
    }

    private func shortcutPage(_ items: [TimerPreset], height: CGFloat, active: Bool) -> some View {
        let actions = ListRowDragActions { drop in
            guard let from = store.presets.firstIndex(where: { $0.id == drop.source }),
                  let to = store.presets.firstIndex(where: { $0.id == drop.target }) else { return }
            store.movePresets(from: IndexSet(integer: from), to: to + (drop.position == .after ? 1 : 0))
        }
        return ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 4) {
                ForEach(items) { item in
                    tile(item)
                        .listRowDrag(shortcutReorder, id: item.id, actions: actions, enabled: active)
                        .opacity(shortcutReorder.source == item.id ? 0 : 1)
                }
            }
        }
        .scrollDisabled(true)
        .scrollIndicators(.hidden)
        .frame(height: height)
    }

    @ViewBuilder private func tileLabel(_ item: TimerPreset) -> some View {
        if isPixel {
            TimerPixelShortcutLabel(title: item.displayTitle(String(localized: "Timer")), duration: TimerFormat.clock(item.seconds))
        } else {
            HStack(spacing: 5) {
                Text(item.displayTitle(String(localized: "Timer")))
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(TimerFormat.clock(item.seconds))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 110, alignment: .trailing)
                    .fixedSize()
            }
        }
    }

    private func tile(_ item: TimerPreset) -> some View {
        Button {
            onOpen(item)
            TimerHaptics.tap()
        } label: {
            tileLabel(item)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .modifier(TimerTileBackground())
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(TimerPressStyle())
        .appContextMenu {
            if store.presets.first?.id != item.id {
                Button { store.movePresetToFront(item) } label: { Label("Move to Front", systemImage: "pin") }
            }
            Button { onEdit(item) } label: { Label("Edit", systemImage: "info.circle") }
            Button { HomeWidgetBridge.requestAdd(HomeWidgetKind.timerShortcut.id(item.id)) } label: {
                Label(HomeWidgetStrings.addToHome, systemImage: HomeWidgetStrings.addToHomeSymbol)
            }
            ContextMenuDeleteButton { pendingDelete = item }
        }

    }
}

private extension Color {
    /// Packed ARGB like Android Color.toArgb(), for the countdown gradient helpers.
    var argbValue: UInt32 {
        let c = rgba
        func byte(_ v: Double) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return 0xFF00_0000 | byte(c.r) << 16 | byte(c.g) << 8 | byte(c.b)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// The lifted card for a shortcut that does not start immediately (Android TimerShortcutPreview):
/// palette gradient, big icon, the title, the duration and a Start pill.
@MainActor
struct TimerPresetPreview: View {
    let preset: TimerPreset
    let palette: TimerPalette
    let onStart: () -> Void
    let onEdit: () -> Void
    let onClose: () -> Void

    /// Android fluid zoom: dragging the card down shrinks it and lets go past a threshold to close.
    @State private var cardSize: CGSize = .zero
    @State private var dragDown: CGFloat = 0

    var body: some View {
        let argb = palette.accent.argbValue
        let title = preset.displayTitle(String(localized: "Timer"))
        let gradient = CountdownPalette.gradient(for: argb)
        let lightCard = CountdownPalette.isLight(argb)
        let textColor = lightCard ? Color(argb: 0xFF0B0F14) : Color.white
        let duration = TimerFormat.clock(preset.seconds)
        let card = ZStack(alignment: .bottom) {
                    LinearGradient(stops: [
                        .init(color: gradient[0], location: 0),
                        .init(color: gradient[1], location: 0.55),
                        .init(color: gradient[2], location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                    Image(systemName: preset.icon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 150, height: 150)
                        .foregroundStyle(Color.white)
                        .shadow(color: .black.opacity(0.25), radius: 14, y: 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.bottom, 170)
                    VStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 22, weight: .medium))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        Text(duration)
                            .font(.system(size: duration.count > 5 ? 56 : 76, weight: .heavy))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        if !preset.links.isEmpty {
                            Text(preset.links.map(\.titleSnapshot).joined(separator: " · "))
                                .font(.system(size: 14))
                                .foregroundStyle(textColor.opacity(0.78))
                                .lineLimit(2)
                        }
                        Button(action: onStart) {
                            Label("Start", systemImage: "play.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(textColor == .white ? Color.black : Color.white)
                                .padding(.horizontal, 24)
                                .padding(.vertical, 12)
                                .background(Capsule().pixelFill(textColor))
                        }
                        .buttonStyle(TimerPressStyle())
                        .padding(.top, 16)
                    }
                    .foregroundStyle(textColor)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 34)
                }
                .pixelAwareClip(RoundedRectangle(cornerRadius: 30, style: .continuous))
        return ZStack {
            LinearGradient(colors: [gradient[0], gradient[2], Color(argb: 0xFF101114)], startPoint: .topLeading, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Button(action: onClose) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .reminderGlass(cornerRadius: 22)
                    .accessibilityLabel("Back")
                    Spacer()
                    Button {
                        HomeWidgetBridge.requestAdd(HomeWidgetKind.timerShortcut.id(preset.id))
                    } label: {
                        Image(systemName: HomeWidgetStrings.addToHomeSymbol)
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .reminderGlass(cornerRadius: 22)
                    .accessibilityLabel(Text(HomeWidgetStrings.addToHome))
                    PreviewCardShareButton(size: cardSize) { card } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .reminderGlass(cornerRadius: 22)
                    Button(action: onEdit) {
                        Text("Edit")
                            .font(.system(size: 17, weight: .medium))
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                    }
                    .buttonStyle(.plain)
                    .reminderGlass(cornerRadius: 22)
                }
                .foregroundStyle(Color.primary)
                .tint(.primary)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)

                card
                    .measurePreviewCard($cardSize)
                .shadow(color: gradient[0].opacity(0.6), radius: 30)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 26)
                .liftedCardEntrance()
            }
        }
        .modifier(TimerPresetDragDismissModifier(dragDown: $dragDown, onClose: onClose))
        .preferredColorScheme(.dark)
    }

    private struct TimerPresetDragDismissModifier: ViewModifier {
        @Binding var dragDown: CGFloat
        let onClose: () -> Void

        @ViewBuilder
        func body(content: Content) -> some View {
            if #available(iOS 18.0, *) {
                // iOS 18+ uses native interactive zoom dismiss on fullScreenCover.
                content
            } else {
                content
                    .scaleEffect(1 - min(dragDown, 400) / 2000, anchor: .top)
                    .offset(y: dragDown)
                    .gesture(
                        DragGesture(minimumDistance: 12)
                            .onChanged { value in
                                guard value.translation.height > 0, abs(value.translation.height) > abs(value.translation.width) else { return }
                                dragDown = value.translation.height
                            }
                            .onEnded { value in
                                if value.translation.height > 140 || value.predictedEndTranslation.height > 420 {
                                    onClose()
                                } else {
                                    withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { dragDown = 0 }
                                }
                            }
                    )
            }
        }
    }
}

private struct TimerSearchEdit: Identifiable {
    let id: String
}

struct TimerPresetRequest: Identifiable {
    let id = UUID()
    var preset: TimerPreset
    var isNew: Bool
}

/// Android TimerShortcutEditor: title, expandable duration and icon rows, linked items, the three
/// behaviour switches, this shortcut's skin and theme, and Delete.
@MainActor
struct TimerPresetEditor: View {
    @EnvironmentObject private var store: TimerStore
    @Environment(\.dismiss) private var dismiss
    let original: TimerPreset
    let isNew: Bool
    let onSave: (TimerPreset) -> Void
    let onDelete: () -> Void

    @State private var draft: TimerPreset
    @State private var expandingDuration = false
    @State private var expandingIcon = false
    @State private var showLinkPicker = false
    @State private var confirmDelete = false
    @State private var confirmDiscard = false

    init(original: TimerPreset, isNew: Bool, onSave: @escaping (TimerPreset) -> Void, onDelete: @escaping () -> Void) {
        self.original = original
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
        _draft = State(initialValue: original)
    }

    private var hasChanges: Bool { draft != original }

    private var dialStyle: TimerDialStyle {
        draft.dialStyleId.flatMap(TimerDialStyle.init(rawValue:)) ?? store.style
    }

    var body: some View {
        NavigationStack {
            AppForm {
                Section {
                    TextField("Title", text: $draft.title)
                    Button {
                        withAnimation(.snappy) { expandingDuration.toggle() }
                    } label: {
                        LabeledContent {
                            Text(TimerFormat.clock(draft.seconds))
                                .monospacedDigit()
                                .foregroundStyle(Color.accentColor)
                        } label: {
                            Label("Duration", systemImage: "timer")
                        }
                    }
                    .foregroundStyle(.primary)
                    if expandingDuration {
                        TimerDurationWheels(seconds: $draft.seconds, allowOff: false)
                    }
                    Button {
                        withAnimation(.snappy) { expandingIcon.toggle() }
                    } label: {
                        LabeledContent {
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(expandingIcon ? 90 : 0))
                        } label: {
                            Label("Icon", systemImage: draft.icon)
                        }
                    }
                    .foregroundStyle(.primary)
                    if expandingIcon {
                        iconGrid
                    }
                }

                Section("Linked Items") {
                    ForEach(draft.links) { link in
                        HStack(spacing: 12) {
                            Circle().fill(link.color).frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(link.titleSnapshot.isEmpty ? String(localized: "Untitled") : link.titleSnapshot)
                                    .lineLimit(1)
                                Text(linkSubtitle(link))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Button {
                                withAnimation { draft.links.removeAll { $0.sameTarget(link) } }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Remove link"))
                        }
                    }
                    Button { showLinkPicker = true } label: {
                        Label("Add Link", systemImage: "plus")
                    }
                }

                Section {
                    Toggle(isOn: $draft.startsImmediately) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Start Immediately")
                            Text("Open the preview when off")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Toggle("Start in Full Screen", isOn: Binding(
                        get: { draft.autoFullscreen ?? false },
                        set: { draft.autoFullscreen = $0 ? true : nil }
                    ))
                    Toggle("Keep Screen On", isOn: $draft.keepScreenOn)
                }

                Section {
                    NavigationLink {
                        TimerPresetSkinPicker(draft: $draft)
                    } label: {
                        LabeledContent {
                            Text(draft.dialStyleId == nil ? String(localized: "Follow Timer Skin") : dialStyle.title)
                        } label: {
                            Label("Timer Skin", systemImage: "paintpalette")
                        }
                    }
                    Picker("Theme", selection: $draft.theme) {
                        ForEach(TimerShortcutTheme.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }

                if !isNew {
                    Section {
                        Button("Delete Timer Shortcut", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .timerPixelSurface()
            .navigationTitle(isNew ? LocalizedStringKey("New Timer Shortcut") : LocalizedStringKey("Edit Timer Shortcut"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if hasChanges { confirmDiscard = true } else { dismiss() }
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(Text("Cancel"))
                    .tint(.primary)
                    .keyboardShortcut(.cancelAction)
                    .discardChangesPopover(isPresented: $confirmDiscard) { dismiss() }
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        var p = draft
                        p.title = p.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(p)
                        dismiss()
                    } label: {
                        Image(systemName: "checkmark")
                    }
                        .appConfirmationButton()
                    .accessibilityLabel(Text("Save"))
                }
                .pixelHidesGlass()
            }
            .alert("Delete Timer Shortcut?", isPresented: $confirmDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { onDelete(); dismiss() }
            } message: {
                Text(draft.displayTitle(String(localized: "Timer")))
            }
            .sheet(isPresented: $showLinkPicker) {
                TimerLinkPickerSheet(mode: .countdown, initialSelection: Set(draft.links), allowsMultiple: true) { links in
                    draft.links = links
                }
                .environmentObject(store)
                .appStores()
            }
        }
    }

    /// Android ListIconPickerGrid under the Icon row.
    private var iconGrid: some View {
        let icons = TimerPreset.icons + ListPalette.icons.filter { !TimerPreset.icons.contains($0) }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 12) {
            ForEach(icons, id: \.self) { icon in
                let selected = draft.icon == icon
                Button { draft.icon = icon } label: {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background(Circle().fill(selected ? Color.accentColor : Color(uiColor: .tertiarySystemFill)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(icon))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }

    /// Events show their occurrence date; other links show their kind (Android TimerShortcutEditor).
    private func linkSubtitle(_ link: TimerLink) -> String {
        if link.kind == .event, let start = link.startDate {
            return link.allDay
                ? start.formatted(date: .abbreviated, time: .omitted)
                : start.formatted(date: .abbreviated, time: .shortened)
        }
        return link.kind.title
    }
}

/// The shortcut's own dial and colour (Android TimerSkinSheet with `shortcut = true`).
/// "Follow Timer Skin" keeps the shortcut on whatever the timer page uses.
@MainActor
private struct TimerPresetSkinPicker: View {
    @EnvironmentObject private var store: TimerStore
    @Binding var draft: TimerPreset

    var body: some View {
        AppForm {
            Section {
                Toggle("Follow Timer Skin", isOn: Binding(
                    get: { draft.dialStyleId == nil && draft.paletteId == nil },
                    set: { follow in
                        if follow {
                            draft.dialStyleId = nil
                            draft.paletteId = nil
                            draft.glowAnimated = nil
                        } else {
                            draft.dialStyleId = store.style.rawValue
                            draft.paletteId = store.paletteId
                        }
                    }
                ))
            }
            if draft.dialStyleId != nil || draft.paletteId != nil {
                Section("Dial") {
                    Picker("Dial", selection: Binding(
                        get: { draft.dialStyleId.flatMap(TimerDialStyle.init(rawValue:)) ?? store.style },
                        set: { draft.dialStyleId = $0.rawValue }
                    )) {
                        ForEach(TimerDialStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section("Colour") {
                    Picker("Colour", selection: Binding(
                        get: { draft.paletteId ?? store.paletteId },
                        set: { draft.paletteId = $0 }
                    )) {
                        ForEach(TimerPalettes.all) { palette in
                            HStack(spacing: 12) {
                                Circle().fill(palette.accent).frame(width: 18, height: 18)
                                Text(palette.displayName)
                            }
                            .tag(palette.id)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
        }
        .timerPixelSurface()
        .navigationTitle("Timer Skin")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Shared chrome

/// h / min / sec wheels (Android IntervalDurationWheels).
struct TimerDurationWheels: View {
    @Binding var seconds: Int
    var allowOff: Bool

    var body: some View {
        let h = min(seconds / 3600, 24), m = (seconds / 60) % 60, s = seconds % 60
        HStack(spacing: 0) {
            wheel(0...24, h, "hours") { update($0 * 3600 + m * 60 + s) }
            wheel(0...59, m, "min") { update(h * 3600 + $0 * 60 + s) }
            wheel(0...59, s, "sec") { update(h * 3600 + m * 60 + $0) }
        }
        .frame(height: 170)
    }

    private func wheel(_ range: ClosedRange<Int>, _ value: Int, _ unit: LocalizedStringKey, _ set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 2) {
            Picker(unit, selection: Binding(get: { value }, set: set)) {
                ForEach(Array(range), id: \.self) { v in
                    Text(String(v)).tag(v)
                }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .frame(width: 60)
            .clipped()
            Text(unit)
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
        }
        .frame(maxWidth: .infinity)
    }

    private func update(_ v: Int) {
        seconds = min(max(v, allowOff ? 0 : 1), IntervalLimits.maxPhaseSeconds)
    }
}

//// Start / Pause in the palette's accent, flanked by optional round glass buttons (Android TimerButtons):
/// a 50 pt prominent capsule, 236 pt wide on phones, shrinking when the round buttons need the room.
struct TimerButtons<Leading: View, Trailing: View>: View {
    let accent: Color
    let icon: String
    let label: String
    var primaryWidth: CGFloat = 236
    var roundButtons: Int = 1
    @Environment(\.isPixel) private var isPixel
    let onPrimary: () -> Void
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    init(accent: Color, icon: String, label: String, primaryWidth: CGFloat = 236, roundButtons: Int = 1,
         onPrimary: @escaping () -> Void,
         @ViewBuilder leading: @escaping () -> Leading = { EmptyView() },
         @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.accent = accent
        self.icon = icon
        self.label = label
        self.primaryWidth = primaryWidth
        self.roundButtons = roundButtons
        self.onPrimary = onPrimary
        self.leading = leading
        self.trailing = trailing
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(110, min(primaryWidth, geo.size.width - 32 - 60 * CGFloat(roundButtons)))
            HStack(spacing: 10) {
                leading()
                if isPixel {
                    TimerPixelPrimaryButton(icon: icon, label: label, width: width, action: onPrimary)
                } else {
                    TimerPrimaryButton(accent: accent, icon: icon, label: label, width: width, action: onPrimary)
                }
                trailing()
            }
            .frame(maxWidth: .infinity)
        }
        .frame(height: isPixel ? 56 : 50)
    }
}

struct TimerPrimaryButton: View {
    let accent: Color
    let icon: String
    let label: String
    var width: CGFloat = 236
    let action: () -> Void

    var body: some View {
        let ink: Color = accent.luminance > 0.62 ? Color(argb: 0xFF0B0F14) : .white
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                Text(label)
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(ink)
            .frame(width: width, height: 50)
            .background(Capsule(style: .continuous).pixelFill(accent.opacity(0.96)))
            .overlay(Capsule(style: .continuous).pixelStrokeBorder(Color.white.opacity(0.25), lineWidth: 0.7))
            .shadow(color: accent.opacity(0.3), radius: 10, y: 4)
            .contentShape(Capsule())
            .contentTransition(.opacity)
            .animation(.easeInOut(duration: 0.2), value: label)
        }
        .buttonStyle(TimerPressStyle())
    }
}

/// Round 50 pt glass icon button (Stop / Previous / Skip), Android TimerRoundButton.
struct TimerIconButton: View {
    let icon: String
    let label: LocalizedStringKey
    var tint: Color = .primary
    var enabled: Bool = true
    let action: () -> Void
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            TimerPixelSquareButton(icon: icon, label: label, enabled: enabled, action: action)
        } else {
            Button(action: action) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 50, height: 50)
                    .contentShape(Circle())
            }
            .buttonStyle(TimerPressStyle())
            .reminderGlass(cornerRadius: 25)
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.4)
            .accessibilityLabel(label)
        }
    }
}

struct TimerPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Page colour plus the palette's colour bloom (Android TimerStage drawBehind).
struct TimerPageBackground: View {
    let palette: TimerPalette
    let dark: Bool
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            TimerPixelPageBackground(palette: palette, dark: dark)
        } else {
            glassBody
        }
    }

    @ViewBuilder private var glassBody: some View {
        let page = TimerChrome.pageColor(dark: dark)
        let bloomL = dark ? Color.lerp(palette.bloomL, .black, 0.55) : palette.bloomL
        let bloomR = dark ? Color.lerp(palette.bloomR, .black, 0.55) : palette.bloomR
        let strength: Double = palette.solid ? 0.35 : 1
        Canvas { gc, size in
            gc.fill(Path(CGRect(origin: .zero, size: size)), with: .color(page))
            func bloom(_ color: Color, _ alpha: Double, _ center: CGPoint, _ radius: CGFloat) {
                gc.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                    Gradient(colors: [color.opacity(alpha), color.opacity(0)]),
                    center: center, startRadius: 0, endRadius: radius))
            }
            bloom(bloomL, 0.55 * strength, CGPoint(x: size.width * 0.08, y: size.height * 0.45), size.width * 0.95)
            bloom(bloomR, 0.30 * strength, CGPoint(x: size.width * 0.98, y: size.height * 0.38), size.width * 0.55)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

enum TimerChrome {
    /// The plain page colour the faces measure contrast against (systemBackground).
    /// Android tabPageBackground: black, or the light grouped grey the white shortcut tiles stand out on.
    static func pageColor(dark: Bool) -> Color { dark ? Color(argb: 0xFF000000) : Color(argb: 0xFFF2F1F6) }

    /// Dial size that fits the face into width × height (Android fitTimerDial): phones up to 400, tablets 720.
    /// Reserves vertical margin too so outer knobs, handles and contact shadows clear the stage ScrollView.
    static func fitDial(width: CGFloat, height: CGFloat, minSize: CGFloat) -> CGFloat {
        let cap: CGFloat = width >= 600 ? 720 : 400
        let vPad: CGFloat = width >= 600 ? 40 : 24
        let usableW = max(width - 20, 0)
        let usableH = max(height - vPad, 0)
        let fitted = min(max(min(usableW, usableH), minSize), cap)
        return max(min(fitted, usableH), 120)
    }
}

@MainActor
enum TimerHaptics {
    private static let selection = UISelectionFeedbackGenerator()
    private static let impact = UIImpactFeedbackGenerator(style: .medium)
    private static let light = UIImpactFeedbackGenerator(style: .light)

    /// Dial tick: a light click per minute, a firmer one per hour in the fast gear.
    static func tick(_ strong: Bool) {
        if strong { impact.impactOccurred() } else { selection.selectionChanged() }
    }

    static func tap() { light.impactOccurred() }
}

#Preview("Timer") {
    TimerRootView()
        .environmentObject(TimerStore())
        .environmentObject(ReminderStore.listViewsPreviewStore())
        .environmentObject(CalendarStore())
        .environmentObject(CountdownStore())
}
