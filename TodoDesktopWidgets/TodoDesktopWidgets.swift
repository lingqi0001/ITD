import SwiftUI
import WidgetKit

@main
struct TodoDesktopWidgetBundle: WidgetBundle {
    var body: some Widget {
        CountdownDesktopWidget()
        CountdownListDesktopWidget()
        AgendaDesktopWidget()
        CalendarDesktopWidget()
        CourseDesktopWidget()
        TimerShortcutDesktopWidget()
        IntervalDesktopWidget()
        QuadrantDesktopWidget()
        RemindersDesktopWidget()
    }
}
