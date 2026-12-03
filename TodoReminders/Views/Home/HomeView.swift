import SwiftUI

/// Root screen: smart list grid, "My Lists", search, and the bottom New Reminder / Add List bar.
struct HomeView: View {
    @EnvironmentObject private var store: ReminderStore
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
    @AppStorage("home.sidebarMode") private var sidebarMode = false
    @Environment(\.appUtilityDestination) private var utilityDestination
    @State private var effectiveSidebarMode = UserDefaults.standard.bool(forKey: "home.sidebarMode")

    /// Set when this home page is a sidebar (the iPad app sidebar or the sidebar-home column, as on
    /// Android): it looks the same as the ordinary home, but list taps open in the content column.
    var sidebarOpen: ((HomeRoute) -> Void)? = nil
    /// False when an enclosing NavigationSplitView column already supplies the navigation bar.
    var ownsNavigationStack = true
    /// The iPad app sidebar's leading button, which collapses it.
    var onCollapseSidebar: (() -> Void)? = nil
    private var inSidebar: Bool { sidebarOpen != nil }

    init(
        sidebarOpen: ((HomeRoute) -> Void)? = nil,
        ownsNavigationStack: Bool = true,
        onCollapseSidebar: (() -> Void)? = nil
    ) {
        self.sidebarOpen = sidebarOpen
        self.ownsNavigationStack = ownsNavigationStack
        self.onCollapseSidebar = onCollapseSidebar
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
    private var groups: [ReminderList] { store.lists.filter(\.isGroup) }
    private var ungroupedLists: [ReminderList] {
        let groupIds = Set(groups.map(\.id))
        return userLists.filter { list in
            guard !store.pinnedListIds.contains(list.id) else { return false }
            guard let parent = list.parentGroupId else { return true }
            return !groupIds.contains(parent)
        }
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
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
        }
    }

    // MARK: - Home content

    private var homeCardGrid: some View {
        let previewShape = RoundedRectangle(cornerRadius: isPixel ? 0 : 16, style: .continuous)
        return LazyVGrid(columns: gridColumns, spacing: 8) {
            ForEach(store.orderedHomeCardIds, id: \.self) { cardId in
                if let kind = SmartListKind(rawValue: cardId), store.isSmartListVisible(kind) {
                    SmartListCard(kind: kind, count: store.count(for: kind)) {
                        open(.smart(kind))
                    }
                    .contentShape(.contextMenuPreview, previewShape)
                    .contextMenu {
                        Button { store.setSmartListVisible(kind, visible: false) } label: {
                            Label("Hide", systemImage: "eye.slash")
                        }
                    }
                } else if cardId.hasPrefix("pinned:"), let list = store.list(id: String(cardId.dropFirst(7))) {
                    let palette = HomeCardPalette.forList(list.colorArgb)
                    Button { open(.list(list.id)) } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(alignment: .top) {
                                Image(systemName: list.icon).font(.system(size: 25, weight: .semibold))
                                Spacer(minLength: 4)
                                HomeCountLabel(count: list.isSmartList ? store.customSmartReminders(for: list).count : list.incompleteCount)
                            }
                            Spacer(minLength: 0)
                            Text(list.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading).frame(height: 80)
                        .foregroundStyle(.white)
                        .background { HomeCardGradient(colors: palette.colors, centerX: palette.centerX) }
                        .contentShape(previewShape)
                    }
                    .buttonStyle(HomeCardPressStyle(pixel: isPixel))
                    .contentShape(.contextMenuPreview, previewShape)
                    .contextMenu {
                        Button { sheet = list.isSmartList ? .smartListEditor(list.id) : .listInfo(list.id) } label: {
                            Label("Show List Info", systemImage: "info.circle")
                        }
                        Button { store.unpinHomeList(list.id) } label: {
                            Label("Unpin List", systemImage: "pin.slash.fill")
                        }
                        Button(role: .destructive) { pendingDelete = list } label: {
                            Label("Delete List", systemImage: "trash").foregroundStyle(.red)
                        }
                    }
                }
            }
        }
        .environment(\.locale, locale)
        .environment(\.colorScheme, colorScheme)
        .environment(\.appSkin, appSkin)
        .environment(\.pixelPalette, pixelPalette)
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

