import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Payload

/// Cross-screen drag payload carried inside `UIDragItem` / `.draggable` providers so reminders,
/// subtasks, sections, and matrix items can move across lists, Timer, Quadrant, and Sidebar.
struct CrossScreenDragPayload: Codable, Equatable {
    enum Kind: String, Codable {
        case reminder
        case subtask
        case section
        case event
    }

    var kind: Kind
    var id: String
    var title: String
    var sourceListId: String? = nil
    var parentId: String? = nil
    var sectionId: String? = nil
    var colorArgb: UInt32? = nil
    var completed: Bool = false
    var dueAtMs: Int64? = nil
    var flagged: Bool = false
    var priority: Int = 0
    var urgent: Bool = false
    var timerLink: TimerLink? = nil
    var quadrantKey: String? = nil

    var canSwitchTabs: Bool {
        kind == .reminder || kind == .event
    }

    var encodedString: String {
        guard let data = try? JSONEncoder().encode(self),
              let text = String(data: data, encoding: .utf8) else {
            return id
        }
        return text
    }

    static func read(_ raw: String) -> CrossScreenDragPayload? {
        guard let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(CrossScreenDragPayload.self, from: data)
    }

    static func reminder(_ reminder: Reminder, in list: ReminderList?) -> CrossScreenDragPayload {
        let color = list?.colorArgb ?? ListPalette.defaultArgb
        let dueMs = reminder.effectiveDueAt.map { Int64($0.timeIntervalSince1970 * 1000) }
        let link = TimerLink(
            kind: .reminder,
            targetId: reminder.id,
            occurrenceStartAt: dueMs,
            containerId: list?.id,
            titleSnapshot: reminder.title,
            colorArgb: color
        )
        let qKey = list.map { "r:\($0.id):\(reminder.id)" }
        return CrossScreenDragPayload(
            kind: .reminder,
            id: reminder.id,
            title: reminder.title,
            sourceListId: list?.id,
            sectionId: reminder.sectionId,
            colorArgb: color,
            completed: reminder.completed,
            dueAtMs: dueMs,
            flagged: reminder.flagged,
            priority: reminder.priority,
            urgent: reminder.urgent,
            timerLink: link,
            quadrantKey: qKey
        )
    }

    static func subtask(_ subtask: ReminderSubtask, parentId: String, in list: ReminderList?) -> CrossScreenDragPayload {
        CrossScreenDragPayload(
            kind: .subtask,
            id: subtask.id,
            title: subtask.title,
            sourceListId: list?.id,
            parentId: parentId,
            colorArgb: list?.colorArgb ?? ListPalette.defaultArgb,
            completed: subtask.completed,
            flagged: subtask.details?.flagged ?? false,
            priority: subtask.details?.priority ?? 0,
            urgent: subtask.details?.urgent ?? false
        )
    }

    static func section(_ section: ListSection, in list: ReminderList?) -> CrossScreenDragPayload {
        CrossScreenDragPayload(
            kind: .section,
            id: section.id,
            title: section.title,
            sourceListId: list?.id,
            sectionId: section.id,
            colorArgb: list?.colorArgb ?? ListPalette.defaultArgb
        )
    }

    @MainActor
    static func quadrantItem(_ item: QuadrantItem, store: ReminderStore, calendarStore: CalendarStore) -> CrossScreenDragPayload {
        if let reminder = item.reminder {
            let list = item.listId.flatMap { store.list(id: $0) }
            return Self.reminder(reminder, in: list)
        }
        if let event = item.event {
            let color = calendarStore.calendar(id: event.calendarId)?.colorArgb
            let startMs = Int64(event.startAt.timeIntervalSince1970 * 1000)
            let endMs = Int64(event.endAt.timeIntervalSince1970 * 1000)
            let link = TimerLink(
                kind: .event,
                targetId: event.id,
                occurrenceStartAt: startMs,
                occurrenceEndAt: endMs,
                containerId: event.calendarId,
                titleSnapshot: event.title,
                colorArgb: color,
                allDay: event.allDay
            )
            return CrossScreenDragPayload(
                kind: .event,
                id: event.id,
                title: event.title,
                colorArgb: color,
                dueAtMs: startMs,
                flagged: event.flagged,
                urgent: event.alertMinutes != nil,
                timerLink: link,
                quadrantKey: item.key
            )
        }
        return CrossScreenDragPayload(kind: .reminder, id: item.key, title: item.title, quadrantKey: item.key)
    }
}

