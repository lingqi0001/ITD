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
    /// Tall rows show the number big, like a card.
    var large: Bool = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(phrase.value)
                .font(large ? .system(size: 44, weight: .heavy) : .title2.weight(.heavy))
                .foregroundStyle(onPhoto ? Color.white : Color.primary)
                .shadow(color: onPhoto ? Color.black.opacity(0.45) : Color.clear, radius: 3, x: 0, y: 1)
                .lineLimit(1)
                .fixedSize()
            if !phrase.unit.isEmpty {
                Text(phrase.unit)
                    .font(.system(size: large ? 15 : 12, weight: .semibold))
                    .foregroundStyle(onPhoto ? Color.white.opacity(0.9) : Color.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .offset(y: large ? -6 : -3)
            }
        }
    }
}

/// One countdown row: badge, title, date (+ repeat / bell marks), optional description, remaining value.
/// Height is 68 pt, or 92 pt with a description (Android CountdownRow).
struct CountdownItemRow: View {
    let item: CountdownItem
    let now: Date
    /// Forces a height (grid rows share the tallest cell's height).
    var height: CGFloat? = nil

    static func height(for item: CountdownItem) -> CGFloat { item.hasDescription ? 92 : 68 }

    /// A row made taller than it needs turns into a card: details on top, the number big at the bottom.
    private var expanded: Bool { (height ?? 0) > Self.height(for: item) + 20 }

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
        return Group {
            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 0) {
                        CountdownBadgeView(color: item.badgeColor, systemName: item.icon)
                            .padding(.trailing, 12)
                        details(onPhoto: onPhoto)
                        Spacer(minLength: 0)
                    }
                    Spacer(minLength: 0)
                    HStack {
                        Spacer(minLength: 0)
                        CountdownRemainingView(phrase: CountdownFormat.rowPhrase(for: item, now: now), onPhoto: onPhoto, large: true)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            } else {
                HStack(spacing: 0) {
                    CountdownBadgeView(color: item.badgeColor, systemName: item.icon)
                        .padding(.trailing, 12)
                    details(onPhoto: onPhoto)
                    Spacer(minLength: 8)
                    CountdownRemainingView(phrase: CountdownFormat.rowPhrase(for: item, now: now), onPhoto: onPhoto)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height ?? Self.height(for: item))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func details(onPhoto: Bool) -> some View {
        let titleColor = onPhoto ? Color.white : Color.primary
        let subColor = onPhoto ? Color.white.opacity(0.82) : Color.secondary
        return VStack(alignment: .leading, spacing: 1) {
            Text(item.title)
                .font(.body)
                .foregroundStyle(titleColor)
                .lineLimit(1)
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
            if item.hasDescription {
                Text(item.descriptionText)
                    .font(.system(size: 13))
                    .foregroundStyle(onPhoto ? Color.white.opacity(0.7) : Color.secondary.opacity(0.8))
                    .lineLimit(1)
            }
        }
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
