import SwiftUI
import UIKit

// Gauge faces: port of Android TimerFacesGauge.kt (GaugeTimerDial, drawGaugeMinimal/Classic/Sport/Multi, GaugeReadout,
// FineTuneBubble, ScaleChip, ScaleRingMenu). Drag along the arc to set minutes; rest on a mark to fine-tune with
// vertical movement; rest at the end of the scale (or tap the scale chip) to pick another scale from a ring menu.

// MARK: - Shared helpers (also used by TimeDiscTimerFace.swift)

enum GaugeFaceKit {
    static var isZh: Bool { Locale.preferredLanguages.first?.hasPrefix("zh") ?? false }
    static func text(_ en: String, _ zh: String) -> String { isZh ? zh : en }

    static func nowMs() -> Int64 { Int64((ProcessInfo.processInfo.systemUptime * 1000).rounded()) }

    // Haptics: CONFIRM / LONG_PRESS / CLOCK_TICK on Android.
    static func confirmHaptic() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func longPressHaptic() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func tickHaptic() { UISelectionFeedbackGenerator().selectionChanged() }

    static func lum(_ c: Color) -> Double { c.luminance }

    static func polar(_ c: CGPoint, _ r: CGFloat, _ deg: Double) -> CGPoint {
        let a = deg * .pi / 180
        return CGPoint(x: c.x + CGFloat(cos(a)) * r, y: c.y + CGFloat(sin(a)) * r)
    }

    static func circle(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }

