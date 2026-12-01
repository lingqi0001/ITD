import SwiftUI

/// The sidebar and its detail share the same stores as the regular reminders home.
struct SidebarHomeView: View {
    let lists: [ReminderList]
    @Binding var expandedGroups: Set<String>
    @ObservedObject var reorder: ListRowReorder
    let dragActions: (ReminderList) -> ListRowDragActions

    @EnvironmentObject private var store: ReminderStore
    @Environment(\.openAppUtility) private var openUtility
    @Environment(\.appChrome) private var chrome
    @Environment(\.appUtilityDestination) private var utilityDestination
    @AppStorage("home.sidebarRoute") private var defaultRoute = "smart:today"
    @State private var selected: HomeRoute?
    @State private var appliedDefault = ""
    @State private var detailPath: [HomeRoute] = []
    @State private var visibility: NavigationSplitViewVisibility = .automatic
    @State private var compactColumn: NavigationSplitViewColumn = .detail
    @State private var showNewList = false
    @State private var showSmartLists = false
    @State private var showTemplates = false

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility, preferredCompactColumn: $compactColumn) {
            List {
                Section {
                    ForEach(store.orderedSmartLists.filter { store.isSmartListVisible($0) }) { kind in
                        Button { select(.smart(kind)) } label: {
                            HStack {
                                SmartListIcon(kind: kind)
                                Text(LocalizedStringKey(kind.englishTitle)).foregroundStyle(.primary)
                                Spacer()
                                if kind.showsCount { Text(store.count(for: kind), format: .number).foregroundStyle(.secondary) }
                            }
                        }
                        .homePixelPlainRow()
                    }
                }
                Section("My Lists") {
                    let groupIDs = Set(lists.filter(\.isGroup).map(\.id))
                    let roots = lists.filter { $0.parentGroupId.map { !groupIDs.contains($0) } ?? true }
                    ForEach(roots) { list in
                        if list.isGroup {
                            DisclosureGroup(isExpanded: groupExpanded(list.id)) {
                                Button { select(.group(list.id)) } label: {
                                    Label("All Lists", systemImage: "folder")
                                }
                                let children = lists.filter { !$0.isGroup && $0.parentGroupId == list.id }
                                ForEach(children) { child in
                                    listButton(child)
                                }
                                .onRowMove(children.map(\.id), actions: moveActions)
                            } label: {
                                Label(list.name, systemImage: "folder.fill")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .listRowDrag(reorder, id: list.id, actions: dragActions(list))
                                    .opacity(reorder.source == list.id ? 0 : 1)
                            }
                            .homePixelPlainRow()
                        } else {
                            listButton(list)
                        }
                    }
                    .onRowMove(roots.map(\.id), actions: moveActions)
                }
            }
            .homePixelListChrome()
            .todoNativeTopScrollEdge()
            .navigationTitle("Lists")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showNewList = true } label: { Label("Add List", systemImage: "plus") }
                        Button { showSmartLists = true } label: { Label("Smart List Settings", systemImage: "slider.horizontal.3") }
                        Button { showTemplates = true } label: { Label("Templates", systemImage: "doc.on.doc") }
                        Divider()
                        Button { openFromSidebar(.shared) } label: { Label("Join Shared List", systemImage: "square.and.arrow.up") }
                        Button { openFromSidebar(.sync) } label: { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
                        Button { openFromSidebar(.settings) } label: { Label("Settings", systemImage: "gearshape") }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .tint(.primary)
                }
            }
        } detail: {
            NavigationStack(path: $detailPath) {
                Group {
                    if let selected { destination(selected) }
                    else { ProgressView() }
                }
                .appUtilityNavigation()
                .sidebarToggleButton()
                .navigationDestination(for: HomeRoute.self) { destination($0) }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button { openUtility(.shared) } label: { Label("Join Shared List", systemImage: "square.and.arrow.up") }
                            Button { openUtility(.sync) } label: { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
                            Button { openUtility(.settings) } label: { Label("Settings", systemImage: "gearshape") }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .tint(.primary)
                        .accessibilityLabel("More")
                    }
                }
            }
        }
        .onAppear { if selected == nil { applyDefault() } }
        .onChange(of: chrome?.sidebarExpanded, initial: true) { _, expanded in
            visibility = expanded == true ? .detailOnly : .automatic
        }
        .onReceive(NotificationCenter.default.publisher(for: .openHomeRoute)) { note in
            if let route = note.object as? HomeRoute { select(route) }
        }
        .onChange(of: defaultRoute) { _, _ in
            if utilityDestination.wrappedValue == nil { applyDefault() }
        }
        .onChange(of: utilityDestination.wrappedValue) { _, utility in
            if utility == nil, appliedDefault != defaultRoute { applyDefault() }
        }
        .onChange(of: store.lists.map(\.id)) { _, _ in
            if case .list(let id) = selected, store.list(id: id) == nil { select(.smart(.today)) }
            if case .group(let id) = selected, store.list(id: id) == nil { select(.smart(.today)) }
        }
        .chromeDepth(.reminders, detailPath.count)
        .onChromePopToRoot(.reminders) { detailPath.removeAll() }
        .sheet(isPresented: $showNewList) { ListEditorView(listId: nil) }
        .sheet(isPresented: $showSmartLists) { SmartListSettingsView() }
        .sheet(isPresented: $showTemplates) { ListTemplatesView() }
    }

    private func listButton(_ list: ReminderList) -> some View {
        Button { select(.list(list.id)) } label: { HomeListRow(list: list) }
            .listRowDrag(reorder, id: list.id, actions: store.pinnedListIds.contains(list.id) ? nil : dragActions(list))
            .opacity(reorder.source == list.id ? 0 : 1)
            .homePixelPlainRow()
            .crossScreenListDropTarget(list: list, store: store)
    }

    private func moveActions(_ id: String) -> ListRowDragActions? {
        guard !store.pinnedListIds.contains(id), let list = store.list(id: id) else { return nil }
        return dragActions(list)
    }

    private func groupExpanded(_ id: String) -> Binding<Bool> {
        Binding(
            get: { expandedGroups.contains(id) },
            set: { expanded in
                if expanded { expandedGroups.insert(id) } else { expandedGroups.remove(id) }
            }
        )
    }

    private func select(_ route: HomeRoute) {
        selected = route
        detailPath.removeAll()
        compactColumn = .detail
    }

    private func openFromSidebar(_ utility: AppUtility) {
        compactColumn = .detail
        openUtility(utility)
    }

    private func applyDefault() {
        appliedDefault = defaultRoute
        select(resolvedDefault())
    }

    private func resolvedDefault() -> HomeRoute {
        if defaultRoute.hasPrefix("smart:"),
           let kind = SmartListKind(rawValue: String(defaultRoute.dropFirst(6))) { return .smart(kind) }
        if defaultRoute.hasPrefix("list:"),
           let list = store.list(id: String(defaultRoute.dropFirst(5))), !list.isGroup { return .list(list.id) }
        if defaultRoute.hasPrefix("group:"),
           let list = store.list(id: String(defaultRoute.dropFirst(6))), list.isGroup { return .group(list.id) }
        return .smart(.today)
    }

    @ViewBuilder private func destination(_ route: HomeRoute) -> some View {
        switch route {
        case .smart(let kind): SmartListDetailView(kind: kind)
        case .list(let id):
            if store.list(id: id)?.isSmartList == true { CustomSmartListView(listId: id) }
            else { ListDetailView(listId: id) }
        case .group(let id): SidebarGroupView(groupId: id) { detailPath.append(.list($0)) }
        }
    }
}

struct SidebarGroupView: View {
    @EnvironmentObject private var store: ReminderStore
    let groupId: String
    let openList: (String) -> Void

    var body: some View {
        List {
            ForEach(store.lists.filter { !$0.isGroup && $0.parentGroupId == groupId }) { list in
                Button { openList(list.id) } label: { HomeListRow(list: list) }
            }
        }
        .navigationTitle(store.list(id: groupId)?.name ?? String(localized: "Group"))
    }
}
