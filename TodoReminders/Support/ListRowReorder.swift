import SwiftUI
import UIKit

struct ListRowDrop: Equatable {
    enum Position: Equatable {
        case before, after, inside
    }

    let source: String
    let target: String
    let position: Position
    var beyondRow = false
    /// The dragged row is over the outer band of the target on the `position` side (or past the row):
    /// lists that group rows use it to tell "join at this edge" from "drop just outside it".
    var outer = false

    func reordering<Item>(_ items: [Item], by id: (Item) -> String) -> [Item]? {
        guard position != .inside, source != target,
              let from = items.firstIndex(where: { id($0) == source }),
              let to = items.firstIndex(where: { id($0) == target }) else { return nil }
        var reordered = items
        let moving = reordered.remove(at: from)
        let destination = to - (from < to ? 1 : 0) + (position == .after ? 1 : 0)
        reordered.insert(moving, at: destination)
        return reordered
    }
}

struct ListRowDragActions {
    var accepts: (String) -> Bool = { _ in true }
    var isSourcePlaceholder: (String) -> Bool = { _ in false }
    var canHold: (String) -> Bool = { _ in false }
    var didHold: (String) -> Void = { _ in }
    /// The row was lifted by a long press (before any movement).
    var willLift: (String) -> Void = { _ in }
    var startsIndented: Bool = false
    var isPreviewIndented: (ListRowDrop?) -> Bool = { _ in false }
    var isMergeTarget: (ListRowDrop?) -> Bool = { _ in false }
    var crossScreenPayload: (() -> CrossScreenDragPayload?)? = nil
    let commit: (ListRowDrop) -> Void
}

/// Native drag previews and a temporary insertion position. The store changes once, on drop.
@MainActor
final class ListRowReorder: NSObject, ObservableObject, UIDragInteractionDelegate, UIDropInteractionDelegate {
    @Published private(set) var source: String?
    @Published private(set) var landing: ListRowDrop?

    var isMultiColumn: Bool = false
    private let isGrid: Bool
    private let liveIndentOverlay: Bool
    private let indentOffset: CGFloat
    private weak var scrollView: UIScrollView?
    private let rows = NSHashTable<ListRowDragAnchor>.weakObjects()
    private let hostDrags = NSMapTable<UIView, UIDragInteraction>.weakToStrongObjects()
    private lazy var nativeDrop = UIDropInteraction(delegate: self)
    private var actions: ListRowDragActions?
    private var origin = CGRect.zero
    private var grab = CGPoint.zero
    private var preview: UIView?
    private var pendingSource: String?
    private var holdTarget: String?
    private var heldAt: CGPoint?
    private var holdTask: Task<Void, Never>?
    private var scrollTask: Task<Void, Never>?
    private var pointInWindow: CGPoint?
    private var dropPreviewTarget: UIDragPreviewTarget?
    private var floatingOverlay: UIView?
    private var floatingSnapshot: UIView?
    private var floatingOrigin = CGRect.zero
    private var floatingGrab = CGPoint.zero
    private var startIndented = false
    private var previewIndented = false
    private var mergePreviewActive = false

    init(isGrid: Bool = false, liveIndentOverlay: Bool = false, indentOffset: CGFloat = 34) {
        self.isGrid = isGrid
        self.liveIndentOverlay = liveIndentOverlay
        self.indentOffset = indentOffset
        super.init()
    }

    func register(_ row: ListRowDragAnchor, in scroll: UIScrollView, host: UIView? = nil) {
        rows.add(row)
        let dragHost = host ?? scroll
        if hostDrags.object(forKey: dragHost) == nil {
            let drag = UIDragInteraction(delegate: self)
            drag.isEnabled = true
            drag.liftOnlyAfterHold()
            dragHost.addInteraction(drag)
            hostDrags.setObject(drag, forKey: dragHost)
        }
        guard scrollView !== scroll else { return }
        scrollView?.removeInteraction(nativeDrop)
        scrollView = scroll
        scroll.addInteraction(nativeDrop)
    }

    func unregister(_ row: ListRowDragAnchor) {
        rows.remove(row)
        if rows.allObjects.isEmpty, source == nil {
            let enumerator = hostDrags.keyEnumerator()
            while let host = enumerator.nextObject() as? UIView {
                if let drag = hostDrags.object(forKey: host) {
                    host.removeInteraction(drag)
                }
            }
            hostDrags.removeAllObjects()
            scrollView?.removeInteraction(nativeDrop)
            scrollView = nil
        }
    }

