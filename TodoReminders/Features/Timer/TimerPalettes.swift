import SwiftUI

/// The full list of timer looks (exact port of Android `TimerPalettes`, `twoTone()` and the custom palette ids).
enum TimerPalettes {
    /// Two-tone pairings: one face colour plus a single accent. Black & Orange stays the default.
    static let all: [TimerPalette] = [
        TimerPalette(id: "black_orange", zh: "黑橙", en: "Black & Orange", solid: true, accent: Color(argb: 0xFFF07F34),
                     disc: Color(argb: 0xFF141414), text: Color(argb: 0xFFF5F2EE),
                     glow: [Color(argb: 0xFFF07F34), Color(argb: 0xFFFFA25C), Color(argb: 0xFFE5602A), Color(argb: 0xFFFFB27A)],
                     bloomL: Color(argb: 0xFFFFC9A0), bloomR: Color(argb: 0xFFFFE0C2)),
        // Reference face 1: steel teal face, near-black rim, orange accent, warm grey text.
        TimerPalette(id: "teal_orange", zh: "青钢橙", en: "Teal & Orange", solid: true, accent: Color(argb: 0xFFDC7C1D),
                     disc: Color(argb: 0xFF28637A), text: Color(argb: 0xFFE1D9D8), rim: Color(argb: 0xFF080E11),
                     glow: [Color(argb: 0xFFDC7C1D), Color(argb: 0xFF316279), Color(argb: 0xFF4B626D), Color(argb: 0xFFE6821B)],
                     bloomL: Color(argb: 0xFFB4D2DE), bloomR: Color(argb: 0xFFFFD9B0)),
        // Reference face 2: signal red face, dark rim, pale warm-grey accent and text.
        TimerPalette(id: "red_cream", zh: "红灰白", en: "Red & Cream", solid: true, accent: Color(argb: 0xFFDAD6D7),
                     disc: Color(argb: 0xFFB20F11), text: Color(argb: 0xFFDAD6D7), rim: Color(argb: 0xFF130E10),
                     glow: [Color(argb: 0xFFD80205), Color(argb: 0xFFC46C6B), Color(argb: 0xFF380C0A), Color(argb: 0xFFC8A8AA)],
                     bloomL: Color(argb: 0xFFF2B8B8), bloomR: Color(argb: 0xFFE8D4D4)),
        // Reference face 3: navy face, near-black rim, tan-gold accent.
        TimerPalette(id: "navy_gold", zh: "海军金", en: "Navy & Gold", solid: true, accent: Color(argb: 0xFFB17E40),
                     disc: Color(argb: 0xFF2C336A), text: Color(argb: 0xFFDDDDDA), rim: Color(argb: 0xFF0A0B0F),
                     glow: [Color(argb: 0xFFB17E40), Color(argb: 0xFF262D5B), Color(argb: 0xFF809A61), Color(argb: 0xFF171E33)],
                     bloomL: Color(argb: 0xFFC6CCEC), bloomR: Color(argb: 0xFFE6D2B0)),
        // Reference face 4: lime face, dark rim and text, orange accent.
        TimerPalette(id: "lime_orange", zh: "荧光绿橙", en: "Lime & Orange", solid: true, accent: Color(argb: 0xFFDC7C1D),
                     disc: Color(argb: 0xFF8BF55C), text: Color(argb: 0xFF0B0E0D), rim: Color(argb: 0xFF0B0E0D),
                     glow: [Color(argb: 0xFFDC7C1D), Color(argb: 0xFF5EB34D), Color(argb: 0xFF82EA58), Color(argb: 0xFF305B2F)],
                     bloomL: Color(argb: 0xFFC8F5B4), bloomR: Color(argb: 0xFFFFD9B0)),
        // Reference face 5: violet face, dark rim, orange accent.
        TimerPalette(id: "purple_orange", zh: "紫橙", en: "Purple & Orange", solid: true, accent: Color(argb: 0xFFE6821B),
                     disc: Color(argb: 0xFF603685), text: Color(argb: 0xFFE3E1DF), rim: Color(argb: 0xFF110B18),
                     glow: [Color(argb: 0xFFE6821B), Color(argb: 0xFF562F74), Color(argb: 0xFF5EA5BD), Color(argb: 0xFF58367A)],
                     bloomL: Color(argb: 0xFFD2BCE6), bloomR: Color(argb: 0xFFFFD9B0)),
        TimerPalette(id: "black_blue", zh: "黑蓝", en: "Black & Blue", solid: true, accent: Color(argb: 0xFF0A84FF),
                     disc: Color(argb: 0xFF121317), text: Color(argb: 0xFFF5F6F8),
                     glow: [Color(argb: 0xFF0A84FF), Color(argb: 0xFF5AA8FF), Color(argb: 0xFF2F6BFF), Color(argb: 0xFF7FB8FF)],
                     bloomL: Color(argb: 0xFFB4CEFF), bloomR: Color(argb: 0xFFC8DBFF)),
        TimerPalette(id: "mist_blue", zh: "雾灰蓝", en: "Mist & Blue", solid: true, accent: Color(argb: 0xFF0A84FF),
                     disc: Color(argb: 0xFFDDDFE5), text: Color(argb: 0xFF1C1C1E),
                     glow: [Color(argb: 0xFF8FB8FF), Color(argb: 0xFFB4C4E0), Color(argb: 0xFF9DCBFF), Color(argb: 0xFFC8D2E6)],
                     bloomL: Color(argb: 0xFFD5DCEC), bloomR: Color(argb: 0xFFE6E8F0)),
        TimerPalette(id: "apple", zh: "玻璃·苹果蓝", en: "Glass Blue", solid: false, accent: Color(argb: 0xFF0A84FF),
                     glow: [Color(argb: 0xFF8FB8FF), Color(argb: 0xFFB7A6FF), Color(argb: 0xFF9DCBFF), Color(argb: 0xFFA4C6FF)],
                     bloomL: Color(argb: 0xFFB4CEFF), bloomR: Color(argb: 0xFFD2C4FF)),
        // Muted pairings taken from everyday objects (enamel, paper, leather, kitchen timers).
        twoTone("white_orange", zh: "白橙", en: "White & Orange", face: 0xFFF3F1EC, accent: 0xFFE8692B),
        twoTone("cream_forest", zh: "奶油墨绿", en: "Cream & Forest", face: 0xFFEAE3D2, accent: 0xFF2F5D46),
        twoTone("sand_terracotta", zh: "沙色陶红", en: "Sand & Clay", face: 0xFFD8C6A5, accent: 0xFFB0502C),
        twoTone("ivory_navy", zh: "象牙藏青", en: "Ivory & Navy", face: 0xFFEEE8DA, accent: 0xFF22325A),
        twoTone("charcoal_mustard", zh: "炭灰芥黄", en: "Charcoal & Mustard", face: 0xFF2E2F31, accent: 0xFFD6A12E),
        twoTone("graphite_red", zh: "石墨红", en: "Graphite & Red", face: 0xFF3A3B3E, accent: 0xFFCB3A2E),
        twoTone("olive_cream", zh: "橄榄奶白", en: "Olive & Cream", face: 0xFF4F5638, accent: 0xFFE6DCC2),
        twoTone("coffee_cream", zh: "咖啡奶白", en: "Coffee & Cream", face: 0xFF5A3F2C, accent: 0xFFE9D9C1),
        twoTone("sage_white", zh: "灰绿白", en: "Sage & White", face: 0xFF93A48C, accent: 0xFFF6F3EB),
        twoTone("wine_sand", zh: "酒红沙色", en: "Wine & Sand", face: 0xFF6B2532, accent: 0xFFD9BF95),
    ]

