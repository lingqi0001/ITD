import SwiftUI
import UIKit

// The editorial poster renderer, ported from Android EditorialPoster.kt (+ the MaterialSurfaceBackdrop
// paper from VinylMaterial.kt). Paper surface, photo in its shape, tape, sticky note, and a text block whose
// every element picks its own ink and splits along the photo's outline.

// MARK: - OKLCH color engine (Android VinylMaterialEngine)

enum EditorialColor {
    static func srgbToLinear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    static func linearToSrgb(_ c: Double) -> Double {
        let v = min(max(c, 0), 1)
        return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }

    static func rgb(_ argb: UInt32) -> (Double, Double, Double) {
        (Double((argb >> 16) & 0xFF) / 255, Double((argb >> 8) & 0xFF) / 255, Double(argb & 0xFF) / 255)
    }

    static func rgb(_ color: UIColor) -> (Double, Double, Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(min(max(r, 0), 1)), Double(min(max(g, 0), 1)), Double(min(max(b, 0), 1)))
    }

    static func oklch(_ c: (Double, Double, Double)) -> (L: Double, C: Double, H: Double) {
        let r = srgbToLinear(c.0), g = srgbToLinear(c.1), b = srgbToLinear(c.2)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let C = hypot(a, bb)
        if C < 1e-5 { return (L, 0, 0) }
        var H = atan2(bb, a) * 180 / .pi
        if H < 0 { H += 360 }
        return (L, C, H)
    }

    private static func linearRgb(_ L: Double, _ C: Double, _ H: Double) -> (Double, Double, Double) {
        let rad = H * .pi / 180
        let a = C * cos(rad), b = C * sin(rad)
        let l_ = L + 0.3963377774 * a + 0.2158037573 * b
        let m_ = L - 0.1055613458 * a - 0.0638541728 * b
        let s_ = L - 0.0894841775 * a - 1.2914855480 * b
        let l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_
        return (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
    }

    private static func inGamut(_ c: (Double, Double, Double)) -> Bool {
        let e = -1e-4
        return c.0 >= e && c.0 <= 1 - e && c.1 >= e && c.1 <= 1 - e && c.2 >= e && c.2 <= 1 - e
    }

    /// OKLCH to sRGB, reducing chroma until the color fits the gamut.
    static func color(_ L: Double, _ C: Double, _ H: Double) -> UIColor {
        if L <= 0 { return .black }
        if L >= 1 { return .white }
        var c = linearRgb(L, C, H)
        if !inGamut(c) {
            var lo = 0.0, hi = C
            for _ in 0..<24 {
                let mid = (lo + hi) / 2
                if inGamut(linearRgb(L, mid, H)) { lo = mid } else { hi = mid }
            }
            c = linearRgb(L, lo, H)
        }
        return UIColor(red: linearToSrgb(c.0), green: linearToSrgb(c.1), blue: linearToSrgb(c.2), alpha: 1)
    }

    /// Relative luminance (linear), like Compose Color.luminance().
    static func luminance(_ color: UIColor) -> Float {
        let c = rgb(color)
        return Float(0.2126 * srgbToLinear(c.0) + 0.7152 * srgbToLinear(c.1) + 0.0722 * srgbToLinear(c.2))
    }

    struct SurfacePalette {
        let base: UIColor
        let lit: UIColor
        let mid: UIColor
        let shadow: UIColor
    }

    /// Light-paper surface palette (Android deriveSurfacePalette); darker bases follow derivePalette.
    static func surface(_ paper: UIColor) -> SurfacePalette {
        let p = oklch(rgb(paper))
        if p.L > 0.88 {
            func d(_ dl: Double, _ cs: Double) -> UIColor { color(min(max(p.L + dl, 0.05), 0.996), p.C * cs, p.H) }
            return SurfacePalette(base: color(p.L, p.C, p.H), lit: d(0.022, 0.90), mid: d(0.007, 1.0), shadow: d(-0.032, 1.05))
        }
        func derive(_ deltaL: Double, _ chromaScale: Double) -> UIColor {
            let baseL = min(max(p.L, 0.16), 0.86)
            let offset = deltaL >= 0 ? min(deltaL, (0.98 - baseL) * 0.75) : max(deltaL, -(baseL - 0.05) * 0.65)
            return color(baseL + offset, p.C * chromaScale, p.H)
        }
        return SurfacePalette(base: derive(0, 1), lit: derive(0.12, 1.05), mid: derive(0.04, 1), shadow: derive(-0.055, 0.9))
    }
}

