import SwiftUI
import PhotosUI

// Interval activity editor (Android IntervalEditorSheet / StageCard / IntervalStepGroup), built on a native Form.
// Each stage: an optional name, steps before the loop, one or more loops (rounds + skip last rest + items) and
// steps after. Steps are edited inline (kind + h/m/s wheels), swiped to delete or to indent / outdent.

private enum IntervalStepGroup: Hashable {
    case before
    case loop(String)
    case after
}

private struct IntervalStepLocation {
    let stageIndex: Int
    let group: IntervalStepGroup
}

private let intervalLoopPurple = Color(argb: 0xFFAF52DE)

@MainActor
struct IntervalEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    let isNew: Bool
    let onSave: (IntervalSequence) -> Void
    let onDelete: () -> Void

    @State private var draft: IntervalSequence
    @State private var initial: IntervalSequence
    @State private var expandedStep: String?
    @State private var activeSwipeId: String?
    @StateObject private var intervalReorder = ListRowReorder(liveIndentOverlay: true)
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @State private var photoItem: PhotosPickerItem?
    @State private var loadingPhoto = false

    init(original: IntervalSequence, isNew: Bool, onSave: @escaping (IntervalSequence) -> Void, onDelete: @escaping () -> Void) {
        var seq = original
        seq.stages = seq.stages.map { $0.withEditableSteps() }
        if seq.stages.isEmpty { seq.stages = [IntervalStage().withEditableSteps()] }
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
        _draft = State(initialValue: seq)
        _initial = State(initialValue: seq)
    }

    private var canSave: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !draft.timeline().isEmpty && !loadingPhoto
    }

    private var hasChanges: Bool { draft != initial }

    private var sectionBackground: Color {
        isPixel ? px.panel : Color(uiColor: .secondarySystemGroupedBackground)
    }

    private func formRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var formDivider: some View {
        Color(uiColor: .separator)
            .opacity(0.45)
            .frame(height: 0.5)
            .padding(.leading, 16)
    }

    @ViewBuilder
    private func formSection<Content: View>(
        _ title: LocalizedStringKey? = nil,
        footer: LocalizedStringKey? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .padding(.horizontal, 16)
            }
            VStack(spacing: 0) {
                content()
            }
            .background(sectionBackground)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            if let footer {
                Text(footer)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }
        }
    }

    var body: some View {
        let stages = intervalReorder.landing.flatMap { reorderedStages(for: $0) } ?? draft.stages
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    formSection {
                        formRow {
                            TextField("Activity title", text: $draft.title)
                        }
                        formDivider
                        formRow {
                            TextField("Description", text: $draft.description, axis: .vertical)
                                .lineLimit(1...4)
                        }
                    }
                    coverSection
                    ForEach(Array(stages.enumerated()), id: \.element.id) { index, stage in
                        stageSection(index: index, stage: stage)
                    }
                    formSection {
                        formRow {
                            Button {
                                draft.stages.append(IntervalStage.followUp())
                            } label: {
                                Label("Add Stage", systemImage: "plus.circle.fill")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    previewSection
                    formSection("Options", footer: "Off: wait for a tap between phases.") {
                        formRow {
                            Toggle("Auto-Advance", isOn: $draft.autoAdvance)
                        }
                    }
                    iconSection
                    colorSection
                    if !isNew {
                        formSection {
                            formRow {
                                Button("Delete Activity", role: .destructive) { confirmDelete = true }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(isPixel ? Color.clear : Color(uiColor: .systemGroupedBackground))
            .timerPixelSurface()
            .disablesContentPopGesture()
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: intervalReorder.landing)
            .animation(.default, value: draft.stages)
            .navigationTitle(isNew ? LocalizedStringKey("New Interval Timer") : LocalizedStringKey("Interval Timer"))
            .menusPixelPage()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if hasChanges { confirmDiscard = true } else { dismiss() }
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(Text("Close"))
                    .discardChangesPopover(isPresented: $confirmDiscard) { dismiss() }
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var seq = draft
                        seq.title = seq.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        seq.description = seq.description.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(seq)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
                }
                .pixelHidesGlass()
            }
            .confirmationDialog("Delete Activity?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    onDelete()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { await loadPhoto(item) }
        }
    }

    private var coverSection: some View {
        formSection("Cover Photo") {
            formRow {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    HStack(spacing: 12) {
                        if let image = CountdownCoverStore.image(for: draft.imagePath, maxPixel: 200) {
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        Text(draft.imagePath == nil ? String(localized: "Add Photo") : String(localized: "Change Photo"))
                        Spacer()
                        if loadingPhoto { ProgressView() }
                    }
                    .contentShape(Rectangle())
                }
            }
            if draft.imagePath != nil {
                formDivider
                formRow {
                    Button("Remove Photo", role: .destructive) { withAnimation { draft.imagePath = nil } }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem) async {
        loadingPhoto = true
        defer { loadingPhoto = false; photoItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let path = CountdownCoverStore.save(imageData: data) else { return }
        withAnimation { draft.imagePath = path }
    }

    // MARK: - Stage

    @ViewBuilder
    private func stageSection(index: Int, stage: IntervalStage) -> some View {
        let loops = stage.loops ?? []
        let dragID = "stage:" + stage.id
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(stage.name.isEmpty ? String(localized: "Stage \(index + 1)") : stage.name)
                Spacer()
                Text(TimerFormat.clock(stage.totalSeconds))
                    .monospacedDigit()
                if stagesCanReorder {
                    Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
            .listRowDrag(intervalReorder, id: dragID, actions: stagesCanReorder
                         ? intervalDragActions(for: dragID, targetPrefix: "stage:") : nil)
            .opacity(intervalReorder.source == dragID ? 0 : 1)

            VStack(spacing: 0) {
                formRow {
                    TextField("Stage name (optional)", text: stageNameBinding(stage.id))
                }
                formDivider
                stepRows(stageId: stage.id, group: .before, items: stage.beforeLoop ?? [], nested: false)
                addStepMenu(stageId: stage.id, group: .before, nested: false)
                formDivider
                ForEach(Array(loops.enumerated()), id: \.element.id) { li, lp in
                    loopHeader(stageId: stage.id, loopIndex: li, lp: lp, loopCount: loops.count)
                    formDivider
                    stepRows(stageId: stage.id, group: .loop(lp.id), items: lp.items, nested: true)
                    addStepMenu(stageId: stage.id, group: .loop(lp.id), nested: true)
                    formDivider
                }
                stepRows(stageId: stage.id, group: .after, items: stage.afterLoop ?? [], nested: false)
                addStepMenu(stageId: stage.id, group: .after, nested: false)
                formDivider
                formRow {
                    stageActions(index: index, stage: stage)
                }
            }
            .background(sectionBackground)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var stagesCanReorder: Bool { draft.stages.count > 1 }

    private func stageActions(index: Int, stage: IntervalStage) -> some View {
        let count = draft.stages.count
        return HStack(spacing: 16) {
            Button("Duplicate") { duplicateStage(at: index) }
            Button("Add Loop") {
                updateStage(stage.id) { s in
                    s.loops = (s.loops ?? []) + [IntervalLoop(items: [
                        IntervalStep(kind: .focus, seconds: 1500),
                        IntervalStep(kind: .rest, seconds: 300),
                    ])]
                }
            }
            Menu("Move") {
                Button {
                    moveStage(from: index, to: index - 1)
                } label: { Label("Move Up", systemImage: "arrow.up") }
                .disabled(index == 0)
                Button {
                    moveStage(from: index, to: index + 1)
                } label: { Label("Move Down", systemImage: "arrow.down") }
                .disabled(index >= count - 1)
            }
            Spacer()
            Button("Delete", role: .destructive) {
                draft.stages.removeAll { $0.id == stage.id }
            }
            .disabled(count <= 1)
        }
        .buttonStyle(.borderless)
        .font(.subheadline)
    }

    private func loopHeader(stageId: String, loopIndex: Int, lp: IntervalLoop, loopCount: Int) -> some View {
        let dragID = loopDragKey(stageId, lp.id)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IntervalBadge(color: intervalLoopPurple, icon: "repeat", size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(loopCount > 1 ? String(localized: "Loop \(loopIndex + 1)") : String(localized: "Loop"))
                    Text("Repeat the items below")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("×\(lp.rounds)")
                    .monospacedDigit()
                    .foregroundStyle(.tint)
                Stepper("Rounds", value: loopRoundsBinding(stageId, lp.id), in: 1...IntervalLimits.maxLoopRounds)
                    .labelsHidden()
                if loopCount > 1 {
                    Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
            .listRowDrag(intervalReorder, id: dragID, actions: loopCount > 1
                         ? intervalDragActions(for: dragID, targetPrefix: "loop:" + stageId + ":") : nil)
            .opacity(intervalReorder.source == dragID ? 0 : 1)
            Toggle("Skip Last Rest", isOn: loopSkipBinding(stageId, lp.id))
                .font(.subheadline)
            if loopCount > 1 {
                Button("Delete Loop", role: .destructive) {
                    updateStage(stageId) { s in
                        s.loops = (s.loops ?? []).filter { $0.id != lp.id }
                        s.afterLoop = lp.items + (s.afterLoop ?? [])
                    }
                }
                .buttonStyle(.borderless)
                .font(.subheadline)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Steps

    private func stepRows(stageId: String, group: IntervalStepGroup, items: [IntervalStep], nested: Bool) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, step in
            stepRow(stageId: stageId, group: group, step: step, nested: nested,
                    index: index, count: items.count)
            formDivider
        }
    }

    private func stepRow(stageId: String, group: IntervalStepGroup, step: IntervalStep, nested: Bool, index: Int, count: Int) -> some View {
        let dragID = "step:" + step.id
        let expanded = expandedStep == step.id && intervalReorder.source != dragID
        let isLoop: Bool = { if case .loop = group { return true } else { return false } }()
        return ScrollSwipeRow(
            rowId: step.id,
            activeId: $activeSwipeId,
            dragDisabled: intervalReorder.source != nil,
            leading: ScrollSwipeAction(
                title: isLoop ? "Outdent" : "Indent",
                systemImage: isLoop ? "decrease.indent" : "increase.indent",
                tint: intervalLoopPurple
            ) {
                moveGroup(stageId, group, step)
            },
            trailing: [
                ScrollSwipeAction(
                    title: "Delete",
                    systemImage: "trash",
                    tint: .red,
                    isDestructive: true
                ) {
                    updateSteps(stageId, group) { s in s.removeAll { $0.id == step.id } }
                },
            ]
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    if activeSwipeId != nil {
                        activeSwipeId = nil
                    } else {
                        withAnimation(.easeInOut(duration: 0.2)) { expandedStep = expanded ? nil : step.id }
                    }
                } label: {
                    HStack(spacing: 10) {
                        if nested { Color.clear.frame(width: 20, height: 1) }
                        IntervalBadge(color: step.kind.color, icon: step.kind.icon, size: 30)
                        Text(step.kind.title)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(step.seconds == 0 ? String(localized: "Off") : TimerFormat.clock(step.seconds))
                            .monospacedDigit()
                            .foregroundStyle(step.seconds == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if expanded {
                    Picker("Kind", selection: stepKindBinding(stageId, group, step.id)) {
                        ForEach(IntervalKind.allCases) { k in
                            Text(k.title).tag(k)
                        }
                    }
                    .pickerStyle(.segmented)
                    TimerDurationWheels(seconds: stepSecondsBinding(stageId, group, step.id), allowOff: true)
                    HStack(spacing: 16) {
                        Button("Move Up") {
                            updateSteps(stageId, group) { s in if index > 0 && index < s.count { s.swapAt(index, index - 1) } }
                        }
                        .disabled(index == 0)
                        Button("Move Down") {
                            updateSteps(stageId, group) { s in if index < s.count - 1 { s.swapAt(index, index + 1) } }
                        }
                        .disabled(index >= count - 1)
                        Spacer()
                        Menu("Move To") {
                            ForEach(Array(draft.stages.enumerated()), id: \.element.id) { stageIndex, destinationStage in
                                Menu(destinationStage.name.isEmpty ? String(localized: "Stage \(stageIndex + 1)") : destinationStage.name) {
                                    destinationButton(stageId: destinationStage.id, group: .before, label: String(localized: "Before Loops"), sourceStageId: stageId, sourceGroup: group, step: step)
                                    ForEach(Array((destinationStage.loops ?? []).enumerated()), id: \.element.id) { loopIndex, loop in
                                        destinationButton(stageId: destinationStage.id, group: .loop(loop.id), label: String(localized: "Loop \(loopIndex + 1)"), sourceStageId: stageId, sourceGroup: group, step: step)
                                    }
                                    destinationButton(stageId: destinationStage.id, group: .after, label: String(localized: "After Loops"), sourceStageId: stageId, sourceGroup: group, step: step)
                                }
                            }
                        }
                        .disabled(draft.stages.count == 1 && availableGroups(in: stageId).count == 1)
                        Button(isLoop ? LocalizedStringKey("Outdent") : LocalizedStringKey("Indent")) {
                            moveGroup(stageId, group, step)
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.subheadline)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(sectionBackground)
            .contentShape(Rectangle())
        }
        .listRowDrag(intervalReorder, id: dragID,
                     actions: intervalDragActions(for: dragID, targetPrefix: "step:", secondPrefix: "group:"))
        .opacity(intervalReorder.source == dragID ? 0 : 1)
    }

    private func destinationButton(stageId: String, group: IntervalStepGroup, label: String,
                                   sourceStageId: String, sourceGroup: IntervalStepGroup, step: IntervalStep) -> some View {
        Button {
            guard !(stageId == sourceStageId && group == sourceGroup) else { return }
            updateSteps(sourceStageId, sourceGroup) { $0.removeAll { $0.id == step.id } }
            updateSteps(stageId, group) { $0.append(step) }
        } label: {
            if stageId == sourceStageId && group == sourceGroup { Label(label, systemImage: "checkmark") } else { Text(label) }
        }
    }

    private func availableGroups(in stageId: String) -> [IntervalStepGroup] {
        guard let stage = draft.stages.first(where: { $0.id == stageId }) else { return [] }
        return [.before] + (stage.loops ?? []).map { .loop($0.id) } + [.after]
    }

    private func addStepMenu(stageId: String, group: IntervalStepGroup, nested: Bool) -> some View {
        formRow {
            Menu {
                ForEach(IntervalKind.allCases) { kind in
                    Button {
                        let step = IntervalStep(kind: kind, seconds: 300)
                        updateSteps(stageId, group) { s in s.append(step) }
                        expandedStep = step.id
                    } label: {
                        Label(kind.title, systemImage: kind.icon)
                    }
                }
            } label: {
                Label("Add Item", systemImage: "plus")
                    .font(.subheadline)
                    .padding(.leading, nested ? 30 : 0)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .listRowDrag(intervalReorder, id: groupDragKey(stageId, group))
    }

    // MARK: - Preview / icon / colour

    private var previewSection: some View {
        let timeline = draft.timeline()
        return formSection("Preview") {
            formRow {
                VStack(alignment: .leading, spacing: 14) {
                    if timeline.isEmpty {
                        Text("Set a duration to see the preview")
                            .foregroundStyle(.secondary)
                    } else {
                        IntervalTimelineBar(segments: timeline, height: 14)
                    }
                    HStack {
                        stat("Total", TimerFormat.clock(timeline.totalSeconds))
                        Spacer()
                        stat("Stages", String(draft.stages.count))
                        Spacer()
                        stat("Rounds", String(draft.loopRounds))
                    }
                    HStack(spacing: 14) {
                        ForEach(IntervalKind.allCases) { kind in
                            HStack(spacing: 5) {
                                Circle().fill(kind.color).frame(width: 8, height: 8)
                                Text(kind.title).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    private func stat(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var iconSection: some View {
        let icons = ["timer"] + ListPalette.icons
        return formSection("Icon") {
            formRow {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 12) {
                    ForEach(icons, id: \.self) { icon in
                        let selected = draft.icon == icon
                        Button { draft.icon = icon } label: {
                            Image(systemName: icon)
                                .font(.system(size: 17, weight: .semibold))
                                .frame(width: 40, height: 40)
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .background(Circle().fill(selected ? draft.badgeColor : Color(uiColor: .tertiarySystemFill)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var colorSection: some View {
        formSection("Color") {
            formRow {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 12) {
                    ForEach(ListPalette.colors, id: \.self) { argb in
                        let selected = draft.color == argb
                        Button {
                            draft.color = selected ? nil : argb
                        } label: {
                            Circle()
                                .fill(Color(argb: argb))
                                .frame(width: 36, height: 36)
                                .overlay(Circle().stroke(Color.secondary.opacity(0.45), lineWidth: 3).padding(-5).opacity(selected ? 1 : 0))
                                .frame(width: 46, height: 46)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    // MARK: - Mutation helpers

    private func stageNameBinding(_ id: String) -> Binding<String> {
        Binding(
            get: { draft.stages.first(where: { $0.id == id })?.name ?? "" },
            set: { v in updateStage(id) { $0.name = v } }
        )
    }

    private func loopRoundsBinding(_ stageId: String, _ loopId: String) -> Binding<Int> {
        Binding(
            get: { findLoop(stageId, loopId)?.rounds ?? 1 },
            set: { v in updateLoop(stageId, loopId) { $0.rounds = min(max(v, 1), IntervalLimits.maxLoopRounds) } }
        )
    }

    private func loopSkipBinding(_ stageId: String, _ loopId: String) -> Binding<Bool> {
        Binding(
            get: { findLoop(stageId, loopId)?.skipLastRest ?? true },
            set: { v in updateLoop(stageId, loopId) { $0.skipLastRest = v } }
        )
    }

    private func stepSecondsBinding(_ stageId: String, _ group: IntervalStepGroup, _ stepId: String) -> Binding<Int> {
        Binding(
            get: { findStep(stageId, group, stepId)?.seconds ?? 0 },
            set: { v in
                updateSteps(stageId, group) { s in
                    if let i = s.firstIndex(where: { $0.id == stepId }) {
                        s[i].seconds = min(max(v, 0), IntervalLimits.maxPhaseSeconds)
                    }
                }
            }
        )
    }

    private func stepKindBinding(_ stageId: String, _ group: IntervalStepGroup, _ stepId: String) -> Binding<IntervalKind> {
        Binding(
            get: { findStep(stageId, group, stepId)?.kind ?? .focus },
            set: { v in
                updateSteps(stageId, group) { s in
                    if let i = s.firstIndex(where: { $0.id == stepId }) { s[i].kind = v }
                }
            }
        )
    }

    private func findLoop(_ stageId: String, _ loopId: String) -> IntervalLoop? {
        draft.stages.first(where: { $0.id == stageId })?.loops?.first(where: { $0.id == loopId })
    }

    private func groupItems(_ stage: IntervalStage, _ group: IntervalStepGroup) -> [IntervalStep] {
        switch group {
        case .before: return stage.beforeLoop ?? []
        case .after: return stage.afterLoop ?? []
        case .loop(let id): return stage.loops?.first(where: { $0.id == id })?.items ?? []
        }
    }

    private func findStep(_ stageId: String, _ group: IntervalStepGroup, _ stepId: String) -> IntervalStep? {
        guard let stage = draft.stages.first(where: { $0.id == stageId }) else { return nil }
        return groupItems(stage, group).first(where: { $0.id == stepId })
    }

    private func updateStage(_ id: String, _ change: (inout IntervalStage) -> Void) {
        guard let i = draft.stages.firstIndex(where: { $0.id == id }) else { return }
        var stage = draft.stages[i]
        change(&stage)
        draft.stages[i] = stage
    }

    private func updateLoop(_ stageId: String, _ loopId: String, _ change: (inout IntervalLoop) -> Void) {
        guard let i = draft.stages.firstIndex(where: { $0.id == stageId }),
              var loops = draft.stages[i].loops,
              let li = loops.firstIndex(where: { $0.id == loopId }) else { return }
        change(&loops[li])
        draft.stages[i].loops = loops
    }

    private func intervalDragActions(for id: String, targetPrefix: String, secondPrefix: String? = nil) -> ListRowDragActions {
        ListRowDragActions(accepts: {
            $0 != id && ($0.hasPrefix(targetPrefix) || secondPrefix.map($0.hasPrefix) == true)
        }, commit: { drop in
            if let reordered = reorderedStages(for: drop) { draft.stages = reordered }
        })
    }

    private func loopDragKey(_ stageId: String, _ loopId: String) -> String {
        "loop:" + stageId + ":" + loopId
    }

    private func groupDragKey(_ stageId: String, _ group: IntervalStepGroup) -> String {
        let suffix: String
        switch group {
        case .before: suffix = "before"
        case .after: suffix = "after"
        case .loop(let id): suffix = "loop:" + id
        }
        return "group:" + stageId + ":" + suffix
    }

    private func reorderedStages(for drop: ListRowDrop) -> [IntervalStage]? {
        let stages = draft.stages
        if drop.source.hasPrefix("stage:") {
            return drop.reordering(stages) { "stage:" + $0.id }
        }

        var result = stages
        if drop.source.hasPrefix("loop:") {
            guard let index = stages.firstIndex(where: { drop.source.hasPrefix("loop:" + $0.id + ":") }),
                  let loops = stages[index].loops,
                  let reordered = drop.reordering(loops, by: { loopDragKey(stages[index].id, $0.id) }) else { return nil }
            result[index].loops = reordered
            return result
        }

        let groups = stages.enumerated().flatMap { index, stage in
            ([.before] + (stage.loops ?? []).map { IntervalStepGroup.loop($0.id) } + [.after])
                .map { IntervalStepLocation(stageIndex: index, group: $0) }
        }
        guard let source = groups.first(where: {
            groupItems(stages[$0.stageIndex], $0.group).contains { "step:" + $0.id == drop.source }
        }),
        let target = groups.first(where: {
            groupDragKey(stages[$0.stageIndex].id, $0.group) == drop.target ||
                groupItems(stages[$0.stageIndex], $0.group).contains { "step:" + $0.id == drop.target }
        }),
        let step = groupItems(stages[source.stageIndex], source.group).first(where: { "step:" + $0.id == drop.source }) else {
            return nil
        }

        changeSteps(in: &result[source.stageIndex], group: source.group) { $0.removeAll { $0.id == step.id } }
        changeSteps(in: &result[target.stageIndex], group: target.group) { steps in
            let next = steps.firstIndex { "step:" + $0.id == drop.target }
            let index = next.map { $0 + (drop.position == .after ? 1 : 0) } ?? steps.count
            steps.insert(step, at: index)
        }
        return result
    }

    private func updateSteps(_ stageId: String, _ group: IntervalStepGroup, _ change: (inout [IntervalStep]) -> Void) {
        updateStage(stageId) { changeSteps(in: &$0, group: group, change) }
    }

    private func changeSteps(in stage: inout IntervalStage, group: IntervalStepGroup, _ change: (inout [IntervalStep]) -> Void) {
        switch group {
        case .before:
            var items = stage.beforeLoop ?? []
            change(&items)
            stage.beforeLoop = items
        case .after:
            var items = stage.afterLoop ?? []
            change(&items)
            stage.afterLoop = items
        case .loop(let id):
            guard var loops = stage.loops, let li = loops.firstIndex(where: { $0.id == id }) else { return }
            change(&loops[li].items)
            stage.loops = loops
        }
    }

    /// Android onMoveGroup: before → first loop, a loop → after, after → last loop.
    private func moveGroup(_ stageId: String, _ group: IntervalStepGroup, _ step: IntervalStep) {
        guard let i = draft.stages.firstIndex(where: { $0.id == stageId }) else { return }
        var s = draft.stages[i]
        var loops = s.loops ?? []
        if loops.isEmpty { loops = [IntervalLoop(items: [])] }
        switch group {
        case .before:
            s.beforeLoop = (s.beforeLoop ?? []).filter { $0.id != step.id }
            loops[0].items.append(step)
        case .after:
            s.afterLoop = (s.afterLoop ?? []).filter { $0.id != step.id }
            loops[loops.count - 1].items.append(step)
        case .loop(let id):
            if let li = loops.firstIndex(where: { $0.id == id }) {
                loops[li].items.removeAll { $0.id == step.id }
            }
            s.afterLoop = (s.afterLoop ?? []) + [step]
        }
        s.loops = loops
        draft.stages[i] = s
    }

    private func duplicateStage(at index: Int) {
        guard draft.stages.indices.contains(index) else { return }
        let source = draft.stages[index].withEditableSteps()
        func copied(_ items: [IntervalStep]?) -> [IntervalStep]? {
            items?.map { IntervalStep(kind: $0.kind, seconds: $0.seconds) }
        }
        var copy = source
        copy.id = UUID().uuidString
        copy.beforeLoop = copied(source.beforeLoop)
        copy.loopItems = copied(source.loopItems)
        copy.afterLoop = copied(source.afterLoop)
        copy.loops = source.loops?.map { lp in
            IntervalLoop(rounds: lp.rounds, skipLastRest: lp.skipLastRest, items: copied(lp.items) ?? [])
        }
        draft.stages.insert(copy, at: index + 1)
    }

    private func moveStage(from: Int, to: Int) {
        guard draft.stages.indices.contains(from), draft.stages.indices.contains(to), from != to else { return }
        let stage = draft.stages.remove(at: from)
        draft.stages.insert(stage, at: to)
    }
}

#Preview("Interval editor") {
    IntervalEditorView(original: .makeDefault(), isNew: true, onSave: { _ in }, onDelete: {})
}
