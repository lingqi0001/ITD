import SwiftUI
import WatchKit

private let watchTimerSurface = Color(argb: 0xFF222225)
private let watchTimerMuted = Color(argb: 0xFFA1A1A6)

struct WatchTimerHomeView: View {
    @EnvironmentObject private var store: WatchTimerStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedMode: WatchTimerMode?
    @State private var setupIntervalDraft: WatchIntervalPreset?
    @State private var directRunMode: WatchTimerMode?
    @State private var showDirectRun = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Interval timer")
                    .font(.system(size: 18, weight: .bold))
                    .padding(.horizontal, 4)
                    .accessibilityAddTraits(.isHeader)

                if let plan = store.intervalPresets.first {
                    Button {
                        store.startInterval(plan)
                        directRunMode = .interval
                        showDirectRun = true
                    } label: {
                        WatchIntervalSummaryCard(plan: plan)
                    }
                    .buttonStyle(.plain)
                }

                Text("Timer hub")
                    .font(.system(size: 18, weight: .bold))
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
                    .accessibilityAddTraits(.isHeader)

                VStack(spacing: 8) {
                    ForEach(store.countdownPresets) { preset in
                        Button {
                            store.choose(preset)
                            store.startCountdown()
                            directRunMode = .countdown
                            showDirectRun = true
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: preset.icon)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(store.palette.accent)
                                    .frame(width: 20)
                                Text(preset.title)
                                    .font(.system(size: 14, weight: .semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    .allowsTightening(true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(TimerFormat.clock(preset.seconds))
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(store.palette.accent)
                                    .fixedSize()
                            }
                            .padding(.horizontal, 10)
                            .frame(minHeight: 50)
                            .background(watchTimerSurface, in: RoundedRectangle(cornerRadius: 19))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if !WatchCountdownPreset.defaults.contains(where: { $0.id == preset.id }) {
                                Button("Delete preset", role: .destructive) {
                                    store.deleteCountdownPreset(preset)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 18)
        }
        .scrollIndicators(.hidden)
        .background(Color.black.ignoresSafeArea())
        // System navigation bar: native back button and the three modes in the toolbar.
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // watchOS keeps one item beside the back button, so the three modes share one capsule:
            // back · [stopwatch | countdown | interval] · time.
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 0) {
                    ForEach(Array(WatchTimerMode.allCases.enumerated()), id: \.element.id) { index, mode in
                        if index > 0 {
                            Rectangle().fill(Color.white.opacity(0.18)).frame(width: 0.5, height: 20)
                        }
                        Button { open(mode) } label: {
                            WatchTimerModeIcon(mode: mode)
                                .frame(width: 31, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(mode.title))
                    }
                }
                .padding(.horizontal, 2)
                .foregroundStyle(.white)
                .background(Color.white.opacity(0.16), in: Capsule())
                .overlay { Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5) }
            }
        }
        .tint(store.palette.accent)
        .navigationDestination(isPresented: $showDirectRun) {
            if let directRunMode {
                WatchTimerRunView(mode: directRunMode)
            }
        }
        .sheet(item: $selectedMode) { mode in
            NavigationStack {
                WatchTimerSetupView(
                    mode: mode,
                    initialInterval: mode == .interval ? setupIntervalDraft : nil
                )
            }
        }
    }

    private func newIntervalDraft() -> WatchIntervalPreset {
        WatchIntervalPreset(
            id: UUID().uuidString,
            title: String(localized: "New interval"),
            stages: [
                WatchIntervalStage(
                    name: String(localized: "Stage 1"),
                    warmupMinutes: 1,
                    focusMinutes: 25,
                    restMinutes: 5,
                    cooldownMinutes: 0,
                    rounds: 1,
                    loop: .focusAndRest
                )
            ]
        )
    }

    private func open(_ mode: WatchTimerMode) {
        switch mode {
        case .stopwatch:
            directRunMode = .stopwatch
            showDirectRun = true
        case .countdown:
            // Straight to the face in setup: drag the knob / turn the crown to set the time.
            store.selectedCountdownTitle = String(localized: "Custom timer")
            store.resetCountdown()
            directRunMode = .countdown
            showDirectRun = true
        case .interval:
            setupIntervalDraft = newIntervalDraft()
            selectedMode = mode
        }
    }
}

