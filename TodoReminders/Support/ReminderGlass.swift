import SwiftUI

/// Liquid Glass on iOS 26, with a material fallback for supported older systems.
struct ReminderGlass: ViewModifier {
    var cornerRadius: CGFloat = 16

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: .rect(cornerRadius: cornerRadius))
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5))
    }
}

extension View {
    func reminderGlass(cornerRadius: CGFloat = 16) -> some View {
        modifier(ReminderGlass(cornerRadius: cornerRadius))
    }
}
