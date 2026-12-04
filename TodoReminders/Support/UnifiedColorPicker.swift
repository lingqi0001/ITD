import SwiftUI
import UIKit

/// 25 cohesive 12-color palettes shared across all single-color pickers in the app.
/// Index 0 is the classic Apple Reminders palette (`ListPalette.colors`); palettes 1..24
/// expand the 24 themed sets to 12 harmonious shades each (overview shows 8, detail shows all 12).
enum ColorPaletteCatalog {
    static let palettes: [[UInt32]] = [
        // 01 Classic default (same 12 colors as ListPalette.colors)
        ListPalette.colors,
        // 02 Morandi Mist
        [0xFFB49C98, 0xFF9DA894, 0xFFB4A68E, 0xFF97A6B0, 0xFFAE9DAD, 0xFF97ACA4,
         0xFFB8A08A, 0xFFA09DB4, 0xFFB898A2, 0xFFA6AC90, 0xFF8FA4AE, 0xFFA6968D],
        // 03 Milk Pastel
        [0xFFF4D3CF, 0xFFF6DFC4, 0xFFF1E9C6, 0xFFDCE8CC, 0xFFCCE6DD, 0xFFCCDDEB,
         0xFFDCD5EC, 0xFFF0D4E2, 0xFFF7D6C8, 0xFFD4E8D4, 0xFFD2E3F0, 0xFFEAD2E4],
        // 04 Nezumi
        [0xFFA88F8C, 0xFF89917F, 0xFF978896, 0xFF7F939B, 0xFFA2927C, 0xFF869A92,
         0xFFA28883, 0xFF8C8AA2, 0xFF9E8990, 0xFF919982, 0xFF7C8F9E, 0xFF9A8D84],
        // 05 Song Glaze
        [0xFFB3CDBA, 0xFFC3CDA9, 0xFFAFC8CC, 0xFFAFBDD3, 0xFFD3B2AF, 0xFFD7CA9F,
         0xFFBFB0C9, 0xFFD9C7A6, 0xFFA7C7C0, 0xFFCBBFA8, 0xFFB8C3D4, 0xFFCCAAB3],
        // 06 Soft Dunhuang
        [0xFFD8A595, 0xFF9CC0B3, 0xFF9EADCB, 0xFFDBBF8C, 0xFFC9A08A, 0xFF97BBC8,
         0xFFC9AEC2, 0xFFD2CABA, 0xFFD4B192, 0xFFA9BF9E, 0xFFAD9EC4, 0xFFCE9EA6],
        // 07 Autumn Earth
        [0xFFC08A70, 0xFFC2A066, 0xFFA09D68, 0xFF8C9A72, 0xFFB5847A, 0xFFB79E80,
         0xFFAE7F66, 0xFFBFAA78, 0xFF998772, 0xFF7F947E, 0xFFA68B92, 0xFF7F929A],
        // 08 Nordic Frost
        [0xFFC6D3DE, 0xFFC3D9D4, 0xFFCED8C6, 0xFFDDD6C7, 0xFFE0CFCF, 0xFFD4CDDE,
         0xFFC3D2D9, 0xFFD6D4CC, 0xFFC8D6CD, 0xFFDFD1C9, 0xFFD8CED8, 0xFFBCCCD4],
        // 09 Herbal Tea
        [0xFFDDB6A8, 0xFFD9C893, 0xFFBBCCA7, 0xFFC6B5D2, 0xFFE4C29F, 0xFFAFC5C7,
         0xFFD9AEBB, 0xFFCDB79E, 0xFFC8C9A0, 0xFFB8BFC9, 0xFFD4A9A6, 0xFFCEB6C4],
        // 10 Midnight Muted
        [0xFF5E4C61, 0xFF4B5F58, 0xFF6A5B46, 0xFF48586F, 0xFF6B4C4A, 0xFF4C6469,
         0xFF5D6249, 0xFF56506F, 0xFF634C57, 0xFF4D5E4C, 0xFF475A66, 0xFF5E544C],
        // 11 Neon Candy
        [0xFFD8FF5A, 0xFF5CFFCB, 0xFF6ADFFF, 0xFFFF7EC0, 0xFFFFC14D, 0xFFC4A0FF,
         0xFFFF8F70, 0xFFA6FF78, 0xFFFFE854, 0xFF6E9EFF, 0xFFFF6E8A, 0xFF5EEBFF],
        // 12 Risograph
        [0xFFE8566B, 0xFFF08A3E, 0xFFE6B42E, 0xFF5AA36E, 0xFF2B9A98, 0xFF3C72B8,
         0xFF7A5AA6, 0xFFD0609E, 0xFFE36B52, 0xFF8BB34D, 0xFF4B8CC9, 0xFFA85A9E],
        // 13 Chinese Heavy Pigment
        [0xFF9D2B35, 0xFFC98F2C, 0xFF1F6A8D, 0xFF2E7A58, 0xFF5A4469, 0xFF9A5A36,
         0xFF2D3F6C, 0xFF8F8130, 0xFFB84A39, 0xFF3D7A75, 0xFF7B3B5C, 0xFF5C6F38],
        // 14 Gemstone
        [0xFF1E7A5E, 0xFF2A529E, 0xFFA82A43, 0xFF6D3F90, 0xFFC7842A, 0xFF2F8C8F,
         0xFF8C3459, 0xFFA08A24, 0xFFB85A2E, 0xFF3C7A42, 0xFF444C96, 0xFF7A5238],
        // 15 Velvet Autumn
        [0xFF8E3D3A, 0xFFA65F2D, 0xFF9B7C30, 0xFF5F6C34, 0xFF2F5E58, 0xFF35517B,
         0xFF5B4076, 0xFF7B3C5F, 0xFF7D4D38, 0xFF446B4C, 0xFF3E687A, 0xFF6E4B6E],
        // 16 Mid-Century
        [0xFFC8582E, 0xFFD8A33B, 0xFF7A8C3A, 0xFF2C7A79, 0xFF2E5E8C, 0xFF8F3F30,
         0xFFB47A48, 0xFF56636F, 0xFFD17A34, 0xFF538253, 0xFF6A5A8C, 0xFFB85A6A],
        // 17 Spice Market
        [0xFFDC9E2A, 0xFFC04B2D, 0xFF8E3042, 0xFFA47A3F, 0xFF7A9A50, 0xFF2F4D7A,
         0xFFC46B78, 0xFF5E8A84, 0xFFCF6D32, 0xFF4B7A58, 0xFF6D4E7A, 0xFF3B748C],
        // 18 Cloisonné
        [0xFF1F5FA8, 0xFF23889A, 0xFFC9483C, 0xFFD9A23B, 0xFF3E8F5A, 0xFF7A50A0,
         0xFFE07A5F, 0xFF2E3F7A, 0xFFB83B68, 0xFF2B7AB8, 0xFF8DA336, 0xFF8C583C],
        // 19 Tropical
        [0xFFF2665A, 0xFFF7A23A, 0xFFEBC93A, 0xFF76BF4E, 0xFF20AE9C, 0xFF3A8CD6,
         0xFF9070DC, 0xFFEE6DA6, 0xFFFF7F5C, 0xFFA9CF46, 0xFF2BBCE0, 0xFFC86BD6],
        // 20 Gelato
        [0xFF9CC46A, 0xFFE86F86, 0xFFF5B347, 0xFF7E8FD8, 0xFFC79A6A, 0xFF5EC2B5,
         0xFFE8936A, 0xFFB47FC8, 0xFFF2D25C, 0xFF6AB8DE, 0xFF77C48B, 0xFFE876A8],
        // 21 Highlighter
        [0xFFFFE14A, 0xFFFF9F45, 0xFFFF6B9C, 0xFFC47DFF, 0xFF5ED6FF, 0xFF45F0B4,
         0xFFB8F548, 0xFFFF6060, 0xFF7CF25A, 0xFF6E9EFF, 0xFFFF85D4, 0xFFFFC445],
        // 22 Sunset Gradient
        [0xFFD9455F, 0xFFE5605A, 0xFFEE7D52, 0xFFF29C4C, 0xFFF0BA4E, 0xFFC25E85,
         0xFF9A5A9C, 0xFF6E5AA6, 0xFFEB4D76, 0xFFF5A664, 0xFFA8548C, 0xFF4F649E],
        // 23 Ocean Depth
        [0xFF1D4E89, 0xFF1F6E9C, 0xFF2A8EAB, 0xFF36AC9F, 0xFF4FBD8A, 0xFF3D7FC2,
         0xFF5B6FB5, 0xFF2C9AC2, 0xFF245F7D, 0xFF339982, 0xFF4D8CD9, 0xFF6465A8],
        // 24 Forest Canopy
        [0xFF2F6B45, 0xFF4C8A3E, 0xFF7A9A3A, 0xFF3E7F74, 0xFFA28A3A, 0xFF8C6A3E,
         0xFF5C7A5A, 0xFF6E8F2E, 0xFF2B5C4E, 0xFF68824B, 0xFF7A5A46, 0xFF4A7A68],
        // 25 Berry Jam
        [0xFFB83A5A, 0xFF7A3A6E, 0xFFC4453E, 0xFFD27B3A, 0xFFA2448C, 0xFF5A4C8E,
         0xFFC84E72, 0xFF8E5A3C, 0xFF9E2F4C, 0xFFC99038, 0xFF6E447D, 0xFFB85A60],
    ]

