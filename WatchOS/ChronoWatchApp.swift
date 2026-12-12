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
                .task {
                    lists.onTimerStateReceived = { [weak timers] state in
                        timers?.applyRemoteState(state)
                    }
                    timers.onLocalStateChanged = { [weak lists] state in
                        lists?.sendTimerState(state)
                    }
                    if let cachedTimer = lists.snapshot?.timerState {
                        timers.applyRemoteState(cachedTimer)
                    }
                    // A change made here that never reached the iPhone is newer than the cached snapshot.
                    if let pending = lists.pendingTimerState {
                        timers.applyRemoteState(pending)
                    }
                }
        }
    }
}
