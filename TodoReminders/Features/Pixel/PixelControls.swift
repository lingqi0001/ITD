import SwiftUI
import UIKit

// Pixel design kit: buttons, toggle, chips, segmented switch, check box, section header.
// Port of PixelButton / PixelPrimaryButton / PixelSquareButton / PixelModeSwitch / PixelAddButton (Android).

// MARK: - Buttons

/// Colour recipe of a pixel button.
enum PixelButtonTone {
    /// Accent block with `onAccent` ink (primary action).
    case accent
    /// Raised neutral panel with the skin ink (secondary action).
    case panel
    /// Any custom fill; bevel colours and ink are derived from it.
    case color(Color)
}

/// A pixel push button: the panel sits one cell above its hard shadow and drops onto it while pressed.
/// Labels inside inherit the ink through `\.pixelForeground`, so `PixelText` / `PixelIcon` need no colour.
struct PixelButtonStyle: ButtonStyle {
    var tone: PixelButtonTone = .accent
    /// Adds the default 5 x 3 cell padding around the label; pass false when the label has its own frame.
    var padded: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        PixelButtonBody(configuration: configuration, tone: tone, padded: padded)
    }
}

extension ButtonStyle where Self == PixelButtonStyle {
    /// Accent pixel button.
    static var pixel: PixelButtonStyle { PixelButtonStyle() }
    /// Neutral raised-panel pixel button.
    static var pixelPanel: PixelButtonStyle { PixelButtonStyle(tone: .panel) }
}

private struct PixelButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let tone: PixelButtonTone
    let padded: Bool

    @Environment(\.isEnabled) private var enabled
    @PixelTheme private var px
    @PixelCell(2) private var u

    var body: some View {
        let down = configuration.isPressed && enabled
        let colors = resolve()
        configuration.label
            .environment(\.pixelForeground, colors.ink)
            .foregroundStyle(colors.ink)
            .offset(y: down ? u : 0)
            .padding(.horizontal, padded ? u * 5 : 0)
            .padding(.top, padded ? u * 3 : 0)
            .padding(.bottom, padded ? u * 4 : u)
            .background(PixelButtonSurface(fill: colors.fill, hi: colors.hi, shade: colors.shade, down: down))
            .opacity(enabled ? 1 : 0.5)
            .contentShape(Rectangle())
    }

    private func resolve() -> (fill: Color, hi: Color, shade: Color, ink: Color) {
        switch tone {
        case .accent: return (px.accent, px.accentHi, px.accentShade, px.onAccent)
        case .panel: return (px.panel, px.panelHi, px.panelShade, px.ink)
        case .color(let c): return (c, c.pixelHi, c.pixelShade, c.pixelOn)
        }
    }
}

private struct PixelButtonSurface: View {
    var fill: Color
    var hi: Color
    var shade: Color
    var down: Bool
    @PixelTheme private var px
    @PixelCell(2) private var u

    var body: some View {
        let u = self.u
        let colors = px
        // Pick the pressed / released colours here, outside the Canvas closure: choosing between
        // captured `Color`s inside it crashed the Swift 6.2 optimizer (SIL ownership verifier) in
        // Release builds.
        let fill = self.fill, down = self.down
        let panelHi = down ? shade : hi
        let panelShade = down ? hi : shade
        let panelY0: CGFloat = down ? u : 0
        let shadow = colors.shadow, outline = colors.outline
        Canvas { ctx, size in
            let w = Int(floor(size.width / u))
            let h = Int(floor(size.height / u)) - 1
            let x0 = floor((size.width - CGFloat(w) * u) / 2)
            if !down { ctx.drawPixelShadow(u: u, x0: x0, y0: u, w: w, h: h, color: shadow) }
            ctx.drawPixelPanel(u: u, x0: x0, y0: panelY0, w: w, h: h, fill: fill,
                               hi: panelHi, shade: panelShade, outline: outline)
        }
        .allowsHitTesting(false)
    }
}

/// Text (and optional icon) pixel button. `systemImage` uses the hand-drawn grid when the kit has one, else a rasterised symbol.
struct PixelButton: View {
    var title: String
    var systemImage: String? = nil
    var tone: PixelButtonTone = .accent
    var action: () -> Void

    init(_ title: String, systemImage: String? = nil, tone: PixelButtonTone = .accent, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.tone = tone
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let name = systemImage {
                    if let grid = PixelIconGrids.grid(forSymbol: name) {
                        PixelIcon(grid: grid, cell: 2)
                    } else {
                        PixelSymbol(name, rows: 8, cell: 2)
                    }
                }
                PixelChromeText(title, rows: 12, cell: 2)
            }
        }
        .buttonStyle(PixelButtonStyle(tone: tone))
    }
}