// MARK: - Window-wide drag coordinator

/// Coordinates cross-screen drag state (moving `ListRowReorder` floating previews beyond their origin
/// `UIScrollView` and notifying Timer / Quadrant / Tab Bar / Sidebar drop targets).
@MainActor
final class CrossScreenDrag: ObservableObject {
    static let shared = CrossScreenDrag()

    @Published private(set) var active: CrossScreenDragPayload?
    private(set) var windowPoint: CGPoint?

    weak var activeReorder: ListRowReorder?
    private weak var floatingCard: UIView?
    private var floatingGrab: CGPoint = .zero
    private(set) var didCommitExternally = false
    /// `begin` runs while the row is still lifting (or when a SwiftUI drag preview is built), before
    /// any drag session exists. If the press turns into a context menu or the finger lifts early, no
    /// end callback ever arrives and `active` would stick: Timer kept showing "Drop to Link" and the
    /// drop bridges kept eating taps. This flag is set once a real session is seen moving.
    private(set) var sessionLive = false

    private init() {}

    func begin(payload: CrossScreenDragPayload, reorder: ListRowReorder? = nil) {
        if active != payload { active = payload }
        activeReorder = reorder
        didCommitExternally = false
        sessionLive = false
    }

    /// A drag session has actually begun / is being delivered to a drop target.
    func noteSessionLive() {
        if active != nil { sessionLive = true }
    }

    /// Clears drag state left behind by a press that never became a drag. Called on a real tap.
    func healIfStale() {
        guard active != nil, !sessionLive else { return }
        end()
    }

    func attachFloatingCard(_ card: UIView?, grab: CGPoint) {
        floatingCard = card
        floatingGrab = grab
    }

    // The list drags draw their own floating card (the system preview is empty), so the card only
    // moves when something calls `updatePoint`. Once another tab is shown, SwiftUI's own drop
    // interaction on the hosting view claims the session before the window-level tracker, and no
    // drop delegate reports the finger any more: the card froze until the user went back. Reading
    // the session's location every frame keeps the card under the finger on every page.
    private var trackedSession: UIDragSession?
    private weak var trackedWindow: UIWindow?
    private var displayLink: CADisplayLink?

    func trackSession(_ session: UIDragSession, in window: UIWindow?) {
        trackedSession = session
        trackedWindow = window
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: DisplayLinkTarget { [weak self] in
            MainActor.assumeIsolated { self?.tickTrackedSession() }
        }, selector: #selector(DisplayLinkTarget.tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func tickTrackedSession() {
        guard active != nil, let session = trackedSession, let window = trackedWindow else { return }
        updatePoint(session.location(in: window))
    }

    private func stopTracking() {
        displayLink?.invalidate()
        displayLink = nil
        trackedSession = nil
        trackedWindow = nil
    }

    func updatePoint(_ pointInWindow: CGPoint?) {
        windowPoint = pointInWindow
        if let pointInWindow, let card = floatingCard, card.superview != nil {
            card.center = CGPoint(x: pointInWindow.x - floatingGrab.x, y: pointInWindow.y - floatingGrab.y)
        }
    }

