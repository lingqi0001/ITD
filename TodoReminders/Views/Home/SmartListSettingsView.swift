import SwiftUI

struct SmartListSettingsView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @State private var editMode: EditMode = .inactive

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.orderedSmartLists) { kind in
                        HStack {
                            SmartListIcon(kind: kind)
                            Text(kind.title).foregroundStyle(store.isSmartListVisible(kind) ? .primary : .secondary)
                            Spacer()
                            Toggle(kind.title, isOn: Binding(get: { store.isSmartListVisible(kind) }, set: { store.setSmartListVisible(kind, visible: $0) }))
                                .labelsHidden()
                        }
                    }
                    .onMove { source, destination in
                        let all = store.orderedSmartLists.map(\.rawValue)
                        var reordered = all
                        reordered.move(fromOffsets: source, toOffset: destination)
                        withAnimation { store.reorderSmartLists(reordered) }
                    }
                } footer: {
                    Text("Hidden smart lists stay available in this settings screen.")
                }
            }
            .navigationTitle("Smart Lists")
            .menusPixelPage(title: "Smart Lists")
            .navigationBarTitleDisplayMode(.inline)
            .environment(\.editMode, $editMode)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    Group {
                        if editMode.isEditing {
                            EditButton().appConfirmationButton()
                        } else {
                            EditButton()
                        }
                    }
                }
                .pixelHidesGlass()
            }
        }
    }
}
