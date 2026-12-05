#if DEBUG
import SwiftUI
import WidgetKit

#Preview("Countdown · Small", as: .systemSmall) {
    CountdownDesktopWidget()
} timeline: {
    DesktopWidgetProvider<CountdownDesktopIntent>.example(at: Date())
}

#Preview("Countdown · Medium", as: .systemMedium) {
    CountdownDesktopWidget()
} timeline: {
    DesktopWidgetProvider<CountdownDesktopIntent>.example(at: Date())
}

#Preview("Countdown · Large", as: .systemLarge) {
    CountdownDesktopWidget()
} timeline: {
    DesktopWidgetProvider<CountdownDesktopIntent>.example(at: Date())
}
#endif
