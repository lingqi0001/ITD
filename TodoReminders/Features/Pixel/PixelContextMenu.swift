import SwiftUI
import UIKit

struct AppContextMenuModifier<Items: View>: ViewModifier {
    var isEnabled: Bool
    let items: () -> Items
    @Environment(\.isPixel) private var isPixel
    @Environment(\.self) private var environment
    @StateObject private var presenter = PixelMenuPresenter()
    @StateObject private var source = PixelMenuSource()

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPixel {
            content
                .background {
                    PixelContextMenuRegistration(source: source, isEnabled: isEnabled) {
                        guard isEnabled, let view = source.view else { return }
                        presenter.present(from: view, environment: environment, content: items())
                    }
                }
                .accessibilityActions {
                    if isEnabled {
                        Button("More") {
                            guard let view = source.view else { return }
                            presenter.present(from: view, environment: environment, content: items())
                        }
                    }
                }
                .onDisappear {
                    let menu = presenter, anchor = source
                    DispatchQueue.main.async {
                        if anchor.view?.window == nil { menu.cancel() }
                    }
                }
                .onChange(of: isPixel) { _, _ in presenter.cancel() }
        } else {
            // Keep `.contextMenu` attached unconditionally so toggling `isEnabled` mid-drag or mid-resize
            // never swaps `_ConditionalContent` branches and tears down card/row touch & drag interactions.
            content.contextMenu {
                if isEnabled {
                    items().tint(Color.primary)
                }
            }
        }
    }
}

private struct AppMenuPrimaryAction: ViewModifier {
    let isEnabled: Bool
    let action: () -> Void
    @ViewBuilder func body(content: Content) -> some View {
        // A single click opens on a Mac too, like every other list and card in the app.
        if isEnabled { content.onTapGesture(perform: action) } else { content }
    }
}

extension View {
    func appMenuPrimaryAction(isEnabled: Bool, perform action: @escaping () -> Void) -> some View {
        modifier(AppMenuPrimaryAction(isEnabled: isEnabled, action: action))
    }
}

/// A marker shared with the existing row/card drag bridges. It does not install a system
/// menu alongside the pixel menu, and it leaves the UIDragInteraction on the same host.
@MainActor
final class AppPixelMenuInteraction: NSObject, UIInteraction, UIGestureRecognizerDelegate {
    private(set) weak var view: UIView?
    weak var anchor: UIView?
    var isEnabled = true
    var open: (() -> Void)?
    private var start = CGPoint.zero
    private var moved = false
    private lazy var hold: UILongPressGestureRecognizer = {
        let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        recognizer.minimumPressDuration = 0.45
        recognizer.allowableMovement = 12
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = self
        return recognizer
    }()
    private lazy var secondary: UITapGestureRecognizer = {
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(secondaryClick(_:)))
        recognizer.buttonMaskRequired = .secondary
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = self
        return recognizer
    }()

    func willMove(to view: UIView?) {
        self.view?.removeGestureRecognizer(hold)
        self.view?.removeGestureRecognizer(secondary)
    }
    func didMove(to view: UIView?) {
        self.view = view
        // A Mac opens menus with a right click only; a held mouse button stays free for drags and
        // for entering home card adjust mode, as the system skin's context menus do there.
        #if !targetEnvironment(macCatalyst)
        view?.addGestureRecognizer(hold)
        #endif
        view?.addGestureRecognizer(secondary)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard isEnabled, let anchor, anchor.window != nil else { return false }
        return anchor.bounds.contains(touch.location(in: anchor))
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

    @objc private func held(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            start = recognizer.location(in: recognizer.view)
            moved = !isEnabled
        case .changed:
            if !isEnabled { moved = true; return }
            let point = recognizer.location(in: recognizer.view)
            if hypot(point.x - start.x, point.y - start.y) > 12 { moved = true }
        case .ended:
            // Wait for release so a stationary hold can open a menu while movement can
            // still hand off to the app's existing native drag interaction.
            guard isEnabled, !moved else { return }
            openIfAvailable()
        default: moved = true
        }
    }
    @objc private func secondaryClick(_ recognizer: UITapGestureRecognizer) {
        if recognizer.state == .ended { openIfAvailable() }
    }
    private func openIfAvailable() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isEnabled, self.anchor?.window != nil,
                  CrossScreenDrag.shared.active == nil else { return }
            self.open?()
        }
    }
}

extension UIView {
    @MainActor var hasAppMenuInteraction: Bool {
        interactions.contains { $0 is UIContextMenuInteraction || $0 is AppPixelMenuInteraction }
    }
}

private struct PixelContextMenuRegistration: UIViewRepresentable {
    let source: PixelMenuSource
    let isEnabled: Bool
    let open: () -> Void

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        updateUIView(view, context: context)
        return view
    }
    func updateUIView(_ view: AnchorView, context: Context) {
        if view.sourceReference !== source {
            if view.sourceReference?.view === view { view.sourceReference?.view = nil }
            view.sourceReference = source
        }
        source.view = view
        view.menu.isEnabled = isEnabled
        view.menu.open = open
        view.attach()
    }
    static func dismantleUIView(_ view: AnchorView, coordinator: ()) {
        if view.sourceReference?.view === view { view.sourceReference?.view = nil }
        view.detach()
    }

    final class AnchorView: UIView {
        let menu = AppPixelMenuInteraction()
        weak var sourceReference: PixelMenuSource?
        override func didMoveToSuperview() { super.didMoveToSuperview(); attach() }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { attach() }
        }
        func attach() {
            guard window != nil, let parent = superview else { return }
            menu.anchor = self
            guard menu.view !== parent else { return }
            detach()
            parent.addInteraction(menu)
        }
        func detach() { menu.view?.removeInteraction(menu) }
    }
}
