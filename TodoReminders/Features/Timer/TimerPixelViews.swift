import SwiftUI
import UIKit

// Pixel skin of the Timer tab (Android TimerPixelChrome.kt, TimerFacesStopwatch.kt PixelStopwatch, TimerShortcutUi.kt,
// TimerLinkUi.kt, IntervalPixelList.kt, IntervalRunScreen.kt pixel branches). Built on the shared kit in Features/Pixel;
// the existing Timer views switch to these when the effective skin is Pixel.

// MARK: - Effective skin

extension TimerStore {
    /// Android `pixelStyle`: a shortcut with its own dial is pixel only when that dial is; otherwise the app skin decides.
    @MainActor func pixelSkin(base: AppSkin) -> AppSkin {
        if mode == .countdown, activePreset?.dialStyleId != nil {
            return activeStyle.isPixel ? .pixel : (base == .pixel ? .liquid : base)
        }
        return base
    }
}

// MARK: - Stopwatch (Android PixelStopwatch)

/// 5 x 7 digits on a whole-pixel grid with a 30-cell bar that fills once a minute.
struct TimerPixelStopwatch: View {
    let elapsedMs: Int64
    let availableWidth: CGFloat

    @PixelTheme private var px
    @Environment(\.displayScale) private var scale
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let main = TimerFormat.stopwatchMain(elapsedMs)
        let frac = TimerFormat.stopwatchFraction(elapsedMs)
        let ui = PixelMetrics.uiScale(sizeClass)
        let s = max(scale, 1)
        let units = CGFloat(pixelDigitsUnits(main) + 2) + CGFloat(pixelDigitsUnits(frac)) / 2
        let widthPx = max(availableWidth - 40, 0) * s
        let minPx = max((1.5 * s).rounded(), 2)
        let maxPx = max((9 * ui * ui * s).rounded(.down), minPx)
        let cellPx = min(max((widthPx / units).rounded(.down), minPx), maxPx)
        let cell = cellPx / s
        let fracCell = max((cellPx / 2).rounded(.down), 2) / s
        let barHeight = max((cellPx / 2).rounded(.down), 3) / s
        let barWidth = units * cell
        let lit = Int(((elapsedMs / 1000) % 60) / 2) + 1
        let on = px.ink
        let off = px.track
        let running = elapsedMs > 0
        VStack(spacing: cell * 2) {
            HStack(alignment: .bottom, spacing: cell * 2) {
                PixelDigits(main, color: px.ink, cell: cell)
                PixelDigits(frac, color: px.ink.opacity(0.6), cell: fracCell)
            }
            Canvas { ctx, size in
                let n = 30
                let gap = max(size.width / CGFloat(n) * 0.22, 1)
                let w = (size.width - gap * CGFloat(n - 1)) / CGFloat(n)
                for i in 0..<n {
                    let rect = CGRect(x: CGFloat(i) * (w + gap), y: 0, width: w, height: size.height)
                    ctx.fill(Path(rect), with: .color(running && i < lit ? on : off))
                }
            }
            .frame(width: barWidth, height: barHeight)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(main + frac))
    }
}

// MARK: - Controls

/// Stopwatch / Timer / Interval as a sunken pixel track with a raised accent block (Android PixelModeSwitch).
struct TimerPixelModeSwitch: View {
    @Binding var selection: TimerMode

    var body: some View {
        PixelSegmentedControl(TimerMode.allCases.map { PixelSegment($0, $0.title) }, selection: $selection, height: 40)
    }
}