    static var defaultPalette: TimerPalette { all[0] }

    // MARK: - Custom palettes

    static let customPrefix = "custom:"
    static let defaultCustomFace: UInt32 = 0xFFF3F1EC
    static let defaultCustomAccent: UInt32 = 0xFF2F5D46

    /// The palette id that stores a user-made pairing: `custom:FFRRGGBB:FFRRGGBB` (face, accent).
    static func customId(face: UInt32, accent: UInt32) -> String {
        customPrefix + hex(face | 0xFF000000) + ":" + hex(accent | 0xFF000000)
    }

    static func customId(face: Color, accent: Color) -> String {
        customId(face: argb(of: face), accent: argb(of: accent))
    }

    /// Face and accent of a custom palette id, or nil if `id` is not one.
    static func parseCustom(_ id: String?) -> (face: UInt32, accent: UInt32)? {
        guard let id, id.hasPrefix(customPrefix) else { return nil }
        let parts = id.dropFirst(customPrefix.count).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let f = UInt32(parts[0], radix: 16), let a = UInt32(parts[1], radix: 16) else { return nil }
        return (f | 0xFF000000, a | 0xFF000000)
    }

    static func isCustom(_ id: String?) -> Bool { id?.hasPrefix(customPrefix) == true }

    /// Android `timerPaletteOf`: a preset by id, a custom pairing, or the default.
    static func palette(id: String?) -> TimerPalette {
        if let p = all.first(where: { $0.id == id }) { return p }
        guard let id, let custom = parseCustom(id) else { return all[0] }
        return twoTone(id, zh: "自定义", en: "Custom", face: custom.face, accent: custom.accent)
    }

