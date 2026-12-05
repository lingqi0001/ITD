import AppIntents
import SwiftUI
import WidgetKit

struct CourseDesktopIntent: DesktopSelectionIntent {
    static var title: LocalizedStringResource = "Course Table"
    static var desktopKind: DesktopWidgetKind { .course }
    var selectedCardID: String? { nil }
}

struct CourseDesktopWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: DesktopWidgetKind.course.widgetKind,
                               intent: CourseDesktopIntent.self,
                               provider: DesktopWidgetProvider<CourseDesktopIntent>()) { entry in
            DesktopWidgetSurface(entry: entry) { CourseDesktopContent(entry: entry) }
        }
        .configurationDisplayName("Course Table")
        .description("Your current and next classes.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// Feature ownership: replace this view; retain the shared provider, surface, and route contract.
struct CourseDesktopContent: View {
    let entry: DesktopWidgetEntry
    var body: some View { DesktopFeaturePlaceholder(entry: entry) }
}

