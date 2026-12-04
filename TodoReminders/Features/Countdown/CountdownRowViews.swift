import SwiftUI

/// White SF Symbol on a 32 pt colored circle (Android CountdownBadge).
struct CountdownBadgeView: View {
    let color: Color
    let systemName: String

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(width: 32, height: 32)
            .background(Circle().fill(color))
            .accessibilityHidden(true)
    }
}

/// Big number with its unit underneath ("12" / "days"), trailing edge of a countdown row.
struct CountdownRemainingView: View {
    let phrase: CountdownPhrase
    var onPhoto: Bool = false
    /// 0 = a normal row, 1 = the tallest row: the number grows smoothly in between.
    var growth: CGFloat = 0

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(phrase.value)
                .font(.system(size: 22 + 34 * growth, weight: .heavy))
                .foregroundStyle(onPhoto ? Color.white : Color.primary)
                .shadow(color: onPhoto ? Color.black.opacity(0.45) : Color.clear, radius: 3, x: 0, y: 1)
                .lineLimit(1)
                .fixedSize()
            if !phrase.unit.isEmpty {
                Text(phrase.unit)
                    .font(.system(size: 12 + 4 * growth, weight: .semibold))
                    .foregroundStyle(onPhoto ? Color.white.opacity(0.9) : Color.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .offset(y: -3 - 5 * growth)
            }
        }
    }
}

/// Places the details block and the number of a countdown row. At growth 0 both sit centred on one line;
/// as the row grows the details glide to the top and the number to the bottom-right, so a resize never
/// switches layouts (Android-style smooth card growth).
private struct CountdownRowLayout: Layout {
    var growth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 320, height: proposal.height ?? 68)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let number = subviews[1].sizeThatFits(.unspecified)
        // The details take what the number leaves on the line; once the number drops to its own line
        // (growth near 1) they may use the whole width.
        let reserve = (number.width + 8) * (1 - growth)
        let detailsWidth = max(0, bounds.width - reserve)
        let details = subviews[0].sizeThatFits(ProposedViewSize(width: detailsWidth, height: nil))
        func lerp(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * growth }
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: lerp(bounds.midY - details.height / 2, bounds.minY)),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: detailsWidth, height: details.height)
        )
        subviews[1].place(
            at: CGPoint(x: bounds.maxX, y: lerp(bounds.midY - number.height / 2, bounds.maxY - number.height)),
            anchor: .topTrailing,
            proposal: ProposedViewSize(number)
        )
    }
}

/// One countdown row: badge, title, optional description, date (+ repeat / bell marks), remaining value.
/// Height is 68 pt, or 92 pt with a description (Android CountdownRow); edit mode can make it taller.
struct CountdownItemRow: View {
    let item: CountdownItem
    let now: Date
    /// Forces a height (grid rows share the tallest cell's height; edit mode sets a row's own height).
    var height: CGFloat? = nil

    static func height(for item: CountdownItem) -> CGFloat { item.hasDescription ? 92 : 68 }
    /// Tallest a row can be made in edit mode.
    static let maxHeight: CGFloat = 300

    /// 0 at the natural height, 1 at `maxHeight`: drives the title / number size and their positions.
    private var growth: CGFloat {
        let natural = Self.height(for: item)
        guard let height, height > natural else { return 0 }
        return min(1, (height - natural) / (Self.maxHeight - natural))
    }

    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            PixelCountdownRowContent(item: item, now: now, onPhoto: CountdownCoverStore.url(for: item.imagePath) != nil)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(height: height ?? Self.height(for: item))
                .accessibilityElement(children: .combine)
        } else {
            glassRow
        }
    }

    private var glassRow: some View {
        let onPhoto = CountdownCoverStore.url(for: item.imagePath) != nil
        let g = growth
        return CountdownRowLayout(growth: g) {
            HStack(alignment: g > 0 ? .top : .center, spacing: 0) {
                CountdownBadgeView(color: item.badgeColor, systemName: item.icon)
                    .padding(.trailing, 12)
                details(onPhoto: onPhoto, growth: g)
            }
            CountdownRemainingView(phrase: CountdownFormat.rowPhrase(for: item, now: now), onPhoto: onPhoto, growth: g)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10 + 4 * g)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height ?? Self.height(for: item))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func details(onPhoto: Bool, growth g: CGFloat) -> some View {
        let titleColor = onPhoto ? Color.white : Color.primary
        let subColor = onPhoto ? Color.white.opacity(0.82) : Color.secondary
        return VStack(alignment: .leading, spacing: 1 + 3 * g) {
            // Only the title grows with the row; description and date keep their size.
            Text(item.title)
                .font(.system(size: 17 + 11 * g, weight: g > 0.05 ? .semibold : .regular))
                .foregroundStyle(titleColor)
                .lineLimit(g > 0.5 ? 2 : 1)
            if item.hasDescription {
                Text(item.descriptionText)
                    .font(.system(size: 13))
                    .foregroundStyle(onPhoto ? Color.white.opacity(0.7) : Color.secondary.opacity(0.8))
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                Text(CountdownFormat.rowDate(for: item, now: now))
                    .font(.system(size: 14))
                    .lineLimit(1)
                if item.isRepeating {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                if item.hasEarlyReminder {
                    Image(systemName: "bell")
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .foregroundStyle(subColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Separators start under the title, like Android (row inset 16 + badge 32 + gap 12).
        .alignmentGuide(.listRowSeparatorLeading) { d in d[.leading] }
    }
}

/// Row background: the cover photo under an even 40 % black scrim, or the card color.
struct CountdownRowBackground: View {
    let item: CountdownItem
    let ended: Bool

    var body: some View {
        let cover = CountdownCoverStore.image(for: item.imagePath, maxPixel: 500)
        if let cover {
            Color.clear
                .overlay {
                    Image(uiImage: cover)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .opacity(ended ? 0.7 : 1)
                }
                .overlay { Color.black.opacity(0.40) }
                .clipped()
        } else {
            CountdownPalette.rowBackground
        }
    }
}

#Preview("Rows") {
    let now = Date()
    var trip = Reminder(title: "Trip to Kyoto")
    trip.dateEnabled = true
    trip.dueAt = Calendar.current.date(byAdding: .day, value: 12, to: now)
    var birthday = Reminder(title: "Mom's Birthday")
    birthday.dateEnabled = true
    birthday.timeEnabled = true
    birthday.dueAt = now.addingTimeInterval(3 * 3600)
    var rule = ReminderRepeatRule()
    rule.preset = .yearly
    birthday.repeatRule = rule
    var since = Reminder(title: "Started running")
    since.dateEnabled = true
    since.dueAt = Calendar.current.date(byAdding: .day, value: -40, to: now)
    let items = [
        CountdownItem(reminder: trip, descriptionText: "Pack light", pinned: true, icon: "airplane"),
        CountdownItem(reminder: birthday, icon: "birthday.cake.fill", colorArgb: 0xFFFF5C7C),
        CountdownItem(reminder: since, icon: "figure.run"),
    ]
    return List {
        ForEach(items) { item in
            CountdownItemRow(item: item, now: now)
                .listRowInsets(EdgeInsets())
                .listRowBackground(CountdownRowBackground(item: item, ended: item.isEnded(now: now)))
        }
    }
}
