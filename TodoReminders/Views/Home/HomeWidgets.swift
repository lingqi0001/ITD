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

/// The detail page a widget zooms into, pushed from HomeView or presented over the tablet sidebar.
enum HomeWidgetRoute: Hashable, Identifiable {
    case countdown(CountdownRoute)
    case interval(String)

    var id: String { widgetId }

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

/// Results computed from one data revision (today's agenda, class blocks, next class day…), shared by every
/// widget and redraw that reads the same revision, so scrolling the gallery or dragging a card never recomputes
/// event repeats. A new revision gets a new, empty memo. Only used on the main thread.
final class HomeWidgetMemo: @unchecked Sendable {
    private var values: [String: Any] = [:]

    func value<T>(_ key: String, _ make: () -> T) -> T {
        // Presence first: a stored nil (e.g. "no next class day") is a hit too.
        if let stored = values[key], let hit = stored as? T { return hit }
        let kind = String(key.prefix { $0 != "." })
        let v = DiagLog.shared.measure("memo.\(kind)") { make() }
        values[key] = v
        return v
    }
}

/// What every widget reads, gathered once from the stores. Widgets get it from the environment, so a widget view
/// is a pure function of (id, size, data, now).
///
/// Equality is the revision (plus addedIds), not the contents: the provider bumps the revision only when a store
/// actually changed or a minute passed. Comparing the contents (every reminder of every list, every event) on
/// each home redraw — every frame of a card drag — was itself what made dragging and the gallery stutter.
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
    var revision = 0
    var memo = HomeWidgetMemo()
    /// The provider's clock (its single minute TimelineView) when this data was built; widgets draw for it.
    var now = Date()

    /// Own countdown or imported one by id.
    func countdown(_ id: String?) -> CountdownItem? {
        guard let id else { return nil }
        return countdowns.first { $0.id == id } ?? imported.first { $0.id == id }?.item
    }

