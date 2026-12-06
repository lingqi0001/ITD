import SwiftUI
import UIKit

// Countdown widgets on the home grid (Android HomeWidgetCountdown.kt): one countdown (own or imported) in any of
// the eight footprints, and the upcoming-countdowns list. Pastel list-card gradient from the countdown's color
// (HomeWidgetSurface), cover photo on the large sizes; foreground ink flips to dark on light backgrounds.

// MARK: - Phrases

private enum CountdownWidgetText {
    /// "23 days" / "5 days ago" / "Today" / "3 hr", like the row / detail phrase (Android countdownWidgetPhrase).
    /// `compact` uses a one-letter unit for the tight list cells.
    static func phrase(_ item: CountdownItem, now: Date, compact: Bool = false) -> CountdownPhrase {
        let ended = item.isEnded(now: now)
        guard let target = item.displayDate(now: now) else { return CountdownPhrase(value: "—", unit: "") }
        let days = CountdownStore.daysUntil(target, now: now)
        func dayUnit(_ n: Int, future: Bool) -> String {
            if compact { return String(localized: "widget.unit.d", defaultValue: "d") }
            if future {
                return n == 1
                    ? String(localized: "widget.unit.dayLeft", defaultValue: "day")
                    : String(localized: "widget.unit.daysLeft", defaultValue: "days")
            }
            return n == 1 ? String(localized: "day ago") : String(localized: "days ago")
        }
        if ended && days < 0 { return CountdownPhrase(value: String(-days), unit: dayUnit(-days, future: false)) }
        if ended || (days == 0 && !item.reminder.timeEnabled) {
            return CountdownPhrase(value: String(localized: "Today"), unit: "")
        }
        if days > 0 { return CountdownPhrase(value: String(days), unit: dayUnit(days, future: true)) }
        let minutes = max(0, Int(target.timeIntervalSince(now) / 60))
        if minutes >= 60 {
            return CountdownPhrase(
                value: String(minutes / 60),
                unit: compact
                    ? String(localized: "widget.unit.h", defaultValue: "h")
                    : String(localized: "widget.unit.hr", defaultValue: "hr")
            )
        }
        return CountdownPhrase(
            value: String(minutes),
            unit: compact
                ? String(localized: "widget.unit.m", defaultValue: "m")
                : String(localized: "widget.unit.min", defaultValue: "min")
        )
    }

    static func title(_ item: CountdownItem) -> String {
        let t = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? String(localized: "Countdown") : item.title
    }

    /// Progress toward the target: from the previous repeat (or creation) to the next occurrence.
    static func progress(_ item: CountdownItem, now: Date, cache: HomeWidgetMemo? = nil) -> Double {
        if item.isEnded(now: now) { return 1 }
        guard let target = item.targetDate(now: now) else { return 0 }
        let start = cache?.value("countdown.progress.\(item.id).\(target.timeIntervalSince1970)") {
            progressStart(item, target: target)
        } ?? progressStart(item, target: target)
        let total = target.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return min(1, max(0, now.timeIntervalSince(start) / total))
    }

    private static func progressStart(_ item: CountdownItem, target: Date) -> Date {
        let day: TimeInterval = 86_400
        var start = item.reminder.createdAt
        if item.isRepeating {
            let cal = Calendar.current
            let targetDay = cal.startOfDay(for: target)
            let prev = CountdownStore.occurrenceDays(
                of: item,
                from: targetDay.addingTimeInterval(-400 * day),
                to: targetDay.addingTimeInterval(-day)
            ).max()
            if let prev { start = max(start, prev) }
        }
        if start >= target { start = target.addingTimeInterval(-30 * day) }
        return start
    }

    /// Shrinks the big number as it gets longer so it never overflows its slot (3+ digits get smaller).
    static func numberSize(_ value: String, base: CGFloat) -> CGFloat {
        switch value.count {
        case ...2: return base
        case 3: return base * 0.9
        case 4: return base * 0.78
        case 5: return base * 0.66
        default: return base * 0.56
        }
    }
}

// MARK: - Pieces

