import SwiftUI

// Vinyl face: port of Android VinylTimerDial / drawVinyl / armPose (TimerFacesRetro.kt).
// A record spins while running, the tonearm travels from the outer groove to the label as time runs out,
// and in setup the record is "scratched" with the finger to set the time.

struct VinylTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void

    init(ctx: TimerFaceContext, model: TimerDialModel, onPrimary: @escaping () -> Void, onTick: @escaping (Bool) -> Void) {
        self.ctx = ctx
        self.model = model
        self.onPrimary = onPrimary
        self.onTick = onTick
    }

    @State private var anim = VinylAnimator()
    @State private var track = VinylDragTrack()
    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let size = ctx.dialSize
        let setup = ctx.phase == .setup
        let running = ctx.phase == .running
        let palette = ctx.palette
        let dark = ctx.dark
        let fc = ctx.colors
        let total = model.totalSeconds
        let arcTarget: Double = setup
            ? Double(total % 3600) / 10 + (total >= 3600 && total % 3600 == 0 ? 360 : 0)
            : ctx.progress * 360
        let needleTarget: Double = (ctx.phase == .running || ctx.phase == .paused)
            ? VinylAnimator.inner + (VinylAnimator.outer - VinylAnimator.inner) * ctx.progress
            : VinylAnimator.rest
        let labelInk: Color = palette.accent.luminance > 0.42 ? Color(argb: 0xFF121212) : Color(argb: 0xFFF7F4EF)
        let half = size / 2

        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !onScreen || scenePhase != .active)) { timeline in
            let f = anim.advance(to: timeline.date, VinylAnimator.Inputs(
                running: running, setup: setup, needleTarget: needleTarget, arcTarget: arcTarget))
            let canvasSize = size * 1.16
            ZStack {
                Canvas { gc, sz in
                    Self.drawVinyl(gc, canvas: sz, dial: size, fc: fc, palette: palette, dark: dark,
                                   recordAngle: f.recordAngle, arcDeg: f.arc, needle: f.needle, lift: f.lift)
                }
                .frame(width: canvasSize, height: canvasSize)
                .frame(width: size, height: size)
                // Readout printed on the label, above the spindle.
                Group {
                    if ctx.phase == .done {
                        Text("Time's Up")
                            .font(.system(size: size * 0.062, weight: .bold))
                            .foregroundStyle(labelInk)
                            .lineLimit(1)
                            .fixedSize()
                            .allowsHitTesting(false)
                    } else {
                        VinylTimeReadout(
                            seconds: ctx.seconds,
                            interactive: setup,
                            hitHeight: half * 0.34,
                            fontSize: size * ((setup || ctx.seconds >= 3600) ? 0.07 : 0.088),
                            color: labelInk,
                            showHours: setup || ctx.seconds >= 3600,
                            onSeconds: { model.setTotal($0) },
                            onTick: { onTick(false) }
                        )
                    }
                }
                .offset(y: -half * 0.13)
            }
            .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .gesture(dialGesture(size: size), including: setup ? .all : .subviews)
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }

    // MARK: - Gesture

    private func dialGesture(size: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                let c = CGPoint(x: size / 2, y: size / 2)
                func ang(_ p: CGPoint) -> Double { atan2(Double(p.y - c.y), Double(p.x - c.x)) * 180 / .pi }
                let nowMs = Int64((v.time.timeIntervalSince1970 * 1000).rounded())
                if !track.active {
                    if track.ignored { return }
                    let p = v.startLocation
                    // The label holds the digit wheels.
                    if hypot(Double(p.x - c.x), Double(p.y - c.y)) < Double(size / 2) * 0.36 { track.ignored = true; return }
                    track = VinylDragTrack(active: true, ignored: false, last: ang(p), lastT: nowMs, lastTickMs: nil)
                    if v.location == v.startLocation { return }
                }
                let a = ang(v.location)
                let d = VinylAnimator.wrap180(a - track.last)
                let dt = Double(nowMs - track.lastT) / 1000
                if d != 0 {
                    let hoursBefore = model.totalSeconds / 3600
                    let crossed = model.rotate(deltaDeg: d, dtSec: dt, nowMs: nowMs)
                    if crossed, track.lastTickMs.map({ nowMs - $0 >= 12 }) ?? true {
                        onTick(model.coarse && model.totalSeconds / 3600 != hoursBefore)
                        track.lastTickMs = nowMs
                    }
                    // Scratch: the record follows the finger.
                    anim.scratch(d)
                    track.last = a
                    track.lastT = nowMs
                }
            }
            .onEnded { _ in
                if track.active { model.release() }
                track = VinylDragTrack()
            }
    }

    // MARK: - Drawing

    private static func circle(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }

    /// Compose drawArc: degrees, 0 = 3 o'clock, positive = clockwise on screen.
    private static func arc(_ c: CGPoint, _ r: CGFloat, start: Double, sweep: Double) -> Path {
        var p = Path()
        p.addArc(center: c, radius: r, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
        return p
    }

    private static func segment(_ a: CGPoint, _ b: CGPoint) -> Path {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        return p
    }

    private static func offset(_ p: CGPoint, _ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }

    /// Context rotated by `deg` around `p` (Compose rotate(deg, pivot)).
    private static func rotated(_ gc: GraphicsContext, _ deg: Double, around p: CGPoint) -> GraphicsContext {
        var g = gc
        g.translateBy(x: p.x, y: p.y)
        g.rotate(by: .degrees(deg))
        g.translateBy(x: -p.x, y: -p.y)
        return g
    }

    /// Arm geometry: elbow and tip for a needle on groove radius `r` (fractions of `half`).
    private static func armPose(_ c: CGPoint, _ half: CGFloat, _ r: Double) -> (elbow: CGPoint, tip: CGPoint, headDeg: Double) {
        let h = Double(half)
        let pivot = CGPoint(x: Double(c.x) + h * 0.84, y: Double(c.y) - h * 0.79)
        let l1 = h * 1.15, l2 = h * 0.25
        var best: (CGPoint, CGPoint, Double) = (pivot, pivot, 0)
        var err = Double.greatestFiniteMagnitude
        var phi = 80.0
        while phi <= 150 {
            let a = phi * .pi / 180
            let elbow = CGPoint(x: Double(pivot.x) + cos(a) * l1, y: Double(pivot.y) + sin(a) * l1)
            let b = (phi + 42) * .pi / 180
            let tip = CGPoint(x: Double(elbow.x) + cos(b) * l2, y: Double(elbow.y) + sin(b) * l2)
            let e = abs(hypot(Double(tip.x - c.x), Double(tip.y - c.y)) - r * h)
            if e < err { err = e; best = (elbow, tip, phi + 42) }
            phi += 0.25
        }
        return (best.0, best.1, best.2)
    }

    private static func drawVinyl(_ gc: GraphicsContext, canvas: CGSize, dial: CGFloat, fc: FaceColors, palette: TimerPalette, dark: Bool,
                                  recordAngle: Double, arcDeg: Double, needle: Double, lift: Double) {
        let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
        let h = dial / 2
        let shadowA: Double = dark ? 0.55 : 0.22
        let clear = Color.white.opacity(0)

        // Platter: frosted base with a bright rim.
        let platterR = h * 0.95
        let sc = offset(c, 0, h * 0.05)
        gc.fill(circle(sc, platterR * 1.04), with: .radialGradient(
            Gradient(stops: [
                .init(color: Color.black.opacity(shadowA), location: 0.8),
                .init(color: Color.black.opacity(0), location: 1),
            ]), center: sc, startRadius: 0, endRadius: platterR * 1.04))
        let plate: Color = dark ? Color(argb: 0xFF2B2C30) : Color(argb: 0xFFF3F3F5)
        gc.fill(circle(c, platterR), with: .linearGradient(
            Gradient(colors: [Color.lerp(plate, .white, 0.5), plate, Color.lerp(plate, .black, 0.08)]),
            startPoint: CGPoint(x: c.x - platterR, y: c.y - platterR), endPoint: CGPoint(x: c.x + platterR, y: c.y + platterR)))
        gc.stroke(circle(c, platterR - 1), with: .color(Color.white.opacity(dark ? 0.15 : 0.9)), lineWidth: 1.4)
        gc.stroke(circle(c, platterR * 0.935), with: .color(Color.black.opacity(0.06)), lineWidth: 0.8)

        // Time arc in the platter gutter.
        let arcR = h * 0.885, arcW = h * 0.04
        if arcDeg > 0.3 {
            gc.stroke(arc(c, arcR, start: -90, sweep: min(arcDeg, 359.9)), with: .color(fc.pageAccent),
                      style: StrokeStyle(lineWidth: arcW, lineCap: .round))
        }

        // Record.
        let recR = h * 0.82
        gc.fill(circle(offset(c, h * 0.01, h * 0.025), recR), with: .color(Color.black.opacity(0.35)))
        gc.fill(circle(c, recR), with: .radialGradient(
            Gradient(colors: [Color(argb: 0xFF26262A), Color(argb: 0xFF151517), Color(argb: 0xFF0C0C0D)]),
            center: c, startRadius: 0, endRadius: recR))
        for i in 0..<22 {
            let r = h * (0.40 + CGFloat(i) * 0.0185)
            let major = i % 5 == 0
            gc.stroke(circle(c, r), with: .color(Color.white.opacity(major ? 0.09 : 0.04)), lineWidth: major ? 1.1 : 0.6)
        }
        gc.stroke(circle(c, recR - 0.6), with: .color(Color.black.opacity(0.6)), lineWidth: 1.2)
        // Light reflections stay fixed while the grooves turn under them.
        let w = Color.white
        gc.fill(circle(c, recR * 0.98), with: .conicGradient(Gradient(stops: [
            .init(color: clear, location: 0.00), .init(color: w.opacity(0.10), location: 0.06), .init(color: clear, location: 0.13),
            .init(color: clear, location: 0.36), .init(color: w.opacity(0.16), location: 0.44), .init(color: clear, location: 0.52),
            .init(color: clear, location: 0.58), .init(color: w.opacity(0.07), location: 0.62), .init(color: clear, location: 0.68),
            .init(color: clear, location: 0.86), .init(color: w.opacity(0.12), location: 0.93), .init(color: clear, location: 1.00),
        ]), center: c, angle: .zero))
        gc.fill(circle(c, h * 0.375), with: .color(Color(argb: 0xFF0E0E10)))

        // Label, turning with the record.
        let labR = h * 0.36
        let acc = palette.accent
        let lc = CGPoint(x: c.x - labR * 0.2, y: c.y - labR * 0.25)
        gc.fill(circle(c, labR), with: .radialGradient(
            Gradient(colors: [Color.lerp(acc, .white, 0.14), acc, Color.lerp(acc, .black, 0.10)]),
            center: lc, startRadius: 0, endRadius: labR * 1.3))
        do {
            let g = rotated(gc, recordAngle, around: c)
            g.stroke(circle(c, labR * 0.55), with: .color(Color.lerp(acc, .black, 0.12).opacity(0.5)), lineWidth: 0.8)
            g.stroke(arc(c, labR * 0.82, start: 20, sweep: 70), with: .color(Color.black.opacity(0.08)),
                     style: StrokeStyle(lineWidth: labR * 0.05, lineCap: .round))
            g.stroke(arc(c, labR * 0.82, start: 200, sweep: 50), with: .color(Color.white.opacity(0.12)),
                     style: StrokeStyle(lineWidth: labR * 0.05, lineCap: .round))
        }
        // Spindle.
        let sp = h * 0.045
        gc.fill(circle(offset(c, sp * 0.25, sp * 0.35), sp), with: .color(Color.black.opacity(0.3)))
        gc.fill(circle(c, sp), with: .radialGradient(
            Gradient(colors: [Color(argb: 0xFF6A6A70), Color(argb: 0xFF1A1A1C)]),
            center: CGPoint(x: c.x - sp * 0.35, y: c.y - sp * 0.4), startRadius: 0, endRadius: sp * 1.2))

        // Tonearm. Its shadow drifts further away when lifted.
        let pose = armPose(c, h, needle)
        let elbow = pose.elbow, tip = pose.tip, headDeg = pose.headDeg
        let pivot = CGPoint(x: c.x + h * 0.84, y: c.y - h * 0.79)
        let sox = h * (0.015 + 0.03 * CGFloat(lift)), soy = h * (0.03 + 0.05 * CGFloat(lift))
        let armW = h * 0.034
        let metal = Color(argb: 0xFFC6C8CD)
        let segs = [(pivot, elbow), (elbow, tip)]
        for (a, b) in segs {
            gc.stroke(segment(offset(a, sox, soy), offset(b, sox, soy)), with: .color(Color.black.opacity(shadowA * 0.8)),
                      style: StrokeStyle(lineWidth: armW, lineCap: .round))
        }
        gc.fill(circle(offset(pivot, h * 0.015, h * 0.03), h * 0.135), with: .color(Color.black.opacity(shadowA * 0.5)))
        gc.fill(circle(pivot, h * 0.13), with: .linearGradient(
            Gradient(colors: [Color(argb: 0xFF6E6F74), Color(argb: 0xFF3E3F43)]),
            startPoint: CGPoint(x: pivot.x - h * 0.13, y: pivot.y - h * 0.13), endPoint: CGPoint(x: pivot.x + h * 0.13, y: pivot.y + h * 0.13)))
        for (a, b) in segs {
            gc.stroke(segment(a, b), with: .linearGradient(
                Gradient(colors: [Color(argb: 0xFF9EA0A6), metal, Color(argb: 0xFFE9EAED)]), startPoint: a, endPoint: b),
                      style: StrokeStyle(lineWidth: armW, lineCap: .round))
            gc.stroke(segment(offset(a, -armW * 0.18, -armW * 0.18), offset(b, -armW * 0.18, -armW * 0.18)),
                      with: .color(Color.white.opacity(0.7)), style: StrokeStyle(lineWidth: armW * 0.28, lineCap: .round))
        }
        // Headshell + cartridge.
        do {
            let g = rotated(gc, headDeg - 90, around: tip)
            let hw = h * 0.10, hl = h * 0.15
            let rect = CGRect(x: tip.x - hw / 2, y: tip.y - hl * 0.55, width: hw, height: hl)
            let shadowRect = rect.offsetBy(dx: sox * 0.6, dy: soy * 0.6)
            g.fill(Path(roundedRect: shadowRect, cornerRadius: hw * 0.18), with: .color(Color.black.opacity(shadowA * 0.9)))
            g.fill(Path(roundedRect: rect, cornerRadius: hw * 0.18), with: .linearGradient(
                Gradient(colors: [Color(argb: 0xFFF4F4F6), Color(argb: 0xFFCFD0D4)]),
                startPoint: CGPoint(x: tip.x - hw / 2, y: tip.y - hl * 0.55), endPoint: CGPoint(x: tip.x + hw / 2, y: tip.y + hl * 0.45)))
            for i in 0..<3 {
                for j in 0..<2 {
                    let p = CGPoint(x: tip.x - hw * 0.2 + CGFloat(j) * hw * 0.4, y: tip.y - hl * 0.3 + CGFloat(i) * hl * 0.22)
                    g.fill(circle(p, hw * 0.06), with: .color(Color(argb: 0xFF6B6C70)))
                }
            }
            g.fill(Path(roundedRect: CGRect(x: tip.x - hw * 0.18, y: tip.y + hl * 0.42, width: hw * 0.36, height: hl * 0.16),
                        cornerRadius: hw * 0.06), with: .color(acc))
        }
        // Counterweight knob on the pivot.
        gc.fill(circle(pivot, h * 0.07), with: .radialGradient(
            Gradient(colors: [.white, Color(argb: 0xFFBFC1C6)]),
            center: CGPoint(x: pivot.x - h * 0.025, y: pivot.y - h * 0.03), startRadius: 0, endRadius: h * 0.085))
    }
}

