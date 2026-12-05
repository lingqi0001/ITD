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

/// Mirrors the in-app course card (HomeWidgetCourse.swift):
///   small  = the in-app 2×2: focus card (current / next class, or the off-day summary) + remaining rows
///   medium = the in-app 4×2: date header with status, progress, today's rows | current / next class.
///            Off days list the next class day's blocks (the export carries no today list for them).
///   large  = header, a larger focus card with a live countdown, then the rest of the day's rows.
/// Live times use timer texts so they tick without timeline reloads; nothing shows a frozen minute count.
struct CourseDesktopContent: View {
    let entry: DesktopWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.desktopWidgetInk) private var ink
    @ScaledMetric(relativeTo: .subheadline) private var textScale: CGFloat = 1

    private var model: CourseDesktopModel { CourseDesktopModel(state: entry.state, now: entry.date) }

    var body: some View {
        GeometryReader { geometry in
            let scale = min(max(textScale, 1), 1.35)
            let model = self.model
            Group {
                if model.phase == .empty {
                    emptyTimetable(scale: scale)
                } else {
                    switch family {
                    case .systemMedium:
                        medium(model, size: geometry.size, scale: scale)
                    case .systemLarge:
                        large(model, size: geometry.size, scale: scale)
                    default:
                        small(model, scale: scale)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Families

    private func small(_ model: CourseDesktopModel, scale: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            focusCard(model, scale: scale)
            restList(model, rowHeight: 18 * scale, detailed: false, scale: scale)
        }
    }

    private func medium(_ model: CourseDesktopModel, size: CGSize, scale: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(model, scale: scale)
            if model.phase == .inClass, let focus = model.focus {
                CourseDesktopProgress(value: model.progress(focus), height: 3)
                    .padding(.top, 4)
            }
            Spacer().frame(height: 6)
            if model.isLive {
                let total = max(size.width - 21, 0)
                HStack(alignment: .top, spacing: 10) {
                    CourseDesktopRowList(rows: model.rows, now: model.now, rowHeight: 19 * scale,
                                         startIndex: model.firstOpenIndex, detailed: false,
                                         highlightsCurrent: true, dimsPast: true, showsTime: false,
                                         periodWidth: 34 * scale, scale: scale)
                        .frame(width: total * 1.6 / 2.6)
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                    Rectangle().fill(ink.track)
                        .frame(width: 0.5)
                        .frame(maxHeight: .infinity)
                        .accessibilityHidden(true)
                    mediumFocus(model, scale: scale)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                offDayList(model, rowHeight: 18 * scale, detailed: false, scale: scale)
            }
        }
    }

    private func large(_ model: CourseDesktopModel, size: CGSize, scale: CGFloat) -> some View {
        let compact = size.height < 300
        return VStack(alignment: .leading, spacing: compact ? 6 : 9) {
            header(model, scale: scale)
            largeFocusCard(model, compact: compact, scale: scale)
            if model.isLive {
                Text("Later today")
                    .font(.system(size: 12 * scale, weight: .semibold))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                restList(model, rowHeight: (compact ? 30 : 34) * scale, detailed: true, scale: scale)
            } else {
                offDayList(model, rowHeight: (compact ? 30 : 34) * scale, detailed: true, scale: scale)
            }
        }
    }

    // MARK: Shared pieces

    /// "Thu, Dec 4" (or "Winter break · Thu") with the in-app status on the trailing side.
    private func header(_ model: CourseDesktopModel, scale: CGFloat) -> some View {
        let weekday = model.now.formatted(.dateTime.weekday(.abbreviated))
        let title = model.phase == .noClass && !model.breakName.isEmpty
            ? "\(model.breakName) · \(weekday)"
            : model.now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: title)
                .font(.system(size: 14 * scale, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
                .widgetAccentable()
            Text(verbatim: model.headerStatus)
                .font(.system(size: 12 * scale, weight: .medium))
                .foregroundStyle(ink.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .layoutPriority(1)
        }
    }

    /// The in-app 2×2 focus card.
    private func focusCard(_ model: CourseDesktopModel, scale: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            switch model.phase {
            case .inClass, .upcoming:
                if let focus = model.focus {
                    let label = model.phase == .inClass ? String(localized: "In class") : String(localized: "Up next")
                    caption("\(label) · \(CourseDesktopText.period(focus))", scale: scale)
                    courseName(focus.title, size: 16 * scale, lines: 1)
                    detail(focus.subtitle.isEmpty ? CourseDesktopText.range(focus) : focus.subtitle, scale: scale)
                    liveStatus(model, focus: focus)
                        .font(.system(size: 12 * scale, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if model.phase == .inClass {
                        CourseDesktopProgress(value: model.progress(focus), height: 3)
                            .padding(.top, 4)
                    }
                }
            default:
                caption(model.offTitle, scale: scale)
                if let first = model.rows.first {
                    courseName(first.title, size: 16 * scale, lines: 1)
                    detail(first.subtitle.isEmpty ? CourseDesktopText.period(first) : first.subtitle, scale: scale)
                    Text(verbatim: "\(CourseDesktopText.day(first.start, now: model.now)) \(CourseDesktopText.starts(first))")
                        .font(.system(size: 12 * scale, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                } else {
                    Text("No upcoming classes")
                        .font(.system(size: 15 * scale, weight: .semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .widgetAccentable()
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ink.primary.opacity(0.10)))
    }

    /// Right column of the medium widget: the current / next class with a large live time.
    private func mediumFocus(_ model: CourseDesktopModel, scale: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if let focus = model.focus {
                caption(model.phase == .inClass ? String(localized: "In class") : String(localized: "Up next"), scale: scale)
                courseName(focus.title, size: 15 * scale, lines: 1)
                detail(focus.subtitle.isEmpty ? CourseDesktopText.period(focus) : focus.subtitle, scale: scale)
                Spacer(minLength: 0)
                bigTime(model, focus: focus, size: 24 * scale)
                Text(verbatim: timeCaption(model, focus: focus))
                    .font(.system(size: 11 * scale, weight: .medium))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }

    private func largeFocusCard(_ model: CourseDesktopModel, compact: Bool, scale: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 3) {
            if model.isLive, let focus = model.focus {
                let label = model.phase == .inClass ? String(localized: "In class") : String(localized: "Up next")
                caption("\(label) · \(CourseDesktopText.period(focus))", scale: scale * 1.08)
                courseName(focus.title, size: (compact ? 18 : 20) * scale, lines: 1)
                detail(focus.subtitle.isEmpty
                       ? CourseDesktopText.range(focus)
                       : "\(focus.subtitle) · \(CourseDesktopText.range(focus))", scale: scale * 1.08)
                VStack(alignment: .leading, spacing: 0) {
                    bigTime(model, focus: focus, size: (compact ? 32 : 40) * scale)
                    Text(verbatim: timeCaption(model, focus: focus))
                        .font(.system(size: 13 * scale, weight: .semibold))
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                if model.phase == .inClass {
                    CourseDesktopProgress(value: model.progress(focus), height: compact ? 4 : 5)
                        .padding(.top, 2)
                }
            } else {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: model.phase == .done ? "checkmark.circle" : "moon.zzz")
                        .font(.system(size: 18 * scale, weight: .semibold))
                        .widgetAccentable()
                        .accessibilityHidden(true)
                    Text(verbatim: model.offTitle)
                        .font(.system(size: 17 * scale, weight: .semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .widgetAccentable()
                }
                if let first = model.rows.first {
                    detail("\(CourseDesktopText.day(first.start, now: model.now)) · \(CourseDesktopText.starts(first))", scale: scale * 1.08)
                } else {
                    Text("No upcoming classes")
                        .font(.system(size: 13 * scale, weight: .medium))
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, compact ? 8 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ink.primary.opacity(0.10)))
    }

    /// Today's classes after the focus class (small / large), with an in-app style empty line.
    @ViewBuilder
    private func restList(_ model: CourseDesktopModel, rowHeight: CGFloat, detailed: Bool, scale: CGFloat) -> some View {
        let rest = model.rest
        if rest.isEmpty {
            if model.isLive {
                Text("No more classes today")
                    .font(.system(size: 12 * scale))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                Spacer(minLength: 0)
            }
        } else {
            CourseDesktopRowList(rows: rest, now: model.now, rowHeight: rowHeight, startIndex: nil,
                                 detailed: detailed, highlightsCurrent: false, dimsPast: false,
                                 showsTime: false, periodWidth: 30 * scale, scale: scale)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// Off days: the next class day's blocks under its day label.
    @ViewBuilder
    private func offDayList(_ model: CourseDesktopModel, rowHeight: CGFloat, detailed: Bool, scale: CGFloat) -> some View {
        if let first = model.rows.first {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: CourseDesktopText.day(first.start, now: model.now))
                    .font(.system(size: 12 * scale, weight: .semibold))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                CourseDesktopRowList(rows: model.rows, now: model.now, rowHeight: rowHeight, startIndex: nil,
                                     detailed: detailed, highlightsCurrent: false, dimsPast: false,
                                     showsTime: true, periodWidth: 46 * scale, scale: scale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: model.phase == .done ? "checkmark.circle" : "moon.zzz")
                    .font(.system(size: 24 * scale, weight: .light))
                    .foregroundStyle(ink.secondary)
                    .accessibilityHidden(true)
                Text(verbatim: model.offTitle)
                    .font(.system(size: 14 * scale, weight: .semibold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .widgetAccentable()
                Text("No upcoming classes")
                    .font(.system(size: 11 * scale))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func emptyTimetable(scale: CGFloat) -> some View {
        VStack(spacing: 4) {
            Image(systemName: "book")
                .font(.system(size: (family == .systemSmall ? 22 : 28) * scale, weight: .light))
                .foregroundStyle(ink.secondary)
                .widgetAccentable()
                .accessibilityHidden(true)
            Text("Add timetable")
                .font(.system(size: 15 * scale, weight: .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .widgetAccentable()
            Text("Tap to set up your classes")
                .font(.system(size: 12 * scale))
                .foregroundStyle(ink.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Text atoms

    private func caption(_ text: String, scale: CGFloat) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11 * scale, weight: .medium))
            .foregroundStyle(ink.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private func courseName(_ text: String, size: CGFloat, lines: Int) -> some View {
        Text(verbatim: text)
            .font(.system(size: size, weight: .semibold))
            .lineLimit(lines)
            .minimumScaleFactor(0.75)
            .truncationMode(.tail)
            .widgetAccentable()
    }

    private func detail(_ text: String, scale: CGFloat) -> some View {
        Text(verbatim: text)
            .font(.system(size: 12 * scale))
            .foregroundStyle(ink.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    /// "12:34 left · Ends 10:45" / "Starts 10:00 · in 12:34" (in-app 2×2 status line), ticking live.
    private func liveStatus(_ model: CourseDesktopModel, focus: DesktopWidgetRow) -> Text {
        if model.phase == .inClass {
            if let timer = model.countdown(to: focus.end, from: focus.start) {
                return Text("\(timer) left") + Text(verbatim: " · " + CourseDesktopText.ends(focus))
            }
            return Text(verbatim: CourseDesktopText.ends(focus))
        }
        if model.startsWithinHour(focus), let timer = model.countdown(to: focus.start, from: nil) {
            return Text(verbatim: CourseDesktopText.starts(focus) + " · ") + Text("in \(timer)")
        }
        return Text(verbatim: CourseDesktopText.starts(focus))
    }

    /// Line under the large number; avoids repeating the start time when the number already shows it.
    private func timeCaption(_ model: CourseDesktopModel, focus: DesktopWidgetRow) -> String {
        if model.phase == .inClass { return CourseDesktopText.ends(focus) }
        return model.startsWithinHour(focus) ? CourseDesktopText.starts(focus) : CourseDesktopText.range(focus)
    }

    /// The large live number: time left in class, time until the next class, or its start time.
    @ViewBuilder
    private func bigTime(_ model: CourseDesktopModel, focus: DesktopWidgetRow, size: CGFloat) -> some View {
        let timer: Text? = model.phase == .inClass
            ? model.countdown(to: focus.end, from: focus.start)
            : (model.startsWithinHour(focus) ? model.countdown(to: focus.start, from: nil) : nil)
        Group {
            if let timer {
                timer
            } else {
                Text(verbatim: CourseDesktopText.time(focus.start))
            }
        }
        .font(.system(size: size, weight: .bold))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.55)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetAccentable()
    }
}

// MARK: - Model

/// Reads the app's projected course state; it never re-derives the timetable.
private struct CourseDesktopModel {
    enum Phase { case empty, inClass, upcoming, done, noClass }

    let phase: Phase
    let now: Date
    /// Live states: today's blocks. Off states: the next class day's blocks.
    let rows: [DesktopWidgetRow]
    let focus: DesktopWidgetRow?
    let breakName: String
    private let fallbackProgress: Double?

    init(state: DesktopWidgetState?, now: Date) {
        let allRows = state?.rows ?? []
        let resolved: Phase
        switch state?.status ?? "empty" {
        case "course.inClass": resolved = .inClass
        case "course.upcoming": resolved = .upcoming
        case "course.done": resolved = .done
        case "course.noClass": resolved = .noClass
        default: resolved = .empty
        }
        var focusRow: DesktopWidgetRow? = nil
        if let state, resolved == .inClass || resolved == .upcoming {
            focusRow = allRows.first { $0.start != nil && $0.start == state.start }
                ?? DesktopWidgetRow(id: "focus", title: state.title, subtitle: state.subtitle,
                                    start: state.start, end: state.end)
        }
        self.now = now
        self.rows = allRows
        self.phase = resolved
        self.focus = focusRow
        self.fallbackProgress = state?.progress
        self.breakName = resolved == .noClass
            ? (state?.subtitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    var isLive: Bool { phase == .inClass || phase == .upcoming }

    var offTitle: String {
        switch phase {
        case .done: return String(localized: "Classes done today")
        case .noClass:
            if !breakName.isEmpty { return String(localized: "\(breakName) · no classes") }
            return String(localized: "No classes today")
        default: return ""
        }
    }

    var headerStatus: String {
        switch phase {
        case .inClass: return focus.map(CourseDesktopText.ends) ?? ""
        case .upcoming: return focus.map(CourseDesktopText.starts) ?? ""
        case .done: return String(localized: "Classes done today")
        case .noClass: return String(localized: "No classes today")
        case .empty: return ""
        }
    }

    /// Classes after the focus one (in-app 2×2 "rest").
    var rest: [DesktopWidgetRow] {
        switch phase {
        case .inClass:
            guard let end = focus?.end else { return [] }
            return rows.filter { ($0.start ?? .distantPast) >= end }
        case .upcoming:
            guard let start = focus?.start else { return [] }
            return rows.filter { ($0.start ?? .distantPast) > start }
        default:
            return []
        }
    }

    /// First class not yet over (in-app 4×2 today column starts here).
    var firstOpenIndex: Int { rows.firstIndex { ($0.end ?? .distantFuture) > now } ?? rows.count }

    func progress(_ row: DesktopWidgetRow) -> Double {
        guard let start = row.start, let end = row.end, end > start else { return fallbackProgress ?? 0 }
        return min(max(now.timeIntervalSince(start) / end.timeIntervalSince(start), 0), 1)
    }

    func startsWithinHour(_ row: DesktopWidgetRow) -> Bool {
        guard let start = row.start else { return false }
        return start.timeIntervalSince(now) <= 3600
    }

    /// A self-updating countdown to `target`; nil when the target has already passed at this entry.
    func countdown(to target: Date?, from start: Date?) -> Text? {
        guard let target, target > now else { return nil }
        let lower = min(start ?? now, now)
        return Text(timerInterval: lower...target, countsDown: true)
    }
}

private enum CourseDesktopText {
    static func time(_ date: Date?) -> String {
        guard let date else { return "" }
        return date.formatted(date: .omitted, time: .shortened)
    }

    static func range(_ row: DesktopWidgetRow) -> String {
        guard row.start != nil else { return "" }
        guard row.end != nil else { return time(row.start) }
        return "\(time(row.start))–\(time(row.end))"
    }

    /// "3-4" / "3", or nil for custom-time classes.
    static func periodRange(_ row: DesktopWidgetRow) -> String? {
        guard !row.value.isEmpty else { return nil }
        return !row.unit.isEmpty && row.unit != row.value ? "\(row.value)-\(row.unit)" : row.value
    }

    /// "P3-4" ("第3-4节"), or the time range for custom-time classes.
    static func period(_ row: DesktopWidgetRow) -> String {
        guard let p = periodRange(row) else { return range(row) }
        return String(localized: "P\(p)")
    }

    static func shortPeriod(_ row: DesktopWidgetRow) -> String { periodRange(row) ?? time(row.start) }

    static func ends(_ row: DesktopWidgetRow) -> String {
        let t = time(row.end)
        return String(localized: "Ends \(t)")
    }

    static func starts(_ row: DesktopWidgetRow) -> String {
        let t = time(row.start)
        return String(localized: "Starts \(t)")
    }

    /// "Today" / "Tomorrow" / weekday within a week / "Dec 12".
    static func day(_ date: Date?, now: Date) -> String {
        guard let date else { return "" }
        let calendar = Calendar.current
        let diff = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        if diff == 0 { return String(localized: "Today") }
        if diff == 1 { return String(localized: "Tomorrow") }
        if (2...6).contains(diff) { return date.formatted(.dateTime.weekday(.abbreviated)) }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

// MARK: - Rows

/// A fitted column of class rows. With `startIndex` it shows a window starting at that row (in-app 4×2);
/// without it, rows from the top plus a "+N more classes" line when they overflow (in-app 2×2).
private struct CourseDesktopRowList: View {
    let rows: [DesktopWidgetRow]
    let now: Date
    let rowHeight: CGFloat
    let startIndex: Int?
    let detailed: Bool
    let highlightsCurrent: Bool
    let dimsPast: Bool
    let showsTime: Bool
    let periodWidth: CGFloat
    let scale: CGFloat
    @Environment(\.desktopWidgetInk) private var ink

    var body: some View {
        GeometryReader { geometry in
            let fit = max(Int(geometry.size.height / max(rowHeight, 1)), 0)
            let window = visibleRows(fit: fit)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(window.rows) { row in
                    CourseDesktopClassRow(row: row, detailed: detailed,
                                          isCurrent: highlightsCurrent && row.isCurrent(at: now),
                                          isPast: dimsPast && (row.end.map { now >= $0 } ?? false),
                                          showsTime: showsTime, periodWidth: periodWidth,
                                          roomMaxWidth: geometry.size.width * 0.34, scale: scale)
                        .frame(height: rowHeight)
                }
                if window.more > 0 {
                    Text("+\(window.more) more classes")
                        .font(.system(size: 11 * scale))
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(height: rowHeight, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func visibleRows(fit: Int) -> (rows: [DesktopWidgetRow], more: Int) {
        guard fit > 0, !rows.isEmpty else { return ([], 0) }
        if let startIndex {
            let from = max(min(startIndex, rows.count - fit), 0)
            return (Array(rows[from..<min(from + fit, rows.count)]), 0)
        }
        guard rows.count > fit else { return (rows, 0) }
        let shown = max(fit - 1, 1)
        let more = fit > shown ? rows.count - shown : 0
        return (Array(rows.prefix(shown)), more)
    }
}

/// One class: color bar, period (or start time), name, room. Detailed rows (large) add a time column.
private struct CourseDesktopClassRow: View {
    let row: DesktopWidgetRow
    let detailed: Bool
    let isCurrent: Bool
    let isPast: Bool
    let showsTime: Bool
    let periodWidth: CGFloat
    let roomMaxWidth: CGFloat
    let scale: CGFloat
    @Environment(\.desktopWidgetInk) private var ink

    private var room: String { row.subtitle.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        Group {
            if detailed { detailedBody } else { compactBody }
        }
        .padding(.horizontal, isCurrent ? 4 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background {
            if isCurrent {
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(ink.primary.opacity(0.14))
            }
        }
        .opacity(isPast ? 0.45 : 1)
        .accessibilityElement(children: .combine)
    }

    private var bar: some View {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(isCurrent ? ink.primary : Color(desktopARGB: row.argb))
            .overlay(RoundedRectangle(cornerRadius: 1.5).strokeBorder(ink.primary.opacity(0.3), lineWidth: 0.5))
            .frame(width: 3)
            .padding(.vertical, 3)
            .widgetAccentable()
            .accessibilityHidden(true)
    }

    private var compactBody: some View {
        HStack(spacing: 5) {
            bar
            Text(verbatim: showsTime ? CourseDesktopText.time(row.start) : CourseDesktopText.shortPeriod(row))
                .font(.system(size: 11 * scale))
                .monospacedDigit()
                .foregroundStyle(ink.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: periodWidth, alignment: .leading)
            Text(verbatim: row.title)
                .font(.system(size: 12 * scale, weight: isCurrent ? .bold : .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !room.isEmpty {
                Text(verbatim: room)
                    .font(.system(size: 11 * scale))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .truncationMode(.tail)
                    .frame(maxWidth: roomMaxWidth, alignment: .trailing)
            }
        }
    }

    private var detailedBody: some View {
        let period = CourseDesktopText.periodRange(row).map { String(localized: "P\($0)") }
        let subline = [period, room.isEmpty ? nil : room].compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 8) {
            bar
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: row.title)
                    .font(.system(size: 14 * scale, weight: isCurrent ? .bold : .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .truncationMode(.tail)
                if !subline.isEmpty {
                    Text(verbatim: subline)
                        .font(.system(size: 11 * scale))
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 1) {
                Text(verbatim: CourseDesktopText.time(row.start))
                    .font(.system(size: 13 * scale, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if row.end != nil {
                    Text(verbatim: CourseDesktopText.time(row.end))
                        .font(.system(size: 11 * scale))
                        .monospacedDigit()
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .layoutPriority(1)
        }
    }
}

private struct CourseDesktopProgress: View {
    let value: Double
    let height: CGFloat
    @Environment(\.desktopWidgetInk) private var ink

    private var progress: Double { value.isFinite ? min(max(value, 0), 1) : 0 }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(ink.track)
                Capsule().fill(ink.primary)
                    .frame(width: geometry.size.width * progress)
                    .widgetAccentable()
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