/// Editorial colors from the countdown's one color: OKLCH paper with the same hue, near-black warm ink.
struct EditorialPalette {
    let paper: UIColor
    let ink: UIColor
    let inkSoft: UIColor
    let tape: UIColor
    let sticky: UIColor
    let photoFill: UIColor
    let risoPaper: UIColor
    let risoInk: UIColor
    let screenPaper: UIColor
    let screenInk: UIColor

    init(argb: UInt32) {
        let lch = EditorialColor.oklch(EditorialColor.rgb(argb))
        let ok = EditorialColor.color
        let c = min(lch.C * 0.12, 0.018)
        paper = ok(0.958, c, lch.H)
        ink = ok(0.23, min(c, 0.012), lch.H)
        inkSoft = ok(0.47, min(c, 0.012), lch.H)
        tape = ok(0.90, min(lch.C * 0.35, 0.05), lch.H)
        sticky = ok(0.945, min(lch.C * 0.45, 0.06), lch.H)
        photoFill = ok(0.78, min(lch.C * 0.5, 0.09), lch.H)
        risoPaper = ok(0.905, min(lch.C * 0.25, 0.035), lch.H)
        risoInk = ok(0.40, min(max(lch.C, 0.06), 0.10), lch.H)
        screenPaper = ok(0.955, min(lch.C * 0.12, 0.014), lch.H)
        screenInk = ok(0.46, min(max(lch.C, 0.07), 0.11), lch.H)
    }
}

// MARK: - Textures

enum EditorialTextures {
    /// Small deterministic RNG (mulberry32), so every launch draws the same paper.
    private struct Rng {
        var state: UInt32
        mutating func next() -> Double {
            state = state &+ 0x6D2B_79F5
            var t = (state ^ (state >> 15)) &* (1 | state)
            t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
            return Double(t ^ (t >> 14)) / 4_294_967_296
        }
    }

    private static func grayImage(_ size: Int, scale: CGFloat, _ value: (Int, Int, inout Rng) -> UInt8, seed: UInt32) -> UIImage {
        var rng = Rng(state: seed)
        var bytes = [UInt8](repeating: 0, count: size * size)
        for y in 0..<size {
            for x in 0..<size { bytes[y * size + x] = value(x, y, &rng) }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: size,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return UIImage(cgImage: image, scale: scale, orientation: .up)
    }

    /// 512 px seamless paper: micro grain plus two octaves of value noise (fibre), mid-gray centred.
    /// One texel is 0.65 pt, like Android's paper shader brush.
    static let paper: UIImage = {
        let s = 512
        var gridRng = Rng(state: 0x5649_4E59)
        func makeGrid(_ cell: Int) -> (Int, [Double]) {
            let n = s / cell
            return (n, (0..<(n * n)).map { _ in gridRng.next() - 0.5 })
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
        return grayImage(s, scale: 1 / 0.65, { x, y, rng in
            let micro = ((rng.next() + rng.next() + rng.next()) / 3 - 0.5) * 180
            let fiber = (sample(g4, 4, x, y) * 0.65 + sample(g8, 8, x, y) * 0.35) * 76
            return UInt8(min(max((128 + micro + fiber).rounded(), 0), 255))
        }, seed: 0x5649_4E5A)
    }()

    /// Riso ink coverage: low-frequency blotches (uneven ink) plus fine speckle (paper tooth), as alpha.
    /// One texel is 0.5 pt.
    static let risoMask: UIImage = {
        let n = 256
        var coarseRng = Rng(state: 20_261_212)
        let coarse = (0..<9).map { _ in (0..<9).map { _ in coarseRng.next() } }
        let alpha = grayImage(n, scale: 2, { x, y, rng in
            let fx = Double(x) / 32, fy = Double(y) / 32
            let x0 = Int(fx) % 8, y0 = Int(fy) % 8
            let tx = fx - Double(Int(fx)), ty = fy - Double(Int(fy))
            let a = coarse[y0][x0] * (1 - tx) + coarse[y0][x0 + 1] * tx
            let b = coarse[y0 + 1][x0] * (1 - tx) + coarse[y0 + 1][x0 + 1] * tx
            let blotch = a * (1 - ty) + b * ty
            var v = 0.86 + 0.14 * blotch
            let r = rng.next()
            if r < 0.025 { v *= 0.45 } else if r < 0.07 { v *= 0.8 }
            return UInt8(min(max(v, 0), 1) * 255)
        }, seed: 20_261_213)
        // Gray to alpha: white pixels whose opacity is the coverage.
        guard let mask = alpha.cgImage else { return alpha }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: n, height: n), format: {
            let f = UIGraphicsImageRendererFormat()
            f.scale = 1
            f.opaque = false
            return f
        }())
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            cg.translateBy(x: 0, y: CGFloat(n))
            cg.scaleBy(x: 1, y: -1)
            cg.clip(to: CGRect(x: 0, y: 0, width: n, height: n), mask: mask)
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: n, height: n))
        }
        guard let cg = image.cgImage else { return image }
        return UIImage(cgImage: cg, scale: 2, orientation: .up)
    }()
}

