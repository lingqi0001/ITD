import SwiftUI

// Water Orb face: port of Android WaterOrbTimerDial / drawWaterOrb (TimerFacesNovelty.kt).
// A glass orb whose water rises with the minutes (60-minute orb) while setting, starts full and drains while running.
// Turning a finger around the orb sets the time; the digits in the middle roll like a picker.

struct WaterOrbTimerFace: View {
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

    @State private var anim = WoAnimator()
    @State private var track = WoRotaryTrack()
    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let size = ctx.dialSize
        let setup = ctx.phase == .setup
        let done = ctx.phase == .done
        let running = ctx.phase == .running
        let dark = ctx.dark
        let liquid = woBodyAccent(ctx.palette)
        let orbFace = woThemeFace(ctx.palette)
        let target: Double = {
            switch ctx.phase {
            case .setup: return Double(min(ctx.seconds, 3600)) / 3600
            case .done: return 0
            default: return ctx.progress
            }
        }()
        // Dark digits on the empty glass; white once the water reaches them.
        let inkWhite = dark || target > 0.56
        let ink: Color = inkWhite ? .white : Color(argb: 0xFF1C1C1E)

        ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !onScreen || scenePhase != .active)) { timeline in
                let f = anim.advance(to: timeline.date, WoAnimator.Inputs(setup: setup, running: running, done: done, target: target))
                let canvasSize = size * 1.4
                Canvas { gc, sz in
                    Self.drawWaterOrb(gc, canvas: sz, dial: size, liquid: liquid, dark: dark, level: f.level, wave: f.wave,
                                      slosh: f.slosh, clock: f.clock, glow: f.glow, face: orbFace)
                }
                .frame(width: canvasSize, height: canvasSize)
                .frame(width: size, height: size)
            }
            .allowsHitTesting(false)

            Group {
                if done {
                    Text("Time's Up")
                        .font(.system(size: size * 0.09, weight: .bold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .fixedSize()
                        .allowsHitTesting(false)
                } else {
                    let showHours = setup || ctx.seconds >= 3600
                    WoTimeReadout(
                        seconds: ctx.seconds,
                        interactive: setup,
                        hitHeight: size * 0.2,
                        fontSize: size * (showHours ? 0.115 : 0.15),
                        color: ink,
                        showHours: showHours,
                        onSeconds: { model.setTotal($0) },
                        onTick: { onTick(false) }
                    )
                }
            }
            .animation(.easeInOut(duration: 0.3), value: inkWhite)
            .offset(y: -size * 0.04)
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .gesture(rotaryGesture(size: size), including: setup ? .all : .subviews)
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }

    // MARK: - Gesture (Android rotaryTimeInput: 360 degrees of finger travel = 60 min)

    private func rotaryGesture(size: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                let c = CGPoint(x: size / 2, y: size / 2)
                func ang(_ p: CGPoint) -> Double { atan2(Double(p.y - c.y), Double(p.x - c.x)) * 180 / .pi }
                let nowMs = Int64(ProcessInfo.processInfo.systemUptime * 1000)
                if !track.active {
                    if track.ignored { return }
                    let p = v.startLocation
                    // The centre belongs to the digit wheels.
                    if abs(p.x - size / 2) < size * 0.26 && abs(p.y - size * 0.46) < size * 0.1 { track.ignored = true; return }
                    track = WoRotaryTrack(active: true, ignored: false, last: ang(p), lastT: nowMs, lastTickMs: nil)
                }
                let a = ang(v.location)
                let d = ClassicDialAnimator.shortest(a - track.last)
                if d != 0 {
                    let hoursBefore = model.totalSeconds / 3600
                    let dt = Double(nowMs - track.lastT) / 1000
                    let crossed = model.rotate(deltaDeg: d, dtSec: dt, nowMs: nowMs)
                    if crossed, track.lastTickMs.map({ nowMs - $0 >= 12 }) ?? true {
                        onTick(model.coarse && model.totalSeconds / 3600 != hoursBefore)
                        track.lastTickMs = nowMs
                    }
                    track.last = a
                    track.lastT = nowMs
                }
            }
            .onEnded { _ in
                if track.active { model.release() }
                track = WoRotaryTrack()
            }
    }

    // MARK: - Drawing

    private static func circ(_ x: Double, _ y: Double, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }

    private static func arc(_ cx: Double, _ cy: Double, _ r: Double, start: Double, sweep: Double) -> Path {
        var p = Path()
        p.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
        return p
    }

    private static let bubbles: [[Double]] = [
        [-0.46, 0.032, 0.21, 0.00],
        [-0.20, 0.050, 0.15, 0.35],
        [0.20, 0.028, 0.26, 0.62],
        [-0.06, 0.024, 0.30, 0.15],
        [0.44, 0.036, 0.19, 0.80],
    ]

    private static func drawWaterOrb(
        _ gc: GraphicsContext, canvas: CGSize, dial: CGFloat, liquid: Color, dark: Bool,
        level: Double, wave: Double, slosh: Double, clock: Double, glow: Double, face: Color?
    ) {
        let cx = Double(canvas.width) / 2, cy = Double(canvas.height) / 2
        let h = Double(dial) / 2
        let ro = h * 0.84       // glass outer edge
        let ri = h * 0.775      // glass inner edge
        let ra = h * 0.93       // progress arc
        let lv = min(max(level, 0), 1)
        let clear = liquid.opacity(0)

        // Warm light around the orb, stronger the fuller it is.
        let gcx = cx, gcy = cy + h * 0.05
        let gr = h * 1.15
        let glowA = (0.05 + 0.14 * lv) * glow
        let glowStop = max(ro / gr - 0.02, 0)
        gc.fill(circ(gcx, gcy, gr), with: .radialGradient(
            Gradient(stops: [
                .init(color: liquid.opacity(min(glowA, 1)), location: 0),
                .init(color: liquid.opacity(min(glowA, 1)), location: glowStop),
                .init(color: clear, location: 1),
            ]), center: CGPoint(x: gcx, y: gcy), startRadius: 0, endRadius: gr))
        for k in 1...6 {
            gc.fill(circ(cx, cy + h * 0.012 + Double(k) * h * 0.01, ro + Double(k) * h * 0.006),
                    with: .color(Color.black.opacity(dark ? 0.08 : 0.026)))
        }

        // Glass rim.
        let rimHi: Color = face.map { woLift($0, 0.3) } ?? (dark ? Color(argb: 0xFF4C4C52) : .white)
        let rimLo: Color = face.map { woShade($0, 0.25) } ?? (dark ? Color(argb: 0xFF2A2A2E) : Color(argb: 0xFFE7E2E9))
        gc.fill(circ(cx, cy, ro), with: .linearGradient(Gradient(colors: [rimHi, rimLo]),
                                                       startPoint: CGPoint(x: cx - ro, y: cy - ro), endPoint: CGPoint(x: cx + ro, y: cy + ro)))
        gc.fill(circ(cx, cy, ro), with: .linearGradient(
            Gradient(stops: [
                .init(color: clear, location: 0),
                .init(color: clear, location: 0.55),
                .init(color: liquid.opacity(0.22 * lv), location: 1),
            ]), startPoint: CGPoint(x: cx, y: cy - ro), endPoint: CGPoint(x: cx, y: cy + ro)))

        // Interior.
        let inTop0: Color = dark ? Color(argb: 0xFF1B1B1F) : Color(argb: 0xFFF7F5F9)
        let inBot0: Color = dark ? Color(argb: 0xFF26262C) : Color(argb: 0xFFEDE9F0)
        let inTop = face.map { Color.lerp(inTop0, $0, 0.22) } ?? inTop0
        let inBot = face.map { Color.lerp(inBot0, $0, 0.3) } ?? inBot0
        gc.fill(circ(cx, cy, ri), with: .linearGradient(Gradient(colors: [inTop, inBot]),
                                                       startPoint: CGPoint(x: cx, y: cy - ri), endPoint: CGPoint(x: cx, y: cy + ri)))

        var cg = gc
        cg.clip(to: circ(cx, cy, ri))
        if lv > 0.002 {
            let surface = cy + ri - 2 * ri * lv
            let amp = h * 0.03 * (0.35 + 0.65 * sin(Double.pi * lv)) * (1 + slosh * 1.4)
            let k = 2 * Double.pi / (ri * 1.5)
            let left = cx - ri, right = cx + ri, floorY = cy + ri + 2
            func surfaceY(_ x: Double, _ phase: Double, _ a: Double, _ dy: Double) -> Double { surface + dy + a * sin(k * x + phase) }
            func body(_ phase: Double, _ a: Double, _ dy: Double) -> Path {
                var p = Path()
                p.move(to: CGPoint(x: left, y: floorY))
                for i in 0...40 {
                    let x = left + (right - left) * Double(i) / 40
                    p.addLine(to: CGPoint(x: x, y: surfaceY(x, phase, a, dy)))
                }
                p.addLine(to: CGPoint(x: right, y: floorY))
                p.closeSubpath()
                return p
            }
            // Back wave, paler and out of phase, then the front body of water.
            cg.fill(body(-wave * 0.8 + 2.1, amp * 0.85, -amp * 0.4), with: .color(Color.lerp(liquid, .white, 0.45).opacity(0.7)))
            let front = body(wave, amp, 0)
            cg.fill(front, with: .linearGradient(
                Gradient(colors: [Color.lerp(liquid, .white, 0.3), liquid, Color.lerp(liquid, .black, 0.12)]),
                startPoint: CGPoint(x: cx, y: surface - amp), endPoint: CGPoint(x: cx, y: cy + ri)))
            cg.fill(front, with: .radialGradient(
                Gradient(colors: [Color.white.opacity(0.2), Color.white.opacity(0)]),
                center: CGPoint(x: cx - ri * 0.3, y: cy + ri * 0.35), startRadius: 0, endRadius: ri * 0.7))
            // Light catching the crest.
            var crest = Path()
            for i in 0...40 {
                let x = left + (right - left) * Double(i) / 40
                let pt = CGPoint(x: x, y: surfaceY(x, wave, amp, 0))
                if i == 0 { crest.move(to: pt) } else { crest.addLine(to: pt) }
            }
            cg.stroke(crest, with: .color(Color.white.opacity(0.45)), style: StrokeStyle(lineWidth: h * 0.012, lineCap: .round))

            // Bubbles rising through the water.
            for b in bubbles {
                let br = b[1] * h
                let bottom = cy + ri * 0.88
                let top = surface + amp + br * 1.5
                if top >= bottom { continue }
                let life = (((clock * b[2] + b[3]).truncatingRemainder(dividingBy: 1)) + 1).truncatingRemainder(dividingBy: 1)
                let y = bottom - (bottom - top) * life
                let x = cx + b[0] * ri + sin(life * 2 * Double.pi * 1.5 + b[3] * 6) * h * 0.015
                let a = min(1, min(life * 6, (1 - life) * 6))
                cg.fill(circ(x, y, br), with: .color(Color.white.opacity(0.22 * a)))
                cg.stroke(circ(x, y, br), with: .color(Color.white.opacity(0.6 * a)), lineWidth: h * 0.006)
                cg.fill(circ(x - br * 0.35, y - br * 0.35, br * 0.25), with: .color(Color.white.opacity(0.85 * a)))
            }
        }
        // Darker towards the inner edge, for roundness.
        let edge: Color = dark ? Color.black.opacity(0.3) : Color(argb: 0xFF8A7F90).opacity(0.16)
        cg.fill(circ(cx, cy, ri), with: .radialGradient(
            Gradient(stops: [
                .init(color: edge.opacity(0), location: 0),
                .init(color: edge.opacity(0), location: 0.8),
                .init(color: edge, location: 1),
            ]), center: CGPoint(x: cx, y: cy), startRadius: 0, endRadius: ri))

        gc.stroke(circ(cx, cy, ri + h * 0.004), with: .color(Color.white.opacity(dark ? 0.12 : 0.85)), lineWidth: 1.2)

        // Specular highlights: a soft band at the top-left, a thin reflection at the bottom-right.
        var rg = gc
        rg.translateBy(x: cx, y: cy)
        rg.rotate(by: .degrees(-38))
        rg.translateBy(x: -cx, y: -cy)
        let hcx = cx, hcy = cy - ri * 0.74
        rg.fill(Path(ellipseIn: CGRect(x: hcx - ri * 0.34, y: hcy - ri * 0.1, width: ri * 0.68, height: ri * 0.2)),
                with: .linearGradient(
                    Gradient(colors: [Color.white.opacity(dark ? 0.35 : 0.9), Color.white.opacity(0.08)]),
                    startPoint: CGPoint(x: hcx, y: hcy - ri * 0.11), endPoint: CGPoint(x: hcx, y: hcy + ri * 0.11)))
        gc.stroke(arc(cx, cy, ri * 0.9, start: 18, sweep: 55), with: .color(Color.white.opacity(dark ? 0.12 : 0.4)),
                  style: StrokeStyle(lineWidth: h * 0.016, lineCap: .round))

        // Progress arc with its knob.
        if lv > 0.003 {
            let sweep = min(lv * 360, 359.9)
            let arcColor = liquid.opacity(min(0.85 * glow, 1))
            gc.stroke(arc(cx, cy, ra, start: -90, sweep: sweep), with: .color(arcColor),
                      style: StrokeStyle(lineWidth: h * 0.028, lineCap: .round))
            let a = (-90 + sweep) * Double.pi / 180
            let kx = cx + cos(a) * ra, ky = cy + sin(a) * ra
            gc.fill(circ(kx, ky + h * 0.01, h * 0.05), with: .color(Color.black.opacity(0.15)))
            gc.fill(circ(kx, ky, h * 0.047), with: .color(.white))
            gc.stroke(circ(kx, ky, h * 0.047), with: .color(liquid), lineWidth: h * 0.018)
        }
    }
}

