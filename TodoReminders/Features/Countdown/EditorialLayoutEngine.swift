import CoreText
import Observation
import SwiftUI
import UIKit

// Typography and measurement for the editorial poster, ported from Android EditorialLayoutEngine.kt.
// Text is measured and drawn with Core Text so the fitted sizes are exactly what is drawn.

// MARK: - Fonts

/// Magazine type: Didone italic numbers, Song / Mincho / Myeongjo serif titles for CJK, Didone roman for
/// Latin. Android downloads Bodoni Moda / Noto Serif SC/TC/JP/KR from Google Fonts; iOS uses the closest
/// Apple faces and downloads Songti / AppleMyungjo on demand (system downloadable fonts), re-laying out the
/// posters once a face lands (Android editorialFontsToken).
@MainActor
@Observable
final class EditorialFonts {
    static let shared = EditorialFonts()

    enum Family: Hashable { case number, latin, sc, tc, jp, kr, sans }

    /// Bumped when a downloadable face finishes; layouts key on it.
    private(set) var revision = 0
    @ObservationIgnored private var requested: Set<String> = []

    nonisolated static func family(for text: String) -> Family {
        var cjk = false
        for s in text.unicodeScalars {
            let code = s.value
            if (0xAC00...0xD7AF).contains(code) || (0x1100...0x11FF).contains(code) { return .kr }
            if (0x3040...0x30FF).contains(code) { return .jp }
            if (0x4E00...0x9FFF).contains(code) || (0x3400...0x4DBF).contains(code) { cjk = true }
        }
        if !cjk { return .latin }
        let locale = Locale.current
        let script = locale.language.script?.identifier
        let region = locale.region?.identifier
        if locale.language.languageCode?.identifier == "zh" && (script == "Hant" || ["TW", "HK", "MO"].contains(region ?? "")) {
            return .tc
        }
        return .sc
    }

    /// PostScript names tried in order for each family; the first installed one wins.
    nonisolated private static func names(_ family: Family, italic: Bool, heavy: Bool) -> [String] {
        switch family {
        case .number:
            return ["BodoniSvtyTwoITCTT-BookIta", "BodoniSvtyTwoOSITCTT-BookIt"]
        case .latin:
            return italic ? ["BodoniSvtyTwoITCTT-BookIta"] : ["BodoniSvtyTwoITCTT-Bold", "BodoniSvtyTwoITCTT-Book"]
        case .sc:
            return ["STSongti-SC-Bold", "HiraMinProN-W6"]
        case .tc:
            return ["STSongti-TC-Bold", "HiraMinProN-W6"]
        case .jp:
            return ["HiraMinProN-W6", "HiraMinProN-W3"]
        case .kr:
            return ["AppleMyungjo", "HiraMinProN-W6"]
        case .sans:
            return []
        }
    }

    /// Faces that are not installed by default but can be fetched from Apple.
    nonisolated private static func downloadable(_ family: Family) -> String? {
        switch family {
        case .sc: return "STSongti-SC-Bold"
        case .tc: return "STSongti-TC-Bold"
        case .kr: return "AppleMyungjo"
        default: return nil
        }
    }

    nonisolated static func font(_ family: Family, size: CGFloat, italic: Bool = false, heavy: Bool = false) -> UIFont {
        let size = max(1, size)
        if family == .sans {
            return UIFont.systemFont(ofSize: size, weight: heavy ? .black : .bold)
        }
        for name in names(family, italic: italic, heavy: heavy) {
            if let f = UIFont(name: name, size: size) { return f }
        }
        // Last resort: the system serif design.
        var descriptor = UIFont.systemFont(ofSize: size, weight: .bold).fontDescriptor
        if let serif = descriptor.withDesign(.serif) { descriptor = serif }
        if italic, let slanted = descriptor.withSymbolicTraits(.traitItalic) { descriptor = slanted }
        return UIFont(descriptor: descriptor, size: size)
    }

    /// Asks the system for a downloadable face the first time it is needed.
    func ensure(_ family: Family) {
        guard let name = Self.downloadable(family), !requested.contains(name) else { return }
        requested.insert(name)
        if UIFont(name: name, size: 12) != nil { return }
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: name] as CFDictionary)
        CTFontDescriptorMatchFontDescriptorsWithProgressHandler([descriptor] as CFArray, nil) { state, _ in
            if state == .didFinish {
                Task { @MainActor in
                    EditorialFonts.shared.revision &+= 1
                    EditorialLayoutEngine.clearCache()
                }
            }
            return true
        }
    }
}

