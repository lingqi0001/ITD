#if targetEnvironment(macCatalyst)
import ObjectiveC
import UIKit

/// Esc closes the frontmost sheet, full-screen cover or popover on a Mac.
///
/// Screens with their own Close / Cancel button bind it with `.keyboardShortcut(.cancelAction)`, so Esc
/// runs that button (and its "discard changes?" check). Every other presentation gets this fallback: the
/// Esc key command is attached to each presented controller, and closing goes through the presentation
/// controller's delegate exactly like a swipe-down on iPhone, so SwiftUI clears its `isPresented` / `item`
/// binding and `.interactiveDismissDisabled` still blocks it.
@MainActor
enum EscapeKeyDismiss {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        let cls = UIViewController.self
        guard let original = class_getInstanceMethod(cls, #selector(UIViewController.present(_:animated:completion:))),
              let replacement = class_getInstanceMethod(cls, #selector(UIViewController.chrono_present(_:animated:completion:)))
        else { return }
        method_exchangeImplementations(original, replacement)
    }

    fileprivate static func command() -> UIKeyCommand {
        let command = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [],
                                   action: #selector(UIViewController.chrono_escapeDismiss(_:)))
        command.discoverabilityTitle = String(localized: "Close")
        return command
    }
}

extension UIViewController {
    /// Swapped with `present(_:animated:completion:)`: calling it runs the original implementation.
    @objc dynamic fileprivate func chrono_present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)?) {
        // Alerts already map Esc to their cancel action, and pixel menus close themselves on Esc.
        if !(controller is UIAlertController),
           !(controller.keyCommands ?? []).contains(where: { $0.input == UIKeyCommand.inputEscape }) {
            controller.addKeyCommand(EscapeKeyDismiss.command())
        }
        chrono_present(controller, animated: animated, completion: completion)
    }

    /// Any controller in the responder chain can receive this; it always closes the topmost presentation.
    @objc dynamic fileprivate func chrono_escapeDismiss(_ sender: UIKeyCommand) {
        guard let root = view.window?.rootViewController else { return }
        var top = root
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        guard top !== root, !top.isBeingPresented, !(top is UIAlertController),
              let presentation = top.presentationController,
              // Without a delegate nothing would reset SwiftUI's presentation state, so leave it alone.
              let delegate = presentation.delegate
        else { return }
        if delegate.presentationControllerShouldDismiss?(presentation) == false {
            delegate.presentationControllerDidAttemptToDismiss?(presentation)
            return
        }
        delegate.presentationControllerWillDismiss?(presentation)
        top.dismiss(animated: true) {
            delegate.presentationControllerDidDismiss?(presentation)
        }
    }
}
#endif
