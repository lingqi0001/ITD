import SwiftUI
import Combine
import UIKit

// Home widgets: non-list cards (countdown, agenda, course, timer…) on the same 4-column home grid as the
// smart list cards. A widget is just a card id with a `w:` prefix, so sizes, anchors, drag and resize go through
// HomeCardSizeStore / layoutHomeCards / HomeAdjustModel unchanged. Same ids and sizes as Android HomeWidgets.kt.
//
// Which widgets are on the home screen is a per-device layout choice (like card sizes): HomeWidgetStore,
// never synced.

enum HomeWidgetKind: CaseIterable {
    case countdown, countdownList, agenda, course, timerShortcut, interval

    /// Id prefix; kinds that take an argument end with ":" (e.g. `w:countdown:<countdownId>`).
    var prefix: String {
        switch self {
        case .countdown: "w:countdown:"
        case .countdownList: "w:countdowns"
        case .agenda: "w:agenda"
        case .course: "w:course"
        case .timerShortcut: "w:timer:"
        case .interval: "w:interval:"
        }
    }

    var takesArg: Bool { prefix.hasSuffix(":") }

    var sizes: [HomeCardSize] {
        func s(_ w: Int, _ h: Int) -> HomeCardSize { HomeCardSize(w: w, h: h) }
        switch self {
        case .countdown: return HomeCardSize.all
        case .countdownList, .agenda: return [s(1, 1), s(2, 1), s(4, 1), s(2, 2), s(3, 2), s(4, 2)]
        case .course: return [s(1, 1), s(2, 1), s(4, 1), s(2, 2), s(4, 2)]
        case .timerShortcut: return [s(1, 1), s(2, 1), s(2, 2)]
        case .interval: return [s(1, 1), s(2, 1), s(4, 1), s(2, 2)]
        }
    }

    var defaultSize: HomeCardSize {
        switch self {
        case .countdown, .course, .interval: HomeCardSize(w: 2, h: 1)
        case .countdownList, .agenda: HomeCardSize(w: 2, h: 2)
        case .timerShortcut: HomeCardSize(w: 1, h: 1)
        }
    }

    func id(_ arg: String? = nil) -> String { takesArg ? prefix + (arg ?? "") : prefix }

    static func of(_ id: String) -> HomeWidgetKind? {
        allCases.first { k in k.takesArg ? (id.hasPrefix(k.prefix) && id.count > k.prefix.count) : id == k.prefix }
    }
}

func isHomeWidgetId(_ id: String) -> Bool { id.hasPrefix("w:") }

func homeWidgetArg(_ id: String) -> String? {
    guard let kind = HomeWidgetKind.of(id), kind.takesArg else { return nil }
    return String(id.dropFirst(kind.prefix.count))
}

/// Size a card has when none was chosen.
func homeCardDefaultSize(_ id: String) -> HomeCardSize { HomeWidgetKind.of(id)?.defaultSize ?? .default }

/// Footprints a card may be resized to: widgets declare their own, list cards take all eight.
func homeCardSupportedSizes(_ id: String) -> [HomeCardSize] { HomeWidgetKind.of(id)?.sizes ?? HomeCardSize.all }

/// Widget id for a calendar event shown as a countdown (the event is pinned into Countdowns first).
func homeEventCountdownWidgetId(_ eventId: String) -> String {
    HomeWidgetKind.countdown.id("\(CountdownImportedItem.idPrefix)e:\(eventId)")
}

enum HomeWidgetStore {
    static let defaultsKey = "home.widgets"

    static func decode(_ raw: String) -> [String] {
        var seen = Set<String>()
        return raw.split(separator: "\n").map(String.init).filter { HomeWidgetKind.of($0) != nil && seen.insert($0).inserted }
    }

    static func encode(_ ids: [String]) -> String {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }.joined(separator: "\n")
    }
}

extension Notification.Name {
    /// object: widget id (String), posted after it was saved. A home grid that is being adjusted adds it to its draft.
    static let homeWidgetAdd = Notification.Name("app.homeWidgetAdd")
}

