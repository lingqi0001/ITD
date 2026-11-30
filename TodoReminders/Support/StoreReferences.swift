import SwiftUI

// Plain environment references to stores for views that only *call* them (button actions, sheets).
// `@EnvironmentObject` would subscribe the view to every change: TimerStore publishes 60 times a
// second while a timer runs, which re-rendered every reminder row and calendar row.

private struct TimerStoreRefKey: EnvironmentKey {
    static let defaultValue: TimerStore? = nil
}

private struct CountdownStoreRefKey: EnvironmentKey {
    static let defaultValue: CountdownStore? = nil
}

extension EnvironmentValues {
    var timerStoreRef: TimerStore? {
        get { self[TimerStoreRefKey.self] }
        set { self[TimerStoreRefKey.self] = newValue }
    }

    var countdownStoreRef: CountdownStore? {
        get { self[CountdownStoreRefKey.self] }
        set { self[CountdownStoreRefKey.self] = newValue }
    }
}