// MARK: - Drag bookkeeping

private struct VinylDragTrack {
    var active = false
    var ignored = false
    var last: Double = 0
    var lastT: Int64 = 0
    var lastTickMs: Int64? = nil
}

// MARK: - Per-frame animation

/// Spin tween, record angle integration and the needle / lift / arc springs. Stepped from the TimelineView; not observed.
private final class VinylAnimator {
    /// Groove radius (fraction of half-size) the needle sits on.
    static let outer = 0.76
    static let inner = 0.42
    static let rest = 0.885

    struct Inputs {
        var running: Bool
        var setup: Bool
        var needleTarget: Double
        var arcTarget: Double
    }

    struct Frame {
        var recordAngle: Double
        var arc: Double
        var needle: Double
        var lift: Double
    }

    private var initialized = false
    private var lastTime: TimeInterval = 0
    private(set) var recordAngle: Double = 0

    private var spin = 0.0
    private var spinFrom = 0.0
    private var spinTarget = 0.0
    private var spinStart: TimeInterval = 0
    private var spinDuration: TimeInterval = 0.9

    private var needle = 0.0, needleV = 0.0
    private var lift = 0.0, liftV = 0.0
    private var arc = 0.0, arcV = 0.0

    static func wrap180(_ d: Double) -> Double {
        ((d.truncatingRemainder(dividingBy: 360)) + 540).truncatingRemainder(dividingBy: 360) - 180
    }

