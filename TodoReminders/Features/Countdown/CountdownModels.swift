import SwiftUI

// Mirrors com.todo.app.CountdownItem / CountdownStore on Android.
// Storage shape (Documents/countdowns.json) is the same JSON Android keeps in prefs:
// {"reminders":[<ListReminder>...], "meta":[{"id","description","pinned","icon","color","imagePath"}...]}
// Dates are epoch milliseconds, `color` is a signed 32-bit ARGB Int (Android Color.toArgb()).

/// A countdown reuses `Reminder` for every scheduling field (date, time, repeat, early reminder,
/// notes, URL) and adds its own presentation metadata.
struct CountdownItem: Identifiable, Equatable, Hashable {
    static let defaultIcon = "timer"

    var reminder: Reminder
    /// Android "description".
    var descriptionText: String = ""
    var pinned: Bool = false
    var icon: String = CountdownItem.defaultIcon
    /// ARGB badge color; nil is "Automatic" (taken from the cover photo, see `resolvedArgb`).
    var colorArgb: UInt32? = nil
    /// Absolute path of the cover photo copied into app storage.
    var imagePath: String? = nil

    init(
        reminder: Reminder,
        descriptionText: String = "",
        pinned: Bool = false,
        icon: String = CountdownItem.defaultIcon,
        colorArgb: UInt32? = nil,
        imagePath: String? = nil
    ) {
        self.reminder = reminder
        self.descriptionText = descriptionText
        self.pinned = pinned
        self.icon = icon
        self.colorArgb = colorArgb
        self.imagePath = imagePath
    }

    var id: String { reminder.id }

    var title: String { reminder.title }

    var isRepeating: Bool { reminder.repeatRule?.isActive == true }

    var hasDescription: Bool { !descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var hasEarlyReminder: Bool { (reminder.earlyReminderMinutes ?? 0) > 0 }

    /// Next target instant, or nil when the countdown has no date or has ended.
    func targetDate(now: Date = Date()) -> Date? {
        guard reminder.dateEnabled, let due = reminder.dueAt else { return nil }
        return RepeatEngine.nextOccurrence(for: reminder, from: due, now: now)
    }

    /// Ended = dated, and no future occurrence remains (non-repeating past, or repeat end passed).
    func isEnded(now: Date = Date()) -> Bool {
        reminder.dateEnabled && reminder.dueAt != nil && targetDate(now: now) == nil
    }

    /// The date a row shows: the original date once ended, otherwise the next occurrence.
    func displayDate(now: Date = Date()) -> Date? {
        isEnded(now: now) ? reminder.dueAt : targetDate(now: now)
    }

    /// "Transparent": no card color at all, only a light neutral glass over the photo or backdrop.
    /// Stored as ARGB 0 (fully transparent), which no palette or picker color can produce.
    var isTransparent: Bool { colorArgb == CountdownPalette.transparentArgb }

    /// Explicit color; "Automatic" (nil) takes the cover photo's dominant color, and only without a
    /// photo falls back to pinned orange / blue (Android CountdownRow's rule).
    /// Transparent items get a neutral gray wherever a solid color is still needed (badge, links).
    var resolvedArgb: UInt32 {
        if isTransparent { return CountdownPalette.neutralArgb }
        if let colorArgb { return colorArgb }
        if let photo = CountdownCoverStore.autoArgb(for: imagePath) { return photo }
        return pinned ? CountdownPalette.orangeArgb : CountdownPalette.blueArgb
    }

    var badgeColor: Color { Color(argb: resolvedArgb) }
}

/// Per-countdown metadata stored next to the reminders array (Android "meta" objects).
struct CountdownMeta: Codable, Equatable {
    var id: String
    var description: String = ""
    var pinned: Bool = false
    var icon: String = CountdownItem.defaultIcon
    var color: UInt32? = nil
    var imagePath: String? = nil

