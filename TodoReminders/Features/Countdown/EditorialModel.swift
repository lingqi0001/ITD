import Foundation
import Observation
import SwiftUI

// Editorial ("magazine") poster model, ported from Android EditorialStore.kt.
// Everything is relative (0...1 of the poster), so a layout keeps its composition on any card size and
// re-flows when the days change. JSON (v2) uses exactly the Android keys and enum names.

enum EditorialTemplate: String, CaseIterable, Identifiable {
    /// Photo above, text block below.
    case imageTop = "ImageTop"
    /// Text block above, arched photo below.
    case textTop = "TextTop"
    /// Photo left, text right.
    case split = "Split"
    /// Text set straight on a near full-bleed photo.
    case overlay = "Overlay"
    /// Magazine cover: slanted photo, the number crossing its lower edge.
    case cover = "Cover"
    /// Tall narrow photo column on the right, text column on the left.
    case column = "Column"
    /// Travel cover: wide photo with a rising lower edge, sticky note top-left.
    case journey = "Journey"
    /// Gallery: text column left, photo bleeding off the right with a slanted left edge.
    case gallery = "Gallery"
    /// Risograph flyer: huge heavy title on top, one-ink photo below.
    case riso = "Riso"
    /// Halftone engraving: one-ink screened photo full bleed, big serif title top-left.
    case engraving = "Engraving"
    /// Type only, no picture box. Default when there is no photo.
    case typeOnly = "TypeOnly"

    var id: String { rawValue }
}

/// Print process applied to the whole poster.
enum EditorialPrint: String, CaseIterable, Identifiable {
    case none = "None", riso = "Riso", halftone = "Halftone"
    var id: String { rawValue }
}

enum EditorialShape: String, CaseIterable, Identifiable {
    case rect = "Rect", chamfer = "Chamfer", arch = "Arch", slant = "Slant", riseBottom = "RiseBottom", slantLeft = "SlantLeft"
    var id: String { rawValue }
}

enum EditorialAlign: String, CaseIterable, Identifiable {
    case start = "Start", center = "Center", end = "End"
    var id: String { rawValue }
}

/// Relative rectangle in poster space; every edge is a 0...1 fraction of the poster.
struct ERect: Equatable, Hashable {
    var l: CGFloat
    var t: CGFloat
    var r: CGFloat
    var b: CGFloat

    init(_ l: CGFloat, _ t: CGFloat, _ r: CGFloat, _ b: CGFloat) {
        self.l = l; self.t = t; self.r = r; self.b = b
    }

    var w: CGFloat { r - l }
    var h: CGFloat { b - t }

    func contains(_ x: CGFloat, _ y: CGFloat) -> Bool { x >= l && x <= r && y >= t && y <= b }

    func offset(_ dx: CGFloat, _ dy: CGFloat) -> ERect {
        let ndx = min(max(dx, -l), 1 - r)
        let ndy = min(max(dy, -t), 1 - b)
        return ERect(l + ndx, t + ndy, r + ndx, b + ndy)
    }

    /// Sanitized copy: inside the poster, at least `minW` x `minH`.
    func normalized(minW: CGFloat = 0.12, minH: CGFloat = 0.06) -> ERect {
        var nl = min(max(Swift.min(l, r), 0), 1 - minW)
        var nt = min(max(Swift.min(t, b), 0), 1 - minH)
        let nr = min(max(Swift.max(l, r), nl + minW), 1)
        let nb = min(max(Swift.max(t, b), nt + minH), 1)
        if nr - nl < minW { nl = max(nr - minW, 0) }
        if nb - nt < minH { nt = max(nb - minH, 0) }
        return ERect(nl, nt, nr, nb)
    }

    func px(_ size: CGSize) -> CGRect {
        CGRect(x: l * size.width, y: t * size.height, width: (r - l) * size.width, height: (b - t) * size.height)
    }

    var json: [String: Any] { ["l": Double(l), "t": Double(t), "r": Double(r), "b": Double(b)] }

    static func from(_ o: Any?, fallback: ERect) -> ERect {
        guard let o = o as? [String: Any] else { return fallback }
        func v(_ k: String, _ f: CGFloat) -> CGFloat { (o[k] as? NSNumber).map { CGFloat($0.doubleValue) } ?? f }
        return ERect(v("l", fallback.l), v("t", fallback.t), v("r", fallback.r), v("b", fallback.b)).normalized()
    }
}

