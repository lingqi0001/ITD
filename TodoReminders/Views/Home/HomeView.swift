import SwiftUI

/// Root screen: smart list grid, "My Lists", search, and the bottom New Reminder / Add List bar.
struct HomeView: View {
    @EnvironmentObject private var store: ReminderStore
    @ObservedObject private var cloudRegion = CloudServiceRegion.shared
    @Environment(\.locale) private var locale
    @Environment(\.appSkin) private var appSkin
    @Environment(\.pixelPalette) private var pixelPalette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openAppUtility) private var openUtility
    @Environment(\.isPixel) private var isPixel
    @Environment(\.displayScale) private var displayScale
    @State private var expandedGroups: Set<String> = []

    @State private var path: [HomeRoute] = []
    @State private var searchText = ""
    @State private var searchPresented = false
    @State private var sheet: HomeSheet?
    @State private var pendingDelete: ReminderList?
    @State private var pendingGroupDelete: ReminderList?
    @State private var showNewGroup = false
    @State private var groupName = ""
    @State private var isEditingLists = false
    @StateObject private var editReorder = ListRowReorder(liveIndentOverlay: true, indentOffset: 12)
    @StateObject private var homeReorder = ListRowReorder(liveIndentOverlay: true, indentOffset: 16)
    @State private var activeSwipeId: String? = nil
    @State private var newGroupMembers: [String] = []
    @State private var homeWidth: CGFloat = 390
    @AppStorage("home.tagsExpanded") private var tagsExpanded = true
    @AppStorage(HomeCardSizeStore.defaultsKey) private var cardSizesRaw = ""
    @AppStorage(HomeCardAnchorStore.defaultsKey) private var cardAnchorsRaw = ""
    @AppStorage(HomeCardAnchorStore.hiddenKey) private var hiddenSmartRaw = ""
    @AppStorage(HomeWidgetStore.defaultsKey) private var widgetsRaw = ""
    // Unobserved references: TimerStore republishes 60 times a second while a timer runs, and observing it here
    // redrew the whole home page (grid, widgets, open widget gallery) on every frame. Home only calls actions on
    // these stores; the widgets observe what they draw themselves.
    @Environment(\.countdownStoreRef) private var countdownStore
    @Environment(\.timerStoreRef) private var timerStore
    @Environment(\.appChrome) private var chrome
    @Namespace private var widgetZoom
    @State private var showWidgetGallery = false
    @State private var previewPreset: TimerPreset?
    @State private var presetEdit: TimerPresetRequest?
    @StateObject private var adjust = HomeAdjustModel()
    @State private var showDiscardAdjust = false
    @State private var gridWidth: CGFloat = 358
    @State private var pressedCardId: String?
    /// One widget data builder for the home grid and the add-widget sheet (the sheet reuses what is built).
    @State private var widgetDataBuilder = HomeWidgetDataBuilder()
    /// The touch that entered adjust mode is still down: it only lifts / drags the card and never opens the card
    /// menu (Android). Cleared between touches, so the menu is already in place before the next touch begins.
    @State private var holdEnteringAdjust = false
    /// Finger is on a resize handle. A GestureState resets by itself when the touch is cancelled (e.g. taken by
    /// the page scroll view), where a drag's `onEnded` never runs and left the old start size behind: the next
    /// press then resized from a stale size (wrong direction, "only once", stuck at the largest / smallest).
    @GestureState private var resizeTouching = false
    /// Start location of the resize drag in progress, to tell a new press from the same one.
    @State private var resizeOrigin: CGPoint?
    @State private var settlingCardId: String?
    @State private var settlingToken = 0
    /// True while a card's long-press has fired and the finger is still down; resets itself even when the
    /// gesture is cancelled, so it can safely lock page scrolling.
    /// True from a card's hold until its touch ends (the UIKit surface always reports the end, even on cancel).
    @State private var cardHeld = false
    /// True while the resize handle is pressed (the UIKit handle always reports the end, even on cancel).
    @State private var resizing = false
    @State private var resizeStart: HomeCardSize?
    @AppStorage("home.sidebarMode") private var sidebarMode = false
    @Environment(\.appUtilityDestination) private var utilityDestination
    @State private var effectiveSidebarMode = UserDefaults.standard.bool(forKey: "home.sidebarMode")

    /// Set when this home page is a sidebar (the iPad app sidebar or the sidebar-home column, as on
    /// Android): it looks the same as the ordinary home, but list taps open in the content column.
    var sidebarOpen: ((HomeRoute) -> Void)? = nil
    /// False when an enclosing NavigationSplitView column already supplies the navigation bar.
    var ownsNavigationStack = true
    /// Shared with the window-level presenter; timer shortcut previews keep their local namespace.
    private let sidebarWidgetZoom: Namespace.ID?
    private var inSidebar: Bool { sidebarOpen != nil }

    init(
        sidebarOpen: ((HomeRoute) -> Void)? = nil,
        ownsNavigationStack: Bool = true,
        sidebarWidgetZoom: Namespace.ID? = nil
    ) {
        self.sidebarOpen = sidebarOpen
        self.ownsNavigationStack = ownsNavigationStack
        self.sidebarWidgetZoom = sidebarWidgetZoom
    }

    private enum HomeSheet: Identifiable {
        case newReminder
        case editReminder(String)
        case newList
        case listInfo(String)
        case templates
        case tags
        case smartListEditor(String?)
        case smartListSettings
        case navigation
        case tag(String)

        var id: String {
            switch self {
            case .newReminder: "new-reminder"
            case .editReminder(let id): "edit-reminder-\(id)"
            case .newList: "new-list"
            case .listInfo(let id): "list-info-\(id)"
            case .templates: "templates"
            case .tags: "tags"
            case .smartListEditor(let id): "smart-editor-\(id ?? "new")"
            case .smartListSettings: "smart-list-settings"
            case .navigation: "navigation"
            case .tag(let tag): "tag-\(tag)"
            }
        }
    }

    private var gridColumns: [GridItem] {
        if inSidebar {
            return Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)
        }
        let count = homeWidth < 320 ? 1 : (homeWidth < 540 ? 2 : 3)
        return Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
    }

    private var userLists: [ReminderList] { store.lists.filter { !$0.isGroup } }
    private var pinnedLists: [ReminderList] {
        store.pinnedListIds.compactMap { id in userLists.first { $0.id == id } }
    }
    /// Pinned as a home card. While adjusting, the draft decides, so a list unpinned there shows up in
    /// My Lists right away (Android parity) instead of after Done.
    private func togglePinnedOnHome(_ listId: String) {
        guard adjust.active else { store.togglePinned(listId); return }
        let id = "pinned:" + listId
        withAnimation(Self.cardSpring) {
            if adjust.order.contains(id) { adjust.moveToMyLists(id) } else { adjust.restore(id) }
        }
    }

    private func isPinnedOnHome(_ listId: String) -> Bool {
        adjust.active ? adjust.order.contains("pinned:" + listId) : store.pinnedListIds.contains(listId)
    }
    private var groups: [ReminderList] { store.lists.filter(\.isGroup) }
    private var ungroupedLists: [ReminderList] {
        let groupIds = Set(groups.map(\.id))
        return userLists.filter { list in
            guard !isPinnedOnHome(list.id) else { return false }
            guard let parent = list.parentGroupId else { return true }
            return !groupIds.contains(parent)
        }
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        let _ = DiagLog.shared.count("HomeView.body")
        Group {
            if inSidebar {
                sidebarHome
            } else if effectiveSidebarMode || horizontalSizeClass == .regular {
                SidebarHomeView()
            } else {
                standardHome
            }
        }
        .onChange(of: sidebarMode) { _, enabled in
            if utilityDestination.wrappedValue == nil { effectiveSidebarMode = enabled }
        }
        .onChange(of: utilityDestination.wrappedValue) { _, destination in
            if destination == nil { effectiveSidebarMode = sidebarMode }
        }
        .alert("New Group", isPresented: $showNewGroup) {
            TextField("Group Name", text: $groupName)
            Button("Cancel", role: .cancel) { groupName = ""; newGroupMembers = [] }
            Button("Add") {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                    if newGroupMembers.isEmpty {
                        store.addGroup(name: groupName)
                    } else if let createdId = store.createHomeGroup(name: groupName, listIds: newGroupMembers) {
                        expandedGroups.insert(createdId)
                    }
                }
                groupName = ""; newGroupMembers = []
            }
        }
    }

    /// The home page itself, shared by the phone home and both sidebars.
    private var homeRoot: some View {
        ZStack {
            if isSearching {
                HomeSearchResults(query: searchText) { reminderId in
                    sheet = .editReminder(reminderId)
                }
            } else {
                homeList
            }

}
        .scrollContentBackground(.hidden)
        .background {
            if isPixel {
                HomePixelTrack()
            } else {
                (colorScheme == .dark ? Color.black : Color(argb: 0xFFF2F1F6))
                    .ignoresSafeArea()
            }
        }
        .background {
            GeometryReader { geometry in
                Color.clear.onAppear { homeWidth = geometry.size.width }
                    .onChange(of: geometry.size.width) { _, width in homeWidth = width }
            }
        }
        .navigationTitle("Lists")
        .navigationBarTitleDisplayMode(.inline)
        // Android: search opens a bar at the bottom of the screen, not under the title.
        .bottomSearchBar(isPresented: $searchPresented, text: $searchText)
        .toolbar { toolbarContent }
        .sheet(isPresented: $showWidgetGallery, onDismiss: { DiagLog.shared.log("sheet dismissed"); DiagLog.shared.extend(20) }) {
            Group {
                let _ = DiagLog.shared.count("HomeView.sheetContent")
                HomeWidgetDataProvider(addedIds: Set(gridIds), shared: widgetDataBuilder) {
                    HomeWidgetGallerySheet(
                        // The home grid's own cell width (already measured): the sheet never measures itself.
                        cellWidth: max(40, (gridWidth - 24) / 4),
                        onAdd: { addWidget($0) },
                        onAddEvent: { eventId in
                            DiagLog.shared.log("HomeView.sheet.onAddEvent eventId=\(eventId)")
                            countdownStore?.pinEvent(eventId)
                            addWidget(homeEventCountdownWidgetId(eventId))
                        }
                    )
                }
            }
            .appStores()
        }
        .fullScreenCover(item: $previewPreset) { preset in
            TimerPresetPreview(
                preset: preset,
                palette: preset.paletteId.map { TimerPalettes.palette(id: $0) } ?? (timerStore?.palette ?? TimerPalettes.palette(id: nil)),
                onStart: {
                    previewPreset = nil
                    var started = preset
                    started.startsImmediately = true
                    timerStore?.openPreset(started)
                    chrome?.select(.timer)
                },
                onEdit: {
                    previewPreset = nil
                    presetEdit = TimerPresetRequest(preset: preset, isNew: false)
                },
                onClose: { previewPreset = nil }
            )
            // Grows out of the shortcut widget and shrinks back into it (iOS 18 zoom), like the countdowns.
            .zoomDestination(id: HomeWidgetKind.timerShortcut.id(preset.id), in: widgetZoom)
            .appStores()
        }
        // Already saved by HomeWidgetBridge; an open adjust draft takes it too so Done keeps it.
        .sheet(item: $presetEdit) { req in
            TimerPresetEditor(
                original: req.preset, isNew: req.isNew,
                onSave: { timerStore?.savePreset($0) },
                onDelete: { timerStore?.deletePreset(req.preset) }
            )
            .appStores()
        }
        .onReceive(NotificationCenter.default.publisher(for: .homeWidgetAdd)) { note in
            if adjust.active, let id = note.object as? String {
                withAnimation(Self.cardSpring) { adjust.addWidget(id) }
            }
        }
    }

    /// Sidebar home: the same page, without the tab's stack, "+", depth or pop-to-root hooks (those
    /// belong to the content column). Utilities open in the content column's stack.
    @ViewBuilder
    private var sidebarHome: some View {
        Group {
            if ownsNavigationStack {
                NavigationStack { homeRoot }
            } else {
                homeRoot
            }
        }
        .chromeSuppressed(.reminders, "home-search", searchPresented || isSearching)
        .chromeSuppressed(.reminders, "edit-lists", isEditingLists)
        .sheet(item: $sheet) { sheet in
            sheetContent(sheet)
                .environmentObject(store)
                .appStores()
        }
    }

    private func open(_ route: HomeRoute) {
        if let sidebarOpen { sidebarOpen(route) } else { path.append(route) }
    }

    private var standardHome: some View {
        NavigationStack(path: $path) {
            homeRoot
            .appUtilityNavigation()
            .chromeAddAction(.reminders, id: "home", enabled: !store.reminderLists.isEmpty, rootOnly: true) {
                sheet = .newReminder
            }
            .navigationDestination(for: HomeRoute.self) { route in
                Group {
                    switch route {
                    case .list(let id):
                        if store.list(id: id)?.isSmartList == true {
                            CustomSmartListView(listId: id)
                        } else {
                            ListDetailView(listId: id)
                        }
                    case .smart(let kind): SmartListDetailView(kind: kind)
                    case .group(let id): SidebarGroupView(groupId: id) { path.append(.list($0)) }
                    case .recentlyDeleted: RecentlyDeletedView()
                    case .widget(let widgetRoute):
                        HomeWidgetDestination(route: widgetRoute)
                            .zoomDestination(id: widgetRoute.widgetId, in: widgetZoom)
                    }
                }
                .restoreTabBarOnInteractivePop(.reminders)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openHomeRoute)) { note in
            if let route = note.object as? HomeRoute { path = [route] }
        }
        .chromeDepth(.reminders, path.count)
        .chromeSuppressed(.reminders, "home-search", searchPresented || isSearching)
        .chromeSuppressed(.reminders, "edit-lists", isEditingLists)
        .onChromePopToRoot(.reminders) { path.removeAll() }
        .sheet(item: $sheet) { sheet in
            sheetContent(sheet)
                .environmentObject(store)
                .appStores()
        }
    }

    // MARK: - Home content

    private var cardSizes: [String: HomeCardSize] { HomeCardSizeStore.decode(cardSizesRaw) }
    private var cardAnchors: [String: HomeGridCell] { HomeCardAnchorStore.decode(cardAnchorsRaw) }
    private var hiddenSmartIds: [String] { HomeCardAnchorStore.decodeHidden(hiddenSmartRaw) }

    private func cardSize(_ id: String) -> HomeCardSize { cardSizes[id] ?? homeCardDefaultSize(id) }

    /// Widgets on this device's home grid (per device, never synced).
    private var widgetIds: [String] { HomeWidgetStore.decode(widgetsRaw) }

    /// Android CardSpring / card size spring: stiffness 380, damping ratio ~0.84 (response = 2π/√380 ≈ 0.32 s).
    static let cardSpring = Animation.spring(response: 0.32, dampingFraction: 0.84)
    /// Android cardLift spring: stiffness Medium (1500), damping ratio 0.7 (response = 2π/√1500 ≈ 0.17 s).
    static let liftSpring = Animation.spring(response: 0.17, dampingFraction: 0.7)

    /// Cards on the grid as saved: visible smart lists that are not hidden, then pinned lists, in stored order.
    private var committedGridIds: [String] {
        let hidden = Set(hiddenSmartIds)
        return store.orderedHomeCardIds.filter { id in
            if let kind = SmartListKind(rawValue: id) { return store.isSmartListVisible(kind) && !hidden.contains(id) }
            return id.hasPrefix("pinned:") && store.list(id: String(id.dropFirst(7))) != nil
        } + widgetIds
    }

    private var gridIds: [String] { adjust.active ? adjust.order : committedGridIds }

    private func gridSize(_ id: String) -> HomeCardSize { adjust.active ? adjust.size(id) : cardSize(id) }

    // MARK: Adjust mode (long-press a card): Cancel / Done, corner buttons, drag to move, handle to resize.

    private func beginAdjust() {
        if !DiagLog.shared.isActive {
            DiagLog.shared.begin("Adjust Home Cards", seconds: 180)
        } else {
            DiagLog.shared.extend(60)
        }
        adjust.begin(ids: committedGridIds, sizes: cardSizes, anchors: cardAnchors, hidden: hiddenSmartIds)
        DiagLog.shared.log("adjust.begin cards=\(adjust.order.count)")
    }

    private func commitAdjust() {
        DiagLog.shared.log("HomeView.commitAdjust cards=\(adjust.order.count) dirty=\(adjust.dirty)")
        let finalOrder = rowMajor(adjust.anchors)
        widgetsRaw = HomeWidgetStore.encode(finalOrder.filter(isHomeWidgetId))
        let order = finalOrder.filter { id in
            !isHomeWidgetId(id) && (SmartListKind(rawValue: id) != nil || store.list(id: String(id.dropFirst(7))) != nil)
        }
        for kind in SmartListKind.defaultOrder {
            let visible = order.contains(kind.rawValue)
            if store.isSmartListVisible(kind) != visible { store.setSmartListVisible(kind, visible: visible) }
        }
        for listId in Array(store.pinnedListIds) where !order.contains("pinned:" + listId) {
            store.unpinHomeList(listId)
        }
        for id in order where id.hasPrefix("pinned:") && !store.pinnedListIds.contains(String(id.dropFirst(7))) {
            store.pinHomeList(String(id.dropFirst(7)))
        }
        store.reorderSmartLists(order + store.orderedHomeCardIds.filter { !order.contains($0) })
        cardSizesRaw = HomeCardSizeStore.encode(adjust.sizes)
        cardAnchorsRaw = HomeCardAnchorStore.encode(adjust.anchors)
        hiddenSmartRaw = HomeCardAnchorStore.encodeHidden(adjust.hidden)
        withAnimation(Self.cardSpring) { adjust.end() }
    }

    private func cancelAdjust() {
        DiagLog.shared.log("HomeView.cancelAdjust dirty=\(adjust.dirty)")
        if adjust.dirty { showDiscardAdjust = true } else { withAnimation(Self.cardSpring) { adjust.end() } }
    }

    private func openCard(_ id: String) {
        if isHomeWidgetId(id) { openWidget(id); return }
        if let kind = SmartListKind(rawValue: id) { open(.smart(kind)) }
        else if id.hasPrefix("pinned:") { open(.list(String(id.dropFirst(7)))) }
    }

    private var homeCardGrid: some View {
        let _ = DiagLog.shared.count("HomeView.cardGrid")
        let ids = gridIds
        let spacing: CGFloat = 8, rowH: CGFloat = 80
        let unit = max(0, (gridWidth - spacing * 3) / 4)
        let cells = DiagLog.shared.measure("HomeView.layoutHomeCards", "ids=\(ids.count)") {
            layoutHomeCards(ids, size: gridSize, anchors: adjust.active ? adjust.anchors : cardAnchors)
        }
        let rows = ids.map { (cells[$0]?.row ?? 0) + gridSize($0).h }.max() ?? 0
        let height = rows == 0 ? 0 : CGFloat(rows) * rowH + CGFloat(rows - 1) * spacing
        return HomeWidgetDataProvider(addedIds: Set(ids), shared: widgetDataBuilder) { VStack(alignment: .leading, spacing: 14) {
            // Every card is placed by its top-left corner at an explicit rect, so a resize grows only the right
            // and bottom edges and a move slides the whole card (Android parity).
            HomeCardCanvasLayout(height: height) {
                ForEach(ids, id: \.self) { id in
                    let size = gridSize(id)
                    let cell = cells[id] ?? HomeGridCell(col: 0, row: 0)
                    let frame = CGRect(
                        x: CGFloat(cell.col) * (unit + spacing),
                        y: CGFloat(cell.row) * (rowH + spacing),
                        width: unit * CGFloat(size.w) + spacing * CGFloat(size.w - 1),
                        height: rowH * CGFloat(size.h) + spacing * CGFloat(size.h - 1)
                    )
                    homeCard(id, size: size, frame: frame, unit: unit, rowH: rowH, spacing: spacing, rows: rows)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .coordinateSpace(name: "homeGrid")
            .background {
                GeometryReader { geometry in
                    Color.clear
                        .onAppear { gridWidth = geometry.size.width }
                        .onChange(of: geometry.size.width) { _, width in gridWidth = width }
                }
            }

            if adjust.active {
                addWidgetButton.transition(.opacity.combined(with: .move(edge: .top)))
            }

            if adjust.active && !adjust.hidden.isEmpty {
                hiddenTray.transition(.opacity.combined(with: .move(edge: .top)))
            }
        } }
        .environment(\.locale, locale)
        .environment(\.colorScheme, colorScheme)
        .environment(\.appSkin, appSkin)
        .environment(\.pixelPalette, pixelPalette)
    }

    @ViewBuilder
    private func homeCardFace(_ id: String, size: HomeCardSize) -> some View {
        if isHomeWidgetId(id) {
            HomeWidgetContent(id: id, size: size)
        } else if let kind = SmartListKind(rawValue: id) {
            SmartListCardFace(
                kind: kind,
                count: store.count(for: kind),
                size: size,
                previews: size.w >= 3 || size.h == 2 ? store.reminders(for: kind).prefix(3).map { HomeCardPreview($0.reminder) } : []
            )
        } else if id.hasPrefix("pinned:"), let list = store.list(id: String(id.dropFirst(7))) {
            let palette = HomeCardPalette.forList(list.colorArgb)
            HomeCardBody(
                title: Text(list.name),
                count: list.isSmartList ? store.customSmartReminders(for: list).count : list.incompleteCount,
                size: size,
                previews: list.isSmartList || (size.w < 3 && size.h == 1) ? [] : list.reminders.filter { !$0.completed }.prefix(3).map { HomeCardPreview($0) },
                isLight: palette.isLight
            ) {
                ListGlyph(systemName: list.icon, size: 26, fontSize: 25).frame(width: 28, height: 28)
            }
            .background { HomeCardGradient(colors: palette.colors, centerX: palette.centerX) }
            .pixelAwareClip(RoundedRectangle(cornerRadius: isPixel ? 0 : 16, style: .continuous))
        }
    }

    private func homeCard(_ id: String, size: HomeCardSize, frame: CGRect, unit: CGFloat, rowH: CGFloat, spacing: CGFloat, rows: Int) -> some View {
        let dragging = adjust.dragId == id
        let origin = dragging
            ? CGPoint(x: adjust.dragOrigin.x + adjust.dragTranslation.width, y: adjust.dragOrigin.y + adjust.dragTranslation.height)
            : frame.origin
        let shape = RoundedRectangle(cornerRadius: isPixel ? 0 : 16, style: .continuous)
        // Resize like Android: the card's width / height animate frame by frame (HomeCardAnimatedFrame) and the
        // face is laid out at the in-between size on every frame, growing from its top-left corner. The face's
        // own changes (a size switching it to another layout) apply at once, so nothing cross-fades.
        return homeCardFace(id, size: size)
            .transaction {
                $0.animation = nil
                $0.disablesAnimations = true
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .modifier(HomeCardAnimatedFrame(width: frame.width, height: frame.height))
            .clipShape(shape)
            .modifier(HomeWidgetZoomSource(key: homeWidgetZoomKey(id), namespace: widgetZoomNamespace(for: id), cornerRadius: isPixel ? 0 : 16))
            .contentShape(shape)
            .overlay {
                HomeCardTouchSurface(
                    cardId: id,
                    isEditing: adjust.active,
                    allowsEditingGestures: adjust.active && !holdEnteringAdjust && adjust.dragId == nil && !resizing,
                    onTap: { if !adjust.active { openCard(id) } },
                    onHold: { cardHold(id) },
                    onDrag: { cardDrag(id, translation: $0, frame: frame, unit: unit, rowH: rowH, spacing: spacing, rows: rows) },
                    onEnd: { cardRelease(id) }
                )
            }
            .contentShape(.contextMenuPreview, shape)
            // On a Mac a right click outside adjust mode offers to enter it (iPhone / iPad use a long press).
            .appContextMenu(isEnabled: (SystemSettingsLink.runsOnMac && !adjust.active)
                            || (adjust.active && !holdEnteringAdjust && adjust.dragId == nil && !resizing)) {
                if adjust.active && !holdEnteringAdjust && adjust.dragId == nil && !resizing {
                    cardNativeMenuItems(id)
                } else if SystemSettingsLink.runsOnMac && !adjust.active {
                    Button {
                        withAnimation(Self.cardSpring) { beginAdjust() }
                    } label: {
                        Label("Edit Home Cards", systemImage: "pencil")
                    }
                }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if !adjust.active { openCard(id) } }
            .overlay {
                ZStack {
                    if adjust.active && !dragging {
                        cornerControls(id, size: size, unit: unit, rowH: rowH, spacing: spacing)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                }
                .animation(Self.liftSpring, value: dragging)
            }
            .scaleEffect(dragging ? 1.04 : 1)
            .shadow(color: .black.opacity(dragging ? 0.22 : 0), radius: dragging ? 14 : 0, y: dragging ? 6 : 0)
            .animation(Self.liftSpring, value: dragging)
            .layoutValue(key: HomeCardRectKey.self, value: CGRect(origin: origin, size: frame.size))
            // Above the other cards while held or dragged, and keep settling cards above resting ones during drop.
            .zIndex(dragging || pressedCardId == id ? 3 : (settlingCardId == id ? 2 : (adjust.active ? 1 : 0)))
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: Text("Edit Home Cards")) { withAnimation(Self.cardSpring) { beginAdjust() } }
    }

    /// Hold fired (finger still for the hold time): lift the card; from normal mode this enters adjust mode and
    /// the same touch can go on to drag (Android parity).
    private func cardHold(_ id: String) {
        DiagLog.shared.log("HomeView.cardHold id=\(id) adjustActive=\(adjust.active)")
        if settlingCardId == id {
            settlingToken += 1
            settlingCardId = nil
        }
        pressedCardId = id
        cardHeld = true
        HomeHaptics.lift()
        if !adjust.active {
            holdEnteringAdjust = true
            withAnimation(Self.cardSpring) { beginAdjust() }
        }
    }

    /// Finger moved while held: past a 6pt slop the card follows the finger and the grid reflows around it.
    private func cardDrag(_ id: String, translation t: CGSize, frame: CGRect, unit: CGFloat, rowH: CGFloat, spacing: CGFloat, rows: Int) {
        guard pressedCardId == id, adjust.active else { return }
        if adjust.dragId != id {
            guard hypot(t.width, t.height) > 6 else { return }
            DiagLog.shared.log("HomeView.cardDrag.begin id=\(id) t=(\(Int(t.width)),\(Int(t.height)))")
            settlingToken += 1
            settlingCardId = nil
            adjust.startDrag(id, origin: frame.origin, baseline: t)
            return
        }
        adjust.updateDragTranslation(t)
        let s = adjust.size(id)
        let x = adjust.dragOrigin.x + adjust.dragTranslation.width
        let y = adjust.dragOrigin.y + adjust.dragTranslation.height
        let col = min(max(Int((x / (unit + spacing)).rounded()), 0), 4 - s.w)
        let row = min(max(Int((y / (rowH + spacing)).rounded()), 0), rows)
        if withAnimation(Self.cardSpring, { adjust.dragTo(id, cell: HomeGridCell(col: col, row: row)) }) {
            HomeHaptics.tick()
        }
    }

    /// Finger lifted or the touch was cancelled (always called once after a hold): drop the card into its cell.
    private func cardRelease(_ id: String) {
        let wasDragging = adjust.dragId == id
        DiagLog.shared.log("HomeView.cardRelease id=\(id) wasDragging=\(wasDragging)")
        if wasDragging {
            settlingCardId = id
            settlingToken += 1
            let token = settlingToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if settlingToken == token { settlingCardId = nil }
            }
            withAnimation(Self.cardSpring) { adjust.endDrag() }
        }
        if pressedCardId == id || pressedCardId == nil {
            pressedCardId = nil
            cardHeld = false
            holdEnteringAdjust = false
        }
    }

    /// Corner controls sit inside the card, concentric with its 16pt corners: 4pt inset + 12pt radius.
    private func cornerControls(_ id: String, size: HomeCardSize, unit: CGFloat, rowH: CGFloat, spacing: CGFloat) -> some View {
        let narrow = size.w == 1
        let btnSize: CGFloat = narrow ? 21 : 24
        let btnFont: CGFloat = narrow ? 11 : 13
        let btnGap: CGFloat = narrow ? 2 : 4
        return ZStack {
            HStack(spacing: btnGap) {
                if isHomeWidgetId(id) {
                    cornerButton("minus", "Remove Widget", size: btnSize, fontSize: btnFont) {
                        DiagLog.shared.log("HomeView.cornerButton.removeWidget id=\(id)")
                        withAnimation(Self.cardSpring) { adjust.moveToMyLists(id) }
                    }
                } else {
                    cornerButton("pin.slash.fill", "Unpin", size: btnSize, fontSize: btnFont) {
                        DiagLog.shared.log("HomeView.cornerButton.unpin id=\(id)")
                        withAnimation(Self.cardSpring) { adjust.moveToMyLists(id) }
                    }
                }
                if SmartListKind(rawValue: id) != nil {
                    cornerButton("eye.slash", "Hide", size: btnSize, fontSize: btnFont) {
                        DiagLog.shared.log("HomeView.cornerButton.hide id=\(id)")
                        withAnimation(Self.cardSpring) { adjust.hide(id) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            resizeHandle(id, unit: unit, rowH: rowH, spacing: spacing)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .padding(4)
    }

    @ViewBuilder
    private func cardNativeMenuItems(_ id: String) -> some View {
        let _ = DiagLog.shared.log("HomeView.cardNativeMenu id=\(id) size=\(adjust.size(id).key)")
        AppMenuPicker(selection: Binding(get: { adjust.size(id) }, set: { size in
            DiagLog.shared.log("HomeView.menu.resize id=\(id) -> \(size.key)")
            withAnimation(Self.cardSpring) { adjust.resize(id, to: size) }
        })) {
            ForEach(homeCardSupportedSizes(id)) { option in
                (Text(verbatim: "\(option.label)  ") + Text(option.name)).appMenuTag(option)
            }
        } label: {
            Label("Card Size", systemImage: "square.grid.2x2")
        }
        .pickerStyle(.menu)

        if isHomeWidgetId(id) {
            Button(role: .destructive) {
                DiagLog.shared.log("HomeView.menu.moveToMyLists id=\(id)")
                withAnimation(Self.cardSpring) { adjust.moveToMyLists(id) }
            } label: {
                Label("Remove Widget", systemImage: "minus.circle")
            }
        } else {
            Button {
                DiagLog.shared.log("HomeView.menu.moveToMyLists id=\(id)")
                withAnimation(Self.cardSpring) { adjust.moveToMyLists(id) }
            } label: {
                Label("Move to My Lists", systemImage: "pin.slash")
            }
        }

        if SmartListKind(rawValue: id) != nil {
            Button {
                DiagLog.shared.log("HomeView.menu.hide id=\(id)")
                withAnimation(Self.cardSpring) { adjust.hide(id) }
            } label: {
                Label("Hide", systemImage: "eye.slash")
            }
        } else if id.hasPrefix("pinned:"), let list = store.list(id: String(id.dropFirst(7))) {
            Button {
                DiagLog.shared.log("HomeView.menu.showInfo id=\(id)")
                sheet = list.isSmartList ? .smartListEditor(list.id) : .listInfo(list.id)
            } label: {
                Label("Show List Info", systemImage: "info.circle")
            }
            Button(role: .destructive) {
                DiagLog.shared.log("HomeView.menu.deleteList id=\(id)")
                pendingDelete = list
            } label: {
                Label("Delete List", systemImage: "trash")
            }
        }
    }

    private func cornerButton(_ symbol: String, _ label: LocalizedStringKey, size: CGFloat = 24, fontSize: CGFloat = 13, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: size, height: size)
                .modifier(HomeCornerGlass())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    /// Hold the handle and slide freely to resize (Android `detectDragGestures`): the size follows the finger the
    /// whole time, snapping to the nearest supported footprint and stepping through several in one slide, larger
    /// or smaller, until the finger lifts. A SwiftUI drag (not a UIKit overlay) so the interactive Liquid Glass
    /// under the finger gets the touch and deforms; it takes the touch at once, so the page cannot scroll it away.
    private func resizeHandle(_ id: String, unit: CGFloat, rowH: CGFloat, spacing: CGFloat) -> some View {
        HomeResizeCornerGlyph()
            .stroke(.primary, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            .frame(width: 11, height: 11)
            .frame(width: 24, height: 24)
            .modifier(HomeCornerGlass())
            // 40pt touch target around the 24pt glyph, growing into the card (not past its corner).
            .padding([.top, .leading], 16)
            .contentShape(Rectangle())
            .highPriorityGesture(
                // Global space: the handle moves with the growing card, the finger's travel must not.
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($resizeTouching) { _, touching, _ in touching = true }
                    .onChanged { value in
                        // Every new press starts from the card's current size (never a size left by an earlier,
                        // cancelled press), and locks the page scroll at touch-down.
                        if resizeStart == nil || resizeOrigin != value.startLocation {
                            if !DiagLog.shared.isActive {
                                DiagLog.shared.begin("Resize Home Card", seconds: 180)
                            } else {
                                DiagLog.shared.extend(60)
                            }
                            let cur = adjust.size(id)
                            DiagLog.shared.log("resize.start id=\(id) size=\(cur.key) origin=(\(Int(value.startLocation.x)),\(Int(value.startLocation.y))) prevStart=\(resizeStart?.key ?? "nil")")
                            resizeStart = cur
                            resizeOrigin = value.startLocation
                            resizing = true
                        }
                        guard let start = resizeStart else { return }
                        let t = value.translation
                        let fw = CGFloat(start.w) + t.width / (unit + spacing)
                        let fh = CGFloat(start.h) + t.height / (rowH + spacing)
                        func distance(_ s: HomeCardSize) -> CGFloat { abs(CGFloat(s.w) - fw) + abs(CGFloat(s.h) - fh) }
                        guard let best = homeCardSupportedSizes(id).min(by: { distance($0) < distance($1) }) else { return }
                        if best != adjust.size(id) {
                            DiagLog.shared.log("resize.step id=\(id) \(adjust.size(id).key)->\(best.key) t=(\(Int(t.width)),\(Int(t.height)))")
                            withAnimation(Self.cardSpring) { adjust.resize(id, to: best) }
                            HomeHaptics.tick()
                        }
                    }
                    .onEnded { _ in
                        DiagLog.shared.log("resize.onEnded id=\(id) size=\(adjust.size(id).key)")
                        endResize()
                    }
            )
            .accessibilityLabel(Text("Resize"))
    }

    private func endResize() {
        if resizing || resizeStart != nil {
            DiagLog.shared.log("resize.endResize wasResizing=\(resizing) start=\(resizeStart?.key ?? "nil")")
        }
        resizeStart = nil
        resizeOrigin = nil
        resizing = false
    }

    // MARK: Widgets

    private func widgetZoomNamespace(for id: String) -> Namespace.ID {
        if HomeWidgetRoute.of(id) != nil, let sidebarWidgetZoom { return sidebarWidgetZoom }
        return widgetZoom
    }

    private var addWidgetButton: some View {
        Button {
            DiagLog.shared.begin("Add Widget tapped")
            DiagLog.shared.log("home cards: \(gridIds.count) · \(gridIds.filter(isHomeWidgetId).count) widgets · grid width \(Int(gridWidth))")
            DiagLog.shared.mark("showWidgetGallery = true")
            showWidgetGallery = true
        } label: {
            Label("Add Widget", systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .modifier(HomeTrayGlass())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }

    /// Puts a widget on the grid: into the draft while adjusting, otherwise saved right away.
    private func addWidget(_ id: String) {
        DiagLog.shared.log("HomeView.addWidget id=\(id) adjustActive=\(adjust.active)")
        guard HomeWidgetKind.of(id) != nil else { return }
        if adjust.active {
            withAnimation(Self.cardSpring) { adjust.addWidget(id) }
        } else if !widgetIds.contains(id) {
            withAnimation(Self.cardSpring) { widgetsRaw = HomeWidgetStore.encode(widgetIds + [id]) }
        }
        HomeHaptics.lift()
    }

    /// Tap on a widget: countdowns and activities zoom into their detail page; the rest open their tab.
    private func openWidget(_ id: String) {
        if let route = HomeWidgetRoute.of(id) {
            open(.widget(route))
            return
        }
        switch HomeWidgetKind.of(id) {
        case .countdownList: chrome?.select(.countdown)
        case .agenda: chrome?.select(.calendar)
        case .course: chrome?.select(.courses)
        case .timerShortcut:
            guard let preset = timerStore?.presets.first(where: { $0.id == homeWidgetArg(id) }) else { return }
            if preset.startsImmediately {
                timerStore?.openPreset(preset)
                chrome?.select(.timer)
            } else {
                previewPreset = preset
            }
        default: break
        }
    }

    /// Hidden smart lists while adjusting; tap one to put it back on the grid.
    private var hiddenTray: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Hidden")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
            HomeFlowLayout(spacing: 8) {
                ForEach(adjust.hidden, id: \.self) { id in
                    if let kind = SmartListKind(rawValue: id) {
                        Button {
                            withAnimation(Self.cardSpring) { adjust.restore(id) }
                        } label: {
                            HStack(spacing: 6) {
                                SmartListGlyph(kind: kind)
                                    .foregroundStyle(kind.tint)
                                    .frame(width: 18, height: 18)
                                Text(LocalizedStringKey(kind.englishTitle))
                                    .foregroundStyle(.primary)
                            }
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .modifier(HomeTrayGlass())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// Smart lists taken off the card grid are listed in My Lists, like any other list (draft while adjusting).
    private var myListSmartKinds: [SmartListKind] {
        if adjust.active {
            return store.orderedSmartLists.filter { !adjust.order.contains($0.rawValue) && !adjust.hidden.contains($0.rawValue) }
        }
        let hidden = Set(hiddenSmartIds)
        return store.orderedSmartLists.filter { !store.isSmartListVisible($0) && !hidden.contains($0.rawValue) }
    }

    private func pinSmartList(_ kind: SmartListKind) {
        withAnimation(Self.cardSpring) {
            hiddenSmartRaw = HomeCardAnchorStore.encodeHidden(hiddenSmartIds.filter { $0 != kind.rawValue })
            store.setSmartListVisible(kind, visible: true)
        }
    }

    private func hideSmartList(_ kind: SmartListKind) {
        withAnimation(Self.cardSpring) {
            var ids = hiddenSmartIds
            if !ids.contains(kind.rawValue) { ids.append(kind.rawValue) }
            hiddenSmartRaw = HomeCardAnchorStore.encodeHidden(ids)
        }
    }

    /// Right swipe pins it back as a card, left swipe hides it; smart lists have no info.
    private func smartListRow(_ kind: SmartListKind) -> some View {
        ScrollSwipeRow(
            rowId: "smart:" + kind.rawValue,
            activeId: $activeSwipeId,
            leading: ScrollSwipeAction(title: "Pin to Cards", systemImage: "pin.fill", tint: Color(argb: 0xFFFFD60A)) {
                pinSmartList(kind)
            },
            trailing: [
                ScrollSwipeAction(title: "Hide", systemImage: "eye.slash.fill", tint: Color(argb: 0xFFFF9F0A)) {
                    hideSmartList(kind)
                },
            ]
        ) {
            routeLink(.smart(kind)) {
                HStack(spacing: 12) {
                    SmartListIcon(kind: kind)
                    Text(LocalizedStringKey(kind.englishTitle)).foregroundStyle(.primary).lineLimit(1)
                    Spacer()
                    if kind.showsCount {
                        Text(store.count(for: kind), format: .number).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .appContextMenu {
            Button { pinSmartList(kind) } label: {
                Label("Pin to Cards", systemImage: "pin.fill")
            }
            Button { hideSmartList(kind) } label: {
                Label("Hide", systemImage: "eye.slash")
            }
        }
    }

    private var homeList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if isEditingLists {
                    editSmartSection
                    editUserListsSection
                } else {
                    homeCardGrid
                        .padding(.horizontal, 16)
                        .zIndex(1)

                    if isPixel {
                        pixelListsSection
                            .padding(.horizontal, 20)
                    } else {
                        normalListsSection
                            .padding(.horizontal, 20)
                    }

                    externalListsSections
                        .padding(.horizontal, 20)

                    if !store.allTags.isEmpty {
                        homeTagsSection
                            .padding(.horizontal, 20)
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, searchPresented ? 88 : 28)
        }
        .scrollBounceBehavior(.always, axes: .vertical)
        .scrollDisabled(adjust.dragId != nil || resizing || cardHeld)
        // A cancelled resize touch (no onEnded) still clears the resize state and the scroll lock.
        .onChange(of: resizeTouching) { _, touching in
            DiagLog.shared.log("resize.touching=\(touching) resizing=\(resizing) start=\(resizeStart?.key ?? "nil")")
            if !touching { endResize() }
        }
        .onChange(of: adjust.active) { _, active in
            guard !active else { return }
            cardHeld = false
            endResize()
            pressedCardId = nil
            holdEnteringAdjust = false
            settlingToken += 1
            settlingCardId = nil
        }
        .scrollIndicators(.hidden)
        .scrollContentBackground(.hidden)
        .background {
            if isPixel {
                HomePixelTrack()
            } else {
                (colorScheme == .dark ? Color.black : Color(argb: 0xFFF2F1F6))
                    .ignoresSafeArea()
            }
        }
        .modifier(HomeScrollChrome())
        .confirmationDialog("Delete group?", isPresented: Binding(
            get: { pendingGroupDelete != nil },
            set: { if !$0 { pendingGroupDelete = nil } }
        ), titleVisibility: .visible) {
            Button("Delete Group", role: .destructive) {
                if let group = pendingGroupDelete { store.deleteGroup(group.id) }
                pendingGroupDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingGroupDelete = nil }
        } message: {
            Text("Lists in this group will be kept.")
        }
        .confirmationDialog(
            "Delete list?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { list in
            Button("Delete List", role: .destructive) {
                withAnimation { store.deleteList(id: list.id) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: { list in
            if list.isSmartList {
                Text("The original reminders will be kept.")
            } else {
                Text("Reminders in \"\(list.name)\" will move to Recently Deleted.")
            }
        }
    }

    // MARK: - Toolbar

    private var editableLists: [ReminderList] {
        // Lists mirrored from Apple Reminders have their own sections below My Lists.
        let roots = store.lists.filter { item in
            !item.isExternal && !isPinnedOnHome(item.id) &&
            (item.parentGroupId == nil || !groups.contains { $0.id == item.parentGroupId })
        }
        return roots.flatMap { item -> [ReminderList] in
            guard item.isGroup else { return [item] }
            return [item] + store.lists.filter { $0.parentGroupId == item.id && !$0.isExternal && !isPinnedOnHome($0.id) }
        }
    }

    private var editSmartIds: [String] {
        store.orderedHomeCardIds.filter { id in
            SmartListKind(rawValue: id) != nil || (id.hasPrefix("pinned:") && store.list(id: String(id.dropFirst(7))) != nil)
        }
    }

    private enum EditDropPlacement {
        case cards(String, before: String?)
        case lists(ReminderList, before: String?)
        case group(String, String)
    }

    private static let editCardsEnd = "edit:cards-end"
    private static let editListsEnd = "edit:lists-end"

    private func editListID(_ key: String) -> String? {
        if key.hasPrefix("list:") { return String(key.dropFirst(5)) }
        if key.hasPrefix("pinned:") { return String(key.dropFirst(7)) }
        return nil
    }

    private func placement(for drop: ListRowDrop) -> EditDropPlacement? {
        let cards = editSmartIds.filter { $0 != drop.source }
        let moving = editListID(drop.source).flatMap { store.list(id: $0) }
        if drop.target == Self.editCardsEnd || cards.contains(drop.target) {
            guard moving?.isGroup != true else { return nil }
            let card = moving.map { "pinned:" + $0.id } ?? drop.source
            let before = drop.position == .before && cards.contains(drop.target)
                ? drop.target
                : cards.drop(while: { $0 != drop.target }).dropFirst().first
            return .cards(card, before: before)
        }

        guard var list = moving else { return nil }
        let rows = editableLists.filter { $0.id != list.id }
        let target = editListID(drop.target).flatMap { id in rows.first { $0.id == id } }
        guard drop.target == Self.editListsEnd || target != nil else { return nil }
        if drop.position == .inside, let target, !list.isGroup, !target.isGroup {
            return .group(list.id, target.id)
        }

        let anchor = target.flatMap { item in rows.firstIndex { $0.id == item.id } }
        let index = anchor.map { $0 + (drop.position == .before ? 0 : 1) } ?? rows.count
        let previous = index > 0 ? rows[index - 1] : nil
        let parent = previous?.isGroup == true ? previous?.id : previous?.parentGroupId
        if !list.isGroup {
            if drop.position == .inside, let target, target.isGroup {
                list.parentGroupId = target.id
            } else {
                list.parentGroupId = parent == list.parentGroupId ? parent : nil
            }
        }
        return .lists(list, before: rows.indices.contains(index) ? rows[index].id : nil)
    }

    private var editPlacement: EditDropPlacement? {
        editReorder.landing.flatMap { placement(for: $0) }
    }

    private var editCardPreview: [String] {
        var cards = editSmartIds
        switch editPlacement {
        case .cards(let card, let before):
            cards.removeAll { $0 == card }
            cards.insert(card, at: before.flatMap { cards.firstIndex(of: $0) } ?? cards.count)
        case .lists(let list, _):
            cards.removeAll { $0 == "pinned:" + list.id }
        default: break
        }
        return cards
    }

    private var editListPreview: [ReminderList] {
        var lists = editableLists
        switch editPlacement {
        case .cards(let card, _):
            if let id = editListID(card) { lists.removeAll { $0.id == id } }
        case .lists(let list, let before):
            lists.removeAll { $0.id == list.id }
            lists.insert(list, at: before.flatMap { id in lists.firstIndex { $0.id == id } } ?? lists.count)
        default: break
        }
        return lists
    }

    private func editRowIsLifted(_ id: String) -> Bool {
        guard let source = editReorder.source else { return false }
        return source == id || editListID(source).map { $0 == editListID(id) } == true
    }

    private func editDragActions(for id: String) -> ListRowDragActions {
        let source = editListID(id).flatMap { store.list(id: $0) }
        return ListRowDragActions(
            accepts: { target in
                if target == Self.editListsEnd || target.hasPrefix("list:") {
                    return source.map {
                        !$0.isGroup || store.list(id: editListID(target) ?? "")?.parentGroupId != $0.id
                    } ?? false
                }
                return source?.isGroup != true
            },
            isSourcePlaceholder: { target in
                source != nil && source?.id == editListID(target)
            },
            canHold: { target in source?.isGroup == false && target.hasPrefix("list:") },
            startsIndented: source?.isGroup == false && source?.parentGroupId != nil,
            isPreviewIndented: { drop in
                guard let drop, case .lists(let list, _)? = placement(for: drop) else { return false }
                return list.parentGroupId != nil
            },
            isMergeTarget: { drop in
                guard let drop, case .group? = placement(for: drop) else { return false }
                return true
            },
            commit: { drop in
                switch placement(for: drop) {
                case .cards(let card, let before):
                    if let id = editListID(drop.source), drop.source.hasPrefix("list:") {
                        store.pinHomeList(id, before: before)
                    } else {
                        store.moveHomeCard(card, before: before)
                    }
                case .lists(let list, let before):
                    store.moveHomeList(list.id, before: before, into: list.parentGroupId)
                case .group(let first, let second):
                    newGroupMembers = [first, second]
                    groupName = ""
                    showNewGroup = true
                case nil: break
                }
            }
        )
    }

    private var editSmartSection: some View {
        let cards = editCardPreview
        return homeCardGroup(firstCount: cards.count) {
            ForEach(Array(cards.enumerated()), id: \.element) { index, id in
                VStack(spacing: 0) {
                    if index > 0 && !isPixel { homeRowSeparator(inset: 52, isPixel: false) }
                    if let kind = SmartListKind(rawValue: id) {
                        HStack(spacing: 12) {
                            Button {
                                withAnimation {
                                    hiddenSmartRaw = HomeCardAnchorStore.encodeHidden(hiddenSmartIds.filter { $0 != kind.rawValue })
                                    store.setSmartListVisible(kind, visible: !store.isSmartListVisible(kind))
                                }
                            } label: {
                                Image(systemName: store.isSmartListVisible(kind) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(store.isSmartListVisible(kind) ? Color.blue : Color.secondary)
                                    .font(.system(size: 22))
                            }.buttonStyle(.plain)
                            SmartListIcon(kind: kind)
                            Text(LocalizedStringKey(kind.englishTitle)).lineLimit(1)
                            Spacer()
                            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                        .homePixelSurface(first: index == 0, last: index == cards.count - 1)
                        .listRowDrag(editReorder, id: id, actions: editDragActions(for: id))
                        .opacity(editRowIsLifted(id) ? 0 : 1)
                    } else if id.hasPrefix("pinned:"), let list = store.list(id: String(id.dropFirst(7))) {
                        HStack(spacing: 12) {
                            Button { withAnimation { store.unpinHomeList(list.id) } } label: {
                                Image(systemName: "minus.circle.fill").font(.system(size: 22)).foregroundStyle(.red)
                            }.buttonStyle(.plain)
                            ListIconCircle(color: list.color, systemImage: list.icon, size: 32)
                            Text(list.name).lineLimit(1)
                            Spacer()
                            Button { sheet = list.isSmartList ? .smartListEditor(list.id) : .listInfo(list.id) } label: {
                                Image(systemName: "info.circle").foregroundStyle(.blue)
                            }.buttonStyle(.plain)
                            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                        .homePixelSurface(first: index == 0, last: index == cards.count - 1)
                        .listRowDrag(editReorder, id: id, actions: editDragActions(for: id))
                        .opacity(editRowIsLifted(id) ? 0 : 1)
                    }
                }
            }
            Color.clear.frame(height: 12).contentShape(Rectangle())
                .listRowDrag(editReorder, id: Self.editCardsEnd)
        }
        .padding(.horizontal, 20)
    }

    private var editUserListsSection: some View {
        let lists = editListPreview
        return VStack(alignment: .leading, spacing: 8) {
            if isPixel {
                HomePixelHeader(title: String(localized: "My Lists"))
                    .padding(.leading, 16)
                    .padding(.trailing, 8)
            } else {
                Text("My Lists").font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
            }
            homeCardGroup(firstCount: lists.count) {
                ForEach(Array(lists.enumerated()), id: \.element.id) { index, list in
                    let dragId = "list:" + list.id
                    let isMerge = editReorder.landing?.target == dragId && editReorder.landing?.position == .inside
                    VStack(spacing: 0) {
                        if index > 0 && !isPixel { homeRowSeparator(inset: 52 + (list.parentGroupId == nil ? 0 : 12), isPixel: false) }
                        HStack(spacing: 12) {
                            Button { if list.isGroup { pendingGroupDelete = list } else { pendingDelete = list } } label: {
                                Image(systemName: "minus.circle.fill").font(.system(size: 22)).foregroundStyle(.red)
                            }.buttonStyle(.plain)
                            HStack(spacing: 12) {
                                if list.isGroup {
                                    Image(systemName: "folder.fill").foregroundStyle(.secondary).frame(width: 32, height: 32)
                                } else {
                                    ListIconCircle(color: list.color, systemImage: list.icon, size: 32)
                                }
                                Text(list.name).fontWeight(list.isGroup ? .bold : .regular).lineLimit(1)
                            }.padding(.leading, list.parentGroupId == nil ? 0 : 12)
                            Spacer()
                            if isMerge && !list.isGroup {
                                Image(systemName: "folder.badge.plus")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                            Button { sheet = list.isSmartList ? .smartListEditor(list.id) : .listInfo(list.id) } label: {
                                Image(systemName: "info.circle").foregroundStyle(.blue)
                            }.buttonStyle(.plain)
                            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                        .background { homeDropHighlight(dragId, in: editReorder) }
                        .scaleEffect(isMerge ? 1.02 : 1)
                        .animation(.spring(response: 0.24, dampingFraction: 0.85), value: isMerge)
                        .homePixelSurface(first: index == 0, last: index == lists.count - 1)
                        .listRowDrag(editReorder, id: dragId, actions: editDragActions(for: dragId))
                        .opacity(editRowIsLifted(dragId) ? 0 : 1)
                        .appContextMenu {
                            if !list.isGroup {
                                Button { store.pinHomeList(list.id) } label: { Label("Pin List", systemImage: "pin.fill") }
                                AppMenu("Move to Group") {
                                    Button("None") { store.moveList(list.id, toGroup: nil) }
                                    ForEach(groups) { group in Button(group.name) { store.moveList(list.id, toGroup: group.id) } }
                                }
                            }
                        }
                    }
                }
                Color.clear.frame(height: 12).contentShape(Rectangle())
                    .listRowDrag(editReorder, id: Self.editListsEnd)
            }
        }
        .padding(.horizontal, 20)
    }

    /// Plain Bools so the toolbar builder below has no operator expressions to solve (it timed out type-checking).
    private var showsSidebarButton: Bool {
        let regular: Bool = horizontalSizeClass == UserInterfaceSizeClass.regular
        return regular && !inSidebar
    }

    /// Exactly one of these is true at a time (or none while searching). Flat, mutually exclusive `if`s
    /// instead of an else-if chain keep the toolbar builder's generic type shallow.
    private var showsAdjustToolbar: Bool { adjust.active }
    private var showsEditListsToolbar: Bool { !adjust.active && isEditingLists }
    private var showsHomeToolbar: Bool { !adjust.active && !isEditingLists && !searchPresented && !isSearching }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        leadingToolbar
        trailingToolbar
    }

    @ToolbarContentBuilder
    private var leadingToolbar: some ToolbarContent {
        // The sidebar toggle lives on the detail/content toolbar; the sidebar itself has no leading button.
        if showsSidebarButton {
            AppToolbarItemGroup(placement: .topBarLeading) {
                Button { sheet = HomeSheet.navigation } label: { Image(systemName: "sidebar.left").foregroundStyle(colorScheme == .dark ? Color.white : Color.black) }
                    .accessibilityLabel(Text("Show Sidebar"))
            }
            .pixelHidesGlass()
        }
        ToolbarItem(placement: .principal) {
            // Apple Reminders shows no title on the home screen; "Lists" is kept for the back button.
            Text(verbatim: "")
        }
        .pixelHidesGlass()
    }

    @ToolbarContentBuilder
    private var trailingToolbar: some ToolbarContent {
        if showsAdjustToolbar { adjustToolbar }
        if showsEditListsToolbar { editListsToolbar }
        if showsHomeToolbar { homeToolbar }
    }

    // Split out so each builder type-checks quickly.
    @ToolbarContentBuilder
    private var adjustToolbar: some ToolbarContent {
        // Home card adjust mode: Cancel (asks before discarding) and Done, like Android.
        ToolbarItem(placement: .cancellationAction) {
            Button { cancelAdjust() } label: { Image(systemName: "xmark") }
                .tint(.primary)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Cancel")
                .discardChangesPopover(isPresented: $showDiscardAdjust) {
                    withAnimation(Self.cardSpring) { adjust.end() }
                }
        }
        .pixelHidesGlass()
        ToolbarItem(placement: .confirmationAction) {
            Button { commitAdjust() } label: { Image(systemName: "checkmark") }
                .modifier(HomeDoneButtonStyle())
                .accessibilityLabel("Done")
        }
        .pixelHidesGlass()
    }

    @ToolbarContentBuilder
    private var editListsToolbar: some ToolbarContent {
        // Android edit mode: New Group + New List share one capsule, Done is a separate blue ✓.
        AppToolbarItemGroup(placement: .topBarTrailing) {
            Button { newGroupMembers = []; showNewGroup = true } label: { Image(systemName: "rectangle.stack.badge.plus") }
                .tint(.primary)
                .accessibilityLabel("New Group")
            Button { sheet = .newList } label: { NewListToolbarIcon() }
                .tint(.primary)
                .accessibilityLabel("Add List")
        }
        .pixelHidesGlass()
        ToolbarItem(placement: .confirmationAction) {
            Button { withAnimation { isEditingLists = false } } label: {
                Image(systemName: "checkmark")
            }
            .modifier(HomeDoneButtonStyle())
            .accessibilityLabel("Done")
        }
        .pixelHidesGlass()
    }

    @ToolbarContentBuilder
    private var homeToolbar: some ToolbarContent {
        // Android home pill: Add Widget · New List · More · Search. Hidden while the search bar is open.
        AppToolbarItemGroup(placement: .topBarTrailing) {
            Button { showWidgetGallery = true } label: {
                AddWidgetToolbarIcon()
            }
            .tint(.primary)
            .accessibilityLabel("Add Widget")
            Button { sheet = .newList } label: {
                NewListToolbarIcon()
            }
            .tint(.primary)
            .accessibilityLabel("Add List")
            AppMenu {
                // Android order: Edit Lists, Templates, Join Shared List | Sync, Settings.
                Button { withAnimation { isEditingLists = true } } label: {
                    Label("Edit Lists", systemImage: "pencil")
                }
                Button { sheet = .templates } label: {
                    Label("Templates", systemImage: "doc.on.doc")
                }
                if cloudRegion.isAvailable {
                    Button { openUtility(.shared) } label: {
                        Label("Join Shared List", systemImage: "square.and.arrow.up")
                    }
                }
                AppMenuDivider()
                Button { openUtility(.sync) } label: {
                    Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                }
                Button { openUtility(.settings) } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .tint(.primary)
            .accessibilityLabel("More")
            Button { searchPresented = true } label: {
                Image(systemName: "magnifyingglass")
            }
            .tint(.primary)
            .accessibilityLabel("Search")
        }
        .pixelHidesGlass()
    }

    // MARK: - Sheets

    @ViewBuilder
    private func sheetContent(_ sheet: HomeSheet) -> some View {
        switch sheet {
        case .newReminder:
            ReminderEditorView(mode: .new(listId: nil, preset: nil))
        case .editReminder(let id):
            ReminderEditorView(mode: .edit(reminderId: id))
        case .newList:
            ListEditorView(listId: nil)
        case .listInfo(let id):
            ListEditorView(listId: id)
        case .templates:
            ListTemplatesView()
        case .tags:
            TagBrowserView()
        case .smartListEditor(let id):
            if let id { ListEditorView(listId: id) } else { ListEditorView(listId: nil, initialType: "smart_list") }
        case .smartListSettings:
            SmartListSettingsView()
        case .tag(let tag):
            TagBrowserView(initialTag: tag)
        case .navigation:
            ReminderNavigationDrawer { route in
                self.sheet = nil
                open(route)
            }
        }
    }

    private var homeTagsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isPixel {
                HomePixelHeader(title: String(localized: "Tags"), chevronExpanded: tagsExpanded) {
                    tagsExpanded.toggle()
                }
                .padding(.leading, 16)
                .padding(.trailing, 8)
            } else {
                tagsHeader
            }
            HomeTagFoldLayout(progress: tagsExpanded ? 1 : 0) {
                TagFlowLayout(spacing: 8) {
                    tagChip("All Tags") { sheet = .tags }
                    ForEach(store.allTags, id: \.self) { tag in
                        tagChip(LocalizedStringKey("#" + tag)) { sheet = .tag(tag) }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if isPixel {
                        PixelPanelBackground(style: .raised, shadow: false)
                    } else {
                        RoundedRectangle(cornerRadius: 18).pixelFill(Color(uiColor: .secondarySystemGroupedBackground))
                    }
                }
                .padding(.top, 10)
                .opacity(tagsExpanded ? 1 : 0)
            }
            .clipped()
            .allowsHitTesting(tagsExpanded)
            .accessibilityHidden(!tagsExpanded)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: tagsExpanded)
    }

    private var tagsHeader: some View {
        Button {
            tagsExpanded.toggle()
        } label: {
            HStack {
                Text("Tags").font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.primary).textCase(nil)
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(tagsExpanded ? 0 : -90))
            }
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func tagChip(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background {
                    let fill = colorScheme == .dark ? Color(argb: 0xFF2C2C2E) : Color(argb: 0xFFE5E5EA)
                    if isPixel { PixelChipBackground(fill: fill) } else { Capsule().pixelFill(fill) }
                }
        }
        .buttonStyle(.plain)
    }

    private func moveUngroupedLists(from source: IndexSet, to destination: Int) {
        let visible = ungroupedLists
        let all = store.lists
        let indices = IndexSet(source.compactMap { offset in
            all.firstIndex(where: { $0.id == visible[offset].id })
        })
        let target: Int
        if destination < visible.count {
            target = all.firstIndex(where: { $0.id == visible[destination].id }) ?? all.count
        } else if let last = visible.last, let index = all.firstIndex(where: { $0.id == last.id }) {
            target = index + 1
        } else { target = all.count }
        store.moveLists(from: indices, to: target)
    }


    private var previewHomeLists: [ReminderList] {
        var lists = editableLists
        if let drop = homeReorder.landing, let move = homeMove(for: drop),
           let index = lists.firstIndex(where: { $0.id == drop.source }) {
            var item = lists.remove(at: index)
            item.parentGroupId = move.group
            let destination = lists.firstIndex(where: { $0.id == move.before }) ?? lists.count
            lists.insert(item, at: destination)
        }
        return lists
    }

    private var visibleHomeDragLists: [ReminderList] {
        let lists = previewHomeLists
        let groupIDs = Set(lists.filter(\.isGroup).map(\.id))
        let draggingGroupId = homeReorder.source.flatMap { id in
            store.list(id: id)?.isGroup == true ? id : nil
        }
        return lists
            .filter { $0.parentGroupId.map { !groupIDs.contains($0) } ?? true }
            .flatMap { list in
                guard list.isGroup, expandedGroups.contains(list.id), list.id != draggingGroupId else { return [list] }
                return [list] + lists.filter { $0.parentGroupId == list.id }
            }
    }

    private func homeMove(for drop: ListRowDrop) -> (before: String?, group: String?)? {
        let lists = editableLists
        guard let source = lists.first(where: { $0.id == drop.source }),
              let target = lists.first(where: { $0.id == drop.target }) else { return nil }
        let rest = lists.filter { $0.id != source.id && (!source.isGroup || $0.parentGroupId != source.id) }
        let groupIDs = Set(rest.filter(\.isGroup).map(\.id))
        let roots = rest.filter { $0.parentGroupId.map { !groupIDs.contains($0) } ?? true }
        if drop.position == .inside {
            guard !source.isGroup, target.isGroup else { return nil }
            return (rest.first(where: { $0.parentGroupId == target.id })?.id ?? roots.drop(while: { $0.id != target.id }).dropFirst().first?.id, target.id)
        }
        if source.isGroup {
            let anchor = roots.first(where: { $0.id == (target.parentGroupId ?? target.id) }) ?? target
            return (drop.position == .before ? anchor.id : roots.drop(while: { $0.id != anchor.id }).dropFirst().first?.id, nil)
        }
        if drop.position == .before {
            return (target.id, target.parentGroupId.flatMap { groupIDs.contains($0) ? $0 : nil })
        }
        if target.isGroup, expandedGroups.contains(target.id), let child = rest.first(where: { $0.parentGroupId == target.id }) {
            return (child.id, target.id)
        }
        if let parent = target.parentGroupId, groupIDs.contains(parent) {
            let next = rest.drop(while: { $0.id != target.id }).dropFirst().first(where: { $0.parentGroupId == parent })
            if let next { return (next.id, parent) }
            let nextRoot = roots.drop(while: { $0.id != parent }).dropFirst().first?.id
            return (nextRoot, drop.beyondRow ? nil : parent)
        }
        return (roots.drop(while: { $0.id != target.id }).dropFirst().first?.id, nil)
    }

    private func homeDragActions(for list: ReminderList) -> ListRowDragActions {
        ListRowDragActions(
            accepts: { target in
                guard target != list.id, !isPinnedOnHome(target) else { return false }
                if list.isGroup {
                    return store.list(id: target)?.parentGroupId != list.id
                }
                return true
            },
            isSourcePlaceholder: { target in
                target == list.id || (list.isGroup && store.list(id: target)?.parentGroupId == list.id)
            },
            canHold: { target in
                !list.isGroup && !isPinnedOnHome(target) && target != list.id
            },
            didHold: { target in
                if store.list(id: target)?.isGroup == true {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                        expandedGroups.insert(target)
                    }
                }
            },
            startsIndented: !list.isGroup && list.parentGroupId != nil,
            isPreviewIndented: { drop in
                guard let drop, !list.isGroup, let move = homeMove(for: drop) else { return false }
                return move.group != nil
            },
            isMergeTarget: { drop in
                guard let drop, drop.position == .inside, !list.isGroup else { return false }
                return store.list(id: drop.target)?.isGroup == false
            },
            commit: { drop in
                if drop.position == .inside, store.list(id: drop.target)?.isGroup == false,
                   store.list(id: drop.source)?.isGroup == false {
                    newGroupMembers = [drop.source, drop.target]
                    groupName = ""
                    showNewGroup = true
                } else if let move = homeMove(for: drop) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                        store.moveHomeList(drop.source, before: move.before, into: move.group)
                    }
                }
            }
        )
    }

    @ViewBuilder
    private func homeDropHighlight(_ id: String, in reorder: ListRowReorder? = nil) -> some View {
        let activeReorder = reorder ?? homeReorder
        if activeReorder.landing?.target == id && activeReorder.landing?.position == .inside {
            let mergeLists = store.list(id: id)?.isGroup == false ||
                (id.hasPrefix("list:") && store.list(id: String(id.dropFirst(5)))?.isGroup == false)
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .pixelFill(Color.accentColor.opacity(0.16))
                .overlay {
                    if mergeLists {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .pixelStrokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1.5)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
        }
    }

    private var normalListsSection: some View {
        let items = visibleHomeDragLists
        let hasDeleted = !store.recentlyDeleted.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            Text("My Lists")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
            homeCardGroup(firstCount: myListSmartKinds.count + items.count + (hasDeleted ? 1 : 0)) {
                ForEach(Array(myListSmartKinds.enumerated()), id: \.element) { index, kind in
                    VStack(spacing: 0) {
                        if index > 0 { homeRowSeparator(inset: 60, isPixel: false) }
                        smartListRow(kind)
                    }
                }
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    VStack(spacing: 0) {
                        if index > 0 || !myListSmartKinds.isEmpty {
                            homeRowSeparator(inset: item.parentGroupId == nil ? 60 : 76, isPixel: false)
                        }
                        if item.isGroup {
                            homeGroupRow(item)
                        } else {
                            listRow(item, indent: item.parentGroupId == nil ? 0 : 16)
                        }
                    }
                }
                if hasDeleted {
                    if !items.isEmpty || !myListSmartKinds.isEmpty { homeRowSeparator(inset: 60, isPixel: false) }
                    recentlyDeletedRow(first: items.isEmpty && myListSmartKinds.isEmpty, last: true)
                }
            }
        }
    }

    /// "List From iCloud", "List From Exchange"...: one section per Apple Reminders account.
    private var externalAccountGroups: [HomeExternalAccountGroup] {
        var order: [String] = []
        var byAccount: [String: HomeExternalAccountGroup] = [:]
        for list in store.lists where !isPinnedOnHome(list.id) {
            guard let source = list.externalSource else { continue }
            if byAccount[source.accountId] == nil {
                order.append(source.accountId)
                byAccount[source.accountId] = HomeExternalAccountGroup(id: source.accountId, title: source.accountTitle, lists: [])
            }
            byAccount[source.accountId]?.lists.append(list)
        }
        return order.compactMap { byAccount[$0] }.sorted { ($0.title == "iCloud" ? 0 : 1) < ($1.title == "iCloud" ? 0 : 1) }
    }

    @ViewBuilder
    private var externalListsSections: some View {
        let groups = externalAccountGroups
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        if isPixel {
                            HomePixelHeader(title: String(localized: "List From \(group.title)"))
                                .padding(.leading, 16)
                                .padding(.trailing, 8)
                        } else {
                            Text("List From \(group.title)")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                        }
                        homeCardGroup(firstCount: group.lists.count) {
                            ForEach(Array(group.lists.enumerated()), id: \.element.id) { index, list in
                                VStack(spacing: 0) {
                                    if index > 0 && !isPixel { homeRowSeparator(inset: 60, isPixel: false) }
                                    listRow(list, first: index == 0, last: index == group.lists.count - 1)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func homeCardGroup<Content: View>(firstCount: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .background {
            if !isPixel && firstCount > 0 {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .pixelFill(Color(uiColor: .secondarySystemGroupedBackground))
            }
        }
        .pixelAwareClip(RoundedRectangle(cornerRadius: isPixel ? 0 : 18, style: .continuous))
    }

    @ViewBuilder
    private func homeRowSeparator(inset: CGFloat, isPixel pixel: Bool) -> some View {
        if pixel {
            PixelDottedRule().padding(.leading, inset).padding(.trailing, 6)
        } else {
            Rectangle()
                .fill(Color(uiColor: .separator).opacity(0.45))
                .frame(height: 1.0 / max(displayScale, 1))
                .padding(.leading, inset)
        }
    }

    @ViewBuilder
    private func recentlyDeletedRow(first: Bool, last: Bool) -> some View {
        routeLink(.recentlyDeleted) {
            HStack(spacing: 12) {
                ListIconCircle(color: .gray, systemImage: "trash.fill", size: 32)
                Text("Recently Deleted").foregroundStyle(.primary)
                Spacer()
                Text(store.recentlyDeleted.count, format: .number).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .homePixelSurface(first: first, last: last)
    }

    private func homeGroupRow(_ group: ReminderList, first: Bool = false, last: Bool = false) -> some View {
        let expanded = expandedGroups.contains(group.id)
        let children = userLists.filter { $0.parentGroupId == group.id }
        let isHovered = homeReorder.landing?.target == group.id && homeReorder.landing?.position == .inside
        let count = children.reduce(0) { $0 + ($1.isSmartList ? store.customSmartReminders(for: $1).count : $1.incompleteCount) }
        return ScrollSwipeRow(
            rowId: group.id,
            activeId: $activeSwipeId,
            dragDisabled: homeReorder.source != nil,
            trailing: [
                ScrollSwipeAction(title: "Delete", systemImage: "trash.fill", tint: Color(argb: 0xFFFF453A), isDestructive: true) {
                    pendingGroupDelete = group
                }
            ]
        ) {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                    if expanded { expandedGroups.remove(group.id) } else { expandedGroups.insert(group.id) }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "folder.fill").foregroundStyle(.secondary).frame(width: 32)
                    Text(group.name).fontWeight(.bold).lineLimit(1)
                    Spacer()
                    Text(count, format: .number)
                        .foregroundStyle(.secondary)
                        .opacity(expanded ? 0 : 1)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
                .background { homeDropHighlight(group.id) }
                .scaleEffect(isHovered ? 1.02 : 1)
                .animation(.spring(response: 0.24, dampingFraction: 0.85), value: isHovered)
            }
            .buttonStyle(.plain)
            .homePixelSurface(first: first, last: last)
            .listRowDrag(homeReorder, id: group.id, actions: homeDragActions(for: group))
        }
        .opacity(homeReorder.source == group.id ? 0 : 1)
        .appContextMenu {
            ContextMenuDeleteButton("Delete Group") { pendingGroupDelete = group }
        }
    }

    /// A push on the phone home; in a sidebar, a button that opens the route in the content column.
    @ViewBuilder
    private func routeLink<RowLabel: View>(_ route: HomeRoute, @ViewBuilder label: () -> RowLabel) -> some View {
        if sidebarOpen != nil {
            Button { open(route) } label: { label() }
        } else {
            NavigationLink(value: route) { label() }
        }
    }

    private func listRow(_ list: ReminderList, indent: CGFloat = 0, first: Bool = false, last: Bool = false) -> some View {
        let pinned = isPinnedOnHome(list.id)
        let isMerge = homeReorder.landing?.target == list.id && homeReorder.landing?.position == .inside
        let hiddenAsChild = list.parentGroupId != nil && homeReorder.source == list.parentGroupId
        let grayColor = Color(argb: colorScheme == .dark ? 0xFF46454A : 0xFF8E8E93)
        return ScrollSwipeRow(
            rowId: list.id,
            activeId: $activeSwipeId,
            dragDisabled: homeReorder.source != nil,
            leading: ScrollSwipeAction(
                title: pinned ? "Unpin List" : "Pin List",
                systemImage: pinned ? "pin.slash.fill" : "pin.fill",
                tint: Color(argb: 0xFFFFD60A)
            ) {
                withAnimation { togglePinnedOnHome(list.id) }
            },
            trailing: [
                ScrollSwipeAction(title: "Info", systemImage: "info.circle", tint: grayColor) {
                    sheet = list.isSmartList ? .smartListEditor(list.id) : .listInfo(list.id)
                },
                ScrollSwipeAction(title: "Delete", systemImage: "trash.fill", tint: Color(argb: 0xFFFF453A), isDestructive: true) {
                    pendingDelete = list
                },
            ]
        ) {
            routeLink(.list(list.id)) {
                HStack(spacing: 10) {
                    HomeListRow(list: list, indent: indent)
                    if isMerge {
                        Image(systemName: "folder.badge.plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .transition(.scale.combined(with: .opacity))
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
                .background { homeDropHighlight(list.id) }
                .scaleEffect(isMerge ? 1.02 : 1)
                .animation(.spring(response: 0.24, dampingFraction: 0.85), value: isMerge)
            }
            .buttonStyle(.plain)
            .homePixelSurface(first: first, last: last)
            .listRowDrag(homeReorder, id: list.id, actions: homeDragActions(for: list))
            .modifier(SidebarListDropTarget(list: list, store: store, enabled: inSidebar))
        }
        .opacity(homeReorder.source == list.id || hiddenAsChild ? 0 : 1)
        .appContextMenu {
            Button {
                sheet = list.isSmartList ? .smartListEditor(list.id) : .listInfo(list.id)
            } label: {
                Label("Show List Info", systemImage: "info.circle")
            }
            Button { togglePinnedOnHome(list.id) } label: {
                Label(isPinnedOnHome(list.id) ? "Unpin List" : "Pin List",
                      systemImage: isPinnedOnHome(list.id) ? "pin.slash.fill" : "pin.fill")
            }
            if !groups.isEmpty {
                AppMenu("Move to Group") {
                    Button("None") { store.moveList(list.id, toGroup: nil) }
                    ForEach(groups) { group in
                        Button(group.name) { store.moveList(list.id, toGroup: group.id) }
                    }
                }
            }
            ContextMenuDeleteButton("Delete List") { pendingDelete = list }
        }
    }

}

private struct HomeScrollChrome: ViewModifier {
    @State private var isScrolled = false

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top > 1
                } action: { _, scrolled in
                    isScrolled = scrolled
                }
                .todoNativeTopScrollEdge()
                .scrollEdgeEffectHidden(!isScrolled, for: .top)
                .toolbarBackgroundVisibility(isScrolled ? .automatic : .hidden, for: .navigationBar)
        } else {
            content
        }
    }
}

/// Keeps the flow laid out at natural size while animating the height of the visible card.
private struct HomeTagFoldLayout: Layout {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let size = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: size.height * min(1, max(0, progress)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}


#Preview {
    HomeView()
        .environmentObject(ReminderStore())
}


// MARK: - Pixel lists and tags (Android reminderGroupedCard + expandable groups)

private struct HomePixelListEntry: Identifiable {
    let list: ReminderList
    let depth: Int
    var id: String { list.id }
}

private extension HomeView {

    var pixelListEntries: [HomePixelListEntry] {
        visibleHomeDragLists.map { HomePixelListEntry(list: $0, depth: $0.parentGroupId == nil ? 0 : 1) }
    }

    @ViewBuilder var pixelListsSection: some View {
        let entries = pixelListEntries
        let hasDeleted = !store.recentlyDeleted.isEmpty
        let total = entries.count + (hasDeleted ? 1 : 0)
        VStack(alignment: .leading, spacing: 8) {
            HomePixelHeader(title: String(localized: "My Lists"))
                .padding(.leading, 16)
                .padding(.trailing, 8)
            VStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    pixelListEntryRow(entry, first: index == 0, last: index == total - 1)
                }
                if hasDeleted {
                    recentlyDeletedRow(first: total == 1, last: true)
                }
            }
        }
    }

    @ViewBuilder func pixelListEntryRow(_ entry: HomePixelListEntry, first: Bool, last: Bool) -> some View {
        if entry.list.isGroup {
            homeGroupRow(entry.list, first: first, last: last)
        } else {
            listRow(entry.list, indent: entry.depth == 0 ? 0 : 16, first: first, last: last)
        }
    }
}

private extension View {
    @ViewBuilder
    func homePixelSurface(first: Bool, last: Bool, ruleInset: CGFloat = 60) -> some View {
        modifier(HomePixelScrollRowSurface(first: first, last: last, ruleInset: ruleInset))
    }
}

private struct HomePixelScrollRowSurface: ViewModifier {
    var first: Bool
    var last: Bool
    var ruleInset: CGFloat = 60
    @Environment(\.isPixel) private var isPixel

    func body(content: Content) -> some View {
        if isPixel {
            content
                .overlay(alignment: .top) {
                    if !first {
                        PixelDottedRule().padding(.leading, ruleInset).padding(.trailing, 6)
                    }
                }
                .background { HomePixelRowBackground(first: first, last: last) }
        } else {
            content
        }
    }
}

/// In a sidebar, list rows also take reminders dragged in from the content column.
private struct SidebarListDropTarget: ViewModifier {
    let list: ReminderList
    let store: ReminderStore
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.crossScreenListDropTarget(list: list, store: store)
        } else {
            content
        }
    }
}

/// Custom "New List" toolbar icon matching Android's `NewListToolbarIcon`:
/// rounded square list card (solid dot + line, hollow dot + short line) with a cut-out "+" badge at the bottom-right.
private struct NewListToolbarIcon: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let stroke = w * 0.088
            let fg: GraphicsContext.Shading = .foreground

            // Outer rounded rectangle
            let boxLeft = w * 0.08
            let boxTop = h * 0.10
            let boxSize = w * 0.72
            let corner = w * 0.16
            let boxRect = CGRect(x: boxLeft, y: boxTop, width: boxSize, height: boxSize)
            context.stroke(
                Path(roundedRect: boxRect, cornerRadius: corner),
                with: fg,
                lineWidth: stroke
            )

            // Row 1: solid dot + horizontal line
            let dotX = boxLeft + boxSize * 0.28
            let row1Y = boxTop + boxSize * 0.34
            let dotR = w * 0.068
            context.fill(
                Path(ellipseIn: CGRect(x: dotX - dotR, y: row1Y - dotR, width: dotR * 2, height: dotR * 2)),
                with: fg
            )
            var row1Line = Path()
            row1Line.move(to: CGPoint(x: boxLeft + boxSize * 0.48, y: row1Y))
            row1Line.addLine(to: CGPoint(x: boxLeft + boxSize * 0.76, y: row1Y))
            context.stroke(
                row1Line,
                with: fg,
                style: StrokeStyle(lineWidth: stroke * 0.85, lineCap: .round)
            )

            // Row 2: hollow circle + short horizontal line
            let row2Y = boxTop + boxSize * 0.66
            let ringR = dotR * 0.92
            context.stroke(
                Path(ellipseIn: CGRect(x: dotX - ringR, y: row2Y - ringR, width: ringR * 2, height: ringR * 2)),
                with: fg,
                lineWidth: stroke * 0.78
            )
            var row2Line = Path()
            row2Line.move(to: CGPoint(x: boxLeft + boxSize * 0.48, y: row2Y))
            row2Line.addLine(to: CGPoint(x: boxLeft + boxSize * 0.64, y: row2Y))
            context.stroke(
                row2Line,
                with: fg,
                style: StrokeStyle(lineWidth: stroke * 0.85, lineCap: .round)
            )

            // Bottom-right "+" badge: clear halo, solid circle, clear plus
            let badgeCx = w * 0.73
            let badgeCy = h * 0.73
            let badgeR = w * 0.23
            let haloR = badgeR + stroke * 0.75

            var clearCtx = context
            clearCtx.blendMode = .clear
            clearCtx.fill(
                Path(ellipseIn: CGRect(x: badgeCx - haloR, y: badgeCy - haloR, width: haloR * 2, height: haloR * 2)),
                with: .color(.white)
            )

            context.fill(
                Path(ellipseIn: CGRect(x: badgeCx - badgeR, y: badgeCy - badgeR, width: badgeR * 2, height: badgeR * 2)),
                with: fg
            )

            let plusHalf = badgeR * 0.52
            let plusStroke = stroke * 0.82
            var plusPath = Path()
            plusPath.move(to: CGPoint(x: badgeCx - plusHalf, y: badgeCy))
            plusPath.addLine(to: CGPoint(x: badgeCx + plusHalf, y: badgeCy))
            plusPath.move(to: CGPoint(x: badgeCx, y: badgeCy - plusHalf))
            plusPath.addLine(to: CGPoint(x: badgeCx, y: badgeCy + plusHalf))
            clearCtx.stroke(
                plusPath,
                with: .color(.white),
                style: StrokeStyle(lineWidth: plusStroke, lineCap: .round)
            )
        }
        .frame(width: 22, height: 22)
        .compositingGroup()
    }
}

/// Add-widget toolbar icon: 2x2 grid, top-left filled, top-right/bottom-left hollow, bottom-right a plus.
private struct AddWidgetToolbarIcon: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width
            let stroke = w * 0.088
            let pad = w * 0.06
            let gap = w * 0.12
            let cell = (w - pad * 2 - gap) / 2
            let corner = cell * 0.3
            let fg: GraphicsContext.Shading = .foreground

            context.fill(
                Path(roundedRect: CGRect(x: pad, y: pad, width: cell, height: cell), cornerRadius: corner),
                with: fg
            )
            context.stroke(
                Path(roundedRect: CGRect(x: pad + cell + gap, y: pad, width: cell, height: cell), cornerRadius: corner),
                with: fg,
                lineWidth: stroke
            )
            context.stroke(
                Path(roundedRect: CGRect(x: pad, y: pad + cell + gap, width: cell, height: cell), cornerRadius: corner),
                with: fg,
                lineWidth: stroke
            )

            let cx = pad + cell + gap + cell / 2
            let cy = pad + cell + gap + cell / 2
            let half = cell * 0.46
            let plusStroke = stroke * 1.05
            var plusPath = Path()
            plusPath.move(to: CGPoint(x: cx - half, y: cy))
            plusPath.addLine(to: CGPoint(x: cx + half, y: cy))
            plusPath.move(to: CGPoint(x: cx, y: cy - half))
            plusPath.addLine(to: CGPoint(x: cx, y: cy + half))
            context.stroke(
                plusPath,
                with: fg,
                style: StrokeStyle(lineWidth: plusStroke, lineCap: .round)
            )
        }
        .frame(width: 22, height: 22)
        .compositingGroup()
    }
}

/// One Apple Reminders account's lists on the home screen.
struct HomeExternalAccountGroup: Identifiable {
    var id: String
    var title: String
    var lists: [ReminderList]
}