/// The paper the poster is printed on (Android MaterialSurfaceBackdrop): an area light from the top-left,
/// a faint vignette and seamless paper texture in soft light, all scaled by the global texture weight.
struct EditorialSurface: View {
    let paper: UIColor
    var textureStrength: CGFloat = 0.12
    var vignette: CGFloat = 0.04

    var body: some View {
        let weight = CGFloat(CountdownSkinPrefs.shared.textureWeight)
        let p = EditorialColor.surface(paper)
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                RadialGradient(
                    stops: [
                        .init(color: Color(p.lit), location: 0),
                        .init(color: Color(p.mid), location: 0.40),
                        .init(color: Color(p.base), location: 0.72),
                        .init(color: Color(p.shadow), location: 1),
                    ],
                    center: UnitPoint(x: 0.12, y: 0.10),
                    startRadius: 0,
                    endRadius: max(hypot(w, h) * 0.85, 1)
                )
                if vignette * weight > 0 {
                    RadialGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .clear, location: 0.62),
                            .init(color: .black.opacity(vignette * weight), location: 1),
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: max(max(w, h) * 0.62, 1)
                    )
                }
                if textureStrength * weight > 0 {
                    Image(uiImage: EditorialTextures.paper)
                        .resizable(resizingMode: .tile)
                        .opacity(min(textureStrength * weight, 1))
                        .blendMode(.softLight)
                }
            }
            .compositingGroup()
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Shapes

enum EditorialShapes {
    static func path(_ shape: EditorialShape, _ r: CGRect) -> Path {
        var p = Path()
        switch shape {
        case .rect:
            p.addRect(r)
        case .chamfer:
            let c = min(r.width, r.height) * 0.12
            p.move(to: CGPoint(x: r.minX + c, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
            p.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
            p.closeSubpath()
        case .arch:
            // Half of an ellipse r.width wide and 2·rad tall over the top (Android arcTo 180°, 180°).
            let rad = min(r.width / 2, r.height * 0.6)
            let rx = r.width / 2
            let cx = r.midX
            let k: CGFloat = 0.552_284_75
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + rad))
            p.addCurve(to: CGPoint(x: cx, y: r.minY),
                       control1: CGPoint(x: r.minX, y: r.minY + rad - k * rad),
                       control2: CGPoint(x: cx - k * rx, y: r.minY))
            p.addCurve(to: CGPoint(x: r.maxX, y: r.minY + rad),
                       control1: CGPoint(x: cx + k * rx, y: r.minY),
                       control2: CGPoint(x: r.maxX, y: r.minY + rad - k * rad))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.closeSubpath()
        case .slant:
            let s = r.height * 0.06
            p.move(to: CGPoint(x: r.minX, y: r.minY + s))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - s))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        case .riseBottom:
            let s = r.height * 0.14
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.02))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - s))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        case .slantLeft:
            let s = r.width * 0.16
            p.move(to: CGPoint(x: r.minX + s, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        }
        return p
    }
}

// MARK: - Poster

/// The poster for one countdown with its saved composition (Android EditorialPosterFace).
struct EditorialPosterFace: View {
    let item: CountdownItem
    let data: CountdownStyleData
    let photo: UIImage?

