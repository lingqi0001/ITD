import SwiftUI

// Kitchen Knob face: port of Android KnobTimerDial / drawKnobFace / FaceReadout (TimerFaces.kt).
// A bevelled kitchen-timer dial: turn the grip to set the time; while running the knob winds back towards 0.

struct KnobTimerFace: View {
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

    @State private var anim = KnobDialAnimator()
    @State private var dragging = false
    @State private var track = KnobDragTrack()
    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let dialSize = ctx.dialSize
        let faceSize = dialSize * 0.86
        let setup = ctx.phase == .setup
        let colors = ctx.colors
        let dark = ctx.dark
        VStack(spacing: dialSize * 0.04) {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !onScreen || scenePhase != .active)) { timeline in
                let f = anim.advance(to: timeline.date, KnobDialAnimator.Inputs(
                    setup: setup, phase: ctx.phase, restAngle: model.restAngle, dragging: dragging, progress: ctx.progress
                ))
                let canvasSize = faceSize * 1.16
                Canvas { gc, sz in
                    knobDrawFace(gc, canvas: sz, dial: faceSize, colors: colors, dark: dark, angle: f.angle, press: f.press)
                }
                .frame(width: canvasSize, height: canvasSize)
                .frame(width: faceSize, height: faceSize)
                .rotationEffect(.degrees(f.ring))
            }
            .frame(width: faceSize, height: faceSize)
            .contentShape(Rectangle())
            .gesture(dialGesture(size: faceSize), including: setup ? .all : .subviews)

            KnobFaceReadout(
                phase: ctx.phase, seconds: ctx.seconds, fontSize: dialSize * 0.10,
                color: Color.primary, model: model, onTick: onTick
            )
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }

    // MARK: - Gesture

    private func dialGesture(size: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                let c = CGPoint(x: size / 2, y: size / 2)
                func ang(_ p: CGPoint) -> Double { atan2(Double(p.y - c.y), Double(p.x - c.x)) * 180 / .pi + 90 }
                let nowMs = Int64((v.time.timeIntervalSince1970 * 1000).rounded())
                if !track.active {
                    track = KnobDragTrack(active: true, last: ang(v.startLocation), lastT: nowMs, lastTickMs: nil)
                    dragging = true
                }
                let a = ang(v.location)
                let d = KnobDialAnimator.shortest(a - track.last)
                let dt = Double(nowMs - track.lastT) / 1000
                if d != 0 {
                    let hoursBefore = model.totalSeconds / 3600
                    let crossed = model.rotate(deltaDeg: d, dtSec: dt, nowMs: nowMs)
                    if crossed, track.lastTickMs.map({ nowMs - $0 >= 12 }) ?? true {
                        onTick(model.coarse && model.totalSeconds / 3600 != hoursBefore)
                        track.lastTickMs = nowMs
                    }
                    anim.addDelta(d)
                    track.last = a
                    track.lastT = nowMs
                }
            }
            .onEnded { _ in
                if track.active {
                    dragging = false
                    model.release()
                }
                track = KnobDragTrack()
            }
    }
}

private struct KnobDragTrack {
    var active = false
    var last: Double = 0
    var lastT: Int64 = 0
    var lastTickMs: Int64? = nil
}

// MARK: - Animation (Animatable / animateFloatAsState equivalents)

private final class KnobDialAnimator {
    struct Inputs {
        var setup: Bool
        var phase: TimerPhase
        var restAngle: Double
        var dragging: Bool
        var progress: Double
    }

    struct Frame {
        var angle: Double
        var press: Double
        var ring: Double
    }

    private struct Key: Equatable {
        var restAngle: Double
        var dragging: Bool
        var setup: Bool
        var phase: TimerPhase
    }