/// Big number plus a small unit; digits switch to bitmap digits in the pixel skin. If the pair is still too wide
/// for its slot, the number (never the unit) steps down until it fits.
private struct CountdownWidgetNumber: View {
    let phrase: CountdownPhrase
    let base: CGFloat
    var unitSize: CGFloat = 12
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        let fs = CountdownWidgetText.numberSize(phrase.value, base: base)
        ViewThatFits(in: .horizontal) {
            row(fs)
            row(fs * 0.84)
            row(fs * 0.7)
            row(fs * 0.58)
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ fs: CGFloat) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 3) {
            Text(phrase.value)
                .font(.system(size: fs, weight: .bold))
                .foregroundStyle(ink.primary)
                .lineLimit(1)
                .fixedSize()
            if !phrase.unit.isEmpty {
                Text(phrase.unit)
                    .font(.system(size: unitSize, weight: .semibold))
                    .foregroundStyle(ink.unit)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

private struct CountdownWidgetTitle: View {
    let text: String
    var size: CGFloat = 15
    var lines: Int = 1
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(ink.primary)
            .lineLimit(lines)
            .truncationMode(.tail)
    }
}

private struct CountdownWidgetCaption: View {
    let text: String
    var dim: Bool = false
    var size: CGFloat = 12
    var lines: Int = 1
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(dim ? ink.dim : ink.sub)
            .lineLimit(lines)
            .truncationMode(.tail)
    }
}

private struct CountdownWidgetProgressBar: View {
    let progress: Double
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        Canvas { ctx, size in
            let p = min(1, max(0, progress))
            let r = size.height / 2
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: r), with: .color(ink.track))
            if p > 0 {
                let fillW = min(max(size.width * p, size.height), size.width)
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: fillW, height: size.height), cornerRadius: r), with: .color(ink.primary))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

// MARK: - Single countdown

