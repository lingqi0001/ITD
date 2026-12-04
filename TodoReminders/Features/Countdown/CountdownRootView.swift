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

    private func countdownDragActions(accepting ids: Set<String>) -> ListRowDragActions {
        ListRowDragActions(
            accepts: { ids.contains($0) },
            commit: { drop in
                store.moveActiveCountdown(drop.source, beside: drop.target, after: drop.position == .after)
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

    private func list(_ s: Sections) -> some View {
        let actions = gestureReorderEnabled
            ? countdownDragActions(accepting: Set((s.pinned + s.upcoming).map(\.id)))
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
        .simultaneousGesture(TapGesture().onEnded {
            if activeSwipeId != nil { activeSwipeId = nil }
        })
    }

    private func listSection(_ title: LocalizedStringKey, entries: [GridCell], dragActions: ListRowDragActions?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header(title)
                .padding(.leading, 4)
            VStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    switch entry {
                    case .own(let item):
                        ownRow(item, dragActions: dragActions)
                    case .imported(let imp):
                        importedRow(imp)
                    }
                    if index < entries.count - 1 && entry.item.imagePath == nil {
                        Color(uiColor: .separator)
                            .opacity(0.55)
                            .frame(height: 0.5)
                            .padding(.leading, 60)
                    }
                }
            }
            .background(CountdownPalette.rowBackground)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func ownRow(_ item: CountdownItem, dragActions: ListRowDragActions? = nil) -> some View {
        let ended = item.isEnded(now: now)
        let hidden = store.isHidden(item.id)
        return ScrollSwipeRow(
            rowId: item.id,
            activeId: $activeSwipeId,
            dragDisabled: countdownReorder.source != nil || editMode.isEditing,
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
            // Laid out like the Reminders rows, whose long-press drag works: the drag anchor sits on
            // the row content inside the swipe row, and the row is not a Button (a Button kept the
            // long press, so the row opened its menu but never lifted).
            HStack(spacing: 0) {
                CountdownItemRow(item: item, now: now)
                if editMode.isEditing && dragActions != nil {
                    Image(systemName: "line.3.horizontal")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 16)
                }
            }
            .opacity(hidden ? 0.5 : 1)
            .background(CountdownRowBackground(item: item, ended: ended))
            .contentShape(Rectangle())
            .onTapGesture {
                if activeSwipeId != nil {
                    activeSwipeId = nil
                } else if !editMode.isEditing {
                    navigate(.own(item.id))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .listRowDrag(countdownReorder, id: item.id, actions: dragActions)
        }
        .zoomSource(id: CountdownRoute.own(item.id), in: zoom, cornerRadius: 12)
        .opacity(countdownReorder.source == item.id ? 0 : 1)
        .appContextMenu { ownMenu(item, hidden: hidden) }
    }

    private func importedRow(_ imp: CountdownImportedItem) -> some View {
        let item = imp.item
        let hidden = store.isHidden(item.id)
        return ScrollSwipeRow(
            rowId: item.id,
            activeId: $activeSwipeId,
            dragDisabled: countdownReorder.source != nil || editMode.isEditing,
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
            Button {
                if activeSwipeId != nil {
                    activeSwipeId = nil
                } else if !editMode.isEditing {
                    navigate(.imported(item.id))
                }
            } label: {
                CountdownItemRow(item: item, now: now)
                    .opacity(hidden ? 0.5 : 1)
                    .background(CountdownPalette.rowBackground)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .zoomSource(id: CountdownRoute.imported(item.id), in: zoom, cornerRadius: 12)
        .appContextMenu { importedMenu(imp, hidden: hidden) }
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
                Button("Done") { withAnimation { editMode = .inactive } }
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
            Label("Reorder", systemImage: "arrow.up.arrow.down")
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