    private var initialized = false
    private var lastTime: TimeInterval = 0
    private var hand: Double = 0
    private var vel: Double = 0
    private var animating = false
    private var restTarget: Double = 0
    private var key: Key?
    private var lastShown: Double = 0
    private var press: Double = 0
    private var pressVel: Double = 0
    private var ring: Double = 0
    private var ringVel: Double = 0
    private var ringStart: TimeInterval?
    private var ringSpring = false
    private var lastPhase: TimerPhase?

    static func shortest(_ delta: Double) -> Double {
        ((delta.truncatingRemainder(dividingBy: 360) + 540).truncatingRemainder(dividingBy: 360)) - 180
    }

    /// hand.snapTo(hand.value + d) while the finger turns the grip.
    func addDelta(_ d: Double) {
        hand += d
        vel = 0
    }

    func advance(to date: Date, _ i: Inputs) -> Frame {
        let now = date.timeIntervalSinceReferenceDate
        if !initialized {
            initialized = true
            hand = i.restAngle
            lastShown = hand
            lastTime = now
        }
        let dt = min(max(now - lastTime, 0), 0.1)
        lastTime = now

        let k = Key(restAngle: i.restAngle, dragging: i.dragging, setup: i.setup, phase: i.phase)
        if k != key {
            key = k
            // Remember what was on screen so an animation never starts from a stale angle.
            if !i.dragging && !animating && abs(hand - lastShown) > 0.01 { hand = lastShown; vel = 0 }
            if i.setup && !i.dragging {
                restTarget = hand + Self.shortest(i.restAngle - hand)
                animating = true
            } else if i.phase == .done {
                animating = true
            } else if !i.setup {
                animating = true
            } else {
                animating = false
            }
        }

        if animating {
            if i.setup && !i.dragging {
                ClassicDialAnimator.spring(&hand, &vel, target: restTarget, damping: 0.72, stiffness: 300, dt: dt)
                if hand == restTarget && vel == 0 { animating = false }
            } else if i.phase == .done {
                ClassicDialAnimator.spring(&hand, &vel, target: 0, damping: 0.35, stiffness: 260, dt: dt)
                if hand == 0 && vel == 0 { animating = false }
            } else if !i.setup {
                // Ease from wherever the knob is onto the live angle, then follow it every frame.
                let target = i.progress * 360
                ClassicDialAnimator.spring(&hand, &vel, target: target, damping: 0.8, stiffness: 220, dt: dt)
                if hand == target && vel == 0 { animating = false }
            } else {
                animating = false
            }
        }

        let runAngle = i.progress * 360
        let following = !i.setup && i.phase != .done && !animating
        let shown = following ? runAngle : hand
        lastShown = shown

        ClassicDialAnimator.spring(&press, &pressVel, target: i.dragging ? 1 : 0, damping: 0.6, stiffness: 500, dt: dt)

        // A little rattle when the bell rings: six 55 ms swings of +-3 degrees, then a springy settle.
        if i.phase != lastPhase {
            lastPhase = i.phase
            if i.phase == .done { ringStart = now; ringSpring = false }
            else { ringStart = nil; ringSpring = false; ring = 0; ringVel = 0 }
        }
        if let start = ringStart {
            let t = now - start
            if t < 6 * 0.055 {
                let seg = Int(t / 0.055)
                let from: Double = seg == 0 ? 0 : (((seg - 1) % 2 == 0) ? 3 : -3)
                let to: Double = seg % 2 == 0 ? 3 : -3
                let p = ClassicDialAnimator.fastOutSlowIn((t - Double(seg) * 0.055) / 0.055)
                ring = from + (to - from) * p
            } else {
                if !ringSpring { ringSpring = true; ring = -3; ringVel = 0 }
                ClassicDialAnimator.spring(&ring, &ringVel, target: 0, damping: 0.4, stiffness: 400, dt: dt)
            }
        }
        return Frame(angle: shown, press: press, ring: ring)
    }
}

// MARK: - Drawing (Android drawKnobFace)

private func knobCircle(_ c: CGPoint, _ r: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
}

