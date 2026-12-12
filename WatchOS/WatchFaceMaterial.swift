import CoreGraphics
import Foundation
import SwiftUI

/*
 * Face Material for the Watch countdown faces — a port of Android CountdownFaceMaterial.kt + VinylMaterial.kt.
 *
 * One theme color goes in; every surface and text color comes out of the same OKLCH engine, then a preset:
 *  - vinyl        keeps the theme color's depth (record / poster / accent blocks)
 *  - deep / night the theme color pressed into dark paper (sentence / grid / flip)
 *  - letterPaper  L 0.958, C = min(C × 0.12, 0.018), same hue, matte, flat type
 *  - printedPaper ticket stock: +15% white at the top, +4% black at the bottom
 *  - photoPaper   warm instant-film white with a whisper of the hue
 * Textures are three fixed-size gray noise tiles (grain / fiber / low-frequency) blended Soft Light on top.
 */

// MARK: - Color math

struct WFRGB: Hashable {
    var r: Double
    var g: Double
    var b: Double

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    init(argb: UInt32) {
        r = Double((argb >> 16) & 0xFF) / 255
        g = Double((argb >> 8) & 0xFF) / 255
        b = Double(argb & 0xFF) / 255
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }

    func color(_ opacity: Double) -> Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: min(max(opacity, 0), 1))
    }

    static let white = WFRGB(1, 1, 1)
    static let black = WFRGB(0, 0, 0)
}

struct WFLCH {
    var l: Double
    var c: Double
    var h: Double
}

enum WFColorMath {
    static func toLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    static func toSRGB(_ c: Double) -> Double {
        let v = min(max(c, 0), 1)
        return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }

    static func mix(_ a: WFRGB, _ b: WFRGB, _ t: Double) -> WFRGB {
        let k = min(max(t, 0), 1)
        func ch(_ x: Double, _ y: Double) -> Double {
            let la = toLinear(x), lb = toLinear(y)
            return toSRGB(la + (lb - la) * k)
        }
        return WFRGB(ch(a.r, b.r), ch(a.g, b.g), ch(a.b, b.b))
    }

