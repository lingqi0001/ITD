import SwiftUI

/// Android GlasmioBottomSearchBar: tapping Search slides a 48pt glass capsule field up from the
/// bottom (above the keyboard) with a round close button beside it; the floating tab bar hides
/// meanwhile. Closing clears the query.
struct BottomSearchBar: View {
    @Binding var text: String
    var prompt: LocalizedStringKey = "Search"
    let onClose: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
                TextField(prompt, text: $text)
                    .font(.system(size: 17))
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit { focused = false }
                    .autocorrectionDisabled()
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(Color.secondary.opacity(0.45), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Clear"))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .reminderGlass(cornerRadius: 24)

            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 48, height: 48)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .reminderGlass(cornerRadius: 24)
            .accessibilityLabel(Text("Close Search"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .task {
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            focused = true
        }
    }

    private func close() {
        focused = false
        text = ""
        onClose()
    }
}

private struct BottomSearchModifier: ViewModifier {
    @Binding var isPresented: Bool
    @Binding var text: String
    let prompt: LocalizedStringKey

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if isPresented {
                    BottomSearchBar(text: $text, prompt: prompt) { isPresented = false }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.38, dampingFraction: 0.8), value: isPresented)
    }
}

extension View {
    /// Search field at the bottom of the screen (Android's bottom search bar) shown while
    /// `isPresented` is true; set it from a toolbar Search button.
    func bottomSearchBar(isPresented: Binding<Bool>, text: Binding<String>,
                         prompt: LocalizedStringKey = "Search") -> some View {
        modifier(BottomSearchModifier(isPresented: isPresented, text: text, prompt: prompt))
    }
}
