import SwiftUI
import WidgetKit
import UIKit

struct DesktopWidgetInk {
    var primary: Color
    var secondary: Color { primary.opacity(0.78) }
    var dim: Color { primary.opacity(0.60) }
    var track: Color { primary.opacity(0.18) }
}

private struct DesktopWidgetInkKey: EnvironmentKey {
    static let defaultValue = DesktopWidgetInk(primary: .primary)
}

extension EnvironmentValues {
    var desktopWidgetInk: DesktopWidgetInk {
        get { self[DesktopWidgetInkKey.self] }
        set { self[DesktopWidgetInkKey.self] = newValue }
    }
}

struct DesktopWidgetLayout {
    var family: WidgetFamily
    var isSmall: Bool { family == .systemSmall }
    var rowLimit: Int { family == .systemLarge ? 8 : (isSmall ? 3 : 4) }
    var numberSize: CGFloat { family == .systemLarge ? 64 : (isSmall ? 44 : 48) }
}

/// The only widget background owner. Home Screen clear/tinted appearance belongs to WidgetKit.
/// Keep gradients and photos inside containerBackground; never simulate glass with an opaque overlay.
struct DesktopWidgetSurface<Content: View>: View {
    let entry: DesktopWidgetEntry
    @ViewBuilder var content: () -> Content
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var background: DesktopWidgetBackground {
        entry.state?.background ?? entry.card?.background
            ?? DesktopWidgetBackground(colors: [0xFFA8B0B7, 0xFF969EA6, 0xFF818991])
    }

    private func ink(hasCover: Bool) -> DesktopWidgetInk {
        guard renderingMode == .fullColor else { return DesktopWidgetInk(primary: .white) }
        if hasCover { return DesktopWidgetInk(primary: .white) }
        let value = background.colors.dropFirst().first ?? 0xFF969EA6
        let r = Double((value >> 16) & 255) / 255
        let g = Double((value >> 8) & 255) / 255
        let b = Double(value & 255) / 255
        return DesktopWidgetInk(primary: 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.62
                                ? Color(red: 0.12, green: 0.16, blue: 0.20) : .white)
    }

    var body: some View {
        let cover = DesktopWidgetStorage.shared.coverURL(background.coverFile).flatMap { UIImage(contentsOfFile: $0.path) }
        let ink = ink(hasCover: cover != nil)
        Group {
            if entry.status == .ready { content() }
            else { DesktopWidgetEmptyState(entry: entry) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(ink.primary)
        .environment(\.desktopWidgetInk, ink)
        .containerBackground(for: .widget) {
            if renderingMode == .fullColor {
                if let image = cover {
                    GeometryReader { proxy in
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                            .overlay(LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.5)], startPoint: .top, endPoint: .bottom))
                    }
                } else {
                    GeometryReader { proxy in
                        RadialGradient(stops: zip(background.colors, [0.0, 0.42, 1.0]).map { value, location in
                            Gradient.Stop(color: Color(desktopARGB: value), location: location)
                        }, center: UnitPoint(x: background.centerX, y: 0.35), startRadius: 0,
                                       endRadius: max(proxy.size.width * 0.90, 1))
                    }
                }
            } else { Color.clear }
        }
        .widgetURL(entry.route.url)
    }
}

struct DesktopWidgetEmptyState: View {
    let entry: DesktopWidgetEntry
    @Environment(\.desktopWidgetInk) private var ink
    private var message: LocalizedStringKey {
        switch entry.status {
        case .selectItem: "Long-press to choose an item"
        case .deleted: "This item is no longer available"
        case .expired: "Open Todo to refresh"
        case .unavailable: "Open Todo to connect widgets"
        default: "Open Todo to load your content"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: entry.kind.symbol).font(.title2)
            Spacer(minLength: 0)
            Text(entry.kind.displayTitle).font(.headline)
            Text(message).font(.caption).foregroundStyle(ink.secondary)
        }
    }
}

/// Baseline only; each feature agent replaces its own Content view with the finished layout.
struct DesktopFeaturePlaceholder: View {
    let entry: DesktopWidgetEntry
    @Environment(\.desktopWidgetInk) private var ink
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(entry.card?.title ?? entry.kind.displayTitle, systemImage: entry.card?.symbol ?? entry.kind.symbol)
                .font(.headline).lineLimit(2)
            Spacer(minLength: 0)
            if let state = entry.state, !state.value.isEmpty {
                Text(state.value).font(.largeTitle.weight(.semibold)).monospacedDigit()
                Text(state.unit).font(.caption).foregroundStyle(ink.secondary)
            }
            Text("Open Todo for details").font(.caption).foregroundStyle(ink.secondary)
        }
    }
}

extension Color {
    init(desktopARGB value: UInt32) {
        self.init(.sRGB, red: Double((value >> 16) & 255) / 255,
                  green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255, opacity: Double((value >> 24) & 255) / 255)
    }
}
