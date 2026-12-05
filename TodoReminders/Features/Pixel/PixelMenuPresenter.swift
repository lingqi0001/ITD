import SwiftUI
import UIKit

private struct PixelMenuPresenterKey: EnvironmentKey {
    static let defaultValue: PixelMenuPresenter? = nil
}

extension EnvironmentValues {
    var pixelMenuPresenter: PixelMenuPresenter? {
        get { self[PixelMenuPresenterKey.self] }
        set { self[PixelMenuPresenterKey.self] = newValue }
    }
}

struct PixelMenuPage: Identifiable {
    let id = UUID()
    let content: AnyView
    let heading: AnyView?
}

/// One short-lived presentation belonging to its actual source window. An over-full-screen
/// hosting controller also works for menus inside a sheet, without creating another UIWindow.
@MainActor
final class PixelMenuPresenter: ObservableObject {
    @Published private(set) var pages: [PixelMenuPage] = []
    @Published private(set) var progress: Double = 0
    @Published private(set) var acceptsInput = false
    private(set) var lifecycle = PixelMenuLifecycle()
    private(set) var reducedMotion = false
    private var pendingAction: (() -> Void)?
    private var cancelledActionCleanup: (() -> Void)?
    private var started = false
    private weak var source: UIView?
    private weak var host: PixelMenuHostingController?
    private weak var sourceWindow: UIWindow?
    private var sourceFrame = CGRect.zero
    private static let active = NSMapTable<UIWindow, PixelMenuPresenter>.weakToWeakObjects()

    func present<Content: View>(from source: UIView, environment: EnvironmentValues, content: Content) {
        guard lifecycle.phase == .hidden,
              let window = source.window,
              Self.active.object(forKey: window) == nil,
              let parent = Self.topController(in: window),
              !parent.isBeingDismissed, !parent.isBeingPresented else { return }
        self.source = source
        sourceWindow = window
        sourceFrame = source.convert(source.bounds, to: window)
        reducedMotion = environment.accessibilityReduceMotion
        started = false
        pendingAction = nil
        cancelledActionCleanup = nil
        progress = 0
        acceptsInput = false
        let token = lifecycle.begin()
        pages = [PixelMenuPage(content: AnyView(content), heading: nil)]
        let root = PixelMenuOverlay(presenter: self)
            .environment(\.pixelMenuPresenter, self)
            .environment(\.self, environment)
        let controller = PixelMenuHostingController(rootView: AnyView(root))
        controller.modalPresentationStyle = .overFullScreen
        controller.modalTransitionStyle = .crossDissolve
        controller.view.backgroundColor = .clear
        controller.view.isOpaque = false
        controller.onDismiss = { [weak self] in self?.cancel(token: token) }
        controller.onEscape = { [weak self] in self?.back() }
        host = controller
        Self.active.setObject(self, forKey: window)
        parent.present(controller, animated: false)
    }

    func anchor(in bounds: CGRect) -> CGRect {
        guard let window = sourceWindow else { return CGRect(x: bounds.midX, y: bounds.midY, width: 1, height: 1) }
        if let source, source.window === window { sourceFrame = source.convert(source.bounds, to: window) }
        guard let view = host?.view else { return sourceFrame }
        return view.convert(sourceFrame, from: window)
    }

    func measured() {
        guard !started, lifecycle.phase == .opening else { return }
        started = true
        let token = lifecycle.generation
        withAnimation(reducedMotion ? nil : .linear(duration: PixelMenuMotion.openDuration), completionCriteria: .removed) {
            progress = 1
        } completion: { [weak self] in
            guard let self else { return }
            self.lifecycle.opened(token)
            self.acceptsInput = self.lifecycle.phase == .open
        }
    }

    func push<Content: View, Heading: View>(content: Content, heading: Heading) {
        guard acceptsInput else { return }
        withAnimation(reducedMotion ? nil : .linear(duration: PixelMenuMotion.submenuDuration)) {
            pages.append(PixelMenuPage(content: AnyView(content), heading: AnyView(heading)))
        }
    }

    func back() {
        guard lifecycle.phase == .opening || lifecycle.phase == .open else { return }
        if pages.count > 1 && acceptsInput {
            withAnimation(reducedMotion ? nil : .linear(duration: PixelMenuMotion.submenuDuration)) { _ = pages.popLast() }
        } else { close() }
    }