/// Mode rail row on wide pages: a flat label, the selected one a raised accent block.
struct TimerPixelRailRow: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @PixelTheme private var px

    var body: some View {
        Button(action: action) {
            HStack {
                PixelChromeText(title, color: selected ? px.onAccent : px.ink, rows: 11, cell: 1.5)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background {
                if selected { PixelPanelBackground(style: .accent, shadow: false) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Start / Pause: accent panel with a pixel icon and a bitmap-font label (Android PixelPrimaryButton).
struct TimerPixelPrimaryButton: View {
    let icon: String
    let label: String
    let width: CGFloat
    let action: () -> Void
    @PixelCell(2) private var u

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let grid = PixelIconGrids.grid(forSymbol: icon) {
                    PixelIcon(grid: grid, cell: 2)
                } else {
                    PixelSymbol(icon, rows: 8, cell: 2)
                }
                PixelText(label, rows: 12, cell: 2)
            }
            .frame(width: width, height: 56 - u)
        }
        .buttonStyle(PixelButtonStyle(tone: .accent, padded: false))
        .accessibilityLabel(Text(label))
    }
}

/// The square counterpart of the round glass icon buttons (Android PixelSquareButton).
struct TimerPixelSquareButton: View {
    let icon: String
    let label: LocalizedStringKey
    var enabled: Bool = true
    let action: () -> Void
    @PixelCell(2) private var u

    var body: some View {
        Button(action: action) {
            Group {
                if let grid = PixelIconGrids.grid(forSymbol: icon) {
                    PixelIcon(grid: grid, cell: 2)
                } else {
                    PixelSymbol(icon, rows: 9, cell: 2)
                }
            }
            .frame(width: 54, height: 56 - u)
        }
        .buttonStyle(PixelButtonStyle(tone: .panel, padded: false))
        .disabled(!enabled)
        .accessibilityLabel(Text(label))
    }
}

/// Toolbar glyph: the hand-drawn pixel icon in the pixel skin, the SF Symbol otherwise.
struct TimerPixelToolbarIcon: View {
    let systemName: String
    let grid: [String]
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            PixelIcon(grid: grid, color: .primary, cell: 2)
        } else {
            Image(systemName: systemName)
        }
    }
}

// MARK: - Page background

/// The skin's track colour with the palette's bloom quantised into 12 pt blocks (Android drawPixelBloom).
struct TimerPixelPageBackground: View {
    let palette: TimerPalette
    let dark: Bool
    @PixelTheme private var px

