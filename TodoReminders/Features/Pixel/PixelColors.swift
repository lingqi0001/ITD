import SwiftUI

// Pixel design kit: colours, environment values and cell metrics.
// Port of Android TimerPixelChrome.kt (TimerPixelColors / rememberTimerPixelColors / cellPx).

/// Colours of the pixel chrome for one palette and one light/dark mode (Android TimerPixelColors).
struct PixelColors: Equatable {
    /// Accent block colour (selection, primary buttons) plus its lit and shaded bevel edges.
    var accent: Color
    var accentHi: Color
    var accentShade: Color
    /// Ink to draw on top of `accent`.
    var onAccent: Color
    /// Raised panel fill and its lit (top-left) / shaded (bottom-right) bevel edges.
    var panel: Color
    var panelHi: Color
    var panelShade: Color
    /// Page / sunken track colour.
    var track: Color
    /// One-cell outline colour around every panel.
    var outline: Color
    /// Hard drop-shadow colour.
    var shadow: Color
    /// Primary and secondary ink.
    var ink: Color
    var inkDim: Color

    /// Same derivation as Android `rememberTimerPixelColors(palette)`.
    init(palette: TimerPalette, dark: Bool) {
        // A pale accent on a solid palette falls back to the face colour (same rule as the plastic faces).
        let acc: Color
        if palette.accent.luminance > 0.6, palette.solid, let disc = palette.disc {
            acc = disc
        } else {
            acc = palette.accent
        }
        accent = acc
        accentHi = Color.lerp(acc, .white, 0.30)
        accentShade = Color.lerp(acc, .black, 0.25)
        onAccent = acc.luminance > 0.62 ? Color(argb: 0xFF1C1B19) : .white
        panel = dark ? Color(argb: 0xFF2C2C30) : Color(argb: 0xFFF8F5EE)
        panelHi = dark ? Color(argb: 0xFF3E3E44) : .white
        panelShade = dark ? Color(argb: 0xFF222225) : Color(argb: 0xFFDCD6CB)
        track = dark ? Color(argb: 0xFF1E1E21) : Color(argb: 0xFFE9E4DA)
        outline = dark ? Color(argb: 0xFF8C8A92) : Color(argb: 0xFF2B2824)
        shadow = dark ? Color(argb: 0xFF000000) : Color(argb: 0xFF2B2824)
        ink = dark ? Color(argb: 0xFFF2EFE8) : Color(argb: 0xFF2B2824)
        inkDim = dark ? Color(argb: 0xFF8E8C93) : Color(argb: 0xFF8A847A)
    }

    /// Cached lookup so views can ask for colours on every body evaluation.
    static func resolve(palette: TimerPalette, dark: Bool) -> PixelColors {
        PixelColorCache.shared.colors(palette: palette, dark: dark)
    }
}

private final class PixelColorCache: @unchecked Sendable {
    static let shared = PixelColorCache()
    private let lock = NSLock()
    private var store: [String: PixelColors] = [:]

    func colors(palette: TimerPalette, dark: Bool) -> PixelColors {
        let key = palette.id + (dark ? "|d" : "|l")
        lock.lock()
        defer { lock.unlock() }
        if let hit = store[key] { return hit }
        if store.count > 64 { store.removeAll() }
        let made = PixelColors(palette: palette, dark: dark)
        store[key] = made
        return made
    }
}

// MARK: - Environment

private struct PixelPaletteKey: EnvironmentKey {
    static var defaultValue: TimerPalette { TimerPalettes.all[0] }
}

private struct PixelForegroundKey: EnvironmentKey {
    static var defaultValue: Color? { nil }
}

extension EnvironmentValues {
    /// The timer palette the pixel skin is coloured with (Android `timerPaletteOf(timerPaletteId)`). Set by `pixelSkinRoot`.
    var pixelPalette: TimerPalette {
        get { self[PixelPaletteKey.self] }
        set { self[PixelPaletteKey.self] = newValue }
    }

    /// Ink that `PixelText` / `PixelSymbol` / `PixelIcon` use when no colour is given (set by pixel buttons for their label).
    var pixelForeground: Color? {
        get { self[PixelForegroundKey.self] }
        set { self[PixelForegroundKey.self] = newValue }
    }
}

// MARK: - Property wrappers

/// Resolves the current `PixelColors` from `\.pixelPalette` and the colour scheme. Usage: `@PixelTheme private var px`.
@propertyWrapper
struct PixelTheme: DynamicProperty {
    @Environment(\.pixelPalette) private var palette
    @Environment(\.colorScheme) private var scheme

    init() {}

    var wrappedValue: PixelColors { PixelColors.resolve(palette: palette, dark: scheme == .dark) }
}

/// One pixel cell in points, snapped to whole device pixels (Android `cellPx`). Usage: `@PixelCell(2) private var u`.
@propertyWrapper
struct PixelCell: DynamicProperty {
    @Environment(\.displayScale) private var scale
    private let points: CGFloat

    init(_ points: CGFloat = 2) { self.points = points }

    var wrappedValue: CGFloat { PixelMetrics.cell(points, scale: scale) }
}

/// Cell and layout helpers.
enum PixelMetrics {
    /// Snaps a cell size to whole device pixels so every edge lands on a pixel boundary.
    static func cell(_ points: CGFloat, scale: CGFloat) -> CGFloat {
        let s = max(scale, 1)
        return max(1, (points * s).rounded()) / s
    }

    /// Android `timerUiScale()`: 1 on compact width, 1.25 on regular width.
    static func uiScale(_ sizeClass: UserInterfaceSizeClass?) -> CGFloat {
        sizeClass == .regular ? 1.25 : 1
    }
}

/// Reads the pixel colours for a `@ViewBuilder` closure: `PixelThemeReader { px in Text("x").foregroundStyle(px.ink) }`.
struct PixelThemeReader<Content: View>: View {
    @PixelTheme private var px
    private let content: (PixelColors) -> Content

    init(@ViewBuilder content: @escaping (PixelColors) -> Content) { self.content = content }

    var body: some View { content(px) }
}

extension Color {
    /// Raised-bevel highlight (`lerp(c, white, 0.3)`) used by Android for custom button fills.
    var pixelHi: Color { Color.lerp(self, .white, 0.30) }
    /// Raised-bevel shade (`lerp(c, black, 0.25)`).
    var pixelShade: Color { Color.lerp(self, .black, 0.25) }
    /// Black or white, whichever reads on this colour.
    var pixelOn: Color { luminance > 0.62 ? Color(argb: 0xFF1C1B19) : .white }
}
