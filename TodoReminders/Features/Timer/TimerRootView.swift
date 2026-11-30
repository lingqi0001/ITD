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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var presetRequest: TimerPresetRequest?
    @State private var sequenceRequest: IntervalEditorRequest?
    @SceneStorage("timer.path") private var pathData = Data()
    @State private var isFullscreen = false

    private var pathBinding: Binding<[String]> {
        Binding(get: { (try? JSONDecoder().decode([String].self, from: pathData)) ?? [] },
                set: { pathData = (try? JSONEncoder().encode($0)) ?? Data() })
    }
    private func modeRail(_ palette: TimerPalette) -> some View {
        VStack(spacing: 8) {
            ForEach(TimerMode.allCases) { mode in
                Button { store.mode = mode } label: {
                    HStack(spacing: 10) {
                        Image(systemName: mode == .stopwatch ? "stopwatch" : (mode == .interval ? "arrow.triangle.2.circlepath" : "timer"))
                            .frame(width: 24)
                        Text(mode.title).font(.body.weight(.semibold))
                        Spacer()
                    }
                    .padding(.horizontal, 14).padding(.vertical, 13)
                    .foregroundStyle(store.mode == mode ? palette.navTint : .primary)
                    .background(store.mode == mode ? palette.navTint.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }.buttonStyle(.plain)
            }
            Spacer()
        }.padding(.horizontal, 12)
    }

    private func pageContent(palette: TimerPalette, pageColor: Color, dark: Bool) -> some View {
        Group {
            switch store.mode {
            case .countdown:
                CountdownPage(palette: palette, pageColor: pageColor, dark: dark,
                              onAddPreset: { presetRequest = TimerPresetRequest(preset: TimerPreset(seconds: store.model.totalSeconds), isNew: true) },
                              onEditPreset: { presetRequest = TimerPresetRequest(preset: $0, isNew: false) })
            case .stopwatch:
                StopwatchPage(palette: TimerPalettes.palette(id: store.paletteId), pageColor: pageColor, dark: dark)
            case .interval:
                IntervalModePage(palette: TimerPalettes.palette(id: store.paletteId), pageColor: pageColor, dark: dark,
                                 onEdit: { sequenceRequest = IntervalEditorRequest(sequence: $0, isNew: false) })
            }
        }
    }

    private var forcedScheme: ColorScheme? {
        guard store.mode == .countdown, let theme = store.activePreset?.theme else { return nil }
        switch theme { case .system: return nil; case .light: return .light; case .dark: return .dark }
    }

    var body: some View {
        let dark = colorScheme == .dark
        let palette = store.palette
        let pageColor = TimerChrome.pageColor(dark: dark)
        NavigationStack(path: pathBinding) {
            GeometryReader { geo in
                ZStack {
                    TimerPageBackground(palette: palette, dark: dark)
                    if geo.size.width >= 700 {
                        HStack(spacing: 0) {
                            modeRail(palette)
                                .frame(width: 190)
                                .padding(.top, 12)
                            pageContent(palette: palette, pageColor: pageColor, dark: dark)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    } else {
                        pageContent(palette: palette, pageColor: pageColor, dark: dark)
                    }
                }
            }
            .navigationTitle("Timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Mode", selection: $store.mode) {
                        ForEach(TimerMode.allCases) { m in
                            Text(m.title).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 250)
                }
                ToolbarItem(placement: .topBarLeading) {
                    if store.mode == .interval && !store.interval.active {
                        Button {
                            sequenceRequest = IntervalEditorRequest(sequence: .makeDefault(), isNew: true)
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("New Interval Timer")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            isFullscreen = true
                        } label: {
                            Label("Enter Full Screen", systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                        .disabled(store.mode == .interval && !store.interval.active)
                        AppUtilityMenuItems()
                    } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("Options")
                }
            }
            .navigationDestination(for: String.self) { id in
                IntervalDetailView(sequenceId: id, onEdit: { sequenceRequest = IntervalEditorRequest(sequence: $0, isNew: false) })
            }
        }
        .tint(palette.navTint)
        .preferredColorScheme(forcedScheme)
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
                    CountdownPage(palette: palette, pageColor: pageColor, dark: dark, onAddPreset: {}, onEditPreset: { _ in }, fullscreen: true)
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
    let onAddPreset: () -> Void
    let onEditPreset: (TimerPreset) -> Void
    var fullscreen = false

    var body: some View {
        let fc = FaceColors(palette: palette, dark: dark, pageColor: pageColor)
        GeometryReader { geo in
            if geo.size.width >= 700 {
                HStack(spacing: 32) {
                    dial(width: min(geo.size.width * 0.58, 720), height: geo.size.height)
                    VStack(spacing: 18) {
                        TimerLinkHeader(mode: .countdown, fullscreen: fullscreen)
                        presetTitle
                        Spacer()
                        controls(fc)
                        if !fullscreen, store.phase == .setup || store.phase == .done {
                            TimerPresetStrip(accent: fc.pageAccent, onAdd: onAddPreset, onEdit: onEditPreset)
                        }
                    }.frame(maxWidth: 420).padding(.trailing, 24).padding(.bottom, 20)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 12) {
                    TimerLinkHeader(mode: .countdown, fullscreen: fullscreen)
                    presetTitle
                    dial(width: geo.size.width, height: geo.size.height)
                    if !fullscreen, store.phase == .setup || store.phase == .done {
                        TimerPresetStrip(accent: fc.pageAccent, onAdd: onAddPreset, onEdit: onEditPreset)
                    }
                    controls(fc)
                }.padding(.bottom, 20)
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
            .transition(.opacity.combined(with: .scale(scale: 0.92)))
            .animation(.spring(response: 0.45, dampingFraction: 0.78), value: store.activeStyle)
    }

    @ViewBuilder private var presetTitle: some View {
        if let preset = store.activePreset {
            Label(preset.displayTitle(String(localized: "Timer")), systemImage: preset.icon)
                .font(.title3.weight(.semibold)).lineLimit(1).padding(.top, 4)
        }
    }

    private func controls(_ fc: FaceColors) -> some View {
        HStack {
            TimerRoundButton(title: store.phase == .setup ? String(localized: "Reset") : String(localized: "Cancel"),
                             tint: Color(uiColor: .systemGray)) {
                store.cancelCountdown(); TimerHaptics.tap()
            }
            Spacer()
            TimerRoundButton(title: primaryTitle(store.phase), tint: fc.pageAccent) {
                store.countdownPrimary(); TimerHaptics.tap()
            }
        }.padding(.horizontal, 28)
    }

    private func primaryTitle(_ phase: TimerPhase) -> String {
        switch phase {
        case .setup: String(localized: "Start")
        case .running: String(localized: "Pause")
        case .paused: String(localized: "Resume")
        case .done: String(localized: "Restart")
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
        let fc = FaceColors(palette: palette, dark: dark, pageColor: pageColor)
        GeometryReader { geo in
            if geo.size.width >= 700 {
                HStack(spacing: 32) {
                    dial(width: min(geo.size.width * 0.58, 720), height: geo.size.height)
                    VStack(spacing: 16) {
                        TimerLinkHeader(mode: .stopwatch, fullscreen: fullscreen)
                        Spacer()
                        controls(fc)
                        if !store.stopwatch.laps.isEmpty { LapList(stopwatch: store.stopwatch).frame(maxHeight: .infinity) }
                    }.frame(maxWidth: 420).padding(.trailing, 24).padding(.bottom, 20)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 12) {
                    TimerLinkHeader(mode: .stopwatch, fullscreen: fullscreen)
                    dial(width: geo.size.width, height: geo.size.height)
                    controls(fc)
                    if !store.stopwatch.laps.isEmpty { LapList(stopwatch: store.stopwatch).frame(height: 220) }
                    else { Spacer().frame(height: 8) }
                }.padding(.bottom, 12)
            }
        }
    }

    @ViewBuilder private func dial(width: CGFloat, height: CGFloat) -> some View {
        let size = TimerChrome.fitDial(width: width, height: height, minSize: 180)
        StopwatchFace(face: store.style, elapsedMs: store.stopwatch.elapsedMs, running: store.stopwatch.running,
                      dialSize: size, availableWidth: width, palette: palette, pageColor: pageColor, dark: dark)
            .frame(width: width, height: height)
    }

    private func controls(_ fc: FaceColors) -> some View {
        HStack {
            TimerRoundButton(title: store.stopwatch.running || store.stopwatch.elapsedMs == 0 ? String(localized: "Lap") : String(localized: "Reset"),
                             tint: Color(uiColor: .systemGray), enabled: store.stopwatch.running || store.stopwatch.elapsedMs > 0) {
                store.stopwatchLapOrReset(); TimerHaptics.tap()
            }
            Spacer()
            TimerRoundButton(title: store.stopwatch.running ? String(localized: "Pause")
                                 : (store.stopwatch.elapsedMs > 0 ? String(localized: "Resume") : String(localized: "Start")),
                             tint: store.stopwatch.running ? Color(uiColor: .systemRed) : fc.pageAccent) {
                store.stopwatchToggle(); TimerHaptics.tap()
            }
        }.padding(.horizontal, 28)
    }
}

/// Apple Clock style lap list: newest first, fastest lap green and slowest red once there are three laps.
private struct LapList: View {
    let stopwatch: StopwatchState

    var body: some View {
        let splits = stopwatch.lapSplits
        let completed = Array(splits.dropFirst())
        let fastest = completed.count >= 2 ? completed.min() : nil
        let slowest = completed.count >= 2 ? completed.max() : nil
        List {
            ForEach(Array(splits.enumerated()), id: \.offset) { i, split in
                let isCurrent = i == 0
                let color: Color = isCurrent ? .primary
                    : (split == fastest ? .green : (split == slowest ? .red : .primary))
                HStack {
                    Text("Lap \(splits.count - i)")
                    Spacer()
                    Text(TimerFormat.stopwatchMain(split) + TimerFormat.stopwatchFraction(split))
                        .monospacedDigit()
                }
                .foregroundStyle(color)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }
}

// MARK: - Presets (Android TimerShortcutGrid)

@MainActor
private struct TimerPresetStrip: View {
    @EnvironmentObject private var store: TimerStore
    let accent: Color
    let onAdd: () -> Void
    let onEdit: (TimerPreset) -> Void

    var body: some View {
        let presetSeconds = Set(store.presets.map(\.seconds))
        let recents = Array(store.recentDurations.filter { !presetSeconds.contains($0) }.prefix(5))
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(store.presets) { p in
                    Button { store.openPreset(p) } label: {
                        chip(icon: p.icon, title: p.displayTitle(TimerFormat.words(p.seconds)), subtitle: TimerFormat.clock(p.seconds))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button { onEdit(p) } label: { Label("Edit", systemImage: "pencil") }
                        Button { store.movePresetToFront(p) } label: { Label("Move to Front", systemImage: "arrow.up.to.line") }
                        Button(role: .destructive) { store.deletePreset(p) } label: { Label("Delete", systemImage: "trash") }
                    }
                    .draggable(p.id)
                    .dropDestination(for: String.self) { ids, _ in
                        guard let id = ids.first, id != p.id,
                              let from = store.presets.firstIndex(where: { $0.id == id }),
                              let to = store.presets.firstIndex(where: { $0.id == p.id }) else { return false }
                        store.movePresets(from: IndexSet(integer: from), to: to)
                        return true
                    }
                }
                ForEach(recents, id: \.self) { s in
                    Button { store.setDuration(s); TimerHaptics.tick(false) } label: {
                        chip(icon: "clock.arrow.circlepath", title: TimerFormat.words(s), subtitle: String(localized: "Recent"))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) { store.removeRecent(s) } label: { Label("Remove", systemImage: "minus.circle") }
                    }
                }
                Button(action: onAdd) {
                    chip(icon: "plus", title: String(localized: "Preset"), subtitle: String(localized: "Save current"))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 56)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, let from = store.presets.firstIndex(where: { $0.id == id }) else { return false }
            store.movePresets(from: IndexSet(integer: from), to: store.presets.count)
            return true
        }
    }

    private func chip(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .reminderGlass(cornerRadius: 28)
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

/// Apple Clock style round button: tinted disc, coloured label and a thin outer ring.
struct TimerRoundButton: View {
    let title: String
    let tint: Color
    var enabled: Bool = true
    var size: CGFloat = 82
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: size * 0.21, weight: .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 6)
                .frame(width: size, height: size)
                .foregroundStyle(tint)
                .background(Circle().fill(tint.opacity(0.22)))
                .overlay(Circle().stroke(tint.opacity(0.22), lineWidth: 2).padding(-4))
                .contentShape(Circle())
        }
        .buttonStyle(TimerPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

/// Small round icon button (Stop / Previous / Skip on the interval run page).
struct TimerIconButton: View {
    let icon: String
    let label: LocalizedStringKey
    var tint: Color = Color(uiColor: .systemGray)
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .frame(width: 56, height: 56)
                .foregroundStyle(tint)
                .background(Circle().fill(tint.opacity(0.2)))
                .contentShape(Circle())
        }
        .buttonStyle(TimerPressStyle())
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
