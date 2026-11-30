import SwiftUI

// Time Disc face: port of Android TimeDiscTimerDial / drawTimeDisc / rotaryTimeInput (TimerFacesGauge.kt).
// A raised disc with a coloured sector: set-up shows minutes on a 60-minute face (turn to set), running fills to 100%
// and drains. The time sits in a raised pill, like a label stuck on the dial.

struct TimeDiscTimerFace: View {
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

    @State private var anim = TimeDiscAnimator()
    @State private var track = TimeDiscRotaryTrack()
    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let size = ctx.dialSize
        let setup = ctx.phase == .setup
        let fc = ctx.colors
        let dark = ctx.dark
        // Setting: the sector shows minutes on a 60-minute face. Running: it fills to 100% and drains.
        let target: Double = setup ? Double(min(ctx.seconds, 3600)) / 3600 * 360 : ctx.progress * 360
        let pillColor = Color.lerp(fc.face, .white, fc.face.luminance > 0.5 ? 0.55 : 0.10)

        ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !onScreen || scenePhase != .active)) { timeline in
                let f = anim.advance(to: timeline.date, setup: setup, target: target, phase: ctx.phase)
                // The surrounding light spills past the dial, so the canvas is larger than the layout frame.
                let big = size * 1.4
                Canvas { gc, sz in
                    Self.drawTimeDisc(gc, canvas: sz, dial: size, fc: fc, dark: dark, wedgeDeg: f.wedge, glow: f.glow)
                }
                .frame(width: big, height: big)
                .frame(width: size, height: size)
            }
            .allowsHitTesting(false)

            GaugeFaceReadout(phase: ctx.phase, seconds: ctx.seconds, fontSize: size * 0.105, color: fc.ink,
                             onSeconds: { model.setTotal($0) }, onTick: onTick)
                .padding(.horizontal, size * 0.04)
                .background(Capsule().fill(pillColor))
                .shadow(color: Color.black.opacity(0.25), radius: 4, x: 0, y: 3)
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .gesture(rotaryGesture(size: size), including: setup ? .all : .subviews)
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }

    // MARK: Gesture (Android rotaryTimeInput): 360 degrees of finger travel around the centre = 60 minutes.

    private func rotaryGesture(size: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                let c = CGPoint(x: size / 2, y: size / 2)
                func ang(_ p: CGPoint) -> Double { Double(atan2(p.y - c.y, p.x - c.x)) * 180 / .pi }
                let nowMs = Int64((v.time.timeIntervalSince1970 * 1000).rounded())
                if !track.active {
                    if track.ignored { return }
                    let p = v.startLocation
                    // The time pill keeps its own digit wheels.
                    if abs(p.x - size / 2) < size * 0.24 && abs(p.y - size / 2) < size * 0.1 { track.ignored = true; return }
                    track = TimeDiscRotaryTrack(active: true, ignored: false, last: ang(p), lastT: nowMs, lastTickMs: nil)
                    if v.location == v.startLocation { return }
                }
                let a = ang(v.location)
                let d = ClassicDialAnimator.shortest(a - track.last)
                let dt = Double(nowMs - track.lastT) / 1000
                if d != 0 {
                    let hoursBefore = model.totalSeconds / 3600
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
                track = TimeDiscRotaryTrack()
            }
    }

    // MARK: Drawing (Android drawTimeDisc)

    private static func drawTimeDisc(_ gc: GraphicsContext, canvas: CGSize, dial: CGFloat, fc: FaceColors, dark: Bool, wedgeDeg: Double, glow: Double) {
        typealias K = GaugeFaceKit
        let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
        let h = dial / 2
        let r = h * 0.90
        let acc = fc.accent
        // Surrounding light: ambient halo plus a stronger glow beside the coloured sector.
        let gr = h * 1.22
        let edge = Double(r / gr)
        gc.fill(K.circle(c, gr), with: .radialGradient(
            Gradient(stops: [
                .init(color: acc.opacity(0.18 * glow), location: 0),
                .init(color: acc.opacity(0.18 * glow), location: edge - 0.02),
                .init(color: acc.opacity(0.06 * glow), location: edge + 0.08),
                .init(color: acc.opacity(0), location: 1),
            ]), center: c, startRadius: 0, endRadius: gr))
        if wedgeDeg > 0.5 {
            // Feathered rim light over the coloured sector: widening, fading strokes with round ends, so no hard edges.
            for k in 1...7 {
                let rr = r + h * 0.012 * CGFloat(k)
                gc.stroke(K.arc(c, rr, -90, wedgeDeg), with: .color(acc.opacity(0.11 * glow * (1.25 - Double(k) * 0.15))),
                          style: StrokeStyle(lineWidth: h * 0.03 * CGFloat(k), lineCap: .round))
            }
        }
        // Soft body shadow: stacked layers rather than one hard offset disc.
        for k in 1...6 {
            gc.fill(K.circle(CGPoint(x: c.x, y: c.y + h * 0.01 + CGFloat(k) * h * 0.008), r + CGFloat(k) * h * 0.006),
                    with: .color(Color.black.opacity(dark ? 0.07 : 0.03)))
        }
        // Rim: bevelled ring lit from the top-left.
        let face = fc.face
        let hi = Color.lerp(face, .white, 0.6)
        let lo = Color.lerp(face, .black, 0.18)
        gc.fill(K.circle(c, r), with: .linearGradient(
            Gradient(colors: [hi, face, lo]),
            startPoint: CGPoint(x: c.x - r, y: c.y - r), endPoint: CGPoint(x: c.x + r, y: c.y + r)))
        let fr = r * 0.935
        gc.fill(K.circle(c, fr), with: .linearGradient(
            Gradient(colors: [lo, face, Color.lerp(face, .white, 0.25)]),
            startPoint: CGPoint(x: c.x - fr, y: c.y - fr), endPoint: CGPoint(x: c.x + fr, y: c.y + fr)))
        gc.fill(K.circle(c, fr * 0.975), with: .color(face))
        // Coloured sector, lifted slightly off the face.
        if wedgeDeg > 0.5 {
            let wr = fr * 0.975
            let sc = CGPoint(x: c.x + h * 0.008, y: c.y + h * 0.014)
            gc.fill(K.wedge(sc, wr, -90, wedgeDeg), with: .color(Color.black.opacity(0.16)))
            gc.fill(K.wedge(c, wr, -90, wedgeDeg), with: .radialGradient(
                Gradient(colors: [Color.lerp(acc, .white, 0.12), acc, Color.lerp(acc, .black, 0.06)]),
                center: c, startRadius: 0, endRadius: wr))
            // Light along the leading edge (12 o'clock) and shade along the trailing edge.
            K.line(gc, c, K.polar(c, wr, -90), .color(Color.white.opacity(0.35)), 1.2)
            K.line(gc, c, K.polar(c, wr, -90 + wedgeDeg), .color(Color.black.opacity(0.12)), 1.2)
        }
        // Inner shading near the rim for depth.
        gc.fill(K.circle(c, fr), with: .radialGradient(
            Gradient(stops: [
                .init(color: Color.black.opacity(0), location: 0),
                .init(color: Color.black.opacity(0), location: 0.9),
                .init(color: Color.black.opacity(0.08), location: 1),
            ]), center: c, startRadius: 0, endRadius: fr))
    }
}

