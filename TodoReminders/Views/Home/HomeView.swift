import SwiftUI

/// Root screen: smart list grid, "My Lists", search, and the bottom New Reminder / Add List bar.
struct HomeView: View {
    @EnvironmentObject private var store: ReminderStore

    @State private var path: [HomeRoute] = []
    @State private var searchText = ""
    @State private var sheet: HomeSheet?
    @State private var pendingDelete: ReminderList?
    @State private var pendingGroupDelete: ReminderList?
    @State private var showNewGroup = false
    @State private var groupName = ""

    private enum HomeSheet: Identifiable {
        case newReminder
        case editReminder(String)
        case newList
        case listInfo(String)
        case recentlyDeleted
        case templates
        case tags
        case smartListEditor(String?)
        case navigation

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
            case .navigation: "navigation"
            }
        }
    }

    private let gridColumns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    private var userLists: [ReminderList] { store.lists.filter { !$0.isGroup } }
    private var groups: [ReminderList] { store.lists.filter(\.isGroup) }
    private var ungroupedLists: [ReminderList] {
        let groupIds = Set(groups.map(\.id))
        return userLists.filter { list in
            guard let parent = list.parentGroupId else { return true }
            return !groupIds.contains(parent)
        }
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if isSearching {
                    HomeSearchResults(query: searchText) { reminderId in
                        sheet = .editReminder(reminderId)
                    }
                } else {
                    homeList
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Lists")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always))
            .toolbar { toolbarContent }
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case .list(let id):
                    if store.list(id: id)?.isSmartList == true {
                        CustomSmartListView(listId: id)
                    } else {
                        ListDetailView(listId: id)
                    }
                case .smart(let kind): SmartListDetailView(kind: kind)
                }
            }
        }
        .sheet(item: $sheet) { sheet in
            sheetContent(sheet)
                .environmentObject(store)
        }
    }

    // MARK: - Home content

    private var homeList: some View {
        List {
            Section {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(store.orderedSmartLists.filter { store.isSmartListVisible($0) }) { kind in
                        SmartListCard(kind: kind, count: store.count(for: kind)) {
                            path.append(.smart(kind))
                        }
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            if !userLists.isEmpty || !groups.isEmpty {
                Section("My Lists") {
                    ForEach(ungroupedLists) { list in listRow(list) }
                        .onMove(perform: moveUngroupedLists)
                    ForEach(groups) { group in
                        DisclosureGroup {
                            ForEach(userLists.filter { $0.parentGroupId == group.id }) { list in
                                listRow(list)
                            }
                        } label: {
                            Label(group.name, systemImage: "folder.fill")
                        }
                        .contextMenu {
                            Button(role: .destructive) { pendingGroupDelete = group } label: {
                                Label("Delete Group", systemImage: "trash")
                            }
                        }
                    }
                }
                .headerProminence(.increased)
            }
        }
        .listStyle(.insetGrouped)
        .alert("New Group", isPresented: $showNewGroup) {
            TextField("Group Name", text: $groupName)
            Button("Cancel", role: .cancel) { groupName = "" }
            Button("Add") { store.addGroup(name: groupName); groupName = "" }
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

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { sheet = .navigation } label: { Image(systemName: "sidebar.left") }
                .accessibilityLabel("Show Sidebar")
        }
        ToolbarItem(placement: .principal) {
            // Apple Reminders shows no title on the home screen; "Lists" is kept for the back button.
            Text(verbatim: "")
        }
        if !isSearching {
            ToolbarItemGroup(placement: .topBarTrailing) {
                EditButton()
                Menu {
                    Button { showNewGroup = true } label: {
                        Label("New Group", systemImage: "folder.badge.plus")
                    }
                    Button { sheet = .recentlyDeleted } label: {
                        Label("Recently Deleted", systemImage: "trash")
                    }
                    Button { sheet = .templates } label: {
                        Label("Templates", systemImage: "doc.on.doc")
                    }
                    Button { sheet = .tags } label: {
                        Label("Tags", systemImage: "number")
                    }
                    Button { sheet = .smartListEditor(nil) } label: {
                        Label("New Smart List", systemImage: "line.3.horizontal.decrease.circle")
                    }
                    Divider()
                    AppUtilityMenuItems()
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            Button {
                sheet = .newReminder
            } label: {
                Label("New Reminder", systemImage: "plus.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .fontWeight(.bold)
            }
            .disabled(store.reminderLists.isEmpty)

            Spacer()

            Button("Add List") {
                sheet = .newList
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
            CustomSmartListEditor(listId: id)
        case .navigation:
            ReminderNavigationDrawer { route in
                self.sheet = nil
                path.append(route)
            }
        }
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

    private func listRow(_ list: ReminderList) -> some View {
        NavigationLink(value: HomeRoute.list(list.id)) { HomeListRow(list: list) }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) { pendingDelete = list } label: {
                    Label("Delete", systemImage: "trash")
                }
                Button { sheet = list.isSmartList ? .smartListEditor(list.id) : .listInfo(list.id) } label: {
                    Label("Info", systemImage: "info.circle")
                }.tint(.gray)
            }
            .contextMenu {
                Button {
                    sheet = list.isSmartList ? .smartListEditor(list.id) : .listInfo(list.id)
                } label: {
                    Label("Show List Info", systemImage: "info.circle")
                }
                if !list.isSmartList {
                    Button { store.togglePinned(list.id) } label: {
                        Label(store.pinnedListIds.contains(list.id) ? "Unpin List" : "Pin List",
                              systemImage: store.pinnedListIds.contains(list.id) ? "pin.slash.fill" : "pin.fill")
                    }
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
                    Label("Delete List", systemImage: "trash")
                }
            }
    }

}

#Preview {
    HomeView()
        .environmentObject(ReminderStore())
}