    var body: some View {
        let content = EditorialContent(item: item, data: data)
        // Exactly the layout the editor shows and saves; no per-surface overrides.
        let layout = EditorialStore.shared.layout(for: item.id, hasPhoto: item.imagePath != nil, hasNote: !content.note.isEmpty)
        EditorialPoster(content: content, layout: layout, argb: item.resolvedArgb, photo: photo)
    }
}

/// Renders `layout` with `content`; used by the preview pager, the editor and the home carousel.
struct EditorialPoster: View {
    let content: EditorialContent
    let layout: EditorialLayout
    let argb: UInt32
    let photo: UIImage?

    var body: some View {
        let ep = EditorialPalette(argb: argb)
        let fontsRevision = EditorialFonts.shared.revision
        let weight = CGFloat(CountdownSkinPrefs.shared.textureWeight)
        GeometryReader { geo in
            let size = geo.size
            if size.width > 1, size.height > 1 {
                poster(size: size, ep: ep, fontsRevision: fontsRevision, weight: weight)
            }
        }
        .onAppear {
            EditorialFonts.shared.ensure(EditorialFonts.family(for: content.title))
            EditorialFonts.shared.ensure(EditorialFonts.family(for: content.note))
            EditorialFonts.shared.ensure(EditorialFonts.family(for: content.date))
        }
    }

