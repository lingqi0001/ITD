import SwiftUI
import UIKit

struct HomeCardTouchSurface: UIViewRepresentable {
    var cardId: String
    var isEditing: Bool
    var allowsEditingGestures: Bool
    var previewCornerRadius: CGFloat
    var makeMenu: () -> UIMenu
    var onTap: () -> Void
    var onHold: () -> Void
    var onDrag: (CGSize) -> Void
    var onEnd: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> TouchView {
        let view = TouchView()
        view.backgroundColor = .clear
        view.isEditing = isEditing
        let coordinator = context.coordinator

        let press = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.press(_:)))
        press.minimumPressDuration = 0.4
        press.allowableMovement = 10
        press.delegate = coordinator
        view.addGestureRecognizer(press)

        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tap(_:)))
        tap.delegate = coordinator
        view.addGestureRecognizer(tap)

        // UIKit can hand off a menu to a drag when both interactions are on the same source view.
        view.addInteraction(UIContextMenuInteraction(delegate: coordinator))
        let drag = UIDragInteraction(delegate: coordinator)
        drag.isEnabled = true
        view.addInteraction(drag)
        DiagLog.shared.log("card.makeUIView id=\(cardId) editing=\(isEditing)")
        return view
    }

    func updateUIView(_ view: TouchView, context: Context) {
        context.coordinator.parent = self
        view.isEditing = isEditing
    }

    static func dismantleUIView(_ view: TouchView, coordinator: Coordinator) {
        DiagLog.shared.log("card.dismantleUIView id=\(coordinator.parent.cardId)")
        // SwiftUI is updating the view tree. Clear the held state after that update.
        DispatchQueue.main.async { coordinator.finish() }
    }

    final class TouchView: UIView {
        var isEditing = false

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            guard super.point(inside: point, with: event) else { return false }
            guard isEditing else { return true }
            let inResize = point.x > bounds.width - 44 && point.y > bounds.height - 44
            let inTopLeft = point.x < 60 && point.y < 32
            return !inResize && !inTopLeft
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate, UIDragInteractionDelegate {
        var parent: HomeCardTouchSurface
        private var start = CGPoint.zero
        private var held = false
        private weak var dragSession: (any UIDragSession)?

        init(_ parent: HomeCardTouchSurface) { self.parent = parent }

        private func begin(at point: CGPoint) {
            start = point
            held = true
            parent.onHold()
        }

        private func move(to point: CGPoint) {
            parent.onDrag(CGSize(width: point.x - start.x, height: point.y - start.y))
        }

        func finish() {
            guard held else { return }
            held = false
            dragSession = nil
            parent.onEnd()
        }

        // A press that starts outside edit mode can enter it and keep dragging with the same finger.
        // Presses that start in edit mode go directly to the paired system interactions.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            let allow = !parent.isEditing
            if DiagLog.shared.isActive {
                let kind = recognizer is UILongPressGestureRecognizer ? "press" : "tap"
                DiagLog.shared.log("card.shouldReceive(\(kind)) id=\(parent.cardId) allow=\(allow)")
            }
            return allow
        }

        @objc func tap(_ gesture: UITapGestureRecognizer) {
            if gesture.state == .ended {
                DiagLog.shared.log("card.tap id=\(parent.cardId)")
                parent.onTap()
            }
        }

        @objc func press(_ gesture: UILongPressGestureRecognizer) {
            guard dragSession == nil else { return }
            switch gesture.state {
            case .began:
                DiagLog.shared.log("card.press.began id=\(parent.cardId)")
                begin(at: gesture.location(in: gesture.view?.window))
            case .changed:
                if held { move(to: gesture.location(in: gesture.view?.window)) }
            case .ended, .cancelled, .failed:
                DiagLog.shared.log("card.press.end id=\(parent.cardId) state=\(gesture.state.rawValue)")
                finish()
            default:
                break
            }
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard parent.allowsEditingGestures, !held else { return nil }
            DiagLog.shared.log("card.contextMenu id=\(parent.cardId)")
            let menu = parent.makeMenu()
            return UIContextMenuConfiguration(identifier: "home-card" as NSString, previewProvider: nil) { _ in menu }
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            cardPreview(in: interaction.view)
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            cardPreview(in: interaction.view)
        }

        private func cardPreview(in view: UIView?) -> UITargetedPreview? {
            guard let view, let window = view.window else { return nil }
            let frame = view.convert(view.bounds, to: window)
            // The interaction view is clear. Snapshot the card drawn by SwiftUI under it.
            guard !frame.isEmpty, let snapshot = window.resizableSnapshotView(
                from: frame, afterScreenUpdates: false, withCapInsets: .zero
            ) else { return nil }
            let parameters = UIDragPreviewParameters()
            parameters.backgroundColor = .clear
            parameters.visiblePath = UIBezierPath(roundedRect: snapshot.bounds, cornerRadius: parent.previewCornerRadius)
            let target = UIDragPreviewTarget(container: window, center: CGPoint(x: frame.midX, y: frame.midY))
            return UITargetedDragPreview(view: snapshot, parameters: parameters, target: target)
        }

        func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: any UIDragSession) -> [UIDragItem] {
            guard parent.allowsEditingGestures, !held, let window = interaction.view?.window else { return [] }
            DiagLog.shared.log("card.dragBegin id=\(parent.cardId)")
            session.localContext = session.location(in: window)
            let provider = NSItemProvider()
            provider.registerDataRepresentation(forTypeIdentifier: "com.todo.app.ios.home-card", visibility: .ownProcess) { completion in
                completion(Data(), nil)
                return nil
            }
            return [UIDragItem(itemProvider: provider)]
        }

        func dragInteraction(_ interaction: UIDragInteraction, sessionWillBegin session: any UIDragSession) {
            guard !held, let point = session.localContext as? CGPoint else { return }
            DiagLog.shared.log("card.drag.sessionWillBegin id=\(parent.cardId)")
            dragSession = session
            begin(at: point)
        }

        // SwiftUI moves the real card in the grid, so the system preview is transparent during the drag.
        func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: any UIDragSession) -> UITargetedDragPreview? {
            guard let view = interaction.view, view.window != nil else { return nil }
            let preview = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
            let parameters = UIDragPreviewParameters()
            parameters.backgroundColor = .clear
            let target = UIDragPreviewTarget(container: view, center: CGPoint(x: view.bounds.midX, y: view.bounds.midY))
            return UITargetedDragPreview(view: preview, parameters: parameters, target: target)
        }

        func dragInteraction(_ interaction: UIDragInteraction, sessionIsRestrictedToDraggingApplication session: any UIDragSession) -> Bool {
            true
        }

        func dragInteraction(_ interaction: UIDragInteraction, sessionDidMove session: any UIDragSession) {
            guard dragSession === session, let window = interaction.view?.window else { return }
            move(to: session.location(in: window))
        }

        func dragInteraction(_ interaction: UIDragInteraction, session: any UIDragSession, willEndWith operation: UIDropOperation) {
            DiagLog.shared.log("card.drag.willEnd id=\(parent.cardId)")
            if dragSession === session { finish() }
        }

        func dragInteraction(_ interaction: UIDragInteraction, session: any UIDragSession, didEndWith operation: UIDropOperation) {
            DiagLog.shared.log("card.drag.didEnd id=\(parent.cardId)")
            if dragSession === session { finish() }
        }
    }
}