// MARK: - Theme helpers (Android bodyAccentOf / themeFaceOf / shadeOf / liftOf)

/// A palette colour solid enough for liquid: pale accents fall back to the face colour.
private func woBodyAccent(_ p: TimerPalette) -> Color {
    if p.accent.luminance > 0.6, p.solid, let disc = p.disc { return disc }
    return p.accent
}

private func woThemeFace(_ p: TimerPalette) -> Color? { p.solid ? p.disc : nil }

private func woShade(_ c: Color, _ k: Double) -> Color {
    c.luminance < 0.12 ? Color.lerp(c, .white, k * 0.5) : Color.lerp(c, .black, k)
}

private func woLift(_ c: Color, _ k: Double) -> Color { Color.lerp(c, .white, k) }

// MARK: - Drag bookkeeping

private struct WoRotaryTrack {
    var active = false
    var ignored = false
    var last: Double = 0
    var lastT: Int64 = 0
    var lastTickMs: Int64? = nil
}

// MARK: - Per-frame animation

/// Level spring, wave phase, bubble clock and slosh (Android animateFloatAsState + the withFrameNanos loop).
private final class WoAnimator {
    struct Inputs {
        var setup: Bool
        var running: Bool
        var done: Bool
        var target: Double
    }

    struct Frame {
        var level: Double = 0
        var wave: Double = 0
        var slosh: Double = 0
        var clock: Double = 0
        var glow: Double = 1
    }