    init(item: CountdownItem) {
        id = item.id
        description = item.descriptionText
        pinned = item.pinned
        icon = item.icon
        color = item.colorArgb
        imagePath = item.imagePath
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        pinned = (try? c.decode(Bool.self, forKey: .pinned)) ?? false
        let rawIcon = ((try? c.decode(String.self, forKey: .icon)) ?? "").trimmingCharacters(in: .whitespaces)
        icon = rawIcon.isEmpty ? CountdownItem.defaultIcon : rawIcon
        if let signed = try? c.decodeIfPresent(Int64.self, forKey: .color) {
            color = UInt32(truncatingIfNeeded: signed)
        } else {
            color = nil
        }
        let rawPath: String? = try? c.decodeIfPresent(String.self, forKey: .imagePath)
        if let rawPath, !rawPath.trimmingCharacters(in: .whitespaces).isEmpty {
            imagePath = rawPath
        } else {
            imagePath = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(description, forKey: .description)
        try c.encode(pinned, forKey: .pinned)
        try c.encode(icon, forKey: .icon)
        // Android writes a signed Int (Color.toArgb()).
        if let color { try c.encode(Int(Int32(bitPattern: color)), forKey: .color) }
        try c.encodeIfPresent(imagePath, forKey: .imagePath)
    }

    private enum CodingKeys: String, CodingKey { case id, description, pinned, icon, color, imagePath }
}

/// Root JSON object of countdowns.json.
struct CountdownPayload: Codable {
    var reminders: [Reminder]
    var meta: [CountdownMeta]

    init(items: [CountdownItem]) {
        reminders = items.map(\.reminder)
        meta = items.map(CountdownMeta.init(item:))
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reminders = (try? c.decodeIfPresent([Reminder].self, forKey: .reminders)) ?? []
        meta = (try? c.decodeIfPresent([CountdownMeta].self, forKey: .meta)) ?? []
    }

    var items: [CountdownItem] {
        var metaById: [String: CountdownMeta] = [:]
        for m in meta where !m.id.isEmpty { metaById[m.id] = m }
        return reminders.map { r in
            let m = metaById[r.id]
            return CountdownItem(
                reminder: r,
                descriptionText: m?.description ?? "",
                pinned: m?.pinned ?? false,
                icon: m?.icon ?? CountdownItem.defaultIcon,
                colorArgb: m?.color,
                imagePath: m?.imagePath
            )
        }
    }

    private enum CodingKeys: String, CodingKey { case reminders, meta }
}

/// The underlying item for a read-only countdown row (Android `CountdownSource`).
/// Keeping the source lets the UI retain a stable identity while its presentation uses the same
/// countdown card as user-created items.
enum CountdownImportedSource: Hashable {
    case reminder(listId: String, reminderId: String)
    case event(eventId: String)
}

/// A read-only countdown row built from a dated, open reminder or calendar event
/// (Android `importedCountdowns()`).
struct CountdownImportedItem: Identifiable, Hashable {
    static let idPrefix = "src:"

    let item: CountdownItem
    let source: CountdownImportedSource

    var id: String { item.id }

    var listId: String? {
        guard case let .reminder(listId, _) = source else { return nil }
        return listId
    }

    var reminderId: String? {
        guard case let .reminder(_, reminderId) = source else { return nil }
        return reminderId
    }

    var eventId: String? {
        guard case let .event(eventId) = source else { return nil }
        return eventId
    }
}

/// Where a pushed countdown detail page comes from.
enum CountdownRoute: Codable, Hashable {
    case own(String)
    case imported(String)
}

// MARK: - Colors

/// Countdown colors, same values as Android CountdownScreen.kt / SmartListCard.kt.
enum CountdownPalette {
    static let orangeArgb: UInt32 = 0xFFFF9500
    static let blueArgb: UInt32 = 0xFF007AFF
    static let redArgb: UInt32 = 0xFFFF3B30
    /// Sentinel for the "Transparent" choice (alpha 0).
    static let transparentArgb: UInt32 = 0x0000_0000
    static let neutralArgb: UInt32 = 0xFF8E8E93

    static let orange = Color(argb: orangeArgb)
    static let blue = Color(argb: blueArgb)
    static let red = Color(argb: redArgb)

