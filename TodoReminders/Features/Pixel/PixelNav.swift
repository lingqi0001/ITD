import SwiftUI

// Pixel bottom navigation (Android PixelNav.kt): a raised 8-bit bar with rasterised symbols and the selection
// block hopping cell by cell.

/// One entry of `PixelNavBar`.
struct PixelNavItem<ID: Hashable>: Identifiable {
    var id: ID
    var title: LocalizedStringKey
    /// SF Symbol name, rasterised onto the pixel grid.
    var symbol: String
    var calendarDay: Int?

    init(id: ID, title: LocalizedStringKey, symbol: String, calendarDay: Int? = nil) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.calendarDay = calendarDay
    }
}

/// Pixel bottom navigation bar. `selection` nil means nothing is highlighted. Port of Android `PixelNavigationBar`.
struct PixelNavBar<ID: Hashable>: View {
    var items: [PixelNavItem<ID>]
    var selection: ID?
    var height: CGFloat = 60
    var onSelect: (ID) -> Void

    @PixelTheme private var px
    @PixelCell(2) private var u

    init(items: [PixelNavItem<ID>], selection: ID?, height: CGFloat = 60, onSelect: @escaping (ID) -> Void) {
        self.items = items
        self.selection = selection
        self.height = height
        self.onSelect = onSelect
    }

    var body: some View {
        let index = items.firstIndex { $0.id == selection }
        ZStack {
            PixelSelectionBackdrop(pos: Double(index ?? 0), count: items.count, showsBlock: index != nil)
                .animation(.spring(response: 0.3, dampingFraction: 0.9), value: index ?? -1)
            HStack(spacing: 0) {
                ForEach(items.indices, id: \.self) { i in
                    let item = items[i]
                    let selected = i == index
                    let ink = selected ? px.onAccent : px.ink
                    let icon = item.calendarDay.map { CalendarTabIcon.image(day: $0) } ?? Image(systemName: item.symbol)
                    Button {
                        onSelect(item.id)
                    } label: {
                        VStack(spacing: 3) {
                            icon
                                .symbolVariant(.fill)
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(ink)
                                .frame(height: 22)
                            Text(item.title)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .padding(.horizontal, 1)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(item.title))
                    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                    .crossScreenSpringLoad(enabled: !selected, highlightRadius: 4) {
                        onSelect(item.id)
                    }
                }
            }
            .padding(.horizontal, u * 2)
            .padding(.bottom, u)
        }
        .frame(height: height)
    }
}

/// The app shell's bottom navigation on the pixel skin: up to four tabs plus a "more" cell that expands the rest
/// (the pixel counterpart of `GlassTabNavigation`).
struct PixelTabNavigation: View {
    /// Redraws the dated Calendar tab icon when the day changes.
    @ObservedObject private var todayClock = TodayClock.shared
    var tabs: [AppTab]
    var selected: AppTab
    @Binding var moreExpanded: Bool
    var onSelect: (AppTab) -> Void
    /// Called by the "Edit" button of the expanded "more" row.
    var onEdit: () -> Void

    @PixelTheme private var px
    @Environment(\.horizontalSizeClass) private var sizeClass

    private static let moreID = "more"

    static func height(expanded: Bool) -> CGFloat {
        expanded ? (60 + 8 + 60 + 8 + 18) : 60
    }

    var body: some View {
        let primary = Array(tabs.prefix(4))
        let extra = Array(tabs.dropFirst(4))
        VStack(spacing: 8) {
            if moreExpanded && !extra.isEmpty {
                HStack {
                    Text("More").font(.system(size: 13, weight: .semibold)).foregroundStyle(px.ink)
                    Spacer()
                    Button("Edit") {
                        withAnimation(.snappy) { moreExpanded = false }
                        onEdit()
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(px.accent)
                }
                .padding(.horizontal, 6)
                PixelNavBar(items: extra.map(item), selection: extra.contains(selected) ? selected.rawValue : nil) { id in
                    pick(id)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            PixelNavBar(items: primaryItems(primary: primary, extra: extra), selection: primarySelection(extra: extra)) { id in
                if id == Self.moreID {
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) { moreExpanded.toggle() }
                } else {
                    pick(id)
                }
            }
        }
        .frame(maxWidth: sizeClass == .regular ? 560 : .infinity)
    }

    private func item(_ tab: AppTab) -> PixelNavItem<String> {
        PixelNavItem(id: tab.rawValue, title: tab.title, symbol: tab.symbol,
                     calendarDay: tab == .calendar ? todayClock.day : nil)
    }

    private func primaryItems(primary: [AppTab], extra: [AppTab]) -> [PixelNavItem<String>] {
        if extra.isEmpty { return tabs.map(item) }
        return primary.map(item) + [PixelNavItem(id: Self.moreID, title: "More", symbol: "ellipsis")]
    }

    private func primarySelection(extra: [AppTab]) -> String? {
        extra.contains(selected) ? Self.moreID : selected.rawValue
    }

    private func pick(_ id: String) {
        guard let tab = AppTab(rawValue: id) else { return }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
            onSelect(tab)
            moreExpanded = false
        }
    }
}