    func perform(_ action: @escaping () -> Void) { close(then: action) }

    func close(then action: (() -> Void)? = nil) {
        let token = lifecycle.generation
        guard lifecycle.close(token) else { return }
        acceptsInput = false
        pendingAction = action
        withAnimation(reducedMotion ? nil : .linear(duration: PixelMenuMotion.closeDuration), completionCriteria: .removed) {
            progress = 0
        } completion: { [weak self] in self?.finish(token: token) }
    }

    /// Source removal or scene deactivation cancels the queued action as well as the surface.
    func cancel(token: UInt? = nil) {
        guard token == nil || token == lifecycle.generation else { return }
        cancelledActionCleanup?()
        cancelledActionCleanup = nil
        pendingAction = nil
        guard lifecycle.phase != .hidden else { return }
        if lifecycle.phase != .closing { _ = lifecycle.close(lifecycle.generation) }
        finish(token: lifecycle.generation)
    }

    private func finish(token: UInt) {
        guard lifecycle.finish(token) else { return }
        let action = pendingAction
        pendingAction = nil
        cancelledActionCleanup = nil
        acceptsInput = false
        if let window = sourceWindow, Self.active.object(forKey: window) === self { Self.active.removeObject(forKey: window) }
        let controller = host
        controller?.onDismiss = nil
        controller?.onEscape = nil
        host = nil
        let cleanup = { [weak self] in
            self?.pages.removeAll()
            // Presenting the next editor/share sheet is safe only after UIKit has removed this host.
            action?()
        }
        if let controller, controller.presentingViewController != nil {
            controller.dismiss(animated: false, completion: cleanup)
        } else { cleanup() }
    }

    func share(_ items: [Any], cleanup: (() -> Void)? = nil) {
        guard acceptsInput else { cleanup?(); return }
        cancelledActionCleanup = cleanup
        weak var window = sourceWindow
        let rect = sourceFrame
        perform {
            guard let window, let parent = Self.topController(in: window) else { cleanup?(); return }
            let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
            if let popover = controller.popoverPresentationController {
                popover.sourceView = parent.view
                popover.sourceRect = parent.view.convert(rect, from: window)
            }
            controller.completionWithItemsHandler = { _, _, _, _ in cleanup?() }
            parent.present(controller, animated: true)
        }
    }

    private static func topController(in window: UIWindow) -> UIViewController? {
        var current = window.rootViewController
        while let controller = current {
            if let presented = controller.presentedViewController, !presented.isBeingDismissed { current = presented }
            else if let navigation = controller as? UINavigationController, let visible = navigation.visibleViewController { current = visible }
            else if let tab = controller as? UITabBarController, let selected = tab.selectedViewController { current = selected }
            else { return controller }
        }
        return nil
    }
}

@MainActor
private final class PixelMenuHostingController: UIHostingController<AnyView> {
    var onDismiss: (() -> Void)?
    var onEscape: (() -> Void)?
    override var canBecomeFirstResponder: Bool { true }
    override var keyCommands: [UIKeyCommand]? {
        (super.keyCommands ?? []) + [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape))]
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }
    @objc private func escape() { onEscape?() }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if presentingViewController == nil { onDismiss?() }
    }
}

/// Source geometry without taking ownership of taps or changing the label's hit testing.
@MainActor
final class PixelMenuSource: ObservableObject {
    weak var view: UIView?
}

struct PixelMenuSourceRegistration: UIViewRepresentable {
    let source: PixelMenuSource
    func makeUIView(context: Context) -> SourceView {
        let view = SourceView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.sourceReference = source
        source.view = view
        return view
    }
    func updateUIView(_ view: SourceView, context: Context) {
        if view.sourceReference !== source {
            if view.sourceReference?.view === view { view.sourceReference?.view = nil }
            view.sourceReference = source
        }
        source.view = view
    }
    static func dismantleUIView(_ view: SourceView, coordinator: ()) {
        if view.sourceReference?.view === view { view.sourceReference?.view = nil }
    }
    final class SourceView: UIView {
        weak var sourceReference: PixelMenuSource?
    }
}
