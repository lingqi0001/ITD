import SwiftUI
import UIKit

/// Liquid Glass on iOS 26, with a material fallback for supported older systems.
/// In the Pixel skin it draws a raised pixel panel instead (Android GlassPixelSkin).
struct ReminderGlass: ViewModifier {
    var cornerRadius: CGFloat = 16
    @Environment(\.isPixel) private var isPixel
    @AppStorage(MacGlass.storageKey) private var macGlassStyle = MacGlass.liquid

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPixel {
            // The pixel panel ignores touches, so keep the whole shape tappable like the glass was.
            content.pixelPanel(.raised)
                .contentShape(Rectangle())
        } else {
            glass(content)
        }
    }

    @ViewBuilder
    private func glass(_ content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), MacGlass.usesLiquid(macGlassStyle) {
            content.glassEffect(.regular.interactive(MacGlass.interactive), in: .rect(cornerRadius: cornerRadius))
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .pixelAwareBackground(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .pixelStrokeBorder(Color.white.opacity(0.35), lineWidth: 0.5))
    }
}

extension View {
    func reminderGlass(cornerRadius: CGFloat = 16) -> some View {
        modifier(ReminderGlass(cornerRadius: cornerRadius))
    }
}

/// Shared discard prompt: question + one destructive action. Tap outside to keep the draft.
private struct DiscardChangesPopover: ViewModifier {
    @Binding var isPresented: Bool
    var dismissesSheetImmediately = false
    let onDiscard: () -> Void
    @State private var presentationAnchor = DiscardPresentationAnchor()

    func body(content: Content) -> some View {
        content.background {
            if dismissesSheetImmediately {
                DiscardPresentationProbe(anchor: presentationAnchor)
                    .frame(width: 0, height: 0)
            }
        }
        .popover(isPresented: $isPresented, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            VStack(spacing: 2) {
                Text("Are you sure you want to discard changes?")
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                Button(role: .destructive) {
                    let finish = {
                        isPresented = false
                        onDiscard()
                    }
                    if !dismissesSheetImmediately || !presentationAnchor.dismissSheet(onDismiss: finish) {
                        finish()
                    }
                } label: {
                    Text("Discard Changes")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, minHeight: 42)
                }
                .buttonStyle(DiscardChangesButtonStyle())
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
            }
            .padding(.vertical, 8)
            .frame(width: 248)
            .presentationCompactAdaptation(.popover)
            .appStores()
        }
    }
}

/// Resolve the sheet from the source button, rather than the popover's own presenter.
/// The confirmed action removes the popover without animation, then immediately
/// starts the sheet's normal slide-down. SwiftUI state is reconciled on completion.
private final class DiscardPresentationAnchor {
    weak var controller: UIViewController?
    private var dismissing = false

    @MainActor
    func dismissSheet(onDismiss: @escaping () -> Void) -> Bool {
        guard !dismissing else { return true }
        var candidate = controller
        while let current = candidate {
            if let presenter = current.presentingViewController,
               presenter.presentedViewController === current {
                dismissing = true
                let closeSheet = {
                    current.dismiss(animated: true) {
                        self.dismissing = false
                        onDismiss()
                    }
                }
                if let popover = current.presentedViewController {
                    popover.dismiss(animated: false, completion: closeSheet)
                } else {
                    closeSheet()
                }
                return true
            }
            candidate = current.parent
        }
        return false
    }
}

private struct DiscardPresentationProbe: UIViewControllerRepresentable {
    let anchor: DiscardPresentationAnchor

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        anchor.controller = controller
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        anchor.controller = controller
    }
}

private struct DiscardChangesButtonStyle: PrimitiveButtonStyle {
    @Environment(\.isPixel) private var isPixel
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if isPixel {
            Button(configuration).buttonStyle(PixelButtonStyle(tone: .panel, padded: false))
        } else {
            Button(configuration)
                .buttonStyle(.plain)
                .background(Color(uiColor: scheme == .dark ? .systemGray2 : .systemGray5)
                    .opacity(scheme == .dark ? 0.65 : 0.85), in: Capsule())
                .contentShape(Capsule())
        }
    }
}

extension View {
    func discardChangesPopover(isPresented: Binding<Bool>, dismissesSheetImmediately: Bool = false, onDiscard: @escaping () -> Void) -> some View {
        modifier(DiscardChangesPopover(isPresented: isPresented, dismissesSheetImmediately: dismissesSheetImmediately, onDiscard: onDiscard))
    }
}

#if compiler(>=6.2)
/// Interactive Liquid Glass in the given shape, or a raised pixel panel in the Pixel skin (Android GlassPixelSkin).
@available(iOS 26.0, *)
struct GlassOrPixel<S: Shape>: ViewModifier {
    let shape: S
    var interactive: Bool = true
    @Environment(\.isPixel) private var isPixel
    @AppStorage(MacGlass.storageKey) private var macGlassStyle = MacGlass.liquid

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPixel {
            // The pixel panel ignores touches, so keep the whole shape tappable like the glass was.
            content.pixelPanel(.raised).contentShape(Rectangle())
        } else if MacGlass.usesLiquid(macGlassStyle) {
            content.glassEffect(.regular.interactive(interactive && MacGlass.interactive), in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}

@available(iOS 26.0, *)
extension View {
    func glassOrPixel<S: Shape>(in shape: S, interactive: Bool = true) -> some View {
        modifier(GlassOrPixel(shape: shape, interactive: interactive))
    }
}
#endif

extension ToolbarContent {
    /// Pixel skin: no iOS 26 Liquid Glass platter behind toolbar items, so glass and pixel never load together.
    @ToolbarContentBuilder
    func pixelHidesGlass() -> some ToolbarContent {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.sharedBackgroundVisibility(AppSkinController.isPixelNow ? .hidden : .automatic)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
