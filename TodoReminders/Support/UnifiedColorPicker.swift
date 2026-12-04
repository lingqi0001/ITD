import SwiftUI
import UIKit

/// 13 cohesive 12-color palettes shared across all single-color pickers in the app:
/// Index 0 is the classic Apple Reminders palette (`ListPalette.colors`); indices 1..12 are the
/// curated 12-color themed sets (overview shows 8 dots per themed set, detail shows all 12).
enum ColorPaletteCatalog {
    static let palettes: [[UInt32]] = [
        // 01 Classic default (same 12 colors as ListPalette.colors)
        ListPalette.colors,
        // 02 Milk Pastel
        [0xFFF4D3CF, 0xFFF6DFC4, 0xFFF1E9C6, 0xFFDCE8CC, 0xFFCCE6DD, 0xFFCCDDEB,
         0xFFDCD5EC, 0xFFF0D4E2, 0xFFF7D6C8, 0xFFD4E8D4, 0xFFD2E3F0, 0xFFEAD2E4],
        // 03 Nezumi
        [0xFFA88F8C, 0xFF89917F, 0xFF978896, 0xFF7F939B, 0xFFA2927C, 0xFF869A92,
         0xFFA28883, 0xFF8C8AA2, 0xFF9E8990, 0xFF919982, 0xFF7C8F9E, 0xFF9A8D84],
        // 04 Song Glaze
        [0xFFB3CDBA, 0xFFC3CDA9, 0xFFAFC8CC, 0xFFAFBDD3, 0xFFD3B2AF, 0xFFD7CA9F,
         0xFFBFB0C9, 0xFFD9C7A6, 0xFFA7C7C0, 0xFFCBBFA8, 0xFFB8C3D4, 0xFFCCAAB3],
        // 05 Autumn Earth
        [0xFFC08A70, 0xFFC2A066, 0xFFA09D68, 0xFF8C9A72, 0xFFB5847A, 0xFFB79E80,
         0xFFAE7F66, 0xFFBFAA78, 0xFF998772, 0xFF7F947E, 0xFFA68B92, 0xFF7F929A],
        // 06 Neon Candy
        [0xFFD8FF5A, 0xFF5CFFCB, 0xFF6ADFFF, 0xFFFF7EC0, 0xFFFFC14D, 0xFFC4A0FF,
         0xFFFF8F70, 0xFFA6FF78, 0xFFFFE854, 0xFF6E9EFF, 0xFFFF6E8A, 0xFF5EEBFF],
        // 07 Risograph
        [0xFFE8566B, 0xFFF08A3E, 0xFFE6B42E, 0xFF5AA36E, 0xFF2B9A98, 0xFF3C72B8,
         0xFF7A5AA6, 0xFFD0609E, 0xFFE36B52, 0xFF8BB34D, 0xFF4B8CC9, 0xFFA85A9E],
        // 08 Chinese Heavy Pigment
        [0xFF9D2B35, 0xFFC98F2C, 0xFF1F6A8D, 0xFF2E7A58, 0xFF5A4469, 0xFF9A5A36,
         0xFF2D3F6C, 0xFF8F8130, 0xFFB84A39, 0xFF3D7A75, 0xFF7B3B5C, 0xFF5C6F38],
        // 09 Mid-Century
        [0xFFC8582E, 0xFFD8A33B, 0xFF7A8C3A, 0xFF2C7A79, 0xFF2E5E8C, 0xFF8F3F30,
         0xFFB47A48, 0xFF56636F, 0xFFD17A34, 0xFF538253, 0xFF6A5A8C, 0xFFB85A6A],
        // 10 Cloisonne
        [0xFF1F5FA8, 0xFF23889A, 0xFFC9483C, 0xFFD9A23B, 0xFF3E8F5A, 0xFF7A50A0,
         0xFFE07A5F, 0xFF2E3F7A, 0xFFB83B68, 0xFF2B7AB8, 0xFF8DA336, 0xFF8C583C],
        // 11 Tropical
        [0xFFF2665A, 0xFFF7A23A, 0xFFEBC93A, 0xFF76BF4E, 0xFF20AE9C, 0xFF3A8CD6,
         0xFF9070DC, 0xFFEE6DA6, 0xFFFF7F5C, 0xFFA9CF46, 0xFF2BBCE0, 0xFFC86BD6],
        // 12 Highlighter
        [0xFFFFE14A, 0xFFFF9F45, 0xFFFF6B9C, 0xFFC47DFF, 0xFF5ED6FF, 0xFF45F0B4,
         0xFFB8F548, 0xFFFF6060, 0xFF7CF25A, 0xFF6E9EFF, 0xFFFF85D4, 0xFFFFC445],
        // 13 Sunset Gradient
        [0xFFD9455F, 0xFFE5605A, 0xFFEE7D52, 0xFFF29C4C, 0xFFF0BA4E, 0xFFC25E85,
         0xFF9A5A9C, 0xFF6E5AA6, 0xFFEB4D76, 0xFFF5A664, 0xFFA8548C, 0xFF4F649E],
    ]

