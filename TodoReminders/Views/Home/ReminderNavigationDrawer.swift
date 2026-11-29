import SwiftUI

struct ReminderNavigationDrawer: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    let onSelect: (HomeRoute) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("Smart Lists") {
                    ForEach(SmartListKind.allCases) { kind in
                        Button { choose(.smart(kind)) } label: {
                            HStack(spacing: 12) {
                                SmartListIcon(kind: kind)
                                Text(kind.title).foregroundStyle(.primary)
                                Spacer()
                                if kind.showsCount { Text(store.count(for: kind), format: .number).foregroundStyle(.secondary) }
                            }
                        }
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
                    }
                }
            }
            .navigationTitle("Lists")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func listButton(_ list: ReminderList) -> some View {
        Button { choose(.list(list.id)) } label: { HomeListRow(list: list) }
    }

    private func choose(_ route: HomeRoute) {
        dismiss()
        onSelect(route)
    }
}
