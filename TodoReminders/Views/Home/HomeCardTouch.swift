import SwiftUI
import UIKit

struct HomeCardTouchSurface: UIViewRepresentable {
    var cardId: String
    var isEditing: Bool
    var allowsEditingGestures: Bool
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
        view.coordinator = coordinator

        let press = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.press(_:)))
        press.minimumPressDuration = 0.4
        press.allowableMovement = 10
        press.delegate = coordinator
        view.addGestureRecognizer(press)

        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tap(_:)))
        tap.delegate = coordinator
        view.addGestureRecognizer(tap)
        DiagLog.shared.log("card.makeUIView id=\(cardId) editing=\(isEditing)")
        return view
    }

    func updateUIView(_ view: TouchView, context: Context) {
        context.coordinator.parent = self
        view.isEditing = isEditing
        view.attachDragInteraction()
    }

    static func dismantleUIView(_ view: TouchView, coordinator: Coordinator) {
        DiagLog.shared.log("card.dismantleUIView id=\(coordinator.parent.cardId)")
        // Removing an interaction can end its drag. Clear the held state after SwiftUI finishes updating.
        DispatchQueue.main.async {
            view.isEditing = false
            HomeCardDragSources.shared.remove(view)
            coordinator.finish()
        }
    }

    final class TouchView: UIView {
        var isEditing = false
        weak var coordinator: Coordinator?
        fileprivate weak var dragHost: UIView?
        fileprivate weak var editTouch: UITouch?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attachDragInteraction()
            if window != nil {
                // SwiftUI can install the context menu after mounting this representable.
                DispatchQueue.main.async { [weak self] in self?.attachDragInteraction() }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if isEditing && (dragHost == nil || dragHost === self) { attachDragInteraction() }
        }

        func attachDragInteraction() {
            let sources = HomeCardDragSources.shared
            guard coordinator?.isDragging != true else { return }
            guard isEditing, window != nil else {
                sources.remove(self)
                return
            }
            // Pair the drag with SwiftUI's existing menu without taking over its preview.
            var ancestor: UIView? = self
            while let view = ancestor {
                if view.interactions.contains(where: { $0 is UIContextMenuInteraction }) {
                    sources.attach(self, to: view)
                    return
                }
                if view is UIScrollView { break }
                ancestor = view.superview
            }
            sources.attach(self, to: self)
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            guard super.point(inside: point, with: event) else { return false }
            guard isEditing else { return true }
            let inResize = point.x > bounds.width - 44 && point.y > bounds.height - 44
            let inTopLeft = point.x < 60 && point.y < 32
            return !inResize && !inTopLeft
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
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

        // The hold that enters edit mode can keep dragging with the same finger.
        // Once editing, UIKit handles the menu and any drag that follows.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if parent.isEditing, recognizer is UILongPressGestureRecognizer, let view = recognizer.view as? TouchView {
                view.editTouch = touch
                view.attachDragInteraction()
            }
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

        var isDragging: Bool { dragSession != nil }
        var canStartDrag: Bool { parent.allowsEditingGestures && !held }

        func startDrag(_ session: any UIDragSession, at point: CGPoint) {
            guard canStartDrag else { return }
            DiagLog.shared.log("card.drag.sessionWillBegin id=\(parent.cardId)")
            dragSession = session
            begin(at: point)
        }

        func moveDrag(_ session: any UIDragSession, to point: CGPoint) {
            if dragSession === session { move(to: point) }
        }

        func finishDrag(_ session: any UIDragSession) {
            if dragSession === session { finish() }
        }
    }
}

@MainActor
private final class HomeCardDragSources: NSObject, UIDragInteractionDelegate {
    static let shared = HomeCardDragSources()

    private typealias CardView = HomeCardTouchSurface.TouchView
    private let cards = NSHashTable<CardView>.weakObjects()
    private let interactions = NSMapTable<UIView, UIDragInteraction>.weakToStrongObjects()

    private final class Source {
        weak var view: CardView?
        let origin: CGPoint

        init(view: CardView, origin: CGPoint) {
            self.view = view
            self.origin = origin
        }
    }

    func attach(_ card: HomeCardTouchSurface.TouchView, to host: UIView) {
        guard card.dragHost !== host else { return }
        remove(card)
        card.dragHost = host
        cards.add(card)
        if interactions.object(forKey: host) == nil {
            let drag = UIDragInteraction(delegate: self)
            drag.isEnabled = true
            // Mouse / trackpad (iPad pointer, Mac): lift only after the same hold as touch, so a
            // click-drag still scrolls or swipes the row instead of starting a drag at once.
            drag.allowsPointerDragBeforeLiftDelay = false
            host.addInteraction(drag)
            interactions.setObject(drag, forKey: host)
        }
    }

    func remove(_ card: HomeCardTouchSurface.TouchView) {
        guard let host = card.dragHost else {
            cards.remove(card)
            return
        }
        card.dragHost = nil
        cards.remove(card)
        guard !cards.allObjects.contains(where: { $0.dragHost === host }),
              let drag = interactions.object(forKey: host) else { return }
        host.removeInteraction(drag)
        interactions.removeObject(forKey: host)
    }

    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: any UIDragSession) -> [UIDragItem] {
        guard let host = interaction.view, let window = host.window else { return [] }
        let candidates = cards.allObjects.filter { $0.dragHost === host && $0.coordinator?.canStartDrag == true }
        // SwiftUI can share a menu host across cards. Prefer the card that received the press.
        let touchedCard = candidates.compactMap { card -> (CardView, TimeInterval)? in
            guard let touch = card.editTouch, touch.window === window else { return nil }
            switch touch.phase {
            case .began, .moved, .stationary: return (card, touch.timestamp)
            default: return nil
            }
        }.max { $0.1 < $1.1 }?.0
        guard let card = touchedCard ?? candidates.first(where: { $0.point(inside: session.location(in: $0), with: nil) }) else { return [] }
        if let id = card.coordinator?.parent.cardId { DiagLog.shared.log("card.dragBegin id=\(id)") }
        session.localContext = Source(view: card, origin: session.location(in: window))
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: "com.todo.app.ios.home-card", visibility: .ownProcess) { completion in
            completion(Data(), nil)
            return nil
        }
        return [UIDragItem(itemProvider: provider)]
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionWillBegin session: any UIDragSession) {
        guard let source = session.localContext as? Source else { return }
        source.view?.coordinator?.startDrag(session, at: source.origin)
    }

    // The grid moves the card itself once the system hands off to the drag.
    func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: any UIDragSession) -> UITargetedDragPreview? {
        guard let view = (session.localContext as? Source)?.view, view.window != nil else { return nil }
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
        guard let view = (session.localContext as? Source)?.view, let window = view.window else { return }
        view.coordinator?.moveDrag(session, to: session.location(in: window))
    }

    func dragInteraction(_ interaction: UIDragInteraction, session: any UIDragSession, willEndWith operation: UIDropOperation) {
        if let id = (session.localContext as? Source)?.view?.coordinator?.parent.cardId { DiagLog.shared.log("card.drag.willEnd id=\(id)") }
        (session.localContext as? Source)?.view?.coordinator?.finishDrag(session)
    }

    func dragInteraction(_ interaction: UIDragInteraction, session: any UIDragSession, didEndWith operation: UIDropOperation) {
        if let id = (session.localContext as? Source)?.view?.coordinator?.parent.cardId { DiagLog.shared.log("card.drag.didEnd id=\(id)") }
        (session.localContext as? Source)?.view?.coordinator?.finishDrag(session)
    }
}
