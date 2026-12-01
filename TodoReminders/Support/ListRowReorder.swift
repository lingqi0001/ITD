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
    let commit: (ListRowDrop) -> Void
}

/// Native drag previews and a temporary insertion position. The store changes once, on drop.
@MainActor
final class ListRowReorder: NSObject, ObservableObject, UIDragInteractionDelegate, UIDropInteractionDelegate {
    @Published private(set) var source: String?
    @Published private(set) var landing: ListRowDrop?

    private let isGrid: Bool
    private weak var scrollView: UIScrollView?
    private let rows = NSHashTable<ListRowDragAnchor>.weakObjects()
    private lazy var nativeDrag = UIDragInteraction(delegate: self)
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

    init(isGrid: Bool = false) {
        self.isGrid = isGrid
        super.init()
    }

    func register(_ row: ListRowDragAnchor, in scroll: UIScrollView) {
        rows.add(row)
        guard scrollView !== scroll else { return }
        scrollView?.removeInteraction(nativeDrag)
        scrollView?.removeInteraction(nativeDrop)
        scrollView = scroll
        nativeDrag.isEnabled = true
        scroll.addInteraction(nativeDrag)
        scroll.addInteraction(nativeDrop)
    }

    func unregister(_ row: ListRowDragAnchor) {
        rows.remove(row)
        if rows.allObjects.isEmpty, source == nil {
            scrollView?.removeInteraction(nativeDrag)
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
        preview = scroll.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero)
        session.localContext = self
        return [UIDragItem(itemProvider: NSItemProvider(object: row.rowID as NSString))]
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionIsRestrictedToDraggingApplication session: UIDragSession) -> Bool {
        true
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionAllowsMoveOperation session: UIDragSession) -> Bool {
        true
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionWillBegin session: UIDragSession) {
        source = pendingSource
    }

    func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: UIDragSession) -> UITargetedDragPreview? {
        guard let scroll = scrollView, let preview, scroll.window != nil else { return nil }
        let parameters = UIDragPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(roundedRect: preview.bounds, cornerRadius: 12)
        return UITargetedDragPreview(
            view: preview, parameters: parameters,
            target: UIDragPreviewTarget(container: scroll, center: CGPoint(x: origin.midX, y: origin.midY))
        )
    }

    func dragInteraction(_ interaction: UIDragInteraction, session: UIDragSession, didEndWith operation: UIDropOperation) {
        reset()
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        (session.localDragSession?.localContext as? ListRowReorder) === self
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        guard let scroll = scrollView, let window = scroll.window else { return UIDropProposal(operation: .cancel) }
        let point = session.location(in: scroll)
        pointInWindow = scroll.convert(point, to: window)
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
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
            actions.commit(landing)
            self.landing = nil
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
                center.x >= $0.1.minX - 20 && center.x <= $0.1.maxX + 20
        }
        guard let (target, frame) = targets.min(by: {
            distance(center.y, from: $0.1) < distance(center.y, from: $1.1)
        }) else { setHoldTarget(nil); setLanding(nil); return }

        let id = target.rowID
        let inset = frame.height * (holdTarget == id ? 0.20 : 0.25)
        if actions.canHold(id), center.y >= frame.minY + inset, center.y <= frame.maxY - inset {
            setHoldTarget(id)
            return
        }
        setHoldTarget(nil)
        setLanding(ListRowDrop(source: source, target: id, position: center.y < frame.midY ? .before : .after,
                               beyondRow: center.y > frame.maxY))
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

    private func setHoldTarget(_ target: String?) {
        guard holdTarget != target else { return }
        holdTask?.cancel()
        holdTarget = target
        heldAt = nil
        if landing?.position == .inside { setLanding(nil) }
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
        setLanding(nil)
        source = nil
    }
}

@MainActor
final class ListRowDragAnchor: UIView {
    weak var reorder: ListRowReorder?
    var rowID = ""
    var actions: ListRowDragActions?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { reorder?.unregister(self); return }
        connect()
    }

    func connect() {
        var parent = superview
        while let view = parent {
            if let scroll = view as? UIScrollView {
                // A SwiftUI List (a collection view) reorders through native `.onMove` instead (see
                // `onRowMove`): there the rows' context menus take the long press from this drag.
                if !(scroll is UICollectionView) { reorder?.register(self, in: scroll) }
                return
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
