import SwiftUI
import UIKit

/// Touch handling of one home card, ported from Android's `HomeCardsArea` pointer loop and built on UIKit
/// recognizers so it cooperates with the page's scroll view the way native iOS does:
///
/// - Tap (finger lifts before the hold time, without moving) opens the card. Any movement first goes to the
///   scroll view, so slow scrolling never opens a card.
/// - Hold still for `holdDuration` (0.4 s normal / 0.28 s adjust, like Android) → `onHold` (haptic, enter adjust).
///   From then on the scroll view can no longer take the touch, and finger movement is reported to `onDrag` as
///   the translation since the hold began (window coordinates, so the moving card does not skew it).
/// - Lifting or cancelling always ends with exactly one `onEnd(moved:)`, so drag state can never get stuck.
/// - While adjusting, presses in the resize-handle corner and the top-left button corner are ignored entirely
///   (Android parity): those controls own their touches and can never long-press or drag the card.
struct HomeCardTouchSurface: UIViewRepresentable {
    var holdDuration: TimeInterval
    /// Ignore touches in the corner-control zones (adjust mode).
    var excludesCorners: Bool
    /// Corner radius of the card, for the native menu's lifted preview.
    var cornerRadius: CGFloat = 16
    /// Native context menu (adjust mode only): holding still past the system menu delay lifts the card and opens
    /// Apple's menu (rounded, with submenus); moving after the hold drags the card instead.
    var menu: (() -> UIMenu?)? = nil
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
        context.coordinator.syncMenu()
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        // Only between touches: the hold that enters adjust mode also changes the duration mid-gesture.
        if let press = context.coordinator.press, press.state == .possible, press.minimumPressDuration != holdDuration {
            press.minimumPressDuration = holdDuration
        }
        context.coordinator.syncMenu()
    }

    /// The view going away mid-press (card removed, adjust mode ended) never reports an end on its own; report it
    /// here so held / drag state (and the page scroll lock) can never stay stuck.
    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        // Dismantling happens during a view update; report the end right after it.
        DispatchQueue.main.async { coordinator.finishIfActive() }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate {
        var parent: HomeCardTouchSurface
        weak var press: UILongPressGestureRecognizer?
        weak var view: UIView?
        private var menuInteraction: UIContextMenuInteraction?
        private var start: CGPoint = .zero
        private var moved = false
        private var active = false

        init(_ parent: HomeCardTouchSurface) { self.parent = parent }

        /// Installs the context menu interaction while a menu is offered (adjust mode), removes it otherwise.
        func syncMenu() {
            guard let view else { return }
            if parent.menu != nil, menuInteraction == nil {
                let interaction = UIContextMenuInteraction(delegate: self)
                view.addInteraction(interaction)
                menuInteraction = interaction
            } else if parent.menu == nil, let interaction = menuInteraction {
                view.removeInteraction(interaction)
                menuInteraction = nil
            }
        }

        func finishIfActive() {
            guard active else { return }
            active = false
            parent.onEnd(moved)
            moved = false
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
                active = true
                parent.onHold()
            case .changed:
                guard active else { return }
                let t = CGSize(width: p.x - start.x, height: p.y - start.y)
                // Same 6pt slop as the drag: finger jitter alone must not block the menu.
                if hypot(t.width, t.height) > 6 { moved = true }
                parent.onDrag(t)
            case .ended, .cancelled, .failed:
                finishIfActive()
            default:
                break
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard parent.excludesCorners, let view = g.view else { return true }
            let p = touch.location(in: view)
            let size = view.bounds.size
            // Resize handle: 40pt touch target in the bottom-right corner. Top-left: up to two 24pt buttons.
            let inResize = p.x > size.width - 44 && p.y > size.height - 44
            let inTop = p.x < 4 + 28 * 2 && p.y < 32
            return !(inResize || inTop)
        }

        /// The hold (drag) recognizer runs alongside the context menu's own recognizers on this view, so a still
        /// finger can reach the menu; never alongside the page scroll view's pan.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            g === press && other.view === g.view
        }

        // MARK: Native context menu

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard parent.menu != nil, !moved else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.parent.menu?()
            }
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            cardPreview()
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            cardPreview()
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration, animator: (any UIContextMenuInteractionAnimating)?) {
            // The menu took the touch: end the hold so the card is not dragged under the menu.
            guard let press, active else { return }
            press.isEnabled = false
            press.isEnabled = true
        }

        /// The card as drawn (SwiftUI renders it outside this clear view): a snapshot of its screen area, rounded.
        private func cardPreview() -> UITargetedPreview? {
            guard let view, let window = view.window else { return nil }
            let rect = view.convert(view.bounds, to: window)
            guard let snapshot = window.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero) else { return nil }
            snapshot.frame = CGRect(origin: .zero, size: rect.size)
            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .clear
            parameters.visiblePath = UIBezierPath(roundedRect: snapshot.bounds, cornerRadius: parent.cornerRadius)
            let target = UIPreviewTarget(container: view, center: CGPoint(x: view.bounds.midX, y: view.bounds.midY))
            return UITargetedPreview(view: snapshot, parameters: parameters, target: target)
        }
    }
}

/// Resize handle touch (Android `detectDragGestures` on the handle). A zero-duration press recognizer takes the
/// touch the moment the finger lands, so the page scroll view can never steal it mid-resize, and every press
/// reports exactly one start and one end (also on cancel): each resize starts from the card's current size, so
/// a card can be resized again and again, larger or smaller.
struct HomeResizeTouch: UIViewRepresentable {
    var onStart: () -> Void
    /// Finger travel since the press began, in window points.
    var onChange: (CGSize) -> Void
    var onEnd: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.press(_:)))
        press.minimumPressDuration = 0
        press.allowableMovement = .greatestFiniteMagnitude
        view.addGestureRecognizer(press)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    /// The handle disappearing mid-resize (adjust mode ended) still reports the end, so the scroll lock clears.
    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        // Dismantling happens during a view update; report the end right after it.
        DispatchQueue.main.async { coordinator.finishIfActive() }
    }

    final class Coordinator: NSObject {
        var parent: HomeResizeTouch
        private var start: CGPoint = .zero
        private var active = false

        init(_ parent: HomeResizeTouch) { self.parent = parent }

        func finishIfActive() {
            guard active else { return }
            active = false
            parent.onEnd()
        }

        @objc func press(_ g: UILongPressGestureRecognizer) {
            let p = g.location(in: g.view?.window)
            switch g.state {
            case .began:
                start = p
                active = true
                parent.onStart()
            case .changed:
                guard active else { return }
                parent.onChange(CGSize(width: p.x - start.x, height: p.y - start.y))
            case .ended, .cancelled, .failed:
                finishIfActive()
            default:
                break
            }
        }
    }
}
