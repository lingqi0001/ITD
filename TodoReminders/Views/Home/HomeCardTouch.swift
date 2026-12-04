import SwiftUI
import UIKit

/// Touch handling of one home card, ported from Android's `HomeCardsArea` pointer loop and built on UIKit
/// recognizers so it cooperates with the page's scroll view the way native iOS does:
///
/// - Tap (finger lifts before the hold time, without moving) opens the card in normal mode. Any movement
///   first goes to the scroll view, so slow scrolling never opens a card.
/// - Hold still for `holdDuration` (0.4 s normal / 0.28 s adjust, like Android) → `onHold` (haptic, enter adjust).
///   From then on the scroll view can no longer take the touch, and finger movement is reported to `onDrag` as
///   the translation since the hold began (window coordinates, so the moving card does not skew it).
/// - Lifting or cancelling always ends with exactly one `onEnd(moved:)`, so drag state can never stick.
/// - While adjusting, the card also carries SwiftUI's native `.contextMenu` (the system lift animation and
///   Apple's menu with a submenu). This recognizer runs alongside it: moving past the slop before the menu
///   appears drags the card and dismisses the menu; once the menu is up, the touch belongs to the menu and the
///   card is never dragged under it.
/// - While adjusting, presses in the resize-handle corner and the top-left button corner are ignored entirely
///   so those controls own their touches and can never drag the card.
struct HomeCardTouchSurface: UIViewRepresentable {
    var holdDuration: TimeInterval
    /// Ignore touches in the corner-control zones (adjust mode).
    var excludesCorners: Bool
    /// Finger down (before tap / hold are decided).
    var onTouchDown: () -> Void = {}
    var onTap: () -> Void
    var onHold: () -> Void
    var onDrag: (CGSize) -> Void
    var onEnd: (_ moved: Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.press(_:)))
        press.minimumPressDuration = holdDuration
        // Movement beyond this before the hold fires hands the touch to the scroll view.
        press.allowableMovement = 10
        press.delegate = context.coordinator
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:)))
        tap.delegate = context.coordinator
        view.addGestureRecognizer(press)
        view.addGestureRecognizer(tap)
        context.coordinator.press = press
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        // Only between touches: the hold that enters adjust mode also changes the duration mid-gesture.
        if let press = context.coordinator.press, press.state == .possible, press.minimumPressDuration != holdDuration {
            press.minimumPressDuration = holdDuration
        }
    }

    /// The view going away mid-press (card removed, adjust mode ended) never reports an end on its own; report it
    /// here so held / drag state (and the page scroll lock) can never stay stuck.
    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        // Dismantling happens during a view update; report the end right after it.
        DispatchQueue.main.async { coordinator.finishIfActive() }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HomeCardTouchSurface
        weak var press: UILongPressGestureRecognizer?
        private var start: CGPoint = .zero
        private var moved = false
        private var active = false
        /// The system context menu took this touch: ignore the rest of it.
        private var menuOwnsTouch = false

        init(_ parent: HomeCardTouchSurface) { self.parent = parent }

        func finishIfActive() {
            guard active else { return }
            active = false
            let didMove = moved
            moved = false
            parent.onEnd(didMove)
        }

        @objc func tap(_ g: UITapGestureRecognizer) {
            if g.state == .ended { parent.onTap() }
        }

        @objc func press(_ g: UILongPressGestureRecognizer) {
            let p = g.location(in: g.view?.window)
            switch g.state {
            case .began:
                start = p
                moved = false
                menuOwnsTouch = false
                active = true
                parent.onHold()
            case .changed:
                guard active, !menuOwnsTouch else { return }
                let t = CGSize(width: p.x - start.x, height: p.y - start.y)
                if !moved && hypot(t.width, t.height) > 6 {
                    if Self.contextMenuShowing(g.view?.window) {
                        // The menu is already up: the finger is choosing an item, not dragging the card.
                        menuOwnsTouch = true
                        finishIfActive()
                        return
                    }
                    moved = true
                    // Dragging wins: cancel a menu that is still lifting.
                    Self.dismissContextMenus(from: g.view)
                }
                parent.onDrag(t)
            case .ended, .cancelled, .failed:
                finishIfActive()
            default:
                break
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard parent.excludesCorners, let view = g.view else {
                if g === press { parent.onTouchDown() }
                return true
            }
            let p = touch.location(in: view)
            let size = view.bounds.size
            // Resize handle (bottom-right), pin / hide buttons (top-left).
            let inResize = p.x > size.width - 44 && p.y > size.height - 44
            let inTopLeft = p.x < 4 + 28 * 2 && p.y < 32
            let receive = !(inResize || inTopLeft)
            if receive && g === press { parent.onTouchDown() }
            return receive
        }

        /// The hold runs alongside the native context menu's recognizers (and our tap), never alongside the
        /// page scroll view's pan: once the hold fires, the page cannot scroll away under the finger.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            guard g === press else { return false }
            return !(other.view is UIScrollView)
        }

        /// Cancels a context menu that is lifting (or open) on the card's hosting views.
        private static func dismissContextMenus(from view: UIView?) {
            var v = view
            while let current = v {
                for case let interaction as UIContextMenuInteraction in current.interactions {
                    interaction.dismissMenu()
                }
                v = current.superview
            }
        }

        /// Whether the system context menu is on screen (its container view sits in one of the scene's windows).
        private static func contextMenuShowing(_ window: UIWindow?) -> Bool {
            let windows = window?.windowScene?.windows ?? (window.map { [$0] } ?? [])
            func scan(_ view: UIView, depth: Int) -> Bool {
                if NSStringFromClass(type(of: view)).contains("ContextMenu") { return true }
                guard depth > 0 else { return false }
                return view.subviews.contains { scan($0, depth: depth - 1) }
            }
            return windows.contains { scan($0, depth: 4) }
        }
    }
}