    static func argb(of color: Color) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return 0xFF00_0000 | (byte(r) << 16) | (byte(g) << 8) | byte(b)
    }
}

/// Core palette selector body:
/// - Default overview: top horizontal row shows all 12 classic colors aligned edge-to-edge with the
///   2-column list of 12 themed palettes (8 preview dots each) below, separated by thin dividers.
/// - Tapping any palette smoothly contracts/slides into an adaptive 6/5/4-column grid of all 12 colors,
///   and tapping back smoothly expands back to the overview so sibling rows/sections move together.
struct UnifiedColorPaletteBody: View {
    let selectedArgb: UInt32?
    var allowsClear: Bool = false
    let onSelect: (UInt32?) -> Void

    @State private var expandedPaletteIndex: Int? = nil
    @State private var cardWidth: CGFloat = 353
    @State private var overviewHeight: CGFloat = 0
    @State private var detailHeight: CGFloat = 0

    private let horizontalInset: CGFloat = 16
    private let columnGap: CGFloat = 24
    private let transitionAnim: Animation = .spring(response: 0.34, dampingFraction: 0.88)

    private var targetHeight: CGFloat? {
        if let _ = expandedPaletteIndex {
            return detailHeight > 0 ? detailHeight : estimatedDetailHeight
        }
        return overviewHeight > 0 ? overviewHeight : nil
    }

    private var estimatedDetailHeight: CGFloat {
        let gridInner = max(200, cardWidth - 32)
        let columns = max(4, min(6, Int((gridInner + 8) / (44 + 8))))
        let rows = (12 + columns - 1) / columns
        // top bar (40) + grid vertical padding (20) + rows * 44 + gaps * 12
        return 60 + CGFloat(rows) * 44 + CGFloat(max(0, rows - 1)) * 12
    }