private struct WatchIntervalSummaryCard: View {
    let plan: WatchIntervalPreset
    private var totalMinutes: Int { plan.totalSeconds / 60 }
    private func minutes(_ kind: IntervalKind) -> Int {
        plan.segments.filter { $0.kind == kind }.reduce(0) { $0 + $1.seconds } / 60
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(plan.title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                Text("\(totalMinutes):00")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(watchTimerMuted)
            }
            GeometryReader { geo in
                HStack(spacing: 3) {
                    segment(IntervalKind.warmup.color, minutes: minutes(.warmup), width: geo.size.width, total: totalMinutes)
                    segment(Color(argb: 0xFFF47C4E), minutes: minutes(.focus), width: geo.size.width, total: totalMinutes)
                    segment(IntervalKind.rest.color, minutes: minutes(.rest), width: geo.size.width, total: totalMinutes)
                    segment(IntervalKind.cooldown.color, minutes: minutes(.cooldown), width: geo.size.width, total: totalMinutes)
                }
            }
            .frame(height: 6)
            HStack {
                summary(String(localized: "Warm-up"), minutes(.warmup))
                Spacer(minLength: 2)
                summary(String(localized: "Focus"), minutes(.focus))
                Spacer(minLength: 2)
                summary(String(localized: "Rest"), minutes(.rest))
            }
            .font(.system(size: 10))
            .foregroundStyle(watchTimerMuted)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(watchTimerSurface, in: RoundedRectangle(cornerRadius: 20))
    }

    private func summary(_ title: String, _ minutes: Int) -> some View {
        Text("\(title) \(minutes)")
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private func segment(_ color: Color, minutes: Int, width: CGFloat, total: Int) -> some View {
        Capsule().fill(color)
            .frame(width: max(width * CGFloat(minutes) / CGFloat(max(total, 1)) - 2, minutes > 0 ? 5 : 0))
    }
}

/// Mode icons for the Timers header: stopwatch (unchanged), hourglass for countdown, and a ring cut into
/// three segments with a centre dot for interval ("work, rest, repeat").
struct WatchTimerModeIcon: View {
    let mode: WatchTimerMode

    var body: some View {
        switch mode {
        case .stopwatch:
            Image(systemName: "stopwatch").font(.system(size: 16, weight: .semibold))
        case .countdown:
            Image(systemName: "hourglass").font(.system(size: 16, weight: .semibold))
        case .interval:
            ZStack {
                ForEach(0..<3) { i in
                    Circle()
                        .trim(from: CGFloat(i) / 3 + 0.04, to: CGFloat(i + 1) / 3 - 0.04)
                        .stroke(style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                        .rotationEffect(.degrees(-80))
                }
                Circle().frame(width: 3.6, height: 3.6)
            }
            .frame(width: 15, height: 15)
        }
    }
}

struct WatchTimerSetupView: View {
    let mode: WatchTimerMode
    var initialInterval: WatchIntervalPreset? = nil
    @EnvironmentObject private var store: WatchTimerStore
    @State private var showDuration = false
    @State private var showFacePicker = false
    @State private var showRun = false
    @State private var intervalDraft: WatchIntervalPreset?
    @State private var editingStage: Int?
    @State private var newPresetTitle = ""
    @State private var showSavePreset = false

    private var plan: WatchIntervalPreset { intervalDraft ?? store.selectedInterval }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                switch mode {
                case .stopwatch:
                    stopwatchSetup
                case .countdown:
                    countdownSetup
                case .interval:
                    intervalSetup
                }