                    if isPixel {
                        pixelListsSection
                            .padding(.horizontal, 20)
                    } else {
                        normalListsSection
                            .padding(.horizontal, 20)
                    }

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
        let roots = store.lists.filter { item in
            !store.pinnedListIds.contains(item.id) &&
            (item.parentGroupId == nil || !groups.contains { $0.id == item.parentGroupId })
        }
        return roots.flatMap { item -> [ReminderList] in
            guard item.isGroup else { return [item] }
            return [item] + store.lists.filter { $0.parentGroupId == item.id && !store.pinnedListIds.contains($0.id) }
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
                                withAnimation { store.setSmartListVisible(kind, visible: !store.isSmartListVisible(kind)) }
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
                        .contextMenu {
                            if !list.isGroup {
                                Button { store.pinHomeList(list.id) } label: { Label("Pin List", systemImage: "pin.fill") }
                                Menu("Move to Group") {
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

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        // Android phone home has no leading button; the sidebar toggle only exists in the wide
        // (tablet) layout, so iPad keeps it.
        if let onCollapseSidebar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: onCollapseSidebar) { Image(systemName: "sidebar.left") }
                    .tint(.primary)
                    .accessibilityLabel("Hide Sidebar")
            }
        } else if horizontalSizeClass == .regular && !inSidebar {
            ToolbarItem(placement: .topBarLeading) {
                Button { sheet = .navigation } label: { Image(systemName: "sidebar.left") }
                    .accessibilityLabel("Show Sidebar")
            }
        }
        ToolbarItem(placement: .principal) {
            // Apple Reminders shows no title on the home screen; "Lists" is kept for the back button.
            Text(verbatim: "")
        }
        if isEditingLists {
            // Android edit mode: New Group + New List share one capsule, Done is a separate blue ✓.
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { newGroupMembers = []; showNewGroup = true } label: { Image(systemName: "rectangle.stack.badge.plus") }
                    .tint(.primary)
                    .accessibilityLabel("New Group")
                Button { sheet = .newList } label: { NewListToolbarIcon() }
                    .tint(.primary)
                    .accessibilityLabel("Add List")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button { withAnimation { isEditingLists = false } } label: {
                    Image(systemName: "checkmark")
                }
                .tint(Color(argb: 0xFF0A84FF))
                .accessibilityLabel("Done")
            }
        } else if !searchPresented && !isSearching {
            // Android home pill: New List · More · Search. Hidden while the search bar is open.
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { sheet = .newList } label: {
                    NewListToolbarIcon()
                }
                .tint(.primary)
                .accessibilityLabel("Add List")
                Menu {
                    // Android order: Edit Lists, Templates, Join Shared List | Sync, Settings.
                    Button { withAnimation { isEditingLists = true } } label: {
                        Label("Edit Lists", systemImage: "pencil")
                    }
                    Button { sheet = .templates } label: {
                        Label("Templates", systemImage: "doc.on.doc")
                    }
                    Button { openUtility(.shared) } label: {
                        Label("Join Shared List", systemImage: "square.and.arrow.up")
                    }
                    Divider()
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
        }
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
                        RoundedRectangle(cornerRadius: 18).fill(Color(uiColor: .secondarySystemGroupedBackground))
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
                    if isPixel { PixelChipBackground(fill: fill) } else { Capsule().fill(fill) }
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
                guard target != list.id, !store.pinnedListIds.contains(target) else { return false }
                if list.isGroup {
                    return store.list(id: target)?.parentGroupId != list.id
                }
                return true
            },
            isSourcePlaceholder: { target in
                target == list.id || (list.isGroup && store.list(id: target)?.parentGroupId == list.id)
            },
            canHold: { target in
                !list.isGroup && !store.pinnedListIds.contains(target) && target != list.id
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
                .fill(Color.accentColor.opacity(0.16))
                .overlay {
                    if mergeLists {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1.5)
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
            homeCardGroup(firstCount: items.count + (hasDeleted ? 1 : 0)) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    VStack(spacing: 0) {
                        if index > 0 {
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
                    if !items.isEmpty { homeRowSeparator(inset: 60, isPixel: false) }
                    recentlyDeletedRow(first: items.isEmpty, last: true)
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
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: isPixel ? 0 : 18, style: .continuous))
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
        .contextMenu {
            Button(role: .destructive) { pendingGroupDelete = group } label: {
                Label("Delete Group", systemImage: "trash")
            }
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
        let pinned = store.pinnedListIds.contains(list.id)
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
                withAnimation { store.togglePinned(list.id) }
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
        .contextMenu {
            Button {
                sheet = list.isSmartList ? .smartListEditor(list.id) : .listInfo(list.id)
            } label: {
                Label("Show List Info", systemImage: "info.circle")
            }
            Button { store.togglePinned(list.id) } label: {
                Label(store.pinnedListIds.contains(list.id) ? "Unpin List" : "Pin List",
                      systemImage: store.pinnedListIds.contains(list.id) ? "pin.slash.fill" : "pin.fill")
            }
            if !groups.isEmpty {
                Menu("Move to Group") {
                    Button("None") { store.moveList(list.id, toGroup: nil) }
                    ForEach(groups) { group in
                        Button(group.name) { store.moveList(list.id, toGroup: group.id) }
                    }
                }
            }
            Button(role: .destructive) { pendingDelete = list } label: {
                Label("Delete List", systemImage: "trash").foregroundStyle(.red)
            }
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