    /// Compose drawArc (no centre): degrees, 0 = 3 o'clock, positive = clockwise on screen.
    static func arc(_ c: CGPoint, _ r: CGFloat, _ start: Double, _ sweep: Double) -> Path {
        var p = Path()
        p.addArc(center: c, radius: r, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
        return p
    }

    /// Compose drawArc with useCenter = true.
    static func wedge(_ c: CGPoint, _ r: CGFloat, _ start: Double, _ sweep: Double) -> Path {
        var p = Path()
        p.move(to: c)
        p.addLine(to: polar(c, r, start))
        p.addArc(center: c, radius: r, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
        p.closeSubpath()
        return p
    }

    static func line(_ gc: GraphicsContext, _ a: CGPoint, _ b: CGPoint, _ shading: GraphicsContext.Shading, _ width: CGFloat, round: Bool = false) {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        gc.stroke(p, with: shading, style: StrokeStyle(lineWidth: width, lineCap: round ? .round : .butt))
    }

    // Theme helpers (Android themeFaceOf / themeInkOn / themeAccentOn / shadeOf / liftOf).
    static func themeFace(_ p: TimerPalette) -> Color? { p.solid ? p.disc : nil }

    static func themeInk(_ p: TimerPalette, on surface: Color) -> Color {
        if p.solid, let t = p.text, abs(lum(t) - lum(surface)) >= 0.3 { return t }
        return lum(surface) > 0.55 ? Color(argb: 0xFF1C1C1E) : .white
    }

    static func themeAccent(_ p: TimerPalette, on surface: Color) -> Color {
        abs(lum(p.accent) - lum(surface)) >= 0.18 ? p.accent : themeInk(p, on: surface)
    }

    static func shade(_ c: Color, _ k: Double) -> Color {
        lum(c) < 0.12 ? Color.lerp(c, .white, k * 0.5) : Color.lerp(c, .black, k)
    }

    static func lift(_ c: Color, _ k: Double) -> Color { Color.lerp(c, .white, k) }

    // Scale maths.
    /// Major marks (each labelled with a whole number) and minor marks per major for a scale of `scaleMax` minutes.
    static func ticks(_ scaleMax: Int, _ minorsPer: Int = 5) -> (Int, Int) {
        let majors = [6, 5, 4, 3, 7, 8, 2].first { scaleMax % $0 == 0 && scaleMax >= $0 } ?? 1
        return (majors, majors == 1 ? 20 : minorsPer)
    }

    /// Scale end (minutes) for a gauge: the smallest round number that holds the time.
    static func gaugeMax(_ seconds: Int) -> Int {
        let m = max(Int((Double(seconds) / 60).rounded(.up)), 1)
        return [5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240, 360, 480, 720, 1440].first { $0 >= m } ?? 1440
    }

    static func scaleLabel(_ minutes: Int) -> String {
        minutes >= 120 && minutes % 60 == 0 ? "\(minutes / 60)h" : String(minutes)
    }

    static func scaleLabelLong(_ minutes: Int, zh: Bool) -> String {
        if minutes >= 60 && minutes % 60 == 0 { return zh ? "\(minutes / 60) 小时" : "\(minutes / 60) h" }
        return zh ? "\(minutes) 分" : "\(minutes) min"
    }

    static func scaleLabelShort(_ minutes: Int, zh: Bool) -> String {
        if minutes >= 60 && minutes % 60 == 0 { return zh ? "\(minutes / 60)时" : "\(minutes / 60)h" }
        return zh ? "\(minutes)分" : "\(minutes)m"
    }
}

/// Breathing strength for the surrounding light: calm while set up, breathing while running, quick pulse when done.
final class GaugeFaceGlowClock {
    private var wave: Double = 0
    private var last: TimeInterval?

    func glow(at date: Date, phase: TimerPhase) -> Double {
        let now = date.timeIntervalSinceReferenceDate
        let dt = last.map { min(max(now - $0, 0), 0.1) } ?? 0
        last = now
        let period = phase == .done ? 0.52 : 2.6
        wave = (wave + dt / period).truncatingRemainder(dividingBy: 1)
        let k = 0.5 + 0.5 * sin(wave * 2 * Double.pi)
        switch phase {
        case .running: return 0.72 + 0.28 * k
        case .done: return 0.45 + 0.55 * k
        default: return 0.55
        }
    }
}

/// A spring that eases from 0 to 1 (Android Animatable(0).animateTo(1, spring(...))).
final class GaugeAppearSpring {
    private var x: Double = 0
    private var v: Double = 0
    private var last: TimeInterval?

    func step(to date: Date, damping: Double, stiffness: Double) -> Double {
        let now = date.timeIntervalSinceReferenceDate
        let dt = last.map { min(max(now - $0, 0), 0.1) } ?? 0
        last = now
        ClassicDialAnimator.spring(&x, &v, target: 1, damping: damping, stiffness: stiffness, dt: dt)
        return x
    }
}

// MARK: - Readout (Android GaugeReadout / TimeReadout / DigitWheel)

/// The h:mm:ss readout used by the disc and the gauges; "Time's Up" when done.
struct GaugeFaceReadout: View {
    let phase: TimerPhase
    let seconds: Int
    let fontSize: CGFloat
    let color: Color
    let onSeconds: (Int) -> Void
    let onTick: (Bool) -> Void
    var weight: Font.Weight = .medium

    var body: some View {
        let hit = fontSize * 1.5
        ZStack {
            if phase == .done {
                Text(GaugeFaceKit.text("Time's Up", "时间到"))
                    .font(.system(size: fontSize * 0.8, weight: weight))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize()
                    .allowsHitTesting(false)
            } else {
                GaugeFaceTimeReadout(
                    seconds: seconds, interactive: phase == .setup, hitHeight: hit, fontSize: fontSize, color: color,
                    showHours: phase == .setup || seconds >= 3600, weight: weight,
                    onSeconds: onSeconds, onTick: { onTick(false) }
                )
            }
        }
        .frame(height: hit)
    }
}

private struct GaugeFaceTimeReadout: View {
    let seconds: Int
    let interactive: Bool
    let hitHeight: CGFloat
    let fontSize: CGFloat
    let color: Color
    let showHours: Bool
    let weight: Font.Weight
    let onSeconds: (Int) -> Void
    let onTick: () -> Void

    var body: some View {
        let h = seconds / 3600, m = (seconds / 60) % 60, s = seconds % 60
        let fieldWidth = fontSize * 1.22
        let colonWidth = fontSize * 0.36
        HStack(spacing: 0) {
            if showHours {
                GaugeFaceDigitWheel(value: h, maxValue: 24, width: fontSize * 0.66 * CGFloat(String(h).count), hitHeight: hitHeight,
                                    fontSize: fontSize, color: color, weight: weight, enabled: interactive, pad: false,
                                    onChange: { onSeconds($0 * 3600 + m * 60 + s) }, onTick: onTick)
                colon(colonWidth)
            }
            GaugeFaceDigitWheel(value: m, maxValue: 59, width: fieldWidth, hitHeight: hitHeight,
                                fontSize: fontSize, color: color, weight: weight, enabled: interactive, pad: true,
                                onChange: { onSeconds(h * 3600 + $0 * 60 + s) }, onTick: onTick)
            colon(colonWidth)
            GaugeFaceDigitWheel(value: s, maxValue: 59, width: fieldWidth, hitHeight: hitHeight,
                                fontSize: fontSize, color: color, weight: weight, enabled: interactive, pad: true,
                                onChange: { onSeconds(h * 3600 + m * 60 + $0) }, onTick: onTick)
        }
    }

    private func colon(_ width: CGFloat) -> some View {
        Text(":")
            .font(.system(size: fontSize, weight: weight).monospacedDigit())
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .offset(y: -2)
            .frame(width: width)
            .allowsHitTesting(false)
    }
}

/// One rolling field (same behaviour as the classic face's wheel, with a configurable font weight).
private struct GaugeFaceDigitWheel: View {
    let value: Int
    let maxValue: Int
    let width: CGFloat
    let hitHeight: CGFloat
    let fontSize: CGFloat
    let color: Color
    let weight: Font.Weight
    let enabled: Bool
    let pad: Bool
    let onChange: (Int) -> Void
    let onTick: () -> Void

    @State private var pos: Double = -1
    @State private var interacting = false
    @State private var reveal: Double = 0
    @State private var dragStartPos: Double?
    @State private var flingTask: Task<Void, Never>?
    @State private var lastInt = 0
    @State private var current = 0

    private var itemPx: Double { Double(fontSize) * 1.15 }

    var body: some View {
        let p = pos < 0 ? Double(value) : pos
        let centre = Int(floor(p))
        let lower = max(centre - 2, 0)
        let upper = min(centre + 3, maxValue)
        ZStack {
            ForEach(Array(lower...max(lower, upper)), id: \.self) { k in
                let off = Double(k) - p
                let d = abs(off)
                Text(pad ? String(format: "%02d", k) : String(k))
                    .font(.system(size: fontSize, weight: weight).monospacedDigit())
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize()
                    .scaleEffect(1 - 0.08 * min(d, 2) * reveal)
                    .rotation3DEffect(.degrees(off * -14 * reveal), axis: (x: 1, y: 0, z: 0), perspective: 0.4)
                    .opacity(min(max(max(1 - d, reveal * (0.62 - 0.3 * d)), 0), 1))
                    .offset(y: off * itemPx)
            }
        }
        .frame(width: width, height: hitHeight)
        .contentShape(Rectangle())
        .gesture(drag, including: enabled ? .all : .subviews)
        .onAppear { pos = Double(value); lastInt = value; current = value }
        .onChange(of: value) { _, newValue in
            current = newValue
            if !interacting && Int(pos.rounded()) != newValue { pos = Double(newValue); lastInt = newValue }
        }
        .onDisappear { flingTask?.cancel() }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { v in
                if dragStartPos == nil {
                    flingTask?.cancel()
                    flingTask = nil
                    dragStartPos = pos < 0 ? Double(value) : pos
                    setInteracting(true)
                }
                setPos((dragStartPos ?? 0) - Double(v.translation.height) / itemPx)
            }
            .onEnded { v in
                dragStartPos = nil
                fling(velocity: -Double(v.velocity.height) / itemPx)
            }
    }

    private func clamp(_ x: Double) -> Double { min(max(x, 0), Double(maxValue)) }

    private func setPos(_ x: Double) {
        let c = clamp(x)
        pos = c
        let k = Int(c.rounded())
        if k != lastInt {
            lastInt = k
            if interacting && k != current { current = k; onChange(k); onTick() }
        }
    }

    private func setInteracting(_ on: Bool) {
        interacting = on
        withAnimation(.easeOut(duration: on ? 0.12 : 0.26)) { reveal = on ? 1 : 0 }
    }

    private func fling(velocity: Double) {
        flingTask?.cancel()
        flingTask = Task { @MainActor in
            var x = pos
            var vel = velocity
            var last = Date()
            let friction = -4.2 * 1.7
            let top = Double(maxValue)
            while !Task.isCancelled && abs(vel) > 0.1 {
                try? await Task.sleep(nanoseconds: 8_000_000)
                if Task.isCancelled { return }
                let now = Date()
                let dt = min(now.timeIntervalSince(last), 0.05)
                last = now
                let e = exp(friction * dt)
                x += vel / friction * (e - 1)
                vel *= e
                if x <= 0 || x >= top { x = clamp(x); setPos(x); break }
                setPos(x)
            }
            var v = 0.0
            let target = clamp(x).rounded()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000)
                if Task.isCancelled { return }
                let now = Date()
                let dt = min(now.timeIntervalSince(last), 0.05)
                last = now
                ClassicDialAnimator.spring(&x, &v, target: target, damping: 0.75, stiffness: 380, dt: dt)
                setPos(x)
                if x == target && v == 0 { break }
            }
            if !Task.isCancelled { setInteracting(false) }
        }
    }
}

// MARK: - State types

private struct GaugeScaleMenuState: Equatable {
    var centre: CGPoint
    var drag: Bool
    var highlight: Int = -1
}

private struct GaugeFineTuneState: Equatable {
    var pos: CGPoint
    var delta: Int
    var step: Int
    var touched: Bool = false
}

/// Mutable per-touch bookkeeping (not observed).
private final class GaugeTouch {
    var active = false
    var ignored = false
    var max = 5
    var lastFrac: Double = 0
    var lastSec = -1
    var atEndSince: Int64?
    var stillSince: Int64 = 0
    var stillAt: CGPoint = .zero
    var pos: CGPoint = .zero
    var fineBase = 0
    var fineAnchorY: CGFloat = 0
    var fineStep = 1
    var dwellTask: Task<Void, Never>?