    func markExternalCommit(targetRectInWindow: CGRect? = nil) {
        didCommitExternally = true
        let card = floatingCard
        floatingCard = nil
        if let card, card.superview != nil {
            UIView.animate(withDuration: 0.2, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
                if let rect = targetRectInWindow {
                    card.center = CGPoint(x: rect.midX, y: rect.midY)
                }
                card.transform = CGAffineTransform(scaleX: 0.65, y: 0.65)
                card.alpha = 0
                card.layer.shadowOpacity = 0
            } completion: { _ in
                card.removeFromSuperview()
            }
        }
        activeReorder?.finishExternalDrop()
        resetState()
    }

    func end() {
        floatingCard = nil
        activeReorder = nil
        resetState()
    }

    private func resetState() {
        stopTracking()
        if active != nil { active = nil }
        sessionLive = false
        windowPoint = nil
    }

    /// Resolves a `CrossScreenDragPayload` from a `UIDropSession` using shared state first and falling back
    /// to decoding the dragged string item.
    func loadPayload(from session: UIDropSession, completion: @escaping @MainActor (CrossScreenDragPayload?) -> Void) {
        if let current = active {
            completion(current)
            return
        }
        guard session.canLoadObjects(ofClass: NSString.self) else {
            completion(nil)
            return
        }
        session.loadObjects(ofClass: NSString.self) { items in
            let text = (items.first as? NSString) as String?
            Task { @MainActor in
                completion(text.flatMap(CrossScreenDragPayload.read))
            }
        }
    }
}

/// `CADisplayLink` retains its target; this small NSObject keeps the coordinator out of that cycle.
private final class DisplayLinkTarget: NSObject {
    let onTick: () -> Void
    init(_ onTick: @escaping () -> Void) { self.onTick = onTick }
    @objc func tick() { onTick() }
}

// MARK: - UIKit Drop Target & Window Tracking Bridges

/// Attaches a `UIDropInteraction` behind/over any SwiftUI view so both UIKit `ListRowReorder` drags
/// and SwiftUI `.draggable` drags report continuous window coordinates, hover state, and drops.
struct CrossScreenDropTargetModifier: ViewModifier {
    var operation: UIDropOperation = .copy
    var isEnabled: Bool = true
    var accepts: (CrossScreenDragPayload) -> Bool
    var onHoverChanged: (Bool) -> Void
    var onDrop: (CrossScreenDragPayload, CGRect?) -> Bool

    func body(content: Content) -> some View {
        content.overlay {
            if isEnabled {
                CrossScreenDropBridge(
                    operation: operation,
                    accepts: accepts,
                    onHoverChanged: onHoverChanged,
                    onDrop: onDrop
                )
            }
        }
    }
}

extension View {
    func crossScreenDropTarget(
        operation: UIDropOperation = .copy,
        enabled: Bool = true,
        accepts: @escaping (CrossScreenDragPayload) -> Bool,
        onHoverChanged: @escaping (Bool) -> Void = { _ in },
        onDrop: @escaping (CrossScreenDragPayload, CGRect?) -> Bool
    ) -> some View {
        modifier(CrossScreenDropTargetModifier(
            operation: operation,
            isEnabled: enabled,
            accepts: accepts,
            onHoverChanged: onHoverChanged,
            onDrop: onDrop
        ))
    }

    /// Exports a full `CrossScreenDragPayload` from SwiftUI `List`-based rows so Smart Lists, Search,
    /// Tags, and Calendar reminders can drag to Timer, Matrix, or Sidebar Lists.
    func crossScreenReminderDraggable(_ ref: ReminderRef, list: ReminderList?) -> some View {
        let payload = CrossScreenDragPayload.reminder(ref.reminder, in: list)
        return draggable(payload.encodedString) {
            HStack(spacing: 8) {
                Circle()
                    .strokeBorder(list?.color ?? Color.accentColor, lineWidth: 1.5)
                    .frame(width: 18, height: 18)
                Text(ref.reminder.title.isEmpty ? String(localized: "New Reminder") : ref.reminder.title)
                    .font(.subheadline)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).pixelFill(Color(.secondarySystemGroupedBackground)))
            .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onAppear { CrossScreenDrag.shared.begin(payload: payload) }
        }
    }

    /// Spring-loads a tab or sidebar navigation destination when hovering a dragged reminder over it (~350ms).
    func crossScreenSpringLoad(
        enabled: Bool = true,
        highlightRadius: CGFloat = 14,
        onTrigger: @escaping @MainActor () -> Void
    ) -> some View {
        modifier(CrossScreenSpringLoadModifier(isEnabled: enabled, highlightRadius: highlightRadius, onTrigger: onTrigger))
    }

    /// Accepts dragged reminders, subtasks, or sections dropped onto a user list row in the sidebar.
    func crossScreenListDropTarget(list: ReminderList, store: ReminderStore) -> some View {
        modifier(CrossScreenListDropModifier(list: list, store: store))
    }
}