// MARK: - Bookkeeping and animation

private struct TimeDiscRotaryTrack {
    var active = false
    var ignored = false
    var last: Double = 0
    var lastT: Int64 = 0
    var lastTickMs: Int64? = nil
}

/// Wedge spring (animateFloatAsState) and glow pulse.
private final class TimeDiscAnimator {
    struct Frame { var wedge: Double; var glow: Double }

    private var initialized = false
    private var lastTime: TimeInterval = 0
    private var wedge: Double = 0
    private var vel: Double = 0
    private let glowClock = GaugeFaceGlowClock()

    func advance(to date: Date, setup: Bool, target: Double, phase: TimerPhase) -> Frame {
        let now = date.timeIntervalSinceReferenceDate
        if !initialized {
            initialized = true
            wedge = target
            lastTime = now
        }
        let dt = min(max(now - lastTime, 0), 0.1)
        lastTime = now
        if setup {
            ClassicDialAnimator.spring(&wedge, &vel, target: target, damping: 0.8, stiffness: 500, dt: dt)
        } else {
            ClassicDialAnimator.spring(&wedge, &vel, target: target, damping: 0.85, stiffness: 160, dt: dt)
        }
        return Frame(wedge: wedge, glow: glowClock.glow(at: date, phase: phase))
    }
}
