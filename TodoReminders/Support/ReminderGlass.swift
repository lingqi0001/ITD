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

/// A native anchored popover shared by editors with unsaved changes.
private struct DiscardChangesPopover: ViewModifier {
    @Binding var isPresented: Bool
    let onDiscard: () -> Void

    func body(content: Content) -> some View {
        content.popover(isPresented: $isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Discard Changes?")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                Button(role: .destructive) {
                    isPresented = false
                    onDiscard()
                } label: {
                    Label("Discard Changes", systemImage: "trash")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .foregroundStyle(.red)
                Button("Keep Editing") { isPresented = false }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(20)
            .frame(width: 280, alignment: .leading)
            .presentationCompactAdaptation(.popover)
        }
    }
}

extension View {
    func discardChangesPopover(isPresented: Binding<Bool>, onDiscard: @escaping () -> Void) -> some View {
        modifier(DiscardChangesPopover(isPresented: isPresented, onDiscard: onDiscard))
    }
}