/// One countdown (own or imported) on the home grid, for any of the 8 footprints.
struct CountdownHomeWidget: View {
    let item: CountdownItem
    let size: HomeCardSize
    let now: Date
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        // Keep a consistent cover resolution across all footprints so resizing never swaps the image.
        let cover = CountdownCoverStore.image(for: item.imagePath, maxPixel: 900)
        HomeWidgetSurface(argb: item.resolvedArgb, cover: cover, transparent: item.isTransparent) {
            CountdownHomeWidgetContent(item: item, size: size, now: now)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CountdownWidgetLayout: Layout {
    var size: HomeCardSize
    var hasDescription: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 160, height: proposal.height ?? 80)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 6 else { return }
        let icon = subviews[0]
        let title = subviews[1]
        let desc = subviews[2]
        let bar = subviews[3]
        let caption = subviews[4]
        let number = subviews[5]

        func hide(_ view: LayoutSubview) {
            view.place(at: bounds.origin, anchor: .topLeading, proposal: .zero)
        }

        if size.w == 1 && size.h == 1 {
            let inner = bounds.insetBy(dx: 10, dy: 10)
            let iconSize = icon.sizeThatFits(.unspecified)
            icon.place(at: inner.origin, anchor: .topLeading, proposal: ProposedViewSize(iconSize))
            let numSize = number.sizeThatFits(ProposedViewSize(width: inner.width, height: nil))
            number.place(
                at: CGPoint(x: inner.minX, y: inner.maxY),
                anchor: .bottomLeading,
                proposal: ProposedViewSize(width: min(numSize.width, max(0, inner.width)), height: numSize.height)
            )
            hide(title)
            hide(desc)
            hide(bar)
            hide(caption)
        } else if size.w == 1 {
            let inner = bounds.insetBy(dx: 10, dy: 10)
            let iconSize = icon.sizeThatFits(.unspecified)
            icon.place(at: inner.origin, anchor: .topLeading, proposal: ProposedViewSize(iconSize))
            let capSize = caption.sizeThatFits(ProposedViewSize(width: inner.width, height: nil))
            caption.place(
                at: CGPoint(x: inner.minX, y: inner.maxY),
                anchor: .bottomLeading,
                proposal: ProposedViewSize(width: max(0, inner.width), height: capSize.height)
            )
            let numSize = number.sizeThatFits(ProposedViewSize(width: inner.width, height: nil))
            number.place(
                at: CGPoint(x: inner.minX, y: inner.maxY - capSize.height),
                anchor: .bottomLeading,
                proposal: ProposedViewSize(width: min(numSize.width, max(0, inner.width)), height: numSize.height)
            )
            let titleTop = inner.minY + iconSize.height + 8
            let titleMaxH = max(0, inner.maxY - capSize.height - numSize.height - titleTop)
            let titleSize = title.sizeThatFits(ProposedViewSize(width: inner.width, height: titleMaxH))
            title.place(
                at: CGPoint(x: inner.minX, y: titleTop),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: max(0, inner.width), height: min(titleSize.height, titleMaxH))
            )
            hide(desc)
            hide(bar)
        } else if size.h == 1 && size.w >= 4 {
            let inner = bounds.insetBy(dx: 14, dy: 10)
            let iconSize = icon.sizeThatFits(.unspecified)
            icon.place(at: CGPoint(x: inner.minX, y: inner.midY), anchor: .leading, proposal: ProposedViewSize(iconSize))
            let numSize = number.sizeThatFits(.unspecified)
            number.place(at: CGPoint(x: inner.maxX, y: inner.midY), anchor: .trailing, proposal: ProposedViewSize(numSize))

            let midLeft = inner.minX + iconSize.width + 10
            let midW = max(0, inner.maxX - numSize.width - 12 - midLeft)
            let tSize = title.sizeThatFits(ProposedViewSize(width: midW, height: nil))
            let bSize = bar.sizeThatFits(ProposedViewSize(width: midW, height: nil))
            let cSize = caption.sizeThatFits(ProposedViewSize(width: midW, height: nil))
            let totalH = tSize.height + 5 + bSize.height + 5 + cSize.height
            var y = inner.midY - totalH / 2
            title.place(at: CGPoint(x: midLeft, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: midW, height: tSize.height))
            y += tSize.height + 5
            bar.place(at: CGPoint(x: midLeft, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: midW, height: bSize.height))
            y += bSize.height + 5
            caption.place(at: CGPoint(x: midLeft, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: midW, height: cSize.height))
            hide(desc)
        } else if size.h == 1 {
            let wide = size.w >= 3
            let inner = bounds.insetBy(dx: 12, dy: 10)
            let numSize = number.sizeThatFits(.unspecified)
            number.place(at: CGPoint(x: inner.maxX, y: inner.midY), anchor: .trailing, proposal: ProposedViewSize(numSize))
            let leftW = max(0, inner.maxX - numSize.width - 8 - inner.minX)
            if wide {
                let iconSize = icon.sizeThatFits(.unspecified)
                let titleW = max(0, leftW - iconSize.width - 6)
                let tSize = title.sizeThatFits(ProposedViewSize(width: titleW, height: nil))
                let rowH = max(iconSize.height, tSize.height)
                icon.place(at: CGPoint(x: inner.minX, y: inner.minY + rowH / 2), anchor: .leading, proposal: ProposedViewSize(iconSize))
                title.place(
                    at: CGPoint(x: inner.minX + iconSize.width + 6, y: inner.minY + rowH / 2),
                    anchor: .leading,
                    proposal: ProposedViewSize(width: titleW, height: tSize.height)
                )
            } else {
                hide(icon)
                let tSize = title.sizeThatFits(ProposedViewSize(width: leftW, height: nil))
                title.place(at: inner.origin, anchor: .topLeading, proposal: ProposedViewSize(width: leftW, height: tSize.height))
            }
            let cSize = caption.sizeThatFits(ProposedViewSize(width: leftW, height: nil))
            caption.place(at: CGPoint(x: inner.minX, y: inner.maxY), anchor: .bottomLeading, proposal: ProposedViewSize(width: leftW, height: cSize.height))
            hide(desc)
            hide(bar)
        } else {
            let inner = bounds.insetBy(dx: 14, dy: 14)
            let iconSize = icon.sizeThatFits(.unspecified)
            let titleW = max(0, inner.width - iconSize.width - 8)
            let tSize = title.sizeThatFits(ProposedViewSize(width: titleW, height: nil))
            let headerH = max(iconSize.height, tSize.height)
            icon.place(at: CGPoint(x: inner.minX, y: inner.minY + headerH / 2), anchor: .leading, proposal: ProposedViewSize(iconSize))
            title.place(
                at: CGPoint(x: inner.minX + iconSize.width + 8, y: inner.minY + headerH / 2),
                anchor: .leading,
                proposal: ProposedViewSize(width: titleW, height: tSize.height)
            )
            if hasDescription {
                let dSize = desc.sizeThatFits(ProposedViewSize(width: inner.width, height: nil))
                desc.place(
                    at: CGPoint(x: inner.minX, y: inner.minY + headerH + 4),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: max(0, inner.width), height: dSize.height)
                )
            } else {
                hide(desc)
            }
            let cSize = caption.sizeThatFits(ProposedViewSize(width: inner.width, height: nil))
            caption.place(
                at: CGPoint(x: inner.minX, y: inner.maxY),
                anchor: .bottomLeading,
                proposal: ProposedViewSize(width: max(0, inner.width), height: cSize.height)
            )
            var nextY = inner.maxY - cSize.height
            if size.w >= 4 {
                let bSize = bar.sizeThatFits(ProposedViewSize(width: inner.width, height: nil))
                bar.place(
                    at: CGPoint(x: inner.minX, y: nextY - 6),
                    anchor: .bottomLeading,
                    proposal: ProposedViewSize(width: max(0, inner.width), height: bSize.height)
                )
                nextY -= (6 + bSize.height + 4)
            } else {
                hide(bar)
            }
            let numSize = number.sizeThatFits(ProposedViewSize(width: inner.width, height: nil))
            number.place(
                at: CGPoint(x: inner.minX, y: nextY),
                anchor: .bottomLeading,
                proposal: ProposedViewSize(width: min(numSize.width, max(0, inner.width)), height: numSize.height)
            )
        }
    }
}