    func scratch(_ d: Double) {
        recordAngle = (recordAngle + d).truncatingRemainder(dividingBy: 360)
    }

    func advance(to date: Date, _ i: Inputs) -> Frame {
        let now = date.timeIntervalSinceReferenceDate
        if !initialized {
            initialized = true
            lastTime = now
            spin = i.running ? 1 : 0
            spinFrom = spin
            spinTarget = spin
            needle = i.needleTarget
            lift = i.running ? 0 : 1
            arc = i.arcTarget
        }
        let dt = min(max(now - lastTime, 0), 0.1)
        lastTime = now

        // Platter spins up and coasts down (tween 900 / 1400 ms, FastOutSlowIn).
        let goal: Double = i.running ? 1 : 0
        if goal != spinTarget {
            spinFrom = spin
            spinTarget = goal
            spinStart = now
            spinDuration = i.running ? 0.9 : 1.4
        }
        if spin != spinTarget {
            let p = min((now - spinStart) / spinDuration, 1)
            spin = spinFrom + (spinTarget - spinFrom) * ClassicDialAnimator.fastOutSlowIn(p)
            if p >= 1 { spin = spinTarget }
        }
        recordAngle = (recordAngle + dt * 150 * spin).truncatingRemainder(dividingBy: 360)

        ClassicDialAnimator.spring(&needle, &needleV, target: i.needleTarget, damping: 0.75, stiffness: 90, dt: dt)
        ClassicDialAnimator.spring(&lift, &liftV, target: i.running ? 0 : 1, damping: 0.7, stiffness: 260, dt: dt)
        ClassicDialAnimator.spring(&arc, &arcV, target: i.arcTarget, damping: 0.85, stiffness: i.setup ? 900 : 160, dt: dt)

        return Frame(recordAngle: recordAngle, arc: arc, needle: needle, lift: lift)
    }
}