// MARK: - Paragraph

/// A laid-out paragraph: Core Text lines with their x offset (alignment) and baseline from the top.
/// Line boxes follow Compose LineHeightStyle(Center, Trim.Both): baseline_i = ascent + i × lineHeight and
/// height = ascent + descent + (n − 1) × lineHeight.
final class EditorialParagraph {
    let lines: [CTLine]
    let lineX: [CGFloat]
    let baselines: [CGFloat]
    let size: CGSize
    let lineWidths: [CGFloat]

    init(lines: [CTLine], lineX: [CGFloat], baselines: [CGFloat], size: CGSize, lineWidths: [CGFloat]) {
        self.lines = lines
        self.lineX = lineX
        self.baselines = baselines
        self.size = size
        self.lineWidths = lineWidths
    }

    var firstBaseline: CGFloat { baselines.first ?? 0 }

    /// Draws in a y-down (UIKit / SwiftUI) context with the context's fill color.
    func draw(in cg: CGContext, at origin: CGPoint, color: CGColor) {
        cg.saveGState()
        cg.setFillColor(color)
        cg.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for (i, line) in lines.enumerated() {
            cg.textPosition = CGPoint(x: origin.x + lineX[i], y: origin.y + baselines[i])
            CTLineDraw(line, cg)
        }
        cg.restoreGState()
    }
}

struct EditorialTextStyle {
    var font: UIFont
    /// Letter spacing in ems.
    var tracking: CGFloat = 0
    /// Line height in ems; nil = the font's own ascent + descent.
    var lineHeight: CGFloat? = nil
    var align: EditorialAlign = .start
    /// Compose LineBreak.Heading: balanced lines.
    var balanced = false
}