/// Square icon-only pixel button (Android `PixelSquareButton`). Give `grid` or `systemImage`.
struct PixelIconButton: View {
    var grid: [String]? = nil
    var systemImage: String? = nil
    var tone: PixelButtonTone = .panel
    var size: CGSize = CGSize(width: 54, height: 52)
    var label: LocalizedStringKey
    var action: () -> Void

    init(grid: [String]? = nil, systemImage: String? = nil, tone: PixelButtonTone = .panel,
         size: CGSize = CGSize(width: 54, height: 52), label: LocalizedStringKey, action: @escaping () -> Void) {
        self.grid = grid
        self.systemImage = systemImage
        self.tone = tone
        self.size = size
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Group {
                if let grid {
                    PixelIcon(grid: grid, cell: 2)
                } else if let name = systemImage {
                    if let g = PixelIconGrids.grid(forSymbol: name) { PixelIcon(grid: g, cell: 2) } else { PixelSymbol(name, rows: 9, cell: 2) }
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .buttonStyle(PixelButtonStyle(tone: tone, padded: false))
        .accessibilityLabel(Text(label))
    }
}

/// The square pixel "+" that replaces the round glass add button (Android `PixelAddButton`).
struct PixelAddButton: View {
    var tint: Color? = nil
    var iconTint: Color = .white
    var label: LocalizedStringKey = "New Reminder"
    var action: () -> Void

    @PixelTheme private var px

    init(tint: Color? = nil, iconTint: Color = .white, label: LocalizedStringKey = "New Reminder", action: @escaping () -> Void) {
        self.tint = tint
        self.iconTint = iconTint
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            PixelIcon(grid: PixelIconGrids.plus, color: iconTint, cell: 2.5)
                .frame(width: 48, height: 46)
        }
        .buttonStyle(PixelButtonStyle(tone: .color(tint ?? px.accent), padded: false))
        .accessibilityLabel(Text(label))
    }
}

// MARK: - Toggle

/// Pixel toggle: a sunken track with a raised knob that hops cell by cell. Use `.toggleStyle(.pixel)`.
struct PixelToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 8)
                PixelSwitch(isOn: configuration.isOn)
            }
            .contentShape(Rectangle())
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? Text("On") : Text("Off"))
    }
}

extension ToggleStyle where Self == PixelToggleStyle {
    /// Pixel toggle style.
    static var pixel: PixelToggleStyle { PixelToggleStyle() }
}

/// The bare switch: a sunken track and a raised knob moving in three short steps.
struct PixelSwitch: View {
    var isOn: Bool
    @PixelCell(2) private var u
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PixelSwitchCanvas(pos: isOn ? 1 : 0)
            .frame(width: u * 30, height: u * 14)
            .animation(reduceMotion ? nil : .linear(duration: PixelMenuMotion.switchDuration), value: isOn)
    }
}

private struct PixelSwitchCanvas: View, Animatable {
    var pos: Double
    @PixelTheme private var px
    @PixelCell(2) private var u

    var animatableData: Double {
        get { pos }
        set { pos = newValue }
    }

    var body: some View {
        let u = self.u
        let colors = px
        let pos = PixelMenuMotion.stepped(self.pos, steps: 3)
        Canvas { ctx, _ in
            let track = pos >= 0.5 ? colors.accent : colors.panelShade
            ctx.drawPixelPanel(u: u, w: 30, h: 14, fill: track,
                               hi: track.pixelShade, shade: track.pixelHi, outline: colors.outline)
            let kx = 2 + Int(floor(pos * 10))
            ctx.pixelCells(u, x: kx + 1, y: 3, w: 16, h: 10, color: colors.shadow.opacity(0.3))
            ctx.drawPixelPanel(
                u: u, x0: CGFloat(kx) * u, y0: 2 * u, w: 16, h: 10,
                fill: colors.panel,
                hi: colors.panelHi,
                shade: colors.panelShade,
                outline: colors.outline
            )
        }
    }
}

// MARK: - Chip

/// Selectable pixel chip: accent block when selected, sunken flat track otherwise.
struct PixelChip: View {
    var title: String
    var isSelected: Bool
    var action: () -> Void

    @PixelTheme private var px