    func reset() {
        dwellTask?.cancel()
        dwellTask = nil
        active = false
        ignored = false
        lastSec = -1
        atEndSince = nil
    }
}

// MARK: - Per-frame animator (animateFloatAsState equivalents)

final class GaugeFaceAnimator {
    struct Inputs {
        var phase: TimerPhase
        var setup: Bool
        var dragging: Bool
        var frac: Double
        var scaleMax: Int
    }

    struct Frame {
        var value: Double
        var animatedMax: Double
        var glow: Double
    }

    private var initialized = false
    private var lastTime: TimeInterval = 0
    private var value: Double = 0
    private var vel: Double = 0
    private var maxFrom: Double = 0
    private var maxTarget: Double = 0
    private var maxStart: TimeInterval = 0
    private let glowClock = GaugeFaceGlowClock()

    func advance(to date: Date, _ i: Inputs) -> Frame {
        let now = date.timeIntervalSinceReferenceDate
        if !initialized {
            initialized = true
            value = i.frac
            lastTime = now
            maxFrom = Double(i.scaleMax)
            maxTarget = maxFrom
            maxStart = now
        }
        let dt = min(max(now - lastTime, 0), 0.1)
        lastTime = now

        if i.dragging {
            ClassicDialAnimator.spring(&value, &vel, target: i.frac, damping: 1, stiffness: 10000, dt: dt)
        } else if i.setup {
            ClassicDialAnimator.spring(&value, &vel, target: i.frac, damping: 0.75, stiffness: 420, dt: dt)
        } else {
            ClassicDialAnimator.spring(&value, &vel, target: i.frac, damping: 0.85, stiffness: 160, dt: dt)
        }

        // tween(320, FastOutSlowInEasing) towards the scale.
        let goal = Double(i.scaleMax)
        let progress = min(max((now - maxStart) / 0.32, 0), 1)
        let current = maxFrom + (maxTarget - maxFrom) * ClassicDialAnimator.fastOutSlowIn(progress)
        if goal != maxTarget {
            maxFrom = current
            maxTarget = goal
            maxStart = now
        }
        let p2 = min(max((now - maxStart) / 0.32, 0), 1)
        let animatedMax = maxFrom + (maxTarget - maxFrom) * ClassicDialAnimator.fastOutSlowIn(p2)
        return Frame(value: value, animatedMax: animatedMax, glow: glowClock.glow(at: date, phase: i.phase))
    }
}

// MARK: - The face

struct GaugeTimerFace: View {
    let variant: TimerDialStyle
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    init(variant: TimerDialStyle, ctx: TimerFaceContext, model: TimerDialModel,
         onPrimary: @escaping () -> Void, onTick: @escaping (Bool) -> Void) {
        self.variant = variant
        self.ctx = ctx
        self.model = model
        self.onPrimary = onPrimary
        self.onTick = onTick
    }

    @State private var anim = GaugeFaceAnimator()
    @State private var userScale: Int?
    @State private var menu: GaugeScaleMenuState?
    @State private var fine: GaugeFineTuneState?
    @State private var dragMax: Int?
    @State private var touch = GaugeTouch()
    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase

    private enum Kind { case minimal, classic, sport, multi }

    private var kind: Kind {
        switch variant {
        case .gaugeMinimal: return .minimal
        case .gaugeSport: return .sport
        case .gaugeMulti: return .multi
        default: return .classic
        }
    }

    private static let scaleOptions = [5, 10, 15, 30, 60, 120, 240, 480]
    private static let ringRadius: CGFloat = 74
    private static let ringHalfWidth: CGFloat = 27

    private var arcStart: Double {
        switch kind { case .minimal: return 150; case .classic: return 180; case .sport: return 155; case .multi: return 180 }
    }
    private var arcSweep: Double {
        switch kind { case .minimal: return 240; case .classic: return 180; case .sport: return 230; case .multi: return 180 }
    }
    private var cy: CGFloat {
        switch kind { case .minimal: return 0.52; case .classic: return 0.50; case .sport: return 0.52; case .multi: return 0.60 }
    }

    private func setupScale(_ sec: Int) -> Int {
        if let u = userScale, sec <= u * 60 { return u }
        return GaugeFaceKit.gaugeMax(sec)
    }