/// Adds widgets from anywhere (countdown detail / long-press menu, timer menus…). It writes the per-device widget
/// list itself, so it works even when the Reminders tab was never opened (its HomeView may not exist yet);
/// HomeView's @AppStorage picks the change up.
@MainActor
enum HomeWidgetBridge {
    static func requestAdd(_ id: String) {
        guard HomeWidgetKind.of(id) != nil else { return }
        let defaults = UserDefaults.standard
        let current = HomeWidgetStore.decode(defaults.string(forKey: HomeWidgetStore.defaultsKey) ?? "")
        if !current.contains(id) {
            defaults.set(HomeWidgetStore.encode(current + [id]), forKey: HomeWidgetStore.defaultsKey)
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        NotificationCenter.default.post(name: .homeWidgetAdd, object: id)
    }

    /// A calendar event on the home screen: it is imported into Countdowns first (only on the user's explicit
    /// choice), then added as a countdown widget.
    static func requestAddEvent(_ eventId: String, countdowns: CountdownStore) {
        countdowns.pinEvent(eventId)
        requestAdd(homeEventCountdownWidgetId(eventId))
    }
}

/// The detail page a widget zooms into (HomeView pushes these; zoom source id = the route).
enum HomeWidgetRoute: Hashable {
    case countdown(CountdownRoute)
    case interval(String)

    static func of(_ id: String) -> HomeWidgetRoute? {
        guard let arg = homeWidgetArg(id) else { return nil }
        switch HomeWidgetKind.of(id) {
        case .countdown:
            return .countdown(arg.hasPrefix(CountdownImportedItem.idPrefix) ? .imported(arg) : .own(arg))
        case .interval:
            return .interval(arg)
        default:
            return nil
        }
    }

    /// The widget id this page belongs to; also its zoom source id.
    var widgetId: String {
        switch self {
        case .countdown(.own(let id)), .countdown(.imported(let id)): HomeWidgetKind.countdown.id(id)
        case .interval(let id): HomeWidgetKind.interval.id(id)
        }
    }
}

/// Zoom source id for widgets that open with the zoom (countdown, interval, timer shortcut preview), or nil.
func homeWidgetZoomKey(_ id: String) -> String? {
    switch HomeWidgetKind.of(id) {
    case .countdown, .interval, .timerShortcut: id
    default: nil
    }
}

/// "Add to Reminders Home" label used in every menu and detail page (zh: 添加到 Reminders 主页).
enum HomeWidgetStrings {
    static let addToHome: LocalizedStringKey = "Add to Reminders Home"
    static let addToHomeSymbol = "rectangle.badge.plus"
}

// MARK: - Shared data access

/// What every widget reads, gathered once from the stores. Widgets get it from the environment, so a widget view
/// is a pure function of (id, size, data, now). Equatable, so a home redraw that changes nothing (e.g. every
/// frame of a card drag) does not redraw the widgets.
struct HomeWidgetData: Equatable {
    var countdowns: [CountdownItem] = []
    var imported: [CountdownImportedItem] = []
    var events: [CalendarEvent] = []
    var calendars: [EventCalendar] = []
    var lists: [ReminderList] = []
    var courseBook = CourseBook()
    var presets: [TimerPreset] = []
    var sequences: [IntervalSequence] = []
    /// Ids already on the home grid (the gallery marks these as added).
    var addedIds: Set<String> = []

    /// Own countdown or imported one by id.
    func countdown(_ id: String?) -> CountdownItem? {
        guard let id else { return nil }
        return countdowns.first { $0.id == id } ?? imported.first { $0.id == id }?.item
    }
}

private struct HomeWidgetDataKey: EnvironmentKey {
    static let defaultValue = HomeWidgetData()
}

extension EnvironmentValues {
    var homeWidgetData: HomeWidgetData {
        get { self[HomeWidgetDataKey.self] }
        set { self[HomeWidgetDataKey.self] = newValue }
    }
}

/// Imported countdowns are the expensive part (every list, every event's next occurrence), and the home page
/// redraws on every frame while a card is dragged, so they are cached until an input changes or a minute passes.
@MainActor
private final class HomeWidgetImportedCache {
    private var key: (minute: Int, lists: [ReminderList], events: [CalendarEvent], calendars: [EventCalendar])?
    private var value: [CountdownImportedItem] = []
    /// Set when CountdownStore changes (hidden / pinned / source filters).
    var stale = true

