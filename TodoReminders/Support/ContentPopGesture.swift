import SwiftUI
import UIKit

/// iOS 26 lets a right swipe from anywhere on a pushed page pop the navigation stack
/// (`interactiveContentPopGestureRecognizer`). On pages whose rows have leading swipe actions
/// (indent, reschedule…) that gesture wins, so right-swiping a row goes back instead.
/// This turns it off while the page is on screen; the system edge swipe back still works.
private struct ContentPopGestureDisabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        private weak var disabledIn: UINavigationController?

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            setContentPopDisabled(true)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            // The hosting controller may only be in the navigation stack by now.
            setContentPopDisabled(true)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            setContentPopDisabled(false)
        }

        private func setContentPopDisabled(_ disabled: Bool) {
            guard #available(iOS 26.0, *) else { return }
            guard let nav = navigationController ?? disabledIn else { return }
            nav.interactiveContentPopGestureRecognizer?.isEnabled = !disabled
            disabledIn = disabled ? nav : nil
        }
    }
}

extension View {
    /// Keeps a row's right swipe from popping the page (see `ContentPopGestureDisabler`).
    func disablesContentPopGesture() -> some View {
        background { ContentPopGestureDisabler().frame(width: 0, height: 0).allowsHitTesting(false) }
    }
}