    private var initialized = false
    private var lastTime: TimeInterval = 0
    private var level = 0.0
    private var vel = 0.0
    private var lastLevel = 0.0
    private var wave = 0.0
    private var clock = 0.0
    private var slosh = 0.0
    private var frame = Frame()

    func advance(to date: Date, _ i: Inputs) -> Frame {
        let now = date.timeIntervalSinceReferenceDate
        if !initialized {
            initialized = true
            level = i.target
            lastLevel = level
            lastTime = now
            frame = Frame(level: level)
        }
        let raw = now - lastTime
        if raw <= 0 { return frame }
        lastTime = now
        let dt = min(max(raw, 0.001), 0.05)

        if i.setup {
            ClassicDialAnimator.spring(&level, &vel, target: i.target, damping: 0.6, stiffness: 240, dt: min(raw, 0.1))
        } else {
            ClassicDialAnimator.spring(&level, &vel, target: i.target, damping: 0.9, stiffness: 60, dt: min(raw, 0.1))
        }
        wave += dt * (i.running ? 3.4 : 2.2)
        clock += dt * (i.running ? 1 : 0.45)
        let v = abs(level - lastLevel) / dt
        slosh = max(slosh * exp(-dt * 1.8), min(v * 0.8, 1.2))
        lastLevel = level

        var glow = 1.0
        if i.done {
            // 520 ms linear ping-pong between 0.4 and 1.4.
            let ph = (now / 0.52).truncatingRemainder(dividingBy: 2)
            let tri = ph < 1 ? ph : 2 - ph
            glow = 0.4 + tri
        }
        frame = Frame(level: level, wave: wave, slosh: slosh, clock: clock, glow: glow)
        return frame
    }
}

