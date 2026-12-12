import SwiftUI
import UIKit

// The shared material system of the countdown preview faces, ported from Android VinylMaterial.kt and
// CountdownFaceMaterial.kt so colour and texture match the Android faces exactly:
//  - VinylMaterialEngine: OKLCH palette engine (gamut mapping, derived lit / mid / shadow tones, WCAG text colors).
//  - FaceMaterialEngine: the presets every face picks from (Vinyl, Deep, Night, LetterPaper, PrintedPaper, PhotoPaper).
//  - FaceTextures: three seeded, seamless grayscale textures (grain / fiber / variation) plus the vinyl paper texture,
//    drawn in soft light at a fixed physical size.
// Every texture, light and shadow strength is multiplied by the global texture weight (CountdownSkinPrefs, 0...2).

// MARK: - Color

/// An sRGB color (0...1 per channel), quantized to 8 bits like Compose's sRGB Color.
struct FaceRGB: Hashable {
    var r: Double
    var g: Double
    var b: Double

    init(r: Double, g: Double, b: Double) {
        func q(_ v: Double) -> Double { (min(max(v, 0), 1) * 255).rounded() / 255 }
        self.r = q(r); self.g = q(g); self.b = q(b)
    }

    init(argb: UInt32) {
        self.init(r: Double((argb >> 16) & 0xFF) / 255, g: Double((argb >> 8) & 0xFF) / 255, b: Double(argb & 0xFF) / 255)
    }

    static let white = FaceRGB(r: 1, g: 1, b: 1)
    static let black = FaceRGB(r: 0, g: 0, b: 0)

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }
    func opacity(_ a: Double) -> Color { Color(.sRGB, red: r, green: g, blue: b, opacity: min(max(a, 0), 1)) }

    /// WCAG relative luminance (Compose Color.luminance()).
    var luminance: Double {
        0.2126 * VinylMaterialEngine.srgbToLinear(r) + 0.7152 * VinylMaterialEngine.srgbToLinear(g) + 0.0722 * VinylMaterialEngine.srgbToLinear(b)
    }
}

struct VinylPalette: Hashable {
    let input: FaceRGB
    let base: FaceRGB
    let lit: FaceRGB
    let mid: FaceRGB
    let shadow: FaceRGB
    let highlight: FaceRGB
    let contactShadow: FaceRGB
    var isLightPaper = false
}

struct VinylTextColors {
    let primaryText: FaceRGB
    let titleText: FaceRGB
    let secondaryText: FaceRGB
    let isLight: Bool
    let scrimAlpha: Double
    let scrimColor: FaceRGB
}

// MARK: - OKLCH palette engine (Android VinylMaterialEngine)

enum VinylMaterialEngine {
    static func srgbToLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    static func linearToSrgb(_ c: Double) -> Double {
        let v = min(max(c, 0), 1)
        return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }

    static func mixLinearRGB(_ a: FaceRGB, _ b: FaceRGB, _ t: Double) -> FaceRGB {
        let k = min(max(t, 0), 1)
        func m(_ x: Double, _ y: Double) -> Double {
            let lx = srgbToLinear(x), ly = srgbToLinear(y)
            return linearToSrgb(lx + (ly - lx) * k)
        }
        return FaceRGB(r: m(a.r, b.r), g: m(a.g, b.g), b: m(a.b, b.b))
    }

