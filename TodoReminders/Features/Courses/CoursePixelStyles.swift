import SwiftUI

// Course-specific pixel presentation. Scheduling, recurrence, conflict detection, mutations
// and the native week pager remain in the existing course views and model/store code.

struct CourseWeekTitle: View {
    let week: Int
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    var body: some View {
        if isPixel {
            PixelChromeText(String(localized: "Week \(week)"), color: px.ink, rows: 14, cell: 1.5)
                .transaction { $0.animation = nil }
        } else {
            Text("Week \(week)").font(.title2.bold()).contentTransition(.numericText())
        }
    }
}

struct CourseControlButtonStyle: PrimitiveButtonStyle {
    var selected: Bool = false
    var padded: Bool = false
    var nativeBorderless: Bool = false
    @Environment(\.isPixel) private var isPixel
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if isPixel {
            Button(configuration).buttonStyle(PixelButtonStyle(tone: selected ? .accent : .panel, padded: padded))
        } else if nativeBorderless {
            Button(configuration).buttonStyle(.borderless)
        } else { Button(configuration).buttonStyle(.plain) }
    }
}

/// Same neutral fill as the week arrows, with a rectangular text-button silhouette.
struct CourseWeekReturnButtonStyle: PrimitiveButtonStyle {
    @Environment(\.isPixel) private var isPixel
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if isPixel {
            Button(configuration)
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .buttonStyle(PixelButtonStyle(tone: .panel, padded: false))
        } else {
            Button(configuration)
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.secondary.opacity(0.12)))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .buttonStyle(.plain)
        }
    }
}

/// Localized titles stay smooth and readable while the selection block moves on the grid.
struct CourseSegmentedPicker<Selection: Hashable>: View {
    let title: LocalizedStringKey
    let options: [(id: Selection, title: LocalizedStringKey)]
    @Binding var selection: Selection
    @Environment(\.isPixel) private var isPixel
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @PixelTheme private var px

    init(_ title: LocalizedStringKey, options: [(Selection, LocalizedStringKey)], selection: Binding<Selection>) {
        self.title = title
        self.options = options.map { (id: $0.0, title: $0.1) }
        self._selection = selection
    }

    var body: some View {
        if isPixel {
            let index = options.firstIndex { $0.id == selection }
            ZStack {
                PixelSelectionBackdrop(pos: Double(index ?? 0), count: options.count, showsBlock: index != nil, sunken: true)
                    .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.9), value: index)
                HStack(spacing: 0) {
                    ForEach(options.indices, id: \.self) { i in
                        Button { selection = options[i].id } label: {
                            Text(options[i].title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(i == index ? px.onAccent : px.ink)
                                .lineLimit(2)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(i == index ? .isSelected : [])
                    }
                }
                .padding(4)
            }
            .frame(height: 44)
            .opacity(enabled ? 1 : 0.45)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(title))
        } else {
            Picker(title, selection: $selection) {
                ForEach(options.indices, id: \.self) { i in Text(options[i].title).tag(options[i].id) }
            }
            .pickerStyle(.segmented)
        }
    }
}

struct CoursePixelStepper: View {
    let title: LocalizedStringKey
    let valueText: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack(spacing: 12) {
            LabeledContent(title) { Text(valueText).monospacedDigit() }
            HStack(spacing: 8) {
                Button {
                    guard value > range.lowerBound else { return }
                    value = max(range.lowerBound, min(value - 1, range.upperBound))
                } label: {
                    PixelSymbol("minus", rows: 7, cell: 1.5).frame(width: 32, height: 30)
                }
                .buttonStyle(CourseControlButtonStyle())
                .disabled(value <= range.lowerBound)
                .accessibilityLabel(Text("Decrease"))
                .accessibilityHint(Text(title))
                Button {
                    guard value < range.upperBound else { return }
                    value = min(range.upperBound, max(value + 1, range.lowerBound))
                } label: {
                    PixelIcon(grid: PixelIconGrids.plus, cell: 1.5).frame(width: 32, height: 30)
                }
                .buttonStyle(CourseControlButtonStyle())
                .disabled(value >= range.upperBound)
                .accessibilityLabel(Text("Increase"))
                .accessibilityHint(Text(title))
            }
            .frame(minHeight: 44)
        }
    }
}

