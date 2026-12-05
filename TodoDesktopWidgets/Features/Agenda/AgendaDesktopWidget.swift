import AppIntents
import SwiftUI
import WidgetKit

struct AgendaDesktopIntent: DesktopSelectionIntent {
    static var title: LocalizedStringResource = "Today's Agenda"
    static var desktopKind: DesktopWidgetKind { .agenda }
    var selectedCardID: String? { nil }
}

struct AgendaDesktopWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: DesktopWidgetKind.agenda.widgetKind,
                               intent: AgendaDesktopIntent.self,
                               provider: DesktopWidgetProvider<AgendaDesktopIntent>()) { entry in
            DesktopWidgetSurface(entry: entry) { AgendaDesktopContent(entry: entry) }
        }
        .configurationDisplayName("Today's Agenda")
        .description("Today's events and open dated reminders.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// Feature ownership: replace this view; retain the shared provider, surface, and route contract.
struct AgendaDesktopContent: View {
    let entry: DesktopWidgetEntry
    var body: some View { DesktopFeaturePlaceholder(entry: entry) }
}