    var body: some View {
        let size = ctx.dialSize
        let setup = ctx.phase == .setup
        let palette = ctx.palette
        let dark = ctx.dark
        let fc = ctx.colors
        // Running: the scale is exactly the set duration, so the gauge starts full and drains to 0.
        let scaleMax: Int = dragMax ?? (setup ? setupScale(ctx.seconds) : max((ctx.configuredSeconds + 30) / 60, 1))
        let frac: Double = setup ? min(max(Double(ctx.seconds) / 60 / Double(scaleMax), 0), 1) : ctx.progress
        let content: Color = dark ? .white : Color(argb: 0xFF1C1C1E)

        ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !onScreen || scenePhase != .active)) { timeline in
                let f = anim.advance(to: timeline.date, GaugeFaceAnimator.Inputs(
                    phase: ctx.phase, setup: setup, dragging: dragMax != nil, frac: frac, scaleMax: scaleMax))
                let canvasSize = size * 1.2
                Canvas { gc, sz in
                    switch kind {
                    case .minimal: GaugeFaceDrawing.minimal(gc, sz, dial: size, fc, dark, f.value, Int(f.animatedMax), f.glow)
                    case .classic: GaugeFaceDrawing.classic(gc, sz, dial: size, palette, dark, f.value, scaleMax, f.glow)
                    case .sport: GaugeFaceDrawing.sport(gc, sz, dial: size, fc, palette, dark, f.value, scaleMax, f.glow)
                    case .multi: GaugeFaceDrawing.multi(gc, sz, dial: size, palette, dark, f.value, scaleMax, f.glow)
                    }
                }
                .frame(width: canvasSize, height: canvasSize)
                .frame(width: size, height: size)
            }
            .allowsHitTesting(false)

            labelLayer(size: size, setup: setup, scaleMax: scaleMax, content: content)

            if let fs = fine {
                GaugeFineBubble(state: fs, accent: palette.accent)
                    .position(x: fs.pos.x, y: fs.pos.y - 64)
                    .allowsHitTesting(false)
                    .zIndex(20)
            }
            if let m = menu {
                GaugeScaleRingMenu(state: m, current: scaleMax, accent: palette.accent, dark: dark, size: size,
                                   onSelect: { pick($0, size: size); menu = nil },
                                   onDismiss: { menu = nil })
                    .zIndex(10)
            }
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .gesture(gaugeGesture(size: size), including: setup ? .all : .subviews)
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false; touch.reset() }
        .onChange(of: ctx.phase) { _, newPhase in
            if newPhase != .setup {
                menu = nil
                fine = nil
                dragMax = nil
                touch.reset()
            }
        }
    }

    // MARK: Labels / entries

    @ViewBuilder
    private func labelLayer(size: CGFloat, setup: Bool, scaleMax: Int, content: Color) -> some View {
        let palette = ctx.palette
        let caption = GaugeFaceKit.text("Countdown", "倒计时")
        let scaleText = GaugeFaceKit.text(
            "Scale \(GaugeFaceKit.scaleLabelLong(scaleMax, zh: false))",
            "刻度 \(GaugeFaceKit.scaleLabelLong(scaleMax, zh: true))")
        let secondary: Color = ctx.dark ? Color.white.opacity(0.6) : Color.black.opacity(0.55)
        let openFromEntry: () -> Void = { openMenu(CGPoint(x: size / 2, y: size * cy), drag: false, size: size) }
        let readoutPhase = ctx.phase

        switch kind {
        case .minimal:
            VStack(spacing: 0) {
                Button(action: openFromEntry) {
                    Image(systemName: "hourglass.bottomhalf.filled")
                        .font(.system(size: size * 0.075))
                        .foregroundStyle(content)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 2)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(GaugeFaceKit.text("Scale", "刻度"))
                .allowsHitTesting(setup)
                GaugeFaceReadout(phase: readoutPhase, seconds: ctx.seconds, fontSize: size * 0.14, color: content,
                                 onSeconds: { model.setTotal($0) }, onTick: onTick, weight: .semibold)
            }
            .padding(.top, size * (cy - 0.16))
            .frame(width: size, height: size, alignment: .top)

        case .classic:
            VStack(spacing: 0) {
                GaugeFaceReadout(phase: readoutPhase, seconds: ctx.seconds, fontSize: size * 0.12, color: content,
                                 onSeconds: { model.setTotal($0) }, onTick: onTick)
                if setup {
                    scaleChip(scaleText, palette.accent, content, size, openFromEntry)
                } else {
                    Text(caption)
                        .font(.system(size: size * 0.042))
                        .foregroundStyle(secondary)
                        .allowsHitTesting(false)
                }
            }
            .padding(.top, size * 0.70)
            .frame(width: size, height: size, alignment: .top)

        case .sport:
            let face = GaugeFaceKit.themeFace(palette)
            let sportAcc: Color = face.map { GaugeFaceKit.themeAccent(palette, on: $0) } ?? palette.accent
            let sportInk: Color = face.map { GaugeFaceKit.themeInk(palette, on: $0) } ?? .white
            VStack(spacing: 0) {
                Image(systemName: "figure.run")
                    .font(.system(size: size * 0.09))
                    .foregroundStyle(sportAcc)
                    .allowsHitTesting(false)
                GaugeFaceReadout(phase: readoutPhase, seconds: ctx.seconds, fontSize: size * 0.135, color: sportInk,
                                 onSeconds: { model.setTotal($0) }, onTick: onTick, weight: .semibold)
                Button(action: openFromEntry) {
                    HStack(spacing: 4) {
                        Text(setup ? scaleText : caption)
                            .font(.system(size: size * 0.04, weight: .medium))
                            .foregroundStyle(sportInk.opacity(0.9))
                        if setup {
                            Image(systemName: "chevron.down")
                                .font(.system(size: size * 0.03))
                                .foregroundStyle(sportInk.opacity(0.9))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(sportInk.opacity(0.12)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(setup)
            }
            .padding(.top, size * (cy - 0.20))
            .frame(width: size, height: size, alignment: .top)

        case .multi:
            VStack(spacing: 0) {
                GaugeFaceReadout(phase: readoutPhase, seconds: ctx.seconds, fontSize: size * 0.11, color: content,
                                 onSeconds: { model.setTotal($0) }, onTick: onTick, weight: .semibold)
                if setup { scaleChip(scaleText, palette.accent, content, size, openFromEntry) }
            }
            .padding(.top, size * (cy - 0.07))
            .frame(width: size, height: size, alignment: .top)
        }
    }

    private func scaleChip(_ text: String, _ accent: Color, _ content: Color, _ size: CGFloat, _ action: @escaping () -> Void) -> some View {
        let tint: Color = abs(accent.luminance - ctx.pageColor.luminance) > 0.25 ? accent : content
        return Button(action: action) {
            HStack(spacing: 4) {
                Text(text)
                    .font(.system(size: size * 0.038, weight: .semibold))
                    .foregroundStyle(tint)
                Image(systemName: "chevron.down")
                    .font(.system(size: size * 0.03))
                    .foregroundStyle(tint)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Capsule().fill(tint.opacity(0.13)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }

    // MARK: Menu / selection

    private func clampCentre(_ p: CGPoint, size: CGFloat) -> CGPoint {
        let outer = Self.ringRadius + Self.ringHalfWidth + 6
        let hi = max(size - outer, outer)
        return CGPoint(x: min(max(p.x, outer), hi), y: min(max(p.y, outer), hi))
    }

    private func pick(_ scale: Int, size: CGFloat) {
        userScale = scale
        if model.totalSeconds > scale * 60 { model.setTotal(scale * 60) }
        GaugeFaceKit.confirmHaptic()
    }

    private func openMenu(_ centre: CGPoint, drag: Bool, size: CGFloat) {
        menu = GaugeScaleMenuState(centre: clampCentre(centre, size: size), drag: drag)
        GaugeFaceKit.longPressHaptic()
    }

    fileprivate static func scaleIndex(at d: CGPoint) -> Int {
        let a = (Double(atan2(d.y, d.x)) * 180 / .pi + 90 + 360).truncatingRemainder(dividingBy: 360)
        return Int((a / (360 / Double(scaleOptions.count))).rounded()) % scaleOptions.count
    }

    // MARK: Gesture

    private func gaugeGesture(size: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                let nowMs = GaugeFaceKit.nowMs()
                if !touch.active {
                    if touch.ignored { return }
                    // The open tap menu handles its own touches.
                    if menu != nil { touch.ignored = true; return }
                    let p = v.startLocation
                    let ry: CGFloat = kind == .classic ? 0.80 : cy + 0.02
                    // The readout keeps its own digit wheels (and the scale entry under it).
                    if abs(p.x - size / 2) < size * 0.26 && abs(p.y - size * ry) < size * 0.13 { touch.ignored = true; return }
                    let mx = setupScale(model.totalSeconds)
                    touch.active = true
                    touch.max = mx
                    dragMax = mx
                    touch.lastFrac = min(max(Double(model.totalSeconds) / 60 / Double(mx), 0), 1)
                    touch.lastSec = -1
                    touch.atEndSince = nil
                    touch.stillSince = nowMs
                    touch.stillAt = p
                    touch.pos = p
                    apply(p, nowMs, size: size)
                    startDwellLoop(size: size)
                    if v.location == v.startLocation { return }
                }
                let p = v.location
                touch.pos = p
                if hypot(p.x - touch.stillAt.x, p.y - touch.stillAt.y) > 6 { touch.stillAt = p; touch.stillSince = nowMs }
                apply(p, nowMs, size: size)
                dwell(nowMs, size: size)
            }
            .onEnded { _ in
                let wasActive = touch.active
                touch.reset()
                if !wasActive { return }
                fine = nil
                dragMax = nil
                if let m = menu, m.drag {
                    if m.highlight >= 0 { pick(Self.scaleOptions[m.highlight], size: size) }
                    menu = nil
                }
            }
    }

    private func startDwellLoop(size: CGFloat) {
        touch.dwellTask?.cancel()
        let t = touch
        touch.dwellTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000)
                if Task.isCancelled || !t.active { return }
                dwell(GaugeFaceKit.nowMs(), size: size)
            }
        }
    }

    private func fracAt(_ p: CGPoint, size: CGFloat) -> Double {
        let c = CGPoint(x: size / 2, y: size * cy)
        let a = Double(atan2(p.y - c.y, p.x - c.x)) * 180 / .pi
        let rel = ((a - arcStart).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        if rel <= arcSweep { return rel / arcSweep }
        // In the gap below the gauge: stay pinned to whichever end the finger came from.
        return touch.lastFrac > 0.5 ? 1 : 0
    }

    private func apply(_ p: CGPoint, _ now: Int64, size: CGFloat) {
        if let m = menu, m.drag {
            // Marking menu: the direction from the ring's centre picks an option.
            let d = CGPoint(x: p.x - m.centre.x, y: p.y - m.centre.y)
            let idx = hypot(d.x, d.y) < 26 ? -1 : Self.scaleIndex(at: d)
            if idx != m.highlight {
                var nm = m
                nm.highlight = idx
                menu = nm
                if idx >= 0 { GaugeFaceKit.tickHaptic() }
            }
            return
        }
        if let fs = fine {
            // Vertical only: up adds, down subtracts, one step per 10 pt.
            let steps = Int(((touch.fineAnchorY - p.y) / 10).rounded())
            let sec = min(max(touch.fineBase + steps * touch.fineStep, 0), touch.max * 60)
            if sec != touch.lastSec {
                GaugeFaceKit.tickHaptic()
                touch.lastSec = sec
                model.setTotal(sec)
            }
            fine = GaugeFineTuneState(pos: p, delta: sec - touch.fineBase, step: fs.step, touched: fs.touched || steps != 0)
            return
        }
        let f = fracAt(p, size: size)
        touch.lastFrac = f
        if f >= 0.995 { if touch.atEndSince == nil { touch.atEndSince = now } } else { touch.atEndSince = nil }
        // Every drawn mark is a stop: on a 0-5 scale that is every 12 s, on 0-30 every minute.
        let (mj, mn) = GaugeFaceKit.ticks(touch.max)
        let marks = mj * mn
        let mark = min(max(Int((f * Double(marks)).rounded()), 0), marks)
        let sec = touch.max * 60 * mark / marks
        if sec != touch.lastSec {
            if touch.lastSec >= 0 { onTick(mark % mn == 0) }
            touch.lastSec = sec
            model.setTotal(sec)
        }
    }

    /// Time-based checks, also run while the finger is perfectly still.
    private func dwell(_ now: Int64, size: CGFloat) {
        if !touch.active || menu != nil || fine != nil { return }
        let p = touch.pos
        // Resting at the end of the scale opens the scale ring around the finger.
        if let since = touch.atEndSince, now - since > 450 {
            openMenu(p, drag: true, size: size)
            return
        }
        // Resting anywhere else switches to vertical fine-tuning from the current value.
        if touch.lastFrac < 0.995 && touch.lastSec >= 0 && now - touch.stillSince > 320 {
            touch.fineBase = touch.lastSec
            touch.fineAnchorY = p.y
            touch.fineStep = touch.max <= 30 ? 1 : (touch.max <= 120 ? 5 : 30)
            fine = GaugeFineTuneState(pos: p, delta: 0, step: touch.fineStep)
            GaugeFaceKit.longPressHaptic()
        }
    }
}

// MARK: - Fine-tune bubble

/// Pill above the finger while fine-tuning: how far the time has moved from the mark, with up/down hints.
private struct GaugeFineBubble: View {
    let state: GaugeFineTuneState
    let accent: Color
    @State private var spring = GaugeAppearSpring()

    var body: some View {
        TimelineView(.animation) { tl in
            let k = spring.step(to: tl.date, damping: 0.6, stiffness: 500)
            let onAccent: Color = accent.luminance > 0.6 ? Color(argb: 0xFF1C1C1E) : .white
            let d = state.delta
            let sign = d > 0 ? "+" : (d < 0 ? "\u{2212}" : "\u{00B1}")
            let a = abs(d)
            // Until the finger first moves, the bubble explains the mode; then it shows the change.
            let label: String = !state.touched
                ? GaugeFaceKit.text("Slide up/down to fine-tune", "上下滑动微调")
                : (a >= 60 ? "\(sign)\(a / 60):\(String(format: "%02d", a % 60))"
                           : GaugeFaceKit.text("\(sign)\(a)s", "\(sign)\(a)秒"))
            let bob: Double = state.touched ? 0 : Self.bob(tl.date)
            HStack(spacing: 6) {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 13))
                    .foregroundStyle(onAccent.opacity(0.85))
                    .offset(y: CGFloat(bob) * 3)
                Text(label)
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(onAccent)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(accent))
            .shadow(color: accent.opacity(0.55), radius: 8, x: 0, y: 3)
            .scaleEffect(max(k, 0))
            .opacity(min(max(k, 0), 1))
        }
        .fixedSize()
    }

    /// -1...1 ping-pong, 520 ms each way, eased.
    private static func bob(_ date: Date) -> Double {
        let t = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.04) / 0.52
        let p = t < 1 ? t : 2 - t
        return -1 + 2 * ClassicDialAnimator.fastOutSlowIn(p)
    }
}