                Button {
                    switch mode {
                    case .stopwatch:
                        if !store.stopwatchRunning { store.toggleStopwatch() }
                    case .countdown:
                        store.startCountdown()
                    case .interval:
                        store.startInterval(plan)
                    }
                    showRun = true
                } label: {
                    Label("Start", systemImage: "play.fill")
                        .font(.system(size: 17, weight: .bold))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(store.palette.accent, in: Capsule())
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
                .padding(.bottom, 20)
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
        }
        .scrollIndicators(.hidden)
        .background(Color.black.ignoresSafeArea())
        .watchWhiteTitle(mode.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showDuration) {
            WatchDurationPickerView(
                title: String(localized: "Duration"),
                seconds: mode == .countdown ? store.selectedSeconds : 0,
                maximumMinutes: 1440
            ) { seconds in
                store.selectedSeconds = seconds
                store.selectedCountdownTitle = String(localized: "Custom timer")
            }
        }
        .navigationDestination(isPresented: $showFacePicker) {
            WatchTimerFacePickerView()
        }
        .navigationDestination(isPresented: $showRun) {
            WatchTimerRunView(mode: mode)
        }
        .sheet(isPresented: $showSavePreset) {
            NavigationStack {
                Form {
                    TextField("Preset name", text: $newPresetTitle)
                    Text(TimerFormat.clock(store.selectedSeconds)).foregroundStyle(.secondary)
                }
                .watchWhiteTitle("Save preset")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showSavePreset = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            store.saveCountdownPreset(title: newPresetTitle)
                            newPresetTitle = ""
                            showSavePreset = false
                        }
                    }
                }
            }
        }
        .sheet(item: Binding(
            get: { editingStage.map { WatchStageEdit(index: $0, stage: plan.stages[$0]) } },
            set: { editingStage = $0?.index }
        )) { edit in
            NavigationStack {
                WatchIntervalStageEditor(stage: edit.stage) { updated in
                    var next = plan
                    if next.stages.indices.contains(edit.index) { next.stages[edit.index] = updated }
                    next.exactSegments = nil
                    intervalDraft = next
                    editingStage = nil
                }
            }
        }
        .onAppear {
            if mode == .interval, intervalDraft == nil {
                intervalDraft = initialInterval ?? store.selectedInterval
            }
        }
    }

    private var stopwatchSetup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Count up from zero. Add laps while running.")
                .font(.system(size: 13))
                .foregroundStyle(watchTimerMuted)
            facePickerRow
            if store.stopwatchElapsedMs > 0 {
                Text(TimerFormat.stopwatchMain(store.stopwatchElapsedMs))
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
        }
    }

    private var countdownSetup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { showDuration = true } label: {
                HStack {
                    Label("Duration", systemImage: "clock")
                    Spacer()
                    Text(TimerFormat.clock(store.selectedSeconds))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(store.palette.accent)
                }
                .padding(12)
                .background(watchTimerSurface, in: RoundedRectangle(cornerRadius: 17))
            }
            .buttonStyle(.plain)

            facePickerRow

            Button {
                newPresetTitle = ""
                showSavePreset = true
            } label: {
                Label("Save current as preset", systemImage: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(watchTimerMuted)
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
            }
            .buttonStyle(.plain)
        }
    }

    private var intervalSetup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(TimerFormat.clock(plan.totalSeconds) + " · " + String(localized: "total"))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(store.palette.accent)

            ForEach(plan.stages.indices, id: \.self) { index in
                let stage = plan.stages[index]
                Button { editingStage = index } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(stage.name.isEmpty ? "\(String(localized: "Stage")) \(index + 1)" : stage.name)
                                .font(.system(size: 14, weight: .bold))
                            Spacer()
                            Text("\(stage.rounds)×")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(store.palette.accent)
                        }
                        Text(stageSummary(stage))
                            .font(.system(size: 11))
                            .foregroundStyle(watchTimerMuted)
                            .lineLimit(2)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(watchTimerSurface, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if plan.stages.count > 1 {
                        Button("Delete stage", role: .destructive) { removeStage(index) }
                    }
                }
            }

            HStack(spacing: 8) {
                Button { addStage() } label: {
                    Label("Add stage", systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(watchTimerSurface, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(plan.stages.count >= 4)
                Button { showFacePicker = true } label: {
                    Image(systemName: "paintpalette")
                        .frame(width: 38, height: 38)
                        .background(watchTimerSurface, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Timer face"))
            }
        }
    }

    private var facePickerRow: some View {
        Button { showFacePicker = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "paintpalette")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(store.palette.accent)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Timer face")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(store.selectedStyle.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(store.palette.accent)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(watchTimerMuted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(watchTimerSurface, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func stageSummary(_ stage: WatchIntervalStage) -> String {
        let values = [
            stage.warmupMinutes > 0 ? "\(String(localized: "Warm-up")) \(stage.warmupMinutes)" : nil,
            stage.focusMinutes > 0 ? "\(String(localized: "Focus")) \(stage.focusMinutes)" : nil,
            stage.restMinutes > 0 ? "\(String(localized: "Rest")) \(stage.restMinutes)" : nil,
            stage.cooldownMinutes > 0 ? "\(String(localized: "Cool-down")) \(stage.cooldownMinutes)" : nil
        ].compactMap { $0 }
        return values.joined(separator: " · ") + "  /  " + stage.loop.title
    }

    private func addStage() {
        guard plan.stages.count < 4 else { return }
        var next = plan
        let index = next.stages.count + 1
        next.stages.append(WatchIntervalStage(name: String(localized: "Stage \(index)"),
                                               warmupMinutes: 0, focusMinutes: 10, restMinutes: 2,
                                               cooldownMinutes: 0, rounds: 2, loop: .focusAndRest))
        next.exactSegments = nil
        intervalDraft = next
    }

    private func removeStage(_ index: Int) {
        var next = plan
        guard next.stages.count > 1, next.stages.indices.contains(index) else { return }
        next.stages.remove(at: index)
        next.exactSegments = nil
        intervalDraft = next
    }
}

private struct WatchStageEdit: Identifiable {
    let index: Int
    var stage: WatchIntervalStage
    var id: Int { index }
}

private struct WatchIntervalStageEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var stage: WatchIntervalStage
    let onSave: (WatchIntervalStage) -> Void
    @State private var picker: WatchStageMinuteField?

    var body: some View {
        List {
            Section {
                minuteRow(String(localized: "Warm-up"), value: $stage.warmupMinutes, color: IntervalKind.warmup.color)
                minuteRow(String(localized: "Focus"), value: $stage.focusMinutes, color: IntervalKind.focus.color)
                minuteRow(String(localized: "Rest"), value: $stage.restMinutes, color: IntervalKind.rest.color)
                minuteRow(String(localized: "Cool-down"), value: $stage.cooldownMinutes, color: IntervalKind.cooldown.color)
            } header: { Text("Phases") }
            Section("Repeat") {
                Picker("Rounds", selection: $stage.rounds) {
                    ForEach(1...20, id: \.self) { Text("\($0)").tag($0) }
                }
                repeatCheckRow(
                    String(localized: "Focus"),
                    color: IntervalKind.focus.color,
                    checked: stage.loop != .restOnly,
                    action: toggleFocusRepeat
                )
                repeatCheckRow(
                    String(localized: "Rest"),
                    color: IntervalKind.rest.color,
                    checked: stage.loop != .focusOnly,
                    action: toggleRestRepeat
                )
            }
            Section("Stage name") {
                TextField("Stage name", text: $stage.name)
            }
            Section {
                Button("Done") { onSave(stage); dismiss() }
                    .font(.headline)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity)
            }
        }
        .watchWhiteTitle(stage.name.isEmpty ? String(localized: "Stage") : stage.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $picker) { field in
            NavigationStack {
                WatchMinuteWheel(value: binding(for: field), title: field.title, range: 0...180)
            }
        }
    }

    private func minuteRow(_ title: String, value: Binding<Int>, color: Color) -> some View {
        Button {
            picker = WatchStageMinuteField(title: title, value: value.wrappedValue)
        } label: {
            HStack {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(title)
                Spacer()
                Text("\(value.wrappedValue) min")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func repeatCheckRow(
        _ title: String,
        color: Color,
        checked: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(title)
                Spacer()
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(checked ? color : .secondary)
            }
        }
    }

    private func toggleFocusRepeat() {
        switch stage.loop {
        case .focusAndRest: stage.loop = .restOnly
        case .restOnly: stage.loop = .focusAndRest
        case .focusOnly: break // Keep at least one phase selected for repeat.
        }
    }

    private func toggleRestRepeat() {
        switch stage.loop {
        case .focusAndRest: stage.loop = .focusOnly
        case .focusOnly: stage.loop = .focusAndRest
        case .restOnly: break // Keep at least one phase selected for repeat.
        }
    }

    private func binding(for field: WatchStageMinuteField) -> Binding<Int> {
        switch field.title {
        case String(localized: "Warm-up"): $stage.warmupMinutes
        case String(localized: "Focus"): $stage.focusMinutes
        case String(localized: "Rest"): $stage.restMinutes
        default: $stage.cooldownMinutes
        }
    }
}

private struct WatchStageMinuteField: Identifiable {
    let title: String
    let value: Int
    var id: String { title }
}

private struct WatchMinuteWheel: View {
    @Binding var value: Int
    let title: String
    let range: ClosedRange<Int>

    var body: some View {
        VStack(spacing: 6) {
            Picker(title, selection: $value) {
                ForEach(range, id: \.self) { value in
                    Text("\(value) min").tag(value)
                }
            }
            .labelsHidden()
            .pickerStyle(.wheel)
        }
        .padding(.horizontal, 8)
        .watchWhiteTitle(title)
    }
}

private struct WatchDurationPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var hours: Int
    @State private var minutes: Int
    @State private var seconds: Int
    let title: String
    let maximumMinutes: Int
    let onSave: (Int) -> Void

    init(title: String, seconds: Int, maximumMinutes: Int, onSave: @escaping (Int) -> Void) {
        self.title = title
        self.maximumMinutes = maximumMinutes
        self.onSave = onSave
        _hours = State(initialValue: seconds / 3600)
        _minutes = State(initialValue: (seconds / 60) % 60)
        _seconds = State(initialValue: seconds % 60)
    }

    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(.headline)
            HStack(spacing: 0) {
                wheel(value: $hours, range: 0...min(24, maximumMinutes / 60), label: "h")
                Text(":").font(.title3.bold())
                wheel(value: $minutes, range: 0...59, label: "m")
                Text(":").font(.title3.bold())
                wheel(value: $seconds, range: 0...59, label: "s")
            }
            .frame(height: 110)
            Button("Done") {
                let selected = hours * 3600 + minutes * 60 + seconds
                onSave(min(max(selected, 1), maximumMinutes * 60))
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        }
        .padding(.horizontal, 4)
        .watchWhiteTitle(title)
    }

    private func wheel(value: Binding<Int>, range: ClosedRange<Int>, label: String) -> some View {
        Picker(label, selection: value) {
            ForEach(range, id: \.self) { item in
                Text(String(format: "%02d", item) + label).tag(item)
            }
        }
        .labelsHidden()
        .pickerStyle(.wheel)
        .frame(maxWidth: .infinity)
        .clipped()
    }
}