    init(_ title: String, isSelected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.isSelected = isSelected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            PixelChromeText(title, color: isSelected ? px.onAccent : px.ink, rows: 10, cell: 1.5)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(PixelPanelBackground(style: isSelected ? .accent : .sunken, shadow: false))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Sliding selection (shared by the nav bar and the segmented switch)

/// Panel plus an accent block that hops cell by cell to segment `pos` (animatable: change `pos` inside an animation).
struct PixelSelectionBackdrop: View, Animatable {
    var pos: Double
    var count: Int
    /// False hides the accent block (nothing selected).
    var showsBlock: Bool = true
    /// Sunken track (segmented switch) instead of a raised bar.
    var sunken: Bool = false

    @PixelTheme private var px
    @PixelCell(2) private var u

    var animatableData: Double {
        get { pos }
        set { pos = newValue }
    }

    var body: some View {
        let u = self.u
        let colors = px
        let pos = self.pos, count = self.count, showsBlock = self.showsBlock, sunken = self.sunken
        Canvas { ctx, size in
            let w = Int(floor(size.width / u))
            let h = Int(floor(size.height / u)) - 1
            guard w >= 5, h >= 5 else { return }
            ctx.pixelCells(u, x: 1, y: 2, w: w - 1, h: h - 1, color: colors.shadow.opacity(0.35))
            if sunken {
                ctx.drawPixelPanel(u: u, w: w, h: h, fill: colors.track, hi: colors.panelShade, shade: colors.panelHi, outline: colors.outline)
            } else {
                ctx.drawPixelPanel(u: u, w: w, h: h, fill: colors.panel, hi: colors.panelHi, shade: colors.panelShade, outline: colors.outline)
            }
            if showsBlock, count > 0 {
                let inner = w - 4
                let segW = Double(inner) / Double(count)
                let left = 2 + Int(floor(pos * segW))
                let right = 2 + Int(floor((pos + 1) * segW))
                ctx.drawPixelPanel(
                    u: u, x0: CGFloat(left) * u, y0: 2 * u, w: max(3, right - left), h: h - 4,
                    fill: colors.accent, hi: colors.accentHi, shade: colors.accentShade, outline: colors.outline
                )
            }
        }
        .allowsHitTesting(false)
    }
}

/// One segment of `PixelSegmentedControl`.
struct PixelSegment<ID: Hashable>: Identifiable {
    var id: ID
    var title: String
    init(_ id: ID, _ title: String) {
        self.id = id
        self.title = title
    }
}

/// Sunken pixel track with a raised accent block hopping between segments (Android `PixelModeSwitch` / `TodoTabBar`).
struct PixelSegmentedControl<ID: Hashable>: View {
    var segments: [PixelSegment<ID>]
    @Binding var selection: ID
    var height: CGFloat = 40

    @PixelTheme private var px
    @PixelCell(2) private var u

    init(_ segments: [PixelSegment<ID>], selection: Binding<ID>, height: CGFloat = 40) {
        self.segments = segments
        self._selection = selection
        self.height = height
    }

    var body: some View {
        let index = segments.firstIndex { $0.id == selection } ?? 0
        ZStack {
            PixelSelectionBackdrop(pos: Double(index), count: segments.count, sunken: true)
                .animation(.spring(response: 0.3, dampingFraction: 0.9), value: index)
            HStack(spacing: 0) {
                ForEach(segments.indices, id: \.self) { i in
                    Button {
                        selection = segments[i].id
                    } label: {
                        PixelChromeText(segments[i].title, color: i == index ? px.onAccent : px.ink, rows: 11, cell: 1.5)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(i == index ? [.isSelected, .isButton] : .isButton)
                }
            }
            .padding(.horizontal, u * 2)
            .padding(.bottom, u)
        }
        .frame(height: height)
    }
}

// MARK: - Check box and headers

/// Pixel completion box: notched ring plus a stepped inner square when on (Android `drawPixelCheckBox`).
struct PixelCheckBox: View {
    var isOn: Bool
    var ring: Color? = nil
    var fill: Color? = nil
    var dotted: Bool = false
    var cell: CGFloat = 1.75

    @PixelTheme private var px
    @Environment(\.displayScale) private var scale

    var body: some View {
        let u = PixelMetrics.cell(cell, scale: scale)
        let on = self.isOn, dotted = self.dotted
        let ringColor = ring ?? (on ? (fill ?? px.accent) : px.inkDim)
        let fillColor = fill ?? px.accent
        Canvas { ctx, _ in
            let n = 9
            var cells: [(Int, Int)] = []
            for c in 1..<(n - 1) { cells.append((c, 0)) }
            for r in 1..<(n - 1) { cells.append((n - 1, r)) }
            for c in stride(from: n - 2, through: 1, by: -1) { cells.append((c, n - 1)) }
            for r in stride(from: n - 2, through: 1, by: -1) { cells.append((0, r)) }
            for (i, pos) in cells.enumerated() where !dotted || i % 2 == 0 {
                ctx.pixelCells(u, x: pos.0, y: pos.1, w: 1, h: 1, color: ringColor)
            }
            if on { ctx.pixelCells(u, x: 2, y: 2, w: 5, h: 5, color: fillColor) }
        }
        .frame(width: u * 9, height: u * 9)
        .accessibilityHidden(true)
    }
}

/// Section title in the bitmap font (Android `PixelSectionHeader`).
struct PixelSectionHeader: View {
    var text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        PixelText(text, rows: 13, cell: 2)
            .padding(.leading, 20)
            .padding(.top, 20)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