    static func == (a: HomeWidgetData, b: HomeWidgetData) -> Bool {
        a.revision == b.revision && a.memo === b.memo && a.addedIds == b.addedIds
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

/// Holds the current HomeWidgetData and rebuilds it only when an input store changed (`dirty`, set from the
/// stores' objectWillChange), the minute changed, or the timer lists changed. Every other provider redraw
/// (each frame of a card drag, gallery scrolling) reuses it as is.
@MainActor
final class HomeWidgetDataBuilder {
    var dirty = true
    private var minute = -1
    private var current = HomeWidgetData()
    private var revision = 0

    func data(
        reminders: ReminderStore, countdowns: CountdownStore, calendar: CalendarStore, courses: CourseStore,
        presets: [TimerPreset], sequences: [IntervalSequence], addedIds: Set<String>, now: Date
    ) -> HomeWidgetData {
        let m = Int(now.timeIntervalSince1970 / 60)
        if dirty || m != minute || presets != current.presets || sequences != current.sequences {
            let reason = dirty ? "store changed" : (m != minute ? "minute" : "timer lists")
            DiagLog.shared.mark("HomeWidgetData rebuild (\(reason))")
            let started = CFAbsoluteTimeGetCurrent()
            defer {
                DiagLog.shared.log(String(format: "HomeWidgetData rebuilt #%d (%@) in %.1f ms · %d countdowns, %d imported, %d events, %d lists",
                                          revision, reason, (CFAbsoluteTimeGetCurrent() - started) * 1000,
                                          current.countdowns.count, current.imported.count, current.events.count, current.lists.count))
            }
            let imported = DiagLog.shared.measure("HomeWidgetDataBuilder.importedItems", "lists=\(reminders.lists.count), events=\(calendar.events.count)", alwaysLog: true) {
                countdowns.importedItems(
                    from: reminders.lists, events: calendar.events, calendars: calendar.calendars, now: now
                )
            }
            revision += 1
            current = HomeWidgetData(
                countdowns: countdowns.items,
                imported: imported,
                events: calendar.events,
                calendars: calendar.calendars,
                lists: reminders.lists,
                courseBook: courses.book,
                presets: presets,
                sequences: sequences,
                addedIds: addedIds,
                revision: revision,
                memo: HomeWidgetMemo(),
                now: now
            )
            minute = m
            dirty = false
        }
        current.addedIds = addedIds
        return current
    }
}

/// Builds HomeWidgetData from the app stores (used by HomeView around the grid and by the gallery sheet).
struct HomeWidgetDataProvider<Content: View>: View {
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @EnvironmentObject private var calendarStore: CalendarStore
    // Not observed: TimerStore republishes every frame while a timer runs, which redrew the whole home grid (and
    // the gallery) 60 times a second. Only the shortcut / interval lists matter here.
    @Environment(\.timerStoreRef) private var timerStore
    @EnvironmentObject private var courseStore: CourseStore
    var addedIds: Set<String> = []
    /// Shared with the home grid's provider, so opening the add-widget sheet reuses the data already built
    /// instead of rebuilding it (every calendar event's next occurrence) on the main thread.
    var shared: HomeWidgetDataBuilder? = nil
    /// false (the add-widget sheet): no minute clock at all, the data is drawn for the time the view appeared.
    /// Both add-widget freezes (watchdog kills) had the main thread looping in the sheet's layout while it was
    /// presented, and one ended exactly at the next whole minute; a static preview needs no clock.
    var ticks = true
    @ViewBuilder let content: () -> Content
    @State private var own = HomeWidgetDataBuilder()
    private var builder: HomeWidgetDataBuilder { shared ?? own }
    @State private var presets: [TimerPreset]?
    @State private var sequences: [IntervalSequence]?
    @State private var openedAt = Date()

    var body: some View {
        let _ = DiagLog.shared.count("DataProvider.body")
        Group {
            if ticks {
                // Imported rows depend on "now" only for the 180-day horizon; a minute tick is plenty.
                TimelineView(.everyMinute) { timeline in
                    let _ = DiagLog.shared.count("DataProvider.minuteTick")
                    provided(now: timeline.date)
                }
            } else {
                provided(now: openedAt)
            }
        }
        // objectWillChange publishers are stable per store, so these subscribe once.
        .onReceive(reminderStore.objectWillChange) { _ in builder.dirty = true; DiagLog.shared.count("store.reminders changed") }
        .onReceive(countdownStore.objectWillChange) { _ in builder.dirty = true; DiagLog.shared.count("store.countdowns changed") }
        .onReceive(calendarStore.objectWillChange) { _ in builder.dirty = true; DiagLog.shared.count("store.calendar changed") }
        .onReceive(courseStore.objectWillChange) { _ in builder.dirty = true; DiagLog.shared.count("store.courses changed") }
        // One subscription for the provider's lifetime (onReceive with a fresh publisher per redraw would
        // resubscribe, re-emit and redraw again); equal values are not written back.
        .task(id: timerStore.map(ObjectIdentifier.init)) {
            guard let store = timerStore else { return }
            DiagLog.shared.log("DataProvider.timerTask started")
            for await (p, s) in Publishers.CombineLatest(store.$presets, store.$sequences).values {
                if presets != p {
                    DiagLog.shared.log("DataProvider.presets changed count=\(p.count)")
                    presets = p
                }
                if sequences != s {
                    DiagLog.shared.log("DataProvider.sequences changed count=\(s.count)")
                    sequences = s
                }
            }
        }
    }

    private func provided(now: Date) -> some View {
        let built = DiagLog.shared.measure("HomeWidgetDataProvider.provided", "ticks=\(ticks) added=\(addedIds.count)") {
            builder.data(
                reminders: reminderStore,
                countdowns: countdownStore,
                calendar: calendarStore,
                courses: courseStore,
                presets: presets ?? timerStore?.presets ?? [],
                sequences: sequences ?? timerStore?.sequences ?? [],
                addedIds: addedIds,
                now: now
            )
        }
        return content().environment(\.homeWidgetData, built)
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
        let _ = DiagLog.shared.count("widget." + (HomeWidgetKind.of(id).map { String(describing: $0) } ?? "unknown"))
        let _ = DiagLog.shared.mark("HomeWidgetContent.body(\(id), \(size.key))")
        // No TimelineView of its own: the main thread spun until the next whole minute (51 s, memory draining)
        // when the add-widget sheet drew these previews, each with its own minute TimelineView nested inside the
        // data provider's. The provider's single minute clock rebuilds the data every minute and `data.now`
        // carries that time here, so the widgets still update every minute.
        let now = data.now
        Group {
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

struct HomeCardInk {
    let isLight: Bool

    var primary: Color { isLight ? HomeCardPalette.darkInk : .white }
    var unit: Color { primary.opacity(isLight ? 0.88 : 0.90) }
    var sub: Color { primary.opacity(isLight ? 0.74 : 0.82) }
    var dim: Color { primary.opacity(isLight ? 0.60 : 0.66) }
    var track: Color { primary.opacity(isLight ? 0.16 : 0.28) }
    var badgeBg: Color { primary.opacity(isLight ? 0.11 : 0.22) }
    var divider: Color { primary.opacity(isLight ? 0.18 : 0.30) }
}

private struct HomeCardIsLightKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var homeCardIsLight: Bool {
        get { self[HomeCardIsLightKey.self] }
        set { self[HomeCardIsLightKey.self] = newValue }
    }

    var homeCardInk: HomeCardInk {
        HomeCardInk(isLight: homeCardIsLight)
    }
}

/// Widget card background, same scheme as the list cards: pastel radial gradient from the accent
/// (HomeCardPalette.forList), pixel skin surface in the pixel theme, or a cover photo with a bottom scrim.
/// 16 pt continuous corners (0 in pixel); foreground ink flips to dark on light backgrounds without a photo.
struct HomeWidgetSurface<Content: View>: View {
    let argb: UInt32
    var cover: UIImage? = nil
    /// Countdown "Transparent" color: a light neutral glass instead of the colored gradient.
    var transparent: Bool = false
    @ViewBuilder let content: () -> Content
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        let palette = HomeCardPalette.forList(argb)
        let isLight = cover == nil && !transparent && palette.isLight
        let ink = isLight ? HomeCardPalette.darkInk : Color.white
        content()
            // min 0: exactly the grid cell even when the content's natural height is larger (1×1 grew tall).
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(ink)
            .environment(\.homeCardIsLight, isLight)
            .background {
                if let cover {
                    ZStack {
                        Color.clear.overlay { Image(uiImage: cover).resizable().scaledToFill() }.clipped()
                        LinearGradient(
                            stops: [.init(color: .black.opacity(0.24), location: 0), .init(color: .black.opacity(0.52), location: 1)],
                            startPoint: .top, endPoint: .bottom
                        )
                    }
                } else if transparent {
                    ZStack {
                        Rectangle().fill(.ultraThinMaterial)
                        Color.black.opacity(0.18)
                    }
                    .environment(\.colorScheme, .dark)
                } else {
                    HomeCardGradient(colors: palette.colors, centerX: palette.centerX)
                }
            }
            .pixelAwareClip(RoundedRectangle(cornerRadius: isPixel ? 0 : 16, style: .continuous))
    }
}

/// Single-tree host for multi-footprint widget faces: keeps every footprint slot mounted without
/// `_ConditionalContent` branch teardown/insertion so resizing never triggers SwiftUI cross-fades.
struct HomeWidgetSlotLayout: Layout {
    var active: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 160, height: proposal.height ?? 80)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, subview) in subviews.enumerated() {
            if index == active {
                subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
            } else {
                subview.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
            }
        }
    }
}