/// One countdown's poster: the template it started from plus every adjustment. Sizes are multipliers on what
/// the layout engine computes, never fixed points.
struct EditorialLayout: Equatable, Hashable {
    static let minScale: CGFloat = 0.6
    static let maxScale: CGFloat = 1.6

    var template: EditorialTemplate
    var shape: EditorialShape
    var imageRect: ERect
    /// >= 1: extra zoom on top of the crop-to-fill scale.
    var imageZoom: CGFloat = 1
    /// -1...1 across the cropped overflow (0 = centered).
    var imagePanX: CGFloat = 0
    var imagePanY: CGFloat = 0
    var tape: Bool = true
    /// Tape center along the photo's top edge, 0...1 of its width.
    var tapeX: CGFloat = 0.5
    var tapeAngle: CGFloat = -4
    var textRect: ERect
    var align: EditorialAlign = .start
    /// Number above the title (true) or title as the kicker above the number (false).
    var numberFirst: Bool = true
    var daysScale: CGFloat = 1
    var titleScale: CGFloat = 1
    var dateScale: CGFloat = 1
    /// Maximum characters per title line; 0 = automatic.
    var titleMaxChars: Int = 0
    var noteRect: ERect
    var noteSticky: Bool = false
    var noteScale: CGFloat = 1
    var print: EditorialPrint = .none

    var json: [String: Any] {
        [
            "v": 2,
            "template": template.rawValue,
            "shape": shape.rawValue,
            "image": imageRect.json,
            "zoom": Double(imageZoom),
            "panX": Double(imagePanX),
            "panY": Double(imagePanY),
            "tape": tape,
            "tapeX": Double(tapeX),
            "tapeAngle": Double(tapeAngle),
            "text": textRect.json,
            "align": align.rawValue,
            "numberFirst": numberFirst,
            "daysScale": Double(daysScale),
            "titleScale": Double(titleScale),
            "dateScale": Double(dateScale),
            "titleMaxChars": titleMaxChars,
            "note": noteRect.json,
            "noteSticky": noteSticky,
            "noteScale": Double(noteScale),
            "print": print.rawValue,
        ]
    }