// MARK: - Scale ring menu

/// Donut menu of scales around the state's centre. In drag mode the finger's direction picks a segment (the gesture
/// lives in the gauge); in tap mode each segment is tappable and a tap elsewhere closes it.
private struct GaugeScaleRingMenu: View {
    let state: GaugeScaleMenuState
    let current: Int
    let accent: Color
    let dark: Bool
    let size: CGFloat
    let onSelect: (Int) -> Void
    let onDismiss: () -> Void

    @State private var spring = GaugeAppearSpring()
    @State private var tapHighlight = -1

    private static let options = [5, 10, 15, 30, 60, 120, 240, 480]
    private static let ringRadius: CGFloat = 74
    private static let halfWidth: CGFloat = 27

    var body: some View {
        let n = Self.options.count
        let seg = 360.0 / Double(n)
        let onAccent: Color = accent.luminance > 0.6 ? Color(argb: 0xFF1C1C1E) : .white
        // Fully opaque so nothing on the gauge shows through the menu.
        let surface: Color = dark ? Color(argb: 0xFF2C2C2E) : .white
        let labelInk: Color = dark ? .white : Color(argb: 0xFF1C1C1E)
        let hl = state.drag ? state.highlight : tapHighlight
        let zh = GaugeFaceKit.isZh
        TimelineView(.animation) { tl in
            let appear = spring.step(to: tl.date, damping: 0.72, stiffness: 380)
            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(tapGesture)
                Canvas { gc, _ in
                    let k = min(max(appear, 0), 1.2)
                    let ka = min(k, 1)
                    let c = state.centre
                    let r = Self.ringRadius * CGFloat(0.6 + 0.4 * k)
                    let hw = Self.halfWidth
                    // Themed glow behind the ring.
                    let gr = r + hw * 2.2
                    gc.fill(GaugeFaceKit.circle(c, gr), with: .radialGradient(
                        Gradient(stops: [
                            .init(color: accent.opacity(0.28 * ka), location: 0),
                            .init(color: accent.opacity(0.28 * ka), location: 0.55),
                            .init(color: accent.opacity(0), location: 1),
                        ]), center: c, startRadius: 0, endRadius: gr))
                    // Soft shadow.
                    gc.stroke(GaugeFaceKit.circle(CGPoint(x: c.x, y: c.y + 3), r), with: .color(Color.black.opacity(0.16 * ka)),
                              lineWidth: hw * 2 + 2)
                    for i in 0..<n {
                        // Segments unfold one after another.
                        let t = min(max(k * 1.6 - Double(i) * 0.07, 0), 1)
                        if t <= 0 { continue }
                        let mid = -90 + Double(i) * seg
                        let isCur = Self.options[i] == current
                        let fill: Color = i == hl ? accent : (isCur ? Color.lerp(surface, accent, 0.22) : surface)
                        gc.stroke(GaugeFaceKit.arc(c, r, mid - seg / 2 + 1.5, (seg - 3) * t), with: .color(fill.opacity(t)),
                                  style: StrokeStyle(lineWidth: hw * 2, lineCap: .butt))
                        if isCur && i != hl {
                            let rr = r + hw - 1.5
                            gc.stroke(GaugeFaceKit.arc(c, rr, mid - seg / 2 + 1.5, (seg - 3) * t), with: .color(accent.opacity(t)),
                                      style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        }
                    }
                    // Hub.
                    gc.fill(GaugeFaceKit.circle(c, max(r - hw - 6, 0)), with: .color(surface.opacity(ka)))
                    gc.fill(GaugeFaceKit.circle(c, 4), with: .color(accent.opacity(0.9 * ka)))
                }
                .allowsHitTesting(false)
                ForEach(0..<n, id: \.self) { i in
                    let a = (-90 + Double(i) * seg) * .pi / 180
                    let rPx = Self.ringRadius * CGFloat(0.6 + 0.4 * appear)
                    let isHl = i == hl
                    let isCur = Self.options[i] == current
                    Text(GaugeFaceKit.scaleLabelShort(Self.options[i], zh: zh))
                        .font(.system(size: 13, weight: (isHl || isCur) ? .bold : .medium))
                        .foregroundStyle(isHl ? onAccent : (isCur ? accent : labelInk))
                        .lineLimit(1)
                        .fixedSize()
                        .frame(width: 44, height: 44)
                        .opacity(min(max(appear, 0), 1))
                        .position(x: state.centre.x + CGFloat(cos(a)) * rPx, y: state.centre.y + CGFloat(sin(a)) * rPx)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .allowsHitTesting(!state.drag)
    }

    private func index(at p: CGPoint) -> Int {
        let d = CGPoint(x: p.x - state.centre.x, y: p.y - state.centre.y)
        let dist = hypot(d.x, d.y)
        guard dist >= Self.ringRadius - Self.halfWidth && dist <= Self.ringRadius + Self.halfWidth else { return -1 }
        let a = (Double(atan2(d.y, d.x)) * 180 / .pi + 90 + 360).truncatingRemainder(dividingBy: 360)
        return Int((a / (360 / Double(Self.options.count))).rounded()) % Self.options.count
    }

    private var tapGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in tapHighlight = index(at: v.startLocation) }
            .onEnded { v in
                let idx = index(at: v.startLocation)
                tapHighlight = -1
                if idx >= 0 { onSelect(Self.options[idx]) } else { onDismiss() }
            }
    }
}

// MARK: - Drawing (Android drawGaugeMinimal / Classic / Sport / Multi)

private enum GaugeFaceDrawing {
    typealias K = GaugeFaceKit