    private func visibleRows(in scroll: UIScrollView) -> [(ListRowDragAnchor, CGRect)] {
        rows.allObjects.compactMap { row in
            guard row.window != nil, row.isDescendant(of: scroll) else { return nil }
            let rect = row.convert(row.bounds, to: scroll)
            guard !rect.isEmpty, rect.intersects(scroll.bounds) else { return nil }
            return (row, rect)
        }
        .sorted { $0.1.minY < $1.1.minY }
    }

    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: UIDragSession) -> [UIDragItem] {
        guard source == nil, let scroll = scrollView else { return [] }
        let point = session.location(in: scroll)
        guard let (row, rect) = visibleRows(in: scroll).first(where: { $0.1.contains(point) }),
              let actions = row.actions else { return [] }

        self.actions = actions
        origin = rect
        grab = CGPoint(x: rect.midX - point.x, y: rect.midY - point.y)
        pendingSource = row.rowID
        let snapshot = scroll.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero)
        preview = snapshot
        startIndented = actions.startsIndented
        previewIndented = actions.startsIndented
        if liveIndentOverlay, let window = scroll.window {
            let frameInWindow = scroll.convert(rect, to: window)
            let card = UIView(frame: frameInWindow)
            card.isUserInteractionEnabled = false
            card.layer.cornerRadius = 14
            card.layer.cornerCurve = .continuous
            card.layer.shadowColor = UIColor.black.cgColor
            card.layer.shadowOpacity = 0
            card.layer.shadowRadius = 14
            card.layer.shadowOffset = CGSize(width: 0, height: 6)
            card.layer.shadowPath = UIBezierPath(roundedRect: card.bounds, cornerRadius: 14).cgPath
            let bg = UIView(frame: card.bounds)
            bg.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            bg.layer.cornerRadius = 14
            bg.layer.cornerCurve = .continuous
            bg.clipsToBounds = true
            let dark = scroll.traitCollection.userInterfaceStyle == .dark
            bg.backgroundColor = dark ? UIColor(white: 0.23, alpha: 0.96) : UIColor.systemBackground.withAlphaComponent(0.96)
            if let snapshot {
                snapshot.frame = bg.bounds
                bg.addSubview(snapshot)
            }
            card.addSubview(bg)
            floatingOverlay = card
            floatingSnapshot = snapshot
            floatingOrigin = frameInWindow
            let touchInWindow = session.location(in: window)
            floatingGrab = CGPoint(x: touchInWindow.x - card.center.x, y: touchInWindow.y - card.center.y)
        }
        let resolvedPayload = actions.crossScreenPayload?()
        if let payload = resolvedPayload {
            CrossScreenDrag.shared.begin(payload: payload, reorder: self)
            CrossScreenDrag.shared.attachFloatingCard(floatingOverlay, grab: floatingGrab)
            CrossScreenDrag.shared.updatePoint(scroll.window.map { session.location(in: $0) })
            CrossScreenDrag.shared.trackSession(session, in: scroll.window)
        }
        session.localContext = self
        actions.willLift(row.rowID)
        let encoded = resolvedPayload?.encodedString ?? row.rowID
        return [UIDragItem(itemProvider: NSItemProvider(object: encoded as NSString))]
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionIsRestrictedToDraggingApplication session: UIDragSession) -> Bool {
        true
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionAllowsMoveOperation session: UIDragSession) -> Bool {
        true
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionWillBegin session: UIDragSession) {
        if CrossScreenDrag.shared.activeReorder === self { CrossScreenDrag.shared.noteSessionLive() }
        source = pendingSource
        if liveIndentOverlay, let window = scrollView?.window, let card = floatingOverlay {
            window.addSubview(card)
            let dark = scrollView?.traitCollection.userInterfaceStyle == .dark
            UIView.animate(withDuration: 0.2, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
                card.transform = CGAffineTransform(scaleX: 1.02, y: 1.02)
                card.layer.shadowOpacity = dark == true ? 0.42 : 0.18
            }
        }
    }

    func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: UIDragSession) -> UITargetedDragPreview? {
        guard let scroll = scrollView, scroll.window != nil else { return nil }
        if liveIndentOverlay {
            let empty = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
            empty.backgroundColor = .clear
            let parameters = UIDragPreviewParameters()
            parameters.backgroundColor = .clear
            parameters.visiblePath = UIBezierPath(rect: .zero)
            return UITargetedDragPreview(
                view: empty, parameters: parameters,
                target: UIDragPreviewTarget(container: scroll, center: CGPoint(x: origin.midX, y: origin.midY))
            )
        }
        guard let preview else { return nil }
        let parameters = UIDragPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(roundedRect: preview.bounds, cornerRadius: 12)
        return UITargetedDragPreview(
            view: preview, parameters: parameters,
            target: UIDragPreviewTarget(container: scroll, center: CGPoint(x: origin.midX, y: origin.midY))
        )
    }

    /// Released where nothing takes the row: put the floating card away at once. Left to
    /// `didEndWith`, it froze for the system's cancel animation and then vanished.
    func dragInteraction(_ interaction: UIDragInteraction, session: UIDragSession, willEndWith operation: UIDropOperation) {
        guard operation == .cancel || operation == .forbidden, let card = floatingOverlay else { return }
        if CrossScreenDrag.shared.activeReorder === self {
            CrossScreenDrag.shared.attachFloatingCard(nil, grab: .zero)
        }
        floatingOverlay = nil
        let snapshot = floatingSnapshot
        floatingSnapshot = nil
        // Fly home only if the source page is still on screen; from another tab, shrink away.
        var view: UIView? = scrollView
        var visible = view?.window != nil
        while let current = view, visible {
            visible = !current.isHidden && current.alpha > 0.01
            view = current.superview
        }
        let home = floatingOrigin
        UIView.animate(withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0) {
            snapshot?.transform = .identity
            card.layer.shadowOpacity = 0
            if visible {
                card.transform = .identity
                card.center = CGPoint(x: home.midX, y: home.midY)
            } else {
                card.transform = CGAffineTransform(scaleX: 0.65, y: 0.65)
                card.alpha = 0
            }
        } completion: { _ in
            card.removeFromSuperview()
        }
    }

    func dragInteraction(_ interaction: UIDragInteraction, session: UIDragSession, didEndWith operation: UIDropOperation) {
        if CrossScreenDrag.shared.activeReorder === self {
            CrossScreenDrag.shared.end()
        }
        reset()
    }

    func finishExternalDrop() {
        floatingOverlay = nil
        floatingSnapshot = nil
        reset()
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        (session.localDragSession?.localContext as? ListRowReorder) === self
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        guard let scroll = scrollView, let window = scroll.window else { return UIDropProposal(operation: .cancel) }
        let point = session.location(in: scroll)
        let windowPoint = scroll.convert(point, to: window)
        pointInWindow = windowPoint
        CrossScreenDrag.shared.updatePoint(windowPoint)
        if liveIndentOverlay, let card = floatingOverlay {
            card.center = CGPoint(x: windowPoint.x - floatingGrab.x, y: windowPoint.y - floatingGrab.y)
        }
        updateLanding(at: point, in: scroll)
        if !isGrid { trackScrollEdges() }
        return UIDropProposal(operation: landing != nil || holdTarget != nil ? .move : .cancel)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
        stopScrolling()
        setHoldTarget(nil)
        setLanding(nil)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        guard let landing, let actions else { return }
        dropPreviewTarget = previewDestination()
        stopScrolling()
        holdTask?.cancel()
        let finishingOverlay = floatingOverlay
        let finishingSnapshot = floatingSnapshot
        floatingOverlay = nil
        floatingSnapshot = nil
        let dropCopy = landing
        let scrollCopy = scrollView
        let mergeDrop = actions.isMergeTarget(dropCopy)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
            actions.commit(landing)
            self.landing = nil
        }
        if liveIndentOverlay, let card = finishingOverlay {
            DispatchQueue.main.async { [weak self] in
                guard let self, let scroll = scrollCopy, let window = scroll.window else {
                    finishingOverlay?.removeFromSuperview()
                    return
                }
                let visible = self.visibleRows(in: scroll)
                let match = visible.first(where: { $0.0.rowID == dropCopy.source || actions.isSourcePlaceholder($0.0.rowID) })
                let mergeTarget = mergeDrop ? visible.first(where: { $0.0.rowID == dropCopy.target }) : nil
                let collapsedSection = !mergeDrop && match == nil && dropCopy.target.hasPrefix("section:")
                    ? visible.first(where: { $0.0.rowID == dropCopy.target })
                    : nil
                let targetRect = (mergeTarget ?? match ?? collapsedSection).map { scroll.convert($0.1, to: window) }
                let collapsedDrop = collapsedSection != nil
                UIView.animate(withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0) {
                    if let targetRect {
                        card.center = CGPoint(x: targetRect.midX, y: targetRect.midY)
                    }
                    card.layer.shadowOpacity = 0
                    if collapsedDrop || mergeDrop {
                        card.transform = CGAffineTransform(scaleX: mergeDrop ? 0.88 : 0.38, y: mergeDrop ? 0.88 : 0.38)
                        card.alpha = 0
                    } else {
                        card.transform = .identity
                        finishingSnapshot?.transform = .identity
                        card.alpha = 0.98
                    }
                } completion: { _ in
                    card.removeFromSuperview()
                }
            }
        }
    }

    func dropInteraction(_ interaction: UIDropInteraction, previewForDropping item: UIDragItem,
                         withDefault defaultPreview: UITargetedDragPreview) -> UITargetedDragPreview? {
        guard let target = dropPreviewTarget ?? previewDestination() else { return nil }
        return defaultPreview.retargetedPreview(with: target)
    }

    private func previewDestination() -> UIDragPreviewTarget? {
        guard let scroll = scrollView, scroll.window != nil, let landing, let actions else { return nil }
        let visible = visibleRows(in: scroll)
        let destination = landing.position == .inside
            ? visible.first(where: { $0.0.rowID == landing.target })
            : visible.first(where: { $0.0.rowID == landing.source || actions.isSourcePlaceholder($0.0.rowID) })
        guard let (_, frame) = destination else { return nil }
        return UIDragPreviewTarget(container: scroll, center: CGPoint(x: frame.midX, y: frame.midY))
    }

    private func updateLanding(at point: CGPoint, in scroll: UIScrollView) {
        guard let source, let actions else { return }
        if isGrid {
            updateGridLanding(at: point, in: scroll, source: source, actions: actions)
            return
        }
        if let heldAt, let pointInWindow, hypot(pointInWindow.x - heldAt.x, pointInWindow.y - heldAt.y) < 8 {
            return
        }
        heldAt = nil
        let center = CGPoint(x: point.x + grab.x, y: point.y + grab.y)
        let visible = visibleRows(in: scroll)
        if visible.contains(where: {
            ($0.0.rowID == source || actions.isSourcePlaceholder($0.0.rowID)) && $0.1.contains(center)
        }) {
            setHoldTarget(nil)
            return
        }
        let targets = visible.filter {
            $0.0.rowID != source && actions.accepts($0.0.rowID) &&
                (isMultiColumn || (center.x >= $0.1.minX - 20 && center.x <= $0.1.maxX + 20))
        }
        guard let (target, frame) = targets.min(by: {
            if isMultiColumn {
                return distance2D(center, from: $0.1) < distance2D(center, from: $1.1)
            }
            return distance(center.y, from: $0.1) < distance(center.y, from: $1.1)
        }) else { setHoldTarget(nil); setLanding(nil); return }

        let id = target.rowID
        let inset = frame.height * (holdTarget == id ? 0.20 : 0.25)
        if actions.canHold(id), center.y >= frame.minY + inset, center.y <= frame.maxY - inset {
            setHoldTarget(id)
            return
        }
        setHoldTarget(nil, clearInside: false)
        if isMultiColumn {
            let rtl = scroll.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let width = max(frame.width, 1)
            let dx = center.x - frame.midX
            if abs(dx) >= width * 0.15 {
                let before = rtl ? dx > 0 : dx < 0
                let band = min(max(width * 0.22, 18), 36)
                let outer = before
                    ? (rtl ? center.x > frame.maxX - band : center.x < frame.minX + band)
                    : (rtl ? center.x < frame.minX + band : center.x > frame.maxX - band)
                setLanding(ListRowDrop(source: source, target: id, position: before ? .before : .after,
                                       beyondRow: center.y > frame.maxY, outer: outer))
                return
            }
        }
        let before = center.y < frame.midY
        let band = min(max(frame.height * 0.3, 16), 30)
        setLanding(ListRowDrop(source: source, target: id, position: before ? .before : .after,
                               beyondRow: center.y > frame.maxY,
                               outer: before ? center.y < frame.minY + band : center.y > frame.maxY - band))
    }

    private func updateGridLanding(at point: CGPoint, in scroll: UIScrollView, source: String, actions: ListRowDragActions) {
        let rows = visibleRows(in: scroll)
        guard let (slot, current) = rows.first(where: { $0.0.rowID == source }),
              let (target, destination) = rows.first(where: { $0.0 !== slot && $0.1.contains(point) }),
              actions.accepts(target.rowID) else { return }
        let sameRow = abs(current.midY - destination.midY) < min(current.height, destination.height) / 2
        let isAfter: Bool
        if sameRow {
            isAfter = scroll.effectiveUserInterfaceLayoutDirection == .rightToLeft
                ? destination.midX < current.midX
                : destination.midX > current.midX
        } else {
            isAfter = destination.midY > current.midY
        }
        setLanding(ListRowDrop(source: source, target: target.rowID, position: isAfter ? .after : .before))
    }

    private func distance(_ y: CGFloat, from rect: CGRect) -> CGFloat {
        max(rect.minY - y, y - rect.maxY, 0)
    }

    private func distance2D(_ p: CGPoint, from rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - p.x, p.x - rect.maxX, 0)
        let dy = max(rect.minY - p.y, p.y - rect.maxY, 0)
        return hypot(dx, dy)
    }

    private func setHoldTarget(_ target: String?, clearInside: Bool = true) {
        guard holdTarget != target else { return }
        holdTask?.cancel()
        holdTarget = target
        heldAt = nil
        if clearInside && landing?.position == .inside { setLanding(nil) }
        guard let target, let source else { return }
        holdTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self, self.source == source, self.holdTarget == target else { return }
            self.heldAt = self.pointInWindow
            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                self.actions?.didHold(target)
                self.setLanding(ListRowDrop(source: source, target: target, position: .inside))
            }
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    private func setLanding(_ next: ListRowDrop?) {
        guard next != landing else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { landing = next }
        if liveIndentOverlay {
            let nextIndented = actions?.isPreviewIndented(next) ?? startIndented
            let nextMerge = actions?.isMergeTarget(next) ?? false
            if nextIndented != previewIndented || nextMerge != mergePreviewActive {
                previewIndented = nextIndented
                mergePreviewActive = nextMerge
                let baseOffset: CGFloat = startIndented ? indentOffset : 0
                let targetOffset: CGFloat = nextIndented ? indentOffset : 0
                let deltaX = targetOffset - baseOffset
                let scale: CGFloat = nextMerge ? 0.95 : 1.0
                UIView.animate(withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0) {
                    self.floatingSnapshot?.transform = CGAffineTransform(translationX: deltaX, y: 0)
                        .scaledBy(x: scale, y: scale)
                }
                UISelectionFeedbackGenerator().selectionChanged()
            }
        }
    }

    private func trackScrollEdges() {
        guard scrollTask == nil else { return }
        scrollTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                self?.scrollNearEdge()
            }
        }
    }

    private func scrollNearEdge() {
        guard let scroll = scrollView, let window = scroll.window, let pointInWindow else { return }
        let point = scroll.convert(pointInWindow, from: window)
        let inset = scroll.adjustedContentInset
        let top = scroll.bounds.minY + inset.top
        let bottom = scroll.bounds.maxY - inset.bottom
        let upper = max(0, min(1, (top + 52 - point.y) / 52))
        let lower = max(0, min(1, (point.y - bottom + 62) / 62))
        let offset = scroll.contentOffset
        let maximum = max(-inset.top, scroll.contentSize.height - scroll.bounds.height + inset.bottom)
        let y = min(maximum, max(-inset.top, offset.y + (lower - upper) * 9))
        guard y != offset.y else { return }
        scroll.contentOffset = CGPoint(x: offset.x, y: y)
        updateLanding(at: scroll.convert(pointInWindow, from: window), in: scroll)
    }

    private func stopScrolling() {
        scrollTask?.cancel()
        scrollTask = nil
        pointInWindow = nil
    }

    private func reset() {
        stopScrolling()
        holdTask?.cancel()
        holdTask = nil
        holdTarget = nil
        heldAt = nil
        pendingSource = nil
        actions = nil
        preview = nil
        dropPreviewTarget = nil
        floatingOverlay?.removeFromSuperview()
        floatingOverlay = nil
        floatingSnapshot = nil
        startIndented = false
        previewIndented = false
        mergePreviewActive = false
        setLanding(nil)
        source = nil
        if rows.allObjects.isEmpty {
            let enumerator = hostDrags.keyEnumerator()
            while let host = enumerator.nextObject() as? UIView {
                if let drag = hostDrags.object(forKey: host) {
                    host.removeInteraction(drag)
                }
            }
            hostDrags.removeAllObjects()
            scrollView?.removeInteraction(nativeDrop)
            scrollView = nil
        }
    }
}

