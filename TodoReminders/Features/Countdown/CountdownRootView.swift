import SwiftUI

/// Identifies the add / edit sheet (nil item = New Countdown).
struct CountdownEditorTarget: Identifiable {
    let id = UUID()
    let item: CountdownItem?
}

/// The Countdown tab: Pinned, Upcoming, From Reminders and Days Since sections (Android TodoCountdownScreen).
/// One column uses a scrollable grouped layout with live drag-and-drop; wide windows deal rows into up to three card columns.
struct CountdownRootView: View {
    @EnvironmentObject private var store: CountdownStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore

    @State private var path: [CountdownRoute] = []
    @SceneStorage("countdown.pathData") private var pathData = Data()
    @State private var editorTarget: CountdownEditorTarget?
    @State private var showingBirthdayImport = false
    @State private var pendingDelete: CountdownItem?
    @State private var editMode: EditMode = .inactive
    @State private var activeSwipeId: String?
    @StateObject private var countdownReorder = ListRowReorder(liveIndentOverlay: true)
    @StateObject private var gridReorder = ListRowReorder(isGrid: true, liveIndentOverlay: true)
    @State private var now = Date()
    @State private var width: CGFloat = 0
    @State private var searchText = ""
    @State private var searchPresented = false
    /// Row whose height handle is being dragged (edit mode), and its height when the press began.
    @State private var resizingId: String?
    @State private var resizeStartHeight: CGFloat?
    /// Height of the row being resized, following the finger; saved when the finger lifts.
    @State private var liveHeight: CGFloat?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isPixel) private var isPixel
    @Namespace private var zoom

    /// Columns follow the width the page actually gets (Android CountdownMinColumnWidth = 340).
    private var columns: Int { max(1, min(3, Int((width - 32) / 340))) }

    private var pathBinding: Binding<[CountdownRoute]> {
        Binding(get: {
            if path.isEmpty, let restored = try? JSONDecoder().decode([CountdownRoute].self, from: pathData) {
                return restored
            }
            return path
        }, set: {
            path = $0
            pathData = (try? JSONEncoder().encode($0)) ?? Data()
        })
    }

    private func navigate(_ route: CountdownRoute) {
        pathBinding.wrappedValue.append(route)
    }

    var body: some View {
        NavigationStack(path: pathBinding) {
            page
                .background {
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { width = geo.size.width }
                            .onChange(of: geo.size.width) { _, newWidth in width = newWidth }
                    }
                }
                .navigationTitle("Countdown")
                .appUtilityNavigation()
                // Android: search opens a bar at the bottom of the screen, not under the title.
                .bottomSearchBar(isPresented: $searchPresented, text: $searchText)
                .toolbar { toolbarContent }
                .navigationDestination(for: CountdownRoute.self) { route in
                    CountdownItemDetailView(route: route)
                        .zoomDestination(id: route, in: zoom)
                }
                .sidebarToggleButton()
                // Android: the countdown "+" is monochrome, black in light mode and white in dark.
                .chromeAddAction(.countdown, id: "countdown", rootOnly: true,
                                 tint: colorScheme == .dark ? .white : Color(argb: 0xFF1C1C1E),
                                 iconTint: colorScheme == .dark ? .black : .white,
                                 label: "New Countdown") {
                    editorTarget = CountdownEditorTarget(item: nil)
                }
        }
        .chromeDepth(.countdown, pathBinding.wrappedValue.count)
        .chromeSuppressed(.countdown, "countdown-search", searchPresented || editMode.isEditing)
        .onChromePopToRoot(.countdown) { pathBinding.wrappedValue = [] }
        .sheet(item: $editorTarget) { target in
            CountdownItemEditor(original: target.item)
        }
        .sheet(isPresented: $showingBirthdayImport) {
            CalendarBirthdayImportView()
        }
        .alert(
            "Delete Countdown?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            presenting: pendingDelete
        ) { victim in
            Button("Delete", role: .destructive) { delete(victim) }
            Button("Cancel", role: .cancel) {}
        } message: { victim in
            Text("“\(victim.title)” will be deleted. Linked reminders are kept.")
        }
        .task {
            // Re-evaluate every 30 s so rows tick over and ended items move to Days Since.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
        .onChange(of: columns) { _, newColumns in
            if newColumns > 1 { editMode = .inactive }
        }
    }

    // MARK: - Sections

    private struct Sections {
        var pinned: [CountdownItem]
        var pinnedImported: [CountdownImportedItem]
        var upcoming: [CountdownItem]
        var imported: [CountdownImportedItem]
        var ended: [CountdownItem]

        var isEmpty: Bool { pinned.isEmpty && pinnedImported.isEmpty && upcoming.isEmpty && imported.isEmpty && ended.isEmpty }
    }

    private func sections(now: Date) -> Sections {
        let imported = store.importedItems(
            from: reminderStore.lists,
            events: calendarStore.events,
            calendars: calendarStore.calendars,
            now: now
        )
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ item: CountdownItem) -> Bool {
            query.isEmpty || item.title.localizedCaseInsensitiveContains(query)
                || item.descriptionText.localizedCaseInsensitiveContains(query)
        }
        return Sections(
            pinned: store.pinnedItems().filter(matches),
            pinnedImported: imported.filter { $0.item.pinned && matches($0.item) },
            upcoming: store.upcomingItems(now: now).filter(matches),
            imported: imported.filter { !$0.item.pinned && matches($0.item) },
            ended: store.endedItems(now: now).filter(matches)
        )
    }

    @ViewBuilder
    private var page: some View {
        let s = countdownPreview(sections(now: now))
        Group {
            if isPixel {
                pixelPage(s)
            } else if columns > 1 {
                grid(s)
            } else {
                list(s)
            }
        }
        .overlay {
            if s.isEmpty {
                if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else if !store.showHidden && store.hasHiddenItems {
                    ContentUnavailableView {
                        Label("No Visible Countdowns", systemImage: "eye.slash")
                    } description: {
                        Text("Choose Show Hidden Items from the menu to see hidden countdowns.")
                    }
                } else {
                    ContentUnavailableView {
                        Label("No Countdowns Yet", systemImage: "hourglass")
                    } description: {
                        Text("Tap + to count down to a date, or count the days since one.")
                    } actions: {
                        Button("New Countdown") { editorTarget = CountdownEditorTarget(item: nil) }
                    }
                }
            }
        }
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.title2.bold())
            .foregroundStyle(Color.primary)
            .textCase(nil)
    }

    // MARK: List (one column)

    private var gestureReorderEnabled: Bool {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// `adoptsDetach`: the dropped row takes the target's shape — beside a lone card it becomes a card,
    /// inside a list it joins that list (one-column edit mode).
    private func countdownDragActions(accepting ids: Set<String>, adoptsDetach: Bool = false) -> ListRowDragActions {
        ListRowDragActions(
            accepts: { ids.contains($0) },
            commit: { drop in
                store.moveActiveCountdown(
                    drop.source, beside: drop.target, after: drop.position == .after,
                    detached: adoptsDetach ? store.isDetached(drop.target) : nil
                )
            }
        )
    }

    private func countdownPreview(_ sections: Sections) -> Sections {
        guard let drop = countdownReorder.landing ?? gridReorder.landing,
              var moving = (sections.pinned + sections.upcoming).first(where: { $0.id == drop.source }) else {
            return sections
        }
        var preview = sections
        preview.pinned.removeAll { $0.id == drop.source }
        preview.upcoming.removeAll { $0.id == drop.source }
        let after = drop.position == .after ? 1 : 0
        if let index = preview.pinned.firstIndex(where: { $0.id == drop.target }) {
            moving.pinned = true
            preview.pinned.insert(moving, at: index + after)
        } else if let index = preview.upcoming.firstIndex(where: { $0.id == drop.target }) {
            moving.pinned = false
            preview.upcoming.insert(moving, at: index + after)
        }
        return preview
    }

    private var editing: Bool { editMode.isEditing }

    /// Drop-preview aware: while a row hovers over a drop spot it already shows the shape it will land in.
    private func isDetached(_ id: String) -> Bool {
        if let drop = countdownReorder.landing, drop.source == id { return store.isDetached(drop.target) }
        return store.isDetached(id)
    }

    /// Splits a section into its lists: a detached row is a card of its own and cuts the list around it.
    private func groups(_ entries: [GridCell]) -> [[GridCell]] {
        var result: [[GridCell]] = []
        var current: [GridCell] = []
        for entry in entries {
            if isDetached(entry.id) {
                if !current.isEmpty { result.append(current); current = [] }
                result.append([entry])
            } else {
                current.append(entry)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private func list(_ s: Sections) -> some View {
        // Long-press enters edit mode and the same press can go on to drag the row (across lists, cards and
        // Pinned / Upcoming), like the home cards. The rows have no context menu here: a menu would take the
        // long press from the drag.
        let actions = gestureReorderEnabled && resizingId == nil
            ? countdownDragActions(accepting: Set((s.pinned + s.upcoming).map(\.id)), adoptsDetach: true)
            : nil
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !s.pinned.isEmpty || !s.pinnedImported.isEmpty {
                    let entries = s.pinned.map(GridCell.own) + s.pinnedImported.map(GridCell.imported)
                    listSection("Pinned", entries: entries, dragActions: actions)
                }
                if !s.upcoming.isEmpty {
                    listSection("Upcoming", entries: s.upcoming.map(GridCell.own), dragActions: actions)
                }
                if !s.imported.isEmpty {
                    listSection("From Calendar & Reminders", entries: s.imported.map(GridCell.imported), dragActions: nil)
                }
                if !s.ended.isEmpty {
                    listSection("Days Since", entries: s.ended.map(GridCell.own), dragActions: nil)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .safeAreaPadding(.bottom, searchPresented ? 72 : 0)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: countdownReorder.landing)
        .animation(.default, value: store.items)
        .animation(Self.editSpring, value: store.detachedIds)
        .animation(Self.editSpring, value: store.rowHeights)
        .animation(Self.editSpring, value: editing)
        .simultaneousGesture(TapGesture().onEnded {
            if activeSwipeId != nil { activeSwipeId = nil }
        })
    }

    private static let editSpring = Animation.spring(response: 0.32, dampingFraction: 0.82)

    private func listSection(_ title: LocalizedStringKey, entries: [GridCell], dragActions: ListRowDragActions?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header(title)
                .padding(.leading, 4)
            VStack(spacing: 10) {
                ForEach(Array(groups(entries).enumerated()), id: \.offset) { _, group in
                    VStack(spacing: 0) {
                        ForEach(Array(group.enumerated()), id: \.element.id) { index, entry in
                            let shape = Self.groupRowShape(index: index, count: group.count)
                            switch entry {
                            case .own(let item):
                                ownRow(item, shape: shape, groupCount: group.count, dragActions: dragActions)
                            case .imported(let imp):
                                importedRow(imp, shape: shape, groupCount: group.count)
                            }
                            if index < group.count - 1 && entry.item.imagePath == nil {
                                Color(uiColor: .separator)
                                    .opacity(0.55)
                                    .frame(height: 0.5)
                                    .padding(.leading, 60)
                            }
                        }
                    }
                    .background(CountdownPalette.rowBackground)
                    .clipShape(RoundedRectangle(cornerRadius: Self.groupCornerRadius, style: .continuous))
                }
            }
        }
    }

    private static let groupCornerRadius: CGFloat = 18

    /// A row's own outline inside the rounded group: the first row keeps the group's top corners, the
    /// last row its bottom corners, middle rows are square, and a lone row is rounded all round.
    /// Used for the zoom source and the long-press preview, so the lifted row matches what is on screen.
    private static func groupRowShape(index: Int, count: Int) -> UnevenRoundedRectangle {
        let r = groupCornerRadius
        let top: CGFloat = index == 0 ? r : 0
        let bottom: CGFloat = index == count - 1 ? r : 0
        return UnevenRoundedRectangle(
            topLeadingRadius: top,
            bottomLeadingRadius: bottom,
            bottomTrailingRadius: bottom,
            topTrailingRadius: top,
            style: .continuous
        )
    }

    private func enterEditMode() {
        guard !editing, columns == 1 else { return }
        activeSwipeId = nil
        HomeHaptics.lift()
        withAnimation(Self.editSpring) { editMode = .active }
    }

    /// Row body shared by own and imported rows: tap opens, long-press enters edit mode, and in edit mode
    /// the corner controls sit on top (pin / hide / detach at top-left, height handle at bottom-right).
    private func rowContent<Background: View>(
        _ item: CountdownItem,
        hidden: Bool,
        pinned: Bool,
        groupCount: Int,
        open: @escaping () -> Void,
        togglePin: @escaping () -> Void,
        menu: AnyView,
        @ViewBuilder background: () -> Background
    ) -> some View {
        CountdownItemRow(item: item, now: now, height: resizingId == item.id ? liveHeight : store.rowHeight(item.id))
            // Keeps the number clear of the height handle while editing.
            .padding(.trailing, editing ? 30 : 0)
            .opacity(hidden ? 0.5 : 1)
            .background(background())
            .contentShape(Rectangle())
            .onTapGesture {
                if activeSwipeId != nil {
                    activeSwipeId = nil
                } else if !editing {
                    open()
                }
            }
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.4).onEnded { _ in enterEditMode() },
                including: editing ? .subviews : .all
            )
            .overlay {
                if editing {
                    rowEditControls(item, hidden: hidden, pinned: pinned, groupCount: groupCount, togglePin: togglePin, menu: menu)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: Text("Edit")) { enterEditMode() }
    }

    private func rowEditControls(_ item: CountdownItem, hidden: Bool, pinned: Bool, groupCount: Int,
                                 togglePin: @escaping () -> Void, menu: AnyView) -> some View {
        let detached = store.isDetached(item.id)
        return ZStack {
            HStack(spacing: 4) {
                editButton(pinned ? "pin.slash.fill" : "pin.fill", pinned ? "Unpin" : "Pin") {
                    withAnimation(Self.editSpring) { togglePin() }
                }
                editButton(hidden ? "eye" : "eye.slash", hidden ? "Unhide" : "Hide") {
                    withAnimation(Self.editSpring) { store.toggleHidden(id: item.id) }
                }
                if detached || groupCount > 1 {
                    editButton(detached ? "rectangle.stack" : "square.split.1x2",
                               detached ? "Merge into List" : "Detach from List") {
                        HomeHaptics.tick()
                        withAnimation(Self.editSpring) { store.setDetached(item.id, !detached) }
                    }
                }
                // The rest of the old long-press menu (Edit, Share, Add to Home, Delete).
                Menu {
                    menu
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 22, height: 22)
                        .modifier(HomeCornerGlass())
                        .contentShape(Circle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .accessibilityLabel(Text("More"))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            heightHandle(item)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .padding(4)
    }

    private func editButton(_ symbol: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 22, height: 22)
                .modifier(HomeCornerGlass())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    /// Hold the corner and slide up / down: the row's height follows the finger smoothly (no steps), from
    /// its natural height up to `CountdownItemRow.maxHeight`. Only the height changes.
    private func heightHandle(_ item: CountdownItem) -> some View {
        HomeResizeCornerGlyph()
            .stroke(.primary, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .frame(width: 10, height: 10)
            .frame(width: 22, height: 22)
            .modifier(HomeCornerGlass())
            .padding([.top, .leading], 14)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        let natural = CountdownItemRow.height(for: item)
                        if resizingId != item.id {
                            let start = store.rowHeight(item.id) ?? natural
                            resizeStartHeight = start
                            liveHeight = start
                            resizingId = item.id
                            HomeHaptics.tick()
                        }
                        guard let start = resizeStartHeight else { return }
                        let next = min(max(start + value.translation.height, natural), CountdownItemRow.maxHeight)
                        if let old = liveHeight, (old > natural) != (next > natural) || (old < CountdownItemRow.maxHeight) != (next < CountdownItemRow.maxHeight) {
                            HomeHaptics.tick()
                        }
                        liveHeight = next
                    }
                    .onEnded { _ in
                        let natural = CountdownItemRow.height(for: item)
                        if let h = liveHeight {
                            store.setRowHeight(item.id, h <= natural + 1 ? nil : h)
                        }
                        resizingId = nil
                        resizeStartHeight = nil
                        liveHeight = nil
                    }
            )
            .accessibilityLabel(Text("Resize"))
    }

    private func ownRow(_ item: CountdownItem, shape: UnevenRoundedRectangle, groupCount: Int,
                        dragActions: ListRowDragActions? = nil) -> some View {
        let ended = item.isEnded(now: now)
        let hidden = store.isHidden(item.id)
        return ScrollSwipeRow(
            rowId: item.id,
            activeId: $activeSwipeId,
            dragDisabled: countdownReorder.source != nil || resizingId != nil,
            leading: ScrollSwipeAction(
                title: item.pinned ? "Unpin" : "Pin",
                systemImage: item.pinned ? "pin.slash.fill" : "pin.fill",
                tint: CountdownPalette.orange
            ) {
                store.togglePin(id: item.id)
            },
            trailing: [
                ScrollSwipeAction(
                    title: hidden ? "Unhide" : "Hide",
                    systemImage: hidden ? "eye" : "eye.slash",
                    tint: .indigo
                ) {
                    store.toggleHidden(id: item.id)
                },
                ScrollSwipeAction(
                    title: "Edit",
                    systemImage: "info.circle",
                    tint: .gray
                ) {
                    editorTarget = CountdownEditorTarget(item: item)
                },
                ScrollSwipeAction(
                    title: "Delete",
                    systemImage: "trash",
                    tint: .red
                ) {
                    pendingDelete = item
                },
            ]
        ) {
            // The drag anchor sits on the row content inside the swipe row, and the row is not a Button
            // (a Button kept the long press, so the row never lifted).
            rowContent(item, hidden: hidden, pinned: item.pinned, groupCount: groupCount,
                       open: { navigate(.own(item.id)) },
                       togglePin: { store.togglePin(id: item.id) },
                       menu: AnyView(ownMenu(item, hidden: hidden))) {
                CountdownRowBackground(item: item, ended: ended)
            }
            .listRowDrag(countdownReorder, id: item.id, actions: dragActions)
        }
        .zoomSource(id: CountdownRoute.own(item.id), in: zoom, shape: shape)
        .opacity(countdownReorder.source == item.id ? 0 : 1)
    }

    private func importedRow(_ imp: CountdownImportedItem, shape: UnevenRoundedRectangle, groupCount: Int) -> some View {
        let item = imp.item
        let hidden = store.isHidden(item.id)
        return ScrollSwipeRow(
            rowId: item.id,
            activeId: $activeSwipeId,
            dragDisabled: countdownReorder.source != nil || resizingId != nil,
            leading: ScrollSwipeAction(
                title: item.pinned ? "Unpin" : "Pin",
                systemImage: item.pinned ? "pin.slash.fill" : "pin.fill",
                tint: CountdownPalette.orange
            ) {
                store.toggleImportedPin(id: item.id)
            },
            trailing: [
                ScrollSwipeAction(
                    title: hidden ? "Unhide" : "Hide",
                    systemImage: hidden ? "eye" : "eye.slash",
                    tint: .indigo
                ) {
                    store.toggleHidden(id: item.id)
                },
            ]
        ) {
            rowContent(item, hidden: hidden, pinned: item.pinned, groupCount: groupCount,
                       open: { navigate(.imported(item.id)) },
                       togglePin: { store.toggleImportedPin(id: item.id) },
                       menu: AnyView(importedMenu(imp, hidden: hidden))) {
                CountdownPalette.rowBackground
            }
        }
        .zoomSource(id: CountdownRoute.imported(item.id), in: zoom, shape: shape)
    }

    @ViewBuilder
    private func ownMenu(_ item: CountdownItem, hidden: Bool) -> some View {
        Button { store.togglePin(id: item.id) } label: {
            Label(item.pinned ? "Unpin" : "Pin", systemImage: item.pinned ? "pin.slash" : "pin")
        }
        Button { editorTarget = CountdownEditorTarget(item: item) } label: {
            Label("Edit", systemImage: "pencil")
        }
        ShareLink(item: CountdownFormat.shareText(for: item, now: now)) {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        CountdownAddToHomeButton(itemId: item.id)
        Button { store.toggleHidden(id: item.id) } label: {
            Label(hidden ? "Unhide" : "Hide", systemImage: hidden ? "eye" : "eye.slash")
        }
        Divider()
        ContextMenuDeleteButton { pendingDelete = item }
    }

    @ViewBuilder
    private func importedMenu(_ imp: CountdownImportedItem, hidden: Bool) -> some View {
        Button { store.toggleImportedPin(id: imp.id) } label: {
            Label(imp.item.pinned ? "Unpin" : "Pin", systemImage: imp.item.pinned ? "pin.slash" : "pin")
        }
        ShareLink(item: CountdownFormat.shareText(for: imp.item, now: now)) {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        CountdownAddToHomeButton(itemId: imp.id, eventId: imp.eventId)
        Button { store.toggleHidden(id: imp.id) } label: {
            Label(hidden ? "Unhide" : "Hide", systemImage: hidden ? "eye" : "eye.slash")
        }
    }

    // MARK: Pixel skin

    private func pixelEntry(_ item: CountdownItem, route: CountdownRoute, menu: AnyView) -> PixelCountdownEntry {
        PixelCountdownEntry(id: item.id, item: item, ended: item.isEnded(now: now), hidden: store.isHidden(item.id),
                            open: { navigate(route) }, menu: menu)
    }

    private func pixelPage(_ s: Sections) -> some View {
        func own(_ items: [CountdownItem]) -> [PixelCountdownEntry] {
            items.map { item in
                pixelEntry(item, route: .own(item.id), menu: AnyView(ownMenu(item, hidden: store.isHidden(item.id))))
            }
        }
        func imp(_ items: [CountdownImportedItem]) -> [PixelCountdownEntry] {
            items.map { i in
                pixelEntry(i.item, route: .imported(i.item.id), menu: AnyView(importedMenu(i, hidden: store.isHidden(i.item.id))))
            }
        }
        let ids = Set((s.pinned + s.upcoming).map(\.id))
        let actions = countdownDragActions(accepting: ids)
        let reorderable = columns == 1 && (gestureReorderEnabled || editMode.isEditing)
        return PixelCountdownList(
            sections: [
                PixelCountdownSection(id: "pinned", title: String(localized: "Pinned"), entries: own(s.pinned) + imp(s.pinnedImported)),
                PixelCountdownSection(id: "upcoming", title: String(localized: "Upcoming"), entries: own(s.upcoming)),
                PixelCountdownSection(id: "imported", title: String(localized: "From Calendar & Reminders"), entries: imp(s.imported)),
                PixelCountdownSection(id: "ended", title: String(localized: "Days Since"), entries: own(s.ended)),
            ],
            columns: columns, now: now, reorder: countdownReorder,
            dragActions: { id in reorderable && ids.contains(id) ? actions : nil },
            editing: editMode.isEditing,
            canMove: { ids.contains($0) },
            onMoveStep: { sectionIds, index, delta in
                let target = delta > 0 ? min(sectionIds.count, index + 2) : max(0, index - 1)
                store.move(sectionIds: sectionIds, from: IndexSet(integer: index), to: target)
            }
        )
        .safeAreaPadding(.bottom, searchPresented ? 72 : 0)
    }

    // MARK: Grid (two or three columns)

    private enum GridCell: Identifiable {
        case own(CountdownItem)
        case imported(CountdownImportedItem)

        var id: String {
            switch self {
            case .own(let item): return item.id
            case .imported(let imp): return imp.id
            }
        }

        var item: CountdownItem {
            switch self {
            case .own(let item): return item
            case .imported(let imp): return imp.item
            }
        }
    }

    private func grid(_ s: Sections) -> some View {
        let actions = gestureReorderEnabled
            ? countdownDragActions(accepting: Set((s.pinned + s.upcoming).map(\.id)))
            : nil
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                gridSection("Pinned", cells: s.pinned.map(GridCell.own) + s.pinnedImported.map(GridCell.imported), dragActions: actions)
                gridSection("Upcoming", cells: s.upcoming.map(GridCell.own), dragActions: actions)
                gridSection("From Calendar & Reminders", cells: s.imported.map(GridCell.imported), dragActions: nil)
                gridSection("Days Since", cells: s.ended.map(GridCell.own), dragActions: nil)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .safeAreaPadding(.bottom, searchPresented ? 72 : 0)
        .background(Color(uiColor: .systemGroupedBackground))
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: gridReorder.landing)
        .animation(.default, value: store.items)
    }

    @ViewBuilder
    private func gridSection(_ title: LocalizedStringKey, cells: [GridCell], dragActions: ListRowDragActions?) -> some View {
        if !cells.isEmpty {
            let n = columns
            header(title)
                .padding(.leading, 4)
                .padding(.top, 20)
                .padding(.bottom, 10)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: n), spacing: 10) {
                ForEach(Array(cells.enumerated()), id: \.element.id) { index, cell in
                    // Every cell in a grid row shares the tallest height.
                    let rowStart = (index / n) * n
                    let rowCells = cells[rowStart..<min(rowStart + n, cells.count)]
                    let height: CGFloat = (rowCells.contains(where: { $0.item.hasDescription }) ? 92 : 68)
                    gridCell(cell, height: height, dragActions: dragActions)
                }
            }
        }
    }

    private func gridCell(_ cell: GridCell, height: CGFloat, dragActions: ListRowDragActions?) -> some View {
        let item = cell.item
        let hidden = store.isHidden(item.id)
        let rowActions: ListRowDragActions? = {
            guard case .own(let own) = cell, !own.isEnded(now: now) else { return nil }
            return dragActions
        }()
        return Button {
            switch cell {
            case .own(let own): navigate(.own(own.id))
            case .imported(let imp): navigate(.imported(imp.id))
            }
        } label: {
            CountdownItemRow(item: item, now: now, height: height)
                .background {
                    switch cell {
                    case .own(let own): CountdownRowBackground(item: own, ended: own.isEnded(now: now))
                    case .imported: CountdownPalette.rowBackground
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 18, style: .continuous))
                .opacity(hidden ? 0.5 : 1)
        }
        .buttonStyle(.plain)
        .listRowDrag(gridReorder, id: cell.id, actions: rowActions)
        .opacity(gridReorder.source == cell.id ? 0 : 1)
        .zoomSource(id: {
            switch cell {
            case .own(let own): return CountdownRoute.own(own.id)
            case .imported(let imp): return CountdownRoute.imported(imp.id)
            }
        }(), in: zoom, cornerRadius: 18)
        .appContextMenu {
            switch cell {
            case .own(let own): ownMenu(own, hidden: hidden)
            case .imported(let imp): importedMenu(imp, hidden: hidden)
            }
        }
    }

    // MARK: - Toolbar

    /// Android countdown pill: More, Search ("+" is the floating button).
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if editMode.isEditing {
                Button("Done") {
                    resizingId = nil
                    resizeStartHeight = nil
                    liveHeight = nil
                    withAnimation(Self.editSpring) { editMode = .inactive }
                }
                    .fontWeight(.semibold)
            } else {
                Menu {
                    optionsMenu
                } label: {
                    Label("Countdown Options", systemImage: "ellipsis")
                }
                .tint(.primary)
                Button {
                    searchPresented = true
                } label: {
                    Label("Search", systemImage: "magnifyingglass")
                }
                .tint(.primary)
            }
        }
        .pixelHidesGlass()
    }

    @ViewBuilder
    private var optionsMenu: some View {
        Button {
            showingBirthdayImport = true
        } label: {
            Label("Import Birthdays", systemImage: "birthday.cake")
        }
        Button {
            withAnimation { editMode = .active }
        } label: {
            Label(isPixel ? "Reorder" : "Edit Countdowns", systemImage: isPixel ? "arrow.up.arrow.down" : "rectangle.and.pencil.and.ellipsis")
        }
        .disabled(columns > 1 || store.items.isEmpty)

        Button {
            store.showHidden.toggle()
        } label: {
            if store.showHidden {
                Label("Hide Hidden Items", systemImage: "eye")
            } else {
                Label("Show Hidden Items", systemImage: "eye.slash")
            }
        }

        Menu {
            ForEach(reminderStore.reminderLists) { list in
                Button {
                    store.toggleListIncluded(list.id)
                } label: {
                    if store.isListIncluded(list.id) {
                        Label(list.name, systemImage: "checkmark")
                    } else {
                        Text(list.name)
                    }
                }
            }
        } label: {
            let lists = reminderStore.reminderLists
            let shown = lists.filter { store.isListIncluded($0.id) }.count
            Label {
                Text("Reminder Lists")
                Text("\(shown) of \(lists.count) shown")
            } icon: {
                Image(systemName: "list.bullet")
            }
        }
        Menu {
            ForEach(calendarStore.calendars) { calendar in
                Button {
                    store.toggleCalendarIncluded(calendar)
                } label: {
                    if store.isCalendarIncluded(calendar) {
                        Label(calendar.name, systemImage: "checkmark")
                    } else {
                        Text(calendar.name)
                    }
                }
            }
        } label: {
            let calendars = calendarStore.calendars
            let shown = calendars.filter { store.isCalendarIncluded($0) }.count
            Label {
                Text("Calendars")
                Text("\(shown) of \(calendars.count) shown")
            } icon: {
                Image(systemName: "calendar")
            }
        }
        Divider()
        AppUtilityMenuItems()
    }

    // MARK: - Actions

    private func delete(_ item: CountdownItem) {
        let linkedIds = store.linkedReminders(for: item.id, in: reminderStore.lists).map(\.reminder.id)
        store.unlinkReminders(from: item.id, in: reminderStore)
        store.delete(id: item.id, linkedReminderIds: linkedIds)
        pathBinding.wrappedValue.removeAll { $0 == .own(item.id) }
        pendingDelete = nil
    }
}

#Preview {
    CountdownRootView()
        .environmentObject(CountdownStore())
        .environmentObject(ReminderStore())
        .environmentObject(CalendarStore(preview: false))
        .environmentObject(TimerStore())
}