    static func from(_ o: [String: Any]) -> EditorialLayout? {
        guard let name = o["template"] as? String, let template = EditorialTemplate(rawValue: name) else { return nil }
        let d = EditorialDefaults.forTemplate(template)
        func num(_ k: String, _ f: CGFloat) -> CGFloat { (o[k] as? NSNumber).map { CGFloat($0.doubleValue) } ?? f }
        func bool(_ k: String, _ f: Bool) -> Bool { (o[k] as? NSNumber)?.boolValue ?? f }
        func clamp(_ v: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat { v.isFinite ? min(max(v, a), b) : a }
        let version = (o["v"] as? NSNumber)?.intValue ?? 1
        return EditorialLayout(
            template: template,
            shape: (o["shape"] as? String).flatMap(EditorialShape.init(rawValue:)) ?? d.shape,
            imageRect: ERect.from(o["image"], fallback: d.imageRect),
            imageZoom: clamp(num("zoom", 1), 1, 4),
            imagePanX: clamp(num("panX", 0), -1, 1),
            imagePanY: clamp(num("panY", 0), -1, 1),
            // v1 layouts had tape on by default; nobody chose it, so it starts off.
            tape: version >= 2 ? bool("tape", false) : false,
            tapeX: clamp(num("tapeX", d.tapeX), 0, 1),
            tapeAngle: clamp(num("tapeAngle", d.tapeAngle), -30, 30),
            textRect: ERect.from(o["text"], fallback: d.textRect),
            align: (o["align"] as? String).flatMap(EditorialAlign.init(rawValue:)) ?? d.align,
            numberFirst: bool("numberFirst", d.numberFirst),
            daysScale: clamp(num("daysScale", 1), minScale, maxScale),
            titleScale: clamp(num("titleScale", 1), minScale, maxScale),
            dateScale: clamp(num("dateScale", 1), minScale, maxScale),
            titleMaxChars: min(max((o["titleMaxChars"] as? NSNumber)?.intValue ?? 0, 0), 60),
            noteRect: ERect.from(o["note"], fallback: d.noteRect),
            noteSticky: bool("noteSticky", d.noteSticky),
            noteScale: clamp(num("noteScale", 1), minScale, maxScale),
            print: (o["print"] as? String).flatMap(EditorialPrint.init(rawValue:)) ?? d.print
        )
    }
}

/// The preset compositions. They share type, spacing and material; only the arrangement differs.
enum EditorialDefaults {
    static func forTemplate(_ t: EditorialTemplate) -> EditorialLayout {
        switch t {
        case .imageTop:
            return EditorialLayout(template: t, shape: .rect, imageRect: ERect(0, 0, 1, 0.56),
                                   tape: false, tapeX: 0.22, tapeAngle: -6,
                                   textRect: ERect(0.08, 0.60, 0.92, 0.85), align: .start, numberFirst: true,
                                   noteRect: ERect(0.08, 0.86, 0.92, 0.95))
        case .textTop:
            return EditorialLayout(template: t, shape: .arch, imageRect: ERect(0.14, 0.38, 0.86, 0.86),
                                   tape: false, tapeX: 0.5, tapeAngle: 3,
                                   textRect: ERect(0.08, 0.06, 0.92, 0.34), align: .center, numberFirst: false,
                                   noteRect: ERect(0.12, 0.88, 0.88, 0.96))
        case .split:
            return EditorialLayout(template: t, shape: .chamfer, imageRect: ERect(0, 0, 0.52, 0.70),
                                   tape: false, tapeX: 0.5, tapeAngle: 5,
                                   textRect: ERect(0.56, 0.06, 0.94, 0.70), align: .end, numberFirst: false,
                                   noteRect: ERect(0.06, 0.75, 0.94, 0.94))
        case .overlay:
            return EditorialLayout(template: t, shape: .rect, imageRect: ERect(0.04, 0.03, 0.96, 0.97),
                                   tape: false, tapeX: 0.5, tapeAngle: -3,
                                   textRect: ERect(0.10, 0.62, 0.90, 0.92), align: .start, numberFirst: true,
                                   noteRect: ERect(0.10, 0.07, 0.62, 0.20), noteSticky: true)
        case .cover:
            return EditorialLayout(template: t, shape: .slant, imageRect: ERect(0, 0, 1, 0.74),
                                   tape: false, tapeX: 0.78, tapeAngle: 8,
                                   textRect: ERect(0.06, 0.60, 0.94, 0.94), align: .start, numberFirst: true,
                                   noteRect: ERect(0.50, 0.04, 0.95, 0.16), noteSticky: true)
        case .column:
            return EditorialLayout(template: t, shape: .arch, imageRect: ERect(0.56, 0, 1, 1),
                                   tape: false, tapeX: 0.5, tapeAngle: -5,
                                   textRect: ERect(0.07, 0.06, 0.52, 0.64), align: .start, numberFirst: false,
                                   noteRect: ERect(0.07, 0.70, 0.52, 0.92), noteSticky: true)
        case .journey:
            return EditorialLayout(template: t, shape: .riseBottom, imageRect: ERect(0, 0, 1, 0.80),
                                   tape: false, tapeX: 0.62, tapeAngle: -3,
                                   textRect: ERect(0.06, 0.50, 0.95, 0.97), align: .end, numberFirst: true,
                                   noteRect: ERect(0.04, 0.05, 0.36, 0.27), noteSticky: true)
        case .gallery:
            return EditorialLayout(template: t, shape: .slantLeft, imageRect: ERect(0.44, 0, 1, 1),
                                   tape: false, tapeX: 0.55, tapeAngle: -2,
                                   textRect: ERect(0.06, 0.08, 0.50, 0.62), align: .start, numberFirst: true,
                                   noteRect: ERect(0.03, 0.70, 0.46, 0.88), noteSticky: true)
        case .riso:
            return EditorialLayout(template: t, shape: .rect, imageRect: ERect(0.04, 0.36, 0.96, 0.88),
                                   tape: false,
                                   textRect: ERect(0.05, 0.04, 0.95, 0.34), align: .start, numberFirst: false,
                                   noteRect: ERect(0.08, 0.895, 0.92, 0.975), print: .riso)
        case .typeOnly:
            return EditorialLayout(template: t, shape: .rect, imageRect: ERect(0, 0, 0.12, 0.06),
                                   tape: false,
                                   textRect: ERect(0.07, 0.07, 0.93, 0.74), align: .start, numberFirst: true,
                                   noteRect: ERect(0.07, 0.78, 0.93, 0.94))
        case .engraving:
            return EditorialLayout(template: t, shape: .rect, imageRect: ERect(0, 0, 1, 1),
                                   tape: false,
                                   textRect: ERect(0.05, 0.07, 0.62, 0.46), align: .start, numberFirst: false,
                                   noteRect: ERect(0.04, 0.56, 0.46, 0.74), print: .halftone)
        }
    }

