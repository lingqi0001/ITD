import SwiftUI

private struct PixelToolbarScopeKey: EnvironmentKey {
    static let defaultValue = false
}
private struct PixelToolbarCellWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 44
}
extension EnvironmentValues {
    var pixelToolbarCellWidth: CGFloat {
        get { self[PixelToolbarCellWidthKey.self] }
        set { self[PixelToolbarCellWidthKey.self] = newValue }
    }
    var isPixelToolbarGroup: Bool {
        get { self[PixelToolbarScopeKey.self] }
        set { self[PixelToolbarScopeKey.self] = newValue }
    }
}

/// A toolbar group owns one surface. A menu trigger inside the group is only a cell,
/// exactly like the adjacent search/add buttons; it never adds a second panel.
struct AppToolbarItemGroup<Content: View>: ToolbarContent {
    let placement: ToolbarItemPlacement
    let showsBackground: Bool
    private let content: () -> Content
    @Environment(\.isPixel) private var isPixel

    init(placement: ToolbarItemPlacement, showsBackground: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        self.placement = placement
        self.showsBackground = showsBackground
        self.content = content
    }

    @ToolbarContentBuilder var body: some ToolbarContent {
        if isPixel {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: placement) { pixelContent }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: placement) { pixelContent }
            }
            #else
            ToolbarItem(placement: placement) { pixelContent }
            #endif
        } else {
            ToolbarItemGroup(placement: placement, content: content)
        }
    }

    @ViewBuilder private var pixelContent: some View {
        if showsBackground {
            HStack(spacing: 0, content: content).labelStyle(.iconOnly).pixelToolbarGroup()
        } else {
            HStack(spacing: 0, content: content)
        }
    }
}

private struct PixelToolbarGroupModifier: ViewModifier {
    @Environment(\.isPixel) private var isPixel
    @ViewBuilder func body(content: Content) -> some View {
        if isPixel {
            content
                .buttonStyle(PixelToolbarCellStyle())
                .environment(\.isPixelToolbarGroup, true)
                .padding(.bottom, 2)
                .background(PixelPanelBackground(style: .raised, shadow: true, shadowOpacity: 0.35))
                .contentShape(Rectangle())
        } else { content }
    }
}

struct PixelToolbarCellStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.pixelToolbarCellWidth) private var cellWidth
    @PixelTheme private var px
    func makeBody(configuration: Configuration) -> some View {
        let down = enabled && configuration.isPressed
        return configuration.label
            .frame(minWidth: cellWidth, minHeight: 44)
            .foregroundStyle(configuration.role == .destructive ? Color.red : px.ink)
            .background(down ? px.panelShade.opacity(0.5) : Color.clear)
            .offset(y: down ? 2 : 0)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
            .transaction { $0.animation = nil }
    }
}

struct AppToolbarCellStyle: PrimitiveButtonStyle {
    @Environment(\.isPixel) private var isPixel
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if isPixel { Button(configuration).buttonStyle(PixelToolbarCellStyle()) }
        else { Button(configuration).buttonStyle(.plain) }
    }
}

extension View {
    func pixelToolbarGroup() -> some View { modifier(PixelToolbarGroupModifier()) }
    /// For a custom toolbar that already owns its outer surface (for example Timer's
    /// expanding action strip), supply cell semantics without drawing another background.
    func pixelToolbarScope(cellWidth: CGFloat = 44) -> some View {
        environment(\.isPixelToolbarGroup, true).environment(\.pixelToolbarCellWidth, cellWidth)
    }
}
