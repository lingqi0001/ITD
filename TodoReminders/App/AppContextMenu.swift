import SwiftUI

extension View {
    func appContextMenu<Items: View>(@ViewBuilder menuItems: () -> Items) -> some View {
        contextMenu {
            menuItems().tint(Color.primary)
        }
    }

    func appContextMenu<Selection: Hashable, Items: View>(
        forSelectionType type: Selection.Type,
        @ViewBuilder menu: @escaping (Set<Selection>) -> Items,
        primaryAction: ((Set<Selection>) -> Void)? = nil
    ) -> some View {
        contextMenu(
            forSelectionType: type,
            menu: { selection in menu(selection).tint(Color.primary) },
            primaryAction: primaryAction
        )
    }
}

struct ContextMenuDeleteButton: View {
    private let title: LocalizedStringKey
    private let action: () -> Void

    init(_ title: LocalizedStringKey = "Delete", action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(role: .destructive, action: action) {
            Label(title, systemImage: "trash")
                .foregroundStyle(.red)
        }
        .tint(.red)
    }
}