    /// Without a photo there is no picture box at all: the type fills the whole sheet.
    static func typographic(hasNote: Bool) -> EditorialLayout {
        var l = forTemplate(.typeOnly)
        if !hasNote { l.textRect = ERect(0.07, 0.07, 0.93, 0.93) }
        return l
    }

    /// Different countdowns start from different compositions, picked stably from the id (Android's hash).
    static func forId(_ id: String, hasPhoto: Bool) -> EditorialLayout {
        let pool: [EditorialTemplate] = hasPhoto
            ? EditorialTemplate.allCases.filter { $0 != .typeOnly }
            : [.imageTop, .textTop, .split, .cover, .column]
        // Kotlin: id.fold(7) { acc, c -> acc * 31 + c.code } on 32-bit Int over UTF-16 units, then floorMod.
        var h: Int32 = 7
        for unit in id.utf16 { h = h &* 31 &+ Int32(unit) }
        let n = Int32(pool.count)
        let index = Int(((h % n) + n) % n)
        return forTemplate(pool[index])
    }

    /// Switches template but keeps the user's type choices (sizes, chars per line).
    static func switchTemplate(_ current: EditorialLayout, to t: EditorialTemplate) -> EditorialLayout {
        var d = forTemplate(t)
        d.daysScale = current.daysScale
        d.titleScale = current.titleScale
        d.dateScale = current.dateScale
        d.titleMaxChars = current.titleMaxChars
        d.noteScale = current.noteScale
        return d
    }
}

/// Per-countdown poster layouts as JSON in UserDefaults (local to the device, like Android SharedPreferences).
/// Observable: every poster on screen re-renders when the editor saves.
@MainActor
@Observable
final class EditorialStore {
    static let shared = EditorialStore()

    /// Bumped on every save / reset; reading it in a view body subscribes to edits.
    private var revision = 0
    @ObservationIgnored private var cache: [String: EditorialLayout] = [:]
    @ObservationIgnored private var missing: Set<String> = []

    private static func key(_ id: String) -> String { "countdown.editorial.\(id)" }

    /// The saved layout, or the id's default composition. Anything the user saved wins.
    func layout(for id: String, hasPhoto: Bool, hasNote: Bool) -> EditorialLayout {
        _ = revision
        if let hit = cache[id] { return hit }
        if !missing.contains(id) {
            if let raw = UserDefaults.standard.string(forKey: Self.key(id)),
               let data = raw.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let parsed = EditorialLayout.from(object) {
                cache[id] = parsed
                return parsed
            }
            missing.insert(id)
        }
        // Default only: a countdown without a photo starts as a type-only poster.
        return hasPhoto ? EditorialDefaults.forId(id, hasPhoto: true) : EditorialDefaults.typographic(hasNote: hasNote)
    }

    func hasCustom(_ id: String) -> Bool {
        cache[id] != nil || UserDefaults.standard.string(forKey: Self.key(id)) != nil
    }

    func save(_ layout: EditorialLayout, for id: String) {
        guard cache[id] != layout else { return }
        cache[id] = layout
        missing.remove(id)
        if let data = try? JSONSerialization.data(withJSONObject: layout.json),
           let raw = String(data: data, encoding: .utf8) {
            UserDefaults.standard.set(raw, forKey: Self.key(id))
        }
        revision &+= 1
    }