private func knobLine(_ a: CGPoint, _ b: CGPoint) -> Path {
    var p = Path()
    p.move(to: a)
    p.addLine(to: b)
    return p
}

private func knobRadial(_ stops: [Gradient.Stop], _ center: CGPoint, _ radius: CGFloat) -> GraphicsContext.Shading {
    .radialGradient(Gradient(stops: stops), center: center, startRadius: 0, endRadius: radius)
}

private func knobRadial(_ colors: [Color], _ center: CGPoint, _ radius: CGFloat) -> GraphicsContext.Shading {
    .radialGradient(Gradient(colors: colors), center: center, startRadius: 0, endRadius: radius)
}

private func knobLinear(_ colors: [Color], _ a: CGPoint, _ b: CGPoint) -> GraphicsContext.Shading {
    .linearGradient(Gradient(colors: colors), startPoint: a, endPoint: b)
}

/// The whole knob in one pass: drop shadow, bevelled bezel, dished face, minute track and numerals,
/// the accent arc for the set/remaining time, and the raised hub with its grip bar at `angle`.
/// Light comes from the top-left, so shadows always fall down-right however the grip turns.
private func knobDrawFace(_ gc: GraphicsContext, canvas: CGSize, dial: CGFloat, colors: FaceColors, dark: Bool, angle: Double, press pressD: Double) {
    let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
    let r = dial / 2
    let press = CGFloat(pressD)
    let face = colors.face
    let faceDark = face.luminance < 0.35
    let hi = faceDark ? Color.lerp(face, .white, 0.16) : Color.lerp(face, .white, 0.65)
    let lo = faceDark ? Color.lerp(face, .black, 0.45) : Color.lerp(face, .black, 0.14)
    let light = CGPoint(x: -0.55, y: -0.7)
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    // Soft contact shadow under the whole body.
    let shadowA: Double = dark ? 0.55 : 0.26
    let sc = pt(c.x + r * 0.03, c.y + r * 0.07)
    gc.fill(knobCircle(sc, r * 0.98), with: knobRadial([
        .init(color: Color.black.opacity(shadowA), location: 0.70),
        .init(color: Color.black.opacity(0), location: 1),
    ], sc, r * 0.98))

    // Accent arc for the time on the dial, outside the bezel.
    let arcR = r * 0.955
    let arcW = r * 0.032
    let deg = min(max(angle, 0), 360)
    gc.stroke(knobCircle(c, arcR), with: .color(colors.ink.opacity(0.06)), lineWidth: arcW)
    if deg > 0.3 {
        var arc = Path()
        arc.addArc(center: c, radius: arcR, startAngle: .degrees(-90), endAngle: .degrees(-90 + min(deg, 359.9)), clockwise: false)
        gc.stroke(arc, with: .color(colors.pageAccent), style: StrokeStyle(lineWidth: arcW, lineCap: .round))
    }

    // Bezel: a raised ring lit from the top-left.
    let bezelR = r * 0.90
    gc.fill(knobCircle(c, bezelR), with: knobLinear([hi, face, lo], pt(c.x - bezelR, c.y - bezelR), pt(c.x + bezelR, c.y + bezelR)))
    // Dished face, a touch darker towards the lit edge (concave).
    let faceR = r * 0.84
    gc.fill(knobCircle(c, faceR), with: knobLinear(
        [Color.lerp(face, lo, 0.55), face, Color.lerp(face, hi, 0.45)], pt(c.x - faceR, c.y - faceR), pt(c.x + faceR, c.y + faceR)))
    gc.fill(knobCircle(c, faceR), with: knobRadial([face, face.opacity(0)], pt(c.x + r * 0.04, c.y + r * 0.05), faceR * 0.92))
    gc.stroke(knobCircle(c, faceR), with: .color(Color.white.opacity(faceDark ? 0.08 : 0.6)), lineWidth: r * 0.008)

    // Minute track.
    for i in 0..<60 {
        let major = i % 5 == 0
        let a = (CGFloat(i) * 6 - 90) * .pi / 180
        let ro = r * 0.585
        let ri = major ? r * 0.505 : r * 0.55
        let col = colors.ink.opacity(major ? 0.85 : 0.32)
        let w = major ? r * 0.022 : r * 0.008
        let style = StrokeStyle(lineWidth: w, lineCap: .round)
        // A hairline of light below each major mark so it reads as engraved.
        if major {
            gc.stroke(knobLine(pt(c.x + cos(a) * ri, c.y + sin(a) * ri + r * 0.008), pt(c.x + cos(a) * ro, c.y + sin(a) * ro + r * 0.008)),
                      with: .color(Color.white.opacity(faceDark ? 0.08 : 0.55)), style: style)
        }
        gc.stroke(knobLine(pt(c.x + cos(a) * ri, c.y + sin(a) * ri), pt(c.x + cos(a) * ro, c.y + sin(a) * ro)),
                  with: .color(col), style: style)
    }
    for i in 0..<12 {
        let a = (CGFloat(i) * 30 - 90) * .pi / 180
        let text = Text(String(i * 5))
            .font(.system(size: r * 0.105, weight: .medium))
            .foregroundStyle(colors.ink.opacity(0.88))
        gc.draw(text, at: pt(c.x + cos(a) * r * 0.705, c.y + sin(a) * r * 0.705), anchor: .center)
    }

    // Hub: a raised disc whose shadow and highlight stay fixed to the light.
    let hubR = r * 0.37 * (1 - 0.015 * press)
    let lift = r * (0.05 - 0.02 * press)
    let hs = pt(c.x + lift * 0.5, c.y + lift * 1.1)
    gc.fill(knobCircle(hs, hubR * 1.22), with: knobRadial([
        .init(color: Color.black.opacity(shadowA * 0.9), location: 0.6),
        .init(color: Color.black.opacity(0), location: 1),
    ], hs, hubR * 1.22))
    gc.fill(knobCircle(c, hubR), with: knobLinear([hi, face, Color.lerp(face, lo, 0.7)], pt(c.x - hubR, c.y - hubR), pt(c.x + hubR, c.y + hubR)))
    gc.fill(knobCircle(c, hubR * 0.9), with: knobRadial([Color.lerp(face, hi, 0.35), face], pt(c.x - hubR * 0.25, c.y - hubR * 0.3), hubR * 0.95))

    // Grip bar across the hub. Drawn pointing up, rotated to the angle; its shadow is offset in screen space.
    let barHalf = hubR * 1.02
    let barW = r * 0.15
    let shadowOff = pt(lift * 0.55, lift * 1.0)
    func barRect(_ o: CGPoint) -> Path {
        Path(roundedRect: CGRect(x: c.x - barW / 2 + o.x, y: c.y - barHalf + o.y, width: barW, height: barHalf * 2), cornerRadius: barW / 2)
    }
    let body = barRect(.zero)
    let rad = CGFloat(angle * .pi / 180)
    // Local offset that maps to the screen-space shadow offset after rotation.
    let localShadow = pt(shadowOff.x * cos(-rad) - shadowOff.y * sin(-rad), shadowOff.x * sin(-rad) + shadowOff.y * cos(-rad))
    var g = gc
    g.translateBy(x: c.x, y: c.y)
    g.rotate(by: .degrees(angle))
    g.translateBy(x: -c.x, y: -c.y)
    for k in stride(from: 3, through: 1, by: -1) {
        let s = CGFloat(k) / 3
        g.fill(barRect(pt(localShadow.x * s, localShadow.y * s)), with: .color(Color.black.opacity(shadowA * 0.22)))
    }
    // Body: light falls across the bar; compute the side that faces the light.
    let lightLocal = pt(light.x * cos(-rad) - light.y * sin(-rad), light.x * sin(-rad) + light.y * cos(-rad))
    let litLeft = lightLocal.x < 0
    let edgeA = litLeft ? hi : Color.lerp(face, lo, 0.6)
    let edgeB = litLeft ? Color.lerp(face, lo, 0.6) : hi
    g.fill(body, with: knobLinear([edgeA, face, face, edgeB], pt(c.x - barW / 2, c.y), pt(c.x + barW / 2, c.y)))
    // Top/bottom caps catch light depending on orientation.
    let capTop: Color = lightLocal.y < 0 ? Color.white.opacity(faceDark ? 0.18 : 0.7) : Color.black.opacity(0.08)
    var capArc = Path()
    capArc.addArc(center: pt(c.x, c.y - barHalf + barW * 0.46), radius: barW * 0.38,
                  startAngle: .degrees(200), endAngle: .degrees(340), clockwise: false)
    g.stroke(capArc, with: .color(capTop), style: StrokeStyle(lineWidth: r * 0.01, lineCap: .round))
    g.stroke(body, with: .color(Color.black.opacity(0.06)), lineWidth: r * 0.005)
    // Pointer stripe.
    g.stroke(knobLine(pt(c.x, c.y - barHalf + barW * 0.42), pt(c.x, c.y - barHalf + barW * 1.15)),
             with: .color(colors.accent), style: StrokeStyle(lineWidth: r * 0.03, lineCap: .round))
}

