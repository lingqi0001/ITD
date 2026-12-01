import SwiftUI

// Pie face: port of Android PieTimerDial / drawPieFace (TimerFacesPie.kt). The set / remaining minutes fill a sector of a
// 60-minute face, with a handle on its edge and the time on a raised centre hub. Shared drawing + input helpers for
// PieTimerFace and CompassTimerFace live in `PieFaceKit` below (defined here, used by CompassTimerFace.swift too).

struct PieTimerFace: View {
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

    @State private var anim = PieFaceSweepAnimator()
    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase

    /// Hub radius as a fraction of the dial width (the readout sits on it, so turning starts outside it).
    private static let hub: CGFloat = 0.17

    var body: some View {
        let size = ctx.dialSize
        let setup = ctx.phase == .setup
        let dark = ctx.dark
        let fc = ctx.colors
        let font = size * ((setup || ctx.seconds >= 3600) ? 0.07 : 0.105)

        ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !onScreen || scenePhase != .active)) { timeline in
                let sweep = anim.advance(to: timeline.date, phase: ctx.phase, seconds: ctx.seconds, remainingMs: ctx.remainingMs)
                let canvasSize = size * 1.16
                Canvas { gc, sz in
                    Self.drawPieFace(gc, canvas: sz, dial: size, fc: fc, dark: dark, sweep: sweep)
                }
                .frame(width: canvasSize, height: canvasSize)
                .frame(width: size, height: size)
            }
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                PieFaceReadout(phase: ctx.phase, seconds: ctx.seconds, fontSize: font, color: fc.ink,
                               weight: .semibold, model: model, onTick: onTick)
                if ctx.phase != .done {
                    Text(PieFaceKit.text("Countdown", "倒计时"))
                        .font(.system(size: size * 0.038, weight: .medium))
                        .foregroundStyle(fc.ink.opacity(0.62))
                        .lineLimit(1)
                        .fixedSize()
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: size, height: size)
        .modifier(PieFaceRotaryInput(enabled: setup, model: model, size: size, hub: Self.hub, onTick: onTick))
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }

    // MARK: - Drawing (drawPieFace)

    private static func drawPieFace(_ gc: GraphicsContext, canvas: CGSize, dial: CGFloat, fc: FaceColors, dark: Bool, sweep: Double) {
        let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
        let h = dial / 2
        let bezelR = h * 0.96
        let fr = h * 0.885
        let face = fc.face
        let acc = fc.accent
        PieFaceKit.discShadow(gc, c: c, r: bezelR, h: h, dark: dark)
        // Bezel: thin silver edge, then a dark band one step deeper than the face.
        gc.fill(PieFaceKit.circle(c, bezelR), with: PieFaceKit.metal(c, bezelR, dark))
        let band = Color.lerp(face, .black, PieFaceKit.lum(face) < 0.35 ? 0.25 : 0.12)
        gc.fill(PieFaceKit.circle(c, bezelR * 0.975), with: .linearGradient(
            Gradient(colors: [Color.lerp(band, .black, 0.2), band, Color.lerp(band, .white, 0.08)]),
            startPoint: CGPoint(x: c.x - bezelR, y: c.y - bezelR), endPoint: CGPoint(x: c.x + bezelR, y: c.y + bezelR)))
        // Face.
        gc.fill(PieFaceKit.circle(c, fr), with: .linearGradient(
            Gradient(colors: [Color.lerp(face, .white, 0.06), face, Color.lerp(face, .black, 0.08)]),
            startPoint: CGPoint(x: c.x - fr, y: c.y - fr), endPoint: CGPoint(x: c.x + fr, y: c.y + fr)))
        PieFaceKit.minuteScale(gc, c: c, r: fr, ink: fc.ink)
        // Coloured sector, with the scale redrawn on top of it in a colour that reads on the accent.
        let deg = min(max(sweep, 0), 360)
        if deg > 0.3 {
            let wedge: Path
            if deg >= 359.9 {
                wedge = PieFaceKit.circle(c, fr)
            } else {
                wedge = PieFaceKit.sector(c, fr, start: -90, sweep: deg)
            }
            let g0 = CGPoint(x: c.x + fr * 0.2, y: c.y - fr * 0.3)
            gc.fill(wedge, with: .radialGradient(
                Gradient(colors: [Color.lerp(acc, .white, 0.14), acc, Color.lerp(acc, .black, 0.05)]),
                center: g0, startRadius: 0, endRadius: fr * 1.1))
            var clipped = gc
            clipped.clip(to: wedge)
            PieFaceKit.minuteScale(clipped, c: c, r: fr, ink: PieFaceKit.onColor(acc))
            // Light along the 12 o'clock edge, shade along the moving edge.
            gc.stroke(PieFaceKit.line(c, PieFaceKit.at(c, fr, -90)), with: .color(Color.white.opacity(0.3)),
                      style: StrokeStyle(lineWidth: h * 0.008))
            if deg < 359.9 {
                gc.stroke(PieFaceKit.line(c, PieFaceKit.at(c, fr, -90 + deg)), with: .color(Color.black.opacity(0.14)),
                          style: StrokeStyle(lineWidth: h * 0.008))
            }
        }
        gc.fill(PieFaceKit.circle(c, fr), with: .radialGradient(
            Gradient(stops: [
                .init(color: Color.black.opacity(0), location: 0),
                .init(color: Color.black.opacity(0), location: 0.88),
                .init(color: Color.black.opacity(0.12), location: 1),
            ]), center: c, startRadius: 0, endRadius: fr))
        PieFaceKit.raisedHub(gc, c: c, r: h * Self.hub * 2, h: h, face: face, dark: dark)
        PieFaceKit.handle(gc, p: PieFaceKit.at(c, fr, -90 + deg), r: h * 0.078, ring: Color.lerp(acc, .black, 0.1))
    }
}

