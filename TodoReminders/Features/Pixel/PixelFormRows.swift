import SwiftUI

/// Form keeps its native editing, selection, reordering and keyboard behaviour. Row traits
/// are applied at Section boundaries instead of trying to restyle the entire Form at once.
private struct PixelFormSectionModifier: ViewModifier {
    @Environment(\.isPixel) private var isPixel
    @ViewBuilder func body(content: Content) -> some View {
        if isPixel {
            content
                .listRowBackground(PixelFormRowBackground())
                .listRowSeparator(.hidden)
                .buttonStyle(PixelFormRowButtonStyle())
        } else { content }
    }
}

private struct PixelFormRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PixelFormRowButtonBody(configuration: configuration)
    }
}

private struct PixelFormRowButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @PixelTheme private var px
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        configuration.label
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(configuration.role == .destructive ? Color.red : px.ink)
            .contentShape(Rectangle())
            .background(configuration.isPressed && enabled ? px.accent.opacity(0.18) : Color.clear)
            .offset(y: configuration.isPressed && enabled ? 1 : 0)
            .opacity(enabled ? 1 : 0.45)
            .transaction { $0.animation = nil }
    }
}

private struct PixelFormRowBackground: View {
    @PixelTheme private var px
    @PixelCell(2) private var u
    var body: some View {
        let colors = px, cell = u
        Canvas { context, size in
            let w = Int(floor(size.width / cell)), h = Int(floor(size.height / cell))
            guard w >= 3, h >= 3 else { return }
            context.drawPixelPanel(u: cell, w: w, h: h, fill: colors.panel,
                                   hi: colors.panelHi, shade: colors.panelShade, outline: colors.outline)
            for x in stride(from: 3, to: max(3, w - 3), by: 2) {
                context.pixelCells(cell, x: x, y: h - 3, w: 1, h: 1, color: colors.inkDim.opacity(0.35))
            }
        }
        .allowsHitTesting(false)
    }
}

extension View {
    func pixelFormSection() -> some View { modifier(PixelFormSectionModifier()) }
}
