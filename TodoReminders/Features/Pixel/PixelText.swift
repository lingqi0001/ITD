import SwiftUI
import UIKit

// Pixel design kit: bitmap text, rasterised SF Symbols, 5x7 digits and character-grid icons.
// Port of PixelText / PixelTextFit / PixelChromeText / PixelSymbol / PixelDigits / PixelIcon (Android TimerPixelChrome.kt).

// MARK: - Rasteriser

private final class PixelRasterCache: @unchecked Sendable {
    static let shared = PixelRasterCache()
    private let images = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var widths: [String: Int] = [:]

    func image(_ key: String) -> UIImage? { images.object(forKey: key as NSString) }
    func store(_ image: UIImage, _ key: String) { images.setObject(image, forKey: key as NSString) }

    func width(_ key: String) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return widths[key]
    }

    func storeWidth(_ width: Int, _ key: String) {
        lock.lock(); defer { lock.unlock() }
        if widths.count > 2000 { widths.removeAll() }
        widths[key] = width
    }
}

/// Renders text and SF Symbols once without anti-aliasing at a tiny size; the views then scale the bitmap up
/// with nearest-neighbour filtering (a bitmap font for every Latin string, no font file shipped).
enum PixelRaster {
    /// True for CJK / full-width characters, which are drawn smoothly instead of rasterised.
    static func isCJK(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x2E80...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v) || (0xFF00...0xFFEF).contains(v)
    }

    static func hasCJK(_ text: String) -> Bool { text.contains(where: isCJK) }

    private static func font(_ rows: Int) -> UIFont { UIFont.systemFont(ofSize: CGFloat(max(rows, 4)), weight: .bold) }

    /// Height in cells of a line of `rows`-tall text.
    static func heightCells(rows: Int) -> Int { Int(ceil(font(rows).lineHeight)) }

    /// Width in cells of `text` at `rows`, without rendering it.
    static func widthCells(_ text: String, rows: Int) -> Int {
        let key = "w|\(rows)|\(text)"
        if let hit = PixelRasterCache.shared.width(key) { return hit }
        let w = Int(ceil(NSAttributedString(string: text, attributes: [.font: font(rows)]).size().width))
        PixelRasterCache.shared.storeWidth(w, key)
        return w
    }

    /// The bitmap of `text` in a `rows`-tall grid (1 pixel = 1 cell), as a template image.
    static func textImage(_ text: String, rows: Int) -> UIImage {
        let key = "t|\(rows)|\(text)"
        if let hit = PixelRasterCache.shared.image(key) { return hit }
        let content = text.isEmpty ? " " : text
        let attrs: [NSAttributedString.Key: Any] = [.font: font(rows), .foregroundColor: UIColor.white]
        let str = NSAttributedString(string: content, attributes: attrs)
        let size = str.size()
        let w = max(1, Int(ceil(size.width)))
        let h = max(1, Int(ceil(size.height)))
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format)
        let raw = renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setShouldAntialias(false)
            cg.setShouldSmoothFonts(false)
            cg.setAllowsFontSmoothing(false)
            str.draw(at: .zero)
        }
        let image = threshold(raw, cutoff: 110)
        PixelRasterCache.shared.store(image, key)
        return image
    }

    /// An SF Symbol rasterised into a square `rows` x `rows` grid; nil when the symbol does not exist.
    static func symbolImage(_ name: String, rows: Int) -> UIImage? {
        let key = "s|\(rows)|\(name)"
        if let hit = PixelRasterCache.shared.image(key) { return hit }
        let config = UIImage.SymbolConfiguration(pointSize: 64, weight: .semibold)
        guard let symbol = UIImage(systemName: name, withConfiguration: config)?
            .withTintColor(.white, renderingMode: .alwaysOriginal) else { return nil }
        let side = CGFloat(max(rows, 3))
        let scale = min(side / max(symbol.size.width, 1), side / max(symbol.size.height, 1))
        let dw = symbol.size.width * scale
        let dh = symbol.size.height * scale
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let raw = renderer.image { ctx in
            ctx.cgContext.interpolationQuality = .high
            symbol.draw(in: CGRect(x: (side - dw) / 2, y: (side - dh) / 2, width: dw, height: dh))
        }
        let image = threshold(raw, cutoff: 120)
        PixelRasterCache.shared.store(image, key)
        return image
    }

    /// Turns every pixel fully on (white) or fully off by its alpha, so the bitmap has no grey edges.
    private static func threshold(_ image: UIImage, cutoff: UInt8) -> UIImage {
        guard let cg = image.cgImage else { return image.withRenderingMode(.alwaysTemplate) }
        let w = cg.width
        let h = cg.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let result: CGImage? = data.withUnsafeMutableBytes { buf -> CGImage? in
            guard let ctx = CGContext(
                data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            var i = 0
            while i + 3 < buf.count {
                let v: UInt8 = buf[i + 3] >= cutoff ? 255 : 0
                buf[i] = v
                buf[i + 1] = v
                buf[i + 2] = v
                buf[i + 3] = v
                i += 4
            }
            return ctx.makeImage()
        }
        guard let out = result else { return image.withRenderingMode(.alwaysTemplate) }
        return UIImage(cgImage: out, scale: 1, orientation: .up).withRenderingMode(.alwaysTemplate)
    }
}

