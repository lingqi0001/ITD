import SwiftUI

@main
struct ChronoWatchApp: App {
    @StateObject private var lists = WatchListStore()
    @StateObject private var timers = WatchTimerStore()

    var body: some Scene {
        WindowGroup {
            WatchHomeView()
                .environmentObject(lists)
                .environmentObject(timers)
                .preferredColorScheme(.dark)
        }
    }
}
