import SwiftUI

// Pixel skin helpers for the list pages (port of Android ReminderPixel.kt).
// Only large type (page and section titles) becomes bitmap text; small text stays smooth so rows stay readable.

/// Large page title: bitmap text in the pixel skin, bold smooth text otherwise (Android `ReminderPixelTitle`).
struct ListPixelTitle: View {
    var text: String
    var color: Color
    var size: CGFloat = 34
    var lineLimit: Int = 2

    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            let cell: CGFloat = size >= 24 ? 2 : 1.5
            PixelTextFit(text, color: color, rows: max(Int(size / cell), 9), cell: cell)
        } else {
            Text(text)
                .font(.system(size: size, weight: .heavy))
                .foregroundStyle(color)
                .lineLimit(lineLimit)
        }
    }
}

/// Section header: bitmap text in the pixel skin, bold smooth text otherwise (Android `ReminderHeaderText`).
struct ListPixelHeader: View {
    var text: String
    var color: Color
    var size: CGFloat = 21

    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            PixelTextFit(text, color: color, rows: max(Int(size / 1.5), 10), cell: 1.5)
        } else {
            Text(text)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(color)
        }
    }
}

/// Small label in the pixel skin (counts, "Completed" bar, empty states); smooth text otherwise.
struct ListPixelLabel: View {
    var text: String
    var color: Color
    var rows: Int = 10
    var smoothFont: Font = .subheadline

    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            PixelText(text, color: color, rows: rows, cell: 1.5)
        } else {
            Text(text).font(smoothFont).foregroundStyle(color)
        }
    }
}

/// Empty-state text in the middle of a list page. Pass an already localised string.
struct ListPixelEmptyState: View {
    var text: String

    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    var body: some View {
        if isPixel {
            PixelChromeText(text, color: px.inkDim, rows: 13, cell: 2)
        } else {
            Text(text).font(.title3).foregroundStyle(.secondary)
        }
    }
}

/// Page background: the pixel track colour under the pixel skin, black / white otherwise.
struct ListPixelPageBackground: View {
    @Environment(\.isPixel) private var isPixel
    @Environment(\.colorScheme) private var scheme
    @PixelTheme private var px

    var body: some View {
        (isPixel ? px.track : (scheme == .dark ? Color.black : Color.white)).ignoresSafeArea()
    }
}

/// Hides the system separator and draws a one-cell dotted rule under the row (Android `pixelTopRule`).
private struct ListPixelRowRule: ViewModifier {
    var inset: CGFloat
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    func body(content: Content) -> some View {
        if isPixel {
            content
                .listRowSeparator(.hidden)
                .overlay(alignment: .bottom) {
                    PixelDottedRule(color: px.panelShade).padding(.leading, inset).allowsHitTesting(false)
                }
        } else {
            content
        }
    }
}

/// Fills a surface with a notched pixel shape in the pixel skin and a rounded rectangle otherwise.
struct ListPixelSurface: View {
    var fill: Color
    var radius: CGFloat = 12

    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            PixelNotchedRect().fill(fill)
        } else {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill)
        }
    }
}

/// Bevelled card behind the inline edit card and drag preview; the usual rounded card otherwise.
struct ListPixelCardBackground: View {
    var fill: Color
    var radius: CGFloat = 16

    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            PixelPanelBackground(style: .raised, shadow: true, shadowOpacity: 0.25)
        } else {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill)
        }
    }
}

/// Swipe-action icon: a pixel-grid symbol in the pixel skin, the normal Label otherwise.
struct ListPixelSwipeLabel: View {
    var title: LocalizedStringKey
    var systemImage: String

    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel, let image = PixelRaster.symbolImage(systemImage, rows: 11) {
            Label {
                Text(title)
            } icon: {
                Image(uiImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.none)
                    .antialiased(false)
                    .frame(width: 22, height: 22)
            }
        } else {
            Label(title, systemImage: systemImage)
        }
    }
}

extension View {
    /// Dotted pixel rule under a list row (no-op outside the pixel skin).
    func listPixelRowRule(inset: CGFloat = 34) -> some View { modifier(ListPixelRowRule(inset: inset)) }
}

/// Quick-action chip fill: notched block under the pixel skin, circle / capsule otherwise.
struct ListPixelChipShape: View {
    var fill: Color
    var circle: Bool

    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            PixelNotchedRect().fill(fill)
        } else if circle {
            Circle().fill(fill)
        } else {
            Capsule().fill(fill)
        }
    }
}
