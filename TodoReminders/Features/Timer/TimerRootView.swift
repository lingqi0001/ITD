import SwiftUI
import UIKit
import AudioToolbox

// The Timer tab (Android TodoTimerScreen / StandardTimerContent / TimerStage / TimerButtons).
// Native chrome: NavigationStack, a segmented mode picker, Apple Clock style round buttons and sheets.

@MainActor
struct TimerRootView: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @EnvironmentObject private var chrome: AppChrome
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openAppUtility) private var openUtility
    @State private var presetRequest: TimerPresetRequest?
    @State private var sequenceRequest: IntervalEditorRequest?
    @State private var previewPreset: TimerPreset?
    @SceneStorage("timer.path") private var pathData = Data()
    @State private var isFullscreen = false
    @Namespace private var zoom

    private var pathBinding: Binding<[String]> {
        Binding(get: { (try? JSONDecoder().decode([String].self, from: pathData)) ?? [] },
                set: { pathData = (try? JSONEncoder().encode($0)) ?? Data() })
    }

    /// Android TimerModeRail: the three modes stacked on the left of wide pages.
    private func modeRail(_ palette: TimerPalette) -> some View {
        VStack(spacing: 6) {
            ForEach(TimerMode.allCases) { mode in
                let selected = store.mode == mode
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
                    .background(selected ? palette.navTint.opacity(0.16) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Spacer()
        }.padding(.horizontal, 12)
    }

    private func pageContent(palette: TimerPalette, pageColor: Color, dark: Bool) -> some View {
        ZStack {
            switch store.mode {
            case .countdown:
                CountdownPage(palette: palette, pageColor: pageColor, dark: dark,
                              onOpenPreset: openPreset,
                              onEditPreset: { presetRequest = TimerPresetRequest(preset: $0, isNew: false) })
            case .stopwatch:
                StopwatchPage(palette: TimerPalettes.palette(id: store.paletteId), pageColor: pageColor, dark: dark)
            case .interval:
                IntervalModePage(palette: TimerPalettes.palette(id: store.paletteId), pageColor: pageColor, dark: dark,
                                 onEdit: { sequenceRequest = IntervalEditorRequest(sequence: $0, isNew: false) })
            }
        }
        .id(store.mode)
        // Android timerContentTransition: the new mode fades in while rising 7 pt; the old one leaves at once.
        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 7)), removal: .identity))
    }

    /// Android onOpenShortcut: start right away, or show the lifted preview card first.
    private func openPreset(_ preset: TimerPreset) {
        if preset.startsImmediately {
            store.openPreset(preset)
        } else {
            previewPreset = preset
        }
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

    /// What the floating "+" adds here: a shortcut on the Timer page, a routine on the Interval list.
    private var addEnabled: Bool {
        switch store.mode {
        case .countdown: return true
        case .interval: return !store.interval.active
        case .stopwatch: return false
        }
    }

    var body: some View {
        let dark = colorScheme == .dark
        let palette = store.palette
        let pageColor = TimerChrome.pageColor(dark: dark)
        NavigationStack(path: pathBinding) {
            GeometryReader { geo in
                let wide = geo.size.width >= 700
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
                    } else {
                        VStack(spacing: 8) {
                            TimerModeSwitch(selection: $store.mode, tint: palette.navTint)
                                .frame(maxWidth: 480)
                                .padding(.horizontal, 16)
                            pageContent(palette: palette, pageColor: pageColor, dark: dark)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                .animation(.easeOut(duration: 0.24), value: store.mode)
            }
            .navigationTitle(screenTitle)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                // Android timer pill: Full Screen, Skin, More.
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        isFullscreen = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                    .accessibilityLabel("Enter Full Screen")
                    .disabled(store.mode == .interval && !store.interval.active)
                    Button {
                        openUtility(.timerSkin)
                    } label: {
                        Image(systemName: "paintpalette")
                    }
                    .accessibilityLabel("Timer Skin")
                    Menu {
                        Button { openUtility(.sync) } label: { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
                        Button { openUtility(.settings) } label: { Label("Settings", systemImage: "gearshape") }
                    } label: { Image(systemName: "ellipsis") }
                        .accessibilityLabel("More")
                }
            }
            .navigationDestination(for: String.self) { id in
                IntervalDetailView(sequenceId: id, onEdit: { sequenceRequest = IntervalEditorRequest(sequence: $0, isNew: false) })
                    .zoomDestination(id: id, in: zoom)
            }
            .environment(\.zoomNamespace, zoom)
            // Android: the timer "+" is monochrome like the countdown one.
            .chromeAddAction(.timer, id: "timer", enabled: addEnabled, rootOnly: true,
                             tint: dark ? .white : Color(argb: 0xFF1C1C1E),
                             iconTint: dark ? .black : .white,
                             label: store.mode == .interval ? "New Interval Timer" : "New Timer Shortcut") {
                if store.mode == .interval {
                    sequenceRequest = IntervalEditorRequest(sequence: .makeDefault(), isNew: true)
                } else {
                    presetRequest = TimerPresetRequest(preset: TimerPreset(seconds: store.model.totalSeconds), isNew: true)
                }
            }
        }
        .tint(palette.navTint)
        .preferredColorScheme(forcedScheme)
        .chromeDepth(.timer, pathBinding.wrappedValue.count)
        .chromeSuppressed(.timer, "timer-fullscreen", isFullscreen)
        .onChromePopToRoot(.timer) { pathBinding.wrappedValue = [] }
        .onChange(of: palette.navTint, initial: true) { _, tint in chrome.navTint[.timer] = tint }
        .onAppear { store.attachReminderStore(reminderStore) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.processPendingReminderCompletions() }
        }
        .sheet(item: $presetRequest) { req in
            TimerPresetEditor(
                original: req.preset, isNew: req.isNew,
                onSave: { store.savePreset($0) },
                onDelete: { store.deletePreset(req.preset) }
            )
            .environmentObject(store)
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
        }
        .fullScreenCover(isPresented: $isFullscreen) {
            TimerFullscreenView(onDismiss: { isFullscreen = false })
                .environmentObject(store)
                .environmentObject(reminderStore)
                .environmentObject(calendarStore)
                .environmentObject(countdownStore)
                .preferredColorScheme(forcedScheme)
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
                                    .fill(tint.opacity(0.16))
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

/// A native full-screen presentation that keeps the same state and controls while
/// removing navigation chrome; the Close button deliberately remains discoverable.
@MainActor
private struct TimerFullscreenView: View {
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @Environment(\.colorScheme) private var colorScheme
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
                    CountdownPage(palette: palette, pageColor: pageColor, dark: dark, onOpenPreset: { _ in }, onEditPreset: { _ in }, fullscreen: true)
                case .stopwatch:
                    StopwatchPage(palette: TimerPalettes.palette(id: store.paletteId), pageColor: pageColor, dark: dark, fullscreen: true)
                case .interval:
                    IntervalModePage(palette: TimerPalettes.palette(id: store.paletteId), pageColor: pageColor, dark: dark, onEdit: { _ in })
                }
            }
            .padding(.top, 24)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.headline.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .reminderGlass(cornerRadius: 22)
            .padding(.top, 18)
            .padding(.trailing, 20)
            .accessibilityLabel("Exit Full Screen")
        }
        .ignoresSafeArea()
        .persistentSystemOverlays(.hidden)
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
    var fullscreen = false

    /// Shortcuts only make sense before a run (Android shownShortcuts).
    private var showsShortcuts: Bool {
        !fullscreen && !store.presets.isEmpty && (store.phase == .setup || store.phase == .done)
    }

    var body: some View {
        GeometryReader { geo in
            if geo.size.width >= 700 {
                HStack(spacing: 32) {
                    dial(width: min(geo.size.width * 0.58, 720), height: geo.size.height)
                    VStack(spacing: 18) {
                        TimerLinkHeader(mode: .countdown, fullscreen: fullscreen)
                        Spacer()
                        if showsShortcuts {
                            TimerShortcutGrid(onOpen: onOpenPreset, onEdit: onEditPreset)
                        }
                        controls
                    }.frame(maxWidth: 420).padding(.trailing, 24).padding(.bottom, 20)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 10) {
                    TimerLinkHeader(mode: .countdown, fullscreen: fullscreen)
                    dial(width: geo.size.width, height: geo.size.height)
                    if showsShortcuts {
                        TimerShortcutGrid(onOpen: onOpenPreset, onEdit: onEditPreset)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    controls
                }
                .padding(.bottom, 16)
                .animation(.spring(response: 0.4, dampingFraction: 0.86), value: showsShortcuts)
            }
        }
    }

    @ViewBuilder private func dial(width: CGFloat, height: CGFloat) -> some View {
        let dialSize = TimerChrome.fitDial(width: width, height: height, minSize: 200)
        let ctx = TimerFaceContext(
            dialSize: dialSize, availableWidth: width, phase: store.phase,
            progress: store.countdownProgress, runGeneration: store.runGeneration,
            restartedFromDone: store.restartedFromDone, remainingMs: store.remainingMs,
            configuredSeconds: store.configuredSeconds, animated: store.activeGlowAnimated,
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
        GeometryReader { geo in
            if geo.size.width >= 700 {
                HStack(spacing: 32) {
                    dial(width: min(geo.size.width * 0.58, 720), height: geo.size.height)
                    VStack(spacing: 16) {
                        TimerLinkHeader(mode: .stopwatch, fullscreen: fullscreen)
                        Spacer()
                        controls
                    }.frame(maxWidth: 420).padding(.trailing, 24).padding(.bottom, 20)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 10) {
                    TimerLinkHeader(mode: .stopwatch, fullscreen: fullscreen)
                    dial(width: geo.size.width, height: geo.size.height)
                    controls
                }.padding(.bottom, 16)
            }
        }
    }

    @ViewBuilder private func dial(width: CGFloat, height: CGFloat) -> some View {
        let size = TimerChrome.fitDial(width: width, height: height, minSize: 180)
        StopwatchFace(face: store.style, elapsedMs: store.stopwatch.elapsedMs, running: store.stopwatch.running,
                      dialSize: size, availableWidth: width, palette: palette, pageColor: pageColor, dark: dark)
            .frame(width: width, height: height)
    }

    /// Android: Start / Pause / Resume plus a round Stop that resets.
    private var controls: some View {
        let sw = store.stopwatch
        let (icon, label): (String, String) = sw.running ? ("pause.fill", String(localized: "Pause"))
            : (sw.elapsedMs > 0 ? ("play.fill", String(localized: "Resume")) : ("play.fill", String(localized: "Start")))
        return TimerButtons(accent: palette.accent, icon: icon, label: label, onPrimary: {
            store.stopwatchToggle(); TimerHaptics.tap()
        }, trailing: {
            TimerIconButton(icon: "stop.fill", label: "Reset", enabled: sw.running || sw.elapsedMs > 0) {
                store.stopwatchReset(); TimerHaptics.tap()
            }
        })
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
    @State private var page = 0
    @State private var pendingDelete: TimerPreset?

    private static let rowHeight: CGFloat = 44

    var body: some View {
        let items = store.presets
        let pages = stride(from: 0, to: items.count, by: 4).map { Array(items[$0..<min($0 + 4, items.count)]) }
        let rows = min(2, (items.count + 1) / 2)
        let gridHeight = CGFloat(rows) * Self.rowHeight + CGFloat(max(rows - 1, 0)) * 4
        VStack(spacing: 7) {
            TabView(selection: $page) {
                ForEach(Array(pages.enumerated()), id: \.offset) { index, pageItems in
                    VStack(spacing: 4) {
                        ForEach(0..<rows, id: \.self) { row in
                            HStack(spacing: 8) {
                                ForEach(0..<2, id: \.self) { column in
                                    if let item = pageItems[safe: row * 2 + column] {
                                        tile(item)
                                    } else {
                                        Color.clear.frame(maxWidth: .infinity, maxHeight: Self.rowHeight)
                                    }
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: gridHeight)
            if pages.count > 1 {
                HStack(spacing: 4) {
                    ForEach(0..<pages.count, id: \.self) { i in
                        Capsule()
                            .fill(Color.secondary.opacity(i == page ? 0.9 : 0.35))
                            .frame(width: i == page ? 8 : 4, height: 4)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: page)
            }
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .onChange(of: pages.count) { _, count in if page >= count { page = max(0, count - 1) } }
        .confirmationDialog("Delete Timer Shortcut?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { item in
            Button("Delete", role: .destructive) { store.deletePreset(item); pendingDelete = nil }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { item in
            Text(item.displayTitle(String(localized: "Timer")))
        }
    }

    private func tile(_ item: TimerPreset) -> some View {
        Button {
            onOpen(item)
            TimerHaptics.tap()
        } label: {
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
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(TimerPressStyle())
        .contextMenu {
            if store.presets.first?.id != item.id {
                Button { store.movePresetToFront(item) } label: { Label("Move to Front", systemImage: "pin") }
            }
            Button { onEdit(item) } label: { Label("Edit", systemImage: "info.circle") }
            Button(role: .destructive) { pendingDelete = item } label: { Label("Delete", systemImage: "trash") }
        }
        .draggable(item.id)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, id != item.id,
                  let from = store.presets.firstIndex(where: { $0.id == id }),
                  let to = store.presets.firstIndex(where: { $0.id == item.id }) else { return false }
            store.movePresets(from: IndexSet(integer: from), to: to > from ? to + 1 : to)
            return true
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
    @State private var dragDown: CGFloat = 0

    var body: some View {
        let argb = palette.accent.argbValue
        let title = preset.displayTitle(String(localized: "Timer"))
        let gradient = CountdownPalette.gradient(for: argb)
        let lightCard = CountdownPalette.isLight(argb)
        let textColor = lightCard ? Color(argb: 0xFF0B0F14) : Color.white
        let duration = TimerFormat.clock(preset.seconds)
        ZStack {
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
                    ShareLink(item: "\(title) · \(duration)") {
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
                .foregroundStyle(Color.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)

                ZStack(alignment: .bottom) {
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
                                .background(Capsule().fill(textColor))
                        }
                        .buttonStyle(TimerPressStyle())
                        .padding(.top, 16)
                    }
                    .foregroundStyle(textColor)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 34)
                }
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                .shadow(color: gradient[0].opacity(0.6), radius: 30)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 26)
                .liftedCardEntrance()
                .scaleEffect(1 - min(dragDown, 400) / 2000, anchor: .top)
                .offset(y: dragDown)
            }
        }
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
        .preferredColorScheme(.dark)
    }
}

struct TimerPresetRequest: Identifiable {
    let id = UUID()
    var preset: TimerPreset
    var isNew: Bool
}

/// Android TimerShortcutEditor: title, duration, icon, linked items, theme, behaviour and the current skin.
@MainActor
struct TimerPresetEditor: View {
    @EnvironmentObject private var store: TimerStore
    @Environment(\.dismiss) private var dismiss
    let original: TimerPreset
    let isNew: Bool
    let onSave: (TimerPreset) -> Void
    let onDelete: () -> Void

    @State private var draft: TimerPreset
    @State private var useSkin: Bool
    @State private var showLinkPicker = false
    @State private var confirmDelete = false

    init(original: TimerPreset, isNew: Bool, onSave: @escaping (TimerPreset) -> Void, onDelete: @escaping () -> Void) {
        self.original = original
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
        _draft = State(initialValue: original)
        _useSkin = State(initialValue: original.paletteId != nil || original.dialStyleId != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $draft.title)
                }
                Section("Duration") {
                    TimerDurationWheels(seconds: $draft.seconds, allowOff: false)
                }
                Section("Icon") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 12) {
                        ForEach(TimerPreset.icons, id: \.self) { icon in
                            let selected = draft.icon == icon
                            Button { draft.icon = icon } label: {
                                Image(systemName: icon)
                                    .font(.system(size: 18, weight: .semibold))
                                    .frame(width: 40, height: 40)
                                    .foregroundStyle(selected ? Color.white : Color.primary)
                                    .background(Circle().fill(selected ? Color.accentColor : Color(uiColor: .tertiarySystemFill)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section {
                    HStack {
                        Text("Linked Items").font(.headline)
                        Spacer()
                        Button { showLinkPicker = true } label: { Label("Add Link", systemImage: "plus") }
                    }
                    ForEach(draft.links) { link in
                        HStack(spacing: 8) {
                            Image(systemName: link.kind.icon).foregroundStyle(link.color)
                            Text(link.titleSnapshot).lineLimit(1)
                            Spacer()
                            Button(role: .destructive) { draft.links.removeAll { $0.sameTarget(link) } } label: {
                                Image(systemName: "minus.circle")
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Section("Theme") {
                    Picker("Theme", selection: $draft.theme) {
                        ForEach(TimerShortcutTheme.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                }
                Section {
                    Toggle("Start Immediately", isOn: $draft.startsImmediately)
                    Toggle("Open Full Screen Automatically", isOn: Binding(
                        get: { draft.autoFullscreen ?? false },
                        set: { draft.autoFullscreen = $0 ? true : nil }
                    ))
                    Toggle("Keep Screen On", isOn: $draft.keepScreenOn)
                    Toggle("Use Current Skin", isOn: $useSkin)
                } footer: {
                    Text("“Use Current Skin” saves the current dial and colour with this preset.")
                }
                if !isNew {
                    Section {
                        Button("Delete Preset", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(isNew ? LocalizedStringKey("New Preset") : LocalizedStringKey("Edit Preset"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var p = draft
                        p.title = p.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        if useSkin {
                            p.paletteId = original.paletteId ?? store.paletteId
                            p.dialStyleId = original.dialStyleId ?? store.style.rawValue
                            p.glowAnimated = original.glowAnimated ?? store.glowAnimated
                        } else {
                            p.paletteId = nil
                            p.dialStyleId = nil
                            p.glowAnimated = nil
                        }
                        onSave(p)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .confirmationDialog("Delete Preset?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { onDelete(); dismiss() }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $showLinkPicker) {
                TimerLinkPickerSheet(mode: .countdown, initialSelection: Set(draft.links), allowsMultiple: true) { links in
                    draft.links = links
                }
                .environmentObject(store)
            }
        }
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
                TimerPrimaryButton(accent: accent, icon: icon, label: label, width: width, action: onPrimary)
                trailing()
            }
            .frame(maxWidth: .infinity)
        }
        .frame(height: 50)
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
            .background(Capsule(style: .continuous).fill(accent.opacity(0.96)))
            .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.25), lineWidth: 0.7))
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

    var body: some View {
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

    var body: some View {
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
    static func pageColor(dark: Bool) -> Color { dark ? Color(argb: 0xFF000000) : Color(argb: 0xFFFFFFFF) }

    /// Dial size that fits the face into width × height (Android fitTimerDial): phones up to 400, tablets 720.
    static func fitDial(width: CGFloat, height: CGFloat, minSize: CGFloat) -> CGFloat {
        let cap: CGFloat = width >= 600 ? 720 : 400
        let fitted = min(max(min(width - 20, height), minSize), cap)
        return max(min(fitted, height), 120)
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