enum EditorialText {
    private static func attributed(_ text: String, _ style: EditorialTextStyle) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: style.font,
            .kern: style.tracking * style.font.pointSize,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ])
    }

    static func lineWidth(_ line: CTLine) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    /// Width of `text` on one line.
    static func measure(_ text: String, _ style: EditorialTextStyle) -> CGFloat {
        lineWidth(CTLineCreateWithAttributedString(attributed(text, style)))
    }

    /// Breaks `para` (no hard breaks) into line ranges at `width`.
    private static func breakLines(_ typesetter: CTTypesetter, length: Int, width: Double) -> [CFRange] {
        var ranges: [CFRange] = []
        var start = 0
        while start < length {
            var count = CTTypesetterSuggestLineBreak(typesetter, start, width)
            if count <= 0 { count = 1 }
            ranges.append(CFRange(location: start, length: count))
            start += count
        }
        return ranges
    }

    /// Lays out `text`; `width` nil means no soft wrapping (single line per hard break).
    static func paragraph(_ text: String, _ style: EditorialTextStyle, width: CGFloat?, maxLines: Int = .max) -> EditorialParagraph {
        let font = style.font
        let ascent = font.ascender
        let descent = -font.descender
        let lh = style.lineHeight.map { $0 * font.pointSize } ?? (ascent + descent)
        let full = attributed(text, style)
        let ns = full.string as NSString
        var lines: [CTLine] = []
        var truncated = false

        // Hard breaks first, then soft wrapping inside each paragraph.
        var paraStart = 0
        let total = ns.length
        var paragraphs: [NSRange] = []
        while paraStart <= total {
            let r = ns.range(of: "\n", options: [], range: NSRange(location: paraStart, length: total - paraStart))
            if r.location == NSNotFound {
                paragraphs.append(NSRange(location: paraStart, length: total - paraStart))
                break
            }
            paragraphs.append(NSRange(location: paraStart, length: r.location - paraStart))
            paraStart = r.location + 1
        }

        outer: for p in paragraphs {
            let sub = full.attributedSubstring(from: p)
            if sub.length == 0 {
                lines.append(CTLineCreateWithAttributedString(sub))
            } else if let width {
                let typesetter = CTTypesetterCreateWithAttributedString(sub)
                var ranges = breakLines(typesetter, length: sub.length, width: Double(max(width, 1)))
                if style.balanced, ranges.count > 1 {
                    // Narrowest width that keeps the same number of lines: even, headline-like lines.
                    let target = ranges.count
                    var lo = Double(width) * 0.4, hi = Double(width)
                    for _ in 0..<10 {
                        let mid = (lo + hi) / 2
                        if breakLines(typesetter, length: sub.length, width: mid).count <= target { hi = mid } else { lo = mid }
                    }
                    ranges = breakLines(typesetter, length: sub.length, width: hi)
                }
                for (i, range) in ranges.enumerated() {
                    if lines.count == maxLines - 1 && (i < ranges.count - 1 || p.location + p.length < total) {
                        // Last allowed line: the rest of the text, ellipsized.
                        let restStart = p.location + range.location
                        let rest = full.attributedSubstring(from: NSRange(location: restStart, length: total - restStart))
                        let flat = NSMutableAttributedString(attributedString: rest)
                        flat.mutableString.replaceOccurrences(of: "\n", with: " ", options: [], range: NSRange(location: 0, length: flat.length))
                        let restLine = CTLineCreateWithAttributedString(flat)
                        let token = CTLineCreateWithAttributedString(attributed("\u{2026}", style))
                        lines.append(CTLineCreateTruncatedLine(restLine, Double(width), .end, token) ?? restLine)
                        truncated = true
                        break outer
                    }
                    let lineString = sub.attributedSubstring(from: NSRange(location: range.location, length: range.length))
                    // Drop the trailing space a soft break leaves at the end of the line.
                    let trimmed = NSMutableAttributedString(attributedString: lineString)
                    while trimmed.length > 0, let last = trimmed.string.last, last == " " {
                        trimmed.deleteCharacters(in: NSRange(location: trimmed.length - 1, length: 1))
                    }
                    lines.append(CTLineCreateWithAttributedString(trimmed))
                }
            } else {
                if lines.count == maxLines { truncated = true; break }
                lines.append(CTLineCreateWithAttributedString(sub))
            }
            if lines.count >= maxLines && p.location + p.length < total {
                truncated = true
                break
            }
        }
        _ = truncated

        let widths = lines.map(lineWidth)
        let boxWidth = width ?? (widths.max() ?? 0)
        let xs: [CGFloat] = widths.map { lw in
            switch style.align {
            case .start: return 0
            case .center: return (boxWidth - lw) / 2
            case .end: return boxWidth - lw
            }
        }
        let n = max(lines.count, 1)
        let baselines = (0..<lines.count).map { ascent + CGFloat($0) * lh }
        let height = ascent + descent + CGFloat(n - 1) * lh
        return EditorialParagraph(lines: lines, lineX: xs, baselines: baselines,
                                  size: CGSize(width: boxWidth, height: height), lineWidths: widths)
    }
}

// MARK: - Content

/// The four pieces of existing data the poster may show. Nothing is invented.
struct EditorialContent: Hashable {
    let number: String
    let unit: String
    let title: String
    let date: String
    let note: String

    init(number: String, unit: String, title: String, date: String, note: String) {
        self.number = number; self.unit = unit; self.title = title; self.date = date; self.note = note
    }

    init(item: CountdownItem, data d: CountdownStyleData) {
        if d.target == nil {
            number = "—"; unit = ""
        } else if d.isToday {
            number = String(localized: "CountdownFace.today"); unit = ""
        } else if d.days < 0 {
            number = "\(-d.days)"; unit = String(localized: "Editorial.unitAgo \(-d.days)")
        } else if d.days > 0 {
            number = "\(d.days)"; unit = String(localized: "Editorial.unitLeft \(d.days)")
        } else {
            number = d.value; unit = d.unit
        }
        title = d.title
        date = [d.dateLine, d.yearLine].filter { !$0.isEmpty }.joined(separator: " · ")
        note = item.descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Layout engine

/// Measured text block: every piece positioned in poster points.
struct EditorialTextBlock {
    let number: EditorialParagraph
    let numberPos: CGPoint
    let unit: EditorialParagraph?
    let unitPos: CGPoint
    let title: EditorialParagraph?
    let titlePos: CGPoint
    let date: EditorialParagraph?
    let datePos: CGPoint
    let bounds: CGRect
}

struct EditorialNoteBlock {
    let text: EditorialParagraph
    let pos: CGPoint
    let bounds: CGRect
}

enum EditorialLayoutEngine {
    private final class Box<T> { let value: T; init(_ v: T) { value = v } }
    private static let textCache = NSCache<NSString, Box<EditorialTextBlock>>()
    private static let noteCache = NSCache<NSString, Box<EditorialNoteBlock>>()

    static func clearCache() {
        textCache.removeAllObjects()
        noteCache.removeAllObjects()
    }

    private static func isCjk(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x2E80...0x9FFF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) }
    }

