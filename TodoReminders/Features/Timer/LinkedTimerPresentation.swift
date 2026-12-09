import SwiftUI

/// Owns the navigation of a linked Focus session while sharing the existing TimerStore.
/// Closing returns to the source detail without stopping or resetting the timer.
@MainActor
struct LinkedTimerPresentation: View {
    @Binding var isPresented: Bool
    @State private var utility: AppUtility?
    @State private var showTimerSkin = false

    var body: some View {
        TimerRootView(onClose: { isPresented = false })
            // A cover cannot reveal a sidebar in the underlying app window. It must also
            // not replace the main Timer tab's pop handler, depth or suppression reasons.
            .environment(\.appChrome, nil)
            .environment(\.chromeBottomReserve, 0)
            .environment(\.appUtilityDestination, AppUtilityDestination($utility))
            .environment(\.openAppUtility, OpenAppUtilityAction { item in
                if item == .timerSkin { showTimerSkin = true }
                else { utility = item }
            })
            .sheet(isPresented: $showTimerSkin) { TimerSkinSheet().appStores() }
    }
}
