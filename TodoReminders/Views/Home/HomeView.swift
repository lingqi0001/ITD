import SwiftUI

/// Root screen: smart list grid, "My Lists", search, and the bottom New Reminder / Add List bar.
struct HomeView: View {
    @EnvironmentObject private var store: ReminderStore

    @State private var path: [HomeRoute] = []
    @State private var searchText = ""
    @State private var sheet: HomeSheet?
    @State private var pendingDelete: ReminderList?

    private enum HomeSheet: Identifiable {
        case newReminder
        case editReminder(String)
        case newList
        case listInfo(String)

        var id: String {
            switch self {
            case .newReminder: "new-reminder"
            case .editReminder(let id): "edit-reminder-\(id)"
            case .newList: "new-list"
            case .listInfo(let id): "list-info-\(id)"
            }
        }
    }

    private let gridColumns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    /// Lists shown under "My Lists" (groups are not shown on iOS).
    private var userLists: [ReminderList] { store.reminderLists }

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
                case .list(let id): ListDetailView(listId: id)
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
                    ForEach(SmartListKind.allCases) { kind in
                        SmartListCard(kind: kind, count: store.count(for: kind)) {
                            path.append(.smart(kind))
                        }
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            if !userLists.isEmpty {
                Section("My Lists") {
                    ForEach(userLists) { list in
                        NavigationLink(value: HomeRoute.list(list.id)) {
                            HomeListRow(list: list)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDelete = list
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            Button {
                                sheet = .listInfo(list.id)
                            } label: {
                                Label("Info", systemImage: "info.circle")
                            }
                            .tint(.gray)
                        }
                        .contextMenu {
                            Button {
                                sheet = .listInfo(list.id)
                            } label: {
                                Label("Show List Info", systemImage: "info.circle")
                            }
                            Button(role: .destructive) {
                                pendingDelete = list
                            } label: {
                                Label("Delete List", systemImage: "trash")
                            }
                        }
                    }
                    .onMove(perform: moveLists)
                    .onDelete { offsets in
                        if let index = offsets.first, userLists.indices.contains(index) {
                            pendingDelete = userLists[index]
                        }
                    }
                }
                .headerProminence(.increased)
            }
        }
        .listStyle(.insetGrouped)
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
            Text("This will delete all reminders in \"\(list.name)\". This action cannot be undone.")
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            // Apple Reminders shows no title on the home screen; "Lists" is kept for the back button.
            Text(verbatim: "")
        }
        if !isSearching {
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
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
            .disabled(userLists.isEmpty)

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
        }
    }

    // MARK: - Reordering

    /// Maps offsets in the visible (non-group) lists onto `store.lists`, which may also contain groups.
    private func moveLists(from source: IndexSet, to destination: Int) {
        let visible = userLists
        let all = store.lists
        func fullIndex(_ visibleIndex: Int) -> Int? {
            all.firstIndex { $0.id == visible[visibleIndex].id }
        }
        let fullSource = IndexSet(source.compactMap { fullIndex($0) })
        let fullDestination: Int
        if destination < visible.count {
            fullDestination = fullIndex(destination) ?? all.count
        } else if let last = visible.indices.last, let lastFull = fullIndex(last) {
            fullDestination = lastFull + 1
        } else {
            fullDestination = all.count
        }
        store.moveLists(from: fullSource, to: fullDestination)
    }
}

#Preview {
    HomeView()
        .environmentObject(ReminderStore())
}