    static func ticksAndLabels(
        _ gc: GraphicsContext, c: CGPoint, start: Double, sweep: Double, rOuter: CGFloat, minorLen: CGFloat, majorLen: CGFloat,
        labelR: CGFloat, scaleMax: Int, ink: Color, labelSize: CGFloat, labels: Bool, minorsPer: Int = 5,
        labelWeight: Font.Weight = .medium
    ) {
        // Pick a major count that divides the scale so every label is a whole number.
        let (majorsN, minorsN) = K.ticks(scaleMax, minorsPer)
        let n = majorsN * minorsN
        for i in 0...n {
            let major = i % minorsN == 0
            let a = start + sweep * Double(i) / Double(n)
            let len = major ? majorLen : minorLen
            K.line(gc, K.polar(c, rOuter - len, a), K.polar(c, rOuter, a),
                   .color(ink.opacity(major ? 0.85 : 0.38)), major ? 2.2 : 1, round: true)
            if major && labels {
                let v = scaleMax * (i / minorsN) / majorsN
                let t = Text(verbatim: K.scaleLabel(v)).font(.system(size: labelSize, weight: labelWeight)).foregroundStyle(ink)
                gc.draw(t, at: K.polar(c, labelR, a), anchor: .center)
            }
        }
    }

    static func endLabels(_ gc: GraphicsContext, c: CGPoint, start: Double, sweep: Double, r: CGFloat, dy: CGFloat,
                          scaleMax: Int, color: Color, sizePx: CGFloat) {
        for (v, a) in [(0, start), (scaleMax, start + sweep)] {
            let t = Text(verbatim: K.scaleLabel(v)).font(.system(size: sizePx, weight: .medium)).foregroundStyle(color)
            let p = K.polar(c, r, a)
            gc.draw(t, at: CGPoint(x: p.x, y: p.y + dy), anchor: .top)
        }
    }