    static func colorToOKLCH(_ color: FaceRGB) -> (L: Double, C: Double, H: Double) {
        let r = srgbToLinear(color.r), g = srgbToLinear(color.g), b = srgbToLinear(color.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let C = hypot(A, B)
        if C < 1e-5 { return (L, 0, 0) }
        var H = atan2(B, A) * 180 / .pi
        if H < 0 { H += 360 }
        return (L, C, H)
    }

    private static func oklchToLinearRgb(_ L: Double, _ C: Double, _ H: Double) -> (Double, Double, Double) {
        let rad = H * .pi / 180
        let a = C * cos(rad), b = C * sin(rad)
        let l_ = L + 0.3963377774 * a + 0.2158037573 * b
        let m_ = L - 0.1055613458 * a - 0.0638541728 * b
        let s_ = L - 0.0894841775 * a - 1.2914855480 * b
        let l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_
        return (
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        )
    }

    private static func inSrgbGamut(_ rgb: (Double, Double, Double)) -> Bool {
        let eps = -1e-4
        return rgb.0 >= eps && rgb.0 <= 1 - eps && rgb.1 >= eps && rgb.1 <= 1 - eps && rgb.2 >= eps && rgb.2 <= 1 - eps
    }

    static func gamutMappedOKLCH(_ L: Double, _ C: Double, _ H: Double) -> FaceRGB {
        if L <= 0 { return .black }
        if L >= 1 { return .white }
        var rgb = oklchToLinearRgb(L, C, H)
        if !inSrgbGamut(rgb) {
            var lo = 0.0, hi = C
            for _ in 0..<24 {
                let mid = (lo + hi) * 0.5
                if inSrgbGamut(oklchToLinearRgb(L, mid, H)) { lo = mid } else { hi = mid }
            }
            rgb = oklchToLinearRgb(L, lo, H)
        }
        return FaceRGB(r: linearToSrgb(rgb.0), g: linearToSrgb(rgb.1), b: linearToSrgb(rgb.2))
    }

    static func deriveColor(_ base: FaceRGB, _ deltaL: Double, _ chromaScale: Double) -> FaceRGB {
        let lch = colorToOKLCH(base)
        let baseL = min(max(lch.L, 0.16), 0.86)
        let offset = deltaL >= 0 ? min(deltaL, (0.98 - baseL) * 0.75) : max(deltaL, -(baseL - 0.05) * 0.65)
        return gamutMappedOKLCH(baseL + offset, lch.C * chromaScale, lch.H)
    }

    static func derivePalette(_ baseColor: FaceRGB) -> VinylPalette {
        VinylPalette(
            input: baseColor,
            base: deriveColor(baseColor, 0, 1.00),
            lit: deriveColor(baseColor, 0.12, 1.05),
            mid: deriveColor(baseColor, 0.04, 1.00),
            shadow: deriveColor(baseColor, -0.055, 0.90),
            highlight: deriveColor(baseColor, 0.20, 0.65),
            contactShadow: deriveColor(baseColor, -0.13, 0.75)
        )
    }

    static func deriveSurfacePalette(_ baseColor: FaceRGB) -> VinylPalette {
        let lch = colorToOKLCH(baseColor)
        guard lch.L > 0.88 else { return derivePalette(baseColor) }
        func d(_ deltaL: Double, _ chromaScale: Double) -> FaceRGB {
            gamutMappedOKLCH(min(max(lch.L + deltaL, 0.05), 0.996), lch.C * chromaScale, lch.H)
        }
        return VinylPalette(
            input: baseColor,
            base: gamutMappedOKLCH(lch.L, lch.C, lch.H),
            lit: d(0.022, 0.90),
            mid: d(0.007, 1.00),
            shadow: d(-0.032, 1.05),
            highlight: d(0.04, 0.50),
            contactShadow: d(-0.08, 0.85),
            isLightPaper: true
        )
    }

    /// Light center in unit coordinates for a light angle (225° = top-left, (0.12, 0.10)).
    static func lightCenterForAngle(_ lightAngle: Double) -> CGPoint {
        let a = (lightAngle.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        if abs(a - 225) < 0.01 { return CGPoint(x: 0.12, y: 0.10) }
        let rad = a * .pi / 180
        return CGPoint(x: min(max(0.5 + 0.5374 * cos(rad), 0.04), 0.96), y: min(max(0.5 + 0.5657 * sin(rad), 0.04), 0.96))
    }

    private static func sampleCardBackground(_ p: VinylPalette, _ x: Double, _ y: Double, _ light: CGPoint, aspect: Double = 270.0 / 470.0) -> FaceRGB {
        let dx = (x - light.x) * aspect
        let dy = y - light.y
        let radius = hypot(aspect, 1) * 0.85
        let t = min(max(hypot(dx, dy) / radius, 0), 1)
        var col: FaceRGB
        if t <= 0.40 { col = mixLinearRGB(p.lit, p.mid, t / 0.40) }
        else if t <= 0.72 { col = mixLinearRGB(p.mid, p.base, (t - 0.40) / 0.32) }
        else { col = mixLinearRGB(p.base, p.shadow, (t - 0.72) / 0.28) }
        let edge = hypot((x - 0.5) / 0.44, (y - 0.5) / 0.44)
        if edge > 0.62 {
            col = mixLinearRGB(col, .black, min(max((edge - 0.62) / 0.38, 0), 1) * 0.06)
        }
        return col
    }

    static func contrastRatio(_ a: FaceRGB, _ b: FaceRGB) -> Double {
        let l1 = a.luminance, l2 = b.luminance
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    private static func minimumContrast(_ fg: FaceRGB, _ bgs: [FaceRGB]) -> Double {
        bgs.map { contrastRatio(fg, $0) }.min() ?? .greatestFiniteMagnitude
    }

    static func computeTextColors(_ palette: VinylPalette, _ light: CGPoint, ys: [Double] = [0.68, 0.80, 0.91]) -> VinylTextColors {
        let lightText = FaceRGB(argb: 0xFFF3F0E4)
        let darkText = FaceRGB(argb: 0xFF24241F)
        var area: [FaceRGB] = []
        for y in ys { for x in [0.16, 0.50, 0.84] { area.append(sampleCardBackground(palette, x, y, light)) } }
        var local = sampleCardBackground(palette, 0.50, ys.last ?? 0.88, light)

        let primary = minimumContrast(lightText, area) >= minimumContrast(darkText, area) ? lightText : darkText
        let isLight = primary == lightText
        let scrimBase = isLight ? FaceRGB(argb: 0xFF0B0C0E) : FaceRGB(argb: 0xFFF6F4EC)

        var effective = area
        var scrimAlpha = 0.0
        if minimumContrast(primary, effective) < 4.5 {
            var a = 0.04
            while a <= 0.60 {
                let candidate = area.map { mixLinearRGB($0, scrimBase, a) }
                if minimumContrast(primary, candidate) >= 4.5 {
                    scrimAlpha = a
                    effective = candidate
                    local = mixLinearRGB(local, scrimBase, a)
                    break
                }
                a += 0.04
            }
        }

        var ratio = 0.25
        var secondary = mixLinearRGB(primary, local, ratio)
        while ratio > 0, minimumContrast(secondary, effective) < 4.5 {
            ratio = max(ratio - 0.025, 0)
            secondary = mixLinearRGB(primary, local, ratio)
        }
        var title = mixLinearRGB(primary, local, 0.08)
        if minimumContrast(title, effective) < 4.5 { title = primary }

        return VinylTextColors(primaryText: primary, titleText: title, secondaryText: secondary,
                               isLight: isLight, scrimAlpha: scrimAlpha, scrimColor: scrimBase)
    }

    static func angularHighlight(_ angle: Double, _ center: Double, _ width: Double) -> Double {
        let distance = abs((((angle - center + 540).truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360) - 180)
        let r = distance / width
        return exp(-0.5 * r * r)
    }

    static func reflectionIntensity(_ angle: Double, _ lightAngle: Double, _ strength: Double) -> Double {
        let opp = (lightAngle + 180).truncatingRemainder(dividingBy: 360)
        return strength * (0.20 * angularHighlight(angle, lightAngle, 22) + 0.13 * angularHighlight(angle, opp, 28))
    }
}

// MARK: - Face material presets (Android FaceMaterialEngine)

enum FaceMaterialPreset: Hashable { case vinyl, deep, night, letterPaper, printedPaper, photoPaper }

struct FaceMaterialParams {
    let grain: Double
    let fiber: Double
    let variation: Double
    let light: Double
    let vignette: Double
    let edgeHighlight: Double
    let edgeHighlightWidth: Double
    let edgeShadow: Double
    let edgeShadowWidth: Double
    let contactShadow: Double
    let ambientShadow: Double
    var sheenTop: Double = 0
    var sheenBottom: Double = 0
    var textShadow = false
}

/// Every surface and text color of one material, all derived from one input color through OKLCH.
struct FacePalette {
    let input: FaceRGB
    let paper: FaceRGB
    let lit: FaceRGB
    let mid: FaceRGB
    let shade: FaceRGB
    let edge: FaceRGB
    let stamp: FaceRGB
    let highlight: FaceRGB
    let shadow: FaceRGB
    let primaryText: FaceRGB
    let secondaryText: FaceRGB
    let accent: FaceRGB
    let dash: FaceRGB
    let isLight: Bool
}

struct FaceMaterial {
    let preset: FaceMaterialPreset
    let palette: FacePalette
    let params: FaceMaterialParams
}

enum FaceMaterialEngine {
    private static func lch(_ c: FaceRGB) -> (L: Double, C: Double, H: Double) { VinylMaterialEngine.colorToOKLCH(c) }
    private static func ok(_ l: Double, _ c: Double, _ h: Double) -> FaceRGB {
        VinylMaterialEngine.gamutMappedOKLCH(min(max(l, 0), 1), max(c, 0), h)
    }

    /// OKLCH interpolation; t may exceed 1 (texture weight > 1 extrapolates the light difference).
    static func extrapolate(_ from: FaceRGB, _ to: FaceRGB, _ t: Double) -> FaceRGB {
        if t == 1 { return to }
        if t == 0 { return from }
        let a = lch(from), b = lch(to)
        let hue = b.C < 1e-4 ? a.H : b.H
        return ok(a.L + (b.L - a.L) * t, max(a.C + (b.C - a.C) * t, 0), hue)
    }

    /// The theme color made readable on `background`: hue and chroma kept, lightness stepped until `minRatio`.
    static func readableAccent(_ input: FaceRGB, _ background: FaceRGB, _ minRatio: Double = 3) -> FaceRGB {
        let c = lch(input)
        let bgLight = lch(background).L > 0.6
        var l = c.L
        var col = ok(l, c.C, c.H)
        var guardCount = 0
        while VinylMaterialEngine.contrastRatio(col, background) < minRatio && guardCount < 60 {
            l += bgLight ? -0.015 : 0.015
            col = ok(l, c.C, c.H)
            guardCount += 1
        }
        return col
    }

    static func letterPaper(_ input: FaceRGB) -> FacePalette {
        let c = lch(input)
        let p = min(c.C * 0.12, 0.018), h = c.H
        let paper = ok(0.958, p, h)
        return FacePalette(
            input: input, paper: paper,
            lit: ok(0.978, p * 0.75, h), mid: ok(0.966, p * 0.90, h), shade: ok(0.935, p * 1.10, h),
            edge: ok(0.900, p * 0.85, h), stamp: ok(0.974, p * 0.50, h), highlight: .white,
            shadow: ok(0.30, min(c.C * 0.18, 0.025), h),
            primaryText: ok(0.23, min(c.C * 0.08, 0.012), h),
            secondaryText: ok(0.47, min(c.C * 0.10, 0.018), h),
            accent: readableAccent(input, paper, 3),
            dash: ok(0.958 * 0.82, p * 1.2, h),
            isLight: true
        )
    }

    static func printedPaper(_ input: FaceRGB) -> FacePalette {
        let c = lch(input)
        let neutral = c.C < 0.02
        let h = neutral ? 85 : c.H
        let p = neutral ? 0.012 : min(c.C * 0.10, 0.016)
        let paper = ok(0.954, p, h)
        return FacePalette(
            input: input, paper: paper,
            lit: ok(0.968, p * 0.80, h), mid: ok(0.960, p * 0.92, h), shade: ok(0.938, p * 1.05, h),
            edge: ok(0.870, p * 1.10, h), stamp: ok(0.985, p * 0.45, h), highlight: ok(0.985, p * 0.40, h),
            shadow: ok(0.28, min(c.C * 0.15, 0.020), h),
            primaryText: ok(0.24, min(c.C * 0.06, 0.010), h),
            secondaryText: ok(0.48, min(c.C * 0.08, 0.014), h),
            accent: readableAccent(input, paper, 3),
            dash: ok(0.954 * 0.80, p * 1.25, h),
            isLight: true
        )
    }

    static func photoPaper(_ input: FaceRGB) -> FacePalette {
        let c = lch(input)
        let warm = lch(FaceRGB(argb: 0xFFF7F3E9))
        let tint = c.C < 0.02 ? 0.0 : 0.35
        let h = tint == 0 ? warm.H : c.H
        let p = warm.C * (1 - tint) + min(c.C * 0.08, 0.014) * tint
        let paper = ok(0.962, p, h)
        return FacePalette(
            input: input, paper: paper,
            lit: ok(0.980, p * 0.75, h), mid: ok(0.970, p * 0.90, h), shade: ok(0.940, p * 1.10, h),
            edge: ok(0.890, p * 0.90, h), stamp: ok(0.976, p * 0.5, h), highlight: .white,
            shadow: ok(0.26, 0.012, h),
            primaryText: ok(0.27, min(p * 0.9, 0.012), h),
            secondaryText: ok(0.50, min(p, 0.014), h),
            accent: readableAccent(input, paper, 3),
            dash: ok(0.80, p * 1.2, h),
            isLight: true
        )
    }

    private static func fromVinyl(_ input: FaceRGB, _ v: VinylPalette) -> FacePalette {
        let text = VinylMaterialEngine.computeTextColors(v, VinylMaterialEngine.lightCenterForAngle(225), ys: [0.20, 0.55, 0.88])
        let baseL = lch(v.base).L
        let inLch = lch(input)
        let accent: FaceRGB
        if text.isLight {
            accent = inLch.C < 0.02 ? FaceRGB(argb: 0xFFEDEDF0) : ok(max(baseL + 0.30, 0.80), min(max(inLch.C, 0.06), 0.16), inLch.H)
        } else {
            accent = readableAccent(input, v.base, 3)
        }
        return FacePalette(
            input: input, paper: v.base, lit: v.lit, mid: v.mid, shade: v.shadow,
            edge: v.contactShadow, stamp: v.highlight, highlight: v.highlight,
            shadow: VinylMaterialEngine.mixLinearRGB(FaceRGB(argb: 0xFF080808), v.contactShadow, 0.55),
            primaryText: text.primaryText, secondaryText: text.secondaryText,
            accent: accent, dash: v.contactShadow, isLight: !text.isLight
        )
    }

    /// Vinyl: the theme color with its depth (the same palette as the vinyl record face).
    static func vinyl(_ input: FaceRGB) -> FacePalette { fromVinyl(input, VinylMaterialEngine.derivePalette(input)) }

    /// The theme color pressed down to `targetL`: hue kept, chroma reined in.
    static func deepTinted(_ input: FaceRGB, _ targetL: Double, _ chroma: Double) -> FacePalette {
        let c = lch(input)
        let base = ok(targetL, min(c.C * 0.55, chroma), c.H)
        return fromVinyl(input, VinylMaterialEngine.derivePalette(base))
    }

    static func params(_ preset: FaceMaterialPreset) -> FaceMaterialParams {
        switch preset {
        case .vinyl:
            return FaceMaterialParams(grain: 0.14, fiber: 0.045, variation: 0.020, light: 1, vignette: 0.06,
                                      edgeHighlight: 0.24, edgeHighlightWidth: 1, edgeShadow: 0.18, edgeShadowWidth: 1,
                                      contactShadow: 0.45, ambientShadow: 0.30, textShadow: true)
        case .deep, .night:
            return FaceMaterialParams(grain: 0.13, fiber: 0.045, variation: 0.020, light: 1, vignette: 0.06,
                                      edgeHighlight: 0.18, edgeHighlightWidth: 1, edgeShadow: 0.20, edgeShadowWidth: 1,
                                      contactShadow: 0.50, ambientShadow: 0.32, textShadow: true)
        case .letterPaper:
            return FaceMaterialParams(grain: 0.09, fiber: 0.05, variation: 0.015, light: 1, vignette: 0,
                                      edgeHighlight: 0.35, edgeHighlightWidth: 0.5, edgeShadow: 0.25, edgeShadowWidth: 0.5,
                                      contactShadow: 0.20, ambientShadow: 0.13)
        case .printedPaper:
            return FaceMaterialParams(grain: 0.05, fiber: 0.035, variation: 0.012, light: 0.8, vignette: 0,
                                      edgeHighlight: 0.65, edgeHighlightWidth: 0.8, edgeShadow: 0.12, edgeShadowWidth: 1,
                                      contactShadow: 0.15, ambientShadow: 0.20, sheenTop: 0.15, sheenBottom: 0.04)
        case .photoPaper:
            return FaceMaterialParams(grain: 0.11, fiber: 0.05, variation: 0.015, light: 1, vignette: 0.035,
                                      edgeHighlight: 0.40, edgeHighlightWidth: 0.6, edgeShadow: 0.20, edgeShadowWidth: 0.6,
                                      contactShadow: 0.22, ambientShadow: 0.14)
        }
    }

    private struct Key: Hashable { let preset: FaceMaterialPreset; let input: FaceRGB }
    private static let lock = NSLock()
    private static var cache: [Key: FaceMaterial] = [:]

    /// The material for a preset and input color (cached: faces re-evaluate every tick).
    static func material(_ preset: FaceMaterialPreset, _ input: FaceRGB) -> FaceMaterial {
        let key = Key(preset: preset, input: input)
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()
        let palette: FacePalette
        switch preset {
        case .vinyl: palette = vinyl(input)
        case .deep: palette = deepTinted(input, 0.27, 0.075)
        case .night: palette = deepTinted(input, 0.19, 0.040)
        case .letterPaper: palette = letterPaper(input)
        case .printedPaper: palette = printedPaper(input)
        case .photoPaper: palette = photoPaper(input)
        }
        let m = FaceMaterial(preset: preset, palette: palette, params: params(preset))
        lock.lock()
        if cache.count > 256 { cache.removeAll() }
        cache[key] = m
        lock.unlock()
        return m
    }
}

// MARK: - Textures: seeded, tileable, fixed physical size

enum FaceTextures {
    /// Android's mulberry32-style generator, bit-for-bit (Int32 wrap-around arithmetic).
    private struct Rng {
        var state: Int32
        mutating func next() -> Double {
            state = state &+ 0x6D2B79F5
            func ushr(_ v: Int32, _ n: UInt32) -> Int32 { Int32(bitPattern: UInt32(bitPattern: v) >> n) }
            var t = (state ^ ushr(state, 15)) &* (1 | state)
            t = (t &+ (t ^ ushr(t, 7)) &* (61 | t)) ^ t
            let u = UInt32(bitPattern: t ^ ushr(t, 14))
            return Double(u) / 4294967296
        }
    }

    private static func gray(_ v: Double) -> UInt8 { UInt8(min(max(v.rounded(), 0), 255)) }

    private static func image(_ pixels: [UInt8], _ s: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: s, height: s, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: s,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private static func strokedTexture(_ s: Int, base: [UInt8], strokes: (CGContext) -> Void) -> CGImage? {
        var pixels = base
        let made: CGImage? = pixels.withUnsafeMutableBytes { buf -> CGImage? in
            guard let ctx = CGContext(data: buf.baseAddress, width: s, height: s, bitsPerComponent: 8, bytesPerRow: s,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
            ctx.setLineCap(.round)
            ctx.setShouldAntialias(true)
            strokes(ctx)
            return ctx.makeImage()
        }
        return made
    }

    /// Micro grain: ~0.5pt texels of near-gaussian gray noise.
    static let grain: Image? = {
        let s = 256
        var rng = Rng(state: 0x47524E31)
        var px = [UInt8](repeating: 0, count: s * s)
        for i in 0..<(s * s) {
            let n = (rng.next() + rng.next() + rng.next()) / 3 - 0.5
            px[i] = gray(128 + n * 260)
        }
        return image(px, s).map { Image(decorative: $0, scale: 1) }
    }()

    /// Paper fibers: short strokes on 50% gray, wrapped around the edges so the tile is seamless.
    static let fiber: Image? = {
        let s = 512
        var rng = Rng(state: 0x46494231)
        let made = strokedTexture(s, base: [UInt8](repeating: 128, count: s * s)) { ctx in
            for _ in 0..<2600 {
                let x = rng.next() * Double(s), y = rng.next() * Double(s)
                let len = 2 + rng.next() * 3
                let ang = rng.next() * .pi * 2
                let dx = cos(ang) * len, dy = sin(ang) * len
                let light = rng.next() > 0.5
                let a = (90 + rng.next() * 110).rounded() / 255
                ctx.setStrokeColor(gray: light ? 0xF0 / 255.0 : 0x10 / 255.0, alpha: a)
                ctx.setLineWidth(0.6 + rng.next() * 0.7)
                for ox in stride(from: -s, through: s, by: s) {
                    for oy in stride(from: -s, through: s, by: s) {
                        ctx.move(to: CGPoint(x: x + Double(ox), y: y + Double(oy)))
                        ctx.addLine(to: CGPoint(x: x + Double(ox) + dx, y: y + Double(oy) + dy))
                        ctx.strokePath()
                    }
                }
            }
        }
        return made.map { Image(decorative: $0, scale: 1) }
    }()

    /// Low-frequency variation: smooth value noise, 16 texels a cell (≈ 24pt swells at 1.5pt texels).
    static let variation: Image? = {
        let s = 256, cell = 16, n = s / cell
        var rng = Rng(state: 0x56415231)
        let g = (0..<(n * n)).map { _ in rng.next() - 0.5 }
        func at(_ ix: Int, _ iy: Int) -> Double { g[((iy % n + n) % n) * n + ((ix % n + n) % n)] }
        var px = [UInt8](repeating: 0, count: s * s)
        for y in 0..<s {
            for x in 0..<s {
                let fx = Double(x) / Double(cell), fy = Double(y) / Double(cell)
                let x0 = Int(floor(fx)), y0 = Int(floor(fy))
                let tx = fx - Double(x0), ty = fy - Double(y0)
                let ux = tx * tx * (3 - 2 * tx), uy = ty * ty * (3 - 2 * ty)
                let a = at(x0, y0) + (at(x0 + 1, y0) - at(x0, y0)) * ux
                let b = at(x0, y0 + 1) + (at(x0 + 1, y0 + 1) - at(x0, y0 + 1)) * ux
                px[y * s + x] = gray(128 + (a + (b - a) * uy) * 230)
            }
        }
        return image(px, s).map { Image(decorative: $0, scale: 1) }
    }()

    /// The vinyl card's 512px paper (Android VinylTextureCache.paperBitmap): micro noise + fiber grid + strokes.
    static let paper: Image? = {
        let s = 512
        var rng = Rng(state: 0x56494E59)
        func makeGrid(_ cell: Int) -> (Int, [Double]) {
            let n = s / cell
            return (n, (0..<(n * n)).map { _ in rng.next() - 0.5 })
        }
        func sample(_ grid: (Int, [Double]), _ cell: Int, _ x: Int, _ y: Int) -> Double {
            let (n, g) = grid
            let fx = Double(x) / Double(cell), fy = Double(y) / Double(cell)
            let x0 = Int(floor(fx)) % n, y0 = Int(floor(fy)) % n
            let x1 = (x0 + 1) % n, y1 = (y0 + 1) % n
            let tx = fx - floor(fx), ty = fy - floor(fy)
            let ux = tx * tx * (3 - 2 * tx), uy = ty * ty * (3 - 2 * ty)
            let a = g[y0 * n + x0] + (g[y0 * n + x1] - g[y0 * n + x0]) * ux
            let b = g[y1 * n + x0] + (g[y1 * n + x1] - g[y1 * n + x0]) * ux
            return a + (b - a) * uy
        }
        let g4 = makeGrid(4), g8 = makeGrid(8)
        var px = [UInt8](repeating: 0, count: s * s)
        for y in 0..<s {
            for x in 0..<s {
                let micro = ((rng.next() + rng.next() + rng.next()) / 3 - 0.5) * 180
                let fiber = (sample(g4, 4, x, y) * 0.65 + sample(g8, 8, x, y) * 0.35) * 76
                px[y * s + x] = gray(128 + micro + fiber)
            }
        }
        let made = strokedTexture(s, base: px) { ctx in
            for _ in 0..<420 {
                let x = rng.next() * Double(s), y = rng.next() * Double(s)
                let len = 3 + rng.next() * 6
                let ang = rng.next() * .pi * 2
                let dx = cos(ang) * len, dy = sin(ang) * len
                ctx.setStrokeColor(gray: rng.next() > 0.5 ? 0xD2 / 255.0 : 0x32 / 255.0, alpha: 0x17 / 255.0)
                ctx.setLineWidth(0.7 + rng.next() * 0.7)
                for ox in stride(from: -s, through: s, by: s) {
                    for oy in stride(from: -s, through: s, by: s) {
                        ctx.move(to: CGPoint(x: x + Double(ox), y: y + Double(oy)))
                        ctx.addLine(to: CGPoint(x: x + Double(ox) + dx, y: y + Double(oy) + dy))
                        ctx.strokePath()
                    }
                }
            }
        }
        return made.map { Image(decorative: $0, scale: 1) }
    }()
}

// MARK: - Drawing (GraphicsContext)

/// The global texture weight (0...2, 1 = recommended), shared with the editorial poster. Read it in a view's
/// body so the view redraws when the slider moves.
@MainActor
var faceTextureWeight: CGFloat {
    CGFloat(min(max(CountdownSkinPrefs.shared.textureWeight, CountdownSkinPrefs.textureWeightRange.lowerBound),
                CountdownSkinPrefs.textureWeightRange.upperBound))
}

enum FaceDraw {
    /// Soft-light tiled texture over `rect`; `texel` is the size of one texture pixel in points.
    static func tile(_ ctx: GraphicsContext, _ image: Image?, _ rect: CGRect, alpha: Double, texel: CGFloat) {
        guard let image, alpha > 0 else { return }
        var c = ctx
        c.blendMode = .softLight
        c.opacity = min(max(alpha, 0), 1)
        c.fill(Path(rect), with: .tiledImage(image, origin: rect.origin, sourceRect: CGRect(x: 0, y: 0, width: 1, height: 1), scale: texel))
    }

    /// Three-frequency texture (variation / fiber / grain) in soft light.
    static func texture(_ ctx: GraphicsContext, _ params: FaceMaterialParams, _ weight: CGFloat, scale: CGFloat = 1, rect: CGRect) {
        let k = Double(weight * scale)
        guard k > 0 else { return }
        tile(ctx, FaceTextures.variation, rect, alpha: params.variation * k, texel: 1.5)
        tile(ctx, FaceTextures.fiber, rect, alpha: params.fiber * k, texel: 0.5)
        tile(ctx, FaceTextures.grain, rect, alpha: params.grain * k, texel: 0.5)
    }

    /// Area light from the top-left (0.12, 0.10), radius 0.85 × diagonal, extrapolated by the weight;
    /// printed-paper sheen and the vignette.
    static func light(_ ctx: GraphicsContext, _ p: FacePalette, _ params: FaceMaterialParams, _ weight: CGFloat, rect: CGRect) {
        let k = params.light * Double(weight)
        let lit = FaceMaterialEngine.extrapolate(p.paper, p.lit, k)
        let mid = FaceMaterialEngine.extrapolate(p.paper, p.mid, k)
        let shade = FaceMaterialEngine.extrapolate(p.paper, p.shade, k)
        let w = rect.width, h = rect.height
        let path = Path(rect)
        ctx.fill(path, with: .radialGradient(
            Gradient(stops: [.init(color: lit.color, location: 0), .init(color: mid.color, location: 0.40),
                             .init(color: p.paper.color, location: 0.72), .init(color: shade.color, location: 1)]),
            center: CGPoint(x: rect.minX + w * 0.12, y: rect.minY + h * 0.10), startRadius: 0, endRadius: max(hypot(w, h) * 0.85, 1)))
        if params.sheenTop > 0 || params.sheenBottom > 0 {
            ctx.fill(path, with: .linearGradient(
                Gradient(stops: [.init(color: .white.opacity(min(params.sheenTop * Double(weight), 1)), location: 0),
                                 .init(color: .clear, location: 0.5),
                                 .init(color: .black.opacity(min(params.sheenBottom * Double(weight), 1)), location: 1)]),
                startPoint: CGPoint(x: rect.minX, y: rect.minY), endPoint: CGPoint(x: rect.minX, y: rect.maxY)))
        }
        if params.vignette > 0 { vignette(ctx, rect, alpha: params.vignette * Double(weight)) }
    }

    static func vignette(_ ctx: GraphicsContext, _ rect: CGRect, alpha: Double) {
        guard alpha > 0 else { return }
        ctx.fill(Path(rect), with: .radialGradient(
            Gradient(stops: [.init(color: .clear, location: 0.62), .init(color: .black.opacity(min(alpha, 1)), location: 1)]),
            center: CGPoint(x: rect.midX, y: rect.midY), startRadius: 0, endRadius: max(rect.width, rect.height) * 0.62))
    }

    /// Card edge: thin top highlight, weaker left highlight, bottom dark edge.
    static func rim(_ ctx: GraphicsContext, _ p: FacePalette, _ params: FaceMaterialParams, _ weight: CGFloat, size: CGSize) {
        let top = params.edgeHighlightWidth, bottom = params.edgeShadowWidth
        let hi = min(max(params.edgeHighlight * Double(weight), 0), 1)
        let lo = min(max(params.edgeShadow * Double(weight), 0), 1)
        let hiColor = p.isLight ? FaceRGB.white : p.highlight
        if hi > 0 {
            ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: top)), with: .color(hiColor.opacity(hi)))
            ctx.fill(Path(CGRect(x: 0, y: 0, width: top, height: size.height)), with: .color(hiColor.opacity(hi * 0.55)))
        }
        if lo > 0 {
            let loColor: FaceRGB = p.isLight && params.sheenBottom > 0 ? .black : (p.isLight ? p.edge : p.shadow)
            ctx.fill(Path(CGRect(x: 0, y: size.height - bottom, width: size.width, height: bottom)), with: .color(loColor.opacity(lo)))
        }
    }

    /// Blurred drop shadow following `path`.
    static func pathShadow(_ ctx: GraphicsContext, _ path: Path, _ color: FaceRGB, alpha: Double, dx: CGFloat, dy: CGFloat, blur: CGFloat) {
        guard alpha > 0.001 else { return }
        ctx.drawLayer { layer in
            if blur > 0.3 { layer.addFilter(.blur(radius: blur)) }
            layer.fill(path.offsetBy(dx: dx, dy: dy), with: .color(color.opacity(alpha)))
        }
    }

    /// Inner shadow: only inside `path`, along the edge facing (−dx, −dy).
    static func innerShadow(_ ctx: GraphicsContext, _ path: Path, _ color: FaceRGB, alpha: Double, dx: CGFloat, dy: CGFloat, blur: CGFloat, eoFill: Bool = false) {
        guard alpha > 0.001 else { return }
        let style = FillStyle(eoFill: eoFill)
        ctx.drawLayer { layer in
            layer.fill(path, with: .color(color.opacity(alpha)), style: style)
            var cut = layer
            cut.blendMode = .destinationOut
            cut.drawLayer { c in
                if blur > 0.3 { c.addFilter(.blur(radius: blur)) }
                c.fill(path.offsetBy(dx: dx, dy: dy), with: .color(.black), style: style)
            }
        }
    }

    /// Soft inner shadow on all four sides of a rectangle (a photo set into the paper).
    static func rectInnerShadow(_ ctx: GraphicsContext, _ size: CGSize, alpha: Double, depth: CGFloat, topBias: CGFloat = 1.4) {
        guard alpha > 0.001, depth > 0 else { return }
        let w = size.width, h = size.height, top = depth * topBias
        func a(_ v: Double) -> Color { .black.opacity(min(max(v, 0), 1)) }
        ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: top)), with: .linearGradient(
            Gradient(colors: [a(alpha * Double(min(topBias, 1.6))), .clear]), startPoint: .zero, endPoint: CGPoint(x: 0, y: top)))
        ctx.fill(Path(CGRect(x: 0, y: h - depth, width: w, height: depth)), with: .linearGradient(
            Gradient(colors: [.clear, a(alpha * 0.7)]), startPoint: CGPoint(x: 0, y: h - depth), endPoint: CGPoint(x: 0, y: h)))
        ctx.fill(Path(CGRect(x: 0, y: 0, width: depth, height: h)), with: .linearGradient(
            Gradient(colors: [a(alpha), .clear]), startPoint: .zero, endPoint: CGPoint(x: depth, y: 0)))
        ctx.fill(Path(CGRect(x: w - depth, y: 0, width: depth, height: h)), with: .linearGradient(
            Gradient(colors: [.clear, a(alpha)]), startPoint: CGPoint(x: w - depth, y: 0), endPoint: CGPoint(x: w, y: 0)))
    }

