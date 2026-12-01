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
    @StateObject private var editReorder = ListRowReorder()
    @StateObject private var homeReorder = ListRowReorder()
    @State private var newGroupMembers: [String] = []
    @State private var homeWidth: CGFloat = 390
    @AppStorage("home.tagsExpanded") private var tagsExpanded = true
    @AppStorage("home.sidebarMode") private var sidebarMode = false
    @Environment(\.appUtilityDestination) private var utilityDestination
    @State private var effectiveSidebarMode = UserDefaults.standard.bool(forKey: "home.sidebarMode")

    private enum HomeSheet: Identifiable {
        case newReminder
        case editReminder(String)
        case newList
        case listInfo(String)
        case recentlyDeleted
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
            case .recentlyDeleted: "recently-deleted"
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
            if effectiveSidebarMode || horizontalSizeClass == .regular {
                SidebarHomeView(
                    lists: sidebarDragLists, expandedGroups: $expandedGroups,
                    reorder: homeReorder, dragActions: homeDragActions(for:)
                )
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
                    if newGroupMembers.isEmpty { store.addGroup(name: groupName) }
                    else { store.createHomeGroup(name: groupName, listIds: newGroupMembers) }
                }
                groupName = ""; newGroupMembers = []
            }
        }
    }

    private var standardHome: some View {
        NavigationStack(path: $path) {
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
                if isPixel { HomePixelTrack() } else { colorScheme == .dark ? Color.black : Color(argb: 0xFFF2F1F6) }
            }
            .background {
                GeometryReader { geometry in
                    Color.clear.onAppear { homeWidth = geometry.size.width }
                        .onChange(of: geometry.size.width) { _, width in homeWidth = width }
                }
            }
            .navigationTitle("Lists")
            .appUtilityNavigation()
            .navigationBarTitleDisplayMode(.inline)
            // Android: search opens a bar at the bottom of the screen, not under the title.
            .bottomSearchBar(isPresented: $searchPresented, text: $searchText)
            .toolbar { toolbarContent }
            .chromeAddAction(.reminders, id: "home", enabled: !store.reminderLists.isEmpty, rootOnly: true) {
                sheet = .newReminder
            }
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case .list(let id):
                    if store.list(id: id)?.isSmartList == true {
                        CustomSmartListView(listId: id)
                    } else {
                        ListDetailView(listId: id)
                    }
                case .smart(let kind): SmartListDetailView(kind: kind)
                case .group(let id): SidebarGroupView(groupId: id) { path.append(.list($0)) }
                }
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
                        path.append(.smart(kind))
                    }
                    .contentShape(.contextMenuPreview, previewShape)
                    .contextMenu {
                        Button { store.setSmartListVisible(kind, visible: false) } label: {
                            Label("Hide", systemImage: "eye.slash")
                        }
                    }
                } else if cardId.hasPrefix("pinned:"), let list = store.list(id: String(cardId.dropFirst(7))) {
                    let palette = HomeCardPalette.forList(list.colorArgb)
                    Button { path.append(.list(list.id)) } label: {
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
        .environment(\.appSkin, appSkin)
        .environment(\.pixelPalette, pixelPalette)
    }

    private var homeList: some View {
        List {
            if isEditingLists {
                editSmartSection
                editUserListsSection
            } else {
                Section {
                    HomeCardGridHost(content: homeCardGrid)
                        .listRowInsets(isPixel ? EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20) : EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                if isPixel {
                    pixelListsSection
                } else {
                Section {
                    ForEach(visibleHomeDragLists) { item in
                        if item.isGroup {
                            homeGroupRow(item)
                        } else {
                            listRow(item, indent: item.parentGroupId == nil ? 0 : 16)
                        }
                    }
                    .onRowMove(visibleHomeDragLists.map(\.id)) { id in store.list(id: id).map { homeDragActions(for: $0) } }
                    if !store.recentlyDeleted.isEmpty {
                        Button { sheet = .recentlyDeleted } label: {
                            HStack(spacing: 12) {
                                ListIconCircle(color: .gray, systemImage: "trash.fill")
                                Text("Recently Deleted").foregroundStyle(.primary)
                                Spacer()
                                Text(store.recentlyDeleted.count, format: .number).foregroundStyle(.secondary)
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                    }
                } header: {
                    Text("My Lists").font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.primary).textCase(nil)
                }
                }
                if !store.allTags.isEmpty { homeTagsSection }
            }
        }
        .homeListStyle(pixel: isPixel)
        .todoNativeTopScrollEdge()
        .safeAreaPadding(.bottom, searchPresented ? 72 : 0)
        .listSectionSpacing(24)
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
        return Section {
            ForEach(cards, id: \.self) { id in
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
                    .frame(minHeight: 44).contentShape(Rectangle())
                    .homePixelRow(first: id == cards.first, last: id == cards.last)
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
                    .frame(minHeight: 44).contentShape(Rectangle())
                    .homePixelRow(first: id == cards.first, last: id == cards.last)
                    .listRowDrag(editReorder, id: id, actions: editDragActions(for: id))
                    .opacity(editRowIsLifted(id) ? 0 : 1)
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button { store.unpinHomeList(list.id) } label: { Label("Unpin List", systemImage: "pin.slash") }.tint(.orange)
                    }
                }
            }
            .onRowMove(cards) { editDragActions(for: $0) }
            Color.clear.frame(height: 8).contentShape(Rectangle()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                .listRowDrag(editReorder, id: Self.editCardsEnd)
        }
    }

    private var editUserListsSection: some View {
        let lists = editListPreview
        return Section {
            ForEach(lists) { list in
                let dragId = "list:" + list.id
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
                    Button { sheet = list.isSmartList ? .smartListEditor(list.id) : .listInfo(list.id) } label: {
                        Image(systemName: "info.circle").foregroundStyle(.blue)
                    }.buttonStyle(.plain)
                    Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
                .homePixelRow(first: list.id == lists.first?.id, last: list.id == lists.last?.id)
                .background {
                    if editReorder.landing?.target == dragId && editReorder.landing?.position == .inside {
                        RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.12))
                    }
                }
                .listRowDrag(editReorder, id: dragId, actions: editDragActions(for: dragId))
                .opacity(editRowIsLifted(dragId) ? 0 : 1)
                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                    if !list.isGroup {
                        Button { store.pinHomeList(list.id) } label: { Label("Pin List", systemImage: "pin.fill") }.tint(.orange)
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) { if list.isGroup { pendingGroupDelete = list } else { pendingDelete = list } } label: { Label("Delete", systemImage: "trash") }
                    Button { sheet = list.isSmartList ? .smartListEditor(list.id) : .listInfo(list.id) } label: { Label("Info", systemImage: "info.circle") }.tint(.gray)
                }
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
            .onRowMove(lists.map { "list:" + $0.id }) { editDragActions(for: $0) }
            Color.clear.frame(height: 8).contentShape(Rectangle())
                .listRowDrag(editReorder, id: Self.editListsEnd)
        } header: {
            if isPixel {
                HomePixelHeader(title: String(localized: "My Lists")).homeHeaderRowStyle(top: 8)
            } else {
                Text("My Lists").font(.system(size: 22, weight: .bold)).foregroundStyle(.primary).textCase(nil)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        // Android phone home has no leading button; the sidebar toggle only exists in the wide
        // (tablet) layout, so iPad keeps it.
        if horizontalSizeClass == .regular {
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
                Button { sheet = .newList } label: { Image(systemName: "list.bullet.rectangle.portrait") }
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
                    Image(systemName: "list.bullet.rectangle.portrait")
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
        case .recentlyDeleted:
            RecentlyDeletedView()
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
                path.append(route)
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
        .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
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
        return lists
            .filter { $0.parentGroupId.map { !groupIDs.contains($0) } ?? true }
            .flatMap { list in
                guard list.isGroup, expandedGroups.contains(list.id) else { return [list] }
                return [list] + lists.filter { $0.parentGroupId == list.id }
            }
    }

    private var sidebarDragLists: [ReminderList] {
        let pinned = Set(store.pinnedListIds)
        var unpinned = previewHomeLists.makeIterator()
        return store.lists.map { pinned.contains($0.id) ? $0 : unpinned.next() ?? $0 }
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
                !store.pinnedListIds.contains(target) &&
                    (!list.isGroup || store.list(id: target)?.parentGroupId != list.id)
            },
            canHold: { _ in !list.isGroup },
            didHold: { target in
                if store.list(id: target)?.isGroup == true { expandedGroups.insert(target) }
            },
            commit: { drop in
                if drop.position == .inside, store.list(id: drop.target)?.isGroup == false,
                   store.list(id: drop.source)?.isGroup == false {
                    newGroupMembers = [drop.source, drop.target]
                    groupName = ""
                    showNewGroup = true
                } else if let move = homeMove(for: drop) {
                    store.moveHomeList(drop.source, before: move.before, into: move.group)
                }
            }
        )
    }

    @ViewBuilder private func homeDropHighlight(_ id: String) -> some View {
        if homeReorder.landing?.target == id && homeReorder.landing?.position == .inside {
            RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.12))
        }
    }

    private func homeGroupRow(_ group: ReminderList) -> some View {
        let expanded = expandedGroups.contains(group.id)
        let children = userLists.filter { $0.parentGroupId == group.id }
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                if expanded { expandedGroups.remove(group.id) } else { expandedGroups.insert(group.id) }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "folder.fill").foregroundStyle(.secondary).frame(width: 32)
                Text(group.name).fontWeight(.bold).lineLimit(1)
                Spacer()
                Text(children.reduce(0) { $0 + ($1.isSmartList ? store.customSmartReminders(for: $1).count : $1.incompleteCount) }, format: .number)
                    .foregroundStyle(.secondary)
                    .opacity(expanded ? 0 : 1)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .background { homeDropHighlight(group.id) }
        }
        .buttonStyle(.plain)
        .listRowDrag(homeReorder, id: group.id, actions: homeDragActions(for: group))
        .opacity(homeReorder.source == group.id ? 0 : 1)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { pendingGroupDelete = group } label: { Label("Delete", systemImage: "trash") }
        }
        .contextMenu {
            Button(role: .destructive) { pendingGroupDelete = group } label: {
                Label("Delete Group", systemImage: "trash")
            }
        }
    }

    private func listRow(_ list: ReminderList, indent: CGFloat = 0) -> some View {
        let pinned = store.pinnedListIds.contains(list.id)
        return NavigationLink(value: HomeRoute.list(list.id)) {
            HomeListRow(list: list, indent: indent)
                .background { homeDropHighlight(list.id) }
        }
        .listRowDrag(homeReorder, id: list.id, actions: homeDragActions(for: list))
        .opacity(homeReorder.source == list.id ? 0 : 1)
            // Android right swipe: yellow pin pill; a full swipe pins.
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button { withAnimation { store.togglePinned(list.id) } } label: {
                    Label(pinned ? "Unpin List" : "Pin List", systemImage: pinned ? "pin.slash.fill" : "pin.fill")
                }.tint(Color(argb: 0xFFFFD60A))
            }
            // Android left swipe: Info · Delete; a full swipe deletes (with confirmation).
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive) { pendingDelete = list } label: {
                    Label("Delete", systemImage: "trash")
                }
                Button { sheet = list.isSmartList ? .smartListEditor(list.id) : .listInfo(list.id) } label: {
                    Label("Info", systemImage: "info.circle")
                }.tint(Color(argb: colorScheme == .dark ? 0xFF46454A : 0xFF8E8E93))
            }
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
        Section {
            HomePixelHeader(title: String(localized: "My Lists")).homeHeaderRowStyle()
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                pixelListEntryRow(entry)
                    .homePixelRow(first: index == 0, last: index == total - 1, ruleInset: entry.depth == 0 ? 60 : 76)
            }
            .onRowMove(entries.map { $0.list.id }) { id in store.list(id: id).map { homeDragActions(for: $0) } }
            if hasDeleted {
                Button { sheet = .recentlyDeleted } label: {
                    HStack(spacing: 12) {
                        ListIconCircle(color: .gray, systemImage: "trash.fill")
                        Text("Recently Deleted")
                        Spacer()
                        Text(store.recentlyDeleted.count, format: .number).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .homePixelRow(first: total == 1, last: true)
            }
        }
    }

    @ViewBuilder func pixelListEntryRow(_ entry: HomePixelListEntry) -> some View {
        if entry.list.isGroup {
            homeGroupRow(entry.list)
        } else {
            listRow(entry.list, indent: entry.depth == 0 ? 0 : 16)
        }
    }


}
