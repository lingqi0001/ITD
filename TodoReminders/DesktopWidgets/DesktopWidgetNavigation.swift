import SwiftUI
import UIKit

/// Routes cold and warm widget launches through existing pages and the existing timer actions.
@MainActor
struct DesktopWidgetNavigationModifier: ViewModifier {
    let chrome: AppChrome
    let visibleTabs: [AppTab]
    @EnvironmentObject private var timer: TimerStore
    @EnvironmentObject private var countdowns: CountdownStore
    @State private var destination: DesktopWidgetRoute?
    @State private var preview: TimerPreset?
    @State private var editing: TimerPresetRequest?

    func body(content: Content) -> some View {
        content
            .onOpenURL { url in
                guard let route = DesktopWidgetRoute(url: url) else { return }
                destination = nil; preview = nil; editing = nil
                // Another page's sheet (e.g. an editor) would block a new presentation from the root;
                // close whatever is on screen first, then route on the next turn of the run loop.
                Self.dismissPresentedModals {
                    Task { @MainActor in open(route) }
                }
            }
            .sheet(item: $destination) { route in
                Group {
                    switch route.kind {
                    case .countdown:
                        if let id = route.selection {
                            NavigationStack {
                                CountdownItemDetailView(route: id.hasPrefix(CountdownImportedItem.idPrefix) ? .imported(id) : .own(id))
                            }
                        }
                    case .interval:
                        if let id = route.selection {
                            NavigationStack { HomeWidgetDestination(route: .interval(id)) }
                        }
                    case .course: CourseNavigator(inSheet: true)
                    case .agenda: CalendarRootView()
                    case .countdownList: CountdownRootView()
                    case .timerShortcut: TimerRootView()
                    case .quadrant: QuadrantRootView()
                    }
                }
                .appStores()
            }
            .fullScreenCover(item: $preview) { preset in
                TimerPresetPreview(
                    preset: preset, palette: TimerPalettes.palette(id: preset.paletteId ?? timer.paletteId),
                    onStart: {
                        preview = nil
                        var started = preset
                        started.startsImmediately = true
                        timer.openPreset(started)
                        showTimer()
                    },
                    onEdit: {
                        preview = nil
                        editing = TimerPresetRequest(preset: preset, isNew: false)
                    },
                    onClose: { preview = nil }
                )
                .appStores()
            }
            .sheet(item: $editing) { request in
                TimerPresetEditor(original: request.preset, isNew: false,
                                  onSave: { timer.savePreset($0) }, onDelete: { timer.deletePreset(request.preset) })
                    .appStores()
            }
    }

    private static func dismissPresentedModals(then action: @escaping () -> Void) {
        let root = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }?.rootViewController
        guard let presented = root?.presentedViewController, !presented.isBeingDismissed else { action(); return }
        presented.dismiss(animated: false, completion: action)
    }

    private func open(_ route: DesktopWidgetRoute) {
        switch route.kind {
        case .countdown:
            // The detail page handles removed imports; never substitute a different countdown.
            destination = route
        case .interval:
            guard timer.sequences.contains(where: { $0.id == route.selection }) else { showTimer(); return }
            destination = route
        case .timerShortcut:
            guard let preset = timer.presets.first(where: { $0.id == route.selection }) else { showTimer(); return }
            if preset.startsImmediately { timer.openPreset(preset); showTimer() }
            else { preview = preset }
        case .countdownList: select(.countdown, fallback: route)
        case .agenda: select(.calendar, fallback: route)
        case .course: select(.courses, fallback: route)
        case .quadrant: select(.quadrant, fallback: route)
        }
    }

    private func select(_ tab: AppTab, fallback route: DesktopWidgetRoute) {
        if visibleTabs.contains(tab) { chrome.select(tab) } else { destination = route }
    }

    private func showTimer() {
        timer.mode = .countdown
        select(.timer, fallback: DesktopWidgetRoute(kind: .timerShortcut))
    }
}
