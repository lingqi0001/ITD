import SwiftUI

// Today's agenda widget (`w:agenda`): today's event occurrences (repeats expanded, hidden calendars and course
// classes left out) plus today's open dated reminders. Port of Android HomeWidgetAgenda.kt:
//   1×1  weekday, big date, remaining count
//   2×1  date header + the current / next item
//   4×1  date block + a horizontal timeline of today (colored bars, "now" marker)
//   2×2 / 3×2  today's column; 4×2 today + tomorrow side by side
// Rows have no color bars or dots (only the 4×1 timeline keeps its colored bars).

private let agendaRedArgb: UInt32 = 0xFFFF3B30
private let agendaDefaultArgb: UInt32 = 0xFF0A84FF

// MARK: - Items

/// One row of a day's agenda: an event occurrence or a dated reminder, clamped to the day.
private struct AgendaItem: Identifiable {
    let id: String
    let title: String
    let color: Color
    let allDay: Bool
    /// Clamped to the day for timed items; day start for all-day ones.
    let start: Date
    let end: Date
    let isReminder: Bool

    func isOver(_ now: Date) -> Bool { !allDay && end <= now }
    func isCurrent(_ now: Date) -> Bool { !allDay && start <= now && now < end }
}

private enum AgendaBuilder {
    static func dayBounds(_ day: Date, cal: Calendar) -> (Date, Date) {
        let start = cal.startOfDay(for: day)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return (start, end)
    }

    static func items(on day: Date, data: HomeWidgetData, cal: Calendar) -> [AgendaItem] {
        let (dayStart, dayEnd) = dayBounds(day, cal: cal)
        var calendarColors: [String: UInt32] = [:]
        for c in data.calendars { calendarColors[c.id] = c.colorArgb }
        let visible = Set(data.calendars.filter(\.isVisible).map(\.id))

        var out: [AgendaItem] = []
        for event in data.events where event.course == nil && visible.contains(event.calendarId) {
            for occ in EventRecurrence.occurrences(of: event, from: dayStart, to: dayEnd, cal: cal) {
                let wholeDay = occ.event.allDay || (occ.start <= dayStart && occ.end >= dayEnd)
                let start = wholeDay ? dayStart : max(occ.start, dayStart)
                let end = wholeDay ? dayEnd : max(min(occ.end, dayEnd), start.addingTimeInterval(60))
                out.append(AgendaItem(
                    id: "e:\(occ.id)",
                    title: occ.event.title,
                    color: Color(argb: calendarColors[occ.event.calendarId] ?? agendaDefaultArgb),
                    allDay: wholeDay,
                    start: start,
                    end: end,
                    isReminder: false
                ))
            }
        }
        for list in data.lists where !list.isGroup && !list.isSmartList {
            for r in list.reminders where !r.completed {
                guard let due = r.effectiveDueAt, due >= dayStart, due < dayEnd else { continue }
                let timed = r.timeEnabled
                out.append(AgendaItem(
                    id: "r:\(r.id)",
                    title: r.title,
                    color: list.color,
                    allDay: !timed,
                    start: timed ? due : dayStart,
                    end: timed ? due.addingTimeInterval(30 * 60) : dayEnd,
                    isReminder: true
                ))
            }
        }
        return out.sorted { a, b in
            if a.allDay != b.allDay { return a.allDay }
            if a.start != b.start { return a.start < b.start }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }

    /// Current item, else the next timed one, else the first all-day one.
    static func next(_ items: [AgendaItem], now: Date) -> AgendaItem? {
        items.first { $0.isCurrent(now) }
            ?? items.first { !$0.allDay && $0.start > now }
            ?? items.first { $0.allDay }
    }
}

// MARK: - Text

@MainActor
func makeDesktopAgendaCard(data: HomeWidgetData, dates: [Date]) -> DesktopWidgetCard {
    let cal = Calendar.current
    var boundaries = dates
    for date in dates {
        let day = cal.startOfDay(for: date)
        let items = data.memo.value("desktop.agenda.\(day.timeIntervalSince1970)") { AgendaBuilder.items(on: day, data: data, cal: cal) }
        boundaries += items.flatMap { [$0.start, $0.end] }
    }
    let lower = dates.first ?? Date()
    let upper = dates.last ?? lower
    let states = Array(Set(boundaries)).sorted().filter { $0 >= lower && $0 <= upper }.map { date -> DesktopWidgetState in
        let day = cal.startOfDay(for: date)
        let items = data.memo.value("desktop.agenda.\(day.timeIntervalSince1970)") { AgendaBuilder.items(on: day, data: data, cal: cal) }
        let next = AgendaBuilder.next(items, now: date)
        return DesktopWidgetState(date: date, status: items.isEmpty ? "empty" : "agenda.ready",
                                  title: next.map(AgendaText.title) ?? String(localized: "Today's Agenda"),
                                  value: String(items.filter { !$0.isOver(date) }.count),
                                  start: next?.start, end: next?.end,
                                  rows: items.prefix(12).map { item in  // a large widget shows at most 8
            DesktopWidgetRow(id: item.id, title: AgendaText.title(item),
                             subtitle: AgendaText.timeLabel(item, now: date, locale: .current),
                             symbol: item.isReminder ? "checklist" : "calendar", argb: TimerPalettes.argb(of: item.color),
                             start: item.start, end: item.end, allDay: item.allDay)
        })
    }
    return DesktopWidgetProjection.card(kind: .agenda, title: String(localized: "Today's Agenda"), symbol: "calendar",
                                        argb: agendaRedArgb, states: states)
}

private enum AgendaText {
    static func weekday(_ date: Date, full: Bool, locale: Locale) -> String {
        date.formatted(.dateTime.weekday(full ? .wide : .abbreviated).locale(locale)).uppercased(with: locale)
    }

