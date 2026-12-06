import SwiftUI

/// Window-level presentation keeps the sidebar and content column at their original sizes
/// throughout the zoom, including interactive dismissal and returning to the tapped card.
struct SidebarWidgetPreview: View {
    let route: HomeWidgetRoute
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HomeWidgetDestination(route: route)
                .toolbar {
                    AppToolbarItemGroup(placement: .topBarLeading) {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.backward")
                        }
                        .tint(.primary)
                        .accessibilityLabel("Back")
                    }
                }
        }
    }
}