    /// Card color: #3A3A3C in dark mode, the grouped cell color in light mode.
    static let rowBackground = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0x3A / 255, green: 0x3A / 255, blue: 0x3C / 255, alpha: 1)
            : UIColor.secondarySystemGroupedBackground
    })

    /// Dark page behind the detail card (#101114).
    static let detailBackdrop = Color(argb: 0xFF101114)

    /// Three-stop gradient (glow, mid, edge) for a badge color, port of smartCardGradientForColor().
    static func gradient(for argb: UInt32) -> [Color] {
        rgbGradient(for: argb).map { Color(.sRGB, red: $0.r, green: $0.g, blue: $0.b, opacity: 1) }
    }

    /// True when the gradient is light enough for dark text (Android lightCard).
    static func isLight(_ argb: UInt32) -> Bool {
        luma(rgbGradient(for: argb)[1]) > 0.45
    }

    /// True when the page behind the card reads as dark (Android pageIsDark without a photo).
    static func pageIsDark(_ argb: UInt32) -> Bool {
        let mid = rgbGradient(for: argb)[1]
        let dark = rgb(0xFF101114)
        let mixed = (r: mid.r + (dark.r - mid.r) * 0.25, g: mid.g + (dark.g - mid.g) * 0.25, b: mid.b + (dark.b - mid.b) * 0.25)
        return luma(mixed) < 0.45
    }

    /// `a` blended toward `b` by `t` (Compose lerp).
    static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> Color {
        let x = rgb(a), y = rgb(b)
        return Color(.sRGB, red: x.r + (y.r - x.r) * t, green: x.g + (y.g - x.g) * t, blue: x.b + (y.b - x.b) * t, opacity: 1)
    }

    static func mix(_ a: Color, _ b: Color, _ t: Double) -> Color {
        let x = components(a), y = components(b)
        return Color(.sRGB, red: x.r + (y.r - x.r) * t, green: x.g + (y.g - x.g) * t, blue: x.b + (y.b - x.b) * t, opacity: 1)
    }

    /// Packs a SwiftUI color as ARGB (Android Color.toArgb()).
    static func argb(of color: Color) -> UInt32 {
        let c = components(color)
        func byte(_ v: Double) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return (byte(c.a) << 24) | (byte(c.r) << 16) | (byte(c.g) << 8) | byte(c.b)
    }

    // MARK: Internals

    private typealias RGB = (r: Double, g: Double, b: Double)

    private static func rgb(_ argb: UInt32) -> RGB {
        (Double((argb >> 16) & 0xFF) / 255, Double((argb >> 8) & 0xFF) / 255, Double(argb & 0xFF) / 255)
    }

    private static func components(_ color: Color) -> (r: Double, g: Double, b: Double, a: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b), Double(a))
    }

    private static func luma(_ c: RGB) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }

    private static func list(_ values: [UInt32]) -> [RGB] { values.map(rgb) }

    private static func rgbGradient(for argb: UInt32) -> [RGB] {
        switch argb | 0xFF00_0000 {
        case 0xFFFF3B30, 0xFFFF453A: return list([0xFFF59C9C, 0xFFEE8486, 0xFFE36C6E])
        case 0xFFFF9500, 0xFFFF9F0A: return list([0xFFF8D174, 0xFFF2BF5C, 0xFFE8AA44])
        case 0xFFFFCC00, 0xFFFFD60A: return list([0xFFFAE27C, 0xFFF4D45E, 0xFFEAC242])
        case 0xFF34C759, 0xFF30D158: return list([0xFF9FE3B3, 0xFF8CD8A1, 0xFF71C789])
        case 0xFF5AC8FA, 0xFF64D2FF: return list([0xFF9AE0FC, 0xFF82D2F7, 0xFF64C0EE])
        case 0xFF007AFF, 0xFF0A84FF: return list([0xFF7AC6FC, 0xFF65B6F2, 0xFF4E9FE7])
        case 0xFF5856D6, 0xFF5E5CE6: return list([0xFFA9A8EE, 0xFF9391E6, 0xFF7B79DB])
        case 0xFFFF2D55, 0xFFFF375F, 0xFFFF5C7C, 0xFFFF6482: return list([0xFFF193B4, 0xFFEB7EA3, 0xFFE1658C])
        case 0xFFAF52DE, 0xFFBF5AF2: return list([0xFFDEC1F2, 0xFFCE9FE9, 0xFFBD85DD])
        case 0xFFA2845E, 0xFFAC8E68: return list([0xFFD9C3A6, 0xFFCBB08E, 0xFFBA9B76])
        case 0xFF5E646A, 0xFF5B626A, 0xFF686E75: return list([0xFFA8B0B7, 0xFF969EA6, 0xFF818991])
        case 0xFFC69C8E, 0xFFD49B92, 0xFFE0A39A: return list([0xFFECC2BA, 0xFFE1AFA6, 0xFFD3998F])
        default:
            let c = rgb(argb)
            var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
            UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
            let sat = Double(s), val = Double(v), hue = Double(h)
            func clamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, x)) }
            return [
                hsv(hue, clamp(sat * 0.45, 0.06, 0.55), max(val, 0.95)),
                hsv(hue, clamp(sat * 0.56, 0.08, 0.65), clamp(val * 0.94, 0.84, 0.93)),
                hsv(hue, clamp(sat * 0.66, 0.10, 0.75), clamp(val * 0.87, 0.76, 0.88)),
            ]
        }
    }

    private static func hsv(_ h: Double, _ s: Double, _ v: Double) -> RGB {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(hue: h, saturation: s, brightness: min(1, v), alpha: 1).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }
}