    /// Hard line breaks after at most `n` characters (CJK by character, Latin by word).
    static func breakTitle(_ title: String, _ n: Int) -> String {
        guard n > 0, title.count > n else { return title }
        if isCjk(title) && !title.contains(" ") {
            var out: [String] = []
            var chunk = ""
            for ch in title {
                chunk.append(ch)
                if chunk.count == n { out.append(chunk); chunk = "" }
            }
            if !chunk.isEmpty { out.append(chunk) }
            return out.joined(separator: "\n")
        }
        var out = ""
        var line = 0
        for word in title.split(separator: " ").map(String.init) where !word.isEmpty {
            if line > 0 && line + 1 + word.count > n { out += "\n"; line = 0 }
            else if line > 0 { out += " "; line += 1 }
            out += word
            line += word.count
        }
        return out
    }

    private static func x(for a: EditorialAlign, box: CGRect, width w: CGFloat) -> CGFloat {
        switch a {
        case .start: return box.minX
        case .center: return box.minX + (box.width - w) / 2
        case .end: return box.maxX - w
        }
    }

    /// Wraps a "January 1 · 2027 · Friday" date only at its separators: a segment never splits inside, and a
    /// line never ends or starts with the dot (the dot that falls at a break is dropped).
    static func dateLines(_ raw: String, width: CGFloat, measure: (String) -> CGFloat) -> String {
        let segs = raw.components(separatedBy: " · ")
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "\u{00A0}") }
            .filter { !$0.isEmpty }
        var lines: [String] = []
        var cur = ""
        for seg in segs {
            let trial = cur.isEmpty ? seg : "\(cur) · \(seg)"
            if cur.isEmpty || measure(trial) <= width { cur = trial } else { lines.append(cur); cur = seg }
        }
        if !cur.isEmpty { lines.append(cur) }
        return lines.joined(separator: "\n")
    }

    /// Fits days (primary), title (secondary) and date (auxiliary) into `box`: binary search on the number
    /// size; title / date sizes follow the box width and stay below the number, so nothing overflows.
    static func layoutText(_ c: EditorialContent, box: CGRect, layout: EditorialLayout, fontsRevision: Int) -> EditorialTextBlock {
        let key = "\(c.hashValue)|\(layout.hashValue)|\(box.minX),\(box.minY),\(box.width),\(box.height)|\(fontsRevision)|\(Locale.current.identifier)" as NSString
        if let hit = textCache.object(forKey: key) { return hit.value }
        let result = computeText(c, box: box, layout: layout)
        textCache.setObject(Box(result), forKey: key)
        return result
    }

    private static func computeText(_ c: EditorialContent, box: CGRect, layout: EditorialLayout) -> EditorialTextBlock {
        let w = max(box.width, 1)
        let h = max(box.height, 1)
        let titleText = breakTitle(c.title, layout.titleMaxChars)
        let riso = layout.print == .riso
        let titleFamily: EditorialFonts.Family = riso ? .sans : EditorialFonts.family(for: titleText)
        let cjkTitle = riso || titleFamily != .latin
        let t0 = min(max(w * 0.165, 9), 60) * layout.titleScale
        let d0 = min(max(t0 * 0.40, 7), 22) * layout.dateScale
        let dateFamily = EditorialFonts.family(for: c.date)
        let unitFamily = EditorialFonts.family(for: c.unit)

        struct Trial {
            let n: EditorialParagraph
            let u: EditorialParagraph?
            let t: EditorialParagraph?
            let d: EditorialParagraph?
            let gap1: CGFloat
            let gap2: CGFloat
            let unitGap: CGFloat
            var rowW: CGFloat { n.size.width + (u.map { unitGap + $0.size.width } ?? 0) }
            var total: CGFloat {
                n.size.height + (t.map { gap1 + $0.size.height } ?? 0) + (d.map { gap2 + $0.size.height } ?? 0)
            }
        }

        func trial(_ nPx: CGFloat, titleLines: Int = 4) -> Trial {
            let tPx = min(t0, nPx * 0.66)
            let dPx = min(d0, max(tPx * 0.72, 7))
            let n = EditorialText.paragraph(
                c.number,
                EditorialTextStyle(font: EditorialFonts.font(.number, size: nPx, italic: true), tracking: -0.02, lineHeight: 0.9),
                width: nil, maxLines: 1
            )
            let uPx = min(max(nPx * 0.17, dPx), max(dPx, tPx * 1.05))
            let u: EditorialParagraph? = c.unit.isEmpty ? nil : EditorialText.paragraph(
                c.unit,
                EditorialTextStyle(font: EditorialFonts.font(unitFamily == .latin ? .number : unitFamily, size: uPx, italic: true)),
                width: nil, maxLines: 1
            )
            let t: EditorialParagraph? = titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : EditorialText.paragraph(
                titleText,
                EditorialTextStyle(
                    font: EditorialFonts.font(titleFamily, size: tPx * (riso ? 1.25 : 1), heavy: riso),
                    tracking: cjkTitle ? 0.04 : 0,
                    lineHeight: cjkTitle ? 1.14 : 1.0,
                    align: layout.align,
                    balanced: true
                ),
                width: w, maxLines: titleLines
            )
            let d: EditorialParagraph? = c.date.trimmingCharacters(in: .whitespaces).isEmpty ? nil : {
                let single = EditorialTextStyle(font: EditorialFonts.font(dateFamily, size: dPx), tracking: 0.06)
                let wrapped = dateLines(c.date, width: w) { EditorialText.measure($0, single) }
                var style = single
                style.lineHeight = 1.15
                style.align = layout.align
                return EditorialText.paragraph(wrapped, style, width: w, maxLines: 3)
            }()
            return Trial(n: n, u: u, t: t, d: d, gap1: nPx * 0.04 + tPx * 0.22, gap2: tPx * 0.40, unitGap: uPx * 0.35)
        }

        func fits(_ tr: Trial) -> Bool { tr.rowW <= w && tr.total <= h }
        var lo: CGFloat = 6
        var hi = max(lo, min(h * 0.8, 260) * max(layout.daysScale, 0.6))
        var best: Trial?
        for _ in 0..<14 {
            let mid = (lo + hi) / 2
            let tr = trial(mid)
            if fits(tr) { best = tr; lo = mid } else { hi = mid }
        }
        var result = best ?? trial(lo)
        // Last resort in a tiny box: fewer title lines rather than spilling out.
        var lines = 3
        while !fits(result) && lines >= 1 { result = trial(lo, titleLines: lines); lines -= 1 }
        // Manual size multiplier on the number after fitting (shrinks freely; growth limited to what fits).
        if layout.daysScale < 1 { result = trial(max(lo * layout.daysScale, 6)) }

        let total = result.total
        let top: CGFloat = {
            if layout.textRect.t > 0.45 { return box.maxY - total }
            if layout.textRect.b < 0.55 { return box.minY }
            return box.minY + (h - total) / 2
        }()
        let clampedTop = max(top, box.minY)
        var y = clampedTop
        let numberRowH = result.n.size.height
        let rowX = x(for: layout.align, box: box, width: result.rowW)
        var numberPos = CGPoint.zero
        var unitPos = CGPoint.zero
        var titlePos = CGPoint.zero
        func placeNumber() {
            numberPos = CGPoint(x: rowX, y: y)
            if let u = result.u {
                let baseline = y + result.n.firstBaseline
                unitPos = CGPoint(x: rowX + result.n.size.width + result.unitGap, y: baseline - u.firstBaseline)
            }
            y += numberRowH
        }
        func placeTitle(_ gap: CGFloat) {
            if let t = result.t { titlePos = CGPoint(x: box.minX, y: y + gap); y += gap + t.size.height }
        }
        if layout.numberFirst {
            placeNumber(); placeTitle(result.gap1)
        } else {
            placeTitle(0); if result.t != nil { y += result.gap1 * 0.8 }; placeNumber()
        }
        var datePos = CGPoint.zero
        if let d = result.d {
            datePos = CGPoint(x: box.minX, y: y + result.gap2)
            y += result.gap2 + d.size.height
        }
        let bounds = CGRect(x: min(box.minX, rowX), y: clampedTop,
                            width: max(box.maxX, rowX + result.rowW) - min(box.minX, rowX),
                            height: max(y, clampedTop + 1) - clampedTop)
        return EditorialTextBlock(number: result.n, numberPos: numberPos, unit: result.u, unitPos: unitPos,
                                  title: result.t, titlePos: titlePos, date: result.d, datePos: datePos, bounds: bounds)
    }

    /// Description in its own box: the largest size (<= 16 pt × scale, always below the title) that fits.
    static func layoutNote(_ note: String, box: CGRect, align: EditorialAlign, scale: CGFloat, padding: CGFloat, fontsRevision: Int) -> EditorialNoteBlock {
        let key = "\(note)|\(box.minX),\(box.minY),\(box.width),\(box.height)|\(align.rawValue)|\(scale)|\(padding)|\(fontsRevision)" as NSString
        if let hit = noteCache.object(forKey: key) { return hit.value }
        let inner = box.insetBy(dx: padding, dy: padding)
        let w = max(inner.width, 1)
        let family = EditorialFonts.family(for: note)
        func style(_ px: CGFloat) -> EditorialTextStyle {
            EditorialTextStyle(font: EditorialFonts.font(family, size: px, italic: family == .latin), lineHeight: 1.2, align: align)
        }
        func overflows(_ px: CGFloat) -> Bool {
            EditorialText.paragraph(note, style(px), width: w).size.height > inner.height
        }
        var lo: CGFloat = 6
        var hi = 16 * scale
        for _ in 0..<10 {
            let mid = (lo + hi) / 2
            if !overflows(mid) { lo = mid } else { hi = mid }
        }
        // At the smallest size a long note keeps only the lines that fit, ellipsized.
        let s = style(lo)
        let lh = 1.2 * s.font.pointSize
        let firstH = s.font.ascender - s.font.descender
        let maxLines = max(1, Int(floor((inner.height - firstH) / lh)) + 1)
        let best = EditorialText.paragraph(note, s, width: w, maxLines: maxLines)
        let y = inner.minY + max((inner.height - best.size.height) / 2, 0)
        let result = EditorialNoteBlock(text: best, pos: CGPoint(x: inner.minX, y: y), bounds: box)
        noteCache.setObject(Box(result), forKey: key)
        return result
    }
}