// MARK: - Text

/// Text in a bitmap font `rows` pixels tall, each pixel drawn as a `cell`-point square. CJK text is drawn smooth at the same size.
/// `color` nil uses the ambient pixel foreground (inside pixel buttons) or the skin ink.
struct PixelText: View {
    var text: String
    var color: Color? = nil
    var rows: Int = 12
    var cell: CGFloat = 2

    @PixelTheme private var px
    @Environment(\.displayScale) private var scale
    @Environment(\.pixelForeground) private var foreground

    init(_ text: String, color: Color? = nil, rows: Int = 12, cell: CGFloat = 2) {
        self.text = text
        self.color = color
        self.rows = rows
        self.cell = cell
    }

    var body: some View {
        let ink = color ?? foreground ?? px.ink
        let u = PixelMetrics.cell(cell, scale: scale)
        if PixelRaster.hasCJK(text) {
            Text(text)
                .font(.system(size: CGFloat(rows) * u, weight: .medium))
                .foregroundStyle(ink)
                .lineLimit(1)
                .fixedSize()
        } else {
            let image = PixelRaster.textImage(text, rows: rows)
            Image(uiImage: image)
                .renderingMode(.template)
                .resizable()
                .interpolation(.none)
                .antialiased(false)
                .frame(width: CGFloat(image.cgImage?.width ?? 1) * u, height: CGFloat(image.cgImage?.height ?? 1) * u)
                .foregroundStyle(ink)
                .accessibilityRepresentation { Text(text) }
        }
    }
}

/// Like `PixelText` but fills the width it is given and ends with an ellipsis when the text does not fit.
struct PixelTextFit: View {
    var text: String
    var color: Color? = nil
    var rows: Int = 12
    var cell: CGFloat = 2

    @Environment(\.displayScale) private var scale

    init(_ text: String, color: Color? = nil, rows: Int = 12, cell: CGFloat = 2) {
        self.text = text
        self.color = color
        self.rows = rows
        self.cell = cell
    }

    var body: some View {
        let u = PixelMetrics.cell(cell, scale: scale)
        if PixelRaster.hasCJK(text) {
            PixelText(text, color: color, rows: rows, cell: cell)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: CGFloat(PixelRaster.heightCells(rows: rows)) * u)
                .overlay(alignment: .leading) {
                    GeometryReader { geo in
                        PixelText(Self.fitted(text, rows: rows, maxCells: Int(geo.size.width / u)),
                                  color: color, rows: rows, cell: cell)
                    }
                }
        }
    }

    static func fitted(_ text: String, rows: Int, maxCells: Int) -> String {
        if maxCells <= 0 || PixelRaster.widthCells(text, rows: rows) <= maxCells { return text }
        let chars = Array(text)
        var lo = 0
        var hi = chars.count
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            let candidate = String(chars[0..<mid]).trimmingCharacters(in: .whitespaces) + "…"
            if PixelRaster.widthCells(candidate, rows: rows) <= maxCells { lo = mid } else { hi = mid - 1 }
        }
        return String(chars[0..<lo]).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// Navigation / notice text: bitmap font in English, smooth system text in Chinese (Android `PixelChromeText`).
struct PixelChromeText: View {
    var text: String
    var color: Color? = nil
    var rows: Int = 12
    var cell: CGFloat = 2
    var fit: Bool = false

    @Environment(\.locale) private var locale
    @PixelTheme private var px
    @Environment(\.pixelForeground) private var foreground

    init(_ text: String, color: Color? = nil, rows: Int = 12, cell: CGFloat = 2, fit: Bool = false) {
        self.text = text
        self.color = color
        self.rows = rows
        self.cell = cell
        self.fit = fit
    }

    var body: some View {
        if locale.language.languageCode?.identifier == "zh" {
            Text(text)
                .font(.system(size: CGFloat(rows) * cell, weight: .medium))
                .foregroundStyle(color ?? foreground ?? px.ink)
                .lineLimit(1)
        } else if fit {
            PixelTextFit(text, color: color, rows: rows, cell: cell)
        } else {
            PixelText(text, color: color, rows: rows, cell: cell)
        }
    }
}

