import SwiftUI

/// Sidebar home mode. The sidebar is the ordinary home page (same design as with the mode off);
/// on iPad that page lives in the app sidebar, so only the content column is shown here.
struct SidebarHomeView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.openAppUtility) private var openUtility
    @Environment(\.appUtilityDestination) private var utilityDestination
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage("home.sidebarRoute") private var defaultRoute = "smart:today"
    @State private var selected: HomeRoute?
    @State private var appliedDefault = ""
    @State private var detailPath: [HomeRoute] = []
    @State private var compactColumn: NavigationSplitViewColumn = .detail

    var body: some View {
        let _ = DiagLog.shared.count("SidebarHomeView.body")
        Group {
            if sizeClass == .regular {
                detailStack
            } else {
                NavigationSplitView(preferredCompactColumn: $compactColumn) {
                    HomeView(sidebarOpen: { select($0) }, ownsNavigationStack: false)
                        .environment(\.openAppUtility, OpenAppUtilityAction { item in
                            compactColumn = .detail
                            openUtility(item)
                        })
                } detail: {
                    detailStack
                }
            }
        }
        .onAppear { if selected == nil { applyDefault() } }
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
    }

    private var smartListOwnsUtilityMenu: Bool {
        guard sizeClass == .regular, let route = detailPath.last ?? selected else { return false }
        if case .smart = route { return true }
        return false
    }

    private var detailStack: some View {
        NavigationStack(path: $detailPath) {
            Group {
                if let selected { destination(selected) }
                else { ProgressView() }
            }
            .appUtilityNavigation()
            .sidebarToggleButton()
            .navigationDestination(for: HomeRoute.self) { destination($0) }
            .toolbar {
                if !smartListOwnsUtilityMenu {
                    AppToolbarItemGroup(placement: .topBarTrailing) {
                        AppMenu {
                            SidebarRemindersMenuItems()
                        } label: { Image(systemName: "ellipsis.circle") }
                        .tint(.primary)
                        .accessibilityLabel("More")
                    }
                    .pixelHidesGlass()
                }
            }
        }
    }

    private func select(_ route: HomeRoute) {
        // A widget's detail page is pushed over the current list, so it has a back button.
        if case .widget = route {
            detailPath.append(route)
            compactColumn = .detail
            return
        }
        selected = route
        detailPath.removeAll()
        compactColumn = .detail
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
        case .smart(let kind):
            SmartListDetailView(kind: kind, includesSidebarUtilities: sizeClass == .regular)
        case .list(let id):
            if store.list(id: id)?.isSmartList == true { CustomSmartListView(listId: id) }
            else { ListDetailView(listId: id) }
        case .group(let id): SidebarGroupView(groupId: id) { detailPath.append(.list($0)) }
        case .recentlyDeleted: RecentlyDeletedView()
        case .widget(let route): HomeWidgetDestination(route: route)
        }
    }
}

struct SidebarRemindersMenuItems: View {
    @ObservedObject private var cloudRegion = CloudServiceRegion.shared
    @Environment(\.openAppUtility) private var openUtility

    var body: some View {
        if cloudRegion.isAvailable {
            Button { openUtility(.shared) } label: { Label("Join Shared List", systemImage: "square.and.arrow.up") }
        }
        Button { openUtility(.sync) } label: { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
        Button { openUtility(.settings) } label: { Label("Settings", systemImage: "gearshape") }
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
