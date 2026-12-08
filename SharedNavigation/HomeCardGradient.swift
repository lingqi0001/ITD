import SwiftUI
#if !os(watchOS)
import UIKit
#endif

/// Matches SmartCardContent and smartCardGradientForColor on Android.
struct HomeCardGradient: View {
    let colors: [Color]
    var centerX: CGFloat = 0.28
    var selected = false
    var cornerRadius: CGFloat = 16
    #if !os(watchOS)
    @Environment(\.isPixel) private var isPixel
    #endif

    var body: some View {
        #if os(watchOS)
        gradient.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        #else
        if isPixel {
            HomePixelCardSurface(colors: colors, selected: selected)
        } else {
            gradient.pixelAwareClip(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        #endif
    }

    private var gradient: some View {
        GeometryReader { geometry in
            RadialGradient(
                gradient: Gradient(stops: [
                    .init(color: colors[0], location: 0),
                    .init(color: colors[1], location: 0.42),
                    .init(color: colors[2], location: 1)
                ]),
                center: UnitPoint(x: centerX, y: 0.35),
                startRadius: 0,
                endRadius: max(geometry.size.width * 0.90, 0.001)
            )
        }
    }
}

struct HomeCardPalette {
    let colors: [Color]
    let centerX: CGFloat

    static let darkInk = Color(argb: 0xFF0B0F14)

    static func luma(of color: Color) -> Double {
        #if os(watchOS)
        let resolved = color.resolve(in: EnvironmentValues())
        return 0.2126 * Double(resolved.red) + 0.7152 * Double(resolved.green) + 0.0722 * Double(resolved.blue)
        #else
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0 }
        return 0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)
        #endif
    }

    /// True when the card's middle gradient stop (also the pixel skin fill) is light enough that dark text reads better.
    static func isLightGradient(_ colors: [Color]) -> Bool {
        guard let mid = colors.dropFirst().first ?? colors.first else { return false }
        return luma(of: mid) > 0.78
    }

    var isLight: Bool { Self.isLightGradient(colors) }

    static func forList(_ argb: UInt32) -> HomeCardPalette {
        let values: [UInt32]
        switch argb {
        case 0xFFFF3B30, 0xFFFF453A: values = [0xFFF59C9C, 0xFFEE8486, 0xFFE36C6E]
        case 0xFFFF9500, 0xFFFF9F0A: values = [0xFFF8D174, 0xFFF2BF5C, 0xFFE8AA44]
        case 0xFFFFCC00, 0xFFFFD60A: values = [0xFFFAE27C, 0xFFF4D45E, 0xFFEAC242]
        case 0xFF34C759, 0xFF30D158: values = [0xFF9FE3B3, 0xFF8CD8A1, 0xFF71C789]
        case 0xFF5AC8FA, 0xFF64D2FF: values = [0xFF9AE0FC, 0xFF82D2F7, 0xFF64C0EE]
        case 0xFF007AFF, 0xFF0A84FF: values = [0xFF7AC6FC, 0xFF65B6F2, 0xFF4E9FE7]
        case 0xFF5856D6, 0xFF5E5CE6: values = [0xFFA9A8EE, 0xFF9391E6, 0xFF7B79DB]
        case 0xFFFF2D55, 0xFFFF375F, 0xFFFF5C7C, 0xFFFF6482: values = [0xFFF193B4, 0xFFEB7EA3, 0xFFE1658C]
        case 0xFFAF52DE, 0xFFBF5AF2: values = [0xFFDEC1F2, 0xFFCE9FE9, 0xFFBD85DD]
        case 0xFFA2845E, 0xFFAC8E68: values = [0xFFD9C3A6, 0xFFCBB08E, 0xFFBA9B76]
        case 0xFF5E646A, 0xFF5B626A, 0xFF686E75: values = [0xFFA8B0B7, 0xFF969EA6, 0xFF818991]
        case 0xFFC69C8E, 0xFFD49B92, 0xFFE0A39A: values = [0xFFECC2BA, 0xFFE1AFA6, 0xFFD3998F]
        default:
            let (hue, saturation, brightness) = hsb(of: argb)
            func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
                min(max(value, low), high)
            }
            return HomeCardPalette(colors: [
                Color(hue: hue, saturation: clamp(saturation * 0.45, 0.06, 0.55), brightness: max(brightness, 0.95)),
                Color(hue: hue, saturation: clamp(saturation * 0.56, 0.08, 0.65), brightness: clamp(brightness * 0.94, 0.84, 0.93)),
                Color(hue: hue, saturation: clamp(saturation * 0.66, 0.10, 0.75), brightness: clamp(brightness * 0.87, 0.76, 0.88))
            ], centerX: 0.28)
        }
        let assigned: [UInt32] = [0xFF9FE3B3, 0xFF8CD8A1, 0xFF71C789]
        return HomeCardPalette(colors: values.map { Color(argb: $0) }, centerX: values == assigned ? 0.25 : 0.28)
    }

    private static func hsb(of argb: UInt32) -> (Double, Double, Double) {
        let red = Double((argb >> 16) & 255) / 255
        let green = Double((argb >> 8) & 255) / 255
        let blue = Double(argb & 255) / 255
        let brightness = max(red, green, blue)
        let chroma = brightness - min(red, green, blue)
        guard chroma > 0 else { return (0, 0, brightness) }

        let sector: Double
        if brightness == red {
            sector = (green - blue) / chroma
        } else if brightness == green {
            sector = (blue - red) / chroma + 2
        } else {
            sector = (red - green) / chroma + 4
        }
        return ((sector < 0 ? sector + 6 : sector) / 6, chroma / brightness, brightness)
    }
}

extension Color {
    init(argb: UInt32) {
        self.init(
            .sRGB,
            red: Double((argb >> 16) & 0xFF) / 255,
            green: Double((argb >> 8) & 0xFF) / 255,
            blue: Double(argb & 0xFF) / 255,
            opacity: Double((argb >> 24) & 0xFF) / 255
        )
    }
}