@MainActor
final class ListRowDragAnchor: UIView {
    weak var reorder: ListRowReorder?
    var rowID = ""
    var actions: ListRowDragActions?
    private weak var connectedSuperview: UIView?
    private weak var connectedScroll: UIScrollView?
    private weak var connectedContextHost: UIView?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else {
            connectedSuperview = nil
            connectedScroll = nil
            connectedContextHost = nil
            reorder?.unregister(self)
            return
        }
        connect()
        // SwiftUI can install the row's context menu after this view mounts; look again so the drag is
        // paired with that menu (long press opens it, moving turns it into a drag).
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.connect()
        }
    }

    func connect() {
        if superview === connectedSuperview, let scroll = connectedScroll, scroll.window != nil,
           connectedContextHost != nil || actions == nil {
            reorder?.register(self, in: scroll, host: connectedContextHost)
            return
        }
        var parent = superview
        var contextHost: UIView?
        while let view = parent {
            if let scroll = view as? UIScrollView {
                // A SwiftUI List (a collection view) reorders through native `.onMove` instead (see
                // `onRowMove`): there the rows' context menus take the long press from this drag.
                if !(scroll is UICollectionView) {
                    connectedSuperview = superview
                    connectedScroll = scroll
                    connectedContextHost = contextHost
                    reorder?.register(self, in: scroll, host: contextHost)
                }
                return
            }
            if view.hasAppMenuInteraction {
                contextHost = view
            }
            parent = view.superview
        }
    }
}

