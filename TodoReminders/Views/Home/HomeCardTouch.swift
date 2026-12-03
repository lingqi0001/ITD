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
/// - Lifting or cancelling always ends with exactly one `onEnd(moved:cancelled:)`, so drag state can never stick,
///   and holding still without dragging in adjust mode cleanly opens the card menu without fighting drag.
/// - While adjusting, presses in the resize-handle corner and the top-left button corner are ignored entirely
///   (Android parity): those controls own their touches and can never long-press or drag the card.
struct HomeCardTouchSurface: UIViewRepresentable {
    var holdDuration: TimeInterval
    /// Ignore touches in the corner-control zones (adjust mode).
    var excludesCorners: Bool
    var onTap: () -> Void
    var onHold: () -> Void
    var onDrag: (CGSize) -> Void
    var onEnd: (_ moved: Bool, _ cancelled: Bool) -> Void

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
        DispatchQueue.main.async { coordinator.finishIfActive(cancelled: true) }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HomeCardTouchSurface
        weak var press: UILongPressGestureRecognizer?
        private var start: CGPoint = .zero
        private var moved = false
        private var active = false

        init(_ parent: HomeCardTouchSurface) { self.parent = parent }

        func finishIfActive(cancelled: Bool) {
            guard active else { return }
            active = false
            let didMove = moved
            moved = false
            parent.onEnd(didMove, cancelled)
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
                if hypot(t.width, t.height) > 6 { moved = true }
                parent.onDrag(t)
            case .ended:
                finishIfActive(cancelled: false)
            case .cancelled, .failed:
                finishIfActive(cancelled: true)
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