// MARK: - SF Symbols on the pixel grid

/// An SF Symbol rasterised onto the pixel grid (`rows` pixels tall); falls back to the smooth symbol when unavailable.
struct PixelSymbol: View {
    var systemName: String
    var color: Color? = nil
    var rows: Int = 9
    var cell: CGFloat = 2

    @PixelTheme private var px
    @Environment(\.displayScale) private var scale
    @Environment(\.pixelForeground) private var foreground

    init(_ systemName: String, color: Color? = nil, rows: Int = 9, cell: CGFloat = 2) {
        self.systemName = systemName
        self.color = color
        self.rows = rows
        self.cell = cell
    }

    var body: some View {
        let ink = color ?? foreground ?? px.ink
        let u = PixelMetrics.cell(cell, scale: scale)
        if systemName == "square.grid.2x2" {
            PixelGridGlyph(color: ink, rows: rows, cell: cell)
        } else if let image = PixelRaster.symbolImage(systemName, rows: rows) {
            Image(uiImage: image)
                .renderingMode(.template)
                .resizable()
                .interpolation(.none)
                .antialiased(false)
                .frame(width: CGFloat(rows) * u, height: CGFloat(rows) * u)
                .foregroundStyle(ink)
                .accessibilityHidden(true)
        } else {
            Image(systemName: systemName)
                .font(.system(size: CGFloat(rows) * u, weight: .semibold))
                .foregroundStyle(ink)
                .accessibilityHidden(true)
        }
    }
}

/// Matrix icon: four outlined squares with a one-cell gap, the top-left one filled (the 2x2 grid glyph collapses when rasterised).
private struct PixelGridGlyph: View {
    var color: Color
    var rows: Int
    var cell: CGFloat
    @Environment(\.displayScale) private var scale

    var body: some View {
        let u = PixelMetrics.cell(cell, scale: scale)
        let side = (rows - 1) / 2
        let color = self.color
        Canvas { ctx, _ in
            for q in 0..<4 {
                let ox = q % 2 == 0 ? 0 : side + 1
                let oy = q / 2 == 0 ? 0 : side + 1
                for y in 0..<side {
                    for x in 0..<side {
                        let edge = x == 0 || y == 0 || x == side - 1 || y == side - 1
                        if q == 0 || edge { ctx.pixelCells(u, x: ox + x, y: oy + y, w: 1, h: 1, color: color) }
                    }
                }
            }
        }
        .frame(width: CGFloat(rows) * u, height: CGFloat(rows) * u)
        .accessibilityHidden(true)
    }
}

// MARK: - 5 x 7 digits