#Preview("Pie") {
    let model = TimerDialModel(initialSeconds: 25 * 60)
    return PieTimerFace(
        ctx: TimerFaceContext(dialSize: 320, availableWidth: 360, phase: .setup, progress: 1, runGeneration: 0,
                              restartedFromDone: false, remainingMs: 0, configuredSeconds: 1500, animated: true,
                              seconds: model.totalSeconds, palette: TimerPalettes.all[0], pageColor: .white, dark: false),
        model: model, onPrimary: {}, onTick: { _ in }
    )
}

// MARK: - Shared helpers (Pie + Compass)

enum PieFaceKit {
    static func lum(_ c: Color) -> Double { c.luminance }

    static func at(_ c: CGPoint, _ r: CGFloat, _ deg: Double) -> CGPoint {
        let a = deg * .pi / 180
        return CGPoint(x: c.x + CGFloat(cos(a)) * r, y: c.y + CGFloat(sin(a)) * r)
    }

    static func circle(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }

    static func line(_ a: CGPoint, _ b: CGPoint) -> Path {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        return p
    }

    /// Compose drawArc(useCenter = true): degrees, 0 = 3 o'clock, positive = clockwise on screen.
    static func sector(_ c: CGPoint, _ r: CGFloat, start: Double, sweep: Double) -> Path {
        var p = Path()
        p.move(to: c)
        p.addArc(center: c, radius: r, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
        p.closeSubpath()
        return p
    }

    /// Compose drawArc(useCenter = false).
    static func arc(_ c: CGPoint, _ r: CGFloat, start: Double, sweep: Double) -> Path {
        var p = Path()
        p.addArc(center: c, radius: r, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
        return p
    }

    /// Text/marks colour that reads on `bg`.
    static func onColor(_ bg: Color) -> Color {
        lum(bg) > 0.6 ? Color(argb: 0xFF1C1C1E) : .white
    }

    /// The half of the compass face opposite the dial colour: pale on dark faces, near-black on light ones.
    static func compassContrast(_ face: Color) -> Color {
        lum(face) < 0.5 ? Color.lerp(Color(argb: 0xFFF1F1F3), face, 0.05) : Color.lerp(Color(argb: 0xFF17181B), face, 0.08)
    }

    /// English or Chinese depending on the preferred language (Android listText).
    static func text(_ en: String, _ zh: String) -> String {
        (Locale.preferredLanguages.first ?? "en").hasPrefix("zh") ? zh : en
    }

    /// 60 minute marks and 0-55 numerals, used by both faces.
    static func minuteScale(
        _ gc: GraphicsContext, c: CGPoint, r: CGFloat, ink: Color,
        outer: CGFloat = 0.97, majorIn: CGFloat = 0.86, minorIn: CGFloat = 0.915, numeralAt: CGFloat = 0.73, numeralSize: CGFloat = 0.125
    ) {
        for i in 0..<60 {
            let major = i % 5 == 0
            let deg = Double(i) * 6 - 90
            gc.stroke(line(at(c, r * (major ? majorIn : minorIn), deg), at(c, r * outer, deg)),
                      with: .color(ink.opacity(major ? 0.92 : 0.5)),
                      style: StrokeStyle(lineWidth: major ? r * 0.016 : r * 0.008, lineCap: .round))
        }
        for i in 0..<12 {
            let label = gc.resolve(Text(String(i * 5))
                .font(.system(size: r * numeralSize, weight: .semibold))
                .foregroundColor(ink))
            gc.draw(label, at: at(c, r * numeralAt, Double(i) * 30 - 90), anchor: .center)
        }
    }

    /// Soft layered contact shadow under a disc.
    static func discShadow(_ gc: GraphicsContext, c: CGPoint, r: CGFloat, h: CGFloat, dark: Bool) {
        for k in 1...6 {
            let kk = CGFloat(k)
            gc.fill(circle(CGPoint(x: c.x, y: c.y + h * 0.012 + kk * h * 0.008), r + kk * h * 0.006),
                    with: .color(Color.black.opacity(dark ? 0.07 : 0.035)))
        }
    }

    /// Raised centre hub lit from the top-left, in the face colour.
    static func raisedHub(_ gc: GraphicsContext, c: CGPoint, r: CGFloat, h: CGFloat, face: Color, dark: Bool) {
        let faceDark = lum(face) < 0.35
        let hi = faceDark ? Color.lerp(face, .white, 0.14) : Color.lerp(face, .white, 0.6)
        let lo = faceDark ? Color.lerp(face, .black, 0.4) : Color.lerp(face, .black, 0.14)
        let shadowA = dark ? 0.55 : 0.32
        let sc = CGPoint(x: c.x + h * 0.012, y: c.y + h * 0.035)
        gc.fill(circle(sc, r * 1.2), with: .radialGradient(
            Gradient(stops: [
                .init(color: Color.black.opacity(shadowA), location: 0),
                .init(color: Color.black.opacity(shadowA), location: 0.62),
                .init(color: Color.black.opacity(0), location: 1),
            ]), center: sc, startRadius: 0, endRadius: r * 1.2))
        gc.fill(circle(c, r), with: .linearGradient(
            Gradient(colors: [hi, face, lo]),
            startPoint: CGPoint(x: c.x - r, y: c.y - r), endPoint: CGPoint(x: c.x + r, y: c.y + r)))
        let lc = CGPoint(x: c.x - r * 0.2, y: c.y - r * 0.25)
        gc.fill(circle(c, r * 0.93), with: .radialGradient(
            Gradient(colors: [Color.lerp(face, hi, 0.25), face]), center: lc, startRadius: 0, endRadius: r * 0.95))
        gc.stroke(circle(c, r * 0.93), with: .color(Color.white.opacity(faceDark ? 0.07 : 0.5)), lineWidth: r * 0.012)
    }

    /// White handle with a coloured ring.
    static func handle(_ gc: GraphicsContext, p: CGPoint, r: CGFloat, ring: Color) {
        let sp = CGPoint(x: p.x, y: p.y + r * 0.25)
        gc.fill(circle(sp, r * 1.45), with: .radialGradient(
            Gradient(stops: [
                .init(color: Color.black.opacity(0.3), location: 0),
                .init(color: Color.black.opacity(0.3), location: 0.55),
                .init(color: Color.black.opacity(0), location: 1),
            ]), center: sp, startRadius: 0, endRadius: r * 1.45))
        gc.fill(circle(p, r), with: .color(ring))
        gc.fill(circle(p, r * 0.64), with: .color(.white))
        gc.stroke(circle(p, r * 0.64), with: .color(Color.black.opacity(0.06)), lineWidth: r * 0.05)
    }

    /// Silver bezel used by both faces, lit from the top-left.
    static func metal(_ c: CGPoint, _ r: CGFloat, _ dark: Bool) -> GraphicsContext.Shading {
        let colors: [Color] = dark
            ? [Color(argb: 0xFF8E8E93), Color(argb: 0xFF48484C), Color(argb: 0xFF2A2A2D)]
            : [Color(argb: 0xFFF7F7F9), Color(argb: 0xFFB9B9BE), Color(argb: 0xFF6D6D72)]
        return .linearGradient(Gradient(colors: colors),
                               startPoint: CGPoint(x: c.x - r, y: c.y - r), endPoint: CGPoint(x: c.x + r, y: c.y + r))
    }

    static func wrap(_ d: Double) -> Double {
        ((d.truncatingRemainder(dividingBy: 360)) + 540).truncatingRemainder(dividingBy: 360) - 180
    }
}

// MARK: - Sweep animation (Android minuteSweep / animateFloatAsState)

/// Degrees of the sector/arc: minutes on a 60-minute face, following the finger while setting and the clock while running.
/// Stepped from the TimelineView each frame; not observed.
final class PieFaceSweepAnimator {
    private var initialized = false
    private var lastTime: TimeInterval = 0
    private var value: Double = 0
    private var vel: Double = 0

    func advance(to date: Date, phase: TimerPhase, seconds: Int, remainingMs: Int64) -> Double {
        let now = date.timeIntervalSinceReferenceDate
        let setup = phase == .setup
        let target: Double
        if phase == .done { target = 0 }
        else if setup { target = Double(min(seconds, 3600)) / 10 }
        else { target = Double(min(max(remainingMs, 0), 3_600_000)) / 10_000 }
        if !initialized {
            initialized = true
            value = target
            lastTime = now
        }
        let dt = min(max(now - lastTime, 0), 0.1)
        lastTime = now
        if setup {
            ClassicDialAnimator.spring(&value, &vel, target: target, damping: 0.8, stiffness: 500, dt: dt)
        } else {
            ClassicDialAnimator.spring(&value, &vel, target: target, damping: 0.9, stiffness: 200, dt: dt)
        }
        return value
    }
}

// MARK: - Turn-to-set input (Android rotaryTimeInput)

struct PieFaceRotaryTrack {
    var active = false
    var ignored = false
    var last: Double = 0
    var lastT: Int64 = 0
    var lastTickMs: Int64? = nil
}

/// 360 degrees of finger travel around the centre = 60 minutes. A touch that starts within `hub` (fraction of the dial
/// width) of the centre is left to the digit wheels.
struct PieFaceRotaryInput: ViewModifier {
    let enabled: Bool
    let model: TimerDialModel
    let size: CGFloat
    let hub: CGFloat
    let onTick: (Bool) -> Void

    @State private var track = PieFaceRotaryTrack()

    init(enabled: Bool, model: TimerDialModel, size: CGFloat, hub: CGFloat, onTick: @escaping (Bool) -> Void) {
        self.enabled = enabled
        self.model = model
        self.size = size
        self.hub = hub
        self.onTick = onTick
    }

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .gesture(drag, including: enabled ? .all : .subviews)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                let c = CGPoint(x: size / 2, y: size / 2)
                func ang(_ p: CGPoint) -> Double { atan2(Double(p.y - c.y), Double(p.x - c.x)) * 180 / .pi }
                let nowMs = Int64((v.time.timeIntervalSince1970 * 1000).rounded())
                if !track.active {
                    if track.ignored { return }
                    let p = v.startLocation
                    if hypot(p.x - c.x, p.y - c.y) < size * hub { track.ignored = true; return }
                    track = PieFaceRotaryTrack(active: true, ignored: false, last: ang(p), lastT: nowMs, lastTickMs: nil)
                    if v.location == v.startLocation { return }
                }
                let a = ang(v.location)
                let d = PieFaceKit.wrap(a - track.last)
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
                track = PieFaceRotaryTrack()
            }
    }
}

