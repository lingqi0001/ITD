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
        context.coordinator.view = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        // Only between touches: the hold that enters adjust mode also changes the duration mid-gesture.
        if let press = context.coordinator.press, press.state == .possible, press.minimumPressDuration != holdDuration {
            press.minimumPressDuration = holdDuration
        }
        // While adjusting, hook the card into the native "menu, then drag" hand-off (the context menu's view
        // only exists once the card offers a menu, so this re-checks on updates).
        if excludesCorners { HomeCardDragHub.shared.attach(context.coordinator) }
    }

    /// The view going away mid-press (card removed, adjust mode ended) never reports an end on its own; report it
    /// here so held / drag state (and the page scroll lock) can never stay stuck.
    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        // Dismantling happens during a view update; report the end right after it.
        DispatchQueue.main.async {
            coordinator.finishIfActive()
            coordinator.endSystemDrag()
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HomeCardTouchSurface
        weak var press: UILongPressGestureRecognizer?
        weak var view: UIView?
        /// A drag that continues from the native context menu (system drag session) is moving this card.
        private(set) var systemDragActive = false
        private var systemStart: CGPoint = .zero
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

        // MARK: Menu → drag hand-off (system drag session, see HomeCardDragHub)

        /// The system began a drag on this card (finger held until the menu appeared, then moved). Returns false
        /// when this card is not draggable that way (not adjusting, a corner control, already dragged by the hold).
        func beginSystemDrag(at pointInView: CGPoint, window: CGPoint) -> Bool {
            guard parent.excludesCorners, !systemDragActive, let view else { return false }
            if active && moved { return false }
            let size = view.bounds.size
            let inResize = pointInView.x > size.width - 44 && pointInView.y > size.height - 44
            let inTopLeft = pointInView.x < 4 + 28 * 2 && pointInView.y < 32
            guard !(inResize || inTopLeft) else { return false }
            // The hold's own tracking ends first (it never dragged), then the drag restarts from here.
            if let press, active {
                press.isEnabled = false
                press.isEnabled = true
            }
            finishIfActive()
            systemStart = window
            systemDragActive = true
            parent.onHold()
            return true
        }

        func systemDragMoved(to window: CGPoint) {
            guard systemDragActive else { return }
            parent.onDrag(CGSize(width: window.x - systemStart.x, height: window.y - systemStart.y))
        }

        func endSystemDrag() {
            guard systemDragActive else { return }
            systemDragActive = false
            parent.onEnd(true)
        }

        @objc func press(_ g: UILongPressGestureRecognizer) {
            if systemDragActive { return }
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
                        // The menu is already up: the system turns a move into a drag of this card (menu → drag
                        // hand-off below); this hold stops tracking so the two never move the card at once.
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

/// Native "long-press menu, then drag" for the home cards, the way the reminder list rows do it: a
/// `UIDragInteraction` on the same view as SwiftUI's context-menu interaction. UIKit coordinates the two: holding
/// still shows the menu (with the lifted card); moving the finger then closes the menu and starts a drag, so the
/// menu and the drag are not exclusive. The drag session only reports the finger: the card itself follows it in
/// the grid (same reflow as a hold-drag) and the system's floating preview is left empty.
@MainActor
final class HomeCardDragHub: NSObject, UIDragInteractionDelegate {
    static let shared = HomeCardDragHub()

    private let surfaces = NSHashTable<HomeCardTouchSurface.Coordinator>.weakObjects()
    private let hosts = NSMapTable<UIView, UIDragInteraction>.weakToStrongObjects()
    private weak var active: HomeCardTouchSurface.Coordinator?

    /// Registers a card surface and puts one drag interaction on its context-menu host view (shared by cards).
    func attach(_ surface: HomeCardTouchSurface.Coordinator) {
        surfaces.add(surface)
        var v = surface.view?.superview
        while let current = v {
            if current.interactions.contains(where: { $0 is UIContextMenuInteraction }) {
                if hosts.object(forKey: current) == nil {
                    let drag = UIDragInteraction(delegate: self)
                    drag.isEnabled = true
                    current.addInteraction(drag)
                    hosts.setObject(drag, forKey: current)
                }
                return
            }
            v = current.superview
        }
    }

    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: UIDragSession) -> [UIDragItem] {
        guard active == nil, let host = interaction.view else { return [] }
        for surface in surfaces.allObjects {
            guard let view = surface.view, let window = view.window, view.isDescendant(of: host) else { continue }
            let p = session.location(in: view)
            guard view.bounds.contains(p),
                  surface.beginSystemDrag(at: p, window: session.location(in: window)) else { continue }
            active = surface
            DiagLog.shared.log("card drag continued from the long-press menu")
            let item = UIDragItem(itemProvider: NSItemProvider())
            item.localObject = "home-card"
            return [item]
        }
        return []
    }

    /// Empty floating preview: the real card moves in the grid instead.
    func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: UIDragSession) -> UITargetedDragPreview? {
        guard let view = active?.view, view.window != nil else { return nil }
        let empty = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        empty.backgroundColor = .clear
        let parameters = UIDragPreviewParameters()
        parameters.backgroundColor = .clear
        let target = UIDragPreviewTarget(container: view, center: CGPoint(x: view.bounds.midX, y: view.bounds.midY))
        return UITargetedDragPreview(view: empty, parameters: parameters, target: target)
    }

    func dragInteraction(_ interaction: UIDragInteraction, previewForCancelling item: UIDragItem, withDefault defaultPreview: UITargetedDragPreview) -> UITargetedDragPreview? {
        nil
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionIsRestrictedToDraggingApplication session: UIDragSession) -> Bool {
        true
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionDidMove session: UIDragSession) {
        guard let surface = active, let window = surface.view?.window else { return }
        surface.systemDragMoved(to: session.location(in: window))
    }

    func dragInteraction(_ interaction: UIDragInteraction, session: UIDragSession, didEndWith operation: UIDropOperation) {
        active?.endSystemDrag()
        active = nil
    }
}