extension View {
    func homeWidgetSlot(_ active: Bool) -> some View {
        self
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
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
    var cornerRadius: CGFloat = 16

    @ViewBuilder
    func body(content: Content) -> some View {
        if let key {
            content.zoomSource(id: key, in: namespace, cornerRadius: cornerRadius)
        } else {
            content
        }
    }
}

/// The page a widget opens, pushed on the Reminders stack (or the sidebar's content column).
struct HomeWidgetDestination: View {
    let route: HomeWidgetRoute
    // Actions only: observing TimerStore re-rendered this page every frame while a timer ran.
    @Environment(\.timerStoreRef) private var timerStore
    @State private var intervalEdit: IntervalEditorRequest?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch route {
        case .countdown(let countdownRoute):
            CountdownItemDetailView(route: countdownRoute)
                .chromeSuppressed(.reminders, "countdown-preview", true)
        case .interval(let id):
            IntervalDetailView(
                sequenceId: id,
                onEdit: { intervalEdit = IntervalEditorRequest(sequence: $0, isNew: false) },
                originTab: .reminders
            )
                .chromeSuppressed(.reminders, "interval-preview", true)
                .sheet(item: $intervalEdit) { req in
                    IntervalEditorView(
                        original: req.sequence, isNew: req.isNew,
                        onSave: { timerStore?.saveSequence($0) },
                        onDelete: {
                            timerStore?.deleteSequence(req.sequence)
                            dismiss()
                        }
                    )
                    .appStores()
                }
        }
    }
}