// MARK: - Readout (Android GaugeReadout / TimeReadout / DigitWheel with a font weight)

struct PieFaceReadout: View {
    let phase: TimerPhase
    let seconds: Int
    let fontSize: CGFloat
    let color: Color
    let weight: Font.Weight
    let model: TimerDialModel
    let onTick: (Bool) -> Void

    var body: some View {
        let hit = fontSize * 1.5
        ZStack {
            if phase == .done {
                Text(PieFaceKit.text("Time's Up", "时间到"))
                    .font(.system(size: fontSize * 0.8, weight: weight))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize()
                    .allowsHitTesting(false)
            } else {
                PieFaceTimeReadout(
                    seconds: seconds, interactive: phase == .setup, hitHeight: hit, fontSize: fontSize, color: color,
                    showHours: phase == .setup || seconds >= 3600, weight: weight,
                    onSeconds: { model.setTotal($0) }, onTick: { onTick(false) })
            }
        }
        .frame(height: hit)
    }
}

private struct PieFaceTimeReadout: View {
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
                PieFaceDigitWheel(value: h, maxValue: 24, width: fontSize * 0.66 * CGFloat(String(h).count), hitHeight: hitHeight,
                                  fontSize: fontSize, color: color, weight: weight, enabled: interactive, pad: false,
                                  onChange: { onSeconds($0 * 3600 + m * 60 + s) }, onTick: onTick)
                colon(colonWidth)
            }
            PieFaceDigitWheel(value: m, maxValue: 59, width: fieldWidth, hitHeight: hitHeight,
                              fontSize: fontSize, color: color, weight: weight, enabled: interactive, pad: true,
                              onChange: { onSeconds(h * 3600 + $0 * 60 + s) }, onTick: onTick)
            colon(colonWidth)
            PieFaceDigitWheel(value: s, maxValue: 59, width: fieldWidth, hitHeight: hitHeight,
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

private struct PieFaceDigitWheel: View {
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