private struct CrossScreenSpringLoadModifier: ViewModifier {
    let isEnabled: Bool
    let highlightRadius: CGFloat
    let onTrigger: @MainActor () -> Void

    @State private var isHovered = false
    @State private var hoverTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .background {
                if isHovered {
                    RoundedRectangle(cornerRadius: highlightRadius, style: .continuous)
                        .pixelFill(Color.accentColor.opacity(0.16))
                }
            }
            .scaleEffect(isHovered ? 1.04 : 1)
            .animation(.easeOut(duration: 0.15), value: isHovered)
            .crossScreenDropTarget(
                operation: .copy,
                enabled: isEnabled,
                accepts: { $0.canSwitchTabs },
                onHoverChanged: { hovered in
                    isHovered = hovered
                    hoverTask?.cancel()
                    if hovered {
                        hoverTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(350))
                            guard !Task.isCancelled, isHovered else { return }
                            UISelectionFeedbackGenerator().selectionChanged()
                            onTrigger()
                        }
                    } else {
                        hoverTask = nil
                    }
                },
                onDrop: { payload, _ in
                    guard payload.canSwitchTabs else { return false }
                    onTrigger()
                    return false
                }
            )
            .onDisappear {
                hoverTask?.cancel()
                hoverTask = nil
                isHovered = false
            }
    }
}

private struct CrossScreenListDropModifier: ViewModifier {
    let list: ReminderList
    @ObservedObject var store: ReminderStore

    @State private var isHovered = false

    private var acceptsListDrop: Bool {
        !list.isGroup && !list.isSmartList
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if isHovered {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .pixelFill(Color.accentColor.opacity(0.16))
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeOut(duration: 0.15), value: isHovered)
            .crossScreenDropTarget(
                operation: .move,
                enabled: acceptsListDrop,
                accepts: { payload in
                    (payload.kind == .reminder || payload.kind == .subtask || payload.kind == .section)
                        && payload.sourceListId != list.id
                },
                onHoverChanged: { isHovered = $0 },
                onDrop: { payload, _ in
                    guard payload.sourceListId != list.id else { return false }
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                        store.moveCrossScreen(payload, toList: list.id)
                    }
                    return true
                }
            )
            .dropDestination(for: String.self) { values, _ in
                guard acceptsListDrop,
                      let raw = values.first,
                      let payload = CrossScreenDragPayload.read(raw),
                      payload.sourceListId != list.id else { return false }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                    store.moveCrossScreen(payload, toList: list.id)
                }
                CrossScreenDrag.shared.markExternalCommit()
                return true
            } isTargeted: { isHovered = $0 }
    }
}

private struct CrossScreenDropBridge: UIViewRepresentable {
    let operation: UIDropOperation
    let accepts: (CrossScreenDragPayload) -> Bool
    let onHoverChanged: (Bool) -> Void
    let onDrop: (CrossScreenDragPayload, CGRect?) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> PassthroughDropView {
        let view = PassthroughDropView()
        view.backgroundColor = .clear
        let interaction = UIDropInteraction(delegate: context.coordinator)
        view.addInteraction(interaction)
        context.coordinator.hostView = view
        return view
    }

    func updateUIView(_ view: PassthroughDropView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.hostView = view
    }

