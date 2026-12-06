import SwiftUI
import UIKit

private struct RecentlyDeletedRowFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

struct RecentlyDeletedView: View {
    private enum ExtraDeletedItem: Identifiable {
        case event(DeletedCalendarEvent)
        case countdown(DeletedCountdown)

        var id: String {
            switch self {
            case .event(let e): return "event:\(e.event.id)"
            case .countdown(let c): return "countdown:\(c.id)"
            }
        }
        var title: String {
            switch self {
            case .event(let e): return e.event.title.isEmpty ? String(localized: "New Event") : e.event.title
            case .countdown(let c): return c.item.title
            }
        }
        var notes: String {
            switch self {
            case .event(let e): return e.event.notes
            case .countdown(let c): return c.item.descriptionText
            }
        }
        var deletedAt: Date {
            switch self {
            case .event(let e): return e.deletedAt
            case .countdown(let c): return c.deletedAt
            }
        }
    }

    private static let coordSpace = "recentlyDeletedRows"
    private let accentColor = Color(argb: 0xFF647582)

    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    @StateObject private var reorder = ListRowReorder(liveIndentOverlay: true)
    @State private var query = ""
    @State private var searchPresented = false
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var pendingRecover: DeletedReminder?
    @State private var pendingRecoverExtra: ExtraDeletedItem?
    @State private var pendingDeleteExtra: ExtraDeletedItem?
    @State private var pendingDeleteIds: Set<String> = []
    @State private var confirmSelectionDelete = false
    @State private var confirmSingleDelete = false
    @State private var confirmDeleteAll = false
    @State private var showMoveSheet = false
    @State private var moveIds: Set<String> = []
    @State private var moveTargetListId = ""

    @State private var handleDragId: String?
    @State private var handleDragOffsetY: CGFloat = 0
    @State private var handleDragAccumulatedY: CGFloat = 0
    @State private var handleDragStartMidY: CGFloat = 0
    @State private var rowFrames: [String: CGRect] = [:]

    private var items: [DeletedReminder] {
        let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        return store.recentlyDeleted.filter { $0.deletedAt > cutoff }
    }