struct CoursePeriodLabel: View {
    let number: Int
    let time: String
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    var body: some View {
        VStack(spacing: 2) {
            if isPixel { PixelDigits(String(number), color: px.ink, cell: 1.5) }
            else { Text(verbatim: "\(number)").font(.system(size: 13, weight: .semibold)) }
            Text(time).font(.system(size: 9)).monospacedDigit()
                .foregroundStyle(isPixel ? px.inkDim : .secondary)
        }
    }
}

struct CourseTimetablePanel: View {
    var cornerRadius: CGFloat = 10
    @Environment(\.isPixel) private var isPixel
    var body: some View {
        if isPixel { PixelPanelBackground(style: .raised, shadow: false) }
        else { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color.secondary.opacity(0.06)) }
    }
}

struct CourseTimetableRule: View {
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    var body: some View {
        if isPixel { PixelDottedRule(color: px.inkDim.opacity(0.35)) }
        else { Rectangle().fill(Color.secondary.opacity(0.15)).frame(height: 0.5) }
    }
}

struct CourseTimetableSelection: View {
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    var body: some View {
        if isPixel {
            PixelNotchedRect(cell: 2).fill(px.accent.opacity(0.25))
                .overlay(PixelBorderOverlay(color: px.accent))
                .transaction { $0.animation = nil }
        } else { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor.opacity(0.3)) }
    }
}

struct CourseTimetableBlockBackground: View {
    let color: Color
    let isEvent: Bool
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    var body: some View {
        if isPixel {
            PixelPanelBackground(style: .raised, fill: isEvent ? px.panelShade : color, shadow: false)
        } else {
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.opacity(isEvent ? 0.14 : 0.85))
        }
    }
}

struct CourseMarkerBackground: View {
    let color: Color
    var cornerRadius: CGFloat = 12
    @Environment(\.isPixel) private var isPixel
    var body: some View {
        if isPixel { PixelPanelBackground(style: .raised, fill: color, shadow: false) }
        else { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(color) }
    }
}

/// Keep the existing subject-symbol provider; only its surrounding surface changes.
struct CourseIconOption<Icon: View>: View {
    let selected: Bool
    let tint: Color
    @ViewBuilder var icon: () -> Icon
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    var body: some View {
        let nativeInk: Color = HomeCardPalette.luma(of: tint) > 0.72 ? HomeCardPalette.darkInk : .white
        icon()
            .foregroundStyle(selected ? (isPixel ? tint.pixelOn : nativeInk) : (isPixel ? px.inkDim : Color(.secondaryLabel)))
            .frame(width: 40, height: 40)
            .background {
                if isPixel { PixelPanelBackground(style: selected ? .accent : .raised, fill: selected ? tint : nil, shadow: false) }
                else { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? tint : Color(.secondarySystemFill)) }
            }
            .padding(2)
            .overlay {
                if selected {
                    if isPixel { PixelBorderOverlay(color: px.accent) }
                    else { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(.systemGray3), lineWidth: 2.5) }
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
    }
}

private struct CoursePixelListRow: ViewModifier {
    @Environment(\.isPixel) private var isPixel
    @ViewBuilder func body(content: Content) -> some View {
        if isPixel {
            content.listRowBackground(PixelPanelBackground(style: .raised, shadow: false))
                .listPixelRowRule(inset: 12)
        } else { content }
    }
}

private struct CourseTimetableTag: ViewModifier {
    let fill: Color
    @Environment(\.isPixel) private var isPixel
    @ViewBuilder func body(content: Content) -> some View {
        if isPixel { content.pixelChip(fill: fill) }
        else { content.background(RoundedRectangle(cornerRadius: 3).fill(fill)) }
    }
}

private struct CourseTodayHeader: ViewModifier {
    let isToday: Bool
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    func body(content: Content) -> some View {
        content.background {
            if isPixel && isToday {
                PixelNotchedRect(cell: 2).fill(px.accent.opacity(0.15)).padding(.horizontal, 2)
            }
        }
    }
}

extension View {
    func coursePixelListRow() -> some View { modifier(CoursePixelListRow()) }
    func courseTimetableTag(fill: Color) -> some View { modifier(CourseTimetableTag(fill: fill)) }
    func courseTodayHeader(_ isToday: Bool) -> some View { modifier(CourseTodayHeader(isToday: isToday)) }
}
