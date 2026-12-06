import SwiftUI

struct ReminderNavigationDrawer: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @State private var showSmartSettings = false
    let onSelect: (HomeRoute) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.orderedSmartLists.filter { store.isSmartListVisible($0) }) { kind in
                        Button { choose(.smart(kind)) } label: {
                            HStack(spacing: 12) {
                                SmartListIcon(kind: kind)
                                Text(kind.title).foregroundStyle(.primary)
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
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                AppToolbarItemGroup(placement: .topBarLeading) { Button { showSmartSettings = true } label: { Image(systemName: "slider.horizontal.3") }.accessibilityLabel("Smart List Settings") }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.appConfirmationButton() }
                .pixelHidesGlass()
            }
            .sheet(isPresented: $showSmartSettings) { SmartListSettingsView().environmentObject(store).appStores() }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func listButton(_ list: ReminderList) -> some View {
        Button { choose(.list(list.id)) } label: { HomeListRow(list: list) }
            .homePixelPlainRow()
            .appContextMenu {
                if !list.isSmartList {
                    Button { store.togglePinned(list.id) } label: {
                        Label(store.pinnedListIds.contains(list.id) ? "Unpin List" : "Pin List",
                              systemImage: store.pinnedListIds.contains(list.id) ? "pin.slash.fill" : "pin.fill")
                    }
                }
            }
    }

    private func choose(_ route: HomeRoute) {
        dismiss()
        onSelect(route)
    }
}
