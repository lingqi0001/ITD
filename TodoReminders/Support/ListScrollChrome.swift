import SwiftUI

extension View {
    @ViewBuilder func todoNativeTopScrollEdge() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }

    func todoListScrollChrome(_ title: Text) -> some View {
        modifier(ListScrollChrome(title: title))
    }
}

private struct ListScrollChrome: ViewModifier {
    let title: Text
    @State private var scrolled = false

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .todoNativeTopScrollEdge()
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top > 38
                } action: { _, collapsed in
                    withAnimation(.easeOut(duration: 0.16)) { scrolled = collapsed }
                }
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        title.font(.headline).lineLimit(1)
                            .opacity(scrolled ? 1 : 0)
                            .accessibilityHidden(!scrolled)
                    }
                    .pixelHidesGlass()
                }
        } else {
            content
        }
    }
}