    func items(_ store: CountdownStore, lists: [ReminderList], events: [CalendarEvent], calendars: [EventCalendar], now: Date) -> [CountdownImportedItem] {
        let minute = Int(now.timeIntervalSince1970 / 60)
        if !stale, let key, key.minute == minute, key.lists == lists, key.events == events, key.calendars == calendars {
            return value
        }
        value = store.importedItems(from: lists, events: events, calendars: calendars, now: now)
        key = (minute, lists, events, calendars)
        stale = false
        return value
    }
}

/// Builds HomeWidgetData from the app stores (used by HomeView around the grid and by the gallery sheet).
struct HomeWidgetDataProvider<Content: View>: View {
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @EnvironmentObject private var calendarStore: CalendarStore
    // Not observed: TimerStore republishes every frame while a timer runs, which redrew the whole home grid (and
    // the gallery) 60 times a second. Only the shortcut / interval lists matter here, followed via onReceive.
    @Environment(\.timerStoreRef) private var timerStore
    @EnvironmentObject private var courseStore: CourseStore
    var addedIds: Set<String> = []
    @ViewBuilder let content: () -> Content
    @State private var cache = HomeWidgetImportedCache()
    @State private var presets: [TimerPreset]?
    @State private var sequences: [IntervalSequence]?

    var body: some View {
        // Imported rows depend on "now" only for the 180-day horizon; a minute tick is plenty.
        TimelineView(.everyMinute) { timeline in
            content().environment(\.homeWidgetData, HomeWidgetData(
                countdowns: countdownStore.items,
                imported: cache.items(
                    countdownStore,
                    lists: reminderStore.lists,
                    events: calendarStore.events,
                    calendars: calendarStore.calendars,
                    now: timeline.date
                ),
                events: calendarStore.events,
                calendars: calendarStore.calendars,
                lists: reminderStore.lists,
                courseBook: courseStore.book,
                presets: presets ?? timerStore?.presets ?? [],
                sequences: sequences ?? timerStore?.sequences ?? [],
                addedIds: addedIds
            ))
        }
        .onReceive(countdownStore.objectWillChange) { _ in cache.stale = true }
        .onReceive(timerStore?.$presets.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) { presets = $0 }
        .onReceive(timerStore?.$sequences.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) { sequences = $0 }
    }
}

// MARK: - Dispatch

/// Draws one widget for its footprint. Each kind lives in its own file (HomeWidgetCountdown / Agenda / Course /
/// Timer). Widgets redraw every minute; the course and timer widgets may tick faster themselves.
struct HomeWidgetContent: View {
    let id: String
    let size: HomeCardSize
    @Environment(\.homeWidgetData) private var data

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            let now = timeline.date
            switch HomeWidgetKind.of(id) {
            case .countdown:
                if let item = data.countdown(homeWidgetArg(id)) {
                    CountdownHomeWidget(item: item, size: size, now: now)
                } else {
                    HomeWidgetPlaceholder(symbol: "clock", title: "Countdown Deleted")
                }
            case .countdownList:
                CountdownListHomeWidget(size: size, now: now)
            case .agenda:
                AgendaHomeWidget(size: size, now: now)
            case .course:
                CourseHomeWidget(size: size, now: now)
            case .timerShortcut:
                if let preset = data.presets.first(where: { $0.id == homeWidgetArg(id) }) {
                    TimerShortcutHomeWidget(preset: preset, size: size)
                } else {
                    HomeWidgetPlaceholder(symbol: "timer", title: "Shortcut Deleted")
                }
            case .interval:
                if let seq = data.sequences.first(where: { $0.id == homeWidgetArg(id) }) {
                    IntervalHomeWidget(sequence: seq, size: size)
                } else {
                    HomeWidgetPlaceholder(symbol: "repeat", title: "Activity Deleted")
                }
            case nil:
                HomeWidgetPlaceholder(symbol: "questionmark", title: "Widget")
            }
        }
    }
}