    var body: some View {
        let bloomL = dark ? Color.lerp(palette.bloomL, .black, 0.55) : palette.bloomL
        let bloomR = dark ? Color.lerp(palette.bloomR, .black, 0.55) : palette.bloomR
        ZStack {
            px.track
            PixelBloom(left: bloomL, right: bloomR, strength: palette.solid ? 0.35 : 1, block: 12)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - Shortcut tile

/// Title and duration in bitmap type (Android TimerFlatLabel).
struct TimerPixelShortcutLabel: View {
    let title: String
    let duration: String
    @PixelTheme private var px

    var body: some View {
        HStack(spacing: 5) {
            PixelChromeText(title, rows: 10, cell: 2, fit: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            PixelText(duration, color: px.inkDim, rows: 8, cell: 1.5)
                .frame(maxWidth: 110, alignment: .trailing)
                .fixedSize()
        }
    }
}

/// Flat rounded tile on the glass skins, a raised bevelled panel in Pixel (Android TimerFlatTile).
struct TimerTileBackground: ViewModifier {
    @Environment(\.isPixel) private var isPixel

    func body(content: Content) -> some View {
        if isPixel {
            content.background(PixelPanelBackground(style: .raised, shadow: true, shadowOpacity: 0.25))
        } else {
            content.pixelAwareBackground(Color(uiColor: .secondarySystemGroupedBackground),
                               in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

/// Square page dots in Pixel, capsules otherwise.
struct TimerPageDot: View {
    let selected: Bool
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        RoundedRectangle(cornerRadius: isPixel ? 0 : 2, style: .continuous)
            .pixelFill(Color.secondary.opacity(selected ? 0.9 : 0.35))
            .frame(width: selected ? 8 : 4, height: 4)
    }
}

// MARK: - Sheets and forms

/// Pixel page for native forms / lists: hidden system background, the track colour, pixel switches and accent tint.
struct TimerPixelSurface: ViewModifier {
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    func body(content: Content) -> some View {
        if isPixel {
            content
                .scrollContentBackground(.hidden)
                .background(px.track.ignoresSafeArea())
                .toggleStyle(.pixel)
                .tint(px.accent)
        } else {
            content
        }
    }
}

/// Dial card of the skin sheet: rounded card with a ring on the glass skins, a bevelled panel (accent outline when selected) in Pixel.
struct TimerCardSurface: ViewModifier {
    let selected: Bool
    let accent: Color
    let cardColor: Color
    let radius: CGFloat
    @Environment(\.isPixel) private var isPixel

    func body(content: Content) -> some View {
        if isPixel {
            content
                .background(PixelPanelBackground(style: .raised, shadow: true, shadowOpacity: 0.25))
                .overlay { if selected { PixelBorderOverlay(color: accent) } }
        } else {
            content
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous).pixelFill(cardColor))
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .pixelStrokeBorder(selected ? accent : Color(uiColor: .separator), lineWidth: selected ? 2.2 : 1)
                )
        }
    }
}

/// Section caption: bitmap text in Pixel, small secondary text otherwise.
struct TimerSectionLabel: View {
    let text: LocalizedStringKey
    let plain: String
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    var body: some View {
        if isPixel {
            PixelChromeText(plain, color: px.inkDim, rows: 11, cell: 1.5)
                .padding(.leading, 16)
        } else {
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.leading, 16)
        }
    }
}

extension View {
    func timerPixelSurface() -> some View { modifier(TimerPixelSurface()) }
}

// MARK: - Link header

/// "10:00 – 11:00 · +5 min" shown next to the linked item.
func timerLinkDetailString(_ link: TimerLink, overtimeAt now: Date?) -> String {
    let range = timerLinkTimeRange(link)
    var overtime: String?
    if let now, let end = link.endDate {
        let minutes = Int(now.timeIntervalSince(end) / 60)
        if minutes > 0 { overtime = String(localized: "+\(minutes) min") }
    }
    return [range, overtime].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
}

/// A raised panel with a short message and an optional accent action (Android pixel toasts).
struct TimerPixelToast: View {
    let lines: [String]
    var action: String? = nil
    var onAction: () -> Void = {}
    let onDismiss: () -> Void
    @PixelTheme private var px

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    PixelChromeText(line, rows: 10, cell: 2, fit: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let action {
                Button(action: onAction) {
                    PixelChromeText(action, color: px.accent, rows: 10, cell: 2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(minHeight: 40)
        .frame(maxWidth: 340)
        .background(PixelPanelBackground(style: .raised, shadow: true))
        .contentShape(Rectangle())
        .onTapGesture(perform: onDismiss)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Intervals

extension IntervalTints {
    /// Android intervalTintsOf with a pixel skin: work is the accent block, rest the dim ink (or the face colour).
    init(pixel px: PixelColors, palette: TimerPalette, dark: Bool, pageColor: Color) {
        func dist(_ a: Color, _ b: Color) -> Double {
            let x = a.rgba, y = b.rgba
            let r = x.r - y.r, g = x.g - y.g, bl = x.b - y.b
            return (r * r + g * g + bl * bl).squareRoot()
        }
        let work = px.accent
        var rest = px.inkDim
        if palette.solid, let disc = palette.disc,
           abs(disc.luminance - pageColor.luminance) >= 0.22, dist(disc, work) >= 0.35 {
            rest = disc
        }
        self.work = work
        self.rest = rest
        self.warmup = Color.lerp(work, pageColor, 0.45)
        self.cooldown = Color.lerp(rest, pageColor, 0.45)
    }
}

/// Cover photos shrunk to a few dozen pixels so they can be drawn back with hard edges (Android pixelateCover).
enum TimerPixelCover {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(path: String?, width: Int) -> UIImage? {
        guard let path, !path.isEmpty else { return nil }
        let key = "\(path)|\(width)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let source = CountdownCoverStore.image(for: path, maxPixel: 500), source.size.width > 0 else { return nil }
        let h = max(1, Int((CGFloat(width) * source.size.height / source.size.width).rounded()))
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: CGSize(width: width, height: h), format: format).image { _ in
            source.draw(in: CGRect(x: 0, y: 0, width: width, height: h))
        }
        cache.setObject(small, forKey: key)
        return small
    }
}

/// The activity's colour as a bevelled 16 x 16-cell tile with its symbol in white (Android PixelBadge).
struct IntervalPixelBadge: View {
    let color: Color
    let icon: String
    @PixelTheme private var px
    @PixelCell(2) private var u

    var body: some View {
        let u = self.u
        let n = Int(floor(32 / u))
        let outline = px.outline
        let fill = color
        ZStack {
            Canvas { ctx, _ in
                ctx.drawPixelPanel(u: u, w: n, h: n, fill: fill, hi: fill.pixelHi, shade: fill.pixelShade, outline: outline)
            }
            .frame(width: CGFloat(n) * u, height: CGFloat(n) * u)
            PixelSymbol(icon, color: .white, rows: 8, cell: 2)
        }
        .frame(width: CGFloat(n) * u, height: CGFloat(n) * u)
        .accessibilityHidden(true)
    }
}

/// Badge, title, summary and total in bitmap type (Android PixelIntervalRowContent).
struct IntervalPixelRowContent: View {
    let seq: IntervalSequence
    let onPhoto: Bool
    @PixelTheme private var px

    var body: some View {
        let ink = onPhoto ? Color.white : px.ink
        let dim = onPhoto ? Color.white.opacity(0.82) : px.inkDim
        HStack(spacing: 10) {
            IntervalPixelBadge(color: seq.badgeColor, icon: seq.icon)
            VStack(alignment: .leading, spacing: 2) {
                let title = seq.title.isEmpty ? String(localized: "Untitled") : seq.title
                if seq.pinned {
                    // The pin follows the title text; a title too long to fit keeps the pin at its end.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 4) {
                            PixelText(title, color: ink, rows: 13, cell: 1.5)
                            PixelSymbol("pin.fill", color: onPhoto ? .white : px.accent, rows: 9, cell: 1.5)
                        }
                        HStack(spacing: 4) {
                            PixelTextFit(title, color: ink, rows: 13, cell: 1.5)
                            PixelSymbol("pin.fill", color: onPhoto ? .white : px.accent, rows: 9, cell: 1.5)
                        }
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    PixelTextFit(title, color: ink, rows: 13, cell: 1.5)
                }
                PixelTextFit(seq.summary, color: dim, rows: 11, cell: 1.5)
                if !seq.description.isEmpty {
                    PixelTextFit(seq.description, color: dim.opacity(0.8), rows: 11, cell: 1.5)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                PixelDigits(TimerFormat.clock(seq.totalSeconds), color: ink, cell: 2.5)
                PixelText(String(localized: "total"), color: dim, rows: 10, cell: 1.5)
            }
            .fixedSize()
        }
    }
}

/// One row of the activity card: content over an optional pixelated cover.
struct IntervalPixelRow: View {
    let seq: IntervalSequence

    var body: some View {
        let low = TimerPixelCover.image(path: seq.imagePath, width: 96)
        IntervalPixelRowContent(seq: seq, onPhoto: low != nil)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: seq.description.isEmpty ? 68 : 92)
            .background {
                if let low {
                    GeometryReader { geo in
                        ZStack {
                            Image(uiImage: low)
                                .resizable()
                                .interpolation(.none)
                                .antialiased(false)
                                .scaledToFill()
                            Color.black.opacity(0.40)
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                    }
                    .padding(.horizontal, 2)
                }
            }
    }
}

/// List row background that stitches consecutive rows into one bevelled card with dotted dividers.
struct IntervalPixelRowBackground: View {
    let isFirst: Bool
    let isLast: Bool
    @PixelTheme private var px
    @PixelCell(2) private var u

    var body: some View {
        let u = self.u
        let c = px
        let first = isFirst, last = isLast
        Canvas { ctx, size in
            let inset: CGFloat = 4
            let w = Int(floor((size.width - inset * 2) / u))
            let h = Int(floor(size.height / u))
            guard w >= 6, h >= 2 else { return }
            let x0 = inset + floor((size.width - inset * 2 - CGFloat(w) * u) / 2)
            let top = first ? 1 : 0
            let bottom = last ? h - 1 : h
            let bodyH = bottom - top
            ctx.pixelCells(u, x0: x0, x: 1, y: top, w: w - 2, h: bodyH, color: c.panel)
            if first { ctx.pixelCells(u, x0: x0, x: 1, y: 1, w: w - 3, h: 1, color: c.panelHi) }
            ctx.pixelCells(u, x0: x0, x: 1, y: first ? 2 : 0, w: 1, h: bodyH - (first ? 1 : 0), color: c.panelHi)
            if last { ctx.pixelCells(u, x0: x0, x: 2, y: h - 2, w: w - 3, h: 1, color: c.panelShade) }
            ctx.pixelCells(u, x0: x0, x: w - 2, y: first ? 2 : 0, w: 1, h: bodyH - (first ? 1 : 0) - (last ? 1 : 0), color: c.panelShade)
            if first { ctx.pixelCells(u, x0: x0, x: 1, y: 0, w: w - 2, h: 1, color: c.outline) }
            if last { ctx.pixelCells(u, x0: x0, x: 1, y: h - 1, w: w - 2, h: 1, color: c.outline) }
            ctx.pixelCells(u, x0: x0, x: 0, y: top, w: 1, h: bodyH, color: c.outline)
            ctx.pixelCells(u, x0: x0, x: w - 1, y: top, w: 1, h: bodyH, color: c.outline)
            if !first {
                var i = 6
                while i < w - 6 {
                    ctx.pixelCells(u, x0: x0, x: i, y: 0, w: 1, h: 1, color: c.panelShade)
                    i += 2
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The Interval tab's activity list in the pixel skin (Android PixelIntervalSequenceList).
@MainActor
struct IntervalPixelList: View {
    @EnvironmentObject private var store: TimerStore
    @Environment(\.zoomNamespace) private var zoom
    @StateObject private var sequenceReorder = ListRowReorder(liveIndentOverlay: true)
    @State private var activeSwipeId: String?
    @PixelTheme private var px
    let onEdit: (IntervalSequence) -> Void

    var body: some View {
        if store.sequences.isEmpty {
            PixelText(String(localized: "No activities yet"), color: px.inkDim, rows: 13, cell: 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let seqs = sequenceReorder.landing.flatMap { $0.reordering(store.sequences, by: \.id) } ?? store.sequences
            let actions = ListRowDragActions(
                accepts: { _ in true },
                commit: { drop in store.reorderSequences(drop) }
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PixelText(String(localized: "Activities"), rows: 13, cell: 2)
                        .padding(.leading, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(Array(seqs.enumerated()), id: \.element.id) { index, seq in
                        ScrollSwipeRow(
                            rowId: seq.id,
                            activeId: $activeSwipeId,
                            dragDisabled: sequenceReorder.source != nil,
                            leading: ScrollSwipeAction(
                                title: seq.pinned ? "Unpin" : "Pin",
                                systemImage: seq.pinned ? "pin.slash.fill" : "pin.fill",
                                tint: .orange
                            ) {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                    store.togglePinSequence(seq.id)
                                }
                            },
                            trailing: [
                                ScrollSwipeAction(title: "Edit", systemImage: "info.circle", tint: .gray) {
                                    onEdit(seq)
                                },
                                ScrollSwipeAction(title: "Delete", systemImage: "trash", tint: .red, isDestructive: true) {
                                    store.deleteSequence(seq)
                                },
                            ]
                        ) {
                            NavigationLink(value: seq.id) {
                                IntervalPixelRow(seq: seq)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(IntervalPixelRowBackground(isFirst: index == 0, isLast: index == seqs.count - 1))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        .zoomSourceIfAvailable(id: seq.id, in: zoom, cornerRadius: 0)
                        .padding(.horizontal, 4)
                        .listRowDrag(sequenceReorder, id: seq.id, actions: seqs.count > 1 ? actions : nil)
                        .opacity(sequenceReorder.source == seq.id ? 0 : 1)
                        .appContextMenu {
                            Button { store.startInterval(seq) } label: { Label("Start", systemImage: "play.fill") }
                                .disabled(seq.timeline().isEmpty)
                            Button { onEdit(seq) } label: { Label("Edit", systemImage: "pencil") }
                            Button { HomeWidgetBridge.requestAdd(HomeWidgetKind.interval.id(seq.id)) } label: {
                                Label(HomeWidgetStrings.addToHome, systemImage: HomeWidgetStrings.addToHomeSymbol)
                            }
                            ContextMenuDeleteButton { store.deleteSequence(seq) }
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: sequenceReorder.landing)
            .animation(.default, value: store.sequences)
            .simultaneousGesture(TapGesture().onEnded {
                if activeSwipeId != nil { activeSwipeId = nil }
            })
        }
    }
}

// MARK: Run page

/// The activity title on its colour as a bevelled panel, cover down-sampled to chunky pixels (Android IntervalRunHeader).
struct IntervalPixelRunHeader: View {
    let seq: IntervalSequence
    @PixelTheme private var px
    @PixelCell(2) private var u

    var body: some View {
        let u = self.u
        let badge = seq.badgeColor
        let outline = px.outline
        let low = TimerPixelCover.image(path: seq.imagePath, width: 72)
        ZStack {
            if let low {
                Image(uiImage: low)
                    .resizable()
                    .interpolation(.none)
                    .antialiased(false)
                    .scaledToFill()
                    .overlay(Color.black.opacity(0.32))
                    .padding(u)
                    .clipped()
            }
            PixelTextFit(seq.title.isEmpty ? String(localized: "Untitled") : seq.title, color: .white, rows: 13, cell: 2)
                .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 64)
        .background {
            Canvas { ctx, size in
                let w = Int(floor(size.width / u))
                let h = Int(floor(size.height / u))
                ctx.drawPixelPanel(u: u, w: w, h: h, fill: badge, hi: badge.pixelHi, shade: badge.pixelShade, outline: outline)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 6)
    }
}

/// Phase name in 14-row bitmap type.
struct IntervalPixelPhaseTitle: View {
    let text: String
    let color: Color

    var body: some View {
        PixelText(text, color: color, rows: 14, cell: 2.5)
            .frame(height: 44)
            .animation(.easeInOut(duration: 0.3), value: text)
    }
}

/// The run as a sunken pixel track: each phase is a run of whole cells, filled as it plays, the leading cell blinking (Android PixelIntervalTimeline).
struct IntervalPixelTimeline: View {
    let segments: [IntervalSegment]
    let playedMs: Int64
    let remainingMs: Int64
    let running: Bool
    let tints: IntervalTints
    @PixelTheme private var px
    @PixelCell(2) private var u

    var body: some View {
        let u = self.u
        let c = px
        let rows = 8
        let segs = segments
        let played = playedMs
        let blinkOn = !running || (remainingMs / 500) % 2 == 0
        let tints = self.tints
        Canvas { ctx, size in
            let w = Int(floor(size.width / u))
            let x0 = floor((size.width - CGFloat(w) * u) / 2)
            ctx.drawPixelPanel(u: u, x0: x0, y0: 0, w: w, h: rows, fill: c.track, hi: c.panelShade, shade: c.panelHi, outline: c.outline)
            guard !segs.isEmpty else { return }
            let inner = max(w - 4, 1)
            let total = max(segs.reduce(Int64(0)) { $0 + Int64($1.seconds) }, 1)
            var cum: Int64 = 0
            var startMs: Int64 = 0
            for (i, seg) in segs.enumerated() {
                let a = Int(cum * Int64(inner) / total)
                cum += Int64(seg.seconds)
                let b = Int(cum * Int64(inner) / total)
                let gap = (b - a >= 3 && i < segs.count - 1) ? 1 : 0
                let cw = b - a - gap
                let segMs = Int64(seg.seconds) * 1000
                if cw > 0 {
                    let color = tints.of(seg.kind)
                    let left = x0 + CGFloat(2 + a) * u
                    let top = 2 * u
                    let h = CGFloat(rows - 4) * u
                    let frac = min(max(Double(played - startMs) / Double(max(segMs, 1)), 0), 1)
                    let filled = Int(floor(frac * Double(cw)))
                    ctx.fill(Path(CGRect(x: left, y: top, width: CGFloat(cw) * u, height: h)), with: .color(color.opacity(0.3)))
                    if filled > 0 {
                        ctx.fill(Path(CGRect(x: left, y: top, width: CGFloat(filled) * u, height: h)), with: .color(color))
                    }
                    let isCurrent = played >= startMs && played < startMs + segMs
                    if isCurrent && blinkOn && filled < cw {
                        ctx.fill(Path(CGRect(x: left + CGFloat(filled) * u, y: top, width: u, height: h)), with: .color(color))
                    }
                }
                startMs += segMs
            }
        }
        .frame(height: CGFloat(rows) * u)
        .accessibilityHidden(true)
    }
}

/// One 4 x 4-cell block per round: done filled with ink, the current in the phase colour, the rest hollow.
struct IntervalPixelRoundPips: View {
    let round: Int
    let rounds: Int
    let current: Color
    @PixelTheme private var px
    @Environment(\.displayScale) private var scale

    var body: some View {
        let u = PixelMetrics.cell(1.5, scale: scale)
        let pip = 4
        let widthCells = rounds * pip + (rounds - 1) * 2
        let colors = px
        let round = self.round, rounds = self.rounds, current = self.current
        Canvas { ctx, _ in
            guard rounds >= 1 else { return }
            for i in 1...rounds {
                let x = (i - 1) * (pip + 2)
                if i < round {
                    ctx.pixelCells(u, x: x, y: 0, w: pip, h: pip, color: colors.ink)
                } else if i == round {
                    ctx.pixelCells(u, x: x, y: 0, w: pip, h: pip, color: current)
                } else {
                    ctx.pixelCells(u, x: x, y: 0, w: pip, h: 1, color: colors.inkDim)
                    ctx.pixelCells(u, x: x, y: pip - 1, w: pip, h: 1, color: colors.inkDim)
                    ctx.pixelCells(u, x: x, y: 1, w: 1, h: pip - 2, color: colors.inkDim)
                    ctx.pixelCells(u, x: x + pip - 1, y: 1, w: 1, h: pip - 2, color: colors.inkDim)
                }
            }
        }
        .frame(width: CGFloat(widthCells) * u, height: CGFloat(pip) * u)
        .accessibilityLabel(Text("Round \(round)/\(rounds)"))
    }
}

/// Stage / round pips on the left, the next phase on the right (Android IntervalRunMeta, pixel branch).
struct IntervalPixelMeta: View {
    let run: IntervalRunState
    let tints: IntervalTints
    @PixelTheme private var px

    var body: some View {
        let seg = run.current
        let finished = run.status == .finished
        let dim = px.inkDim
        let stageLabel: String? = seg.flatMap { s in
            s.stages > 1 ? (s.stageName.isEmpty ? String(localized: "Stage \(s.stage)") : s.stageName) : nil
        }
        let total = TimerFormat.clock(Int(run.totalMs / 1000))
        let fallback = TimerFormat.clock(Int(run.elapsedMs / 1000)) + " / " + total
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                if finished {
                    PixelText(String(localized: "Total \(total)"), color: dim, rows: 11, cell: 1.5)
                } else {
                    if let stageLabel { PixelText(stageLabel, color: dim, rows: 11, cell: 1.5) }
                    if let seg, seg.rounds >= 2, seg.rounds <= 12 {
                        IntervalPixelRoundPips(round: seg.round, rounds: seg.rounds, current: tints.ink(seg.kind))
                    } else if let seg, seg.rounds > 0 {
                        PixelText("\(seg.round)/\(seg.rounds)", color: dim, rows: 11, cell: 1.5)
                    } else if stageLabel == nil {
                        PixelText(fallback, color: dim, rows: 11, cell: 1.5)
                    }
                }
            }
            Spacer(minLength: 8)
            if !finished {
                HStack(spacing: 0) {
                    if let next = run.next {
                        PixelText(String(localized: "Next "), color: dim, rows: 11, cell: 1.5)
                        PixelText(next.kind.title, color: tints.ink(next.kind), rows: 11, cell: 1.5)
                        Spacer().frame(width: 5)
                        PixelDigits(TimerFormat.clock(next.seconds), color: dim, cell: 1.5)
                    } else {
                        PixelText(String(localized: "Last one"), color: dim, rows: 11, cell: 1.5)
                    }
                }
            }
        }
        .frame(height: 20)
    }
}