    static func monthDay(_ date: Date, locale: Locale) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().locale(locale))
    }

    static func time(_ date: Date, locale: Locale) -> String {
        date.formatted(.dateTime.hour().minute().locale(locale))
    }

    static func dayNumber(_ date: Date, cal: Calendar) -> String {
        String(cal.component(.day, from: date))
    }

    static func title(_ item: AgendaItem) -> String {
        let t = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? String(localized: "Untitled") : item.title
    }

    static func timeLabel(_ item: AgendaItem, now: Date, locale: Locale) -> String {
        if item.allDay { return String(localized: "All-day") }
        if item.isReminder { return time(item.start, locale: locale) }
        if item.isCurrent(now) {
            let until = time(item.end, locale: locale)
            return String(localized: "Now · until \(until)")
        }
        return "\(time(item.start, locale: locale))–\(time(item.end, locale: locale))"
    }

    static func left(_ count: Int) -> String { String(localized: "\(count) left") }
}

/// Big day number: 5x7 bitmap digits in the pixel skin, a semibold number otherwise.
private struct AgendaBigNumber: View {
    let text: String
    let fontSize: CGFloat
    @Environment(\.isPixel) private var isPixel
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        if isPixel {
            PixelDigits(text, color: ink.primary, cell: 3)
                .padding(.vertical, 2)
        } else {
            Text(text)
                .font(.system(size: fontSize, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
    }
}

// MARK: - Widget

struct AgendaHomeWidget: View {
    let size: HomeCardSize
    let now: Date
    @Environment(\.homeWidgetData) private var data

    var body: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        // Memoized per data revision: every event's repeats are expanded once, not on each redraw.
        let todayItems = data.memo.value("agenda.\(today.timeIntervalSince1970)") { AgendaBuilder.items(on: today, data: data, cal: cal) }
        HomeWidgetSurface(argb: agendaRedArgb) {
            AgendaHomeWidgetContent(size: size, today: today, todayItems: todayItems, now: now)
        }
    }
}

private struct AgendaHomeWidgetContent: View {
    let size: HomeCardSize
    let today: Date
    let todayItems: [AgendaItem]
    let now: Date
    @Environment(\.homeWidgetData) private var data
    @Environment(\.homeCardInk) private var ink

    private var activeSlot: Int {
        if size.w == 1 { return 0 }
        if size.h == 1 && size.w >= 4 { return 1 }
        if size.h == 1 { return 2 }
        if size.w >= 4 { return 3 }
        return 4
    }