private struct ListRowDragRegistration: UIViewRepresentable {
    let reorder: ListRowReorder
    let id: String
    let actions: ListRowDragActions?

    func makeUIView(context: Context) -> ListRowDragAnchor {
        let anchor = ListRowDragAnchor()
        anchor.isUserInteractionEnabled = false
        anchor.isAccessibilityElement = false
        return anchor
    }

    func updateUIView(_ anchor: ListRowDragAnchor, context: Context) {
        if anchor.reorder !== reorder { anchor.reorder?.unregister(anchor) }
        anchor.reorder = reorder
        anchor.rowID = id
        anchor.actions = actions
        if anchor.window != nil { anchor.connect() }
    }

    static func dismantleUIView(_ anchor: ListRowDragAnchor, coordinator: ()) {
        anchor.reorder?.unregister(anchor)
    }
}

extension View {
    @MainActor func listRowDrag(_ reorder: ListRowReorder, id: String, actions: ListRowDragActions? = nil,
                                enabled: Bool = true) -> some View {
        background {
            if enabled { ListRowDragRegistration(reorder: reorder, id: id, actions: actions) }
        }
    }
}

extension ListRowDrop {
    /// Converts a native `.onMove` (one row from `from`, inserted before `to`) into a drop.
    static func nativeMove(_ ids: [String], from: Int, to: Int) -> ListRowDrop? {
        guard ids.indices.contains(from) else { return nil }
        let source = ids[from]
        if to < ids.count {
            guard to != from, to != from + 1 else { return nil }
            return ListRowDrop(source: source, target: ids[to], position: .before)
        }
        guard let last = ids.last, last != source else { return nil }
        return ListRowDrop(source: source, target: last, position: .after)
    }
}

extension DynamicViewContent {
    /// Native List reordering (long press, then drag; works alongside context menus) that commits
    /// through the same drop actions the custom drag used. `ids` must match the ForEach rows.
    func onRowMove(_ ids: [String], enabled: Bool = true,
                   actions: @escaping (String) -> ListRowDragActions?) -> some DynamicViewContent {
        onMove(perform: enabled ? { source, destination in
            guard source.count == 1, let from = source.first,
                  let drop = ListRowDrop.nativeMove(ids, from: from, to: destination),
                  let actions = actions(drop.source), actions.accepts(drop.target) else { return }
            withAnimation(.snappy) { actions.commit(drop) }
        } : nil)
    }
}

extension UIDragInteraction {
    /// Mouse / trackpad (iPad pointer, Mac): lift only after the same hold as touch, so a click-drag
    /// still scrolls or swipes the row instead of starting a drag at once. The property only exists on
    /// newer SDKs/systems (not in the Xcode 26 SDK the CI builds with), so it is set by name when present.
    func liftOnlyAfterHold() {
        let key = "allowsPointerDragBeforeLiftDelay"
        guard responds(to: NSSelectorFromString("setAllowsPointerDragBeforeLiftDelay:")) else { return }
        setValue(false, forKey: key)
    }
}
