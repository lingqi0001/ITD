import SwiftUI

// Classic face: exact port of Android TimerDial / drawJelly / drawFaceRim / drawDial / TimeReadout / DigitWheel
// (TimerScreen.kt). The ring is a track you press and turn; while running it shows the time left as an arc.

struct ClassicTimerFace: View {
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

    @State private var anim = ClassicDialAnimator()
    @State private var dragging = false
    @State private var track = ClassicDragTrack()
    /// The per-frame timeline only runs while the dial is on screen and the app is active.
    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase

    private static let slate = Color(argb: 0xFF3C4A60)

    var body: some View {
        let size = ctx.dialSize
        let setup = ctx.phase == .setup
        let palette = ctx.palette
        let dark = ctx.dark
        let textColor: Color = palette.solid ? (palette.text ?? (dark ? .white : Self.slate)) : (dark ? .white : Self.slate)
        // The ring and knob sit on the page, not on the face. If the accent would vanish against the page,
        // draw them in the face colour instead.
        let pageL = ctx.pageColor.luminance
        let ringColor: Color = {
            if abs(palette.accent.luminance - pageL) >= 0.3 { return palette.accent }
            if palette.solid, let disc = palette.disc, abs(disc.luminance - pageL) >= 0.3 { return disc }
            return pageL > 0.5 ? Self.slate : .white
        }()
        let glow: [Color] = palette.glow.map { dark && !palette.solid ? Color.lerp($0, .black, 0.25) : $0 }

        // Capped at 60 fps (the blurred face is expensive on 120 Hz screens) and paused off screen.
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !onScreen || scenePhase != .active)) { timeline in
            let f = anim.advance(to: timeline.date, ClassicDialAnimator.Inputs(
                setup: setup, restAngle: model.restAngle, dragging: dragging, coarse: model.coarse,
                runGeneration: ctx.runGeneration, restartedFromDone: ctx.restartedFromDone,
                configuredSeconds: ctx.configuredSeconds, remainingMs: ctx.remainingMs,
                active: ctx.animated && !setup, progress: ctx.progress
            ))
            let speed = model.speed
            ZStack {
                faceLayer(size: size, t1: f.t1, t2: f.t2, glow: glow)
                Canvas { gc, sz in
                    Self.drawFaceRim(gc, size: sz, dark: dark, solid: palette.solid)
                    Self.drawDial(gc, size: sz, accent: palette.accent, ring: ringColor, base: textColor, solid: palette.solid,
                                  hand: setup ? f.hand : min(max(f.hand, 0), 360), lag: f.lag, speed: speed,
                                  coarseMix: f.coarseMix, setup: setup, dragging: dragging)
                }
                .frame(width: size, height: size)
                readout(size: size, textColor: textColor, setup: setup)
            }
            .frame(width: size, height: size)
            // Dial, ring, glow and digits are one soft body: it breathes, squashes and drifts like a jellyfish bell.
            .scaleEffect(x: f.scaleX, y: f.scaleY)
            .rotationEffect(.degrees(f.rotation))
            .offset(x: CGFloat(f.translateX) * size, y: CGFloat(f.translateY) * size)
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .gesture(dialGesture(size: size), including: setup ? .all : .subviews)
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }

    // MARK: - Layers

    /// The face, inset so the ring track sits outside it, with the blurred inner light.
    @ViewBuilder
    private func faceLayer(size: CGFloat, t1: Double, t2: Double, glow: [Color]) -> some View {
        let palette = ctx.palette
        let dark = ctx.dark
        let faceD = size * 0.9
        ZStack {
            if !palette.solid {
                Circle().fill(.ultraThinMaterial).frame(width: faceD, height: faceD)
            }
            Canvas { gc, sz in
                let c = CGPoint(x: sz.width / 2, y: sz.height / 2)
                let rr = min(sz.width, sz.height) / 2 * 0.9
                if palette.solid {
                    let disc = palette.disc ?? .black
                    gc.fill(Self.circle(c, rr), with: .radialGradient(
                        Gradient(colors: [Color.lerp(disc, .white, 0.06), disc]), center: c, startRadius: 0, endRadius: rr))
                    if let rim = palette.rim {
                        gc.stroke(Self.circle(c, rr - rr * 0.025), with: .color(rim), lineWidth: rr * 0.05)
                    }
                } else {
                    if !dark {
                        let hc = CGPoint(x: c.x, y: c.y + rr * 0.05)
                        let haloColor = Color(argb: 0xFF8EA6D6)
                        gc.fill(Self.circle(hc, rr * 1.12), with: .radialGradient(
                            Gradient(stops: [
                                .init(color: haloColor.opacity(0.10), location: 0),
                                .init(color: haloColor.opacity(0.10), location: 0.80),
                                .init(color: haloColor.opacity(0), location: 1),
                            ]), center: hc, startRadius: 0, endRadius: rr * 1.12))
                    }
                    if dark {
                        gc.fill(Self.circle(c, rr), with: .radialGradient(
                            Gradient(colors: [Color(argb: 0xFF1C2C66).opacity(0.55), Color(argb: 0xFF0B1233).opacity(0.62)]),
                            center: c, startRadius: 0, endRadius: rr))
                    } else {
                        gc.fill(Self.circle(c, rr), with: .linearGradient(
                            Gradient(colors: [Color.white.opacity(0.38), Color.white.opacity(0.12)]),
                            startPoint: CGPoint(x: c.x - rr, y: c.y - rr), endPoint: CGPoint(x: c.x + rr, y: c.y + rr)))
                    }
                }
            }
            .frame(width: size, height: size)
            // Inner light: drifting lobes and an undulating bell ring in the palette's colours, blurred.
            let k: Double = palette.solid ? 0.12 : (dark ? 1.15 : 1)
            let jellyD = faceD - size * 0.05
            Canvas { gc, sz in
                Self.drawJelly(gc, size: sz, t1: t1, t2: t2, tint: glow, k: k)
            }
            .frame(width: jellyD, height: jellyD)
            .blur(radius: min(15.5, size * 0.045))
            .clipShape(Circle())
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }

    /// Centre readout: the rolling h:mm:ss wheels, or "Time's Up".
    @ViewBuilder
    private func readout(size: CGFloat, textColor: Color, setup: Bool) -> some View {
        if ctx.phase == .done {
            Text("Time's Up")
                .font(.system(size: size * 0.105, weight: .light))
                .foregroundStyle(textColor)
                .lineLimit(1)
                .fixedSize()
                .allowsHitTesting(false)
        } else {
            ClassicTimeReadout(
                seconds: ctx.seconds,
                interactive: setup,
                hitHeight: size * 0.58,
                fontSize: size * 0.125,
                color: textColor,
                showHours: setup || ctx.seconds >= 3600,
                onSeconds: { model.setTotal($0) },
                onTick: { onTick(false) }
            )
        }
    }

    // MARK: - Gesture

    private func dialGesture(size: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                let c = CGPoint(x: size / 2, y: size / 2)
                func ang(_ p: CGPoint) -> Double { atan2(Double(p.y - c.y), Double(p.x - c.x)) * 180 / .pi + 90 }
                let nowMs = Int64((v.time.timeIntervalSince1970 * 1000).rounded())
                if !track.active {
                    if track.ignored { return }
                    let p = v.startLocation
                    // The centre belongs to the digit wheels.
                    if abs(p.x - c.x) < size * 0.33 && abs(p.y - c.y) < size * 0.31 { track.ignored = true; return }
                    let a = ang(p)
                    track = ClassicDragTrack(active: true, ignored: false, last: a, lastT: nowMs, lastTickMs: nil)
                    dragging = true
                    // Pressing the ring away from the knob sets the value to where the finger is.
                    if abs(ClassicDialAnimator.shortest(a - model.restAngle)) > 12 { model.seek(toAngle: a) }
                    anim.beginDrag(fingerAngle: a)
                    if v.location == v.startLocation { return }
                }
                let a = ang(v.location)
                let d = ClassicDialAnimator.shortest(a - track.last)
                let dt = Double(nowMs - track.lastT) / 1000
                if d != 0 {
                    let hoursBefore = model.totalSeconds / 3600
                    let crossed = model.rotate(deltaDeg: d, dtSec: dt, nowMs: nowMs)
                    // Keep rapid ticks responsive while avoiding duplicate pulses in one frame.
                    if crossed, track.lastTickMs.map({ nowMs - $0 >= 12 }) ?? true {
                        onTick(model.coarse && model.totalSeconds / 3600 != hoursBefore)
                        track.lastTickMs = nowMs
                    }
                    track.last = a
                    track.lastT = nowMs
                }
                anim.snapHand(fingerAngle: a)
            }
            .onEnded { _ in
                if track.active {
                    dragging = false
                    model.release()
                }
                track = ClassicDragTrack()
            }
    }

    // MARK: - Drawing

    fileprivate static func circle(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }

    /// Compose drawArc: degrees, 0 = 3 o'clock, positive = clockwise on screen.
    fileprivate static func arc(_ c: CGPoint, _ r: CGFloat, start: Double, sweep: Double) -> Path {
        var p = Path()
        p.addArc(center: c, radius: r, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
        return p
    }

    private static func drawJelly(_ gc: GraphicsContext, size: CGSize, t1: Double, t2: Double, tint: [Color], k: Double) {
        guard tint.count >= 2 else { return }
        let tau = 2 * Double.pi
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let r = Double(min(size.width, size.height)) / 2
        let a1 = t1 * tau
        let a2 = t2 * tau
        // Four lobes drift on their own slow paths (integer harmonics, so the loop is seamless).
        for i in 0..<4 {
            let ph = Double(i) * tau / 4
            let side: Double = i % 2 == 0 ? -1 : 1
            let ang = a1 * (i % 2 == 0 ? 1 : -1) + ph
            let rr = r * (0.26 + 0.12 * sin(a2 + ph))
            let p = CGPoint(x: Double(c.x) + side * r * 0.22 + cos(ang) * rr, y: Double(c.y) + sin(ang) * rr * 0.9)
            let br = r * (0.50 + 0.08 * sin(a1 * 2 + ph))
            let col = tint[i % tint.count]
            gc.fill(circle(p, br), with: .radialGradient(
                Gradient(colors: [col.opacity(min(0.28 * k, 1)), col.opacity(0)]), center: p, startRadius: 0, endRadius: br))
        }
        // Bell margin that breathes and ripples.
        let sweep = GraphicsContext.Shading.conicGradient(
            Gradient(colors: [tint[0], tint[1], tint[0], tint[1], tint[0]]), center: c, angle: .zero)
        func ring(_ rk: Double, _ amp: Double, _ lobes: Double, _ phase: Double, _ width: Double, _ alpha: Double) {
            var path = Path()
            let breathe = 1 + 0.02 * sin(a1)
            for j in 0...200 {
                let th = Double(j) / 200 * tau
                let rad = r * rk * breathe * (1 + amp * sin(lobes * th + phase) + amp * 0.55 * sin((lobes + 2) * th - phase))
                let pt = CGPoint(x: Double(c.x) + cos(th) * rad, y: Double(c.y) + sin(th) * rad)
                if j == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            path.closeSubpath()
            var g = gc
            g.opacity = min(alpha * k, 1)
            g.stroke(path, with: sweep, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        ring(0.80, 0.045, 3, a1, r * 0.14, 0.34)
        ring(0.68, 0.060, 4, -a2 + 1, r * 0.10, 0.24)
    }

    /// Thin bright rim and a faint crescent on the face (the face radius is 90% of the dial).
    private static func drawFaceRim(_ gc: GraphicsContext, size: CGSize, dark: Bool, solid: Bool) {
        if solid { return }   // flat faces stay flat: no gloss
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let rb = min(size.width, size.height) / 2 * 0.90
        let hi: Double = dark ? 0.5 : 1
        let w = Color.white
        gc.stroke(circle(c, rb - 1), with: .conicGradient(Gradient(stops: [
            .init(color: w.opacity(0.10 * hi), location: 0.00),
            .init(color: w.opacity(0.08 * hi), location: 0.45),
            .init(color: w.opacity(0.70 * hi), location: 0.62),
            .init(color: w.opacity(0.70 * hi), location: 0.72),
            .init(color: w.opacity(0.12 * hi), location: 0.90),
            .init(color: w.opacity(0.10 * hi), location: 1.00),
        ]), center: c, angle: .zero), lineWidth: 1.6)
        gc.stroke(arc(c, rb * 0.91, start: 204, sweep: 50),
                  with: .linearGradient(Gradient(colors: [w.opacity(0.70 * hi), w.opacity(0.04)]),
                                        startPoint: CGPoint(x: c.x - rb, y: c.y - rb), endPoint: c),
                  style: StrokeStyle(lineWidth: rb * 0.032, lineCap: .round))
    }

    private static func drawDial(
        _ gc: GraphicsContext, size: CGSize,
        accent: Color, ring: Color, base: Color, solid: Bool,
        hand: Double, lag: Double, speed: Double, coarseMix: Double, setup: Bool, dragging: Bool
    ) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let r = Double(min(size.width, size.height)) / 2
        let rb = r * 0.90                       // face radius
        let ringR = r * 0.955                   // outer ring track
        let ringW = r * 0.040
        let tickOuter = rb * 0.935

        // Outer ring: a track with the value (or the time left) as a coloured arc ending at the knob.
        gc.stroke(circle(c, ringR), with: .color(base.opacity(0.10)), lineWidth: ringW)
        let sweepDeg = setup ? ((hand.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360) : hand
        if sweepDeg > 0.4 {
            let end = min(max(sweepDeg / 360, 0.02), 1)
            gc.stroke(arc(c, ringR, start: -90, sweep: min(sweepDeg, 359.8)),
                      with: .conicGradient(Gradient(stops: [
                          .init(color: ring.opacity(0.40), location: 0),
                          .init(color: ring, location: end),
                      ]), center: c, angle: .degrees(-90)),
                      style: StrokeStyle(lineWidth: ringW, lineCap: .butt))
        }

        let remainingDeg = sweepDeg
        func ticks(_ count: Int, _ majorEvery: Int, _ alpha: Double, _ stair: Double) {
            if alpha <= 0.01 { return }
            let span = min(max(24 + min(speed, 900) * 0.14, 24), 130)
            let sign: Double = ClassicDialAnimator.shortest(hand - lag) >= 0 ? 1 : -1
            for i in 0..<count {
                let deg = Double(i) * 360 / Double(count)
                let major = i % majorEvery == 0
                let quarter = i % (count / 4) == 0
                var t = 0.0
                if setup {
                    let behind = sign * ClassicDialAnimator.shortest(hand - deg)
                    if behind >= 0 && behind <= span { t = 1 - behind / span }
                }
                let tq = t > 0 ? ceil(t * 6) / 6 : 0
                let tt = t + (tq - t) * stair                        // stepped "signal bars" in the fine gear
                let baseLen = quarter ? rb * 0.115 : (major ? rb * 0.085 : rb * 0.048)
                let len = baseLen + tt * rb * 0.06
                let w = (quarter ? 3.0 : (major ? 2.4 : 1.4)) + tt * 1.2
                let elapsedFade = (!setup && deg > remainingDeg + 0.5) ? 0.22 : 1
                let col: Color = tt > 0.02
                    ? accent.opacity((0.35 + 0.65 * tt) * alpha)
                    : base.opacity((quarter ? 0.70 : (major ? 0.55 : 0.30)) * alpha * elapsedFade)
                let rad = (deg - 90) * .pi / 180
                let outer = CGPoint(x: Double(c.x) + cos(rad) * tickOuter, y: Double(c.y) + sin(rad) * tickOuter)
                let inner = CGPoint(x: Double(c.x) + cos(rad) * (tickOuter - len), y: Double(c.y) + sin(rad) * (tickOuter - len))
                var line = Path()
                line.move(to: inner)
                line.addLine(to: outer)
                gc.stroke(line, with: .color(col), style: StrokeStyle(lineWidth: w, lineCap: .round))
            }
        }
        ticks(60, 5, 1 - coarseMix, 1 - coarseMix)
        ticks(16, 4, coarseMix, 0)

        // Knob on the ring: white centre, accent rim.
        let rad = (hand - 90) * .pi / 180
        let knob = CGPoint(x: Double(c.x) + cos(rad) * ringR, y: Double(c.y) + sin(rad) * ringR)
        let kr = ringW * (dragging ? 1.55 : 1.3)
        if !solid {
            gc.fill(circle(CGPoint(x: knob.x, y: knob.y + kr * 0.2), kr * 1.15), with: .color(Color.black.opacity(0.18)))
        }
        gc.fill(circle(knob, kr), with: .color(ring))
        gc.fill(circle(knob, kr * 0.52), with: .color(.white))
    }
}

// MARK: - Drag bookkeeping

private struct ClassicDragTrack {
    var active = false
    var ignored = false
    var last: Double = 0
    var lastT: Int64 = 0
    var lastTickMs: Int64? = nil
}

// MARK: - Per-frame animation (Compose Animatable / animate*AsState equivalents)

/// Holds the springs and clocks of the classic dial. Stepped from the TimelineView each frame; not observed.
final class ClassicDialAnimator {
    struct Inputs {
        var setup: Bool
        var restAngle: Double
        var dragging: Bool
        var coarse: Bool
        var runGeneration: Int
        var restartedFromDone: Bool
        var configuredSeconds: Int
        var remainingMs: Int64
        var active: Bool
        var progress: Double
    }

    struct Frame {
        var hand: Double
        var lag: Double
        var coarseMix: Double
        var t1: Double
        var t2: Double
        var scaleX: Double = 1
        var scaleY: Double = 1
        var rotation: Double = 0
        /// Fractions of the dial size.
        var translateX: Double = 0
        var translateY: Double = 0
    }

    private struct RunKey: Equatable { var generation: Int; var setup: Bool }

    private var initialized = false
    private var lastTime: TimeInterval = 0
    private(set) var hand: Double = 0
    private var handVel: Double = 0
    private var lag: Double = 0
    private var dragSpringTarget: Double?
    private var coarseMix: Double = 0
    private var coarseVel: Double = 0
    private var key: RunKey?
    private var startAngle: Double = 0
    private var startTransition: Double = 1
    private var transitionMs: Double = 1000
    private var amp: Double = 0
    private var ampFrom: Double = 0
    private var ampTarget: Double = 0
    private var ampStart: TimeInterval = 0
    private var ampDuration: TimeInterval = 0.6
    private var clockSec: Double = 1.6

    static func shortest(_ delta: Double) -> Double {
        ((delta.truncatingRemainder(dividingBy: 360) + 540).truncatingRemainder(dividingBy: 360)) - 180
    }

    func beginDrag(fingerAngle a: Double) {
        dragSpringTarget = hand + Self.shortest(a - hand)
    }

    func snapHand(fingerAngle a: Double) {
        dragSpringTarget = nil
        hand += Self.shortest(a - hand)
        handVel = 0
    }

    func advance(to date: Date, _ i: Inputs) -> Frame {
        let now = date.timeIntervalSinceReferenceDate
        if !initialized {
            initialized = true
            hand = i.restAngle
            lag = hand
            lastTime = now
            coarseMix = i.coarse ? 1 : 0
            // animate*AsState starts at its first target.
            amp = i.active ? 1 : 0
            ampFrom = amp
            ampTarget = amp
        }
        let dt = min(max(now - lastTime, 0), 0.1)
        lastTime = now

        // Retract the selection, then reveal the live ring (remember(runGeneration, setup) in Compose).
        let k = RunKey(generation: i.runGeneration, setup: i.setup)
        if k != key {
            key = k
            let norm = ((hand.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
            startAngle = (!i.setup && i.restartedFromDone) ? 0 : norm
            transitionMs = Double(min(max(i.configuredSeconds * 250, 1), 1000))
            let elapsedAtEntry = Double(max(Int64(i.configuredSeconds) * 1000 - i.remainingMs, 0))
            startTransition = (i.setup || elapsedAtEntry >= transitionMs) ? 1 : elapsedAtEntry / transitionMs
        }
        if startTransition < 1 {
            startTransition = min(1, startTransition + dt * 1000 / transitionMs)
        }

        // Knob: under the finger while dragging, springs to its resting angle otherwise.
        if i.setup {
            if i.dragging {
                if let target = dragSpringTarget {
                    Self.spring(&hand, &handVel, target: target, damping: 0.8, stiffness: 1600, dt: dt)
                }
            } else {
                let target = hand + Self.shortest(i.restAngle - hand)
                Self.spring(&hand, &handVel, target: target, damping: 0.82, stiffness: 380, dt: dt)
            }
        }
        let d = Self.shortest(hand - lag)
        if abs(d) > 0.05 { lag += d * 0.14 }

        Self.spring(&coarseMix, &coarseVel, target: i.coarse ? 1 : 0, damping: 0.8, stiffness: 260, dt: dt)

        // Amplitude of the jelly motion eases in after a short pause, and back out on stop.
        let ampGoal: Double = i.active ? 1 : 0
        if ampGoal != ampTarget {
            ampFrom = amp
            ampTarget = ampGoal
            ampStart = now + (i.active ? 0.45 : 0)
            ampDuration = i.active ? 1.3 : 0.6
        }
        if amp != ampTarget {
            if now >= ampStart {
                let p = min((now - ampStart) / ampDuration, 1)
                amp = ampFrom + (ampTarget - ampFrom) * Self.fastOutSlowIn(p)
                if p >= 1 { amp = ampTarget }
            }
        }
        clockSec += dt * amp

        let displayedHand: Double
        if i.setup { displayedHand = hand }
        else if startTransition < 0.4 { displayedHand = startAngle * (1 - startTransition / 0.4) }
        else { displayedHand = i.progress * 360 * ((startTransition - 0.4) / 0.6) }

        let t1 = (clockSec / 9).truncatingRemainder(dividingBy: 1)
        let t2 = (clockSec / 14).truncatingRemainder(dividingBy: 1)
        var f = Frame(hand: displayedHand, lag: lag, coarseMix: min(max(coarseMix, -0.2), 1.2), t1: t1, t2: t2)
        if amp > 0 {
            let tau = 2 * Double.pi
            let a1 = t1 * tau, a2 = t2 * tau
            let squash = 0.040 * sin(a1) * amp
            let breathe = 0.016 * sin(2 * a1 + 1) * amp
            f.scaleX = 1 + squash + breathe
            f.scaleY = 1 - squash + breathe
            f.rotation = 5 * sin(a2) * amp
            f.translateX = 0.012 * sin(a2 + 0.6) * amp
            f.translateY = 0.016 * sin(a1 + 2) * amp
        }
        return f
    }

    /// Damped spring with Compose semantics (unit mass, dampingRatio, stiffness).
    static func spring(_ x: inout Double, _ v: inout Double, target: Double, damping: Double, stiffness: Double, dt: Double) {
        var remaining = dt
        let w = stiffness.squareRoot()
        while remaining > 0 {
            let h = min(remaining, 1.0 / 240)
            let a = -stiffness * (x - target) - 2 * damping * w * v
            v += a * h
            x += v * h
            remaining -= h
        }
        if abs(x - target) < 0.0005 && abs(v) < 0.005 { x = target; v = 0 }
    }

    /// Material FastOutSlowInEasing, cubic-bezier(0.4, 0, 0.2, 1).
    static func fastOutSlowIn(_ p: Double) -> Double {
        cubicBezier(p, 0.4, 0, 0.2, 1)
    }

    static func cubicBezier(_ x: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        func bx(_ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * x1 + 3 * (1 - t) * t * t * x2 + t * t * t }
        func by(_ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * y1 + 3 * (1 - t) * t * t * y2 + t * t * t }
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<24 {
            t = (lo + hi) / 2
            if bx(t) < x { lo = t } else { hi = t }
        }
        return by(t)
    }
}

// MARK: - Readout (Android TimeReadout / DigitWheel)

/// h:mm:ss (or mm:ss) on one line; each field rolls like an iOS picker when dragged vertically.
private struct ClassicTimeReadout: View {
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
                ClassicDigitWheel(value: h, maxValue: 24, width: fontSize * 0.66 * CGFloat(String(h).count), hitHeight: hitHeight,
                                  fontSize: fontSize, color: color, enabled: interactive, pad: false,
                                  onChange: { onSeconds($0 * 3600 + m * 60 + s) }, onTick: onTick)
                colon(colonWidth)
            }
            ClassicDigitWheel(value: m, maxValue: 59, width: fieldWidth, hitHeight: hitHeight,
                              fontSize: fontSize, color: color, enabled: interactive, pad: true,
                              onChange: { onSeconds(h * 3600 + $0 * 60 + s) }, onTick: onTick)
            colon(colonWidth)
            ClassicDigitWheel(value: s, maxValue: 59, width: fieldWidth, hitHeight: hitHeight,
                              fontSize: fontSize, color: color, enabled: interactive, pad: true,
                              onChange: { onSeconds(h * 3600 + m * 60 + $0) }, onTick: onTick)
        }
    }

    private func colon(_ width: CGFloat) -> some View {
        Text(":")
            .font(.system(size: fontSize, weight: .light).monospacedDigit())
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .offset(y: -2)
            .frame(width: width)
            .allowsHitTesting(false)
    }
}

/// One rolling field. The finger moves a continuous position clamped to 0...max; neighbouring digits slide through
/// with a fade (hidden at rest, revealed while touched); release flings and snaps.
private struct ClassicDigitWheel: View {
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
    /// The value last pushed to (or read from) the model; `value` itself is stale inside long-running closures.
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
                    .font(.system(size: fontSize, weight: .light).monospacedDigit())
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

#Preview("Classic") {
    let model = TimerDialModel(initialSeconds: 25 * 60)
    return ClassicTimerFace(
        ctx: TimerFaceContext(dialSize: 320, availableWidth: 360, phase: .setup, progress: 1, runGeneration: 0,
                              restartedFromDone: false, remainingMs: 0, configuredSeconds: 1500, animated: true,
                              seconds: model.totalSeconds, palette: TimerPalettes.all[0], pageColor: .white, dark: false),
        model: model, onPrimary: {}, onTick: { _ in }
    )
}

#Preview("Classic · Glass running") {
    ClassicTimerFace(
        ctx: TimerFaceContext(dialSize: 320, availableWidth: 360, phase: .running, progress: 0.6, runGeneration: 1,
                              restartedFromDone: false, remainingMs: 900_000, configuredSeconds: 1500, animated: true,
                              seconds: 900, palette: TimerPalettes.palette(id: "apple"), pageColor: .white, dark: false),
        model: TimerDialModel(initialSeconds: 1500), onPrimary: {}, onTick: { _ in }
    )
}