    func reset(_ id: String) {
        cache.removeValue(forKey: id)
        missing.insert(id)
        UserDefaults.standard.removeObject(forKey: Self.key(id))
        revision &+= 1
    }
}

/// Which countdowns are magazine posters on the journal page (Android JournalPosterStore).
/// - Pinned ones are posters only (not repeated in the notes below); unpinning takes them out again.
/// - "Add to Posters" also makes a countdown poster-only, independent of pin.
/// - Today's / the nearest upcoming countdown is added automatically and still listed below;
///   "Remove from Posters" on such an automatic poster hides it from the carousel.
@MainActor
@Observable
final class JournalPosterStore {
    static let shared = JournalPosterStore()

    private static let addedKey = "countdown.posters.added"
    private static let hiddenKey = "countdown.posters.hidden"

    private(set) var added: [String]
    private(set) var hidden: [String]

    private init() {
        added = UserDefaults.standard.stringArray(forKey: Self.addedKey) ?? []
        hidden = UserDefaults.standard.stringArray(forKey: Self.hiddenKey) ?? []
    }

    func isAdded(_ id: String) -> Bool { added.contains(id) }
    func isHidden(_ id: String) -> Bool { hidden.contains(id) }

    func add(_ id: String) {
        hidden.removeAll { $0 == id }
        if !added.contains(id) { added.append(id) }
        persist()
    }

    /// Takes `id` out of the carousel: drops a manual add and keeps it from coming back automatically.
    func remove(_ id: String) {
        added.removeAll { $0 == id }
        if !hidden.contains(id) { hidden.append(id) }
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(added, forKey: Self.addedKey)
        UserDefaults.standard.set(hidden, forKey: Self.hiddenKey)
    }
}

/// Posters on the journal page plus the ids that live only there (Android journalPosters).
struct JournalPosters<Entry> {
    let entries: [Entry]
    /// Ids that live only as posters and must not be repeated in the notes below.
    let posterOnly: Set<String>
}

@MainActor
func journalPosters<Entry>(_ all: [Entry], item: (Entry) -> CountdownItem, now: Date) -> JournalPosters<Entry> {
    let posters = JournalPosterStore.shared
    let manual = all.filter { item($0).pinned || posters.isAdded(item($0).id) }
    let manualIds = Set(manual.map { item($0).id })
    let active = all.filter {
        let i = item($0)
        return !manualIds.contains(i.id) && !i.isEnded(now: now) && i.targetDate(now: now) != nil && !posters.isHidden(i.id)
    }.sorted { journalSortKey(item($0), now: now) < journalSortKey(item($1), now: now) }
    let calendar = Calendar.current
    let todays = Array(active.filter { entry in
        guard let target = item(entry).targetDate(now: now) else { return false }
        return calendar.isDate(target, inSameDayAs: now)
    }.prefix(3))
    let auto = todays.isEmpty ? Array(active.prefix(1)) : todays
    let manualSorted = manual.sorted { journalSortKey(item($0), now: now) < journalSortKey(item($1), now: now) }
    return JournalPosters(entries: auto + manualSorted, posterOnly: manualIds)
}

/// Global "skin" settings shared by the preview faces, the editorial poster and the home poster carousel
/// (Android CountdownSkinPrefs). Texture weight multiplies each surface's recommended grain / light / shadow:
/// 0 = flat, 1 = recommended, 2 = heavy.
@MainActor
@Observable
final class CountdownSkinPrefs {
    static let shared = CountdownSkinPrefs()
    static let defaultTextureWeight: Double = 1
    static let textureWeightRange: ClosedRange<Double> = 0...2
    private static let key = "countdown.skin.textureWeight"

    private(set) var textureWeight: Double

    private init() {
        let stored = UserDefaults.standard.object(forKey: Self.key) as? Double ?? Self.defaultTextureWeight
        textureWeight = min(max(stored, Self.textureWeightRange.lowerBound), Self.textureWeightRange.upperBound)
    }

    func setTextureWeight(_ value: Double) {
        let v = min(max(value, Self.textureWeightRange.lowerBound), Self.textureWeightRange.upperBound)
        guard v != textureWeight else { return }
        textureWeight = v
        UserDefaults.standard.set(v, forKey: Self.key)
    }

    func resetTextureWeight() { setTextureWeight(Self.defaultTextureWeight) }
}