    /// Light, open arc with a draggable-looking knob at the end; the arc carries a soft glow.
    static func minimal(_ gc: GraphicsContext, _ canvas: CGSize, dial s: CGFloat, _ fc: FaceColors, _ dark: Bool, _ value: Double, _ scaleMax: Int, _ glow: Double) {
        let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2 + s * 0.02)
        let r = s * 0.40, w = s * 0.055
        let start = 150.0, sweep = 240.0
        let acc = fc.pageAccent
        gc.stroke(K.arc(c, r, start, sweep), with: .color(fc.ink.opacity(dark ? 0.14 : 0.08)),
                  style: StrokeStyle(lineWidth: w, lineCap: .round))
        let v = sweep * value
        if v > 0.3 {
            // Glow: wide faint copies of the arc under the solid one.
            gc.stroke(K.arc(c, r, start, v), with: .color(acc.opacity(0.10 * glow)), style: StrokeStyle(lineWidth: w * 3.4, lineCap: .round))
            gc.stroke(K.arc(c, r, start, v), with: .color(acc.opacity(0.18 * glow)), style: StrokeStyle(lineWidth: w * 2.0, lineCap: .round))
            let light = Color.lerp(acc, .white, 0.18)
            gc.stroke(K.arc(c, r, start, v), with: .conicGradient(Gradient(colors: [light, acc, light]), center: c, angle: .zero),
                      style: StrokeStyle(lineWidth: w, lineCap: .round))
        }
        ticksAndLabels(gc, c: c, start: start + 6, sweep: sweep - 12, rOuter: r * 0.84, minorLen: s * 0.022, majorLen: s * 0.04,
                       labelR: 0, scaleMax: scaleMax, ink: fc.ink.opacity(0.55), labelSize: 0, labels: false)
        endLabels(gc, c: c, start: start, sweep: sweep, r: r, dy: w * 1.2, scaleMax: scaleMax, color: fc.ink.opacity(0.8), sizePx: s * 0.045)
        // Knob at the end of the arc.
        let k = K.polar(c, r, start + v)
        gc.fill(K.circle(k, w * 1.3), with: .color(acc.opacity(0.35 * glow)))
        gc.fill(K.circle(CGPoint(x: k.x, y: k.y + w * 0.12), w * 0.78), with: .color(Color.black.opacity(0.18)))
        gc.fill(K.circle(k, w * 0.78), with: .color(acc))
        let kc = CGPoint(x: k.x - w * 0.15, y: k.y - w * 0.15)
        gc.fill(K.circle(k, w * 0.55), with: .radialGradient(
            Gradient(colors: [.white, Color(argb: 0xFFF1F1F3)]), center: kc, startRadius: 0, endRadius: w * 0.6))
    }