    static func oklch(_ color: WFRGB) -> WFLCH {
        let r = toLinear(color.r), g = toLinear(color.g), b = toLinear(color.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let C = hypot(A, B)
        if C < 1e-5 { return WFLCH(l: L, c: 0, h: 0) }
        var H = atan2(B, A) * 180 / .pi
        if H < 0 { H += 360 }
        return WFLCH(l: L, c: C, h: H)
    }

    private static func linearRGB(_ L: Double, _ C: Double, _ H: Double) -> (Double, Double, Double) {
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

    private static func inGamut(_ v: (Double, Double, Double)) -> Bool {
        let eps = -1e-4
        return v.0 >= eps && v.0 <= 1 - eps && v.1 >= eps && v.1 <= 1 - eps && v.2 >= eps && v.2 <= 1 - eps
    }

    /// OKLCH → sRGB, chroma reduced by bisection until the color is in gamut.
    static func gamutMapped(_ L: Double, _ C: Double, _ H: Double) -> WFRGB {
        if L <= 0 { return .black }
        if L >= 1 { return .white }
        var rgb = linearRGB(L, C, H)
        if !inGamut(rgb) {
            var lo = 0.0, hi = C
            for _ in 0..<24 {
                let mid = (lo + hi) * 0.5
                if inGamut(linearRGB(L, mid, H)) { lo = mid } else { hi = mid }
            }
            rgb = linearRGB(L, lo, H)
        }
        return WFRGB(toSRGB(rgb.0), toSRGB(rgb.1), toSRGB(rgb.2))
    }

    /// FaceMaterialEngine.ok: clamped lightness, non-negative chroma.
    static func ok(_ l: Double, _ c: Double, _ h: Double) -> WFRGB {
        gamutMapped(min(max(l, 0), 1), max(c, 0), h)
    }

    static func deriveColor(_ base: WFRGB, _ deltaL: Double, _ chromaScale: Double) -> WFRGB {
        let lch = oklch(base)
        let baseL = min(max(lch.l, 0.16), 0.86)
        let offset = deltaL >= 0 ? min(deltaL, (0.98 - baseL) * 0.75) : max(deltaL, -(baseL - 0.05) * 0.65)
        return gamutMapped(baseL + offset, lch.c * chromaScale, lch.h)
    }

    static func luminance(_ c: WFRGB) -> Double {
        0.2126 * toLinear(c.r) + 0.7152 * toLinear(c.g) + 0.0722 * toLinear(c.b)
    }

    static func contrast(_ a: WFRGB, _ b: WFRGB) -> Double {
        let l1 = luminance(a), l2 = luminance(b)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    /// Interpolation in OKLCH; t may exceed 1 (texture weight > 1 pushes the light difference further).
    static func extrapolate(_ from: WFRGB, _ to: WFRGB, _ t: Double) -> WFRGB {
        if t == 1 { return to }
        if t == 0 { return from }
        let a = oklch(from), b = oklch(to)
        let hue = b.c < 1e-4 ? a.h : b.h
        return ok(a.l + (b.l - a.l) * t, max(a.c + (b.c - a.c) * t, 0), hue)
    }

    /// The theme color made readable on `background`: keep hue and chroma, walk lightness until the ratio holds.
    static func readableAccent(_ input: WFRGB, on background: WFRGB, minRatio: Double = 3) -> WFRGB {
        let c = oklch(input)
        let bgLight = oklch(background).l > 0.6
        var l = c.l
        var col = ok(l, c.c, c.h)
        var guardCount = 0
        while contrast(col, background) < minRatio && guardCount < 60 {
            l += bgLight ? -0.015 : 0.015
            col = ok(l, c.c, c.h)
            guardCount += 1
        }
        return col
    }
}

// MARK: - Vinyl palette (VinylMaterialEngine)

struct WFVinylPalette {
    let input: WFRGB
    let base: WFRGB
    let lit: WFRGB
    let mid: WFRGB
    let shadow: WFRGB
    let highlight: WFRGB
    let contactShadow: WFRGB

    init(_ baseColor: WFRGB) {
        input = baseColor
        base = WFColorMath.deriveColor(baseColor, 0, 1.00)
        lit = WFColorMath.deriveColor(baseColor, 0.12, 1.05)
        mid = WFColorMath.deriveColor(baseColor, 0.04, 1.00)
        shadow = WFColorMath.deriveColor(baseColor, -0.055, 0.90)
        highlight = WFColorMath.deriveColor(baseColor, 0.20, 0.65)
        contactShadow = WFColorMath.deriveColor(baseColor, -0.13, 0.75)
    }
}

struct WFTextColors {
    let primary: WFRGB
    let title: WFRGB
    let secondary: WFRGB
    /// Light text (on a dark surface).
    let isLight: Bool
    let scrimAlpha: Double
    let scrimColor: WFRGB

    /// Very faint text shadow allowed on vinyl / deep surfaces.
    var shadowColor: Color { isLight ? Color.black.opacity(0.16) : Color.white.opacity(0.16) }
}

enum WFVinylEngine {
    /// Light from the upper left (light angle 225°).
    static let lightCenter = CGPoint(x: 0.12, y: 0.10)

    static func sampleCardBackground(_ p: WFVinylPalette, _ x: Double, _ y: Double, aspect: Double = 270.0 / 470.0) -> WFRGB {
        let dx = (x - Double(lightCenter.x)) * aspect
        let dy = y - Double(lightCenter.y)
        let radius = hypot(aspect, 1) * 0.85
        let t = min(max(hypot(dx, dy) / radius, 0), 1)
        var col: WFRGB
        if t <= 0.40 {
            col = WFColorMath.mix(p.lit, p.mid, t / 0.40)
        } else if t <= 0.72 {
            col = WFColorMath.mix(p.mid, p.base, (t - 0.40) / 0.32)
        } else {
            col = WFColorMath.mix(p.base, p.shadow, (t - 0.72) / 0.28)
        }
        let edge = hypot((x - 0.5) / 0.44, (y - 0.5) / 0.44)
        if edge > 0.62 {
            col = WFColorMath.mix(col, .black, min(max((edge - 0.62) / 0.38, 0), 1) * 0.06)
        }
        return col
    }

    private static func minimumContrast(_ fg: WFRGB, _ bgs: [WFRGB]) -> Double {
        bgs.map { WFColorMath.contrast(fg, $0) }.min() ?? 21
    }

    static func textColors(_ palette: WFVinylPalette, ys: [Double] = [0.68, 0.80, 0.91]) -> WFTextColors {
        let lightText = WFRGB(argb: 0xFFF3F0E4)
        let darkText = WFRGB(argb: 0xFF24241F)
        var samples: [WFRGB] = []
        for y in ys {
            for x in [0.16, 0.50, 0.84] { samples.append(sampleCardBackground(palette, x, y)) }
        }
        var local = sampleCardBackground(palette, 0.50, ys.last ?? 0.88)
        let primary = minimumContrast(lightText, samples) >= minimumContrast(darkText, samples) ? lightText : darkText
        let isLight = primary == lightText
        let scrimBase = isLight ? WFRGB(argb: 0xFF0B0C0E) : WFRGB(argb: 0xFFF6F4EC)

        var effective = samples
        var scrim = 0.0
        if minimumContrast(primary, effective) < 4.5 {
            var a = 0.04
            while a <= 0.60 {
                let candidate = samples.map { WFColorMath.mix($0, scrimBase, a) }
                if minimumContrast(primary, candidate) >= 4.5 {
                    scrim = a
                    effective = candidate
                    local = WFColorMath.mix(local, scrimBase, a)
                    break
                }
                a += 0.04
            }
        }

        var ratio = 0.25
        var secondary = WFColorMath.mix(primary, local, ratio)
        while ratio > 0 && minimumContrast(secondary, effective) < 4.5 {
            ratio = max(ratio - 0.025, 0)
            secondary = WFColorMath.mix(primary, local, ratio)
        }
        var title = WFColorMath.mix(primary, local, 0.08)
        if minimumContrast(title, effective) < 4.5 { title = primary }
        return WFTextColors(primary: primary, title: title, secondary: secondary, isLight: isLight,
                            scrimAlpha: scrim, scrimColor: scrimBase)
    }

    static func angularHighlight(_ angle: Double, _ center: Double, _ width: Double) -> Double {
        let raw = (angle - center + 540).truncatingRemainder(dividingBy: 360)
        let distance = abs((raw + 360).truncatingRemainder(dividingBy: 360) - 180)
        let r = distance / width
        return exp(-0.5 * r * r)
    }

    static func reflectionIntensity(_ angle: Double, lightAngle: Double = 225, strength: Double = 1) -> Double {
        let opp = (lightAngle + 180).truncatingRemainder(dividingBy: 360)
        return strength * (0.20 * angularHighlight(angle, lightAngle, 22) + 0.13 * angularHighlight(angle, opp, 28))
    }
}

// MARK: - Face palette, presets, params

enum WFPreset: Hashable {
    case vinyl, deep, night, letterPaper, printedPaper, photoPaper
}

struct WFParams {
    var grain: Double
    var fiber: Double
    var variation: Double
    var light: Double
    var vignette: Double
    var edgeHighlight: Double
    var edgeHighlightWidth: CGFloat
    var edgeShadow: Double
    var edgeShadowWidth: CGFloat
    var contactShadow: Double
    var ambientShadow: Double
    var sheenTop: Double = 0
    var sheenBottom: Double = 0
    var textShadow = false

    /// Table copied from CountdownFaceMaterial.kt (params()).
    static func of(_ preset: WFPreset) -> WFParams {
        switch preset {
        case .vinyl:
            return WFParams(grain: 0.14, fiber: 0.045, variation: 0.020, light: 1, vignette: 0.06,
                            edgeHighlight: 0.24, edgeHighlightWidth: 1, edgeShadow: 0.18, edgeShadowWidth: 1,
                            contactShadow: 0.45, ambientShadow: 0.30, textShadow: true)
        case .deep, .night:
            return WFParams(grain: 0.13, fiber: 0.045, variation: 0.020, light: 1, vignette: 0.06,
                            edgeHighlight: 0.18, edgeHighlightWidth: 1, edgeShadow: 0.20, edgeShadowWidth: 1,
                            contactShadow: 0.50, ambientShadow: 0.32, textShadow: true)
        case .letterPaper:
            return WFParams(grain: 0.09, fiber: 0.05, variation: 0.015, light: 1, vignette: 0,
                            edgeHighlight: 0.35, edgeHighlightWidth: 0.5, edgeShadow: 0.25, edgeShadowWidth: 0.5,
                            contactShadow: 0.20, ambientShadow: 0.13)
        case .printedPaper:
            return WFParams(grain: 0.05, fiber: 0.035, variation: 0.012, light: 0.8, vignette: 0,
                            edgeHighlight: 0.65, edgeHighlightWidth: 0.8, edgeShadow: 0.12, edgeShadowWidth: 1,
                            contactShadow: 0.15, ambientShadow: 0.20, sheenTop: 0.15, sheenBottom: 0.04)
        case .photoPaper:
            return WFParams(grain: 0.11, fiber: 0.05, variation: 0.015, light: 1, vignette: 0.035,
                            edgeHighlight: 0.40, edgeHighlightWidth: 0.6, edgeShadow: 0.20, edgeShadowWidth: 0.6,
                            contactShadow: 0.22, ambientShadow: 0.14)
        }
    }
}

struct WFPalette {
    let input: WFRGB
    let paper: WFRGB
    let lit: WFRGB
    let mid: WFRGB
    let shade: WFRGB
    let edge: WFRGB
    let stamp: WFRGB
    let highlight: WFRGB
    /// Shadow tint (never pure black).
    let shadow: WFRGB
    let primaryText: WFRGB
    let secondaryText: WFRGB
    /// Theme color with enough contrast on this surface.
    let accent: WFRGB
    /// Ticket dash: paper darkened 20%.
    let dash: WFRGB
    /// A light surface (dark text).
    let isLight: Bool
    /// Text colors used by the vinyl preset (scrim, text shadow); nil on paper presets.
    let vinylText: WFTextColors?
}

enum WFPaletteEngine {
    private static func lch(_ c: WFRGB) -> WFLCH { WFColorMath.oklch(c) }
    private static func ok(_ l: Double, _ c: Double, _ h: Double) -> WFRGB { WFColorMath.ok(l, c, h) }

    static func letterPaper(_ input: WFRGB) -> WFPalette {
        let c = lch(input)
        let h = c.h
        let p = min(c.c * 0.12, 0.018)
        let paper = ok(0.958, p, h)
        return WFPalette(
            input: input, paper: paper,
            lit: ok(0.978, p * 0.75, h), mid: ok(0.966, p * 0.90, h), shade: ok(0.935, p * 1.10, h),
            edge: ok(0.900, p * 0.85, h), stamp: ok(0.974, p * 0.50, h), highlight: .white,
            shadow: ok(0.30, min(c.c * 0.18, 0.025), h),
            primaryText: ok(0.23, min(c.c * 0.08, 0.012), h),
            secondaryText: ok(0.47, min(c.c * 0.10, 0.018), h),
            accent: WFColorMath.readableAccent(input, on: paper, minRatio: 3),
            dash: ok(0.958 * 0.82, p * 1.2, h), isLight: true, vinylText: nil)
    }

    static func printedPaper(_ input: WFRGB) -> WFPalette {
        let c = lch(input)
        let neutral = c.c < 0.02
        let h = neutral ? 85 : c.h
        let p = neutral ? 0.012 : min(c.c * 0.10, 0.016)
        let paper = ok(0.954, p, h)
        return WFPalette(
            input: input, paper: paper,
            lit: ok(0.968, p * 0.80, h), mid: ok(0.960, p * 0.92, h), shade: ok(0.938, p * 1.05, h),
            edge: ok(0.870, p * 1.10, h), stamp: ok(0.985, p * 0.45, h), highlight: ok(0.985, p * 0.40, h),
            shadow: ok(0.28, min(c.c * 0.15, 0.020), h),
            primaryText: ok(0.24, min(c.c * 0.06, 0.010), h),
            secondaryText: ok(0.48, min(c.c * 0.08, 0.014), h),
            accent: WFColorMath.readableAccent(input, on: paper, minRatio: 3),
            dash: ok(0.954 * 0.80, p * 1.25, h), isLight: true, vinylText: nil)
    }

    static func photoPaper(_ input: WFRGB) -> WFPalette {
        let c = lch(input)
        let warm = lch(WFRGB(argb: 0xFFF7F3E9))
        let tint = c.c < 0.02 ? 0.0 : 0.35
        let h = tint == 0 ? warm.h : c.h
        let p = warm.c * (1 - tint) + min(c.c * 0.08, 0.014) * tint
        let paper = ok(0.962, p, h)
        return WFPalette(
            input: input, paper: paper,
            lit: ok(0.980, p * 0.75, h), mid: ok(0.970, p * 0.90, h), shade: ok(0.940, p * 1.10, h),
            edge: ok(0.890, p * 0.90, h), stamp: ok(0.976, p * 0.5, h), highlight: .white,
            shadow: ok(0.26, 0.012, h),
            primaryText: ok(0.27, min(p * 0.9, 0.012), h),
            secondaryText: ok(0.50, min(p, 0.014), h),
            accent: WFColorMath.readableAccent(input, on: paper, minRatio: 3),
            dash: ok(0.80, p * 1.2, h), isLight: true, vinylText: nil)
    }

    private static func fromVinyl(_ input: WFRGB, _ v: WFVinylPalette) -> WFPalette {
        let text = WFVinylEngine.textColors(v, ys: [0.20, 0.55, 0.88])
        let baseL = lch(v.base)
        let inL = lch(input)
        let accent: WFRGB
        if text.isLight {
            accent = inL.c < 0.02
                ? WFRGB(argb: 0xFFEDEDF0)
                : ok(max(baseL.l + 0.30, 0.80), min(max(inL.c, 0.06), 0.16), inL.h)
        } else {
            accent = WFColorMath.readableAccent(input, on: v.base, minRatio: 3)
        }
        return WFPalette(
            input: input, paper: v.base, lit: v.lit, mid: v.mid, shade: v.shadow, edge: v.contactShadow,
            stamp: v.highlight, highlight: v.highlight,
            shadow: WFColorMath.mix(WFRGB(argb: 0xFF080808), v.contactShadow, 0.55),
            primaryText: text.primary, secondaryText: text.secondary, accent: accent,
            dash: v.contactShadow, isLight: !text.isLight, vinylText: text)
    }

    static func vinyl(_ input: WFRGB) -> WFPalette { fromVinyl(input, WFVinylPalette(input)) }

    static func deepTinted(_ input: WFRGB, targetL: Double, chroma: Double) -> WFPalette {
        let c = lch(input)
        let base = ok(targetL, min(c.c * 0.55, chroma), c.h)
        return fromVinyl(input, WFVinylPalette(base))
    }
}

struct WFMaterial {
    let preset: WFPreset
    let palette: WFPalette
    let params: WFParams

    private struct Key: Hashable {
        let preset: WFPreset
        let rgb: WFRGB
    }

    private static var cache: [Key: WFMaterial] = [:]

    /// Materials are derived once per (preset, color) and kept; deriving walks OKLCH a few hundred times.
    static func get(_ preset: WFPreset, _ input: WFRGB) -> WFMaterial {
        let key = Key(preset: preset, rgb: input)
        if let hit = cache[key] { return hit }
        let palette: WFPalette
        switch preset {
        case .vinyl: palette = WFPaletteEngine.vinyl(input)
        case .deep: palette = WFPaletteEngine.deepTinted(input, targetL: 0.27, chroma: 0.075)
        case .night: palette = WFPaletteEngine.deepTinted(input, targetL: 0.19, chroma: 0.040)
        case .letterPaper: palette = WFPaletteEngine.letterPaper(input)
        case .printedPaper: palette = WFPaletteEngine.printedPaper(input)
        case .photoPaper: palette = WFPaletteEngine.photoPaper(input)
        }
        let material = WFMaterial(preset: preset, palette: palette, params: .of(preset))
        if cache.count > 64 { cache.removeAll() }
        cache[key] = material
        return material
    }

    static func get(_ preset: WFPreset, argb: UInt32) -> WFMaterial { get(preset, WFRGB(argb: argb)) }
}

/// Global texture weight (0–2, 1 = recommended). The iPhone does not sync it yet, so the Watch uses 1.
enum WFSkin {
    static let weight: Double = 1
}

// MARK: - Textures (fixed seeds, tileable, generated once)

private struct WFRng {
    var state: UInt32

    /// mulberry32, bit-for-bit the Android Rng.
    mutating func next() -> Double {
        state = state &+ 0x6D2B_79F5
        var t = (state ^ (state >> 15)) &* (1 | state)
        t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
        return Double(t ^ (t >> 14)) / 4_294_967_296.0
    }
}

enum WFTextures {
    /// Micro grain: ~0.5pt per texel, near-gaussian gray noise.
    static let grain: Image? = makeGrain().map { Image(decorative: $0, scale: 1) }
    /// Paper fiber: 2600 short strokes on 50% gray, wrapped for seamless tiling.
    static let fiber: Image? = makeFiber().map { Image(decorative: $0, scale: 1) }
    /// Low frequency: smooth value noise, 16 texels per cell (≈ 24pt undulation at 1.5pt per texel).
    static let variation: Image? = makeVariation().map { Image(decorative: $0, scale: 1) }

    private static func grayContext(_ s: Int) -> CGContext? {
        CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
    }

    private static func gray(_ v: Double) -> UInt8 { UInt8(min(max(v.rounded(), 0), 255)) }

    private static func makeGrain() -> CGImage? {
        let s = 256
        guard let ctx = grayContext(s), let data = ctx.data else { return nil }
        let row = ctx.bytesPerRow
        let buf = data.bindMemory(to: UInt8.self, capacity: row * s)
        var rng = WFRng(state: 0x4752_4E31)
        for y in 0..<s {
            for x in 0..<s {
                let n = (rng.next() + rng.next() + rng.next()) / 3 - 0.5
                buf[y * row + x] = gray(128 + n * 260)
            }
        }
        return ctx.makeImage()
    }

    private static func makeFiber() -> CGImage? {
        let s = 512
        let side = CGFloat(s)
        guard let ctx = grayContext(s) else { return nil }
        ctx.setFillColor(gray: 128.0 / 255.0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        ctx.setLineCap(.round)
        ctx.setShouldAntialias(true)
        var rng = WFRng(state: 0x4649_4231)
        let bounds = CGRect(x: -3, y: -3, width: side + 6, height: side + 6)
        for _ in 0..<2600 {
            let x = CGFloat(rng.next()) * side
            let y = CGFloat(rng.next()) * side
            let len = 2 + CGFloat(rng.next()) * 3
            let ang = CGFloat(rng.next()) * .pi * 2
            let dx = cos(ang) * len, dy = sin(ang) * len
            let light = rng.next() > 0.5
            let a = (90 + rng.next() * 110).rounded() / 255
            ctx.setStrokeColor(gray: light ? 240.0 / 255.0 : 16.0 / 255.0, alpha: CGFloat(a))
            ctx.setLineWidth(0.6 + CGFloat(rng.next()) * 0.7)
            for ox in [-side, 0, side] {
                for oy in [-side, 0, side] {
                    let p0 = CGPoint(x: x + ox, y: y + oy)
                    let p1 = CGPoint(x: p0.x + dx, y: p0.y + dy)
                    // Only the wrapped copies that actually touch the tile.
                    guard bounds.contains(p0) || bounds.contains(p1) else { continue }
                    ctx.move(to: p0)
                    ctx.addLine(to: p1)
                    ctx.strokePath()
                }
            }
        }
        return ctx.makeImage()
    }

    private static func makeVariation() -> CGImage? {
        let s = 256, cell = 16
        let n = s / cell
        guard let ctx = grayContext(s), let data = ctx.data else { return nil }
        let row = ctx.bytesPerRow
        let buf = data.bindMemory(to: UInt8.self, capacity: row * s)
        var rng = WFRng(state: 0x5641_5231)
        var g = [Double](repeating: 0, count: n * n)
        for i in 0..<(n * n) { g[i] = rng.next() - 0.5 }
        func at(_ ix: Int, _ iy: Int) -> Double { g[((iy % n + n) % n) * n + ((ix % n + n) % n)] }
        for y in 0..<s {
            for x in 0..<s {
                let fx = Double(x) / Double(cell), fy = Double(y) / Double(cell)
                let x0 = Int(floor(fx)), y0 = Int(floor(fy))
                let tx = fx - Double(x0), ty = fy - Double(y0)
                let ux = tx * tx * (3 - 2 * tx), uy = ty * ty * (3 - 2 * ty)
                let a = at(x0, y0) + (at(x0 + 1, y0) - at(x0, y0)) * ux
                let b = at(x0, y0 + 1) + (at(x0 + 1, y0 + 1) - at(x0, y0 + 1)) * ux
                buf[y * row + x] = gray(128 + (a + (b - a) * uy) * 230)
            }
        }
        return ctx.makeImage()
    }
}

// MARK: - Vinyl record bitmaps

enum WFVinylBitmaps {
    private static var discs: [WFRGB: CGImage] = [:]
    private static var reflections: [WFRGB: CGImage] = [:]

    private static func rgbaContext(_ s: Int) -> CGContext? {
        CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func cg(_ c: WFRGB, _ a: Double = 1) -> CGColor {
        CGColor(red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(a))
    }

    /// Record body: dark radial body, fine concentric grooves (1.5pt apart at `points` diameter), label lip.
    static func disc(lit: WFRGB, points: CGFloat) -> CGImage? {
        if let hit = discs[lit] { return hit }
        let s = 256
        guard let ctx = rgbaContext(s) else { return nil }
        let side = CGFloat(s)
        let c = CGPoint(x: side / 2, y: side / 2)
        let R = side / 2
        let pxPerPt = side / max(points, 40)
        let bodyBase = WFColorMath.mix(WFRGB(argb: 0xFF141414), lit, 0.04)
        let bodyBright = WFColorMath.mix(WFRGB(argb: 0xFF242424), lit, 0.045)
        let edgeDark = WFRGB(argb: 0xFF080808)
        let colors = [cg(WFRGB(argb: 0xFF0C0C0C)), cg(bodyBase), cg(bodyBright), cg(bodyBase), cg(bodyBase), cg(edgeDark), cg(edgeDark)] as CFArray
        let locations: [CGFloat] = [0, 0.39, 0.64, 0.86, 0.968, 0.985, 1.0]
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: 0, y: 0, width: side, height: side))
        ctx.clip()
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) {
            ctx.drawRadialGradient(gradient, startCenter: c, startRadius: 0, endCenter: c, endRadius: R, options: [])
        }
        let rLabel = 0.38 * R, rEnd = 0.97 * R
        let spacing = 1.5 * pxPerPt
        let darkW = 0.5 * pxPerPt
        var r = rLabel + 1.5 * pxPerPt
        while r <= rEnd {
            ctx.setStrokeColor(cg(WFRGB(argb: 0xFF0C0C0C), 128.0 / 255.0))
            ctx.setLineWidth(0.5 * pxPerPt)
            ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            let r2 = r + darkW
            ctx.setStrokeColor(cg(WFRGB(argb: 0xFF333333), 38.0 / 255.0))
            ctx.setLineWidth(0.3 * pxPerPt)
            ctx.strokeEllipse(in: CGRect(x: c.x - r2, y: c.y - r2, width: r2 * 2, height: r2 * 2))
            r += spacing
        }
        let lip = rLabel + 0.6 * pxPerPt
        ctx.setStrokeColor(cg(.black, 166.0 / 255.0))
        ctx.setLineWidth(1.4 * pxPerPt)
        ctx.strokeEllipse(in: CGRect(x: c.x - lip, y: c.y - lip, width: lip * 2, height: lip * 2))
        ctx.restoreGState()
        let image = ctx.makeImage()
        if discs.count > 16 { discs.removeAll() }
        discs[lit] = image
        return image
    }

    /// The fixed two-lobe sheen (light at 225° and its opposite) plus the lit rim arc, drawn per pixel.
    static func reflection(highlight: WFRGB) -> CGImage? {
        if let hit = reflections[highlight] { return hit }
        let s = 256
        guard let ctx = rgbaContext(s), let data = ctx.data else { return nil }
        let row = ctx.bytesPerRow
        let buf = data.bindMemory(to: UInt8.self, capacity: row * s)
        let tint = WFColorMath.mix(WFRGB(argb: 0xFFFFF8E9), highlight, 0.15)
        let c = Double(s) / 2, R = Double(s) / 2
        let rInner = 0.38 * R, rOuter = 0.982 * R
        let lightAngle = 225.0
        var lut = [Double](repeating: 0, count: 3600)
        for i in 0..<3600 { lut[i] = WFVinylEngine.reflectionIntensity(Double(i) * 0.1, lightAngle: lightAngle) }
        let edgeThick = Double(s) * 0.004
        let rimRadius = R - edgeThick * 0.5
        let rimWidth = max(1.2, edgeThick)
        let lr = lightAngle * .pi / 180
        let sx = c + cos(lr) * R, sy = c + sin(lr) * R
        let ex = c - cos(lr) * R, ey = c - sin(lr) * R
        let len2 = (ex - sx) * (ex - sx) + (ey - sy) * (ey - sy)
        func smooth(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
            let t = min(max((x - e0) / (e1 - e0), 0), 1)
            return t * t * (3 - 2 * t)
        }
        for y in 0..<s {
            let dy = Double(y) + 0.5 - c
            for x in 0..<s {
                let dx = Double(x) + 0.5 - c
                let r = hypot(dx, dy)
                if r < rInner - 1 || r > R + 1 { continue }
                var deg = atan2(dy, dx) * 180 / .pi
                if deg < 0 { deg += 360 }
                var alpha = 0.0
                if r >= rInner && r <= rOuter {
                    let rNorm = (r - rInner) / (rOuter - rInner)
                    let fade = smooth(0, 0.05, rNorm) * (1 - smooth(0.92, 1, rNorm))
                    let band = 0.92 + 0.12 * sin(rNorm * .pi)
                    alpha = min(max(lut[min(max(Int(deg * 10), 0), 3599)] * fade * band, 0), 1)
                }
                // Rim: 120° arc from lightAngle − 55°, fading from the lit side.
                let coverage = min(max(rimWidth / 2 + 0.5 - abs(r - rimRadius), 0), 1)
                if coverage > 0 && deg >= lightAngle - 55 && deg <= lightAngle + 65 {
                    let t = ((Double(x) + 0.5 - sx) * (ex - sx) + (Double(y) + 0.5 - sy) * (ey - sy)) / len2
                    let rimA: Double
                    if t <= 0 { rimA = 0.40 }
                    else if t <= 0.38 { rimA = 0.40 + (0.12 - 0.40) * (t / 0.38) }
                    else if t <= 0.62 { rimA = 0.12 * (1 - (t - 0.38) / 0.24) }
                    else { rimA = 0 }
                    let a = rimA * coverage
                    alpha = a + alpha * (1 - a)
                }
                guard alpha > 0.002 else { continue }
                let i = y * row + x * 4
                buf[i] = UInt8(min(tint.r * alpha * 255, 255))
                buf[i + 1] = UInt8(min(tint.g * alpha * 255, 255))
                buf[i + 2] = UInt8(min(tint.b * alpha * 255, 255))
                buf[i + 3] = UInt8(min(alpha * 255, 255))
            }
        }
        let image = ctx.makeImage()
        if reflections.count > 16 { reflections.removeAll() }
        reflections[highlight] = image
        return image
    }
}

// MARK: - Drawing

enum WFDraw {
    static func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }

    /// Area light from the upper left (0.12, 0.10): lit → mid (0.40) → paper (0.72) → shade, radius = diagonal × 0.85.
    static func light(_ ctx: GraphicsContext, _ rect: CGRect, _ p: WFPalette, _ params: WFParams, _ weight: Double) {
        let k = params.light * weight
        let lit = WFColorMath.extrapolate(p.paper, p.lit, k)
        let mid = WFColorMath.extrapolate(p.paper, p.mid, k)
        let shade = WFColorMath.extrapolate(p.paper, p.shade, k)
        let w = rect.width, h = rect.height
        let gradient = Gradient(stops: [
            .init(color: lit.color, location: 0),
            .init(color: mid.color, location: 0.40),
            .init(color: p.paper.color, location: 0.72),
            .init(color: shade.color, location: 1),
        ])
        ctx.fill(Path(rect), with: .radialGradient(
            gradient, center: CGPoint(x: rect.minX + w * 0.12, y: rect.minY + h * 0.10),
            startRadius: 0, endRadius: max(hypot(w, h) * 0.85, 1)))
        if params.sheenTop > 0 || params.sheenBottom > 0 {
            let sheen = Gradient(stops: [
                .init(color: Color.white.opacity(clamp(params.sheenTop * weight)), location: 0),
                .init(color: Color.white.opacity(0), location: 0.5),
                .init(color: Color.black.opacity(clamp(params.sheenBottom * weight)), location: 1),
            ])
            ctx.fill(Path(rect), with: .linearGradient(sheen, startPoint: CGPoint(x: rect.midX, y: rect.minY),
                                                       endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
        }
        if params.vignette > 0 {
            let vignette = Gradient(stops: [
                .init(color: Color.black.opacity(0), location: 0.62),
                .init(color: Color.black.opacity(clamp(params.vignette * weight)), location: 1),
            ])
            ctx.fill(Path(rect), with: .radialGradient(vignette, center: CGPoint(x: rect.midX, y: rect.midY),
                                                       startRadius: 0, endRadius: max(w, h) * 0.62))
        }
    }

    /// Three-frequency texture, Soft Light, fixed physical size.
    static func texture(_ ctx: GraphicsContext, _ rect: CGRect, _ params: WFParams, _ weight: Double, scale: Double = 1) {
        let k = weight * scale
        guard k > 0 else { return }
        var c = ctx
        c.blendMode = .softLight
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        if params.variation > 0, let image = WFTextures.variation {
            c.opacity = clamp(params.variation * k)
            c.fill(Path(rect), with: .tiledImage(image, origin: rect.origin, sourceRect: unit, scale: 1.5))
        }
        if params.fiber > 0, let image = WFTextures.fiber {
            c.opacity = clamp(params.fiber * k)
            c.fill(Path(rect), with: .tiledImage(image, origin: rect.origin, sourceRect: unit, scale: 0.5))
        }
        if params.grain > 0, let image = WFTextures.grain {
            c.opacity = clamp(params.grain * k)
            c.fill(Path(rect), with: .tiledImage(image, origin: rect.origin, sourceRect: unit, scale: 0.5))
        }
    }

    /// Card edge: hairline highlight on top, weaker (× 0.55) on the left, dark line at the bottom.
    static func rim(_ ctx: GraphicsContext, _ size: CGSize, _ p: WFPalette, _ params: WFParams, _ weight: Double) {
        let hi = clamp(params.edgeHighlight * weight)
        let lo = clamp(params.edgeShadow * weight)
        let hiColor = p.isLight ? WFRGB.white : p.highlight
        if hi > 0 {
            ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: params.edgeHighlightWidth)), with: .color(hiColor.color(hi)))
            ctx.fill(Path(CGRect(x: 0, y: 0, width: params.edgeHighlightWidth, height: size.height)), with: .color(hiColor.color(hi * 0.55)))
        }
        if lo > 0 {
            let loColor: WFRGB = p.isLight ? (params.sheenBottom > 0 ? .black : p.edge) : p.shadow
            ctx.fill(Path(CGRect(x: 0, y: size.height - params.edgeShadowWidth, width: size.width, height: params.edgeShadowWidth)),
                     with: .color(loColor.color(lo)))
        }
    }