    private func poster(size: CGSize, ep: EditorialPalette, fontsRevision: Int, weight: CGFloat) -> some View {
        let print = layout.print
        let printInk: UIColor? = print == .riso ? ep.risoInk : (print == .halftone ? ep.screenInk : nil)
        let sheet: UIColor = print == .riso ? ep.risoPaper : (print == .halftone ? ep.screenPaper : ep.paper)
        let textBox = layout.textRect.px(size)
        let noteBox = layout.noteRect.px(size)
        let block = EditorialLayoutEngine.layoutText(content, box: textBox, layout: layout, fontsRevision: fontsRevision)
        let noteBlock: EditorialNoteBlock? = content.note.isEmpty ? nil : EditorialLayoutEngine.layoutNote(
            content.note, box: noteBox, align: layout.align, scale: layout.noteScale,
            padding: layout.noteSticky ? 10 : 0, fontsRevision: fontsRevision
        )
        let container = layout.imageRect.px(size)
        let dst: CGRect? = photo.map {
            editorialImageDst(container, imageSize: $0.size, zoom: layout.imageZoom, panX: layout.imagePanX, panY: layout.imagePanY)
        }
        let shapePath = EditorialShapes.path(layout.shape, container)
        let cgShape = shapePath.cgPath
        let grid = photo.flatMap(EditorialLumGrid.of)
        let paperLum = EditorialColor.luminance(ep.paper)
        let photoTint: Float = photo == nil ? EditorialColor.luminance(ep.photoFill) : 0.4
        // The photo's real outline (slants, arches), not its bounding box: paper inside the box is still paper.
        let inside: (CGPoint) -> Bool = { cgShape.contains($0) }
        let lightInk = Color(argb: 0xFFFBF8F3)
        func inkAt(_ r: CGRect) -> EditorialInk {
            editorialInk(region: r, inside: inside, dst: dst, grid: grid, paperLum: paperLum,
                         darkInk: Color(ep.ink), lightInk: lightInk, photoTint: photoTint)
        }
        // Every element picks its own ink: a number over the photo can be white while the date below is dark.
        let pieces: [(EditorialParagraph, CGPoint, Bool)?] = [
            (block.number, block.numberPos, false),
            block.unit.map { ($0, block.unitPos, false) },
            block.title.map { ($0, block.titlePos, false) },
            block.date.map { ($0, block.datePos, true) },
        ]
        let inks: [EditorialInk?] = pieces.map { piece in
            piece.map { inkAt(CGRect(origin: $0.1, size: $0.0.size)) }
        }
        let noteInk: EditorialInk? = (noteBlock == nil || layout.noteSticky) ? nil : noteBlock.map { inkAt($0.bounds) }
        let hasPhoto = photo != nil

        return ZStack(alignment: .topLeading) {
            EditorialSurface(paper: sheet, textureStrength: 0.12, vignette: 0.04)

            if let printInk {
                // One-ink print: the photo becomes ink density, everything shares the ink, and riso speckle eats
                // into the ink like a real press sheet.
                ZStack(alignment: .topLeading) {
                    if let photo, let dst {
                        let levels = grid?.printLevels() ?? (0.05, 0.95)
                        Canvas { ctx, _ in
                            var c = ctx
                            c.clip(to: shapePath)
                            c.draw(Image(uiImage: photo), in: dst)
                        }
                        .colorEffect(ShaderLibrary.editorialPrint(
                            .float2(levels.0, levels.1),
                            .color(Color(sheet)),
                            .color(Color(printInk)),
                            .float(4.2),
                            .float(print == .halftone ? 1 : 0),
                            .float(0.75)
                        ))
                    }
                    Canvas { ctx, canvasSize in
                        let bounds = CGRect(origin: .zero, size: canvasSize)
                        ctx.withCGContext { cg in
                            if let noteBlock {
                                noteBlock.text.draw(in: cg, at: noteBlock.pos, color: printInk.cgColor)
                            }
                            // Ink on paper; where type crosses an inked part of the photo it knocks out to paper.
                            for (i, piece) in pieces.enumerated() {
                                guard let piece else { continue }
                                let (para, at, _) = piece
                                let ink = inks[i]
                                guard hasPhoto, let ink, ink.onPhoto else {
                                    para.draw(in: cg, at: at, color: printInk.cgColor)
                                    continue
                                }
                                Self.clipped(cg, cgShape, inverse: true, bounds: bounds) {
                                    para.draw(in: cg, at: at, color: printInk.cgColor)
                                }
                                Self.clipped(cg, cgShape, inverse: false, bounds: bounds) {
                                    para.draw(in: cg, at: at, color: (ink.isLight ? sheet : printInk).cgColor)
                                }
                            }
                        }
                    }
                }
                .mask {
                    if print == .riso {
                        Image(uiImage: EditorialTextures.risoMask).resizable(resizingMode: .tile)
                    } else {
                        Rectangle()
                    }
                }
            } else {
                Canvas { ctx, canvasSize in
                    let bounds = CGRect(origin: .zero, size: canvasSize)
                    // Contact shadow under the print, then the photo inside its shape.
                    if let photo, let dst {
                        var shadow = ctx
                        shadow.translateBy(x: 0, y: 1.5)
                        shadow.fill(shapePath, with: .color(.black.opacity(0.10 * max(weight, 0.3))))
                        var clip = ctx
                        clip.clip(to: shapePath)
                        clip.draw(Image(uiImage: photo), in: dst)
                        for (i, piece) in pieces.enumerated() {
                            guard let piece, let ink = inks[i], ink.scrimAlpha > 0 else { continue }
                            Self.drawScrim(&clip, CGRect(origin: piece.1, size: piece.0.size), ink.scrim, ink.scrimAlpha)
                        }
                        if let noteInk, noteInk.scrimAlpha > 0, let noteBlock {
                            Self.drawScrim(&clip, noteBlock.bounds, noteInk.scrim, noteInk.scrimAlpha)
                        }
                        // Hairline print edge.
                        ctx.stroke(shapePath, with: .color(.black.opacity(0.08)), lineWidth: 0.6)
                    }
                    if layout.tape {
                        let tw = min(max(container.width * 0.32, 40), 110)
                        Self.drawTape(ctx, center: CGPoint(x: container.minX + container.width * layout.tapeX, y: container.minY),
                                      width: tw, angle: layout.tapeAngle, color: Color(ep.tape))
                    }
                    // Description box.
                    if let noteBlock {
                        if layout.noteSticky {
                            var n = ctx
                            let b = noteBlock.bounds
                            n.translateBy(x: b.midX, y: b.midY)
                            n.rotate(by: .degrees(-1.2))
                            n.translateBy(x: -b.midX, y: -b.midY)
                            n.fill(Path(b.offsetBy(dx: 0, dy: 2)), with: .color(.black.opacity(0.08)))
                            n.fill(Path(b), with: .color(Color(ep.sticky)))
                            n.fill(Path(CGRect(x: b.minX, y: b.minY, width: b.width, height: 6)), with: .color(.black.opacity(0.04)))
                            n.withCGContext { cg in
                                noteBlock.text.draw(in: cg, at: noteBlock.pos, color: ep.ink.withAlphaComponent(0.86).cgColor)
                            }
                        } else {
                            let color = noteInk.map { UIColor($0.secondary) } ?? ep.inkSoft
                            ctx.withCGContext { cg in noteBlock.text.draw(in: cg, at: noteBlock.pos, color: color.cgColor) }
                        }
                    }
                    // Text block: number, unit, title, date. Each element is split along the photo's outline:
                    // dark ink where it sits on paper, the photo-judged ink where it crosses the picture.
                    ctx.withCGContext { cg in
                        for (i, piece) in pieces.enumerated() {
                            guard let piece else { continue }
                            let (para, at, secondary) = piece
                            let paperInk = secondary ? ep.inkSoft : ep.ink
                            guard hasPhoto, let ink = inks[i], ink.onPhoto else {
                                para.draw(in: cg, at: at, color: paperInk.cgColor)
                                continue
                            }
                            Self.clipped(cg, cgShape, inverse: true, bounds: bounds) {
                                para.draw(in: cg, at: at, color: paperInk.cgColor)
                            }
                            Self.clipped(cg, cgShape, inverse: false, bounds: bounds) {
                                para.draw(in: cg, at: at, color: UIColor(secondary ? ink.secondary : ink.primary).cgColor)
                            }
                        }
                    }
                    // No rule: posters carry no hairlines between title and date.
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
    }

    private static func clipped(_ cg: CGContext, _ shape: CGPath, inverse: Bool, bounds: CGRect, _ draw: () -> Void) {
        cg.saveGState()
        if inverse {
            cg.addRect(bounds.insetBy(dx: -2000, dy: -2000))
            cg.addPath(shape)
            cg.clip(using: .evenOdd)
        } else {
            cg.addPath(shape)
            cg.clip()
        }
        draw()
        cg.restoreGState()
    }

    private static func drawScrim(_ ctx: inout GraphicsContext, _ bounds: CGRect, _ color: Color, _ alpha: CGFloat) {
        let r = bounds.insetBy(dx: -18, dy: -18)
        ctx.fill(Path(r), with: .linearGradient(
            Gradient(stops: [
                .init(color: color.opacity(0), location: 0),
                .init(color: color.opacity(alpha), location: 0.25),
                .init(color: color.opacity(alpha), location: 0.75),
                .init(color: color.opacity(0), location: 1),
            ]),
            startPoint: CGPoint(x: r.midX, y: r.minY),
            endPoint: CGPoint(x: r.midX, y: r.maxY)
        ))
    }

    /// Washi tape: translucent strip with torn ends and faint weave, centered at `center`.
    private static func drawTape(_ ctx: GraphicsContext, center: CGPoint, width: CGFloat, angle: CGFloat, color: Color) {
        let h = width * 0.3
        var t = ctx
        t.translateBy(x: center.x, y: center.y)
        t.rotate(by: .degrees(Double(angle)))
        t.translateBy(x: -center.x, y: -center.y)
        let l = center.x - width / 2
        let top = center.y - h / 2
        var p = Path()
        p.move(to: CGPoint(x: l, y: top))
        p.addLine(to: CGPoint(x: l + width, y: top))
        let teeth = 6
        for i in 1...teeth {
            p.addLine(to: CGPoint(x: l + width + (i % 2 == 0 ? 0 : -h * 0.06), y: top + h * CGFloat(i) / CGFloat(teeth)))
        }
        p.addLine(to: CGPoint(x: l, y: top + h))
        for i in stride(from: teeth - 1, through: 0, by: -1) {
            p.addLine(to: CGPoint(x: l + (i % 2 == 0 ? 0 : h * 0.06), y: top + h * CGFloat(i) / CGFloat(teeth)))
        }
        p.closeSubpath()
        t.fill(p, with: .color(.black.opacity(0.06)))
        var lifted = t
        lifted.translateBy(x: 0, y: -h * 0.04)
        lifted.fill(p, with: .color(color.opacity(0.62)))
        var x = l + h * 0.15
        while x < l + width {
            var line = Path()
            line.move(to: CGPoint(x: x, y: top))
            line.addLine(to: CGPoint(x: x, y: top + h))
            t.stroke(line, with: .color(.white.opacity(0.10)), lineWidth: 0.5)
            x += h * 0.22
        }
    }
}