private struct CountdownUnifiedIcon: View {
    let systemName: String
    let size: HomeCardSize
    @Environment(\.homeCardInk) private var ink

    private var metrics: (diameter: CGFloat?, iconSize: CGFloat, hasBadge: Bool, visible: Bool) {
        if size.w == 1 && size.h == 1 { return (nil, 15, false, true) }
        if size.w == 1 { return (28, 14, true, true) }
        if size.h == 1 && size.w >= 4 { return (34, 16, true, true) }
        if size.h == 1 { return (nil, 14, false, size.w >= 3) }
        return (26, 13, true, true)
    }

    var body: some View {
        let m = metrics
        AppSymbol(systemName, size: m.iconSize)
            .foregroundStyle(ink.primary)
            .frame(width: m.diameter, height: m.diameter)
            .background(Circle().fill(ink.badgeBg).opacity(m.hasBadge ? 1 : 0))
            .opacity(m.visible ? 1 : 0)
            .accessibilityHidden(true)
    }
}

private struct CountdownHomeWidgetContent: View {
    let item: CountdownItem
    let size: HomeCardSize
    let now: Date
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        let phrase = CountdownWidgetText.phrase(item, now: now)
        let date = CountdownFormat.rowDate(for: item, now: now)
        let title = CountdownWidgetText.title(item)
        let is1x1 = size.w == 1 && size.h == 1
        let is1x2 = size.w == 1 && size.h >= 2
        let is4x1 = size.h == 1 && size.w >= 4
        let is2or3x1 = size.h == 1 && !is1x1 && !is4x1
        let isLarge = size.h >= 2 && size.w >= 2
        let wide = size.w >= 3
        let lines = CountdownFormat.dateLines(for: item, now: now)
        let largeDate = wide && !lines.0.isEmpty ? "\(lines.0) · \(lines.1)" : (lines.0.isEmpty ? date : lines.0)

        let titleSize: CGFloat = is1x2 ? 13 : (is4x1 ? 15 : (isLarge ? 16 : (wide ? 15 : 14)))
        let titleLines = is1x2 ? 3 : (is2or3x1 && !wide ? 2 : 1)
        let captionText = isLarge ? largeDate : date
        let captionSize: CGFloat = is1x2 ? 10 : (is4x1 || isLarge ? 12 : (wide ? 12 : 11))
        let numberBase: CGFloat = isLarge ? (wide ? 54 : 46) : ((is4x1 || (is2or3x1 && wide)) ? 34 : 30)
        let unitSize: CGFloat = isLarge ? 14 : (is4x1 ? 12 : 11)
        let showRowIcon = is2or3x1 && !wide
        let showRepeatIcon = is2or3x1 && item.isRepeating