    final class PassthroughDropView: UIView {
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            // Only participate in hit-testing during an active cross-screen drag so normal taps,
            // swipes, and context menus pass straight through to the SwiftUI content underneath.
            MainActor.assumeIsolated {
                let drag = CrossScreenDrag.shared
                guard drag.active != nil, self.point(inside: point, with: event) else {
                    return nil
                }
                // A real finger tap while no drag session is live means the drag state is stale
                // (press ended without a drag): clear it and let the tap through.
                if let event, event.type == .touches, !drag.sessionLive {
                    DispatchQueue.main.async { CrossScreenDrag.shared.healIfStale() }
                    return nil
                }
                return self
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIDropInteractionDelegate {
        var parent: CrossScreenDropBridge
        weak var hostView: UIView?
        private var isHovered = false

        init(parent: CrossScreenDropBridge) {
            self.parent = parent
        }

        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
            CrossScreenDrag.shared.noteSessionLive()
            if let payload = CrossScreenDrag.shared.active {
                return parent.accepts(payload)
            }
            return session.canLoadObjects(ofClass: NSString.self)
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnter session: UIDropSession) {
            setHover(canAcceptCurrent())
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
            if let view = hostView, let window = view.window {
                CrossScreenDrag.shared.updatePoint(session.location(in: window))
            }
            let valid = canAcceptCurrent()
            setHover(valid)
            return UIDropProposal(operation: valid ? parent.operation : .cancel)
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
            setHover(false)
        }

        func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
            setHover(false)
            let rectInWindow = hostView.flatMap { view in
                view.window.map { view.convert(view.bounds, to: $0) }
            }
            CrossScreenDrag.shared.loadPayload(from: session) { payload in
                guard let payload, self.parent.accepts(payload) else { return }
                if self.parent.onDrop(payload, rectInWindow) {
                    CrossScreenDrag.shared.markExternalCommit(targetRectInWindow: rectInWindow)
                }
            }
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
            setHover(false)
        }

        private func canAcceptCurrent() -> Bool {
            CrossScreenDrag.shared.active.map(parent.accepts) ?? true
        }

        private func setHover(_ next: Bool) {
            guard isHovered != next else { return }
            isHovered = next
            parent.onHoverChanged(next)
        }
    }
}

/// Installed on the root app chrome so `floatingOverlay` tracks smoothly even outside scrollable lists
/// and stale SwiftUI `.draggable` sessions are always cleaned up on `sessionDidEnd`.
struct CrossScreenRootWindowDropOverlay: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> RootTrackerView {
        let view = RootTrackerView()
        view.coordinator = context.coordinator
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: RootTrackerView, context: Context) {
        view.coordinator = context.coordinator
        view.attachIfNeeded()
    }

    @MainActor
    final class RootTrackerView: UIView {
        weak var coordinator: Coordinator?

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            nil
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attachIfNeeded()
        }

        func attachIfNeeded() {
            guard let window, let coordinator else { return }
            coordinator.attach(to: window)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIDropInteractionDelegate {
        private weak var attachedView: UIView?
        private var interaction: UIDropInteraction?

        func attach(to view: UIView) {
            guard attachedView !== view else { return }
            if let old = attachedView, let interaction {
                old.removeInteraction(interaction)
            }
            let drop = UIDropInteraction(delegate: self)
            view.addInteraction(drop)
            attachedView = view
            interaction = drop
        }

        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
            CrossScreenDrag.shared.noteSessionLive()
            return CrossScreenDrag.shared.active != nil || session.canLoadObjects(ofClass: NSString.self)
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
            CrossScreenDrag.shared.noteSessionLive()
            if let window = (attachedView as? UIWindow) ?? attachedView?.window {
                CrossScreenDrag.shared.updatePoint(session.location(in: window))
            }
            return UIDropProposal(operation: .cancel)
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
            CrossScreenDrag.shared.end()
        }
    }
}
