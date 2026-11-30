import SwiftUI
import UniformTypeIdentifiers

/// Root screen: smart list grid, "My Lists", search, and the bottom New Reminder / Add List bar.
struct HomeView: View {
    @EnvironmentObject private var store: ReminderStore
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
    @State private var draggingHomeItem: String?
    @State private var hoveredListId: String?
    @State private var hoverStartedAt: Date?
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

    private var homeList: some View {
        List {
            if isEditingLists {
                editSmartSection
                editUserListsSection
            } else {
            Section {
                LazyVGrid(columns: gridColumns, spacing: 8) {
                    ForEach(store.orderedHomeCardIds, id: \.self) { cardId in
                        if let kind = SmartListKind(rawValue: cardId), store.isSmartListVisible(kind) {
                            SmartListCard(kind: kind, count: store.count(for: kind)) {
                                path.append(.smart(kind))
                            }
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
                        }
                        .buttonStyle(HomeCardPressStyle(pixel: isPixel))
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
                .listRowInsets(isPixel ? EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20) : EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

                if isPixel {
                    pixelListsSection
                } else {
                Section {
                    ForEach(editableLists.filter { item in item.parentGroupId == nil || !groups.contains { $0.id == item.parentGroupId } }) { item in
                        if item.isGroup {
                            DisclosureGroup(isExpanded: expandedBinding(item.id)) {
                                ForEach(userLists.filter { $0.parentGroupId == item.id && !store.pinnedListIds.contains($0.id) }) { list in
                                    listRow(list)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "folder.fill").foregroundStyle(.secondary).frame(width: 32)
                                    Text(item.name).fontWeight(.bold)
                                    Spacer()
                                    let children = userLists.filter { $0.parentGroupId == item.id }
                                    Text(children.reduce(0) { $0 + ($1.isSmartList ? store.customSmartReminders(for: $1).count : $1.incompleteCount) }, format: .number)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .contextMenu {
                                Button(role: .destructive) { pendingGroupDelete = item } label: {
                                    Label("Delete Group", systemImage: "trash").foregroundStyle(.red)
                                }
                            }
                            .onDrag { draggingHomeItem = "list:" + item.id; return NSItemProvider(object: ("list:" + item.id) as NSString) }
                            .onDrop(of: [UTType.text], delegate: HomeListEditDropDelegate(dragging: $draggingHomeItem, hoveredListId: $hoveredListId, hoverStartedAt: $hoverStartedAt, targetId: item.id) { source, held in
                                dropList(source, onto: item, held: held)
                            })
                        } else {
                            listRow(item)
                        }
                    }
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
            if !store.allTags.isEmpty && isPixel {
                pixelTagsSection
            } else if !store.allTags.isEmpty {
                // Android home: a collapsible "Tags" header over a card of pill chips.
                Section {
                    if tagsExpanded {
                        TagFlowLayout(spacing: 8) {
                            tagChip("All Tags") { sheet = .tags }
                            ForEach(store.allTags, id: \.self) { tag in
                                tagChip(LocalizedStringKey("#" + tag)) { sheet = .tag(tag) }
                            }
                        }
                        .padding(.vertical, 6)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                } header: {
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { tagsExpanded.toggle() }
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
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            }
        }
        .homeListStyle(pixel: isPixel)
        .safeAreaPadding(.bottom, searchPresented ? 72 : 0)
        .listSectionSpacing(24)
        .onChange(of: hoveredListId) { _, id in
            // Android: hovering a dragged list over a group opens it.
            guard let id, groups.contains(where: { $0.id == id }) else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                if hoveredListId == id {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { _ = expandedGroups.insert(id) }
                }
            }
        }
        .alert("New Group", isPresented: $showNewGroup) {
            TextField("Group Name", text: $groupName)
            Button("Cancel", role: .cancel) { groupName = ""; newGroupMembers = [] }
            Button("Add") {
                if newGroupMembers.isEmpty { store.addGroup(name: groupName) }
                else { store.createHomeGroup(name: groupName, listIds: newGroupMembers) }
                groupName = ""; newGroupMembers = []
            }
        }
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

    private var editSmartSection: some View {
        Section {
            ForEach(store.orderedHomeCardIds, id: \.self) { id in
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
                    .homePixelRow(first: id == editSmartIds.first, last: id == editSmartIds.last)
                    .onDrag { draggingHomeItem = id; return NSItemProvider(object: id as NSString) }
                    .onDrop(of: [UTType.text], delegate: HomeEditDropDelegate(dragging: $draggingHomeItem) { source in
                        if source.hasPrefix("list:") { store.pinHomeList(String(source.dropFirst(5)), before: id) }
                        else { store.moveHomeCard(source, before: id) }
                    })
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
                    .homePixelRow(first: id == editSmartIds.first, last: id == editSmartIds.last)
                    .onDrag { draggingHomeItem = id; return NSItemProvider(object: id as NSString) }
                    .onDrop(of: [UTType.text], delegate: HomeEditDropDelegate(dragging: $draggingHomeItem) { source in
                        if source.hasPrefix("list:") { store.pinHomeList(String(source.dropFirst(5)), before: id) }
                        else { store.moveHomeCard(source, before: id) }
                    })
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button { store.unpinHomeList(list.id) } label: { Label("Unpin List", systemImage: "pin.slash") }.tint(.orange)
                    }
                }
            }
            Color.clear.frame(height: 8).contentShape(Rectangle()).listRowSeparator(.hidden).listRowBackground(Color.clear)
                .onDrop(of: [UTType.text], delegate: HomeEditDropDelegate(dragging: $draggingHomeItem) { source in
                    if source.hasPrefix("list:") { store.pinHomeList(String(source.dropFirst(5))) }
                    else { store.moveHomeCard(source, before: nil) }
                })
        }
    }

    private var editUserListsSection: some View {
        Section {
            ForEach(editableLists) { list in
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
                .homePixelRow(first: list.id == editableLists.first?.id, last: list.id == editableLists.last?.id)
                .onDrag { draggingHomeItem = dragId; return NSItemProvider(object: dragId as NSString) }
                .onDrop(of: [UTType.text], delegate: HomeListEditDropDelegate(dragging: $draggingHomeItem, hoveredListId: $hoveredListId, hoverStartedAt: $hoverStartedAt, targetId: list.id) { source, held in
                    dropList(source, onto: list, held: held)
                })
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
            Color.clear.frame(height: 8).contentShape(Rectangle())
                .onDrop(of: [UTType.text], delegate: HomeEditDropDelegate(dragging: $draggingHomeItem) { source in
                    let id = source.hasPrefix("pinned:") ? String(source.dropFirst(7)) : (source.hasPrefix("list:") ? String(source.dropFirst(5)) : "")
                    if !id.isEmpty { store.moveHomeList(id, before: nil, into: nil) }
                })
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
                    .accessibilityLabel("New Group")
                Button { sheet = .newList } label: { Image(systemName: "list.bullet.rectangle.portrait") }
                    .accessibilityLabel("Add List")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button { withAnimation { isEditingLists = false; draggingHomeItem = nil } } label: {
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
                .accessibilityLabel("More")
                Button { searchPresented = true } label: {
                    Image(systemName: "magnifyingglass")
                }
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

    /// Android `SwipeableListRow` drop rules: holding over a list makes a group, dropping on a
    /// group files the list inside it, otherwise the list is placed before the target.
    private func dropList(_ source: String, onto list: ReminderList, held: Bool) {
        let sourceId = source.hasPrefix("pinned:") ? String(source.dropFirst(7)) : (source.hasPrefix("list:") ? String(source.dropFirst(5)) : "")
        guard !sourceId.isEmpty, sourceId != list.id else { return }
        if held && !list.isGroup && store.list(id: sourceId)?.isGroup == false {
            newGroupMembers = [sourceId, list.id]
            showNewGroup = true
        } else if list.isGroup, store.list(id: sourceId)?.isGroup == false {
            store.moveHomeList(sourceId, before: nil, into: list.id)
        } else {
            let movingGroup = store.list(id: sourceId)?.isGroup == true
            store.moveHomeList(sourceId, before: list.id, into: movingGroup ? nil : list.parentGroupId)
        }
    }

    /// Android home: long press opens the menu; moving the finger past the menu lifts the row
    /// into a drag that reorders lists (hover-and-hold on another list creates a group).
    private func homeListDrag<V: View>(_ view: V, list: ReminderList) -> some View {
        let dragId = "list:" + list.id
        return view
            .onDrag { draggingHomeItem = dragId; return NSItemProvider(object: dragId as NSString) }
            .onDrop(of: [UTType.text], delegate: HomeListEditDropDelegate(dragging: $draggingHomeItem, hoveredListId: $hoveredListId, hoverStartedAt: $hoverStartedAt, targetId: list.id) { source, held in
                dropList(source, onto: list, held: held)
            })
    }

    private func listRow(_ list: ReminderList, indent: CGFloat = 0) -> some View {
        let pinned = store.pinnedListIds.contains(list.id)
        return homeListDrag(NavigationLink(value: HomeRoute.list(list.id)) { HomeListRow(list: list, indent: indent) }, list: list)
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

private struct HomeEditDropDelegate: DropDelegate {
    @Binding var dragging: String?
    let action: (String) -> Void

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        guard let source = dragging else { return false }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { action(source) }
        dragging = nil
        return true
    }
}

private struct HomeListEditDropDelegate: DropDelegate {
    @Binding var dragging: String?
    @Binding var hoveredListId: String?
    @Binding var hoverStartedAt: Date?
    let targetId: String
    let action: (String, Bool) -> Void

    func dropEntered(info: DropInfo) {
        hoveredListId = targetId
        hoverStartedAt = Date()
    }
    func dropExited(info: DropInfo) {
        if hoveredListId == targetId { hoveredListId = nil; hoverStartedAt = nil }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        guard let source = dragging else { return false }
        let held = hoveredListId == targetId && (hoverStartedAt.map { Date().timeIntervalSince($0) >= 0.35 } ?? false)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { action(source, held) }
        dragging = nil; hoveredListId = nil; hoverStartedAt = nil
        return true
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
    func expandedBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { expandedGroups.contains(id) },
            set: { open in
                if open { expandedGroups.insert(id) } else { expandedGroups.remove(id) }
            }
        )
    }

    var pixelListEntries: [HomePixelListEntry] {
        var out: [HomePixelListEntry] = []
        let roots = editableLists.filter { item in item.parentGroupId == nil || !groups.contains { $0.id == item.parentGroupId } }
        for item in roots {
            out.append(HomePixelListEntry(list: item, depth: 0))
            if item.isGroup, expandedGroups.contains(item.id) {
                for child in userLists where child.parentGroupId == item.id && !store.pinnedListIds.contains(child.id) {
                    out.append(HomePixelListEntry(list: child, depth: 1))
                }
            }
        }
        return out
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
        let item = entry.list
        if item.isGroup {
            let expanded = expandedGroups.contains(item.id)
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                    if expanded { expandedGroups.remove(item.id) } else { expandedGroups.insert(item.id) }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "folder.fill").foregroundStyle(.secondary).frame(width: 32)
                    Text(item.name).fontWeight(.bold).lineLimit(1)
                    Spacer()
                    Text(userLists.filter { $0.parentGroupId == item.id }.reduce(0) { $0 + ($1.isSmartList ? store.customSmartReminders(for: $1).count : $1.incompleteCount) }, format: .number)
                        .foregroundStyle(.secondary)
                        .opacity(expanded ? 0 : 1)
                        .animation(.easeInOut(duration: 0.2), value: expanded)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) { pendingGroupDelete = item } label: { Label("Delete", systemImage: "trash") }
            }
            .contextMenu {
                Button(role: .destructive) { pendingGroupDelete = item } label: {
                    Label("Delete Group", systemImage: "trash").foregroundStyle(.red)
                }
            }
            .onDrag { draggingHomeItem = "list:" + item.id; return NSItemProvider(object: ("list:" + item.id) as NSString) }
            .onDrop(of: [UTType.text], delegate: HomeListEditDropDelegate(dragging: $draggingHomeItem, hoveredListId: $hoveredListId, hoverStartedAt: $hoverStartedAt, targetId: item.id) { source, held in
                dropList(source, onto: item, held: held)
            })
        } else {
            listRow(item, indent: entry.depth == 0 ? 0 : 16)
        }
    }

    @ViewBuilder var pixelTagsSection: some View {
        Section {
            HomePixelHeader(title: String(localized: "Tags"), chevronExpanded: tagsExpanded) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { tagsExpanded.toggle() }
            }
            .homeHeaderRowStyle()
            if tagsExpanded {
                TagFlowLayout(spacing: 8) {
                    tagChip("All Tags") { sheet = .tags }
                    ForEach(store.allTags, id: \.self) { tag in
                        tagChip(LocalizedStringKey("#" + tag)) { sheet = .tag(tag) }
                    }
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .homePixelRow(first: true, last: true)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}