    /// Corner vignette on an image (center fully clear).
    static func cornerVignette(_ ctx: GraphicsContext, _ size: CGSize, alpha: Double) {
        guard alpha > 0.001 else { return }
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
            Gradient(stops: [.init(color: .clear, location: 0.55), .init(color: .black.opacity(min(alpha, 1)), location: 1)]),
            center: CGPoint(x: size.width / 2, y: size.height / 2), startRadius: 0, endRadius: hypot(size.width, size.height) * 0.5))
    }

    /// Stamp outline: perforation holes of radius W × 0.024 every W × 0.10, centered on the edge, cut clean through.
    static func perforatedStampPath(_ w: CGFloat, _ h: CGFloat) -> Path {
        let short = min(w, h)
        let r = short * 0.024, spacing = short * 0.10
        var holes = Path()
        func along(_ len: CGFloat, _ place: (CGFloat) -> CGPoint) {
            let n = max(2, Int((len / spacing).rounded()))
            let step = len / CGFloat(n)
            for i in 0...n {
                let c = place(CGFloat(i) * step)
                holes.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            }
        }
        along(w) { CGPoint(x: $0, y: 0) }
        along(w) { CGPoint(x: $0, y: h) }
        along(h) { CGPoint(x: 0, y: $0) }
        along(h) { CGPoint(x: w, y: $0) }
        return Path(CGRect(x: 0, y: 0, width: w, height: h)).subtracting(holes)
    }
}

// MARK: - Views

/// The shared physical card surface (Android FaceMaterialSurface): area light + three-frequency texture in soft
/// light, optional rim; every strength scaled by the global texture weight.
struct FaceMaterialSurface: View {
    let material: FaceMaterial
    var rim = false
    var textureScale: CGFloat = 1

    var body: some View {
        let weight = faceTextureWeight
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(rect), with: .color(material.palette.paper.color))
            FaceDraw.light(ctx, material.palette, material.params, weight, rect: rect)
            FaceDraw.texture(ctx, material.params, weight, scale: textureScale, rect: rect)
            if rim { FaceDraw.rim(ctx, material.palette, material.params, weight, size: size) }
        }
        .allowsHitTesting(false)
    }
}