    // MARK: - Two-tone derivation

    /// A solid two-tone palette built from just a face and an accent colour; the rest is derived (Android twoTone()).
    static func twoTone(_ id: String, zh: String, en: String, face: UInt32, accent: UInt32) -> TimerPalette {
        let f = RGB(argb: face), a = RGB(argb: accent)
        let light = f.lum > 0.55
        let text = light ? RGB.lerp(f, RGB(argb: 0xFF16171A), 0.86) : RGB.lerp(f, RGB(argb: 0xFFF7F4EE), 0.88)
        let rim = light ? RGB.lerp(f, .black, 0.55) : RGB.lerp(f, .black, 0.6)
        return TimerPalette(
            id: id, zh: zh, en: en, solid: true, accent: a.color,
            disc: f.color, text: text.color, rim: rim.color,
            glow: [a.color, RGB.lerp(a, .white, 0.25).color, RGB.lerp(a, f, 0.35).color, RGB.lerp(f, a, 0.25).color],
            bloomL: RGB.lerp(f, .white, 0.6).color, bloomR: RGB.lerp(a, .white, 0.7).color
        )
    }

    // MARK: - Helpers

    private static func hex(_ v: UInt32) -> String {
        let s = String(v, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, 8 - s.count)) + s
    }

    /// Opaque ARGB of a SwiftUI colour.
    static func argb(of color: Color) -> UInt32 {
        let c = color.rgba
        func byte(_ v: Double) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return 0xFF000000 | (byte(c.r) << 16) | (byte(c.g) << 8) | byte(c.b)
    }

    /// sRGB triple with Compose's `lerp(Color, Color, f)` semantics (interpolated in Oklab).
    struct RGB {
        var r: Double, g: Double, b: Double

        static let black = RGB(r: 0, g: 0, b: 0)
        static let white = RGB(r: 1, g: 1, b: 1)

        init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }
        init(argb: UInt32) {
            r = Double((argb >> 16) & 0xFF) / 255
            g = Double((argb >> 8) & 0xFF) / 255
            b = Double(argb & 0xFF) / 255
        }

        var lum: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
        var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }

        private static func toLinear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        private static func toGamma(_ c: Double) -> Double {
            let v = c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
            return min(max(v, 0), 1)
        }

        private var oklab: (l: Double, a: Double, b: Double) {
            let lr = Self.toLinear(r), lg = Self.toLinear(g), lb = Self.toLinear(b)
            let l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
            let m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
            let s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
            return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
        }

        private static func fromOklab(_ L: Double, _ A: Double, _ B: Double) -> RGB {
            let l0 = L + 0.3963377774 * A + 0.2158037573 * B
            let m0 = L - 0.1055613458 * A - 0.0638541728 * B
            let s0 = L - 0.0894841775 * A - 1.2914855480 * B
            let l = l0 * l0 * l0, m = m0 * m0 * m0, s = s0 * s0 * s0
            return RGB(r: toGamma(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                       g: toGamma(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                       b: toGamma(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
        }

        static func lerp(_ x: RGB, _ y: RGB, _ t: Double) -> RGB {
            let p = x.oklab, q = y.oklab
            return fromOklab(p.l + (q.l - p.l) * t, p.a + (q.a - p.a) * t, p.b + (q.b - p.b) * t)
        }
    }
}

extension TimerPalette {
    /// Display name (English; localized later).
    var displayName: String { NSLocalizedString(en, bundle: AppLanguage.stringsBundle, comment: "Timer palette name") }

    /// Android `navTint()`: the accent, or the face colour if the accent is too pale for a bar.
    var navTint: Color {
        if solid, accent.luminance > 0.7, let disc { return disc }
        return accent
    }
}
