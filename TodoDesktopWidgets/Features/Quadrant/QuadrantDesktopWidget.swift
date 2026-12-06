import AppIntents
import SwiftUI
import WidgetKit

struct QuadrantDesktopIntent: DesktopSelectionIntent {
    static var title: LocalizedStringResource = "Matrix"
    static var desktopKind: DesktopWidgetKind { .quadrant }
    var selectedCardID: String? { nil }
}

struct QuadrantDesktopWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: DesktopWidgetKind.quadrant.widgetKind,
                               intent: QuadrantDesktopIntent.self,
                               provider: DesktopWidgetProvider<QuadrantDesktopIntent>()) { entry in
            DesktopWidgetSurface(entry: entry) { QuadrantDesktopContent(entry: entry) }
        }
        .configurationDisplayName("Matrix")
        .description("Your reminders sorted into the four quadrants.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        // The 2×2 grid's dividers run edge to edge; each cell pads its own content.
        .contentMarginsDisabled()
    }
}

/// Quadrant titles and accents; must match the app's Quadrant enum (QuadrantModels.swift).
enum QuadrantDesktopStyle {
    static func accent(_ index: Int) -> UInt32 {
        [0xFFE85F5C, 0xFF5C80E8, 0xFFE7A343, 0xFF76A57D][min(max(index, 0), 3)]
    }

    /// Slightly deeper than the accent, so the titles stay readable on the white sheet.
    static func titleColor(_ index: Int) -> Color {
        [Color(red: 0.80, green: 0.27, blue: 0.25), Color(red: 0.30, green: 0.42, blue: 0.80),
         Color(red: 0.76, green: 0.50, blue: 0.10), Color(red: 0.30, green: 0.54, blue: 0.36)][min(max(index, 0), 3)]
    }

    static func title(_ index: Int) -> String {
        switch index {
        case 0: String(localized: "Important & Urgent")
        case 1: String(localized: "Important, Not Urgent")
        case 2: String(localized: "Urgent, Not Important")
        default: String(localized: "Not Important or Urgent")
        }
    }
}

/// A 2×2 matrix in every size: quadrant title on top of each cell, then as many item titles as fit.
struct QuadrantDesktopContent: View {
    let entry: DesktopWidgetEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.desktopWidgetInk) private var ink

    private var rows: [DesktopWidgetRow] { entry.state?.rows ?? [] }

    private var titleFont: CGFloat { family == .systemLarge ? 14 : 11 }
    private var itemFont: CGFloat { family == .systemLarge ? 13.5 : 11 }
    private var padding: CGFloat { family == .systemLarge ? 16 : 11 }

    var body: some View {
        GeometryReader { geometry in
            let cell = CGSize(width: geometry.size.width / 2, height: geometry.size.height / 2)
            ZStack {
                VStack(spacing: 0) {
                    HStack(spacing: 0) { quadrantCell(0, size: cell); quadrantCell(1, size: cell) }
                    HStack(spacing: 0) { quadrantCell(2, size: cell); quadrantCell(3, size: cell) }
                }
                Rectangle().fill(ink.primary.opacity(0.08)).frame(width: 0.5)
                Rectangle().fill(ink.primary.opacity(0.08)).frame(height: 0.5)
            }
        }
    }

    private func quadrantCell(_ index: Int, size: CGSize) -> some View {
        let items = rows.filter { ($0.stage ?? 3) == index }
        let titleHeight = ceil(titleFont * 1.3)
        let titleGap: CGFloat = family == .systemLarge ? 8 : 5
        let rowHeight = ceil(itemFont * 1.55)
        let available = size.height - padding * 2 - titleHeight - titleGap
        let fit = max(Int((available / rowHeight).rounded(.down)), 0)
        return VStack(alignment: .leading, spacing: titleGap) {
            Text(QuadrantDesktopStyle.title(index))
                .font(.system(size: titleFont, weight: .semibold))
                .foregroundStyle(QuadrantDesktopStyle.titleColor(index))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(height: titleHeight)
                .widgetAccentable()
            VStack(alignment: .leading, spacing: 0) {
                if items.isEmpty {
                    Text("No Reminders")
                        .foregroundStyle(ink.dim)
                        .frame(height: rowHeight)
                } else {
                    ForEach(items.prefix(fit)) { row in
                        Text(row.title).frame(height: rowHeight)
                    }
                }
            }
            .font(.system(size: itemFont))
            .lineLimit(1)
        }
        .padding(padding)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}
