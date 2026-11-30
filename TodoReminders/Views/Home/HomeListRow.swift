import SwiftUI

/// Row label for a user list on the home screen: colored icon circle, name, incomplete count.
struct HomeListRow: View {
    let list: ReminderList
    var indent: CGFloat = 0
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    var body: some View {
        HStack(spacing: 12) {
            ListIconCircle(color: list.color, systemImage: list.icon, size: 32)
            Text(list.name)
                .foregroundStyle(isPixel ? px.ink : Color.primary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if store.pinnedListIds.contains(list.id) {
                Image(systemName: "pin.fill").font(.caption).foregroundStyle(isPixel ? px.inkDim : Color.secondary)
            }
            Text(list.isSmartList ? store.customSmartReminders(for: list).count : list.incompleteCount, format: .number)
                .foregroundStyle(isPixel ? px.inkDim : Color.secondary)
        }
        .padding(.leading, indent)
        .frame(minHeight: 44)
    }
}

/// Filled circle in the list color with a white SF Symbol.
struct ListIconCircle: View {
    let color: Color
    let systemImage: String
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color, in: Circle())
            .accessibilityHidden(true)
    }
}