        CountdownWidgetLayout(size: size, hasDescription: item.hasDescription) {
            CountdownUnifiedIcon(systemName: item.icon, size: size)
            CountdownWidgetTitle(text: title, size: titleSize, lines: titleLines)
                .homeWidgetSlot(!is1x1)
            CountdownWidgetCaption(text: item.descriptionText, dim: true, size: 12, lines: wide ? 2 : 1)
                .homeWidgetSlot(isLarge && item.hasDescription)
            CountdownWidgetProgressBar(progress: CountdownWidgetText.progress(item, now: now))
                .homeWidgetSlot(is4x1 || (isLarge && size.w >= 4))
            HStack(spacing: 0) {
                AppSymbol(item.icon, size: 10)
                    .foregroundStyle(ink.sub)
                    .frame(width: showRowIcon ? nil : 0, height: showRowIcon ? nil : 0)
                    .padding(.trailing, showRowIcon ? 4 : 0)
                    .clipped()
                    .opacity(showRowIcon ? 1 : 0)
                    .accessibilityHidden(true)
                CountdownWidgetCaption(text: captionText, size: captionSize)
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(ink.sub)
                    .frame(width: showRepeatIcon ? nil : 0, height: showRepeatIcon ? nil : 0)
                    .padding(.leading, showRepeatIcon ? 4 : 0)
                    .clipped()
                    .opacity(showRepeatIcon ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .homeWidgetSlot(!is1x1)
            CountdownWidgetNumber(phrase: phrase, base: numberBase, unitSize: unitSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Upcoming list

/// Trailing value of a list row: tabular number + small unit, or a "Today" pill when there is no unit.
private struct CountdownWidgetRowValue: View {
    let phrase: CountdownPhrase
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        if phrase.unit.isEmpty {
            Text(phrase.value)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ink.primary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().pixelFill(ink.badgeBg))
        } else {
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(phrase.value)
                    .font(.system(size: 16, weight: .bold).monospacedDigit())
                    .foregroundStyle(ink.primary)
                Text(phrase.unit)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ink.unit)
            }
            .lineLimit(1)
            .fixedSize()
        }
    }
}

/// One list row: title on the left, remaining value on the right. No color mark, no date.
private struct CountdownWidgetListRow: View {
    let item: CountdownItem
    let now: Date

