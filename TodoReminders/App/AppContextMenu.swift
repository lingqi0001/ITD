import SwiftUI

extension View {
    func appContextMenu<Items: View>(isEnabled: Bool = true, @ViewBuilder menuItems: @escaping () -> Items) -> some View {
        modifier(AppContextMenuModifier(isEnabled: isEnabled, items: menuItems))
    }

    func appContextMenu<Selection: Hashable, Items: View>(
        forSelectionType type: Selection.Type,
        @ViewBuilder menu: @escaping (Set<Selection>) -> Items,
        primaryAction: ((Set<Selection>) -> Void)? = nil
    ) -> some View {
        modifier(AppSelectionContextMenuModifier(type: type, menu: menu, primaryAction: primaryAction))
    }
}

/// Pixel list rows supply their own current selection set and source anchor. The native
/// selection menu remains the owner of primaryAction in the system skin.
private struct AppSelectionContextMenuModifier<Selection: Hashable, Items: View>: ViewModifier {
    let type: Selection.Type
    let menu: (Set<Selection>) -> Items
    let primaryAction: ((Set<Selection>) -> Void)?
    @Environment(\.isPixel) private var isPixel
    @ViewBuilder func body(content: Content) -> some View {
        if isPixel { content }
        else {
            content.contextMenu(forSelectionType: type,
                                menu: { selection in menu(selection).tint(Color.primary) },
                                primaryAction: primaryAction)
        }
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