/// Fixed-width 5x7 digit glyphs (so a running stopwatch never jitters). ':' and '.' are one cell wide.
let PixelDigitGlyphs: [Character: [String]] = [
    "0": [".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."],
    "1": ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."],
    "2": [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"],
    "3": ["#####", "...#.", "..#..", "...#.", "....#", "#...#", ".###."],
    "4": ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
    "5": ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
    "6": ["..##.", ".#...", "#....", "####.", "#...#", "#...#", ".###."],
    "7": ["#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."],
    "8": [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
    "9": [".###.", "#...#", "#...#", ".####", "....#", "...#.", ".##.."],
    ":": [".", ".", "#", ".", "#", ".", "."],
    ".": [".", ".", ".", ".", ".", ".", "#"],
]

/// Width of `text` in cells (glyphs plus one-cell gaps), Android `pixelDigitsUnits`.
func pixelDigitsUnits(_ text: String) -> Int {
    text.reduce(0) { $0 + (PixelDigitGlyphs[$1]?.first?.count ?? 3) + 1 } - 1
}

/// Digits (and ':' '.') in the 5x7 pixel font, each cell `cell` points.
struct PixelDigits: View {
    var text: String
    var color: Color? = nil
    var cell: CGFloat = 2

    @PixelTheme private var px
    @Environment(\.displayScale) private var scale
    @Environment(\.pixelForeground) private var foreground

    init(_ text: String, color: Color? = nil, cell: CGFloat = 2) {
        self.text = text
        self.color = color
        self.cell = cell
    }

    var body: some View {
        let u = PixelMetrics.cell(cell, scale: scale)
        let ink = color ?? foreground ?? px.ink
        let text = self.text
        Canvas { ctx, _ in
            var x = 0
            for ch in text {
                guard let g = PixelDigitGlyphs[ch] else { x += 4; continue }
                for (r, row) in g.enumerated() {
                    for (c, b) in row.enumerated() where b == "#" {
                        ctx.pixelCells(u, x: x + c, y: r, w: 1, h: 1, color: ink)
                    }
                }
                x += (g.first?.count ?? 3) + 1
            }
        }
        .frame(width: CGFloat(max(pixelDigitsUnits(text), 1)) * u, height: 7 * u)
        .accessibilityRepresentation { Text(text) }
    }
}

// MARK: - Character-grid icons

/// Hand-drawn pixel icons ('#' = ink; r y g b = paint dabs), ported from Android.
enum PixelIconGrids {
    static let play = ["#....", "##...", "###..", "####.", "###..", "##...", "#...."]
    static let pause = ["##.##", "##.##", "##.##", "##.##", "##.##", "##.##", "##.##"]
    static let stop = ["######", "######", "######", "######", "######", "######"]
    static let reset = ["..#......", ".######..", "..#....#.", "........#", "#.......#", "#.......#", "#.......#", ".#.....#.", "..#####.."]
    static let trash = ["..###..", "#######", ".......", ".#####.", ".#.#.#.", ".#.#.#.", ".#.#.#.", ".#####."]
    static let info = ["##", "..", "##", "##", "##", "##", "##"]
    static let pencil = [".....##", "....###", "...###.", "..###..", ".###...", "###....", "##....."]
    static let pin = [".###.", ".###.", ".###.", "#####", "..#..", "..#..", "..#.."]
    static let eye = ["...###...", ".##...##.", "#...#...#", "#..###..#", "#...#...#", ".##...##.", "...###..."]
    static let eyeSlash = ["#..###...", ".##...##.", "#.#.#...#", "#..###..#", "#...#.#.#", ".##...##.", "...###..#"]
    static let forwardEnd = ["#....#", "##...#", "###..#", "####.#", "###..#", "##...#", "#....#"]
    static let backwardEnd = ["#....#", "#...##", "#..###", "#.####", "#..###", "#...##", "#....#"]
    static let palette = ["...####...", ".##....##.", "#..r..y..#", "#........#", "#.g...####", "#....#....", "#..b.#....", ".#....#...", "..#####..."]
    static let plus = ["..##..", "..##..", "######", "######", "..##..", "..##.."]
    static let check = ["........##", ".......##.", "##....##..", ".##..##...", "..####....", "...##....."]
    static let enterFullscreen = ["####..####", "##......##", "#.#....#.#", "#........#", "..........", "..........", "#........#", "#.#....#.#", "##......##", "####..####"]
    static let exitFullscreen = ["#.#....#.#", ".##....##.", "###....###", "..........", "..........", "..........", "..........", "###....###", ".##....##.", "#.#....#.#"]

    /// Hand-drawn grid for an SF Symbol name when the kit has one (Android `pixelIconFor`), else nil.
    static func grid(forSymbol name: String) -> [String]? {
        switch name {
        case "play.fill": play
        case "pause.fill": pause
        case "stop.fill": stop
        case "arrow.counterclockwise": reset
        case "forward.end.fill": forwardEnd
        case "backward.end.fill": backwardEnd
        case "trash.fill", "trash": trash
        case "info": info
        case "pencil": pencil
        case "pin.fill": pin
        case "eye": eye
        case "eye.slash": eyeSlash
        case "plus": plus
        case "checkmark": check
        case "paintpalette": palette
        default: nil
        }
    }
}

/// Draws a character-grid icon; '#' uses `color` (or the skin ink), letters use their paint colour.
struct PixelIcon: View {
    var grid: [String]
    var color: Color? = nil
    var cell: CGFloat = 2

    @PixelTheme private var px
    @Environment(\.displayScale) private var scale
    @Environment(\.pixelForeground) private var foreground

    init(grid: [String], color: Color? = nil, cell: CGFloat = 2) {
        self.grid = grid
        self.color = color
        self.cell = cell
    }

    private static func dab(_ c: Character) -> Color? {
        switch c {
        case "r": Color(argb: 0xFFFF5A4E)
        case "y": Color(argb: 0xFFFFC93C)
        case "g": Color(argb: 0xFF3FCF6A)
        case "b": Color(argb: 0xFF3A8DFF)
        default: nil
        }
    }

    var body: some View {
        let u = PixelMetrics.cell(cell, scale: scale)
        let ink = color ?? foreground ?? px.ink
        let grid = self.grid
        let cols = grid.map(\.count).max() ?? 1
        Canvas { ctx, _ in
            for (r, row) in grid.enumerated() {
                for (c, ch) in row.enumerated() {
                    let paint: Color? = ch == "#" ? ink : PixelIcon.dab(ch)
                    if let paint { ctx.pixelCells(u, x: c, y: r, w: 1, h: 1, color: paint) }
                }
            }
        }
        .frame(width: CGFloat(cols) * u, height: CGFloat(max(grid.count, 1)) * u)
        .accessibilityHidden(true)
    }
}