    var body: some View {
        let cal = Calendar.current
        let active = activeSlot
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
        let tomorrowItems = active == 3
            ? data.memo.value("agenda.\(tomorrow.timeIntervalSince1970)") { AgendaBuilder.items(on: tomorrow, data: data, cal: cal) }
            : []

        HomeWidgetSlotLayout(active: active) {
            AgendaSmallView(today: today, items: todayItems, now: now)
                .homeWidgetSlot(active == 0)
            AgendaTimelineView(today: today, items: todayItems, now: now)
                .homeWidgetSlot(active == 1)
            AgendaNextView(today: today, items: todayItems, now: now)
                .homeWidgetSlot(active == 2)
            HStack(spacing: 12) {
                AgendaDayColumn(date: today, items: todayItems, now: now, isToday: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Rectangle()
                    .fill(ink.primary.opacity(0.25))
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                AgendaDayColumn(date: tomorrow, items: tomorrowItems, now: now, isToday: false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(12)
            .homeWidgetSlot(active == 3)
            AgendaDayColumn(date: today, items: todayItems, now: now, isToday: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(12)
                .homeWidgetSlot(active == 4)
        }
    }
}

// MARK: - 1×1

/// Weekday, big date, remaining count ("1 item" / "1 项", no dot).
private struct AgendaSmallView: View {
    let today: Date
    let items: [AgendaItem]
    let now: Date
    @Environment(\.locale) private var locale
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        let remaining = items.filter { !$0.isOver(now) }.count
        let dim = ink.primary.opacity(0.72)
        VStack(spacing: 0) {
            Text(AgendaText.weekday(today, full: false, locale: locale))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(dim)
                .lineLimit(1)
            AgendaBigNumber(text: AgendaText.dayNumber(today, cal: .current), fontSize: 26)
            if remaining > 0 {
                Text(remaining == 1 ? String(localized: "1 item") : String(localized: "\(remaining) items"))
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            } else {
                Text(String(localized: "Free"))
                    .font(.system(size: 11))
                    .foregroundStyle(dim)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 2×1

/// Date header + the current / next item.
private struct AgendaNextView: View {
    let today: Date
    let items: [AgendaItem]
    let now: Date
    @Environment(\.locale) private var locale
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        let next = AgendaBuilder.next(items, now: now)
        let remaining = items.filter { !$0.isOver(now) }.count
        let dim = ink.primary.opacity(0.72)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("\(AgendaText.weekday(today, full: false, locale: locale)) \(AgendaText.monthDay(today, locale: locale))")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(dim)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if remaining > 1 {
                    Text(AgendaText.left(remaining))
                        .font(.system(size: 11))
                        .foregroundStyle(dim)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let next {
                VStack(alignment: .leading, spacing: 1) {
                    Text(AgendaText.timeLabel(next, now: now, locale: locale))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(dim)
                        .lineLimit(1)
                    Text(AgendaText.title(next))
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                }
            } else {
                Text(items.isEmpty ? String(localized: "No events today") : String(localized: "All done for today"))
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - 4×1

/// Date block + a horizontal timeline of today with a "now" marker and the next item's title.
private struct AgendaTimelineView: View {
    let today: Date
    let items: [AgendaItem]
    let now: Date
    @Environment(\.locale) private var locale
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: today)
        let timed = items.filter { !$0.allDay }
        let firstHour = timed.map { Int(floor($0.start.timeIntervalSince(dayStart) / 3600)) }.min() ?? 8
        let lastHour = timed.map { Int(ceil($0.end.timeIntervalSince(dayStart) / 3600)) }.max() ?? 22
        let fromHour = min(max(min(8, firstHour), 0), 23)
        let toHour = min(max(max(22, lastHour), fromHour + 1), 24)
        let rangeStart = dayStart.addingTimeInterval(TimeInterval(fromHour * 3600))
        let rangeLen = TimeInterval((toHour - fromHour) * 3600)
        let next = AgendaBuilder.next(items, now: now)
        let allDayCount = items.filter(\.allDay).count
        let dim = ink.primary.opacity(0.72)
        let headline: String = {
            guard let next else {
                return items.isEmpty ? String(localized: "No events today") : String(localized: "All done for today")
            }
            return "\(AgendaText.timeLabel(next, now: now, locale: locale))  \(AgendaText.title(next))"
        }()
        HStack(alignment: .center, spacing: 10) {
            VStack(spacing: 0) {
                Text(AgendaText.weekday(today, full: false, locale: locale))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(dim)
                    .lineLimit(1)
                AgendaBigNumber(text: AgendaText.dayNumber(today, cal: cal), fontSize: 24)
            }
            .frame(width: 44)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(headline)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if allDayCount > 0 {
                        Text(String(localized: "+\(allDayCount) all-day"))
                            .font(.system(size: 10))
                            .foregroundStyle(dim)
                            .lineLimit(1)
                    }
                }
                AgendaTimelineBar(timed: timed, rangeStart: rangeStart, rangeLen: rangeLen,
                                  fromHour: fromHour, toHour: toHour, now: now, ink: ink.primary)
                    .frame(height: 18)
                HStack(spacing: 0) {
                    Text(verbatim: "\(fromHour):00")
                    Spacer(minLength: 0)
                    Text(verbatim: "\((fromHour + toHour) / 2):00")
                    Spacer(minLength: 0)
                    Text(verbatim: "\(toHour):00")
                }
                .font(.system(size: 9))
                .foregroundStyle(dim)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The timeline track: hour ticks, one colored bar per timed item (rim; faded once over), "now" marker.
private struct AgendaTimelineBar: View {
    let timed: [AgendaItem]
    let rangeStart: Date
    let rangeLen: TimeInterval
    let fromHour: Int
    let toHour: Int
    let now: Date
    let ink: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            guard w > 0, h > 0, rangeLen > 0 else { return }
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4),
                     with: .color(ink.opacity(0.22)))
            // Hour ticks.
            for hr in stride(from: fromHour + 1, to: toHour, by: 1) {
                let x = CGFloat(Double(hr - fromHour) * 3600 / rangeLen) * w
                ctx.fill(Path(CGRect(x: x, y: h * 0.3, width: 1, height: h * 0.4)),
                         with: .color(ink.opacity(0.18)))
            }
            func xOf(_ t: Date) -> CGFloat {
                min(max(CGFloat(t.timeIntervalSince(rangeStart) / rangeLen) * w, 0), w)
            }
            let inset: CGFloat = 2
            for item in timed {
                let x0 = xOf(item.start)
                let x1 = item.isReminder ? x0 + 3 : max(xOf(item.end), x0 + 3)
                let a: Double = item.isOver(now) ? 0.45 : 1
                let outer = CGRect(x: x0, y: inset - 1, width: max(min(x1 - x0, w - x0), 0), height: h - 2 * inset + 2)
                ctx.fill(Path(roundedRect: outer, cornerRadius: 3), with: .color(ink.opacity(a)))
                let inner = CGRect(x: x0 + 1, y: inset, width: min(max(x1 - x0 - 2, 1), max(w - x0 - 1, 0)), height: h - 2 * inset)
                ctx.fill(Path(roundedRect: inner, cornerRadius: 3), with: .color(item.color.opacity(a)))
            }
            let rangeEnd = rangeStart.addingTimeInterval(rangeLen)
            if now >= rangeStart && now <= rangeEnd {
                let x = xOf(now)
                ctx.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: h)), with: .color(ink))
                ctx.fill(Path(ellipseIn: CGRect(x: x - 3, y: -3, width: 6, height: 6)), with: .color(ink))
            }
        }
    }
}

// MARK: - 2×2 / 3×2 / each half of 4×2

private struct AgendaRowsLayout: Layout {
    var rowCount: Int
    var rowHeight: CGFloat = 20
    var gap: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 140, height: proposal.height ?? rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let capacity = max(1, Int((bounds.height + gap) / (rowHeight + gap)))
        let fitsAll = rowCount <= capacity
        let shown = fitsAll ? rowCount : max(capacity - 1, 0)
        // Each row contributes 2 subviews (time + title), followed by `rowCount` "+N more" footer labels.
        var maxTimeW: CGFloat = 0
        for i in 0..<shown where i * 2 + 1 < subviews.count {
            let tW = subviews[i * 2].sizeThatFits(.unspecified).width
            if tW > maxTimeW { maxTimeW = tW }
        }
        var y = bounds.minY
        for i in 0..<rowCount where i * 2 + 1 < subviews.count {
            let timeView = subviews[i * 2]
            let titleView = subviews[i * 2 + 1]
            if i < shown {
                timeView.place(
                    at: CGPoint(x: bounds.minX, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: maxTimeW, height: rowHeight)
                )
                let titleX = bounds.minX + maxTimeW + 6
                let titleW = max(0, bounds.maxX - titleX)
                titleView.place(
                    at: CGPoint(x: titleX, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: titleW, height: rowHeight)
                )
                y += rowHeight + gap
            } else {
                timeView.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
                titleView.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
            }
        }
        let footerBase = rowCount * 2
        let footerCount = max(0, subviews.count - footerBase)
        let targetFooter = fitsAll ? -1 : (rowCount - shown - 1)
        for f in 0..<footerCount {
            let footer = subviews[footerBase + f]
            if f == targetFooter {
                footer.place(
                    at: CGPoint(x: bounds.minX, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: max(0, bounds.width), height: rowHeight)
                )
            } else {
                footer.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
            }
        }
    }
}

/// Header + as many rows as fit + "+N more". Today drops finished items; tomorrow shows everything.
private struct AgendaDayColumn: View {
    let date: Date
    let items: [AgendaItem]
    let now: Date
    let isToday: Bool
    @Environment(\.locale) private var locale
    @Environment(\.homeCardInk) private var ink

    private let rowHeight: CGFloat = 20
    private let gap: CGFloat = 2

    var body: some View {
        let shown = isToday ? items.filter { !$0.isOver(now) } : items
        let capped = Array(shown.prefix(6))
        let ended = isToday && !items.isEmpty && shown.isEmpty
        let dim = ink.primary.opacity(0.72)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .bottom, spacing: 4) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(isToday ? AgendaText.weekday(date, full: true, locale: locale) : String(localized: "Tomorrow"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(dim)
                        .lineLimit(1)
                    if isToday {
                        AgendaBigNumber(text: AgendaText.dayNumber(date, cal: .current), fontSize: 24)
                    } else {
                        Text("\(AgendaText.weekday(date, full: false, locale: locale)) \(AgendaText.monthDay(date, locale: locale))")
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                            .frame(minHeight: 26, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isToday && !shown.isEmpty {
                    Text(AgendaText.left(shown.count))
                        .font(.system(size: 11))
                        .foregroundStyle(dim)
                        .lineLimit(1)
                        .padding(.bottom, 4)
                }
            }
            if shown.isEmpty {
                Text(ended ? String(localized: "All done for today")
                     : isToday ? String(localized: "No events today") : String(localized: "No events"))
                    .font(.system(size: 13))
                    .foregroundStyle(dim)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                AgendaRowsLayout(rowCount: capped.count, rowHeight: rowHeight, gap: gap) {
                    ForEach(capped) { item in
                        let current = item.isCurrent(now)
                        let fade = item.isOver(now) ? 0.5 : 1.0
                        Text(item.allDay ? String(localized: "All-day") : AgendaText.time(item.start, locale: locale))
                            .font(.system(size: 11, weight: current ? .bold : .medium))
                            .foregroundStyle(current ? ink.primary : dim)
                            .lineLimit(1)
                            .frame(height: rowHeight)
                            .opacity(fade)
                        Text(AgendaText.title(item))
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight, alignment: .leading)
                            .opacity(fade)
                    }
                    ForEach(1...capped.count, id: \.self) { more in
                        let extra = shown.count - capped.count + more
                        Text(String(localized: "+\(extra) more"))
                            .font(.system(size: 11))
                            .foregroundStyle(dim)
                            .lineLimit(1)
                            .frame(height: rowHeight)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}