    /// Dark dial with a bevelled rim, numerals, a needle and a scooped-out bottom.
    static func classic(_ gc: GraphicsContext, _ canvas: CGSize, dial s: CGFloat, _ palette: TimerPalette, _ dark: Bool, _ value: Double, _ scaleMax: Int, _ glow: Double) {
        let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
        let r = s * 0.46
        let acc = palette.accent
        var faceCol = Color(argb: 0xFF2A2A2D)
        if palette.solid, let d = palette.disc, d.luminance < 0.4 { faceCol = Color.lerp(d, .black, 0.35) }
        let left = K.polar(c, r, 150), right = K.polar(c, r, 30)
        var body = Path()
        body.addArc(center: c, radius: r, startAngle: .degrees(150), endAngle: .degrees(390), clockwise: false)
        body.addCurve(to: left,
                      control1: CGPoint(x: c.x + r * 0.55, y: c.y + r * 0.12),
                      control2: CGPoint(x: c.x - r * 0.55, y: c.y + r * 0.12))
        body.closeSubpath()
        // Surrounding light hugging the rim, feathered with widening, fading strokes.
        for k in 1...5 {
            let rr = r * (1 + 0.018 * CGFloat(k))
            gc.stroke(K.arc(c, rr, 154, 232), with: .color(acc.opacity(0.07 * glow * (1.2 - Double(k) * 0.2))),
                      lineWidth: s * 0.022 * CGFloat(k))
        }
        for k in 1...5 {
            var g = gc
            g.translateBy(x: 0, y: s * 0.004 * CGFloat(k))
            g.fill(body, with: .color(Color.black.opacity(dark ? 0.07 : 0.03)))
        }
        gc.fill(body, with: .linearGradient(
            Gradient(colors: [Color.lerp(faceCol, .white, 0.12), faceCol, Color.lerp(faceCol, .black, 0.3)]),
            startPoint: CGPoint(x: c.x, y: c.y - r), endPoint: CGPoint(x: c.x, y: right.y)))
        // Bevel: bright upper-left rim, darker lower-right.
        gc.stroke(body, with: .linearGradient(
            Gradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.08), Color.black.opacity(0.4)]),
            startPoint: CGPoint(x: c.x - r, y: c.y - r), endPoint: CGPoint(x: c.x + r, y: c.y + r * 0.5)), lineWidth: s * 0.012)
        let start = 180.0, sweep = 180.0
        // Warm light spilling from the needle tip region.
        let tipA = start + sweep * value
        let tip = K.polar(c, r * 0.86, tipA)
        gc.fill(K.circle(tip, s * 0.13), with: .radialGradient(
            Gradient(colors: [acc.opacity(0.45 * glow), acc.opacity(0)]), center: tip, startRadius: 0, endRadius: s * 0.13))
        ticksAndLabels(gc, c: c, start: start, sweep: sweep, rOuter: r * 0.93, minorLen: s * 0.025, majorLen: s * 0.05,
                       labelR: r * 0.68, scaleMax: scaleMax, ink: .white, labelSize: s * 0.055, labels: true, labelWeight: .semibold)
        // Needle with shadow and lit tip.
        let base = c
        let sh = CGSize(width: s * 0.008, height: s * 0.014)
        K.line(gc, CGPoint(x: base.x + sh.width, y: base.y + sh.height), CGPoint(x: tip.x + sh.width, y: tip.y + sh.height),
               .color(Color.black.opacity(0.45)), s * 0.026, round: true)
        K.line(gc, base, tip, .linearGradient(Gradient(colors: [Color.lerp(acc, .white, 0.25), acc]), startPoint: base, endPoint: tip),
               s * 0.024, round: true)
        gc.fill(K.circle(tip, s * 0.026), with: .color(acc))
        gc.fill(K.circle(tip, s * 0.016), with: .color(.white))
        // Hub.
        gc.fill(K.circle(c, s * 0.085), with: .color(Color.black.opacity(0.6)))
        let hc = CGPoint(x: c.x - s * 0.02, y: c.y - s * 0.025)
        gc.fill(K.circle(c, s * 0.06), with: .radialGradient(
            Gradient(colors: [.white, Color(argb: 0xFFCFCFD4)]), center: hc, startRadius: 0, endRadius: s * 0.07))
    }

    /// Dark disc ringed by block segments that light up, with an outer glow on the lit side.
    static func sport(_ gc: GraphicsContext, _ canvas: CGSize, dial s: CGFloat, _ fc: FaceColors, _ palette: TimerPalette, _ dark: Bool, _ value: Double, _ scaleMax: Int, _ glow: Double) {
        let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2 + s * 0.02)
        let r = s * 0.46
        let face = K.themeFace(palette)
        let acc: Color
        if let f = face { acc = K.themeAccent(palette, on: f) }
        else { acc = fc.pageAccent.luminance < 0.12 ? Color(argb: 0xFFFF8A1F) : fc.pageAccent }
        let ink: Color = face.map { K.themeInk(palette, on: $0) } ?? .white
        let start = 155.0, sweep = 230.0, segs = 16
        // Outer glow on the lit portion.
        let lit = sweep * value
        if lit > 0.5 {
            gc.stroke(K.arc(c, r * 1.02, start, lit), with: .color(acc.opacity(0.12 * glow)), style: StrokeStyle(lineWidth: s * 0.10, lineCap: .round))
            gc.stroke(K.arc(c, r, start, lit), with: .color(acc.opacity(0.28 * glow)), style: StrokeStyle(lineWidth: s * 0.04, lineCap: .round))
        }
        gc.fill(K.circle(CGPoint(x: c.x, y: c.y + s * 0.025), r), with: .color(Color.black.opacity(dark ? 0.5 : 0.28)))
        let bodyCols: [Color] = face.map { [K.lift($0, 0.1), $0, K.shade($0, 0.18)] }
            ?? [Color(argb: 0xFF3A3A3E), Color(argb: 0xFF222225), Color(argb: 0xFF19191B)]
        gc.fill(K.circle(c, r), with: .linearGradient(Gradient(colors: bodyCols),
                                                        startPoint: CGPoint(x: c.x, y: c.y - r), endPoint: CGPoint(x: c.x, y: c.y + r)))
        gc.stroke(K.circle(c, r - 1), with: .color(Color.white.opacity(0.08)), lineWidth: 1)
        let rr = s * 0.38, bw = s * 0.10
        let each = sweep / Double(segs), gap = 1.6
        for i in 0..<segs {
            let a0 = start + Double(i) * each
            let f = min(max(value * Double(segs) - Double(i), 0), 1)
            let off: Color
            if let fcol = face { off = fcol.luminance > 0.5 ? Color.lerp(fcol, .black, 0.18) : Color.lerp(fcol, .white, 0.16) }
            else { off = Color(argb: 0xFF47474C) }
            gc.stroke(K.arc(c, rr, a0 + gap / 2, each - gap), with: .color(off), style: StrokeStyle(lineWidth: bw, lineCap: .butt))
            if f > 0 {
                var g = gc
                g.opacity = f
                g.stroke(K.arc(c, rr, a0 + gap / 2, each - gap), with: .radialGradient(
                    Gradient(colors: [Color.lerp(acc, .white, 0.22), acc]), center: c, startRadius: 0, endRadius: rr + bw / 2),
                         style: StrokeStyle(lineWidth: bw, lineCap: .butt))
            }
            // Top bevel line on each block.
            gc.stroke(K.arc(c, rr + bw / 2 - 1, a0 + gap / 2, each - gap), with: .color(Color.white.opacity(0.12)), lineWidth: 1)
        }
        endLabels(gc, c: c, start: start + 4, sweep: sweep - 8, r: rr - bw * 0.9, dy: -s * 0.03, scaleMax: scaleMax,
                  color: ink.opacity(0.9), sizePx: s * 0.05)
    }

    /// Thick multi-tone outer band over a dark scale, hollow centre, short needle with a warm wake.
    static func multi(_ gc: GraphicsContext, _ canvas: CGSize, dial s: CGFloat, _ palette: TimerPalette, _ dark: Bool, _ value: Double, _ scaleMax: Int, _ glow: Double) {
        let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2 + s * 0.10)
        let acc = palette.accent
        let start = 165.0, sweep = 210.0
        let outerR = s * 0.435, outerW = s * 0.07
        let innerR = s * 0.325, innerW = s * 0.15
        // Feathered halo just outside the band.
        for k in 1...5 {
            let rr = outerR + outerW / 2 + s * 0.006 * CGFloat(k)
            gc.stroke(K.arc(c, rr, start + 2, sweep - 4), with: .color(acc.opacity(0.08 * glow * (1.2 - Double(k) * 0.2))),
                      lineWidth: s * 0.012 * CGFloat(k))
        }
        // Soft shadow under the whole body (dark band + colour band).
        let bodyR = (innerR - innerW / 2 + outerR + outerW / 2) / 2
        let bodyW = (outerR + outerW / 2) - (innerR - innerW / 2)
        for k in 1...5 {
            gc.stroke(K.arc(CGPoint(x: c.x, y: c.y + s * 0.004 * CGFloat(k)), bodyR, start, sweep),
                      with: .color(Color.black.opacity(dark ? 0.07 : 0.03)), lineWidth: bodyW)
        }
        // Dark scale band.
        let face = K.themeFace(palette)
        let bandCols: [Color] = face.map { [K.shade($0, 0.2), $0, K.lift($0, 0.1)] }
            ?? [Color(argb: 0xFF1C1C1E), Color(argb: 0xFF2B2B2E), Color(argb: 0xFF34343A)]
        let ink: Color = face.map { K.themeInk(palette, on: $0) } ?? .white
        gc.stroke(K.arc(c, innerR, start, sweep), with: .radialGradient(
            Gradient(colors: bandCols), center: c, startRadius: 0, endRadius: innerR + innerW / 2),
                  style: StrokeStyle(lineWidth: innerW, lineCap: .butt))
        // Warm wake behind the needle inside the dark band.
        let v = sweep * value
        for k in 0..<14 {
            let a = max(start + v - Double(k) * 3, start)
            gc.stroke(K.arc(c, innerR, a, 3.2), with: .color(acc.opacity(0.22 * (1 - Double(k) / 14) * glow)),
                      style: StrokeStyle(lineWidth: innerW, lineCap: .butt))
        }
        // Multi-tone outer band in short tiles, light at the start, deeper towards the end.
        let tiles = 30
        let c0 = Color.lerp(acc, Color(argb: 0xFFFFB21A), 0.35), c1 = acc, c2 = Color.lerp(acc, Color(argb: 0xFFD8341A), 0.5)
        let bandOuter = outerR + outerW / 2
        for i in 0..<tiles {
            let t = Double(i) / Double(tiles - 1)
            let col: Color = t < 0.5 ? Color.lerp(c0, c1, t * 2) : Color.lerp(c1, c2, (t - 0.5) * 2)
            let dim = Color.lerp(col, .black, 0.18)
            let hi = Color.lerp(col, .white, 0.12)
            gc.stroke(K.arc(c, outerR, start + sweep * Double(i) / Double(tiles), sweep / Double(tiles) - 0.5),
                      with: .radialGradient(Gradient(stops: [
                        .init(color: dim, location: 0),
                        .init(color: dim, location: 0.88),
                        .init(color: col, location: 0.95),
                        .init(color: hi, location: 1),
                      ]), center: c, startRadius: 0, endRadius: bandOuter),
                      style: StrokeStyle(lineWidth: outerW, lineCap: .butt))
        }
        ticksAndLabels(gc, c: c, start: start + 15, sweep: sweep - 30, rOuter: innerR + innerW / 2 - s * 0.006,
                       minorLen: s * 0.02, majorLen: s * 0.035, labelR: innerR - innerW * 0.08, scaleMax: scaleMax, ink: ink,
                       labelSize: s * 0.05, labels: true)
        // Short needle from the edge of the hollow.
        let a = start + 15 + (sweep - 30) * value
        let p0 = K.polar(c, innerR - innerW / 2 - s * 0.01, a)
        let p1 = K.polar(c, innerR + innerW / 2 - s * 0.01, a)
        K.line(gc, CGPoint(x: p0.x + s * 0.004, y: p0.y + s * 0.01), CGPoint(x: p1.x + s * 0.004, y: p1.y + s * 0.01),
               .color(Color.black.opacity(0.35)), s * 0.016, round: true)
        K.line(gc, p0, p1, .color(acc), s * 0.014, round: true)
        gc.fill(K.circle(p0, s * 0.022), with: .color(acc))
        gc.fill(K.circle(CGPoint(x: p0.x - s * 0.005, y: p0.y - s * 0.006), s * 0.008), with: .color(Color.white.opacity(0.5)))
    }
}
