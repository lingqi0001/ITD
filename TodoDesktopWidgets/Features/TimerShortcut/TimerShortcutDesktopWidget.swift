import AppIntents
import SwiftUI
import WidgetKit

struct TimerShortcutDesktopIntent: DesktopSelectionIntent {
    static var title: LocalizedStringResource = "Timer Shortcut"
    static var desktopKind: DesktopWidgetKind { .timerShortcut }
    @Parameter(title: "Item") var item: TimerShortcutDesktopEntity?
    var selectedCardID: String? { item?.id }
}

struct TimerShortcutDesktopWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: DesktopWidgetKind.timerShortcut.widgetKind,
                               intent: TimerShortcutDesktopIntent.self,
                               provider: DesktopWidgetProvider<TimerShortcutDesktopIntent>()) { entry in
            DesktopWidgetSurface(entry: entry) { TimerShortcutDesktopContent(entry: entry) }
        }
        .configurationDisplayName("Timer Shortcut")
        .description("A saved timer and its current status.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// Feature ownership: replace this view; retain the shared provider, surface, and route contract.
struct TimerShortcutDesktopContent: View {
    let entry: DesktopWidgetEntry
    var body: some View { DesktopFeaturePlaceholder(entry: entry) }
}

struct TimerShortcutDesktopEntity: AppEntity {
    var id: String
    var title: String
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Timer Shortcut"
    static var defaultQuery = TimerShortcutDesktopQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct TimerShortcutDesktopQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [TimerShortcutDesktopEntity] {
        let all = values()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }
    func suggestedEntities() async throws -> [TimerShortcutDesktopEntity] { values() }
    func defaultResult() async -> TimerShortcutDesktopEntity? { values().first }
    private func values() -> [TimerShortcutDesktopEntity] {
        guard case .ready(let snapshot) = DesktopWidgetStorage.shared.load() else { return [] }
        return snapshot.cards.filter { $0.kind == .timerShortcut }.map { TimerShortcutDesktopEntity(id: $0.id, title: $0.title) }
    }
}

