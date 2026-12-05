import AppIntents
import SwiftUI
import WidgetKit

struct IntervalDesktopIntent: DesktopSelectionIntent {
    static var title: LocalizedStringResource = "Interval Timer"
    static var desktopKind: DesktopWidgetKind { .interval }
    @Parameter(title: "Item") var item: IntervalDesktopEntity?
    var selectedCardID: String? { item?.id }
}

struct IntervalDesktopWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: DesktopWidgetKind.interval.widgetKind,
                               intent: IntervalDesktopIntent.self,
                               provider: DesktopWidgetProvider<IntervalDesktopIntent>()) { entry in
            DesktopWidgetSurface(entry: entry) { IntervalDesktopContent(entry: entry) }
        }
        .configurationDisplayName("Interval Timer")
        .description("A saved interval activity and its current phase.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// Feature ownership: replace this view; retain the shared provider, surface, and route contract.
struct IntervalDesktopContent: View {
    let entry: DesktopWidgetEntry
    var body: some View { DesktopFeaturePlaceholder(entry: entry) }
}

struct IntervalDesktopEntity: AppEntity {
    var id: String
    var title: String
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Interval Timer"
    static var defaultQuery = IntervalDesktopQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

struct IntervalDesktopQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [IntervalDesktopEntity] {
        let all = values()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }
    func suggestedEntities() async throws -> [IntervalDesktopEntity] { values() }
    func defaultResult() async -> IntervalDesktopEntity? { values().first }
    private func values() -> [IntervalDesktopEntity] {
        guard case .ready(let snapshot) = DesktopWidgetStorage.shared.load() else { return [] }
        return snapshot.cards.filter { $0.kind == .interval }.map { IntervalDesktopEntity(id: $0.id, title: $0.title) }
    }
}