    var body: some View {
        Color.clear
            .frame(height: targetHeight)
            .overlay(alignment: .top) {
                ZStack(alignment: .top) {
                    if let idx = expandedPaletteIndex {
                        detailView(for: idx)
                            .background {
                                GeometryReader { geo in
                                    Color.clear
                                        .onAppear { detailHeight = geo.size.height }
                                        .onChange(of: geo.size.height) { _, h in detailHeight = h }
                                }
                            }
                            .transition(
                                .asymmetric(
                                    insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .trailing).combined(with: .opacity)
                                )
                            )
                    } else {
                        overviewView
                            .background {
                                GeometryReader { geo in
                                    Color.clear
                                        .onAppear { overviewHeight = geo.size.height }
                                        .onChange(of: geo.size.height) { _, h in overviewHeight = h }
                                }
                            }
                            .transition(
                                .asymmetric(
                                    insertion: .move(edge: .leading).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)
                                )
                            )
                    }
                }
            }
            .clipped()
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { cardWidth = geo.size.width }
                        .onChange(of: geo.size.width) { _, w in cardWidth = w }
                }
            }
    }

    private var overviewView: some View {
        let innerW = max(200, cardWidth - horizontalInset * 2)
        let classicDot = min(17.5, max(12, (innerW - 11 * 6) / 12))
        let colW = max(90, (innerW - columnGap) / 2)
        let pairDot = min(15, max(9.5, (colW - 7 * 3.5) / 8))

        return VStack(spacing: 0) {
            // Row 1: Classic 12-color horizontal row aligned left/right with the 2-col rows below
            palettePreviewButton(index: 0, fullRow: true, dotSize: classicDot)
                .padding(.horizontal, horizontalInset)

            // Rows 2..7: 2 columns of 8-dot previews
            ForEach(Array(stride(from: 1, to: ColorPaletteCatalog.palettes.count, by: 2)), id: \.self) { leftIdx in
                rowDivider
                HStack(spacing: columnGap) {
                    palettePreviewButton(index: leftIdx, fullRow: false, dotSize: pairDot)
                    if leftIdx + 1 < ColorPaletteCatalog.palettes.count {
                        palettePreviewButton(index: leftIdx + 1, fullRow: false, dotSize: pairDot)
                    }
                }
                .padding(.horizontal, horizontalInset)
                .overlay {
                    Color(uiColor: .separator)
                        .opacity(0.45)
                        .frame(width: 0.5)
                        .padding(.vertical, 8)
                }
            }
        }
    }

    private var rowDivider: some View {
        Color(uiColor: .separator)
            .opacity(0.45)
            .frame(height: 0.5)
            .padding(.horizontal, horizontalInset)
    }

    private func palettePreviewButton(index: Int, fullRow: Bool, dotSize: CGFloat) -> some View {
        let allColors = ColorPaletteCatalog.palettes[index]
        let previewColors = index == 0 ? allColors : Array(allColors.prefix(8))
        let normalizedSelected = selectedArgb.map { $0 | 0xFF00_0000 }
        let selectedInTail = index > 0 && normalizedSelected.map { sel in
            allColors.dropFirst(8).contains { ($0 | 0xFF00_0000) == sel }
        } ?? false

        return Button {
            withAnimation(transitionAnim) {
                expandedPaletteIndex = index
            }
        } label: {
            HStack(spacing: 0) {
                ForEach(Array(previewColors.enumerated()), id: \.offset) { offset, argb in
                    if offset > 0 {
                        Spacer(minLength: 0)
                    }
                    let isActive = normalizedSelected == (argb | 0xFF00_0000)
                    Circle()
                        .fill(Color(argb: argb))
                        .overlay {
                            Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        }
                        .frame(width: dotSize, height: dotSize)
                        .overlay {
                            if isActive {
                                Circle()
                                    .strokeBorder(Color(.systemGray2), lineWidth: 1.5)
                                    .padding(-2.5)
                            }
                        }
                }
            }
            .padding(.vertical, fullRow ? 13 : 11)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .topTrailing) {
                if selectedInTail {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 4, height: 4)
                        .offset(x: 3, y: 4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func detailView(for index: Int) -> some View {
        let colors = ColorPaletteCatalog.palettes[index]
        let normalizedSelected = selectedArgb.map { $0 | 0xFF00_0000 }

        return VStack(spacing: 0) {
            HStack {
                Button {
                    withAnimation(transitionAnim) {
                        expandedPaletteIndex = nil
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Back"))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 2)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44, maximum: 54), spacing: 8)], spacing: 12) {
                ForEach(Array(colors.enumerated()), id: \.offset) { _, argb in
                    let isSelected = normalizedSelected == (argb | 0xFF00_0000)
                    Button {
                        if allowsClear && isSelected {
                            onSelect(nil)
                        } else {
                            onSelect(argb)
                        }
                    } label: {
                        Circle()
                            .fill(Color(argb: argb))
                            .overlay {
                                Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                            }
                            .frame(width: 36, height: 36)
                            .padding(4)
                            .overlay {
                                Circle()
                                    .strokeBorder(Color(.systemGray3), lineWidth: 3)
                                    .opacity(isSelected ? 1 : 0)
                            }
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, horizontalInset)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
    }
}

/// Drop-in rows for any SwiftUI `Form` `Section`: renders the unified palette selector row
/// followed by the native `Custom` (`ColorPicker`) row separated by a standard section divider.
struct UnifiedColorPickerRows: View {
    @Binding private var optionalArgb: UInt32?
    private let allowsClear: Bool
    private let fallbackCustomArgb: UInt32

    init(argb: Binding<UInt32>) {
        _optionalArgb = Binding(
            get: { argb.wrappedValue },
            set: { if let v = $0 { argb.wrappedValue = v } }
        )
        allowsClear = false
        fallbackCustomArgb = argb.wrappedValue
    }

    init(argb: Binding<UInt32?>, allowsClear: Bool = false, fallbackCustomArgb: UInt32 = ListPalette.defaultArgb) {
        _optionalArgb = argb
        self.allowsClear = allowsClear
        self.fallbackCustomArgb = fallbackCustomArgb
    }

    var body: some View {
        UnifiedColorPaletteBody(selectedArgb: optionalArgb, allowsClear: allowsClear) { next in
            optionalArgb = next
        }
        .listRowInsets(EdgeInsets())

        ColorPicker("Custom", selection: customColorBinding, supportsOpacity: false)
    }

    private var customColorBinding: Binding<Color> {
        Binding(
            get: { Color(argb: optionalArgb ?? fallbackCustomArgb) },
            set: { optionalArgb = ColorPaletteCatalog.argb(of: $0) | 0xFF00_0000 }
        )
    }
}

/// Drop-in card content for `VStack`-based custom cards (such as `IntervalEditorView`'s `formSection`).
struct UnifiedColorPickerCard: View {
    @Binding var argb: UInt32?
    var allowsClear: Bool = false
    var fallbackCustomArgb: UInt32 = ListPalette.defaultArgb

    var body: some View {
        VStack(spacing: 0) {
            UnifiedColorPaletteBody(selectedArgb: argb, allowsClear: allowsClear) { next in
                argb = next
            }
            Color(uiColor: .separator)
                .opacity(0.45)
                .frame(height: 0.5)
                .padding(.leading, 16)
            ColorPicker("Custom", selection: customColorBinding, supportsOpacity: false)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
        }
    }

    private var customColorBinding: Binding<Color> {
        Binding(
            get: { Color(argb: argb ?? fallbackCustomArgb) },
            set: { argb = ColorPaletteCatalog.argb(of: $0) | 0xFF00_0000 }
        )
    }
}