    var body: some View {
        HStack(spacing: 10) {
            CountdownWidgetTitle(text: CountdownWidgetText.title(item), size: 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            CountdownWidgetRowValue(phrase: CountdownWidgetText.phrase(item, now: now, compact: true))
                .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CountdownWidgetListEmpty: View {
    let compact: Bool
    @Environment(\.homeCardInk) private var ink

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "timer")
                .font(.system(size: compact ? 18 : 24, weight: .semibold))
                .foregroundStyle(ink.sub)
            Text(compact ? String(localized: "None") : String(localized: "No upcoming countdowns"))
                .font(.system(size: compact ? 12 : 13, weight: .medium))
                .foregroundStyle(ink.sub)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(8)
    }
}

/// Upcoming countdowns (pinned first, then soonest), as many as fit the footprint. Own countdowns that are not
/// hidden, plus imported rows the user pinned (the Countdown tab's Pinned section).
struct CountdownListHomeWidget: View {
    let size: HomeCardSize
    let now: Date

    @Environment(\.homeWidgetData) private var data
    @EnvironmentObject private var countdownStore: CountdownStore

    private var upcoming: [CountdownItem] {
        homeUpcomingCountdowns(data: data, hidden: countdownStore.showHidden ? [] : countdownStore.hiddenIds, now: now)
    }

    var body: some View {
        HomeWidgetSurface(argb: CountdownPalette.orangeArgb) {
            CountdownListWidgetContent(upcoming: upcoming, size: size, now: now)
        }
    }
}

/// Rows of a minimum height, only as many whole rows as fit (the rest are not built at all, so nothing can
/// spill out). When more rows exist than fit, the shown rows are spread evenly over the full height.
private struct CountdownListRows: View {
    let items: [CountdownItem]
    let now: Date
    var minRowHeight: CGFloat = 26

    var body: some View {
        GeometryReader { geo in
            let fit = max(0, Int(geo.size.height / minRowHeight))
            let shown = Array(items.prefix(fit))
            let step = fit > 0 && items.count >= fit ? geo.size.height / CGFloat(fit) : minRowHeight
            VStack(spacing: 0) {
                ForEach(shown) { item in
                    CountdownWidgetListRow(item: item, now: now)
                        .frame(height: step)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .clipped()
    }
}

private struct CountdownListWidgetContent: View {
    let upcoming: [CountdownItem]
    let size: HomeCardSize
    let now: Date
    @Environment(\.homeCardInk) private var ink

    private var activeSlot: Int {
        if size.w == 1 && size.h == 1 { return 0 }
        if upcoming.isEmpty { return size.h == 1 ? 1 : 2 }
        if size.h == 1 && size.w >= 4 { return 3 }
        if size.h == 1 { return 4 }
        return 5
    }

    var body: some View {
        let active = activeSlot
        let shown = Array(upcoming.prefix(4))
        let rest = Array(upcoming.dropFirst().prefix(8))
        HomeWidgetSlotLayout(active: active) {
            // 0: 1×1 — the nearest countdown.
            Group {
                if let first = upcoming.first {
                    VStack(alignment: .leading, spacing: 0) {
                        CountdownWidgetTitle(text: CountdownWidgetText.title(first), size: 12, lines: 2)
                        Spacer(minLength: 0)
                        CountdownWidgetNumber(phrase: CountdownWidgetText.phrase(first, now: now), base: 30, unitSize: 11)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(10)
                } else {
                    CountdownWidgetListEmpty(compact: true)
                }
            }
            .homeWidgetSlot(active == 0)

            // 1: empty wide/short
            CountdownWidgetListEmpty(compact: false)
                .homeWidgetSlot(active == 1)

            // 2: empty tall
            CountdownWidgetListEmpty(compact: false)
                .homeWidgetSlot(active == 2)

            // 3: 4×1 — up to four cells side by side.
            HStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { i in
                    if i > 0 {
                        Rectangle()
                            .fill(i < shown.count ? ink.divider : Color.clear)
                            .frame(width: 0.5)
                    }
                    Group {
                        if i < shown.count {
                            let item = shown[i]
                            VStack(alignment: .leading, spacing: 0) {
                                CountdownWidgetTitle(text: CountdownWidgetText.title(item), size: 12)
                                Spacer(minLength: 0)
                                CountdownWidgetNumber(
                                    phrase: CountdownWidgetText.phrase(item, now: now, compact: true),
                                    base: 24, unitSize: 11
                                )
                            }
                        } else {
                            Color.clear
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .homeWidgetSlot(active == 3)

            // 4: 2×1 / 3×1 — two rows.
            CountdownListRows(items: Array(upcoming.prefix(2)), now: now)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .homeWidgetSlot(active == 4)

            // 5: 2×2 / 3×2 / 4×2 — the first countdown large, the rest as rows.
            Group {
                if size.w >= 4 {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 0) {
                            heroTitle
                            Spacer(minLength: 0)
                            heroNumber(base: 46)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        if !rest.isEmpty {
                            Rectangle().fill(ink.divider).frame(width: 0.5)
                            restRows
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        heroTitle
                        if rest.isEmpty {
                            Spacer(minLength: 0)
                            heroNumber(base: 48)
                        } else {
                            heroNumber(base: 38)
                            Rectangle().fill(ink.divider).frame(height: 0.5)
                                .padding(.top, 6)
                                .padding(.bottom, 2)
                            restRows
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .homeWidgetSlot(active == 5)
        }
    }

    @ViewBuilder private var heroTitle: some View {
        if let first = upcoming.first {
            CountdownWidgetTitle(text: CountdownWidgetText.title(first), size: 15)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
        }
    }

    @ViewBuilder private func heroNumber(base: CGFloat) -> some View {
        if let first = upcoming.first {
            CountdownWidgetNumber(phrase: CountdownWidgetText.phrase(first, now: now), base: base, unitSize: 14)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
        }
    }

    private var restRows: some View {
        CountdownListRows(items: Array(upcoming.dropFirst().prefix(8)), now: now)
    }
}

// MARK: - "Add to Reminders Home"

/// Adds a countdown to the Reminders home grid. A calendar event row is pinned into Countdowns first, so the
/// widget keeps working whatever its calendar filter or the 180-day horizon.
@MainActor
enum CountdownHomeWidgetAdd {
    static func request(itemId: String, eventId: String? = nil, countdowns: CountdownStore) {
        if let eventId {
            HomeWidgetBridge.requestAddEvent(eventId, countdowns: countdowns)
        } else {
            HomeWidgetBridge.requestAdd(HomeWidgetKind.countdown.id(itemId))
        }
    }
}

/// `hidden`: countdown ids left out (empty while hidden rows are shown). Pure, so the desktop export can run
/// it off the main thread.
private func homeUpcomingCountdowns(data: HomeWidgetData, hidden: Set<String>, now: Date) -> [CountdownItem] {
    let own = data.countdowns.filter { !hidden.contains($0.id) }
    let pinnedImported = data.imported.map(\.item).filter(\.pinned)
    return (own + pinnedImported).compactMap { item -> (CountdownItem, Date)? in
        guard !item.isEnded(now: now), let target = item.targetDate(now: now) else { return nil }
        return (item, target)
    }.sorted { a, b in
        if a.0.pinned != b.0.pinned { return a.0.pinned }
        return a.1 < b.1
    }.map(\.0)
}

/// Per-item desktop countdown cards from the previous export. Every store change re-exports, and projecting
/// all items on the main thread froze the app (~1 s with 286 items on a Mac, longer with 1000 on a phone);
/// an unchanged item keeps its card until its next projected state is due.
/// Used only on the desktop export queue (one export at a time).
final class DesktopCountdownCardCache: @unchecked Sendable {
    struct Entry {
        let item: CountdownItem
        let until: Date
        let locale: String
        let card: DesktopWidgetCard
    }

    var entries: [String: Entry] = [:]

    /// The cached card moved to `now`. A widget shows each state until the next one, so the card reads the
    /// same at `now` as it did when built while no later state has come due.
    static func advance(_ card: DesktopWidgetCard, to now: Date) -> DesktopWidgetCard? {
        guard card.states.count > 1, card.states[0].date <= now, now < card.states[1].date else { return nil }
        var moved = card
        moved.states[0].date = now
        return moved
    }
}

/// Pure on its inputs (no store access), so it runs on the desktop export queue, not the main thread.
/// `hidden`: countdown ids left out (empty while hidden rows are shown).
func makeDesktopCountdownCards(data: HomeWidgetData, hidden: Set<String>, dates: [Date], until: Date,
                               cache: DesktopCountdownCardCache? = nil) -> [DesktopWidgetCard] {
    guard let now = dates.first else { return [] }
    let own = data.countdowns.filter { !hidden.contains($0.id) }
    var seen = Set<String>()
    let items = (own + data.imported.map(\.item)).filter { seen.insert($0.id).inserted }
    let locale = Locale.current.identifier
    let calendar = Calendar.current
    var fresh: [String: DesktopCountdownCardCache.Entry] = [:]
    var cards = items.map { item -> DesktopWidgetCard in
        if let hit = cache?.entries[item.id], hit.item == item, hit.until == until,
           hit.locale == locale, let moved = DesktopCountdownCardCache.advance(hit.card, to: now) {
            fresh[item.id] = hit
            return moved
        }
        var boundaries: [Date] = []
        var targetDays = Set<Date>()
        var cursor = now
        var expires = until
        // Use RepeatEngine through CountdownItem; do not derive repeats in the extension.
        for index in 0..<512 {
            guard let target = item.targetDate(now: cursor), target < until else { break }
            let after = target.addingTimeInterval(0.01)
            guard after > cursor else { break }
            boundaries.append(after)
            targetDays.insert(calendar.startOfDay(for: target))
            cursor = after
            if index == 511 { expires = after }
        }
        // Away from a target's own day every phrase is a whole number of days, so midnights are enough;
        // the quarter-hour projections (hours / minutes left) are kept only on target days. This cut each
        // card from ~100 states to ~8.
        boundaries += dates.filter { date in
            let day = calendar.startOfDay(for: date)
            return date == now || day == date || targetDays.contains(day)
        }
        let states = Array(Set(boundaries)).sorted().filter { $0 < expires }.map { date -> DesktopWidgetState in
            let phrase = CountdownWidgetText.phrase(item, now: date)
            return DesktopWidgetState(date: date, status: item.isEnded(now: date) ? "countdown.ended" : "countdown.active",
                                      title: CountdownWidgetText.title(item), subtitle: item.descriptionText,
                                      value: phrase.value, unit: phrase.unit,
                                      progress: CountdownWidgetText.progress(item, now: date, cache: data.memo), end: item.displayDate(now: date),
                                      dateText: CountdownFormat.rowDate(for: item, now: date), isRepeating: item.isRepeating)
        }
        var card = DesktopWidgetProjection.card(kind: .countdown, id: HomeWidgetKind.countdown.id(item.id),
                                               title: CountdownWidgetText.title(item), symbol: SubjectIcon.sfSymbol(item.icon),
                                               argb: item.resolvedArgb,
                                               coverPath: item.imagePath, states: states)
        card.validUntil = expires
        fresh[item.id] = DesktopCountdownCardCache.Entry(item: item, until: until, locale: locale, card: card)
        return card
    }
    cache?.entries = fresh
    // The list re-sorted every countdown at each of ~100 projected dates. Its rows only change at midnight,
    // on a shown item's own day (hours / minutes left) and when a shown item ends.
    var listDays = Set<Date>()
    var listBoundaries: [Date] = []
    for item in homeUpcomingCountdowns(data: data, hidden: hidden, now: now).prefix(24) {
        guard let target = item.targetDate(now: now), target < until else { continue }
        listDays.insert(calendar.startOfDay(for: target))
        listBoundaries.append(target.addingTimeInterval(0.01))
    }
    let listDates = Array(Set(dates.filter { date in
        let day = calendar.startOfDay(for: date)
        return date == now || day == date || listDays.contains(day)
    } + listBoundaries)).sorted()
    let states = listDates.map { date -> DesktopWidgetState in
        let upcoming = homeUpcomingCountdowns(data: data, hidden: hidden, now: date)
        return DesktopWidgetState(date: date, status: upcoming.isEmpty ? "empty" : "countdownList.ready",
                                  title: String(localized: "Countdowns"), value: String(upcoming.count),
                                  rows: upcoming.prefix(24).map { item in
            let phrase = CountdownWidgetText.phrase(item, now: date, compact: true)
            return DesktopWidgetRow(id: HomeWidgetKind.countdown.id(item.id), title: CountdownWidgetText.title(item),
                                    symbol: SubjectIcon.sfSymbol(item.icon), argb: item.resolvedArgb, end: item.targetDate(now: date),
                                    value: phrase.value, unit: phrase.unit,
                                    progress: CountdownWidgetText.progress(item, now: date, cache: data.memo),
                                    dateText: CountdownFormat.rowDate(for: item, now: date), isPinned: item.pinned,
                                    isRepeating: item.isRepeating)
        })
    }
    cards.append(DesktopWidgetProjection.card(kind: .countdownList, title: String(localized: "Countdowns"),
                                              symbol: "calendar.badge.clock", argb: CountdownPalette.orangeArgb, states: states))
    return cards
}

/// Menu / toolbar button: "Add to Reminders Home".
struct CountdownAddToHomeButton: View {
    let itemId: String
    var eventId: String? = nil
    @EnvironmentObject private var countdownStore: CountdownStore

    var body: some View {
        Button {
            CountdownHomeWidgetAdd.request(itemId: itemId, eventId: eventId, countdowns: countdownStore)
        } label: {
            Label(HomeWidgetStrings.addToHome, systemImage: HomeWidgetStrings.addToHomeSymbol)
        }
    }
}