// MARK: - Readout (Android TimeReadout / DigitWheel)

private struct WoTimeReadout: View {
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
                WoDigitWheel(value: h, maxValue: 24, width: fontSize * 0.66 * CGFloat(String(h).count), hitHeight: hitHeight,
                             fontSize: fontSize, color: color, enabled: interactive, pad: false,
                             onChange: { onSeconds($0 * 3600 + m * 60 + s) }, onTick: onTick)
                colon(colonWidth)
            }
            WoDigitWheel(value: m, maxValue: 59, width: fieldWidth, hitHeight: hitHeight,
                         fontSize: fontSize, color: color, enabled: interactive, pad: true,
                         onChange: { onSeconds(h * 3600 + $0 * 60 + s) }, onTick: onTick)
            colon(colonWidth)
            WoDigitWheel(value: s, maxValue: 59, width: fieldWidth, hitHeight: hitHeight,
                         fontSize: fontSize, color: color, enabled: interactive, pad: true,
                         onChange: { onSeconds(h * 3600 + m * 60 + $0) }, onTick: onTick)
        }
    }

    private func colon(_ width: CGFloat) -> some View {
        Text(":")
            .font(.system(size: fontSize, weight: .semibold).monospacedDigit())
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .offset(y: -2)
            .frame(width: width)
            .allowsHitTesting(false)
    }
}

private struct WoDigitWheel: View {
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
                    .font(.system(size: fontSize, weight: .semibold).monospacedDigit())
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