// MARK: - Photo luminance and ink

/// Low-res luminance grid of a photo (linear light), computed once per image, for picking ink under text.
final class EditorialLumGrid {
    let w: Int
    let h: Int
    let lum: [Float]

    init(w: Int, h: Int, lum: [Float]) { self.w = w; self.h = h; self.lum = lum }

    func at(_ u: CGFloat, _ v: CGFloat) -> Float {
        let x = min(max(Int(u * CGFloat(w - 1)), 0), w - 1)
        let y = min(max(Int(v * CGFloat(h - 1)), 0), h - 1)
        return lum[y * w + x]
    }

    private static let cache = NSCache<UIImage, EditorialLumGrid>()

    static func of(_ photo: UIImage) -> EditorialLumGrid? {
        if let hit = cache.object(forKey: photo) { return hit }
        guard let cg = photo.cgImage else { return nil }
        let s = 48 / CGFloat(max(cg.width, cg.height))
        let gw = max(Int(CGFloat(cg.width) * s), 1)
        let gh = max(Int(CGFloat(cg.height) * s), 1)
        var bytes = [UInt8](repeating: 0, count: gw * gh * 4)
        let ok: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: gw, height: gh, bitsPerComponent: 8, bytesPerRow: gw * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: gw, height: gh))
            return true
        }
        guard ok else { return nil }
        func lin(_ v: UInt8) -> Float {
            let f = Float(v) / 255
            return f <= 0.04045 ? f / 12.92 : powf((f + 0.055) / 1.055, 2.4)
        }
        var lum = [Float](repeating: 0, count: gw * gh)
        // Bitmap memory starts with the top row of the drawn image.
        for i in 0..<(gw * gh) {
            lum[i] = 0.2126 * lin(bytes[i * 4]) + 0.7152 * lin(bytes[i * 4 + 1]) + 0.0722 * lin(bytes[i * 4 + 2])
        }
        let grid = EditorialLumGrid(w: gw, h: gh, lum: lum)
        cache.setObject(grid, forKey: photo)
        return grid
    }

    /// 2% / 98% luma (gamma space): the print stretches every picture to the full ink range.
    func printLevels() -> (CGFloat, CGFloat) {
        let v = lum.map { powf($0, 1 / 2.2) }.sorted()
        guard !v.isEmpty else { return (0.05, 0.95) }
        let lo = v[min(max(Int(Float(v.count) * 0.02), 0), v.count - 1)]
        let hi = v[min(max(Int(Float(v.count) * 0.98), 0), v.count - 1)]
        if hi - lo < 0.15 { return (CGFloat(max(lo - 0.1, 0)), CGFloat(min(hi + 0.1, 1))) }
        return (CGFloat(lo), CGFloat(hi))
    }
}

