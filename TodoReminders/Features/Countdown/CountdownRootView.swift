import SwiftUI

/// Identifies the add / edit sheet (nil item = New Countdown).
struct CountdownEditorTarget: Identifiable {
    let id = UUID()
    let item: CountdownItem?
}

/// The Countdown tab: Pinned, Upcoming, From Reminders and Days Since sections (Android TodoCountdownScreen).
/// Every width shares the same editing and row heights; wide windows arrange whole groups in up to three columns.
struct CountdownRootView: View {
    @EnvironmentObject private var store: CountdownStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore

    @State private var path: [CountdownRoute] = []
    /// Per multi-column section: the slice of its height (in the section's own coordinates) to build cells for.
    @State private var gridWindows: [String: ClosedRange<CGFloat>] = [:]
    @SceneStorage("countdown.pathData") private var pathData = Data()
    @State private var editorTarget: CountdownEditorTarget?
    @State private var showingBirthdayImport = false
    @State private var pendingDelete: CountdownItem?
    @State private var editMode: EditMode = .inactive
    @State private var activeSwipeId: String?
    @StateObject private var countdownReorder = ListRowReorder(liveIndentOverlay: true)
    @State private var now = Date()
    @State private var width: CGFloat = 0
    @State private var searchText = ""
    @State private var searchPresented = false
    /// Row whose height handle is being dragged (edit mode), and its height when the press began.
    @State private var resizingId: String?
    @State private var resizeStartHeight: CGFloat?
    @State private var resizeOwnStartHeight: CGFloat?
    @State private var resizeNaturalHeight: CGFloat?
    @State private var resizeMoved = false
    /// Height of the row being resized, following the finger; saved when the finger lifts.
    @State private var liveHeight: CGFloat?
    @State private var listStyle: CountdownListStyle = CountdownListStyle.load()
    @State private var journalZoom = CountdownJournalZoomController()
    @State private var journalReturnId: String?
    @AccessibilityFocusState private var focusedJournalNoteId: String?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isPixel) private var isPixel
    @Environment(\.displayScale) private var displayScale
    @Environment(\.openAppUtility) private var openUtility
    @PixelTheme private var px
    @Namespace private var zoom

    private var isJournal: Bool { listStyle == .journal && !isPixel }

    private func setListStyle(_ style: CountdownListStyle) {
        listStyle = style
        CountdownListStyle.save(style)
        if style == .journal && editMode.isEditing {
            finishResizing()
            editMode = .inactive
        }
        if style != .journal && journalZoom.isActive {
            journalZoom.close()
        }
    }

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
        let _ = DiagLog.shared.count("CountdownRootView.body")
        ZStack {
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
                    // Monochrome "+" (black in light mode, white in dark) handled by ChromeAddOverlay when tint is nil.
                    .chromeAddAction(.countdown, id: "countdown", rootOnly: true, label: "New Countdown") {
                        editorTarget = CountdownEditorTarget(item: nil)
                    }
            }
            .accessibilityHidden(journalZoom.previewMounted)
        }
        .coordinateSpace(name: "countdownJournalHost")
        .fullScreenCover(isPresented: Binding(
            get: { journalZoom.isActive },
            set: { if !$0 && journalZoom.isActive { journalZoom.close() } }
        ), onDismiss: {
            focusedJournalNoteId = journalReturnId
            journalReturnId = nil
        }) {
            CountdownJournalZoomOverlay(controller: journalZoom, now: now)
                .presentationBackground(.clear)
                .interactiveDismissDisabled()
        }
        .chromeDepth(.countdown, pathBinding.wrappedValue.count)
        .chromeSuppressed(.countdown, "countdown-search", searchPresented || editMode.isEditing)
        .chromeSuppressed(.countdown, "countdown-preview", journalZoom.previewMounted)
        .onChromePopToRoot(.countdown) {
            pathBinding.wrappedValue = []
            if journalZoom.isActive { journalZoom.close() }
        }
        .onChange(of: isJournal) { _, journal in
            if journal && editMode.isEditing {
                finishResizing()
                editMode = .inactive
            } else if !journal && journalZoom.isActive {
                journalZoom.close()
            }
        }
        .sheet(item: $editorTarget) { target in
            CountdownItemEditor(original: target.item).appStores()
        }
        .sheet(isPresented: $showingBirthdayImport) {
            CalendarBirthdayImportView().appStores()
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
        .onAppear {
            countdownReorder.isMultiColumn = columns > 1
        }
        .onChange(of: columns) { _, newColumns in
            countdownReorder.isMultiColumn = newColumns > 1
            activeSwipeId = nil
            finishResizing()
        }
    }

    // MARK: - Sections

    private struct Sections {
        var pinned: [CountdownItem]
        var pinnedImported: [CountdownImportedItem]
        var upcoming: [CountdownItem]
        var imported: [CountdownImportedItem]
        var ended: [CountdownItem]
        /// Rows a pinned / upcoming row may move among, and rows a pinned / ended row may move among.
        /// Built once per page update; each row used to rebuild its own set.
        private(set) var activeDragIds: Set<String> = []
        private(set) var endedDragIds: Set<String> = []

        init(pinned: [CountdownItem], pinnedImported: [CountdownImportedItem], upcoming: [CountdownItem],
             imported: [CountdownImportedItem], ended: [CountdownItem]) {
            self.pinned = pinned
            self.pinnedImported = pinnedImported
            self.upcoming = upcoming
            self.imported = imported
            self.ended = ended
            refreshDragIds()
        }

        mutating func refreshDragIds() {
            let pinnedIds = pinned.map(\.id)
            activeDragIds = Set(pinnedIds + upcoming.map(\.id))
            endedDragIds = Set(pinnedIds + ended.map(\.id))
        }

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
        let real = sections(now: now)
        let drop = countdownReorder.landing
        let s = countdownPreview(real, drop: drop)
        list(s, starts: drop.map { groupStarts(after: $0, real: real) } ?? store.groupStartIds)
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

    // MARK: Grouped cards (one to three columns)

    private var gestureReorderEnabled: Bool {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Sections as they will look once `drop` lands (the dragged row moved and re-pinned).
    private func countdownPreview(_ sections: Sections, drop: ListRowDrop?) -> Sections {
        guard let drop,
              var moving = (sections.pinned + sections.upcoming + sections.ended).first(where: { $0.id == drop.source }) else {
            return sections
        }
        var preview = sections
        preview.pinned.removeAll { $0.id == drop.source }
        preview.upcoming.removeAll { $0.id == drop.source }
        preview.ended.removeAll { $0.id == drop.source }
        let after = drop.position == .after ? 1 : 0
        if let index = preview.pinned.firstIndex(where: { $0.id == drop.target }) {
            moving.pinned = true
            preview.pinned.insert(moving, at: index + after)
        } else if let index = preview.upcoming.firstIndex(where: { $0.id == drop.target }) {
            moving.pinned = false
            preview.upcoming.insert(moving, at: index + after)
        } else if let index = preview.ended.firstIndex(where: { $0.id == drop.target }) {
            moving.pinned = false
            preview.ended.insert(moving, at: index + after)
        } else {
            return sections
        }
        preview.refreshDragIds()
        return preview
    }

    /// Row ids of each section, in display order.
    private func sectionRows(_ s: Sections) -> [[String]] {
        [s.pinned.map(\.id) + s.pinnedImported.map(\.id), s.upcoming.map(\.id), s.imported.map(\.id), s.ended.map(\.id)]
    }

    private func sectionIds(of id: String, in s: Sections) -> [String] {
        sectionRows(s).first { $0.contains(id) } ?? []
    }

    /// List starts once `drop` lands: the row joins the list it lands in, or (dropped on the outer edge of a
    /// list's top or bottom row) becomes a list of its own there.
    private func groupStarts(after drop: ListRowDrop, real: Sections) -> Set<String> {
        let preview = countdownPreview(real, drop: drop)
        return CountdownGroups.afterMove(
            source: drop.source, target: drop.target, after: drop.position == .after, outer: drop.outer,
            oldSection: sectionIds(of: drop.source, in: real),
            newSection: sectionIds(of: drop.target, in: preview),
            starts: store.groupStartIds
        )
    }

    /// Drag for one own row: Pinned and Upcoming rows move among themselves, Days Since rows among
    /// themselves and into Pinned. Lifting a row (long press) also enters edit mode, and the same press
    /// can go straight on to drag.
    private func rowDragActions(_ item: CountdownItem, in s: Sections) -> ListRowDragActions? {
        guard gestureReorderEnabled, resizingId == nil else { return nil }
        let ids = item.isEnded(now: now) ? s.endedDragIds : s.activeDragIds
        return ListRowDragActions(
            accepts: { ids.contains($0) },
            willLift: { _ in enterEditMode() },
            commit: { drop in
                let real = sections(now: now)
                let starts = groupStarts(after: drop, real: real)
                store.moveActiveCountdown(drop.source, beside: drop.target, after: drop.position == .after)
                store.setGroupStarts(starts)
            }
        )
    }

    private var editing: Bool { editMode.isEditing }

    @ViewBuilder
    private func list(_ s: Sections, starts: Set<String>) -> some View {
        if isJournal {
            journalList(s)
        } else {
            groupedList(s, starts: starts)
        }
    }

    private func journalList(_ s: Sections) -> some View {
        let dark = colorScheme == .dark
        let pinnedEntries = s.pinned.map(GridCell.own) + s.pinnedImported.map(GridCell.imported)
        // Posters on top: pinned / added countdowns live only there; today's / the nearest one also stays below.
        let posterSet = journalPosters(
            pinnedEntries + s.upcoming.map(GridCell.own) + s.imported.map(GridCell.imported) + s.ended.map(GridCell.own),
            item: { $0.item },
            now: now
        )
        let notPosterOnly = { (e: GridCell) in !posterSet.posterOnly.contains(e.item.id) }
        let upcoming = s.upcoming.map(GridCell.own)
            .filter { !$0.item.isEnded(now: now) && notPosterOnly($0) }
            .sorted { journalSortKey($0.item, now: now) < journalSortKey($1.item, now: now) }
        let importedNotes = s.imported.map(GridCell.imported).filter(notPosterOnly)
            .sorted { journalSortKey($0.item, now: now) < journalSortKey($1.item, now: now) }
        let past = s.ended.map(GridCell.own).filter(notPosterOnly)
        let posterIds = Set(posterSet.entries.map(\.item.id))

        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !posterSet.entries.isEmpty {
                    JournalPosterCarousel(
                        items: posterSet.entries.map(\.item),
                        now: now,
                        pageWidth: width,
                        columns: columns,
                        inkColor: dark ? .white : .black,
                        zoom: journalZoom,
                        onOpen: { item in
                            guard let entry = posterSet.entries.first(where: { $0.item.id == item.id }) else { return }
                            openJournal(entry, slot: 0, fromPoster: true)
                        },
                        menu: { item in
                            if let entry = posterSet.entries.first(where: { $0.item.id == item.id }) {
                                posterMenu(entry).countdownMenuIcons()
                            }
                        }
                    )
                }
                journalNotes(upcoming, indexBase: 0, posterIds: posterIds, chained: true)
                if !importedNotes.isEmpty {
                    CountdownJournalSectionTitle(title: "From Calendar & Reminders")
                    journalNotes(importedNotes, indexBase: 0, posterIds: posterIds, chained: true)
                }
                if !past.isEmpty {
                    CountdownJournalSectionTitle(title: "Looking Back")
                    journalNotes(past, indexBase: 2, posterIds: posterIds, chained: false)
                }
                // Let the bottommost note scroll completely clear of the floating "+" button.
                Color.clear.frame(height: 150)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        // Scale around the viewport, independent of how many notes the lazy stack estimates.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("countdownJournalHost")) } action: { rect in
            journalZoom.listPivot = CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.35)
        }
        .scaleEffect(journalZoom.listContentScale, anchor: UnitPoint(x: 0.5, y: 0.35))
        .background {
            CountdownJournalColors.page(isDark: dark).ignoresSafeArea()
            GeometryReader { geo in
                let frame = geo.frame(in: .named("countdownJournalHost"))
                let insets = geo.safeAreaInsets
                let visible = CGRect(
                    x: frame.minX + insets.leading,
                    y: frame.minY + insets.top,
                    width: max(0, frame.width - insets.leading - insets.trailing),
                    height: max(0, frame.height - insets.top - insets.bottom)
                )
                Color.clear
                    .onAppear { journalZoom.scrollViewportRect = visible }
                    .onChange(of: visible) { _, newRect in
                        journalZoom.scrollViewportRect = newRect
                    }
            }
        }
        .safeAreaPadding(.bottom, searchPresented ? 72 : 0)
    }

    /// One journal section: a single column of notes, or on wide screens rows of `columns` notes, tops aligned.
    @ViewBuilder
    private func journalNotes(_ list: [GridCell], indexBase: Int, posterIds: Set<String>, chained: Bool) -> some View {
        if columns > 1 {
            let rows = (list.count + columns - 1) / columns
            ForEach(0..<rows, id: \.self) { r in
                HStack(alignment: .top, spacing: 16) {
                    ForEach(0..<columns, id: \.self) { c in
                        let i = r * columns + c
                        Group {
                            if i < list.count {
                                journalRow(list[i], index: i + indexBase, previous: nil, inPosters: posterIds.contains(list[i].item.id))
                            } else {
                                Color.clear.frame(height: 1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                .id(list[r * columns].id)
            }
        } else {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, entry in
                let previous: CountdownItem? = (chained && index > 0) ? list[index - 1].item : nil
                journalRow(entry, index: index + indexBase, previous: previous, inPosters: posterIds.contains(entry.item.id))
            }
        }
    }

    private func openJournal(_ entry: GridCell, slot: Int, fromPoster: Bool) {
        guard !journalZoom.isActive else { return }
        let item = entry.item
        journalReturnId = item.id
        let cover = CountdownCoverStore.cachedImage(for: item.imagePath, maxPixel: 300)
            ?? CountdownCoverStore.image(for: item.imagePath, maxPixel: 300)
        switch entry {
        case .own(let ownItem):
            journalZoom.open(route: .own(ownItem.id), item: ownItem, slot: slot, now: now, cover: cover, fromPoster: fromPoster)
        case .imported(let imp):
            journalZoom.open(route: .imported(imp.id), item: imp.item, slot: slot, now: now, cover: cover,
                             importedSource: imp.source, fromPoster: fromPoster)
        }
    }

    /// Long-press menu of a carousel poster: pin, edit, and "Remove from Posters" (which also unpins).
    @ViewBuilder
    private func posterMenu(_ entry: GridCell) -> some View {
        let item = entry.item
        switch entry {
        case .own(let ownItem):
            Button { store.togglePin(id: ownItem.id) } label: {
                Label(ownItem.pinned ? "Unpin" : "Pin", systemImage: ownItem.pinned ? "pin.slash" : "pin")
            }
            Button { editorTarget = CountdownEditorTarget(item: ownItem) } label: {
                Label("Edit", systemImage: "pencil")
            }
        case .imported(let imp):
            Button { store.toggleImportedPin(id: imp.id) } label: {
                Label(imp.item.pinned ? "Unpin" : "Pin", systemImage: imp.item.pinned ? "pin.slash" : "pin")
            }
        }
        Button {
            JournalPosterStore.shared.remove(item.id)
            if item.pinned {
                switch entry {
                case .own(let ownItem): store.togglePin(id: ownItem.id)
                case .imported(let imp): store.toggleImportedPin(id: imp.id)
                }
            }
        } label: {
            Label("Editorial.posterRemove", systemImage: "photo.slash")
        }
        if case .own(let ownItem) = entry {
            AppMenuDivider()
            ContextMenuDeleteButton { pendingDelete = ownItem }
        }
    }

    @ViewBuilder
    private func journalRow(_ entry: GridCell, index: Int, previous: CountdownItem?, inPosters: Bool) -> some View {
        let item = entry.item
        let hidden = store.isHidden(item.id)
        let spaceAbove = journalSpaceAbove(previous: previous, item: item, now: now)
        JournalNoteRowView(
            item: item,
            index: index,
            now: now,
            spaceAbove: spaceAbove,
            hidden: hidden,
            zoom: journalZoom,
            focusedJournalNoteId: $focusedJournalNoteId,
            onOpen: { openJournal(entry, slot: index, fromPoster: false) },
            menu: {
                switch entry {
                case .own(let ownItem):
                    ownMenu(ownItem, hidden: hidden, poster: inPosters ? .remove : .add)
                        .countdownMenuIcons()
                case .imported(let imp):
                    importedMenu(imp, hidden: hidden, poster: inPosters ? .remove : .add)
                        .countdownMenuIcons()
                }
            }
        )
    }

    private func groupedList(_ s: Sections, starts: Set<String>) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: isPixel ? 0 : 20) {
                if !s.pinned.isEmpty || !s.pinnedImported.isEmpty {
                    let entries = s.pinned.map(GridCell.own) + s.pinnedImported.map(GridCell.imported)
                    listSection("Pinned", entries: entries, starts: starts, s: s)
                }
                if !s.upcoming.isEmpty {
                    listSection("Upcoming", entries: s.upcoming.map(GridCell.own), starts: starts, s: s)
                }
                if !s.imported.isEmpty {
                    listSection("From Calendar & Reminders", entries: s.imported.map(GridCell.imported), starts: starts, s: s)
                }
                if !s.ended.isEmpty {
                    listSection("Days Since", entries: s.ended.map(GridCell.own), starts: starts, s: s)
                }
            }
            .padding(.horizontal, isPixel ? 20 : 16)
            .padding(.top, isPixel ? 0 : 8)
            .padding(.bottom, 24)
        }
        .background { if isPixel { px.track.ignoresSafeArea() } else { Color(uiColor: .systemGroupedBackground).ignoresSafeArea() } }
        .safeAreaPadding(.bottom, searchPresented ? 72 : 0)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: countdownReorder.landing)
        .animation(Self.editSpring, value: store.groupStartIds)
        .animation(Self.editSpring, value: store.rowHeights)
        .simultaneousGesture(TapGesture().onEnded {
            if activeSwipeId != nil { activeSwipeId = nil }
        })
    }

    private static let editSpring = Animation.spring(response: 0.32, dampingFraction: 0.82)

    private func individualHeight(for item: CountdownItem) -> CGFloat {
        let natural = CountdownItemRow.height(for: item)
        if resizingId == item.id, let liveHeight {
            return min(max(liveHeight, natural), CountdownItemRow.maxHeight)
        }
        if let stored = store.rowHeight(item.id) {
            return min(max(stored, natural), CountdownItemRow.maxHeight)
        }
        return natural
    }

    private func listSection(_ title: String.LocalizationValue, entries: [GridCell], starts: Set<String>, s: Sections) -> some View {
        let rows = entries.map(\.id)
        let groups = CountdownGroups.split(entries, id: \.id, starts: starts)
        return VStack(alignment: .leading, spacing: isPixel ? 0 : 8) {
            if isPixel {
                PixelSectionHeader(String(localized: title))
                    .padding(.leading, -20)
            } else {
                header(LocalizedStringKey(String(localized: title)))
                    .padding(.leading, 4)
            }
            if columns > 1 {
                multiColumnGroups(groups, rows: rows, s: s, key: String(localized: title))
                    .id(columns)
            } else if isPixel {
                LazyVStack(spacing: 0) {
                    pixelLazyListRows(groups, rows: rows, s: s)
                }
            } else {
                LazyVStack(spacing: 0) {
                    lazyListRows(groups, rows: rows, s: s)
                }
            }
        }
    }

    @ViewBuilder
    private func multiColumnGroups(_ groups: [[GridCell]], rows: [String], s: Sections, key: String) -> some View {
        let u = PixelMetrics.cell(2, scale: displayScale)
        let gap: CGFloat = isPixel ? 12 : 10
        let plan = CountdownMultiColumnLayout.plan(
            groups: groups,
            id: \.id,
            itemHeight: { individualHeight(for: $0.item) },
            columns: columns,
            gap: gap,
            isPixel: isPixel,
            pixelCell: u
        )
        let entryById = Dictionary(groups.flatMap { $0 }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let groupById = Dictionary(groups.compactMap { g in g.first.map { ($0.id, g) } }, uniquingKeysWith: { first, _ in first })
        // A layout builds every child, so only cells near the visible part of the section are given to it
        // (the grid keeps its full height); 286 imported countdowns on a wide Mac window built every row.
        let window = gridWindows[key] ?? 0...1600
        let shownGroups = plan.groups.filter { $0.y + $0.height >= window.lowerBound && $0.y <= window.upperBound }
        let shownCells = plan.cells.filter { $0.y + $0.height >= window.lowerBound && $0.y <= window.upperBound }

        CountdownSectionGridLayout(columns: columns, gap: gap, totalHeight: plan.totalHeight) {
            if isPixel {
                ForEach(shownGroups) { placedGroup in
                    let groupEntries = groupById[placedGroup.id] ?? []
                    pixelMultiColumnGroupCard(placedGroup, entries: groupEntries, section: rows, cell: u, s: s)
                        .layoutValue(key: CountdownSectionSlotKey.self, value: CountdownSectionSlot(
                            groupCol: placedGroup.col,
                            groupSpan: placedGroup.span,
                            colInGroup: 0,
                            isFullGroup: true,
                            y: placedGroup.y,
                            height: placedGroup.height
                        ))
                }
            } else {
                ForEach(shownCells) { cell in
                    if let entry = entryById[cell.id], let group = groupById[cell.groupId] {
                        let shape = cellShape(cell.corners)
                        let topHairline = cell.topNeighborId.map { topId in
                            entry.item.imagePath == nil && entryById[topId]?.item.imagePath == nil
                        } ?? false
                        let leadingHairline = cell.leadingNeighborId.map { leftId in
                            entry.item.imagePath == nil && entryById[leftId]?.item.imagePath == nil
                        } ?? false
                        gridCellRow(
                            entry,
                            shape: shape,
                            groupCount: group.count,
                            section: rows,
                            syncedHeight: cell.height,
                            topHairline: topHairline,
                            leadingHairline: leadingHairline,
                            hairlineLeadingInset: cell.groupSpan == 1 ? 60 : 0,
                            s: s
                        )
                        .layoutValue(key: CountdownSectionSlotKey.self, value: CountdownSectionSlot(
                            groupCol: cell.groupCol,
                            groupSpan: cell.groupSpan,
                            colInGroup: cell.colInGroup,
                            isFullGroup: false,
                            y: cell.y,
                            height: cell.height
                        ))
                    }
                }
            }
        }
        .onGeometryChange(for: CGRect?.self) { $0.bounds(of: .scrollView) } action: { visible in
            guard let visible else { return }
            // Cells are built 600 pt past each visible edge, and the slice moves in 300 pt steps.
            let step: CGFloat = 300
            let next = (floor(visible.minY / step) - 2) * step ... (ceil(visible.maxY / step) + 2) * step
            if gridWindows[key] != next { gridWindows[key] = next }
        }
    }

    private func pixelMultiColumnGroupCard(
        _ placed: CountdownPlacedGroup,
        entries: [GridCell],
        section: [String],
        cell: CGFloat,
        s: Sections
    ) -> some View {
        let rowCount = placed.rowHeights.count
        return VStack(spacing: 0) {
            ForEach(0..<rowCount, id: \.self) { r in
                let rowHeight = placed.rowHeights[r]
                if r > 0 {
                    PixelDottedRule().padding(.horizontal, 12)
                }
                if placed.span == 1 {
                    if r < entries.count {
                        let entry = entries[r]
                        gridCellRow(
                            entry,
                            shape: groupRowShape(index: r, count: entries.count),
                            groupCount: entries.count,
                            section: section,
                            syncedHeight: rowHeight,
                            topHairline: false,
                            leadingHairline: false,
                            hairlineLeadingInset: 0,
                            s: s
                        )
                    }
                } else {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<placed.span, id: \.self) { c in
                            if c > 0 {
                                PixelDottedColumnRule().padding(.vertical, 8)
                            }
                            let idx = r * placed.span + c
                            if idx < entries.count {
                                let entry = entries[idx]
                                gridCellRow(
                                    entry,
                                    shape: groupRowShape(index: idx, count: entries.count),
                                    groupCount: entries.count,
                                    section: section,
                                    syncedHeight: rowHeight,
                                    topHairline: false,
                                    leadingHairline: false,
                                    hairlineLeadingInset: 0,
                                    s: s
                                )
                                .frame(maxWidth: .infinity)
                            } else {
                                Color.clear
                                    .frame(maxWidth: .infinity)
                                    .frame(height: rowHeight)
                            }
                        }
                    }
                    .frame(height: rowHeight)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .modifier(CountdownListCard(isPixel: true, cell: cell, cornerRadius: Self.groupCornerRadius))
    }

    @ViewBuilder
    private func gridCellRow(
        _ entry: GridCell,
        shape: UnevenRoundedRectangle,
        groupCount: Int,
        section: [String],
        syncedHeight: CGFloat,
        topHairline: Bool,
        leadingHairline: Bool,
        hairlineLeadingInset: CGFloat,
        s: Sections
    ) -> some View {
        switch entry {
        case .own(let item):
            ownRow(
                item,
                shape: shape,
                groupCount: groupCount,
                section: section,
                dragActions: rowDragActions(item, in: s),
                syncedHeight: syncedHeight,
                topHairline: topHairline,
                leadingHairline: leadingHairline,
                hairlineLeadingInset: hairlineLeadingInset
            )
        case .imported(let imp):
            importedRow(
                imp,
                shape: shape,
                groupCount: groupCount,
                section: section,
                syncedHeight: syncedHeight,
                topHairline: topHairline,
                leadingHairline: leadingHairline,
                hairlineLeadingInset: hairlineLeadingInset
            )
        }
    }

    private struct FlatRow: Identifiable {
        let entry: GridCell
        let index: Int
        let count: Int
        let lastGroup: Bool
        var id: String { entry.id }
    }

    /// Single-column rows as direct children of a lazy stack, so only rows on screen are built: one list
    /// card of 1000 countdowns built every row (each with swipe, drag and menu hosts) and froze the page.
    /// Each row draws its own slice of the list card: background in the row's shape, the hairline under
    /// it, and the gap after the last row of a list.
    private func lazyListRows(_ groups: [[GridCell]], rows: [String], s: Sections) -> some View {
        let lastGroup = groups.count - 1
        var flat: [FlatRow] = []
        for (g, group) in groups.enumerated() {
            for (index, entry) in group.enumerated() {
                flat.append(FlatRow(entry: entry, index: index, count: group.count, lastGroup: g == lastGroup))
            }
        }
        return ForEach(flat) { row in
            let shape = groupRowShape(index: row.index, count: row.count)
            Group {
                switch row.entry {
                case .own(let item):
                    ownRow(item, shape: shape, groupCount: row.count, section: rows,
                           dragActions: rowDragActions(item, in: s))
                case .imported(let imp):
                    importedRow(imp, shape: shape, groupCount: row.count, section: rows)
                }
            }
            .overlay(alignment: .bottom) {
                if row.index < row.count - 1 && row.entry.item.imagePath == nil {
                    Color(uiColor: .separator)
                        .opacity(0.55)
                        .frame(height: 0.5)
                        .padding(.leading, 60)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(CountdownPalette.rowBackground, in: shape)
            .padding(.bottom, row.index == row.count - 1 && !row.lastGroup ? 10 : 0)
        }
    }

    /// The pixel skin's single column, lazy like `lazyListRows`. Each row draws its own slice of the raised
    /// list panel (sides only, plus the top edge on the first row and the bottom edge and shadow on the
    /// last); one panel around 1000 rows was a single canvas tens of thousands of points tall.
    private func pixelLazyListRows(_ groups: [[GridCell]], rows: [String], s: Sections) -> some View {
        let u = PixelMetrics.cell(2, scale: displayScale)
        let lastGroup = groups.count - 1
        var flat: [FlatRow] = []
        for (g, group) in groups.enumerated() {
            for (index, entry) in group.enumerated() {
                flat.append(FlatRow(entry: entry, index: index, count: group.count, lastGroup: g == lastGroup))
            }
        }
        return ForEach(flat) { row in
            let shape = groupRowShape(index: row.index, count: row.count)
            let first = row.index == 0
            let last = row.index == row.count - 1
            VStack(spacing: 0) {
                if !first {
                    PixelDottedRule().padding(.horizontal, 12)
                }
                switch row.entry {
                case .own(let item):
                    ownRow(item, shape: shape, groupCount: row.count, section: rows,
                           dragActions: rowDragActions(item, in: s))
                case .imported(let imp):
                    importedRow(imp, shape: shape, groupCount: row.count, section: rows)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            // Same insets as `CountdownListCard` in pixel, split between the first and last row.
            .padding(.horizontal, u * 2)
            .padding(.top, first ? u * 2 : 0)
            .padding(.bottom, last ? u * 3 : 0)
            .background(CountdownPixelPanelSlice(top: first, bottom: last))
            .padding(.bottom, last && !row.lastGroup ? 12 : 0)
        }
    }

    private func cellShape(_ corners: CountdownCellCorners) -> UnevenRoundedRectangle {
        let r = isPixel ? 0 : Self.groupCornerRadius
        return UnevenRoundedRectangle(
            topLeadingRadius: corners.topLeading ? r : 0,
            bottomLeadingRadius: corners.bottomLeading ? r : 0,
            bottomTrailingRadius: corners.bottomTrailing ? r : 0,
            topTrailingRadius: corners.topTrailing ? r : 0,
            style: .continuous
        )
    }

    private static let groupCornerRadius: CGFloat = 18

    /// A row's own outline inside its list: the first row keeps the list's top corners, the last row its
    /// bottom corners, middle rows are square, and a lone row is rounded all round (square in pixel).
    /// Used for the zoom source and the long-press preview, so the lifted row matches what is on screen.
    private func groupRowShape(index: Int, count: Int) -> UnevenRoundedRectangle {
        let r = isPixel ? 0 : Self.groupCornerRadius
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
        guard !editing else { return }
        activeSwipeId = nil
        HomeHaptics.lift()
        withAnimation(.easeOut(duration: 0.2)) { editMode = .active }
    }

    private func finishResizing() {
        if let id = resizingId, let height = liveHeight, let natural = resizeNaturalHeight, resizeMoved {
            let ownStart = resizeOwnStartHeight ?? natural
            let dispStart = resizeStartHeight ?? natural
            if ownStart >= dispStart - 1 || height > dispStart + 1 {
                store.setRowHeight(id, height <= natural + 1 ? nil : height)
            }
        }
        resizingId = nil
        resizeStartHeight = nil
        resizeOwnStartHeight = nil
        resizeNaturalHeight = nil
        resizeMoved = false
        liveHeight = nil
    }

    private func ownRow(_ item: CountdownItem, shape: UnevenRoundedRectangle, groupCount: Int, section: [String],
                        dragActions: ListRowDragActions?, syncedHeight: CGFloat? = nil,
                        topHairline: Bool = false, leadingHairline: Bool = false,
                        hairlineLeadingInset: CGFloat = 0) -> some View {
        let ended = item.isEnded(now: now)
        let hidden = store.isHidden(item.id)
        let storedHeight = store.rowHeight(item.id)
        let gridLiveHeight = syncedHeight ?? (resizingId == item.id ? liveHeight : storedHeight)
        return CountdownInteractiveRow(
            item: item,
            now: now,
            hidden: hidden,
            pinned: item.pinned,
            editing: editing,
            useLocalResize: columns == 1 && syncedHeight == nil,
            isPixel: isPixel,
            groupCount: groupCount,
            section: section,
            storedHeight: storedHeight,
            externalHeight: gridLiveHeight,
            isExternalResizing: resizingId != nil,
            activeSwipeId: $activeSwipeId,
            swipeDragDisabled: columns > 1 || countdownReorder.source != nil || resizingId != nil,
            shape: shape,
            topHairline: topHairline,
            leadingHairline: leadingHairline,
            hairlineLeadingInset: hairlineLeadingInset,
            leadingSwipe: ScrollSwipeAction(
                title: item.pinned ? "Unpin" : "Pin",
                systemImage: item.pinned ? "pin.slash.fill" : "pin.fill",
                tint: CountdownPalette.orange
            ) {
                store.togglePin(id: item.id)
            },
            trailingSwipes: [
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
            ],
            dragReorder: countdownReorder,
            enableDrag: true,
            dragActions: dragActions,
            isMovingSource: countdownReorder.source == item.id,
            zoomRoute: CountdownRoute.own(item.id),
            zoom: zoom,
            onOpen: { navigate(.own(item.id)) },
            onEnterEditMode: { enterEditMode() },
            onTogglePin: { withAnimation(Self.editSpring) { store.togglePin(id: item.id) } },
            onToggleHidden: { withAnimation(Self.editSpring) { store.toggleHidden(id: item.id) } },
            onSplitOrMerge: { alone in
                HomeHaptics.tick()
                let starts = alone
                    ? CountdownGroups.merge(item.id, section: section, starts: store.groupStartIds)
                    : CountdownGroups.detach(item.id, section: section, starts: store.groupStartIds)
                withAnimation(Self.editSpring) { store.setGroupStarts(starts) }
            },
            onCommitLocalHeight: { id, targetHeight in
                store.setRowHeight(id, targetHeight)
            },
            onExternalResizeChanged: { id, natural, displayed, translationHeight in
                if resizingId != id {
                    resizeStartHeight = displayed
                    resizeOwnStartHeight = store.rowHeight(id) ?? natural
                    resizeNaturalHeight = natural
                    liveHeight = displayed
                    resizeMoved = false
                    resizingId = id
                    HomeHaptics.tick()
                }
                guard let start = resizeStartHeight else { return }
                if abs(translationHeight) > 2 {
                    resizeMoved = true
                }
                let next = min(max(start + translationHeight, natural), CountdownItemRow.maxHeight)
                if let old = liveHeight, (old > natural) != (next > natural) || (old < CountdownItemRow.maxHeight) != (next < CountdownItemRow.maxHeight) {
                    HomeHaptics.tick()
                }
                liveHeight = next
            },
            onExternalResizeEnded: { finishResizing() },
            background: {
                if isPixel && item.imagePath == nil {
                    Color.clear
                } else {
                    CountdownRowBackground(item: item, ended: ended)
                }
            },
            menu: { ownMenu(item, hidden: hidden).countdownMenuIcons() }
        )
    }

    private func importedRow(_ imp: CountdownImportedItem, shape: UnevenRoundedRectangle, groupCount: Int,
                             section: [String], syncedHeight: CGFloat? = nil,
                             topHairline: Bool = false, leadingHairline: Bool = false,
                             hairlineLeadingInset: CGFloat = 0) -> some View {
        let item = imp.item
        let hidden = store.isHidden(item.id)
        let storedHeight = store.rowHeight(item.id)
        let gridLiveHeight = syncedHeight ?? (resizingId == item.id ? liveHeight : storedHeight)
        return CountdownInteractiveRow(
            item: item,
            now: now,
            hidden: hidden,
            pinned: item.pinned,
            editing: editing,
            useLocalResize: columns == 1 && syncedHeight == nil,
            isPixel: isPixel,
            groupCount: groupCount,
            section: section,
            storedHeight: storedHeight,
            externalHeight: gridLiveHeight,
            isExternalResizing: resizingId != nil,
            activeSwipeId: $activeSwipeId,
            swipeDragDisabled: columns > 1 || countdownReorder.source != nil || resizingId != nil,
            shape: shape,
            topHairline: topHairline,
            leadingHairline: leadingHairline,
            hairlineLeadingInset: hairlineLeadingInset,
            leadingSwipe: ScrollSwipeAction(
                title: item.pinned ? "Unpin" : "Pin",
                systemImage: item.pinned ? "pin.slash.fill" : "pin.fill",
                tint: CountdownPalette.orange
            ) {
                store.toggleImportedPin(id: item.id)
            },
            trailingSwipes: [
                ScrollSwipeAction(
                    title: hidden ? "Unhide" : "Hide",
                    systemImage: hidden ? "eye" : "eye.slash",
                    tint: .indigo
                ) {
                    store.toggleHidden(id: item.id)
                },
            ],
            dragReorder: countdownReorder,
            enableDrag: false,
            dragActions: nil,
            isMovingSource: false,
            zoomRoute: CountdownRoute.imported(item.id),
            zoom: zoom,
            onOpen: { navigate(.imported(item.id)) },
            onEnterEditMode: { enterEditMode() },
            onTogglePin: { withAnimation(Self.editSpring) { store.toggleImportedPin(id: item.id) } },
            onToggleHidden: { withAnimation(Self.editSpring) { store.toggleHidden(id: item.id) } },
            onSplitOrMerge: { alone in
                HomeHaptics.tick()
                let starts = alone
                    ? CountdownGroups.merge(item.id, section: section, starts: store.groupStartIds)
                    : CountdownGroups.detach(item.id, section: section, starts: store.groupStartIds)
                withAnimation(Self.editSpring) { store.setGroupStarts(starts) }
            },
            onCommitLocalHeight: { id, targetHeight in
                store.setRowHeight(id, targetHeight)
            },
            onExternalResizeChanged: { id, natural, displayed, translationHeight in
                if resizingId != id {
                    resizeStartHeight = displayed
                    resizeOwnStartHeight = store.rowHeight(id) ?? natural
                    resizeNaturalHeight = natural
                    liveHeight = displayed
                    resizeMoved = false
                    resizingId = id
                    HomeHaptics.tick()
                }
                guard let start = resizeStartHeight else { return }
                if abs(translationHeight) > 2 {
                    resizeMoved = true
                }
                let next = min(max(start + translationHeight, natural), CountdownItemRow.maxHeight)
                if let old = liveHeight, (old > natural) != (next > natural) || (old < CountdownItemRow.maxHeight) != (next < CountdownItemRow.maxHeight) {
                    HomeHaptics.tick()
                }
                liveHeight = next
            },
            onExternalResizeEnded: { finishResizing() },
            background: {
                if isPixel {
                    Color.clear
                } else {
                    CountdownPalette.rowBackground
                }
            },
            menu: { importedMenu(imp, hidden: hidden).countdownMenuIcons() }
        )
    }

    private enum PosterMenuAction { case add, remove }

    /// Journal notes: "Add to Posters" makes the countdown poster-only; "Remove from Posters" hides an automatic one.
    @ViewBuilder
    private func posterMenuButton(id: String, _ action: PosterMenuAction?) -> some View {
        switch action {
        case .add:
            Button { JournalPosterStore.shared.add(id) } label: {
                Label("Editorial.posterAdd", systemImage: "photo.badge.plus")
            }
        case .remove:
            Button { JournalPosterStore.shared.remove(id) } label: {
                Label("Editorial.posterRemove", systemImage: "photo.slash")
            }
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder
    private func ownMenu(_ item: CountdownItem, hidden: Bool, poster: PosterMenuAction? = nil) -> some View {
        Button { store.togglePin(id: item.id) } label: {
            Label(item.pinned ? "Unpin" : "Pin", systemImage: item.pinned ? "pin.slash" : "pin")
        }
        posterMenuButton(id: item.id, poster)
        Button { editorTarget = CountdownEditorTarget(item: item) } label: {
            Label("Edit", systemImage: "pencil")
        }
        AppMenuShareLink(item: CountdownFormat.shareText(for: item, now: now)) {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        CountdownAddToHomeButton(itemId: item.id)
        Button { store.toggleHidden(id: item.id) } label: {
            Label(hidden ? "Unhide" : "Hide", systemImage: hidden ? "eye" : "eye.slash")
        }
        AppMenuDivider()
        ContextMenuDeleteButton { pendingDelete = item }
    }

    @ViewBuilder
    private func importedMenu(_ imp: CountdownImportedItem, hidden: Bool, poster: PosterMenuAction? = nil) -> some View {
        Button { store.toggleImportedPin(id: imp.id) } label: {
            Label(imp.item.pinned ? "Unpin" : "Pin", systemImage: imp.item.pinned ? "pin.slash" : "pin")
        }
        posterMenuButton(id: imp.id, poster)
        AppMenuShareLink(item: CountdownFormat.shareText(for: imp.item, now: now)) {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        CountdownAddToHomeButton(itemId: imp.id, eventId: imp.eventId)
        Button { store.toggleHidden(id: imp.id) } label: {
            Label(hidden ? "Unhide" : "Hide", systemImage: hidden ? "eye" : "eye.slash")
        }
    }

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

    // MARK: - Toolbar

    /// Android countdown pill: More, Search ("+" is the floating button).
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        AppToolbarItemGroup(placement: .topBarTrailing, showsBackground: !editMode.isEditing) {
            if editMode.isEditing {
                Button("Done") {
                    finishResizing()
                    withAnimation(.easeOut(duration: 0.2)) { editMode = .inactive }
                }
                    .appConfirmationButton()
                    .fontWeight(.semibold)
            } else {
                let canEditList = !isJournal && (!store.items.isEmpty || !sections(now: now).isEmpty)
                if isPixel {
                    AppMenu {
                        optionsMenu
                    } label: {
                        Label("Countdown Options", systemImage: "ellipsis")
                    }
                    .tint(.primary)
                } else {
                    AppMenu {
                        // Native selection: the system keeps one checkmark column, so both titles line up.
                        Picker("List Style", selection: Binding(get: { listStyle }, set: { setListStyle($0) })) {
                            Text("List").tag(CountdownListStyle.list)
                            Text("Journal").tag(CountdownListStyle.journal)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } label: {
                        Label("List Style", systemImage: "paintpalette")
                    }
                    .tint(.primary)
                    // Native UIKit menu so choosing several sources keeps it open (see the type).
                    CountdownOptionsMenuButton(
                        store: store, reminderStore: reminderStore, calendarStore: calendarStore,
                        canEdit: canEditList,
                        importBirthdays: { showingBirthdayImport = true },
                        editCountdowns: { withAnimation(.easeOut(duration: 0.2)) { editMode = .active } },
                        openUtility: { openUtility($0) })
                }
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
            Label("Edit Countdowns", systemImage: "rectangle.and.pencil.and.ellipsis")
        }
        .disabled(store.items.isEmpty && sections(now: now).isEmpty)

        Button {
            store.showHidden.toggle()
        } label: {
            if store.showHidden {
                Label("Hide Hidden Items", systemImage: "eye")
            } else {
                Label("Show Hidden Items", systemImage: "eye.slash")
            }
        }

        AppMenu {
            ForEach(reminderStore.reminderLists) { list in
                CountdownSourceToggle(store: store, title: list.name,
                                      isOn: { $0.isListIncluded(list) },
                                      toggle: { $0.toggleListIncluded(list) })
            }
        } label: {
            let lists = reminderStore.reminderLists
            let shown = lists.filter { store.isListIncluded($0) }.count
            Label {
                Text("Reminder Lists")
                Text("\(shown) of \(lists.count) shown")
            } icon: {
                Image(systemName: "list.bullet")
            }
        }
        AppMenu {
            ForEach(calendarStore.calendars) { calendar in
                CountdownSourceToggle(store: store, title: calendar.name,
                                      isOn: { $0.isCalendarIncluded(calendar) },
                                      toggle: { $0.toggleCalendarIncluded(calendar) })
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
        AppMenuDivider()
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

/// The box around one list of countdown rows: a rounded card, or a raised pixel panel.
/// One source (reminder list / calendar) in the Countdown menu. Choosing it keeps the menu open so several
/// sources can be switched in one go; the user closes the menu. Observes the store so the checkmark
/// updates while the menu stays up.
private struct CountdownSourceToggle: View {
    @ObservedObject var store: CountdownStore
    let title: String
    let isOn: (CountdownStore) -> Bool
    let toggle: (CountdownStore) -> Void
    @Environment(\.pixelMenuPresenter) private var pixelMenu

    var body: some View {
        let button = Button { toggle(store) } label: {
            if isOn(store) {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
        .menuActionDismissBehavior(.disabled)
        // The pixel menu closes after an action unless the row runs it directly.
        if pixelMenu != nil {
            button.buttonStyle(PixelMenuDirectStyle())
        } else {
            button
        }
    }
}

/// One row's piece of the raised pixel list panel: the panel is drawn taller than the row where the list
/// continues and clipped to the row, so the top and bottom edges show only on the first and last row.
private struct CountdownPixelPanelSlice: View {
    let top: Bool
    let bottom: Bool
    /// More than the panel's edge, corner notch and shadow, so none of them shows mid-list.
    private let overhang: CGFloat = 24

    var body: some View {
        Color.clear
            .overlay {
                PixelPanelBackground(style: .raised, shadow: true, shadowOpacity: 0.25)
                    .padding(.top, top ? 0 : -overhang)
                    .padding(.bottom, bottom ? 0 : -overhang)
            }
            .clipped()
            .allowsHitTesting(false)
    }
}

private struct CountdownListCard: ViewModifier {
    let isPixel: Bool
    let cell: CGFloat
    let cornerRadius: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPixel {
            content
                .padding(cell * 2)
                .padding(.bottom, cell)
                .background(PixelPanelBackground(style: .raised, shadow: true, shadowOpacity: 0.25))
        } else {
            content
                .background(CountdownPalette.rowBackground)
                .pixelAwareClip(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

private struct CountdownSectionSlot: Equatable {
    let groupCol: Int
    let groupSpan: Int
    let colInGroup: Int
    let isFullGroup: Bool
    let y: CGFloat
    let height: CGFloat

    static let zero = CountdownSectionSlot(
        groupCol: 0, groupSpan: 1, colInGroup: 0, isFullGroup: false, y: 0, height: 0
    )
}

private struct CountdownSectionSlotKey: LayoutValueKey {
    static let defaultValue = CountdownSectionSlot.zero
}

private struct CountdownSectionGridLayout: Layout {
    let columns: Int
    let gap: CGFloat
    let totalHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard columns > 0 else { return }
        let colWidth = max(0, (bounds.width - gap * CGFloat(max(0, columns - 1))) / CGFloat(columns))
        for subview in subviews {
            let slot = subview[CountdownSectionSlotKey.self]
            let span = max(1, min(slot.groupSpan, columns))
            let groupLeft = bounds.minX + CGFloat(slot.groupCol) * (colWidth + gap)
            let groupWidth = colWidth * CGFloat(span) + gap * CGFloat(max(0, span - 1))
            let x: CGFloat
            let width: CGFloat
            if slot.isFullGroup || span == 1 {
                x = groupLeft
                width = groupWidth
            } else {
                let cellWidth = groupWidth / CGFloat(span)
                let x0 = groupLeft + CGFloat(slot.colInGroup) * cellWidth
                let x1 = groupLeft + CGFloat(slot.colInGroup + 1) * cellWidth
                x = x0
                width = max(0, x1 - x0)
            }
            subview.place(
                at: CGPoint(x: x, y: bounds.minY + slot.y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: slot.height)
            )
        }
    }
}

private struct CountdownInteractiveRow<Background: View, MenuContent: View>: View {
    let item: CountdownItem
    let now: Date
    let hidden: Bool
    let pinned: Bool
    let editing: Bool
    let useLocalResize: Bool
    let isPixel: Bool
    let groupCount: Int
    let section: [String]
    let storedHeight: CGFloat?
    let externalHeight: CGFloat?
    let isExternalResizing: Bool
    @Binding var activeSwipeId: String?
    let swipeDragDisabled: Bool
    let shape: UnevenRoundedRectangle
    let topHairline: Bool
    let leadingHairline: Bool
    let hairlineLeadingInset: CGFloat
    let leadingSwipe: ScrollSwipeAction
    let trailingSwipes: [ScrollSwipeAction]
    let dragReorder: ListRowReorder
    let enableDrag: Bool
    let dragActions: ListRowDragActions?
    let isMovingSource: Bool
    let zoomRoute: CountdownRoute
    let zoom: Namespace.ID
    let onOpen: () -> Void
    let onEnterEditMode: () -> Void
    let onTogglePin: () -> Void
    let onToggleHidden: () -> Void
    let onSplitOrMerge: (Bool) -> Void
    let onCommitLocalHeight: (String, CGFloat?) -> Void
    let onExternalResizeChanged: (String, CGFloat, CGFloat, CGFloat) -> Void
    let onExternalResizeEnded: () -> Void
    @ViewBuilder let background: () -> Background
    @ViewBuilder let menu: () -> MenuContent

    @State private var localLiveHeight: CGFloat?
    @State private var localResizeStartHeight: CGFloat?
    @State private var localResizeMoved = false

    private var isResizingLocally: Bool { localLiveHeight != nil }
    private var effectiveHeight: CGFloat? { useLocalResize ? (localLiveHeight ?? storedHeight) : externalHeight }
    private var displayedHeight: CGFloat { effectiveHeight ?? CountdownItemRow.height(for: item) }

    var body: some View {
        ScrollSwipeRow(
            rowId: item.id,
            activeId: $activeSwipeId,
            dragDisabled: swipeDragDisabled || isResizingLocally,
            leading: leadingSwipe,
            trailing: trailingSwipes
        ) {
            rowContent
                .listRowDrag(dragReorder, id: item.id, actions: dragActions, enabled: enableDrag)
        }
        .overlay(alignment: .top) {
            if topHairline {
                Color(uiColor: .separator)
                    .opacity(0.55)
                    .frame(height: 0.5)
                    .padding(.leading, hairlineLeadingInset)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .leading) {
            if leadingHairline {
                Color(uiColor: .separator)
                    .opacity(0.55)
                    .frame(width: 0.5)
                    .allowsHitTesting(false)
            }
        }
        .pixelAwareClip(shape)
        .zoomSource(id: zoomRoute, in: zoom, shape: shape)
        .opacity(isMovingSource ? 0 : 1)
        .contentShape(.contextMenuPreview, shape)
        .appContextMenu(isEnabled: editing && !isExternalResizing && !isResizingLocally) { menu() }
    }

    private var rowContent: some View {
        CountdownItemRow(item: item, now: now, height: effectiveHeight)
            // Keeps the number clear of the height handle while editing.
            .padding(.trailing, editing ? 30 : 0)
            .opacity(hidden ? 0.5 : 1)
            .background(background())
            .contentShape(Rectangle())
            .onTapGesture {
                if activeSwipeId != nil {
                    activeSwipeId = nil
                } else if !editing {
                    onOpen()
                }
            }
            // Rows that cannot be dragged (calendar / reminder rows) enter edit mode here; draggable rows
            // enter it when the drag lifts them.
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.4).onEnded { _ in onEnterEditMode() },
                including: editing ? .subviews : .all
            )
            .overlay {
                if editing {
                    rowEditControls
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: editing)
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: Text("Edit")) { onEnterEditMode() }
    }

    private var rowEditControls: some View {
        let alone = groupCount == 1
        return ZStack {
            HStack(spacing: 4) {
                editButton(pinned ? "pin.slash.fill" : "pin.fill", pinned ? "Unpin" : "Pin", action: onTogglePin)
                editButton(hidden ? "eye" : "eye.slash", hidden ? "Unhide" : "Hide", action: onToggleHidden)
                if !alone || section.count > 1 {
                    editButton(alone ? "rectangle.stack" : "square.split.1x2",
                               alone ? "Merge into List" : "Detach from List") {
                        onSplitOrMerge(alone)
                    }
                }
                AppMenu {
                    menu()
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

            heightHandle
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

    private var heightHandle: some View {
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
                        if useLocalResize {
                            if localResizeStartHeight == nil {
                                let start = displayedHeight
                                localResizeStartHeight = start
                                localLiveHeight = start
                                localResizeMoved = false
                                HomeHaptics.tick()
                            }
                            guard let start = localResizeStartHeight else { return }
                            if abs(value.translation.height) > 2 {
                                localResizeMoved = true
                            }
                            let next = min(max(start + value.translation.height, natural), CountdownItemRow.maxHeight)
                            if let old = localLiveHeight,
                               (old > natural) != (next > natural) || (old < CountdownItemRow.maxHeight) != (next < CountdownItemRow.maxHeight) {
                                HomeHaptics.tick()
                            }
                            localLiveHeight = next
                        } else {
                            onExternalResizeChanged(item.id, natural, displayedHeight, value.translation.height)
                        }
                    }
                    .onEnded { _ in
                        if useLocalResize {
                            if let height = localLiveHeight, let start = localResizeStartHeight, localResizeMoved {
                                let natural = CountdownItemRow.height(for: item)
                                let ownStart = storedHeight ?? natural
                                if ownStart >= start - 1 || height > start + 1 {
                                    onCommitLocalHeight(item.id, height <= natural + 1 ? nil : height)
                                }
                            }
                            localLiveHeight = nil
                            localResizeStartHeight = nil
                            localResizeMoved = false
                        } else {
                            onExternalResizeEnded()
                        }
                    }
            )
            .accessibilityLabel(Text("Resize"))
    }
}

// The photo can be taller than the paper. Exclude the empty space around both from the lift.
private struct JournalNotePreviewShape: Shape {
    typealias Metrics = CountdownJournalMetrics
    let paperHeight: CGFloat
    let overTop: CGFloat
    let overEnd: CGFloat
    let pinned: Bool
    let rtl: Bool

    func path(in rect: CGRect) -> Path {
        let paper = CGRect(x: rect.minX + (rtl ? overEnd : 0), y: rect.minY + overTop,
                           width: rect.width - overEnd,
                           height: paperHeight > 0 ? paperHeight : rect.height - overTop)
        var outline = Metrics.noteShape.path(in: paper)
        if overEnd > 0 {
            let size = Metrics.printSize
            let offset = Metrics.printOffset
            let photo = CGRect(x: rtl ? paper.minX - offset.width : paper.maxX - size.width + offset.width,
                               y: paper.minY + offset.height, width: size.width, height: size.height)
            outline = outline.union(RoundedRectangle(cornerRadius: 1).rotation(Metrics.printAngle).path(in: photo))
        }
        if pinned {
            let size = Metrics.tapeSize
            let tape = CGRect(x: paper.midX - size.width / 2, y: paper.minY + Metrics.tapeY,
                              width: size.width, height: size.height)
            outline = outline.union(RoundedRectangle(cornerRadius: 2).rotation(Metrics.tapeAngle).path(in: tape))
        }
        return outline
    }
}

private struct JournalNoteRowView<MenuContent: View>: View {
    let item: CountdownItem
    let index: Int
    let now: Date
    let spaceAbove: CGFloat
    let hidden: Bool
    let zoom: CountdownJournalZoomController
    let focusedJournalNoteId: AccessibilityFocusState<String?>.Binding
    let onOpen: () -> Void
    @ViewBuilder let menu: () -> MenuContent

    @Environment(\.layoutDirection) private var layoutDirection
    @State private var paperHeight: CGFloat = 0

    var body: some View {
        let slot = ((index % CountdownJournalMetrics.tilts.count) + CountdownJournalMetrics.tilts.count) % CountdownJournalMetrics.tilts.count
        let hasCover = (CountdownCoverStore.cachedImage(for: item.imagePath, maxPixel: 300)
            ?? CountdownCoverStore.image(for: item.imagePath, maxPixel: 300)) != nil
        let overTop = hasCover
            ? CountdownJournalMetrics.printOverTop
            : (item.pinned ? CountdownJournalMetrics.tapeOverTop : 0)
        let overEnd = hasCover ? CountdownJournalMetrics.printOverEnd : 0
        let tilt = CountdownJournalMetrics.tilt(for: slot)

        CountdownJournalNote(item: item, index: index, now: now, spaceAbove: spaceAbove,
                             onPaperHeight: { paperHeight = $0 })
            .opacity(hidden ? 0.5 : 1)
            .background {
                GeometryReader { geo in
                    let frame = geo.frame(in: .named("countdownJournalHost"))
                    Color.clear
                        .onAppear {
                            zoom.recordSourceFrame(id: item.id, frame: frame, layoutSize: geo.size)
                        }
                        .onChange(of: frame) { _, newFrame in
                            zoom.recordSourceFrame(id: item.id, frame: newFrame, layoutSize: geo.size)
                        }
                        .onChange(of: geo.size) { _, newSize in
                            zoom.recordSourceFrame(id: item.id, frame: frame, layoutSize: newSize)
                        }
                }
            }
            .onDisappear { zoom.removeSourceFrame(id: item.id) }
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .accessibilityFocused(focusedJournalNoteId, equals: item.id)
            .contentShape(.contextMenuPreview, JournalNotePreviewShape(
                paperHeight: paperHeight, overTop: overTop, overEnd: overEnd,
                pinned: item.pinned, rtl: layoutDirection == .rightToLeft
            ))
            .contextMenu { menu() }
            .rotationEffect(.degrees(tilt))
            .opacity(zoom.hiddenSourceId == item.id ? 0 : 1)
            .padding(.top, max(0, 10 + spaceAbove - overTop))
            .padding(.bottom, 10)
            .padding(.leading, CountdownJournalMetrics.startInsets[slot])
            .padding(.trailing, max(0, CountdownJournalMetrics.endInsets[slot] - overEnd))
    }
}

private extension View {
    func countdownMenuIcons() -> some View {
        symbolRenderingMode(.monochrome)
            .foregroundStyle(.primary)
            .tint(.primary)
    }
}

#Preview {
    CountdownRootView()
        .environmentObject(CountdownStore())
        .environmentObject(ReminderStore())
        .environmentObject(CalendarStore(preview: false))
        .environmentObject(TimerStore())
}