    /// Arc sampled as a polyline, angles in degrees in screen space (0° = right, 90° = down), like Android drawArc.
    static func arc(center: CGPoint, radius: CGFloat, start: Double, sweep: Double) -> Path {
        var path = Path()
        let steps = max(Int(abs(sweep) / 3), 2)
        for i in 0...steps {
            let a = (start + sweep * Double(i) / Double(steps)) * .pi / 180
            let p = CGPoint(x: center.x + radius * CGFloat(cos(a)), y: center.y + radius * CGFloat(sin(a)))
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        return path
    }

    static func circle(_ c: CGPoint, _ r: CGFloat) -> CGRect {
        CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
    }
}

/// The shared physical surface: area light + texture (Soft Light) + optional rim, all × texture weight.
struct WFSurface: View {
    let material: WFMaterial
    var rim = false
    var textureScale: Double = 1

    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            ctx.fill(Path(rect), with: .color(material.palette.paper.color))
            WFDraw.light(ctx, rect, material.palette, material.params, WFSkin.weight)
            WFDraw.texture(ctx, rect, material.params, WFSkin.weight, scale: textureScale)
            if rim { WFDraw.rim(ctx, size, material.palette, material.params, WFSkin.weight) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Contact + ambient shadow of an object on the face, in the material's shadow tint.
    func wfObjectShadow<S: Shape>(_ shape: S, material: WFMaterial, extent k: CGFloat, strength: Double = 1) -> some View {
        let w = WFSkin.weight * strength
        let tint = material.palette.shadow
        return background {
            ZStack {
                shape.fill(tint.color(material.params.ambientShadow * w))
                    .offset(x: k * 0.018, y: k * 0.035)
                    .blur(radius: k * 0.038 * 0.7)
                shape.fill(tint.color(material.params.contactShadow * w))
                    .offset(x: k * 0.008, y: k * 0.012)
                    .blur(radius: max(k * 0.009 * 0.7, 0.3))
            }
            .allowsHitTesting(false)
        }
    }
}
