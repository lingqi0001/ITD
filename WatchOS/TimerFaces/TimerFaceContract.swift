import SwiftUI
import Observation

// Shared contract for every timer face. Ported from Android TimerScreen.kt / TimerFaces.kt.
// Each face is a View with the exact initializer shape:
//     init(ctx: TimerFaceContext, model: TimerDialModel, onPrimary: @escaping () -> Void, onTick: @escaping (Bool) -> Void)
// and is drawn mainly with SwiftUI Canvas, translated from the Compose DrawScope code.

/// The face the countdown is drawn with (Android TimerDialStyle; raw values = Android ids).
enum TimerDialStyle: String, CaseIterable, Identifiable, Codable {
    case classic, knob, hourglass, vinyl
    case flipClock = "flip"
    case timeDisc = "disc"
    case pie, compass
    case gaugeMinimal = "gauge_min"
    case gaugeClassic = "gauge_classic"
    case gaugeSport = "gauge_sport"
    case gaugeMulti = "gauge_multi"
    case pixelAlarm = "pixel_alarm"
    case waterOrb = "water_orb"
    case pixelSport = "pixel_sport"
    case lcdAlarm = "lcd_alarm"
    case pixelToilet = "pixel_toilet"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: String(localized: "Classic")
        case .knob: String(localized: "Kitchen Knob")
        case .hourglass: String(localized: "Hourglass")
        case .vinyl: String(localized: "Vinyl")
        case .flipClock: String(localized: "Flip Clock")
        case .timeDisc: String(localized: "Time Disc")
        case .pie: String(localized: "Pie Timer")
        case .compass: String(localized: "Compass Timer")
        case .gaugeMinimal: String(localized: "Arc · Minimal")
        case .gaugeClassic: String(localized: "Arc · Classic")
        case .gaugeSport: String(localized: "Sport Gauge")
        case .gaugeMulti: String(localized: "Multi Gauge")
        case .pixelAlarm: String(localized: "Pixel Alarm")
        case .waterOrb: String(localized: "Water Orb")
        case .pixelSport: String(localized: "Pixel Sport")
        case .lcdAlarm: String(localized: "LCD Alarm")
        case .pixelToilet: String(localized: "Flush Timer")
        }
    }
}

enum TimerPhase: Equatable { case setup, running, paused, done }

enum TimerLimits {
    static let minSeconds = 1
    static let maxSeconds = 24 * 3600
}

/// A complete look for the timer (Android TimerPalette). Colors are `nil` where Android uses Color.Unspecified.
struct TimerPalette: Identifiable, Equatable {
    let id: String
    let solid: Bool
    let accent: Color
    var disc: Color? = nil
    var text: Color? = nil
    var rim: Color? = nil
    let glow: [Color]
    let bloomL: Color
    let bloomR: Color
    // The full palette list (Android TimerPalettes) lives in Features/Timer/TimerPalettes.swift.
}

/// Face / ink / accent colours for the 2.5D faces (Android FaceColors / faceColorsOf).
struct FaceColors {
    let face: Color
    let ink: Color
    let accent: Color
    let pageAccent: Color

    init(palette: TimerPalette, dark: Bool, pageColor: Color) {
        let face = (palette.solid ? palette.disc : nil) ?? (dark ? Color(argb: 0xFF2C2E33) : Color(argb: 0xFFF4F2EF))
        let ink = (palette.solid ? palette.text : nil) ?? (dark ? Color(argb: 0xFFEDEDF0) : Color(argb: 0xFF2A2B2F))
        let pageL = pageColor.luminance
        let pageAccent: Color
        if abs(palette.accent.luminance - pageL) >= 0.28 { pageAccent = palette.accent }
        else if abs(face.luminance - pageL) >= 0.28 { pageAccent = face }
        else { pageAccent = ink }
        self.face = face
        self.ink = ink
        self.accent = abs(palette.accent.luminance - face.luminance) >= 0.2 ? palette.accent : ink
        self.pageAccent = pageAccent
    }
}