/// Title for menus, the hidden tray and accessibility.
func homeWidgetTitle(_ id: String, data: HomeWidgetData) -> String {
    switch HomeWidgetKind.of(id) {
    case .countdown: return data.countdown(homeWidgetArg(id))?.title ?? String(localized: "Countdown")
    case .countdownList: return String(localized: "Countdown")
    case .agenda: return String(localized: "Today's Agenda")
    case .course: return String(localized: "Course Table")
    case .timerShortcut:
        return data.presets.first { $0.id == homeWidgetArg(id) }?.displayTitle(String(localized: "Timer")) ?? String(localized: "Timer")
    case .interval: return data.sequences.first { $0.id == homeWidgetArg(id) }?.title ?? String(localized: "Interval Timer")
    case nil: return ""
    }
}

// MARK: - Surface

/// Widget card background, same scheme as the list cards: pastel radial gradient from the accent
/// (HomeCardPalette.forList), pixel skin surface in the pixel theme, or a cover photo with a bottom scrim.
/// 16 pt continuous corners (0 in pixel), white content, 12 pt padding is up to the caller.
struct HomeWidgetSurface<Content: View>: View {
    let argb: UInt32
    var cover: UIImage? = nil
    @ViewBuilder let content: () -> Content
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        let palette = HomeCardPalette.forList(argb)
        content()
            // min 0: exactly the grid cell even when the content's natural height is larger (1×1 grew tall).
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(.white)
            .background {
                if let cover {
                    ZStack {
                        Color.clear.overlay { Image(uiImage: cover).resizable().scaledToFill() }.clipped()
                        LinearGradient(
                            stops: [.init(color: .black.opacity(0.05), location: 0), .init(color: .black.opacity(0.5), location: 1)],
                            startPoint: .top, endPoint: .bottom
                        )
                    }
                } else {
                    HomeCardGradient(colors: palette.colors, centerX: palette.centerX)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: isPixel ? 0 : 16, style: .continuous))
    }
}

/// Shown when a widget's target (countdown, shortcut, activity) was deleted.
struct HomeWidgetPlaceholder: View {
    let symbol: String
    let title: LocalizedStringKey

    var body: some View {
        HomeWidgetSurface(argb: 0xFF8E8E93) {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
                Spacer(minLength: 0)
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
            }
            .padding(12)
        }
    }
}

// MARK: - Zoom open / close

/// Registers a widget as the zoom source of its detail page (native iOS 18 zoom; plain push on iOS 17).
/// A nil key (kinds that just switch tabs) leaves the card alone.
struct HomeWidgetZoomSource: ViewModifier {
    let key: String?
    let namespace: Namespace.ID

    @ViewBuilder
    func body(content: Content) -> some View {
        if let key {
            content.zoomSource(id: key, in: namespace)
        } else {
            content
        }
    }
}

/// The page a widget opens, pushed on the Reminders stack (or the sidebar's content column).
struct HomeWidgetDestination: View {
    let route: HomeWidgetRoute
    @EnvironmentObject private var timerStore: TimerStore
    @State private var intervalEdit: IntervalEditorRequest?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch route {
        case .countdown(let countdownRoute):
            CountdownItemDetailView(route: countdownRoute)
        case .interval(let id):
            IntervalDetailView(
                sequenceId: id,
                onEdit: { intervalEdit = IntervalEditorRequest(sequence: $0, isNew: false) },
                originTab: .reminders
            )
                .sheet(item: $intervalEdit) { req in
                    IntervalEditorView(
                        original: req.sequence, isNew: req.isNew,
                        onSave: { timerStore.saveSequence($0) },
                        onDelete: {
                            timerStore.deleteSequence(req.sequence)
                            dismiss()
                        }
                    )
                }
        }
    }
}