    static func argb(of color: Color) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return 0xFF00_0000 | (byte(r) << 16) | (byte(g) << 8) | byte(b)
    }
}

/// Core palette selector body:
/// - Default overview: top horizontal row shows all 12 classic colors, followed by a 2-column list of
///   the remaining 24 palettes (each showing 8 preview dots) with thin dividers and zero labels.
/// - Tapping any palette pushes into an adaptive 6/5/4-column grid displaying all 12 shades of that palette.
struct UnifiedColorPaletteBody: View {
    let selectedArgb: UInt32?
    var allowsClear: Bool = false
    let onSelect: (UInt32?) -> Void

    @State private var expandedPaletteIndex: Int? = nil

    var body: some View {
        Group {
            if let idx = expandedPaletteIndex {
                detailView(for: idx)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else {
                overviewView
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }
        }
        .animation(.snappy(duration: 0.25), value: expandedPaletteIndex)
    }

    private var overviewView: some View {
        VStack(spacing: 0) {
            // Row 1: Classic 12-color horizontal row
            palettePreviewButton(index: 0, fullRow: true)

            // Rows 2..13: 2 columns of 8-dot previews
            ForEach(Array(stride(from: 1, to: ColorPaletteCatalog.palettes.count, by: 2)), id: \.self) { leftIdx in
                rowDivider
                HStack(spacing: 0) {
                    palettePreviewButton(index: leftIdx, fullRow: false)
                    if leftIdx + 1 < ColorPaletteCatalog.palettes.count {
                        Color(uiColor: .separator)
                            .opacity(0.45)
                            .frame(width: 0.5)
                            .padding(.vertical, 8)
                        palettePreviewButton(index: leftIdx + 1, fullRow: false)
                    }
                }
            }
        }
    }

    private var rowDivider: some View {
        Color(uiColor: .separator)
            .opacity(0.45)
            .frame(height: 0.5)
            .padding(.horizontal, 16)
    }

    private func palettePreviewButton(index: Int, fullRow: Bool) -> some View {
        let allColors = ColorPaletteCatalog.palettes[index]
        let previewColors = index == 0 ? allColors : Array(allColors.prefix(8))
        let normalizedSelected = selectedArgb.map { $0 | 0xFF00_0000 }
        let selectedInTail = index > 0 && normalizedSelected.map { sel in
            allColors.dropFirst(8).contains { ($0 | 0xFF00_0000) == sel }
        } ?? false

        return Button {
            expandedPaletteIndex = index
        } label: {
            HStack(spacing: fullRow ? 0 : 3.5) {
                ForEach(Array(previewColors.enumerated()), id: \.offset) { offset, argb in
                    if fullRow && offset > 0 {
                        Spacer(minLength: 2)
                    }
                    let isActive = normalizedSelected == (argb | 0xFF00_0000)
                    Circle()
                        .fill(Color(argb: argb))
                        .overlay {
                            Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        }
                        .aspectRatio(1, contentMode: .fit)
                        .frame(minWidth: fullRow ? 12 : 9, maxWidth: fullRow ? 18 : 15)
                        .overlay {
                            if isActive {
                                Circle()
                                    .strokeBorder(Color(.systemGray2), lineWidth: 1.5)
                                    .padding(-2.5)
                            }
                        }
                }
            }
            .padding(.horizontal, fullRow ? 16 : 10)
            .padding(.vertical, fullRow ? 13 : 11)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .topTrailing) {
                if selectedInTail {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 4, height: 4)
                        .padding(6)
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
                    expandedPaletteIndex = nil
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
            .padding(.horizontal, 16)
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