/// Everything a face needs to draw one frame (the parameters of Android TimerFace()).
struct TimerFaceContext {
    var dialSize: CGFloat
    var availableWidth: CGFloat
    var phase: TimerPhase
    /// Same meaning as Android `progress`: remaining fraction, 1 at start → 0 at end.
    var progress: Double
    var runGeneration: Int
    var restartedFromDone: Bool
    var remainingMs: Int64
    var configuredSeconds: Int
    var animated: Bool
    /// Seconds currently shown while setting up (model.totalSeconds).
    var seconds: Int
    var palette: TimerPalette
    var pageColor: Color
    var dark: Bool

    var colors: FaceColors { FaceColors(palette: palette, dark: dark, pageColor: pageColor) }
}

/// Rotary set-up model shared by all dial faces (exact port of Android TimerDialModel).
@Observable
final class TimerDialModel {
    var hoursAcc: Double
    var minuteSec: Double
    var coarse = false
    /// Smoothed angular speed, deg/s.
    var speed: Double = 0
    private var snapMinutes = false
    private var lastEventMs: Int64 = 0
    private var belowSinceMs: Int64 = 0
    private var lastDir = 0
    private var lastFastDir = 0
    private var lastFastMs: Int64 = 0

    private static let enterCoarse = 260.0
    private static let exitCoarse = 120.0

    init(initialSeconds: Int) {
        hoursAcc = Double(initialSeconds / 3600)
        minuteSec = Double(initialSeconds % 3600)
    }

    var totalSeconds: Int {
        let m = snapMinutes ? Int((minuteSec / 60).rounded()) * 60 : Int(minuteSec.rounded())
        return min(max(Int(hoursAcc.rounded()) * 3600 + m, TimerLimits.minSeconds), TimerLimits.maxSeconds)
    }

    func setTotal(_ seconds: Int) {
        let s = min(max(seconds, TimerLimits.minSeconds), TimerLimits.maxSeconds)
        hoursAcc = Double(s / 3600); minuteSec = Double(s % 3600); coarse = false; snapMinutes = false
    }

    /// Where the knob rests when no finger is on the dial (degrees).
    var restAngle: Double {
        coarse ? ((hoursAcc.rounded() * 3600 + minuteSec).truncatingRemainder(dividingBy: 14400)) / 40
               : Double(totalSeconds % 3600) / 10
    }