// MARK: - Readout (Android FaceReadout / TimeReadout / DigitWheel). Also used by HourglassTimerFace.

/// Centre-aligned time readout: rolling h:mm:ss wheels while interactive, or "Time's Up".
struct KnobFaceReadout: View {
    let phase: TimerPhase
    let seconds: Int
    let fontSize: CGFloat
    let color: Color
    let model: TimerDialModel
    let onTick: (Bool) -> Void

    var body: some View {
        let hit = fontSize * 1.9
        ZStack {
            if phase == .done {
                Text("Time's Up")
                    .font(.system(size: fontSize, weight: .light))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize()
                    .allowsHitTesting(false)
            } else {
                KnobTimeReadout(
                    seconds: seconds, interactive: phase == .setup, hitHeight: hit, fontSize: fontSize, color: color,
                    showHours: phase == .setup || seconds >= 3600,
                    onSeconds: { model.setTotal($0) }, onTick: { onTick(false) }
                )
            }
        }
        .frame(height: hit)
    }
}

private struct KnobTimeReadout: View {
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
                KnobDigitWheel(value: h, maxValue: 24, width: fontSize * 0.66 * CGFloat(String(h).count), hitHeight: hitHeight,
                               fontSize: fontSize, color: color, enabled: interactive, pad: false,
                               onChange: { onSeconds($0 * 3600 + m * 60 + s) }, onTick: onTick)
                colon(colonWidth)
            }
            KnobDigitWheel(value: m, maxValue: 59, width: fieldWidth, hitHeight: hitHeight,
                           fontSize: fontSize, color: color, enabled: interactive, pad: true,
                           onChange: { onSeconds(h * 3600 + $0 * 60 + s) }, onTick: onTick)
            colon(colonWidth)
            KnobDigitWheel(value: s, maxValue: 59, width: fieldWidth, hitHeight: hitHeight,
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

private struct KnobDigitWheel: View {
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

#Preview("Knob") {
    let model = TimerDialModel(initialSeconds: 25 * 60)
    return KnobTimerFace(
        ctx: TimerFaceContext(dialSize: 320, availableWidth: 360, phase: .setup, progress: 1, runGeneration: 0,
                              restartedFromDone: false, remainingMs: 0, configuredSeconds: 1500, animated: true,
                              seconds: model.totalSeconds, palette: TimerPalettes.all[0], pageColor: .white, dark: false),
        model: model, onPrimary: {}, onTick: { _ in }
    )
}
