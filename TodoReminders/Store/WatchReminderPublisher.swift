#if os(iOS) && !targetEnvironment(macCatalyst)
import Combine
import Foundation
import UIKit
import WatchConnectivity

@MainActor
final class WatchReminderPublisher: NSObject, WCSessionDelegate {
    /// Old home of the snapshot counter. Only read now: writing UserDefaults on every publish fired
    /// `UserDefaults.didChangeNotification`, which re-ran publish 250 ms later, forever.
    private static let legacyVersionKey = "chrono.watch.lists.version"
    private static let versionURL = URL.cachesDirectory.appendingPathComponent("chrono-watch-lists-version")
    private static var lastVersion: Int = {
        (try? String(contentsOf: versionURL, encoding: .utf8)).flatMap { Int($0) }
            ?? UserDefaults.standard.integer(forKey: legacyVersionKey)
    }()
    /// Month the Watch calendar is showing when it is outside the default window; nil = around today.
    private static var requestedCalendarMonth: Date?
    private static let coverJPEGCache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.countLimit = 300
        return cache
    }()
    /// Outcome of the last attempt to hand lists to Watch Connectivity, shown on the Watch sync screen.
    private(set) static var lastPublishStatus = "–"
    private let store: ReminderStore
    private let countdownStore: CountdownStore
    private let calendarStore: CalendarStore
    private let courseStore: CourseStore
    private let timerStore: TimerStore?
    private weak static var sharedTimerStore: TimerStore?
    private let session: WCSession?
    private var changes: AnyCancellable?
    private var foreground: AnyCancellable?
    private var lastLists: [WatchReminderList]?
    private var lastCountdowns: [WatchCountdown]?
    private var lastCalendarEntries: [WatchCalendarEntry]?
    private var lastCourses: [WatchCourseOccurrence]?
    private var lastTimerState: WatchTimerSyncState?
    private var lastTabOrder: [String]?
    private var inlineSnapshot: Data?
    /// Version of the last snapshot handed to Watch Connectivity (inline or as a file).
    private var lastPublishedVersion: UInt64 = 0
    private var deferredFile: Data?
    private var lastWindow: WatchCalendarWindow?
    private var retryTask: Task<Void, Never>?
    private var retrySeconds = 2

    init(store: ReminderStore, countdowns: CountdownStore, calendar: CalendarStore, courses: CourseStore, timer: TimerStore? = nil) {
        self.store = store
        self.countdownStore = countdowns
        calendarStore = calendar
        courseStore = courses
        timerStore = timer
        Self.sharedTimerStore = timer
        session = WCSession.isSupported() ? .default : nil
        super.init()
        timer?.onWatchSyncNeeded = { [weak self] in
            self?.publish(force: true)
        }
        guard let session else { return }
        session.delegate = self
        session.activate()
        let publishers: [AnyPublisher<Void, Never>] = [
            store.$revision.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            countdowns.$items.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            countdowns.$hiddenIds.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            countdowns.$showHidden.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            calendar.$events.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            calendar.$calendars.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            courses.$book.dropFirst().map { _ in () }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
                .map { _ in () }
                .eraseToAnyPublisher(),
        ]
        changes = Publishers.MergeMany(publishers)
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.publish() }
        // isWatchAppInstalled can flip without a sessionWatchStateDidChange (e.g. the Watch app installed while
        // Chrono was suspended), so hand over the current lists again whenever the app comes forward.
        foreground = NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.publish(force: true) }
    }

    /// One-line Watch Connectivity state for diagnosing sync on the Watch sync screen.
    static func diagnostics() -> String {
        guard WCSession.isSupported() else { return "WatchConnectivity unsupported" }
        let session = WCSession.default
        let state = switch session.activationState {
        case .activated: "activated"
        case .inactive: "inactive"
        case .notActivated: "notActivated"
        @unknown default: "unknown"
        }
        func mark(_ value: Bool) -> String { value ? "✓" : "✗" }
        return "\(state) · paired \(mark(session.isPaired)) · watchApp \(mark(session.isWatchAppInstalled))"
            + " · reachable \(mark(session.isReachable)) · last \(lastPublishStatus)"
    }

    private static func watchRow(from reminder: Reminder, listID: String) -> WatchReminderRow {
        WatchReminderRow(
            id: reminder.id,
            sourceListID: listID,
            title: reminder.title,
            completed: reminder.completed,
            dueAt: reminder.effectiveDueAt ?? reminder.dueAt,
            quadrant: Quadrant.of(reminder).rawValue,
            notes: reminder.notes.isEmpty ? nil : reminder.notes,
            url: reminder.url.isEmpty ? nil : reminder.url,
            dateEnabled: reminder.dateEnabled,
            timeEnabled: reminder.timeEnabled,
            flagged: reminder.flagged,
            urgent: reminder.urgent,
            priority: reminder.priority,
            sectionID: reminder.sectionId,
            tags: reminder.tags.isEmpty ? nil : reminder.tags
        )
    }

    private static func watchList(from list: ReminderList) -> WatchReminderList {
        let rows = list.sortedReminders.flatMap { reminder in
            [watchRow(from: reminder, listID: list.id)]
            + reminder.subtasks.map { subtask in
                WatchReminderRow(id: subtask.id, parentID: reminder.id, sourceListID: list.id,
                                 title: subtask.title, completed: subtask.completed)
            }
        }
        let sections = list.sections.isEmpty ? nil : list.sections.map { WatchListSection(id: $0.id, title: $0.title) }
        return WatchReminderList(id: list.id, name: list.name, colorArgb: list.colorArgb, icon: list.icon,
                                 showCompleted: list.showCompleted, rows: rows,
                                 externalAccountID: list.externalSource?.accountId,
                                 externalAccountTitle: list.externalSource?.accountTitle,
                                 isAppleReadOnly: list.isAppleReadOnly ? true : nil,
                                 sections: sections)
    }

    private static func watchSmartList(for kind: SmartListKind, in store: ReminderStore) -> WatchReminderList {
        let rows = store.reminders(for: kind).map { ref in
            watchRow(from: ref.reminder, listID: ref.listId)
        }
        return WatchReminderList(id: "smart:\(kind.rawValue)", name: kind.title,
                                 colorArgb: kind.cardArgb, icon: kind.systemImage,
                                 showCompleted: kind == .completed, rows: rows,
                                 smartListKind: kind.rawValue)
    }

    private static func watchLists(in store: ReminderStore) -> [WatchReminderList] {
        let hidden = Set(HomeCardAnchorStore.decodeHidden(
            UserDefaults.standard.string(forKey: HomeCardAnchorStore.hiddenKey) ?? ""
        ))
        var result: [WatchReminderList] = []
        var includedListIDs = Set<String>()

        // 1. Top card grid (left-to-right, top-to-bottom): visible non-hidden smart lists + pinned lists.
        for cardID in store.orderedHomeCardIds {
            if let kind = SmartListKind(rawValue: cardID) {
                if store.isSmartListVisible(kind) && !hidden.contains(cardID) {
                    result.append(watchSmartList(for: kind, in: store))
                }
            } else if cardID.hasPrefix("pinned:") {
                let listID = String(cardID.dropFirst(7))
                if let list = store.list(id: listID), !list.isGroup, !list.isSmartList,
                   includedListIDs.insert(list.id).inserted {
                    result.append(watchList(from: list))
                }
            }
        }

        // 2. Smart lists moved into My Lists (not hidden).
        for kind in store.orderedSmartLists where !store.isSmartListVisible(kind) && !hidden.contains(kind.rawValue) {
            result.append(watchSmartList(for: kind, in: store))
        }

        // 3. Remaining My Lists, then external lists ("List From xxx"), in iPhone order.
        let localLists = store.reminderLists.filter { !$0.isExternal && !includedListIDs.contains($0.id) }
        let externalLists = store.reminderLists.filter { $0.isExternal && !includedListIDs.contains($0.id) }
        result.append(contentsOf: localLists.map(watchList(from:)))
        result.append(contentsOf: externalLists.map(watchList(from:)))
        return result
    }

    private static func watchCountdowns(in store: CountdownStore, now: Date = Date()) -> [WatchCountdown] {
        let visible = store.pinnedItems() + store.upcomingItems(now: now) + store.endedItems(now: now)
        return visible.map { item in
            let target = item.targetDate(now: now) ?? item.displayDate(now: now)
            let lines = CountdownFormat.dateLines(for: item, now: now)
            let image = watchCoverData(item.imagePath)
            return WatchCountdown(
                id: item.id,
                title: item.title,
                targetDate: target,
                ended: item.isEnded(now: now),
                timeEnabled: item.reminder.timeEnabled,
                timeZoneIdentifier: item.reminder.timeZone.identifier,
                colorArgb: item.resolvedArgb,
                icon: item.icon,
                dateLabel: lines.0,
                yearWeekdayLabel: lines.1,
                coverData: image,
                pinned: item.pinned ? true : nil
            )
        }
    }

    /// Covers are re-encoded only when the file changes; publish runs on every relevant store change.
    private static func watchCoverData(_ path: String?) -> Data? {
        guard let url = CountdownCoverStore.url(for: path) else { return nil }
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)@\(modified)" as NSString
        if let hit = coverJPEGCache.object(forKey: key) { return hit as Data }
        guard let data = CountdownCoverStore.image(for: path, maxPixel: 360)?.jpegData(compressionQuality: 0.72) else {
            return nil
        }
        coverJPEGCache.setObject(data as NSData, forKey: key)
        return data
    }

    /// Remembers the month the Watch asked for, so later pushes keep serving it instead of snapping back to
    /// the window around today (which left the Watch calendar empty after any iPhone change).
    private static func rememberCalendarMonth(_ month: Date, now: Date = Date()) {
        requestedCalendarMonth = windowContains(calendarWindow(around: now), month: month) ? nil : month
    }

    private static func windowContains(_ window: WatchCalendarWindow, month date: Date) -> Bool {
        let cal = Calendar.current
        let month = cal.date(from: cal.dateComponents([.year, .month], from: date)) ?? date
        let next = cal.date(byAdding: .month, value: 1, to: month) ?? month
        return window.start <= month && window.end >= next
    }

    /// The calendar window for the Watch, plus today's month when that lies outside it (the Watch home card
    /// counts today's entries whatever month the calendar page is on).
    private static func calendarPayload(calendar: CalendarStore, reminders: ReminderStore,
                                        countdowns: CountdownStore,
                                        now: Date = Date()) -> (WatchCalendarWindow, [WatchCalendarEntry]) {
        let window = calendarWindow(around: requestedCalendarMonth ?? now)
        var entries = watchCalendarEntries(calendar: calendar, reminders: reminders,
                                           countdowns: countdowns, window: window)
        if !windowContains(window, month: now) {
            var cal = Calendar.current
            cal.firstWeekday = 1
            let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? cal.startOfDay(for: now)
            let monthEnd = cal.date(byAdding: .month, value: 1, to: monthStart) ?? monthStart
            let today = watchCalendarEntries(calendar: calendar, reminders: reminders, countdowns: countdowns,
                                             window: WatchCalendarWindow(start: monthStart, end: monthEnd))
            entries = monthStart < window.start ? today + entries : entries + today
        }
        return (window, entries)
    }

    private static func calendarWindow(around date: Date) -> WatchCalendarWindow {
        var cal = Calendar.current
        cal.firstWeekday = 1
        let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: date))
            ?? cal.startOfDay(for: date)
        return WatchCalendarWindow(
            start: cal.date(byAdding: .month, value: -6, to: monthStart) ?? monthStart,
            end: cal.date(byAdding: .month, value: 7, to: monthStart) ?? monthStart
        )
    }

    private static func watchCalendarEntries(calendar: CalendarStore, reminders: ReminderStore,
                                             countdowns: CountdownStore,
                                             window: WatchCalendarWindow) -> [WatchCalendarEntry] {
        var cal = Calendar.current
        cal.firstWeekday = 1
        let start = window.start
        let end = window.end
        var entries: [WatchCalendarEntry] = []

        for occurrence in calendar.occurrences(from: start, to: end) {
            let event = occurrence.event
            let color = calendar.calendar(id: event.calendarId)?.colorArgb ?? 0xFF65B6F2
            var day = cal.startOfDay(for: occurrence.start)
            let fallbackEnd = cal.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            let endExclusive = occurrence.end > occurrence.start ? occurrence.end : fallbackEnd
            while day < endExclusive {
                entries.append(WatchCalendarEntry(
                    id: "event:\(occurrence.id):\(Int64(day.timeIntervalSince1970))",
                    day: day,
                    kind: .event,
                    title: event.title,
                    meta: EventLabels.timeRange(occurrence, on: day, cal: cal),
                    isCompleted: event.external?.isCanceled == true || event.external?.removed == true,
                    calendarColorArgb: color
                ))
                day = cal.date(byAdding: .day, value: 1, to: day) ?? endExclusive
            }
        }

        for ref in reminders.calendarReminders(from: start, to: end) {
            guard let due = ref.reminder.effectiveDueAt else { continue }
            let timeZone = ref.reminder.timeZone
            let meta = ref.reminder.timeEnabled
                ? due.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone))
                : ""
            entries.append(WatchCalendarEntry(
                id: "reminder:\(ref.reminder.id)",
                day: cal.startOfDay(for: due),
                kind: .reminder,
                title: ref.reminder.title,
                meta: meta,
                isCompleted: ref.reminder.completed,
                calendarColorArgb: reminders.list(id: ref.listId)?.colorArgb ?? 0xFF65B6F2
            ))
        }

        for (day, items) in countdowns.countdownsByDay(from: start, to: end, calendar: cal) {
            for item in items {
                entries.append(WatchCalendarEntry(
                    id: "countdown:\(item.id):\(Int64(day.timeIntervalSince1970))",
                    day: day,
                    kind: .countdown,
                    title: item.title,
                    meta: "",
                    isCompleted: false,
                    calendarColorArgb: item.resolvedArgb,
                    countdownID: item.id
                ))
            }
        }

        func priority(_ kind: WatchCalendarEntryKind) -> Int {
            switch kind {
            case .countdown: return 0
            case .event: return 1
            case .reminder: return 2
            }
        }
        return entries.sorted { lhs, rhs in
            if lhs.day != rhs.day { return lhs.day < rhs.day }
            if priority(lhs.kind) != priority(rhs.kind) { return priority(lhs.kind) < priority(rhs.kind) }
            return lhs.meta.localizedStandardCompare(rhs.meta) == .orderedAscending
        }
    }

    private static func watchCourses(courses: CourseStore, calendar: CalendarStore,
                                     now: Date = Date()) -> [WatchCourseOccurrence] {
        let today = CourseDay.epochDay(now)
        let book = courses.book
        let events = calendar.events
        var out: [WatchCourseOccurrence] = []
        for offset in Int64(-14)...Int64(30) {
            let epochDay = today + offset
            let dayDate = CourseDay.date(epochDay)
            for occ in courseOccurrences(on: epochDay, events: events, book: book) {
                let course = book.course(occ.slot.courseId)
                let rawName = course?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let name = rawName.isEmpty ? occ.event.title : rawName
                let teacher = course?.teacher.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let room = occ.room.trimmingCharacters(in: .whitespacesAndNewlines)
                out.append(WatchCourseOccurrence(
                    id: occ.id,
                    courseId: occ.slot.courseId,
                    name: name,
                    teacher: teacher,
                    room: room,
                    colorArgb: course?.colorArgb ?? 0xFF34C759,
                    startAt: occ.start,
                    endAt: occ.end,
                    day: dayDate
                ))
            }
        }
        return out
    }

    private func publish(force: Bool = false) {
        // No isPaired / isWatchAppInstalled gate: those flags can lag behind the real state (notably in the
        // simulator), and a stale `false` used to drop every snapshot. updateApplicationContext reports a real
        // "not paired / not installed" as an error instead.
        guard let session, session.activationState == .activated else {
            Self.lastPublishStatus = "session not activated"
            return
        }
        let lists = Self.watchLists(in: store)
        let countdowns = Self.watchCountdowns(in: countdownStore)
        let (window, calendarEntries) = Self.calendarPayload(calendar: calendarStore, reminders: store,
                                                              countdowns: countdownStore)
        let courses = Self.watchCourses(courses: courseStore, calendar: calendarStore)
        let timerState = timerStore?.exportWatchTimerState()
        let tabOrder = Self.watchTabOrder()
        let fileOutstanding = session.outstandingFileTransfers.contains {
            $0.file.metadata?[WatchListsMessage.snapshot] as? Bool == true
        }
        guard (force && !fileOutstanding) || lists != lastLists || countdowns != lastCountdowns
                || window != lastWindow
                || calendarEntries != lastCalendarEntries || courses != lastCourses
                || timerState != lastTimerState || tabOrder != lastTabOrder else { return }
        let snapshot = Self.snapshot(lists, countdowns: countdowns, calendarEntries: calendarEntries,
                                     calendarWindow: window, courses: courses,
                                     timerState: timerState, tabOrder: tabOrder)

        do {
            let data = try JSONEncoder().encode(snapshot)
            inlineSnapshot = data.count > 45_000 ? nil : data
            if data.count > 45_000 {
                try queueFile(data, using: session, outstanding: fileOutstanding)
            } else {
                do {
                    try session.updateApplicationContext([WatchListsMessage.snapshot: data])
                    deferredFile = nil
                    retrySeconds = 2
                    Self.lastPublishStatus = "context \(data.count)B"
                } catch {
                    try queueFile(data, using: session, outstanding: fileOutstanding)
                }
            }
            lastLists = lists
            lastWindow = window
            lastCountdowns = countdowns
            lastCalendarEntries = calendarEntries
            lastCourses = courses
            lastTimerState = timerState
            lastTabOrder = tabOrder
            lastPublishedVersion = snapshot.version
            retryTask?.cancel()
            retryTask = nil
        } catch {
            Self.lastPublishStatus = "failed: \(error.localizedDescription)"
            scheduleRetry()
            NSLog("Could not transfer Chrono lists to Apple Watch: %@", error.localizedDescription)
        }
    }

    private func queueFile(_ data: Data, using session: WCSession, outstanding: Bool) throws {
        if outstanding {
            deferredFile = data
            Self.lastPublishStatus = "newer snapshot waiting"
            return
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("chrono-watch-lists-\(UUID().uuidString).json")
        try data.write(to: url, options: .atomic)
        session.transferFile(url, metadata: [WatchListsMessage.snapshot: true])
        deferredFile = nil
        Self.lastPublishStatus = "file queued \(data.count)B"
    }

    private func scheduleRetry() {
        guard retryTask == nil else { return }
        let delay = retrySeconds
        retrySeconds = min(delay * 2, 60)
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.retryTask = nil
            self.publish(force: true)
        }
    }

    private static func watchTabOrder() -> [String] {
        let raw = UserDefaults.standard.string(forKey: "navigation.order") ?? ""
        return AppTab.ordered(from: raw).map(\.rawValue)
    }

    private static func snapshot(_ lists: [WatchReminderList], countdowns: [WatchCountdown],
                                 calendarEntries: [WatchCalendarEntry],
                                 calendarWindow: WatchCalendarWindow? = nil,
                                 courses: [WatchCourseOccurrence]? = nil,
                                 timerState: WatchTimerSyncState? = nil,
                                 tabOrder: [String]? = nil) -> WatchListsSnapshot {
        let timestamp = Int(Date().timeIntervalSince1970 * 1_000)
        let version = max(timestamp, lastVersion + 1)
        lastVersion = version
        try? String(version).write(to: versionURL, atomically: true, encoding: .utf8)
        return WatchListsSnapshot(version: UInt64(version), lists: lists, countdowns: countdowns,
                                  calendarEntries: calendarEntries, calendarWindow: calendarWindow,
                                  courses: courses,
                                  timerState: timerState ?? sharedTimerStore?.exportWatchTimerState(),
                                  tabOrder: tabOrder ?? watchTabOrder())
    }

    static func respondToLAN(_ request: WatchLANWire.Request, store: ReminderStore,
                             countdowns: CountdownStore, calendar: CalendarStore,
                             courses: CourseStore? = nil) -> WatchLANWire.Reply {
        if let month = request.action.calendarMonth { rememberCalendarMonth(month) }
        let accepted = apply(request.action, to: store)
        let (window, entries) = calendarPayload(calendar: calendar, reminders: store, countdowns: countdowns)
        return WatchLANWire.Reply(
            id: request.id,
            accepted: accepted,
            snapshot: snapshot(watchLists(in: store), countdowns: watchCountdowns(in: countdowns),
                              calendarEntries: entries,
                              calendarWindow: window,
                              courses: courses.map { watchCourses(courses: $0, calendar: calendar) })
        )
    }

    private static func apply(_ request: WatchListRequest, to store: ReminderStore) -> Bool {
        if request.action == .refresh { return true }
        if request.action == .timerSync {
            guard let timerState = request.timerState, let timerStore = sharedTimerStore else { return false }
            timerStore.applyWatchTimerState(timerState)
            return true
        }
        guard let listID = request.listID, let row = request.row else { return false }

        if listID.hasPrefix("smart:") {
            guard let kind = SmartListKind(rawValue: String(listID.dropFirst("smart:".count))) else { return false }
            switch request.action {
            case .refresh:
                return true
            case .add:
                guard kind != .completed else { return false }
                let title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return false }
                if store.reminder(id: row.id) != nil { return true }
                var reminder = Reminder(title: title)
                reminder.id = row.id
                switch kind {
                case .today:
                    reminder.dateEnabled = true
                    reminder.dueAt = Date()
                case .scheduled:
                    reminder.dateEnabled = true
                    reminder.dueAt = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
                case .flagged:
                    reminder.flagged = true
                case .urgent:
                    reminder.urgent = true
                case .all, .completed:
                    break
                }
                store.addReminder(reminder, to: store.fallbackLocalListId())
                return true
            case .toggle:
                guard row.parentID == nil, let ref = store.reminder(id: row.id),
                      row.sourceListID == nil || row.sourceListID == ref.listId,
                      store.list(id: ref.listId)?.isAppleReadOnly != true else { return false }
                guard ref.reminder.completed == row.completed, ref.reminder.dueAt == row.dueAt else { return true }
                store.toggleCompleted(row.id)
                return true
            case .update:
                return applyUpdate(row, targetListID: request.targetListID, to: store)
            case .addSubtask:
                return applyAddSubtask(row, to: store)
            case .delete:
                return applyDelete(row, to: store)
            case .indent:
                return applyIndent(row, targetParentID: request.targetParentID, to: store)
            case .outdent:
                return applyOutdent(row, to: store)
            case .timerSync:
                return false
            }
        }

        guard let list = store.list(id: listID), !list.isAppleReadOnly, !list.isGroup, !list.isSmartList else {
            return false
        }

        switch request.action {
        case .refresh:
            return true
        case .add:
            let title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return false }
            if let existing = store.reminder(id: row.id) { return existing.listId == listID }
            var reminder = Reminder(title: title)
            reminder.id = row.id
            store.addReminder(reminder, to: listID)
        case .toggle:
            if let parentID = row.parentID {
                guard let parent = list.reminders.first(where: { $0.id == parentID }),
                      row.sourceListID == nil || row.sourceListID == listID,
                      let subtask = parent.subtasks.first(where: { $0.id == row.id }) else { return false }
                if subtask.completed == row.completed { store.toggleCompleted(row.id) }
            } else {
                guard row.sourceListID == nil || row.sourceListID == listID,
                      let current = list.reminders.first(where: { $0.id == row.id }) else { return false }
                if current.completed == row.completed && current.dueAt == row.dueAt { store.toggleCompleted(row.id) }
            }
        case .update:
            return applyUpdate(row, targetListID: request.targetListID, to: store)
        case .addSubtask:
            return applyAddSubtask(row, to: store)
        case .delete:
            return applyDelete(row, to: store)
        case .indent:
            return applyIndent(row, targetParentID: request.targetParentID, to: store)
        case .outdent:
            return applyOutdent(row, to: store)
        case .timerSync:
            return false
        }
        return true
    }

    private static func applyDelete(_ row: WatchReminderRow, to store: ReminderStore) -> Bool {
        if let parentID = row.parentID {
            guard let ref = store.reminder(id: parentID),
                  store.list(id: ref.listId)?.isAppleReadOnly != true else { return false }
            store.deleteSubtask(row.id, from: parentID)
            return true
        }
        guard let ref = store.reminder(id: row.id),
              store.list(id: ref.listId)?.isAppleReadOnly != true else { return false }
        store.deleteReminder(row.id)
        return true
    }

    private static func applyIndent(_ row: WatchReminderRow, targetParentID: String?, to store: ReminderStore) -> Bool {
        guard row.parentID == nil, let targetParentID,
              let ref = store.reminder(id: row.id),
              store.list(id: ref.listId)?.isAppleReadOnly != true else { return false }
        store.indentReminder(row.id, into: targetParentID)
        return true
    }

    private static func applyOutdent(_ row: WatchReminderRow, to store: ReminderStore) -> Bool {
        guard let parentID = row.parentID,
              let ref = store.reminder(id: parentID),
              store.list(id: ref.listId)?.isAppleReadOnly != true else { return false }
        store.outdentSubtask(row.id, from: parentID)
        return true
    }

    private static func applyUpdate(_ row: WatchReminderRow, targetListID: String?, to store: ReminderStore) -> Bool {
        guard row.parentID == nil, let ref = store.reminder(id: row.id),
              store.list(id: ref.listId)?.isAppleReadOnly != true else { return false }
        let title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        var updated = ref.reminder
        updated.title = title
        updated.notes = row.notes ?? ""
        updated.url = row.url ?? ""
        if let dateEnabled = row.dateEnabled {
            updated.dateEnabled = dateEnabled
            updated.dueAt = dateEnabled ? row.dueAt : nil
        }
        if let timeEnabled = row.timeEnabled {
            updated.timeEnabled = updated.dateEnabled ? timeEnabled : false
        }
        if let flagged = row.flagged { updated.flagged = flagged }
        if let urgent = row.urgent { updated.urgent = urgent }
        if let priority = row.priority { updated.priority = priority }
        updated.sectionId = row.sectionID
        updated.tags = row.tags ?? []

        let destinationID: String
        if let targetListID,
           let target = store.list(id: targetListID),
           !target.isAppleReadOnly, !target.isGroup, !target.isSmartList {
            destinationID = targetListID
        } else {
            destinationID = ref.listId
        }
        store.updateReminder(updated, in: destinationID)
        return true
    }

    private static func applyAddSubtask(_ row: WatchReminderRow, to store: ReminderStore) -> Bool {
        guard let parentID = row.parentID, let ref = store.reminder(id: parentID),
              store.list(id: ref.listId)?.isAppleReadOnly != true else { return false }
        let title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        var updated = ref.reminder
        if !updated.subtasks.contains(where: { $0.id == row.id }) {
            updated.subtasks.append(ReminderSubtask(id: row.id, title: title, completed: false))
            store.updateReminder(updated, in: ref.listId)
        }
        return true
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.publish(force: true) }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.publish(force: true) }
    }

    private func applyMessage(_ request: WatchListRequest) -> Bool {
        guard let id = request.operationID?.uuidString else { return Self.apply(request, to: store) }
        let key = "chrono.watch.appliedReminderEdits"
        let recent = UserDefaults.standard.stringArray(forKey: key) ?? []
        if recent.contains(id) { return true }
        guard Self.apply(request, to: store) else { return false }
        UserDefaults.standard.set(Array(recent.suffix(255)) + [id], forKey: key)
        return true
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        guard let data = message[WatchListsMessage.request] as? Data,
              let request = try? JSONDecoder().decode(WatchListRequest.self, from: data) else {
            replyHandler([WatchListsMessage.accepted: false])
            return
        }
        Task { @MainActor in
            if let month = request.calendarMonth { Self.rememberCalendarMonth(month) }
            let accepted = self.applyMessage(request)
            self.publish(force: request.action == .refresh || request.calendarMonth != nil || !accepted)
            var reply: [String: Any] = [WatchListsMessage.accepted: accepted]
            if let snapshot = self.inlineSnapshot {
                reply[WatchListsMessage.snapshot] = snapshot
            } else if self.lastPublishedVersion > 0 {
                // Too big to reply with: it went as a file. Tell the Watch which version carries this change so
                // it keeps showing its optimistic edit until that file lands.
                reply[WatchListsMessage.version] = NSNumber(value: self.lastPublishedVersion)
            }
            replyHandler(reply)
        }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        guard fileTransfer.file.metadata?[WatchListsMessage.snapshot] as? Bool == true else { return }
        let url = fileTransfer.file.fileURL
        try? FileManager.default.removeItem(at: url)
        let failure = error?.localizedDescription
        Task { @MainActor in
            if let failure {
                Self.lastPublishStatus = "file failed: \(failure)"
                self.lastLists = nil
                self.scheduleRetry()
            } else if let next = self.deferredFile, session.activationState == .activated {
                do {
                    let outstanding = session.outstandingFileTransfers.contains {
                        $0.file.metadata?[WatchListsMessage.snapshot] as? Bool == true
                    }
                    try self.queueFile(next, using: session, outstanding: outstanding)
                } catch {
                    Self.lastPublishStatus = "file failed: \(error.localizedDescription)"
                    self.scheduleRetry()
                }
            } else {
                Self.lastPublishStatus = "file delivered"
                self.retrySeconds = 2
            }
        }
    }
}
#endif
