import SwiftUI
import WatchKit

private let watchTimerSurface = Color(argb: 0xFF222225)
private let watchTimerMuted = Color(argb: 0xFFA1A1A6)

struct WatchTimerHomeView: View {
    @EnvironmentObject private var store: WatchTimerStore
    @State private var selectedMode: WatchTimerMode?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        Spacer(minLength: 0)
                        ForEach(WatchTimerMode.allCases) { mode in
                            Button {
                                if mode == .countdown, let first = store.countdownPresets.first {
                                    store.choose(first)
                                }
                                if mode == .interval, let first = store.intervalPresets.first {
                                    store.selectedInterval = first
                                }
                                selectedMode = mode
                            } label: {
                                Image(systemName: mode.symbol)
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 48, height: 48)
                                    .background(watchTimerSurface, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(mode.title))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)

                    Text("Interval timer")
                        .font(.system(size: 25, weight: .bold))
                        .accessibilityAddTraits(.isHeader)

                    if let plan = store.intervalPresets.first {
                        Button {
                            store.selectedInterval = plan
                            selectedMode = .interval
                        } label: {
                            WatchIntervalSummaryCard(plan: plan)
                        }
                        .buttonStyle(.plain)
                    }

                    HStack {
                        Text("Timer hub")
                            .font(.system(size: 23, weight: .bold))
                        Spacer()
                        Button {
                            let plan = WatchIntervalPreset(id: UUID().uuidString,
                                                           title: String(localized: "New interval"),
                                                           stages: [WatchIntervalStage(
                                                            name: String(localized: "Stage 1"),
                                                            warmupMinutes: 1, focusMinutes: 5, restMinutes: 1,
                                                            cooldownMinutes: 0, rounds: 2, loop: .focusAndRest)])
                            store.saveIntervalPreset(plan)
                            selectedMode = .interval
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .bold))
                                .frame(width: 28, height: 28)
                                .background(watchTimerSurface, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("New interval"))
                    }

                    VStack(spacing: 8) {
                        ForEach(store.countdownPresets) { preset in
                            Button {
                                store.choose(preset)
                                selectedMode = .countdown
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: preset.icon)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(store.palette.accent)
                                        .frame(width: 24)
                                    Text(preset.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text(TimerFormat.clock(preset.seconds))
                                        .font(.system(size: 16, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(store.palette.accent)
                                }
                                .padding(.horizontal, 13)
                                .frame(minHeight: 54)
                                .background(watchTimerSurface, in: RoundedRectangle(cornerRadius: 19))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Interval plans")
                            .font(.system(size: 18, weight: .bold))
                        ForEach(store.intervalPresets) { plan in
                            Button {
                                store.selectedInterval = plan
                                selectedMode = .interval
                            } label: {
                                HStack {
                                    Text(plan.title).font(.system(size: 14, weight: .semibold))
                                    Spacer()
                                    Text(TimerFormat.clock(plan.totalSeconds))
                                        .font(.system(size: 12, weight: .medium, design: .rounded))
                                        .foregroundStyle(watchTimerMuted)
                                }
                                .padding(.horizontal, 12)
                                .frame(minHeight: 42)
                                .background(watchTimerSurface.opacity(0.72), in: RoundedRectangle(cornerRadius: 15))
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if !WatchIntervalPreset.defaults.contains(where: { $0.id == plan.id }) {
                                    Button("Delete interval", role: .destructive) {
                                        store.deleteIntervalPreset(plan)
                                    }
                                }
                            }
                        }
                    }
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 18)
        }
        .scrollIndicators(.hidden)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .tint(store.palette.accent)
        .sheet(item: $selectedMode) { mode in
            NavigationStack { WatchTimerSetupView(mode: mode) }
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
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text(plan.title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                Spacer()
                Text("\(totalMinutes):00")
                    .font(.system(size: 15, weight: .medium, design: .rounded))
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
        .padding(13)
        .background(watchTimerSurface, in: RoundedRectangle(cornerRadius: 22))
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

struct WatchTimerSetupView: View {
    let mode: WatchTimerMode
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
                Text(mode.title)
                    .font(.system(size: 23, weight: .bold))
                    .accessibilityAddTraits(.isHeader)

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
        .navigationTitle(mode.title)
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
                .navigationTitle("Save preset")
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
                    intervalDraft = next
                    store.updateInterval(next)
                    editingStage = nil
                }
            }
        }
        .onAppear {
            if mode == .interval { intervalDraft = store.selectedInterval }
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
            Text(store.selectedCountdownTitle)
                .font(.system(size: 15, weight: .semibold))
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

            Text("Presets").font(.system(size: 14, weight: .bold))
            ForEach(store.countdownPresets) { preset in
                Button { store.choose(preset) } label: {
                    HStack {
                        Text(preset.title)
                        Spacer()
                        Text(TimerFormat.clock(preset.seconds))
                            .monospacedDigit()
                            .foregroundStyle(store.palette.accent)
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 11)
                    .frame(minHeight: 38)
                    .background(store.selectedSeconds == preset.seconds ? store.palette.accent.opacity(0.20) : watchTimerSurface,
                                in: RoundedRectangle(cornerRadius: 13))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if !WatchCountdownPreset.defaults.contains(where: { $0.id == preset.id }) {
                        Button("Delete preset", role: .destructive) { store.deleteCountdownPreset(preset) }
                    }
                }
            }
            Button {
                newPresetTitle = store.selectedCountdownTitle
                showSavePreset = true
            } label: {
                Label("Save current as preset", systemImage: "plus")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.plain)
            facePickerRow
        }
    }

    private var intervalSetup: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Plan name", text: Binding(
                get: { plan.title },
                set: { var next = plan; next.title = $0; intervalDraft = next; store.updateInterval(next) }
            ))
            .font(.system(size: 16, weight: .semibold))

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
            Text(TimerFormat.clock(plan.totalSeconds) + " · " + String(localized: "total"))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(store.palette.accent)
        }
    }

    private var facePickerRow: some View {
        Button { showFacePicker = true } label: {
            HStack {
                Label("Timer face", systemImage: "paintpalette")
                Spacer()
                Text(store.selectedStyle.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(store.palette.accent)
                    .lineLimit(1)
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(11)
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
        intervalDraft = next
        store.updateInterval(next)
    }

    private func removeStage(_ index: Int) {
        var next = plan
        guard next.stages.count > 1, next.stages.indices.contains(index) else { return }
        next.stages.remove(at: index)
        intervalDraft = next
        store.updateInterval(next)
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
                TextField("Stage name", text: $stage.name)
                minuteRow(String(localized: "Warm-up"), value: $stage.warmupMinutes, color: IntervalKind.warmup.color)
                minuteRow(String(localized: "Focus"), value: $stage.focusMinutes, color: IntervalKind.focus.color)
                minuteRow(String(localized: "Rest"), value: $stage.restMinutes, color: IntervalKind.rest.color)
                minuteRow(String(localized: "Cool-down"), value: $stage.cooldownMinutes, color: IntervalKind.cooldown.color)
            } header: { Text("Phases") }
            Section("Repeat") {
                Picker("Rounds", selection: $stage.rounds) {
                    ForEach(1...20, id: \.self) { Text("\($0)").tag($0) }
                }
                Picker("Repeat these", selection: $stage.loop) {
                    ForEach(WatchIntervalLoop.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
            }
            Section {
                Button("Done") { onSave(stage); dismiss() }
                    .font(.headline)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(stage.name.isEmpty ? String(localized: "Stage") : stage.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $picker) { field in
            NavigationStack {
                WatchMinuteWheel(title: field.title, value: binding(for: field), range: 0...180)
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
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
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
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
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
    private let columns = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Timer face").font(.headline)
                LazyVGrid(columns: columns, spacing: 7) {
                    ForEach(TimerDialStyle.allCases) { face in
                        Button { store.setFace(face) } label: {
                            Text(face.title)
                                .font(.system(size: 11, weight: .semibold))
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .background(store.selectedStyle == face ? store.palette.accent.opacity(0.30) : watchTimerSurface,
                                            in: RoundedRectangle(cornerRadius: 13))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 13)
                                        .stroke(store.selectedStyle == face ? store.palette.accent : .clear, lineWidth: 1)
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("Color palette").font(.headline).padding(.top, 5)
                ForEach(TimerPalettes.all) { palette in
                    paletteRow(palette)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Timer face")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func paletteRow(_ palette: TimerPalette) -> some View {
        Button { store.setPalette(palette) } label: {
            HStack(spacing: 9) {
                Circle().fill(palette.accent).frame(width: 14, height: 14)
                RoundedRectangle(cornerRadius: 4)
                    .fill(palette.disc ?? Color(argb: 0xFF2C2C2E))
                    .frame(width: 26, height: 16)
                Text(palette.displayName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Spacer()
                if palette.id == store.selectedPaletteID { Image(systemName: "checkmark").font(.caption.bold()) }
            }
            .padding(.horizontal, 9)
            .frame(minHeight: 32)
            .background(store.selectedPaletteID == palette.id ? store.palette.accent.opacity(0.2) : watchTimerSurface,
                        in: RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
    }
}

struct WatchTimerRunView: View {
    let mode: WatchTimerMode
    @EnvironmentObject private var store: WatchTimerStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var faceModel = TimerDialModel(initialSeconds: 25 * 60)

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { timeline in
            ScrollView {
                VStack(spacing: 8) {
                    switch mode {
                    case .countdown: countdownRun(at: timeline.date)
                    case .stopwatch: stopwatchRun(at: timeline.date)
                    case .interval: intervalRun(at: timeline.date)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 6)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            .background(Color.black.ignoresSafeArea())
        }
        .navigationTitle(mode.title)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: store.selectedSeconds) { _, value in faceModel.setTotal(value) }
        .onChange(of: store.currentIntervalSegment?.seconds) { _, value in
            if let value { faceModel.setTotal(value) }
        }
        .task {
            let initial = mode == .interval
                ? (store.currentIntervalSegment?.seconds ?? store.selectedSeconds)
                : store.selectedSeconds
            faceModel.setTotal(initial)
        }
    }

    @ViewBuilder private func countdownRun(at date: Date) -> some View {
        let remaining = countdownRemaining(at: date)
        let phase = store.countdownPhase
        let context = faceContext(phase: phase, remaining: remaining, total: store.countdownTotal,
                                  seconds: remaining, date: date)
        Text(store.selectedCountdownTitle)
            .font(.system(size: 18, weight: .bold))
        TimerFaceView(style: store.selectedStyle, ctx: context, model: faceModel,
                      onPrimary: { store.toggleCountdown() })
            .frame(height: 158)
            .background(watchTimerSurface.opacity(0.6), in: RoundedRectangle(cornerRadius: 20))
        HStack(spacing: 8) {
            runButton(phase == .running ? "Pause" : (phase == .paused ? "Resume" : "Start"),
                      icon: phase == .running ? "pause.fill" : "play.fill") { store.toggleCountdown() }
            runButton("Reset", icon: "arrow.counterclockwise") { store.resetCountdown() }
        }
        Text(TimerFormat.clock(remaining)).font(.system(size: 13, weight: .semibold, design: .rounded))
            .monospacedDigit().foregroundStyle(watchTimerMuted)
    }

    @ViewBuilder private func stopwatchRun(at date: Date) -> some View {
        let elapsed = store.stopwatchBase + (store.stopwatchRunning
                                             ? Int64(max(date.timeIntervalSince(store.stopwatchStartedAt ?? date), 0) * 1000) : 0)
        StopwatchFace(face: store.selectedStyle, elapsedMs: elapsed, running: store.stopwatchRunning,
                      dialSize: 154, availableWidth: 176, palette: store.palette,
                      pageColor: .black, dark: colorScheme == .dark)
            .frame(height: 154)
        HStack(spacing: 8) {
            runButton(store.stopwatchRunning ? "Pause" : "Start",
                      icon: store.stopwatchRunning ? "pause.fill" : "play.fill") { store.toggleStopwatch() }
            runButton(store.stopwatchRunning ? "Lap" : "Reset",
                      icon: store.stopwatchRunning ? "flag.fill" : "stop.fill") { store.lapOrResetStopwatch() }
        }
        if !store.stopwatchLaps.isEmpty {
            VStack(spacing: 3) {
                ForEach(Array(store.stopwatchLaps.enumerated().reversed().prefix(4)), id: \.offset) { index, lap in
                    HStack {
                        Text("\(String(localized: "Lap")) \(index + 1)")
                        Spacer()
                        Text(TimerFormat.stopwatchMain(lap)).monospacedDigit()
                    }
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(watchTimerMuted)
                }
            }
        }
    }

    @ViewBuilder private func intervalRun(at date: Date) -> some View {
        let segment = store.currentIntervalSegment
        if store.intervalStatus == .finished {
            Text("Interval complete").font(.headline)
            Button("Restart") { store.startInterval() }.buttonStyle(.borderedProminent)
        } else if let segment {
            Text(store.activeIntervalTitle).font(.system(size: 17, weight: .bold))
            intervalSummary
            HStack {
                Text(segment.title).font(.system(size: 15, weight: .bold))
                Spacer()
                if segment.rounds > 1 {
                    Text("\(segment.round) / \(segment.rounds)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(watchTimerMuted)
                }
            }
            let remaining = intervalRemaining(at: date)
            let phase: TimerPhase = store.intervalStatus == .paused || store.intervalStatus == .waiting
                ? .paused : .running
            TimerFaceView(
                style: store.selectedStyle,
                ctx: faceContext(phase: phase,
                                 remaining: remaining, total: segment.seconds, seconds: remaining, date: date),
                model: faceModel,
                onPrimary: { store.toggleInterval() }
            )
            .frame(height: 148)
            .background(watchTimerSurface.opacity(0.6), in: RoundedRectangle(cornerRadius: 20))
            HStack(spacing: 7) {
                runButton(intervalPrimaryTitle,
                          icon: intervalPrimaryIcon) {
                    store.toggleInterval()
                }
                runButton("Skip", icon: "forward.end.fill") { store.skipInterval() }
                runButton("Stop", icon: "stop.fill") { store.stopInterval() }
            }
        } else {
            Text(store.intervalStatus == .idle ? "Interval stopped" : "Interval complete").font(.headline)
            Button("Restart") { store.startInterval() }.buttonStyle(.borderedProminent)
        }
    }

    private var intervalSummary: some View {
        WatchIntervalSummaryCard(plan: store.selectedInterval)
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

    private func faceContext(phase: TimerPhase, remaining: Int, total: Int, seconds: Int, date: Date) -> TimerFaceContext {
        let totalMs = Int64(max(total, 1)) * 1_000
        let remainingMs = Int64(max(remaining, 0)) * 1_000
        return TimerFaceContext(
            dialSize: 160, availableWidth: 184, phase: phase,
            progress: min(max(Double(remainingMs) / Double(totalMs), 0), 1),
            runGeneration: 1, restartedFromDone: false, remainingMs: remainingMs,
            configuredSeconds: max(total, 1), animated: false, seconds: seconds,
            palette: store.palette, pageColor: .black, dark: true
        )
    }

    private func runButton(_ title: LocalizedStringKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .bold))
                .frame(maxWidth: .infinity, minHeight: 40)
        }
        .buttonStyle(.bordered)
        .tint(store.palette.accent)
    }
}

#Preview("Watch timer") {
    NavigationStack {
        WatchTimerHomeView()
            .environmentObject(WatchTimerStore())
            .preferredColorScheme(.dark)
    }
}
