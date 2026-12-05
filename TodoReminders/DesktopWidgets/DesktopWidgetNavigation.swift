import SwiftUI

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
                open(route)
            }
            .sheet(item: $destination) { route in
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
                }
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
            }
            .sheet(item: $editing) { request in
                TimerPresetEditor(original: request.preset, isNew: false,
                                  onSave: { timer.savePreset($0) }, onDelete: { timer.deletePreset(request.preset) })
            }
    }

    private func open(_ route: DesktopWidgetRoute) {
        destination = nil; preview = nil; editing = nil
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
