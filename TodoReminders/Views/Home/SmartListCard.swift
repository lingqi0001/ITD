import SwiftUI

/// Apple Reminders style smart list tile: colored icon top-left, count top-right, title below.
struct SmartListCard: View {
    let kind: SmartListKind
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    SmartListIcon(kind: kind)
                    Spacer(minLength: 4)
                    if kind.showsCount {
                        Text(count, format: .number)
                            .font(.system(.title, design: .rounded, weight: .bold))
                            .foregroundStyle(.primary)
                            .contentTransition(.numericText())
                            .lineLimit(1)
                    }
                }
                Text(kind.title)
                    .font(.system(.body, design: .rounded, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(kind.title))
        .accessibilityValue(kind.showsCount ? Text(count, format: .number) : Text(verbatim: ""))
        .accessibilityAddTraits(.isButton)
    }
}

/// Colored circle with a white glyph. Today shows the current day number inside the calendar glyph.
struct SmartListIcon: View {
    let kind: SmartListKind

    var body: some View {
        ZStack {
            Circle().fill(kind.tint)
            if kind == .today {
                TimelineView(.everyMinute) { context in
                    ZStack {
                        Image(systemName: "calendar")
                            .font(.system(size: 16, weight: .semibold))
                        Text(verbatim: "\(Calendar.current.component(.day, from: context.date))")
                            .font(.system(size: 8, weight: .heavy, design: .rounded))
                            .offset(y: 2.5)
                    }
                }
            } else {
                Image(systemName: kind.systemImage)
                    .font(.system(size: 15, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
        .frame(width: 32, height: 32)
    }
}

#Preview {
    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
        ForEach(SmartListKind.allCases) { kind in
            SmartListCard(kind: kind, count: 3) {}
        }
    }
    .padding()
    .background(Color(.systemGroupedBackground))
}