private struct WatchTimerFacePickerView: View {
    @EnvironmentObject private var store: WatchTimerStore
    @State private var previewModel = TimerDialModel(initialSeconds: 25 * 60)
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)
    private let swatchColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 6)
    /// Faces are drawn at this size, then scaled down, so each tile is the real face rather than an icon.
    private let renderSize: CGFloat = 132
    private let thumbSize: CGFloat = 46

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(TimerDialStyle.allCases) { face in
                        faceTile(face)
                    }
                }
                Text("Color palette")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(argb: 0xFFA1A1A6))
                    .padding(.top, 8)
                    .padding(.horizontal, 4)
                LazyVGrid(columns: swatchColumns, spacing: 6) {
                    ForEach(TimerPalettes.all) { palette in
                        swatch(palette)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .background(Color.black.ignoresSafeArea())
        .watchWhiteTitle("Timer face")
    }

    private func faceTile(_ face: TimerDialStyle) -> some View {
        let selected = store.selectedStyle == face
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let ctx = TimerFaceContext(
            // Leave room for rims/rings/device bodies that draw outside dialSize, so every face fits its tile.
            dialSize: renderSize / 1.2, availableWidth: renderSize, phase: .paused,
            progress: 0.68, runGeneration: 0, restartedFromDone: false,
            remainingMs: 17 * 60 * 1_000, configuredSeconds: 25 * 60, animated: false,
            seconds: 17 * 60, palette: store.palette, pageColor: .black, dark: true
        )
        return Button { store.setFace(face) } label: {
            VStack(spacing: 2) {
                TimerFaceView(style: face, ctx: ctx, model: previewModel)
                    .frame(width: renderSize, height: renderSize)
                    .scaleEffect(thumbSize / renderSize)
                    .frame(width: thumbSize, height: thumbSize)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                Text(face.title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(selected ? store.palette.accent : Color(argb: 0xFFD1D1D6))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background(watchTimerSurface, in: shape)
            .overlay { shape.strokeBorder(selected ? store.palette.accent : .clear, lineWidth: 2) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(face.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func swatch(_ palette: TimerPalette) -> some View {
        let selected = palette.id == store.selectedPaletteID
        return Button { store.setPalette(palette) } label: {
            Canvas { gc, size in
                let r = min(size.width, size.height) / 2
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                func circle(_ rad: CGFloat) -> Path {
                    Path(ellipseIn: CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2))
                }
                if selected {
                    gc.stroke(circle(r - 1), with: .color(Color.white.opacity(0.92)), lineWidth: 1.8)
                }
                let inner = r - 3.5
                let faceCol = (palette.solid ? palette.disc : nil) ?? Color(argb: 0xFFDCE6F7)
                gc.fill(circle(inner), with: .linearGradient(
                    Gradient(colors: [Color.lerp(faceCol, .white, 0.25), faceCol, Color.lerp(faceCol, .black, 0.18)]),
                    startPoint: CGPoint(x: c.x - inner, y: c.y - inner),
                    endPoint: CGPoint(x: c.x + inner, y: c.y + inner)))
                var arc = Path()
                arc.addArc(center: c, radius: inner * 0.78, startAngle: .degrees(-20), endAngle: .degrees(130), clockwise: false)
                gc.stroke(arc, with: .color(palette.accent), style: StrokeStyle(lineWidth: inner * 0.22, lineCap: .round))
                gc.stroke(circle(inner), with: .color(Color.white.opacity(0.14)), lineWidth: 0.6)
            }
            .frame(width: 28, height: 28)
            .scaleEffect(selected ? 1 : 0.92)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: selected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(palette.displayName))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct WatchTimerRunView: View {
    let mode: WatchTimerMode
    @EnvironmentObject private var store: WatchTimerStore
    @Environment(\.dismiss) private var dismiss
    @State private var faceModel = TimerDialModel(initialSeconds: 25 * 60)
    /// Digital Crown position while setting a countdown, in seconds (one detent = one minute).
    @State private var crownSeconds = 25.0 * 60

    /// The countdown face is being set: the dial takes drags and the crown changes the time.
    private var isSettingCountdown: Bool { mode == .countdown && store.countdownPhase == .setup }

    var body: some View {
        GeometryReader { viewport in
            let compact = viewport.size.width < 190 || viewport.size.height < 200
            let controlSize: CGFloat = mode == .interval ? (compact ? 34 : 38) : (compact ? 40 : 44)
            let statusHeight: CGFloat = mode == .interval ? 16 : 0
            // Leave just enough margin for the outer rim/ring while maximizing dial size.
            let dialSize = min(viewport.size.width - 8,
                               max(96, viewport.size.height - statusHeight - controlSize - (compact ? 6 : 8))) / 1.04

            TimelineView(.periodic(from: .now, by: 0.25)) { timeline in
                let page = VStack(spacing: 6) {
                    Spacer(minLength: 0)
                    switch mode {
                    case .countdown:
                        countdownRun(at: timeline.date, dialSize: dialSize, availableWidth: viewport.size.width - 16, controlSize: controlSize)
                    case .stopwatch:
                        stopwatchRun(at: timeline.date, dialSize: dialSize, availableWidth: viewport.size.width - 16, controlSize: controlSize)
                    case .interval:
                        intervalRun(at: timeline.date, dialSize: dialSize, availableWidth: viewport.size.width - 16, controlSize: controlSize, compact: compact)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, compact ? 4 : 6)
                .frame(width: viewport.size.width, height: viewport.size.height)

                if mode == .stopwatch && !store.stopwatchLaps.isEmpty {
                    // Dial and buttons fill the screen; laps sit below the buttons, reached by scrolling.
                    ScrollView {
                        VStack(spacing: 6) {
                            page
                            lapList
                                .padding(.horizontal, 8)
                                .padding(.bottom, 12)
                        }
                    }
                    .scrollIndicators(.hidden)
                } else {
                    page
                }
            }
            .background(Color.black.ignoresSafeArea())
        }
        .ignoresSafeArea(edges: .bottom)
        // System navigation bar: native back button and clock; omit title on countdown so it doesn't truncate beside the palette icon.
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if mode == .countdown {
                // Timer face (skin) and colours, on the same row as the back button.
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        WatchTimerFacePickerView()
                    } label: {
                        Image(systemName: "paintpalette")
                    }
                    .accessibilityLabel(Text("Timer face"))
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Text(runTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .focusable(isSettingCountdown)
        .digitalCrownRotation(
            $crownSeconds,
            from: Double(TimerLimits.minSeconds), through: Double(TimerLimits.maxSeconds),
            by: 60, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true
        )
        .onChange(of: crownSeconds) { _, value in
            guard isSettingCountdown else { return }
            let seconds = Int(value.rounded())
            if store.selectedSeconds != seconds { store.selectedSeconds = seconds }
        }
        .onChange(of: store.selectedSeconds) { _, value in
            // Skip the echo of a drag on the face, which would reset the knob mid-gesture.
            if faceModel.totalSeconds != value { faceModel.setTotal(value) }
            if Int(crownSeconds.rounded()) != value { crownSeconds = Double(value) }
        }
        .onChange(of: store.currentIntervalSegment?.seconds) { _, value in
            if let value { faceModel.setTotal(value) }
        }
        .task {
            let initial = mode == .interval
                ? (store.currentIntervalSegment?.seconds ?? store.selectedSeconds)
                : store.selectedSeconds
            faceModel.setTotal(initial)
            crownSeconds = Double(store.selectedSeconds)
        }
    }

    private var runTitle: String {
        switch mode {
        case .countdown:
            return store.selectedCountdownTitle
        case .stopwatch:
            return String(localized: "Stopwatch")
        case .interval:
            if store.intervalStatus != .finished, let segment = store.currentIntervalSegment {
                return segment.title
            }
            return String(localized: "Interval")
        }
    }

    /// Every lap, newest first and in the accent colour, below the stopwatch buttons.
    private var lapList: some View {
        VStack(spacing: 0) {
            ForEach(store.stopwatchLaps.indices.reversed(), id: \.self) { index in
                let prev = index > 0 ? store.stopwatchLaps[index - 1] : 0
                let split = max(store.stopwatchLaps[index] - prev, 0)
                let isLatest = index == store.stopwatchLaps.count - 1
                HStack {
                    Text("\(String(localized: "Lap")) \(index + 1)")
                        .foregroundStyle(isLatest ? store.palette.accent : watchTimerMuted)
                    Spacer(minLength: 6)
                    Text(TimerFormat.stopwatchMain(split) + TimerFormat.stopwatchFraction(split))
                        .monospacedDigit()
                        .foregroundStyle(isLatest ? .white : watchTimerMuted)
                }
                .font(.system(size: 14, weight: isLatest ? .semibold : .regular, design: .rounded))
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .overlay(alignment: .bottom) {
                    if index > 0 { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5) }
                }
            }
        }
        .background(watchTimerSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func countdownRun(at date: Date, dialSize: CGFloat, availableWidth: CGFloat, controlSize: CGFloat) -> some View {
        let remaining = countdownRemaining(at: date)
        let phase = store.countdownPhase
        let context = faceContext(
            dialSize: dialSize,
            availableWidth: availableWidth,
            phase: phase,
            remaining: remaining,
            total: store.countdownTotal,
            seconds: remaining
        )

        TimerFaceView(style: store.selectedStyle, ctx: context, model: faceModel,
                      onPrimary: { store.toggleCountdown() },
                      onTick: { _ in
                          // Dragging the face sets the duration; keep the store in step so Start uses it.
                          guard store.countdownPhase == .setup else { return }
                          WKInterfaceDevice.current().play(.click)
                          if store.selectedSeconds != faceModel.totalSeconds {
                              store.selectedSeconds = faceModel.totalSeconds
                          }
                      })
            .frame(width: dialSize, height: dialSize)

        HStack(spacing: 18) {
            circleControlButton(
                icon: phase == .done ? "arrow.counterclockwise" : (phase == .running ? "pause.fill" : "play.fill"),
                label: phase == .done ? "Restart" : (phase == .running ? "Pause" : (phase == .paused ? "Resume" : "Start")),
                size: controlSize,
                foreground: store.palette.accent,
                background: store.palette.accent.opacity(0.24)
            ) {
                if phase == .done {
                    store.startCountdown()
                } else {
                    store.toggleCountdown()
                }
            }

            circleControlButton(
                icon: "stop.fill",
                label: phase == .done ? "Stop" : "Reset",
                size: controlSize,
                foreground: .white,
                background: Color(argb: 0xFF2C2C2E),
                enabled: phase != .setup
            ) {
                if phase == .done {
                    store.resetCountdown()
                    dismiss()
                } else {
                    store.resetCountdown()
                }
            }
        }
    }

    @ViewBuilder
    private func countdownStatusLine(phase: TimerPhase, remaining: Int, at date: Date) -> some View {
        switch phase {
        case .running:
            let endText = date.addingTimeInterval(TimeInterval(remaining))
                .formatted(.dateTime.hour().minute())
            Text("Ends \(endText)")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(watchTimerMuted)
        case .paused:
            Text("Paused")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(store.palette.accent)
        case .done:
            Text("Time's Up")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(store.palette.accent)
        case .setup:
            Color.clear
        }
    }

    @ViewBuilder
    private func stopwatchRun(at date: Date, dialSize: CGFloat, availableWidth: CGFloat, controlSize: CGFloat) -> some View {
        let elapsed = store.stopwatchBase + (store.stopwatchRunning
                                             ? Int64(max(date.timeIntervalSince(store.stopwatchStartedAt ?? date), 0) * 1000) : 0)

        StopwatchFace(face: store.selectedStyle, elapsedMs: elapsed, running: store.stopwatchRunning,
                      dialSize: dialSize, availableWidth: availableWidth, palette: store.palette,
                      pageColor: .black, dark: true)
            .frame(maxWidth: .infinity)
            .frame(height: dialSize)

        HStack(spacing: 18) {
            circleControlButton(
                icon: store.stopwatchRunning ? "pause.fill" : "play.fill",
                label: store.stopwatchRunning ? "Pause" : "Start",
                size: controlSize,
                foreground: store.palette.accent,
                background: store.palette.accent.opacity(0.24)
            ) {
                store.toggleStopwatch()
            }

            circleControlButton(
                icon: store.stopwatchRunning ? "flag.fill" : "arrow.counterclockwise",
                label: store.stopwatchRunning ? "Lap" : "Reset",
                size: controlSize,
                foreground: .white,
                background: Color(argb: 0xFF2C2C2E),
                enabled: store.stopwatchRunning || elapsed > 0
            ) {
                store.lapOrResetStopwatch()
            }
        }
    }

    @ViewBuilder
    private func intervalRun(
        at date: Date,
        dialSize: CGFloat,
        availableWidth: CGFloat,
        controlSize: CGFloat,
        compact: Bool
    ) -> some View {
        let buttonSpacing: CGFloat = compact ? 6 : 8

        if store.intervalStatus == .finished {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(store.palette.accent)
                Text("Interval complete")
                    .font(.system(size: 15, weight: .bold))
            }
            .frame(height: dialSize)

            Spacer(minLength: 0)

            HStack(spacing: 12) {
                circleControlButton(
                    icon: "backward.end.fill",
                    label: "Previous",
                    size: controlSize,
                    foreground: .white,
                    background: Color(argb: 0xFF2C2C2E)
                ) {
                    store.previousInterval()
                }
                circleControlButton(
                    icon: "arrow.counterclockwise",
                    label: "Restart",
                    size: controlSize,
                    foreground: store.palette.accent,
                    background: store.palette.accent.opacity(0.24)
                ) {
                    store.startInterval()
                }
                circleControlButton(
                    icon: "stop.fill",
                    label: "Stop",
                    size: controlSize,
                    foreground: .white,
                    background: Color(argb: 0xFF2C2C2E)
                ) {
                    store.stopInterval()
                    dismiss()
                }
            }
        } else if let segment = store.currentIntervalSegment {
            let remaining = intervalRemaining(at: date)
            let phase: TimerPhase = store.intervalStatus == .paused || store.intervalStatus == .waiting
                ? .paused : .running

            TimerFaceView(
                style: store.selectedStyle,
                ctx: faceContext(
                    dialSize: dialSize,
                    availableWidth: availableWidth,
                    phase: phase,
                    remaining: remaining,
                    total: segment.seconds,
                    seconds: remaining
                ),
                model: faceModel,
                onPrimary: { store.toggleInterval() }
            )
            .frame(width: dialSize, height: dialSize)

            Group {
                if let next = store.nextIntervalSegment {
                    HStack(spacing: 4) {
                        Circle().fill(next.kind.color).frame(width: 5, height: 5)
                        Text(nextPhaseText(next))
                            .lineLimit(1)
                    }
                } else {
                    Text("Last phase")
                }
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(watchTimerMuted)
            .frame(height: 16)

            HStack(spacing: buttonSpacing) {
                circleControlButton(
                    icon: "backward.end.fill",
                    label: "Previous",
                    size: controlSize,
                    foreground: .white,
                    background: Color(argb: 0xFF2C2C2E),
                    enabled: canGoToPreviousInterval(segment: segment, remaining: remaining)
                ) {
                    store.previousInterval()
                }

                circleControlButton(
                    icon: intervalPrimaryIcon,
                    label: intervalPrimaryTitle,
                    size: controlSize,
                    foreground: store.palette.accent,
                    background: store.palette.accent.opacity(0.24)
                ) {
                    store.toggleInterval()
                }

                circleControlButton(
                    icon: "forward.end.fill",
                    label: "Skip",
                    size: controlSize,
                    foreground: .white,
                    background: Color(argb: 0xFF2C2C2E)
                ) {
                    store.skipInterval()
                }

                circleControlButton(
                    icon: "stop.fill",
                    label: "Stop",
                    size: controlSize,
                    foreground: .white,
                    background: Color(argb: 0xFF2C2C2E)
                ) {
                    store.stopInterval()
                    dismiss()
                }
            }
        } else {
            VStack(spacing: 8) {
                Text(store.intervalStatus == .idle ? "Interval stopped" : "Interval complete")
                    .font(.headline)
                Button("Restart") { store.startInterval() }
                    .buttonStyle(.borderedProminent)
            }
            .frame(height: dialSize)
        }
    }

    private func intervalStepBadge(_ segment: WatchIntervalSegment) -> String? {
        if segment.rounds > 1 { return "\(segment.round)/\(segment.rounds)" }
        if store.intervalSegments.count > 1 {
            return "\(store.intervalIndex + 1)/\(store.intervalSegments.count)"
        }
        return nil
    }

    private func nextPhaseText(_ next: WatchIntervalSegment) -> String {
        let mins = max(next.seconds / 60, 1)
        return String(localized: "Next: \(next.title) \(mins)m")
    }

    private func canGoToPreviousInterval(segment: WatchIntervalSegment, remaining: Int) -> Bool {
        store.intervalIndex > 0 || (segment.seconds - remaining) >= 3
    }

    private var intervalPrimaryTitle: LocalizedStringKey {
        switch store.intervalStatus {
        case .running: "Pause"
        case .paused: "Resume"
        case .waiting: "Next"
        case .finished: "Restart"
        case .idle: "Start"
        }
    }

    private var intervalPrimaryIcon: String {
        switch store.intervalStatus {
        case .running: "pause.fill"
        case .paused, .idle: "play.fill"
        case .waiting: "forward.fill"
        case .finished: "arrow.counterclockwise"
        }
    }

    private func countdownRemaining(at date: Date) -> Int {
        switch store.countdownPhase {
        case .running: return store.countdownEnd.map { max(Int(ceil($0.timeIntervalSince(date))), 0) } ?? 0
        case .paused: return store.countdownPaused
        case .done: return 0
        case .setup: return store.selectedSeconds
        }
    }

    private func intervalRemaining(at date: Date) -> Int {
        if store.intervalStatus == .running, let end = store.intervalEnd {
            return max(Int(ceil(end.timeIntervalSince(date))), 0)
        }
        return store.intervalPaused
    }

    private func faceContext(
        dialSize: CGFloat,
        availableWidth: CGFloat,
        phase: TimerPhase,
        remaining: Int,
        total: Int,
        seconds: Int
    ) -> TimerFaceContext {
        let totalMs = Int64(max(total, 1)) * 1_000
        let remainingMs = Int64(max(remaining, 0)) * 1_000
        return TimerFaceContext(
            dialSize: dialSize, availableWidth: availableWidth, phase: phase,
            progress: min(max(Double(remainingMs) / Double(totalMs), 0), 1),
            runGeneration: 1, restartedFromDone: false, remainingMs: remainingMs,
            configuredSeconds: max(total, 1), animated: false, seconds: seconds,
            palette: store.palette, pageColor: .black, dark: true
        )
    }

    private func circleControlButton(
        icon: String,
        label: LocalizedStringKey,
        size: CGFloat,
        foreground: Color,
        background: Color,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.40, weight: .semibold))
                .foregroundStyle(foreground)
                .frame(width: size, height: size)
                .background(background, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.38)
        .accessibilityLabel(Text(label))
    }
}

#Preview("Watch timer") {
    NavigationStack {
        WatchTimerHomeView()
            .environmentObject(WatchTimerStore())
            .preferredColorScheme(.dark)
    }
}
