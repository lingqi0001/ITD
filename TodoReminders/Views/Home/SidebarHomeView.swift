import SwiftUI

/// The sidebar and its detail share the same stores as the regular reminders home.
struct SidebarHomeView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.openAppUtility) private var openUtility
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
                    ForEach(store.lists.filter { list in
                        !list.isGroup && (list.parentGroupId == nil || !store.lists.contains { $0.isGroup && $0.id == list.parentGroupId })
                    }) { list in
                        listButton(list)
                    }
                    ForEach(store.lists.filter(\.isGroup)) { group in
                        DisclosureGroup {
                            Button { select(.group(group.id)) } label: {
                                Label("All Lists", systemImage: "folder")
                            }
                            ForEach(store.lists.filter { !$0.isGroup && $0.parentGroupId == group.id }) { list in
                                listButton(list)
                            }
                        } label: { Label(group.name, systemImage: "folder.fill") }
                        .homePixelPlainRow()
                    }
                }
            }
            .homePixelListChrome()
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
                }
            }
        } detail: {
            NavigationStack(path: $detailPath) {
                Group {
                    if let selected { destination(selected) }
                    else { ProgressView() }
                }
                .appUtilityNavigation()
                .navigationDestination(for: HomeRoute.self) { destination($0) }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button { openUtility(.shared) } label: { Label("Join Shared List", systemImage: "square.and.arrow.up") }
                            Button { openUtility(.sync) } label: { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
                            Button { openUtility(.settings) } label: { Label("Settings", systemImage: "gearshape") }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("More")
                    }
                }
            }
        }
        .onAppear { if selected == nil { applyDefault() } }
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
            .homePixelPlainRow()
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