    /// Touch-down on the ring far from the knob: the knob jumps under the finger, so the value must jump with it
    /// (fine gear, current hour kept). Otherwise the knob shows one angle while the value stays at another.
    func seek(toAngle a: Double) {
        guard !coarse else { return }
        let ang = ((a.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
        hoursAcc = hoursAcc.rounded()
        minuteSec = ang * 10
        snapMinutes = true
    }

    /// Returns true when a tick boundary was crossed (for haptics).
    @discardableResult
    func rotate(deltaDeg: Double, dtSec: Double, nowMs: Int64) -> Bool {
        let inst = abs(deltaDeg) / max(dtSec, 0.008)
        speed += (inst - speed) * 0.35
        lastEventMs = nowMs
        if deltaDeg != 0 { lastDir = deltaDeg > 0 ? 1 : -1 }
        if inst > Self.enterCoarse { lastFastMs = nowMs; lastFastDir = lastDir }
        updateMode(nowMs)
        let tickCoarse = coarse
        let before = tickCoarse ? Int((hoursAcc * 4 + minuteSec / 900).rounded()) : totalSeconds / 60
        snapMinutes = true
        let maxS = Double(TimerLimits.maxSeconds)
        if coarse {
            hoursAcc = min(max(hoursAcc + deltaDeg / 90, 0), 24)
            if hoursAcc.rounded() * 3600 + minuteSec > maxS { hoursAcc = 24; minuteSec = 0 }
        } else {
            var h = Int(hoursAcc.rounded())
            var m = minuteSec + deltaDeg * 10
            while m >= 3600 { m -= 3600; h += 1 }
            while m < 0 { if h > 0 { m += 3600; h -= 1 } else { m = 0 } }
            if Double(h * 3600) + m > maxS { h = 24; m = 0 }
            hoursAcc = Double(h); minuteSec = m
        }
        if totalSeconds < 3600 { coarse = false }
        let after = tickCoarse ? Int((hoursAcc * 4 + minuteSec / 900).rounded()) : totalSeconds / 60
        return after != before
    }

    /// Call every frame: lets speed decay while the finger rests.
    func tick(nowMs: Int64) {
        if nowMs - lastEventMs > 70 { speed *= 0.88 }
        updateMode(nowMs)
    }

    func release() { speed = 0; coarse = false; hoursAcc = hoursAcc.rounded() }

    private func updateMode(_ nowMs: Int64) {
        if totalSeconds < 3600 { coarse = false; belowSinceMs = 0; return }
        if !coarse {
            if speed > Self.enterCoarse { coarse = true; belowSinceMs = 0 }
            return
        }
        if speed >= Self.exitCoarse { belowSinceMs = 0; return }
        if belowSinceMs == 0 { belowSinceMs = nowMs }
        let reversal = lastDir != 0 && lastDir != lastFastDir && nowMs - lastFastMs < 1000
        if nowMs - belowSinceMs > (reversal ? 420 : 150) {
            coarse = false; belowSinceMs = 0; hoursAcc = hoursAcc.rounded()
        }
    }
}

/// Picks the face view for a style (Android TimerFace()). Every face type below is written in its own file.
struct TimerFaceView: View {
    let style: TimerDialStyle
    let ctx: TimerFaceContext
    let model: TimerDialModel
    var onPrimary: () -> Void = {}
    var onTick: (Bool) -> Void = { _ in }

    var body: some View {
        switch style {
        case .classic: ClassicTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick)
        case .knob: KnobTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick)
        case .hourglass: HourglassTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick)
        case .vinyl: VinylTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick)
        case .flipClock: FlipClockTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick)
        case .timeDisc: TimeDiscTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick)
        case .pie: PieTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick)
        case .compass: CompassTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick)
        case .gaugeMinimal, .gaugeClassic, .gaugeSport, .gaugeMulti:
            GaugeTimerFace(variant: style, ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick)
        case .pixelAlarm: PixelAlarmTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick)
        case .waterOrb: WaterOrbTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick)
        case .pixelSport: PixelSportTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick)
        case .lcdAlarm: LcdAlarmTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick)
        case .pixelToilet: PixelToiletTimerFace(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick)
        }
    }
}

// MARK: - Color helpers shared by faces

extension Color {
    /// Relative luminance with the same weights as Android lum().
    var luminance: Double {
        let c = rgba
        return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
    }

    /// sRGB components 0...1.
    var rgba: (r: Double, g: Double, b: Double, a: Double) {
        guard let components = cgColor?.components else { return (1, 1, 1, 1) }
        if components.count >= 4 {
            return (Double(components[0]), Double(components[1]),
                    Double(components[2]), Double(components[3]))
        }
        if components.count >= 2 {
            return (Double(components[0]), Double(components[0]),
                    Double(components[0]), Double(components[1]))
        }
        return (1, 1, 1, 1)
    }

    /// Linear interpolation like Compose lerp(start, stop, fraction).
    static func lerp(_ a: Color, _ b: Color, _ t: Double) -> Color {
        let x = a.rgba, y = b.rgba
        return Color(.sRGB, red: x.r + (y.r - x.r) * t, green: x.g + (y.g - x.g) * t,
                     blue: x.b + (y.b - x.b) * t, opacity: x.a + (y.a - x.a) * t)
    }
}