/// Where the photo sits inside its container after crop-to-fill, zoom and pan.
func editorialImageDst(_ container: CGRect, imageSize: CGSize, zoom: CGFloat, panX: CGFloat, panY: CGFloat) -> CGRect {
    let s = max(container.width / max(imageSize.width, 1), container.height / max(imageSize.height, 1)) * max(zoom, 1)
    let sw = imageSize.width * s
    let sh = imageSize.height * s
    let ox = sw - container.width
    let oy = sh - container.height
    let left = container.minX - ox * (min(max(panX, -1), 1) + 1) / 2
    let top = container.minY - oy * (min(max(panY, -1), 1) + 1) / 2
    return CGRect(x: left, y: top, width: sw, height: sh)
}

struct EditorialInk {
    let primary: Color
    let secondary: Color
    let onPhoto: Bool
    let scrim: Color
    let scrimAlpha: CGFloat
    /// Primary ink is the light one (used for knock-out type in print mode).
    let isLight: Bool
}

/// Samples the luminance under `region` (photo where the shape covers it) and picks dark or light ink by
/// worst-case contrast; when neither reaches 4.5:1 a local scrim is requested.
func editorialInk(
    region: CGRect,
    inside: (CGPoint) -> Bool,
    dst: CGRect?,
    grid: EditorialLumGrid?,
    paperLum: Float,
    darkInk: Color,
    lightInk: Color,
    photoTint: Float,
    photoOnly: Bool = true
) -> EditorialInk {
    var samples: [Float] = []
    var onPhoto = 0
    for iy in 0..<8 {
        for ix in 0..<8 {
            let p = CGPoint(x: region.minX + region.width * (CGFloat(ix) + 0.5) / 8,
                            y: region.minY + region.height * (CGFloat(iy) + 0.5) / 8)
            let isIn = inside(p)
            if photoOnly && !isIn { continue }
            let l: Float
            if isIn {
                onPhoto += 1
                if let grid, let dst, dst.width > 0, dst.height > 0 {
                    l = grid.at((p.x - dst.minX) / dst.width, (p.y - dst.minY) / dst.height)
                } else {
                    l = photoTint
                }
            } else {
                l = paperLum
            }
            samples.append(l)
        }
    }
    let paperScrim = Color(argb: 0xFFF7F3EC)
    if samples.isEmpty {
        return EditorialInk(primary: darkInk, secondary: darkInk.opacity(0.72), onPhoto: false, scrim: paperScrim, scrimAlpha: 0, isLight: false)
    }
    samples.sort()
    let darkL: Float = 0.02
    let lightL: Float = 0.92
    func contrast(_ a: Float, _ b: Float) -> Float { (max(a, b) + 0.05) / (min(a, b) + 0.05) }
    let lowBg = samples[Int(Float(samples.count) * 0.1)]
    let highBg = samples[min(Int(Float(samples.count) * 0.9), samples.count - 1)]
    let darkWorst = contrast(darkL, highBg)
    let lightWorst = contrast(lightL, lowBg)
    let useDark = darkWorst >= lightWorst
    let worst = max(darkWorst, lightWorst)
    let scrimAlpha: CGFloat = (worst >= 4.5 || onPhoto == 0) ? 0 : CGFloat(min(max((4.5 - worst) / 4.5 * 0.9 + 0.18, 0), 0.62))
    if useDark {
        return EditorialInk(primary: darkInk, secondary: darkInk.opacity(0.72), onPhoto: onPhoto > 0, scrim: paperScrim, scrimAlpha: scrimAlpha, isLight: false)
    }
    return EditorialInk(primary: lightInk, secondary: lightInk.opacity(0.82), onPhoto: onPhoto > 0, scrim: Color(argb: 0xFF0E0C0A), scrimAlpha: scrimAlpha, isLight: true)
}
