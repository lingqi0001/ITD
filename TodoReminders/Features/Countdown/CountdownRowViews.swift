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
    var valueSize: CGFloat = 22
    var unitSize: CGFloat = 12

    private var scaledValueSize: CGFloat {
        let len = phrase.value.count
        let factor: CGFloat = len <= 2 ? 1 : len == 3 ? 0.88 : len == 4 ? 0.76 : 0.65
        return valueSize * factor
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(phrase.value)
                .font(.system(size: scaledValueSize, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(onPhoto ? Color.white : Color.primary)
                .shadow(color: onPhoto ? Color.black.opacity(0.42) : Color.clear, radius: 6, x: 0, y: 2)
                .lineLimit(1)
                .fixedSize()
            if !phrase.unit.isEmpty {
                Text(phrase.unit)
                    .font(.system(size: unitSize, weight: .semibold))
                    .foregroundStyle(onPhoto ? Color.white.opacity(0.92) : Color.secondary)
                    .shadow(color: onPhoto ? Color.black.opacity(0.36) : Color.clear, radius: 4, x: 0, y: 1)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

/// One countdown row: badge, title, optional description, date (+ repeat / bell marks), remaining value.
/// Below `expandedThreshold` (160 pt) the text sits beside the badge in one compact row; at or above it
/// the badge and number anchor to the top corners while the title, description and date expand full-width at the bottom.
struct CountdownItemRow: View {
    let item: CountdownItem
    let now: Date
    /// Forces a height (grid rows share the tallest cell's height; edit mode sets a row's own height).
    var height: CGFloat? = nil

    static func height(for item: CountdownItem) -> CGFloat { item.hasDescription ? 92 : 68 }
    /// Height at which the row switches from compact inline layout to full-width bottom-anchored typography.
    static let expandedThreshold: CGFloat = 160
    /// Tallest a row can be made in edit mode.
    static let maxHeight: CGFloat = 300

    private var effectiveHeight: CGFloat {
        height ?? Self.height(for: item)
    }

    private var isExpanded: Bool {
        effectiveHeight >= Self.expandedThreshold
    }

    private var compactGrow: CGFloat {
        guard !isExpanded else { return 0 }
        let natural = Self.height(for: item)
        return min(1, max(0, (effectiveHeight - natural) / (Self.expandedThreshold - natural)))
    }

    private var extra: CGFloat {
        guard isExpanded else { return 0 }
        return min(1, max(0, (effectiveHeight - Self.expandedThreshold) / (Self.maxHeight - Self.expandedThreshold)))
    }

    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            PixelCountdownRowContent(item: item, now: now, onPhoto: CountdownCoverStore.url(for: item.imagePath) != nil)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(height: effectiveHeight)
                .accessibilityElement(children: .combine)
        } else {
            glassRow
                .animation(.spring(response: 0.28, dampingFraction: 0.86), value: isExpanded)
        }
    }

    @ViewBuilder
    private var glassRow: some View {
        let onPhoto = CountdownCoverStore.url(for: item.imagePath) != nil
        let h = effectiveHeight
        if isExpanded {
            let ex = extra
            let padY = 14 + 4 * ex
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    CountdownBadgeView(color: item.badgeColor, systemName: item.icon)
                    Spacer(minLength: 12)
                    CountdownRemainingView(
                        phrase: CountdownFormat.rowPhrase(for: item, now: now),
                        onPhoto: onPhoto,
                        valueSize: 34 + 10 * ex,
                        unitSize: 13 + 1.5 * ex
                    )
                }
                Spacer(minLength: 8)
                expandedDetails(onPhoto: onPhoto, height: h, extra: ex)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, padY)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: h)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        } else {
            let cg = compactGrow
            HStack(alignment: .center, spacing: 0) {
                CountdownBadgeView(color: item.badgeColor, systemName: item.icon)
                    .padding(.trailing, 12)
                compactDetails(onPhoto: onPhoto, grow: cg)
                Spacer(minLength: 8)
                CountdownRemainingView(
                    phrase: CountdownFormat.rowPhrase(for: item, now: now),
                    onPhoto: onPhoto,
                    valueSize: 22 + 4 * cg,
                    unitSize: 12 + 1 * cg
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: h)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
    }

    private func compactDetails(onPhoto: Bool, grow cg: CGFloat) -> some View {
        let titleColor = onPhoto ? Color.white : Color.primary
        let subColor = onPhoto ? Color.white.opacity(0.88) : Color.secondary
        return VStack(alignment: .leading, spacing: 3) {
            Text(item.title)
                .font(.system(size: 17 + 2 * cg, weight: cg > 0.1 ? .semibold : .medium))
                .foregroundStyle(titleColor)
                .shadow(color: onPhoto ? Color.black.opacity(0.32) : Color.clear, radius: 4, x: 0, y: 1)
                .lineLimit(cg > 0.4 ? 2 : 1)
            if item.hasDescription {
                Text(item.descriptionText)
                    .font(.system(size: 13))
                    .foregroundStyle(onPhoto ? Color.white.opacity(0.8) : Color.secondary.opacity(0.85))
                    .lineLimit(1)
            }
            metaRow(size: 13.5, weight: .medium, color: subColor, onPhoto: onPhoto)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Separators start under the title, like Android (row inset 16 + badge 32 + gap 12).
        .alignmentGuide(.listRowSeparatorLeading) { d in d[.leading] }
    }

    private func expandedDetails(onPhoto: Bool, height h: CGFloat, extra ex: CGFloat) -> some View {
        let titleColor = onPhoto ? Color.white : Color.primary
        let subColor = onPhoto ? Color.white.opacity(0.92) : Color.secondary.opacity(0.95)
        let gap = round(4 + 2 * ex)
        let descLines = h >= 220 ? 2 : 1
        return VStack(alignment: .leading, spacing: gap) {
            Text(item.title)
                .font(.system(size: 24 + 6 * ex, weight: .bold))
                .foregroundStyle(titleColor)
                .shadow(color: onPhoto ? Color.black.opacity(0.36) : Color.clear, radius: 6, x: 0, y: 2)
                .lineLimit(2)
                .minimumScaleFactor(0.84)
                .padding(.bottom, -1)
            if item.hasDescription {
                Text(item.descriptionText)
                    .font(.system(size: 14 + 0.5 * ex))
                    .foregroundStyle(onPhoto ? Color.white.opacity(0.86) : Color.secondary)
                    .shadow(color: onPhoto ? Color.black.opacity(0.32) : Color.clear, radius: 4, x: 0, y: 1)
                    .lineLimit(descLines)
            }
            metaRow(size: 14 + 0.5 * ex, weight: .semibold, color: subColor, onPhoto: onPhoto)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metaRow(size: CGFloat, weight: Font.Weight, color: Color, onPhoto: Bool) -> some View {
        HStack(spacing: 6) {
            Text(CountdownFormat.rowDate(for: item, now: now))
                .font(.system(size: size, weight: weight))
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
        .foregroundStyle(color)
        .shadow(color: onPhoto ? Color.black.opacity(0.32) : Color.clear, radius: 4, x: 0, y: 1)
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