// MARK: - Readout (Android TimeReadout / DigitWheel, bold weight)

private struct VinylTimeReadout: View {
    let seconds: Int
    let interactive: Bool
    let hitHeight: CGFloat
    let fontSize: CGFloat
    let color: Color
    let showHours: Bool
    let onSeconds: (Int) -> Void
    let onTick: () -> Void

    var body: some View {
        let h = seconds / 3600, m = (seconds / 60) % 60, s = seconds % 60
        let fieldWidth = fontSize * 1.22
        let colonWidth = fontSize * 0.36
        HStack(spacing: 0) {
            if showHours {
                VinylDigitWheel(value: h, maxValue: 24, width: fontSize * 0.66 * CGFloat(String(h).count), hitHeight: hitHeight,
                                fontSize: fontSize, color: color, enabled: interactive, pad: false,
                                onChange: { onSeconds($0 * 3600 + m * 60 + s) }, onTick: onTick)
                colon(colonWidth)
            }
            VinylDigitWheel(value: m, maxValue: 59, width: fieldWidth, hitHeight: hitHeight,
                            fontSize: fontSize, color: color, enabled: interactive, pad: true,
                            onChange: { onSeconds(h * 3600 + $0 * 60 + s) }, onTick: onTick)
            colon(colonWidth)
            VinylDigitWheel(value: s, maxValue: 59, width: fieldWidth, hitHeight: hitHeight,
                            fontSize: fontSize, color: color, enabled: interactive, pad: true,
                            onChange: { onSeconds(h * 3600 + m * 60 + $0) }, onTick: onTick)
        }
    }

    private func colon(_ width: CGFloat) -> some View {
        Text(":")
            .font(.system(size: fontSize, weight: .bold).monospacedDigit())
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .offset(y: -2)
            .frame(width: width)
            .allowsHitTesting(false)
    }
}

private struct VinylDigitWheel: View {
    let value: Int
    let maxValue: Int
    let width: CGFloat
    let hitHeight: CGFloat
    let fontSize: CGFloat
    let color: Color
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
                    .font(.system(size: fontSize, weight: .bold).monospacedDigit())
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

    /// Android: animateDecay(exponentialDecay(frictionMultiplier = 1.7)), then a spring onto the nearest whole digit.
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