    private var extraItems: [ExtraDeletedItem] {
        calendarStore.visibleDeletedEvents.map(ExtraDeletedItem.event)
            + countdownStore.visibleDeletedCountdowns.map(ExtraDeletedItem.countdown)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canReorder: Bool { trimmedQuery.isEmpty }

    private var visibleItems: [DeletedReminder] {
        guard !trimmedQuery.isEmpty else { return items }
        return items.filter {
            $0.reminder.title.localizedCaseInsensitiveContains(trimmedQuery)
                || $0.reminder.notes.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var displayItems: [DeletedReminder] {
        guard canReorder else { return visibleItems }
        return reorder.landing.flatMap { $0.reordering(visibleItems, by: \.id) } ?? visibleItems
    }

    private var visibleExtras: [ExtraDeletedItem] {
        guard !trimmedQuery.isEmpty else { return extraItems }
        return extraItems.filter {
            $0.title.localizedCaseInsensitiveContains(trimmedQuery)
                || $0.notes.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var allEmpty: Bool { items.isEmpty && extraItems.isEmpty }

    private var allSelectableIds: Set<String> {
        Set(items.map(\.id) + extraItems.map(\.id))
    }

    private var allSelected: Bool {
        !allSelectableIds.isEmpty && allSelectableIds.isSubset(of: selected)
    }

    private var headerTitle: String {
        if selecting {
            if selected.isEmpty {
                return String(localized: "Select Reminders")
            }
            return String(localized: "\(selected.count) Selected")
        }
        return String(localized: "Recently Deleted")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ListPixelTitle(text: headerTitle, color: accentColor, size: 34)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 6)

                Text("Reminders are available here for 30 days. After that time, reminders will be permanently deleted.")
                    .font(.subheadline)
                    .foregroundStyle(isPixel ? px.inkDim : .secondary)
                    .padding(.horizontal, 20)
                    .padding(.top, 2)
                    .padding(.bottom, 14)

                if visibleItems.isEmpty && visibleExtras.isEmpty {
                    emptyStateView
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 260)
                } else {
                    VStack(spacing: 0) {
                        if !visibleExtras.isEmpty {
                            extrasListSection
                        }
                        if !displayItems.isEmpty {
                            remindersListSection
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, selecting || searchPresented ? 96 : 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .todoListScrollChrome(Text(headerTitle))
        .scrollContentBackground(.hidden)
        .background(ListPixelPageBackground())
        .navigationTitle(headerTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .bottomSearchBar(isPresented: $searchPresented, text: $query)
        .overlay(alignment: .bottom) {
            if selecting {
                selectionBottomBar
            }
        }
        .animation(.easeInOut(duration: 0.22), value: selecting)
        .onPreferenceChange(RecentlyDeletedRowFrameKey.self) { rowFrames = $0 }
        .onChange(of: allSelectableIds) { _, valid in
            selected.formIntersection(valid)
        }
        .alert("Recently Deleted Reminder", isPresented: Binding(
            get: { pendingRecover != nil },
            set: { if !$0 { pendingRecover = nil } }
        )) {
            Button("Cancel", role: .cancel) { pendingRecover = nil }
            Button("Recover") {
                if let item = pendingRecover {
                    recover([item.id], to: nil)
                }
                pendingRecover = nil
            }
        } message: {
            Text("To edit a recently deleted reminder, you'll need to recover it. Recovering this reminder will move it to the default list.")
        }
        .alert(
            pendingRecoverExtra.map {
                if case .event = $0 { return String(localized: "Recover Event?") }
                return String(localized: "Recover Countdown?")
            } ?? String(localized: "Recover Item?"),
            isPresented: Binding(
                get: { pendingRecoverExtra != nil },
                set: { if !$0 { pendingRecoverExtra = nil } }
            )
        ) {
            Button("Cancel", role: .cancel) { pendingRecoverExtra = nil }
            Button("Recover") {
                if let extra = pendingRecoverExtra { recoverExtra(extra) }
                pendingRecoverExtra = nil
            }
        } message: {
            Text(pendingRecoverExtra?.title ?? "")
        }
        .confirmationDialog(
            "Delete permanently?",
            isPresented: Binding(
                get: { confirmSingleDelete || pendingDeleteExtra != nil },
                set: { if !$0 { confirmSingleDelete = false; pendingDeleteExtra = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Permanently", role: .destructive) {
                if let extra = pendingDeleteExtra {
                    permanentlyDeleteExtra(extra)
                    pendingDeleteExtra = nil
                } else {
                    permanentlyDeleteMixed(pendingDeleteIds)
                    pendingDeleteIds = []
                }
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteIds = []
                pendingDeleteExtra = nil
            }
        } message: {
            Text("This cannot be undone.")
        }
        .confirmationDialog(
            "Delete All?",
            isPresented: $confirmDeleteAll,
            titleVisibility: .visible
        ) {
            Button("Delete All", role: .destructive) {
                store.clearRecentlyDeleted()
                calendarStore.clearDeletedEvents()
                countdownStore.clearDeletedCountdowns()
                finishSelection()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("These items and their time records will be permanently deleted.")
        }
        .sheet(isPresented: $showMoveSheet) {
            moveToListSheet.appStores()
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if selecting {
            AppToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    if allSelected {
                        selected.removeAll()
                    } else {
                        selected = allSelectableIds
                    }
                } label: {
                    Image(systemName: "checklist")
                }
                .tint(.primary)
                .disabled(allSelectableIds.isEmpty)
                .accessibilityLabel(allSelected ? "Deselect All" : "Select All")
            }
            .pixelHidesGlass()
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    finishSelection()
                } label: {
                    Image(systemName: "checkmark")
                }
                    .appConfirmationButton()
                .accessibilityLabel("Done")
            }
            .pixelHidesGlass()
        } else if !searchPresented && trimmedQuery.isEmpty {
            AppToolbarItemGroup(placement: .topBarTrailing) {
                AppMenu {
                    Button {
                        selecting = true
                        selected = []
                    } label: {
                        Label("Select Reminders", systemImage: "checkmark.circle")
                    }
                    .disabled(allEmpty)

                    Button {
                        recoverAll()
                    } label: {
                        Label("Recover All", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(allEmpty)

                    Button(role: .destructive) {
                        confirmDeleteAll = true
                    } label: {
                        Label("Delete All", systemImage: "trash")
                    }
                    .disabled(allEmpty)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .tint(.primary)
                .accessibilityLabel("More")

                Button {
                    searchPresented = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .tint(.primary)
                .accessibilityLabel("Search")
            }
            .pixelHidesGlass()
        }
    }

    // MARK: - List Content

    @ViewBuilder
    private var emptyStateView: some View {
        if allEmpty {
            if isPixel {
                VStack(spacing: 14) {
                    PixelSymbol("trash", color: px.inkDim, rows: 20, cell: 2)
                    ListPixelEmptyState(text: String(localized: "No Recently Deleted Reminders"))
                }
            } else {
                ContentUnavailableView("No Recently Deleted Reminders", systemImage: "trash")
            }
        } else {
            ContentUnavailableView.search(text: query)
        }
    }

    private var extrasListSection: some View {
        VStack(spacing: 0) {
            ForEach(Array(visibleExtras.enumerated()), id: \.element.id) { index, extra in
                let isSelected = selecting && selected.contains(extra.id)
                let prevSelected = selecting && index > 0 && selected.contains(visibleExtras[index - 1].id)
                let nextSelected = selecting && index < visibleExtras.count - 1 && selected.contains(visibleExtras[index + 1].id)
                let shape = rowShape(
                    topRounded: isSelected && !prevSelected,
                    bottomRounded: isSelected && !nextSelected
                )
                rowContainer(
                    title: extra.title,
                    notes: selecting ? "" : extra.notes,
                    selected: isSelected,
                    highlighted: !selecting && pendingRecoverExtra?.id == extra.id,
                    showTopSeparator: isSelected && prevSelected,
                    dragRowId: nil,
                    rowBg: isSelected ? selectedCardBg : .clear,
                    shape: shape,
                    onTap: {
                        if selecting {
                            toggleSelection(extra.id)
                        } else {
                            pendingRecoverExtra = extra
                        }
                    }
                )
                .appContextMenu {
                    if !selecting {
                        Button {
                            recoverExtra(extra)
                        } label: {
                            Label("Recover", systemImage: "arrow.uturn.backward")
                        }
                        ContextMenuDeleteButton {
                            pendingDeleteExtra = extra
                        }
                    }
                }
            }
        }
    }

    private var remindersListSection: some View {
        let rows = displayItems
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                let rowId = item.id
                let isSelected = selecting && selected.contains(rowId)
                let prevSelected = selecting && index > 0 && selected.contains(rows[index - 1].id)
                let nextSelected = selecting && index < rows.count - 1 && selected.contains(rows[index + 1].id)
                let isDragged = selecting && handleDragId == rowId
                let shape = rowShape(
                    topRounded: (isSelected && !prevSelected) || isDragged,
                    bottomRounded: (isSelected && !nextSelected) || isDragged
                )
                let rowBg: Color = {
                    if isDragged { return draggedCardBg }
                    if isSelected { return selectedCardBg }
                    return .clear
                }()

                rowContainer(
                    title: item.reminder.title.isEmpty ? String(localized: "Untitled") : item.reminder.title,
                    notes: selecting ? "" : item.reminder.notes,
                    selected: isSelected,
                    highlighted: !selecting && pendingRecover?.id == rowId,
                    showTopSeparator: isSelected && prevSelected && !isDragged,
                    dragRowId: selecting ? rowId : nil,
                    rowBg: rowBg,
                    shape: shape,
                    onTap: {
                        if selecting {
                            toggleSelection(rowId)
                        } else {
                            pendingRecover = item
                        }
                    }
                )
                .offset(y: isDragged ? handleDragOffsetY : 0)
                .scaleEffect(isDragged ? 1.02 : 1)
                .shadow(color: isDragged ? .black.opacity(colorScheme == .dark ? 0.35 : 0.14) : .clear, radius: 10, y: 4)
                .zIndex(isDragged ? 2 : 0)
                .background {
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: RecentlyDeletedRowFrameKey.self,
                            value: [rowId: geo.frame(in: .named(Self.coordSpace))]
                        )
                    }
                }
                .listRowDrag(
                    reorder,
                    id: rowId,
                    actions: dragActions(for: item),
                    enabled: canReorder && handleDragId == nil
                )
                .opacity(reorder.source == rowId ? 0 : 1)
                .appContextMenu {
                    if !selecting {
                        Button {
                            recover([rowId], to: nil)
                        } label: {
                            Label("Recover", systemImage: "arrow.uturn.backward")
                        }
                        Button {
                            moveIds = [rowId]
                            moveTargetListId = defaultRecoveryListId()
                            showMoveSheet = true
                        } label: {
                            Label("Move", systemImage: "list.bullet")
                        }
                        ContextMenuDeleteButton {
                            pendingDeleteIds = [rowId]
                            confirmSingleDelete = true
                        }
                    }
                }
            }
        }
        .coordinateSpace(name: Self.coordSpace)
    }

    @ViewBuilder
    private func rowContainer(
        title: String,
        notes: String,
        selected: Bool,
        highlighted: Bool,
        showTopSeparator: Bool,
        dragRowId: String?,
        rowBg: Color,
        shape: UnevenRoundedRectangle,
        onTap: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 0) {
            if showTopSeparator {
                Rectangle()
                    .fill(Color(uiColor: .separator).opacity(0.45))
                    .frame(height: 1.0 / max(displayScale, 1))
                    .padding(.leading, 40)
            }
            HStack(spacing: 14) {
                Button(action: onTap) {
                    HStack(spacing: 14) {
                        selectionIndicator(selected: selected, highlighted: highlighted)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.system(size: 17))
                                .foregroundStyle(isPixel ? px.ink : .primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            if !notes.isEmpty {
                                Text(notes)
                                    .font(.system(size: 14))
                                    .foregroundStyle(isPixel ? px.inkDim : .secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let dragRowId {
                    let handle = Image(systemName: "line.3.horizontal")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle((isPixel ? px.inkDim : Color.secondary).opacity(canReorder ? 0.65 : 0.25))
                        .frame(width: 34, height: 40)
                        .contentShape(Rectangle())
                    if canReorder && displayItems.count > 1 {
                        handle.highPriorityGesture(handleDragGesture(for: dragRowId))
                    } else {
                        handle
                    }
                }
            }
            .padding(.horizontal, 4)
        }
        .background(rowBg, in: shape)
        .clipShape(shape)
    }

    @ViewBuilder
    private func selectionIndicator(selected: Bool, highlighted: Bool) -> some View {
        if isPixel {
            PixelCheckBox(
                isOn: selected,
                ring: selected ? Color(argb: 0xFF0A84FF) : px.inkDim.opacity(0.65),
                fill: Color(argb: 0xFF0A84FF)
            )
        } else {
            ZStack {
                if selected {
                    Circle()
                        .fill(Color(argb: 0xFF0A84FF))
                        .frame(width: 22, height: 22)
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    Circle()
                        .strokeBorder(Color.secondary.opacity(0.55), lineWidth: 1.5)
                        .frame(width: 22, height: 22)
                    if highlighted {
                        Circle()
                            .fill(Color.secondary.opacity(0.65))
                            .frame(width: 14, height: 14)
                    }
                }
            }
        }
    }

    // MARK: - Bottom Selection Bar & Move Sheet

    private var selectionBottomBar: some View {
        HStack {
            Button {
                moveIds = selected
                moveTargetListId = defaultRecoveryListId()
                showMoveSheet = true
            } label: {
                Text("Move")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(selected.isEmpty ? Color.secondary.opacity(0.45) : Color.primary)
                    .padding(.horizontal, 20)
                    .frame(height: 44)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .reminderGlass(cornerRadius: 22)
            .disabled(selected.isEmpty)

            Spacer()

            Button {
                confirmSelectionDelete = true
            } label: {
                Text("Delete")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(selected.isEmpty ? Color.secondary.opacity(0.45) : Color.primary)
                    .padding(.horizontal, 20)
                    .frame(height: 44)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .reminderGlass(cornerRadius: 22)
            .disabled(selected.isEmpty)
            .popover(isPresented: $confirmSelectionDelete, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                selectionDeletePopover.appStores()
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var selectionDeletePopover: some View {
        let count = selected.count
        let prompt = count == 1
            ? String(localized: "This reminder will be deleted. This action can't be undone.")
            : String(localized: "These \(count) reminders will be deleted. This action can't be undone.")
        return VStack(spacing: 12) {
            Text(prompt)
                .font(.system(size: 14))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)

            Button {
                let ids = selected
                confirmSelectionDelete = false
                permanentlyDeleteMixed(ids)
                finishSelection()
            } label: {
                Text("Delete")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color(argb: 0xFFFF3B30))
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .pixelAwareBackground(
                        Color(argb: colorScheme == .dark ? 0xA6636366 : 0xD9E5E5EA),
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(width: 264)
        .presentationCompactAdaptation(.popover)
    }

    private var moveToListSheet: some View {
        let lists = store.reminderLists
        return NavigationStack {
            AppForm {
                Section {
                    ForEach(lists) { list in
                        Button {
                            moveTargetListId = list.id
                        } label: {
                            HStack(spacing: 12) {
                                ListIconCircle(color: list.color, systemImage: list.icon, size: 30)
                                Text(list.name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if list.id == moveTargetListId {
                                    Image(systemName: "checkmark")
                                        .fontWeight(.semibold)
                                        .foregroundStyle(Color(argb: 0xFF0A84FF))
                                }
                            }
                            .contentShape(Rectangle())
                        }
                    }
                }.pixelFormSection()
            }
            .navigationTitle("Move to List")
            .menusPixelPage(title: "Move to List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        moveIds = []
                        showMoveSheet = false
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Cancel")
                    .tint(.primary)
                    .keyboardShortcut(.cancelAction)
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        let ids = moveIds
                        let target = moveTargetListId
                        if !target.isEmpty && !ids.isEmpty {
                            moveMixed(ids, to: target)
                        }
                        moveIds = []
                        showMoveSheet = false
                    } label: {
                        Image(systemName: "checkmark")
                    }
                        .appConfirmationButton()
                    .disabled(moveTargetListId.isEmpty)
                    .accessibilityLabel("Done")
                }
                .pixelHidesGlass()
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Helpers & Drag Reorder

    private var selectedCardBg: Color {
        if isPixel { return px.panel }
        return Color(argb: colorScheme == .dark ? 0xFF1C1C1E : 0xFFF2F2F7)
    }

    private var draggedCardBg: Color {
        if isPixel { return px.panelShade }
        return Color(argb: colorScheme == .dark ? 0xFF2C2C2E : 0xFFE5E5EA)
    }

    private func rowShape(topRounded: Bool, bottomRounded: Bool) -> UnevenRoundedRectangle {
        let top: CGFloat = topRounded ? 16 : 0
        let bottom: CGFloat = bottomRounded ? 16 : 0
        return UnevenRoundedRectangle(
            topLeadingRadius: top,
            bottomLeadingRadius: bottom,
            bottomTrailingRadius: bottom,
            topTrailingRadius: top,
            style: .continuous
        )
    }

    private func dragActions(for item: DeletedReminder) -> ListRowDragActions {
        ListRowDragActions(
            accepts: { $0 != item.id },
            commit: { drop in
                guard canReorder,
                      let reordered = drop.reordering(items, by: \.id) else { return }
                withAnimation(.snappy) {
                    store.reorderRecentlyDeleted(reordered.map(\.id))
                }
            }
        )
    }

    private func handleDragGesture(for rowId: String) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.coordSpace))
            .onChanged { value in
                if handleDragId == nil {
                    handleDragId = rowId
                    handleDragAccumulatedY = 0
                    handleDragStartMidY = rowFrames[rowId]?.midY ?? 0
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
                guard handleDragId == rowId else { return }
                let currentOffset = value.translation.height - handleDragAccumulatedY
                handleDragOffsetY = currentOffset

                let currentIds = items.map(\.id)
                guard let currentIdx = currentIds.firstIndex(of: rowId),
                      handleDragStartMidY > 0 else { return }
                let centerY = handleDragStartMidY + value.translation.height

                if currentIdx > 0 {
                    let prevId = currentIds[currentIdx - 1]
                    if let prevFrame = rowFrames[prevId], centerY < prevFrame.midY {
                        var swapped = currentIds
                        swapped.swapAt(currentIdx, currentIdx - 1)
                        handleDragAccumulatedY -= prevFrame.height
                        handleDragOffsetY = value.translation.height - handleDragAccumulatedY
                        store.reorderRecentlyDeleted(swapped)
                        UISelectionFeedbackGenerator().selectionChanged()
                        return
                    }
                }
                if currentIdx < currentIds.count - 1 {
                    let nextId = currentIds[currentIdx + 1]
                    if let nextFrame = rowFrames[nextId], centerY > nextFrame.midY {
                        var swapped = currentIds
                        swapped.swapAt(currentIdx, currentIdx + 1)
                        handleDragAccumulatedY += nextFrame.height
                        handleDragOffsetY = value.translation.height - handleDragAccumulatedY
                        store.reorderRecentlyDeleted(swapped)
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                }
            }
            .onEnded { _ in
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    handleDragId = nil
                    handleDragOffsetY = 0
                    handleDragAccumulatedY = 0
                    handleDragStartMidY = 0
                }
            }
    }

    private func toggleSelection(_ id: String) {
        if !selected.insert(id).inserted {
            selected.remove(id)
        }
    }

    private func finishSelection() {
        selecting = false
        selected = []
        handleDragId = nil
        handleDragOffsetY = 0
        handleDragAccumulatedY = 0
        handleDragStartMidY = 0
    }

    private func defaultRecoveryListId() -> String {
        if let standard = store.reminderLists.first(where: { $0.id == "reminders" }) {
            return standard.id
        }
        return store.reminderLists.first?.id ?? ""
    }

    private func recover(_ ids: Set<String>, to listId: String?) {
        _ = store.restoreDeleted(Array(ids), to: listId)
        moveIds = []
        finishSelection()
    }

    private func recoverAll() {
        recover(Set(items.map(\.id)), to: nil)
        calendarStore.recoverAllDeletedEvents()
        countdownStore.recoverAllDeletedCountdowns(in: store)
    }

    private func moveMixed(_ ids: Set<String>, to targetListId: String) {
        for id in ids {
            if id.hasPrefix("event:") {
                let raw = String(id.dropFirst(6))
                calendarStore.recoverDeletedEvent(id: raw)
            } else if id.hasPrefix("countdown:") {
                let raw = String(id.dropFirst(10))
                countdownStore.recoverDeletedCountdown(id: raw, in: store)
            }
        }
        let reminderIds = ids.filter { !$0.hasPrefix("event:") && !$0.hasPrefix("countdown:") }
        if !reminderIds.isEmpty {
            _ = store.restoreDeleted(Array(reminderIds), to: targetListId)
        }
        finishSelection()
    }

    private func permanentlyDeleteMixed(_ ids: Set<String>) {
        for id in ids {
            if id.hasPrefix("event:") {
                let raw = String(id.dropFirst(6))
                calendarStore.permanentlyDeleteEvent(id: raw)
            } else if id.hasPrefix("countdown:") {
                let raw = String(id.dropFirst(10))
                countdownStore.permanentlyDeleteCountdown(id: raw)
            } else {
                store.permanentlyDelete(id)
            }
        }
    }

    private func recoverExtra(_ extra: ExtraDeletedItem) {
        switch extra {
        case .event(let e): calendarStore.recoverDeletedEvent(id: e.event.id)
        case .countdown(let c): countdownStore.recoverDeletedCountdown(id: c.id, in: store)
        }
    }

    private func permanentlyDeleteExtra(_ extra: ExtraDeletedItem) {
        switch extra {
        case .event(let e): calendarStore.permanentlyDeleteEvent(id: e.event.id)
        case .countdown(let c): countdownStore.permanentlyDeleteCountdown(id: c.id)
        }
    }
}

#Preview {
    NavigationStack {
        RecentlyDeletedView()
            .environmentObject(ReminderStore())
            .environmentObject(CalendarStore(preview: false))
            .environmentObject(CountdownStore())
    }
}
