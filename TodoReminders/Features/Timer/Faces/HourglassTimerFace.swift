import SwiftUI

// Hourglass face: port of Android HourglassTimerDial / drawHourglass / bulbProfile / sandAmount (TimerFaces.kt).
// The glass turns over when a run starts, then the sand drains from the top bulb into the bottom one.
// The time readout (KnobFaceReadout, defined in KnobTimerFace.swift) sits beside or under the glass.

struct HourglassTimerFace: View {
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

    @State private var anim = HourglassAnimator()
    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let dialSize = ctx.dialSize
        let colors = ctx.colors
        let dark = ctx.dark
        let palette = ctx.palette
        let glassH = dialSize * 0.92
        let glassW = glassH * 0.56
        let gap: CGFloat = 18
        let fontPx = max(min(dialSize * 0.15, (ctx.availableWidth - glassW - gap - 24) / 3.9), 22)
        let stacked = fontPx < 30
        let canvasW = stacked ? glassW * 0.8 : glassW
        let canvasH = stacked ? glassH * 0.8 : glassH
        let setup = ctx.phase == .setup
        let tick = onTick

        let glass = TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !onScreen || scenePhase != .active)) { timeline in
            let f = anim.advance(to: timeline.date, HourglassAnimator.Inputs(
                setup: setup, running: ctx.phase == .running, done: ctx.phase == .done, progress: ctx.progress,
                runGeneration: ctx.runGeneration, remainingMs: ctx.remainingMs, configuredSeconds: ctx.configuredSeconds,
                seconds: ctx.seconds
            ))
            Canvas { gc, sz in
                hourglassDraw(gc, size: sz, colors: colors, dark: dark, palette: palette,
                              topFrac: f.topFrac, bottomFrac: f.bottomFrac, stream: f.stream, clock: f.clock)
            }
            .frame(width: canvasW, height: canvasH)
            .rotationEffect(.degrees(f.flip))
            .onChange(of: f.tickCount) { _, _ in tick(false) }
        }
        .frame(width: canvasW, height: canvasH)

        Group {
            if stacked {
                VStack(spacing: 0) {
                    glass
                    KnobFaceReadout(phase: ctx.phase, seconds: ctx.seconds, fontSize: dialSize * 0.11,
                                    color: Color.primary, model: model, onTick: onTick)
                }
            } else {
                HStack(spacing: gap) {
                    glass
                    KnobFaceReadout(phase: ctx.phase, seconds: ctx.seconds, fontSize: fontPx,
                                    color: Color.primary, model: model, onTick: onTick)
                }
            }
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }
}

// MARK: - Animation

/// Holds the flip, the sand amount, the stream fade and the grain clock. Stepped from the TimelineView each frame.
private final class HourglassAnimator {
    struct Inputs {
        var setup: Bool
        var running: Bool
        var done: Bool
        var progress: Double
        var runGeneration: Int
        var remainingMs: Int64
        var configuredSeconds: Int
        var seconds: Int
    }

    struct Frame {
        var flip: Double
        var topFrac: Double
        var bottomFrac: Double
        var stream: Double
        var clock: Double
        /// Incremented when the glass finishes turning (haptic tick).
        var tickCount: Int
    }

    private var initialized = false
    private var lastTime: TimeInterval = 0
    private var generation: Int?
    private var flip: Double = 0
    private var flipVel: Double = 0
    private var flipping = false
    private var amount: Double = 0
    private var amountVel: Double = 0
    private var stream: Double = 0
    private var streamFrom: Double = 0
    private var streamTarget: Double = 0
    private var streamStart: TimeInterval = 0
    private var clock: Double = 0
    private var ticks = 0

    /// How much sand a duration holds: longer timers fill more of the glass.
    static func sandAmount(_ seconds: Int) -> Double {
        0.42 + 0.5 * min(max(Double(seconds) / 3600, 0), 1)
    }

    func advance(to date: Date, _ i: Inputs) -> Frame {
        let now = date.timeIntervalSinceReferenceDate
        let amountTarget = Self.sandAmount(i.setup ? i.seconds : i.configuredSeconds)
        if !initialized {
            initialized = true
            lastTime = now
            amount = amountTarget
        }
        let dt = min(max(now - lastTime, 0), 0.1)
        lastTime = now

        // Turning the glass over when a run starts. The glass is symmetric, so after half a turn
        // "all sand below" looks exactly like "all sand above" and the angle can snap back to 0.
        if generation != i.runGeneration {
            generation = i.runGeneration
            let elapsedAtEntry = max(Int64(i.configuredSeconds) * 1000 - i.remainingMs, 0)
            flip = 0
            flipVel = 0
            flipping = !i.setup && elapsedAtEntry < 400
        }
        if flipping && !i.setup {
            ClassicDialAnimator.spring(&flip, &flipVel, target: 180, damping: 0.68, stiffness: 140, dt: dt)
            if abs(flip - 180) < 0.05 && abs(flipVel) < 1 {
                flip = 0
                flipVel = 0
                flipping = false
                ticks += 1
            }
        }

        ClassicDialAnimator.spring(&amount, &amountVel, target: amountTarget, damping: 0.8, stiffness: 200, dt: dt)

        let topFrac: Double = (i.setup || flipping || i.done) ? 0 : amount * i.progress
        let bottomFrac = amount - topFrac

        // Stream fades in and out instead of popping (tween 260 ms).
        let streamGoal: Double = (i.running && !flipping && topFrac > 0.002) ? 1 : 0
        if streamGoal != streamTarget {
            streamFrom = stream
            streamTarget = streamGoal
            streamStart = now
        }
        if stream != streamTarget {
            let p = min((now - streamStart) / 0.26, 1)
            stream = streamFrom + (streamTarget - streamFrom) * ClassicDialAnimator.fastOutSlowIn(p)
            if p >= 1 { stream = streamTarget }
        }

        if i.running { clock += dt }

        return Frame(flip: flip, topFrac: topFrac, bottomFrac: bottomFrac, stream: stream, clock: clock, tickCount: ticks)
    }
}

// MARK: - Drawing (Android drawHourglass)

/// Half-width of the glass at t (0 = rim, 1 = neck) as a fraction of the widest point.
private func hourglassProfile(_ t: Double, _ neck: Double) -> Double {
    let tt = min(max(t, 0), 1)
    let body = pow(max(1 - pow(tt, 2.4), 0), 0.62)
    let lip = 0.86 + 0.14 * min(tt / 0.12, 1)
    return neck + (1 - neck) * body * lip
}

private func hourglassLine(_ a: CGPoint, _ b: CGPoint) -> Path {
    var p = Path()
    p.move(to: a)
    p.addLine(to: b)
    return p
}

private func hourglassCircle(_ c: CGPoint, _ r: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
}

private func hourglassDraw(
    _ gc: GraphicsContext, size: CGSize, colors: FaceColors, dark: Bool, palette: TimerPalette,
    topFrac topFracD: Double, bottomFrac bottomFracD: Double, stream streamD: Double, clock clockD: Double
) {
    let w = size.width
    let h = size.height
    let cx = w / 2
    let capH = h * 0.072
    let top = capH * 0.9
    let bot = h - capH * 0.9
    let mid = (top + bot) / 2
    let gw = w * 0.40
    let neck = 0.075
    let steps = 36
    let topFrac = CGFloat(topFracD), bottomFrac = CGFloat(bottomFracD), stream = CGFloat(streamD), clock = CGFloat(clockD)
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    func halfAt(_ y: CGFloat) -> CGFloat {
        let t = y <= mid ? (y - top) / (mid - top) : (bot - y) / (bot - mid)
        return gw * CGFloat(hourglassProfile(Double(t), neck))
    }
    var glassPath = Path()
    for i in 0...(steps * 2) {
        let y = top + (bot - top) * CGFloat(i) / CGFloat(steps * 2)
        let x = cx - halfAt(y)
        if i == 0 { glassPath.move(to: pt(x, y)) } else { glassPath.addLine(to: pt(x, y)) }
    }
    for i in stride(from: steps * 2, through: 0, by: -1) {
        let y = top + (bot - top) * CGFloat(i) / CGFloat(steps * 2)
        glassPath.addLine(to: pt(cx + halfAt(y), y))
    }
    glassPath.closeSubpath()

    let sand = palette.accent
    let sandShading: GraphicsContext.Shading = .linearGradient(
        Gradient(colors: [Color.lerp(sand, .white, 0.32), sand, Color.lerp(sand, .black, 0.10)]),
        startPoint: pt(cx, top), endPoint: pt(cx, bot))

    // Ground shadow.
    gc.fill(Path(ellipseIn: CGRect(x: cx - w * 0.5, y: h - capH * 0.7, width: w, height: capH)),
            with: .radialGradient(Gradient(colors: [Color.black.opacity(dark ? 0.5 : 0.22), Color.black.opacity(0)]),
                                  center: pt(cx, h - capH * 0.2), startRadius: 0, endRadius: w * 0.5))

    // Glass body behind the sand.
    gc.fill(glassPath, with: .color(Color.white.opacity(dark ? 0.06 : 0.32)))

    var inner = gc
    inner.clip(to: glassPath)
    // Top sand: settles in the upper bulb, with a funnel dip forming at the centre while it drains.
    if topFrac > 0.001 {
        let fill = CGFloat(pow(Double(min(max(topFrac / 0.92, 0), 1)), 0.58))
        let level = mid - (mid - top) * 0.86 * fill
        let dip = (mid - level) * 0.18 * stream
        var p = Path()
        p.move(to: pt(cx - gw, level))
        p.addQuadCurve(to: pt(cx, level + dip), control: pt(cx - gw * 0.3, level))
        p.addQuadCurve(to: pt(cx + gw, level), control: pt(cx + gw * 0.3, level))
        p.addLine(to: pt(cx + gw, mid + 2))
        p.addLine(to: pt(cx - gw, mid + 2))
        p.closeSubpath()
        inner.fill(p, with: sandShading)
        inner.stroke(hourglassLine(pt(cx - gw, level), pt(cx - gw * 0.2, level + dip * 0.4)),
                     with: .color(Color.white.opacity(0.35)), lineWidth: 1.2)
    }
    // Bottom pile: a mound that rises and widens.
    if bottomFrac > 0.001 {
        let fill = CGFloat(pow(Double(min(max(bottomFrac / 0.92, 0), 1)), 0.62))
        let hb = (bot - mid) * 0.8 * fill
        let base = bot - hb * 0.45
        let peak = bot - hb
        var p = Path()
        p.move(to: pt(cx - gw, bot + 2))
        p.addLine(to: pt(cx - gw, base))
        p.addCurve(to: pt(cx, peak), control1: pt(cx - gw * 0.45, base), control2: pt(cx - gw * 0.22, peak))
        p.addCurve(to: pt(cx + gw, base), control1: pt(cx + gw * 0.22, peak), control2: pt(cx + gw * 0.45, base))
        p.addLine(to: pt(cx + gw, bot + 2))
        p.closeSubpath()
        inner.fill(p, with: sandShading)
        inner.fill(p, with: .linearGradient(
            Gradient(colors: [Color.white.opacity(0.18), Color.white.opacity(0), Color.black.opacity(0.10)]),
            startPoint: pt(cx - gw, 0), endPoint: pt(cx + gw, 0)))
    }
    // Falling stream with grains sliding down it.
    if stream > 0.01 {
        let fillB = CGFloat(pow(Double(min(max(bottomFrac / 0.92, 0), 1)), 0.62))
        let end = bot - (bot - mid) * 0.8 * fillB
        let sw = w * 0.016 * stream
        inner.stroke(hourglassLine(pt(cx, mid - 2), pt(cx, end)), with: .color(sand.opacity(0.9 * Double(stream))), lineWidth: sw)
        for i in 0..<7 {
            let f = (clock * 1.6 + CGFloat(i) / 7).truncatingRemainder(dividingBy: 1)
            let y = mid + (end - mid) * f * f
            let x = cx + sin(CGFloat(i) * 2.1 + clock * 9) * sw * 0.25
            inner.fill(hourglassCircle(pt(x, y), sw * 0.55), with: .color(Color.lerp(sand, .white, 0.4).opacity(0.8 * Double(stream))))
        }
        // A puff where the stream lands.
        let puff = 0.5 + 0.5 * sin(clock * 14)
        inner.fill(hourglassCircle(pt(cx, end), sw * (1.2 + 0.6 * puff)),
                   with: .color(Color.lerp(sand, .white, 0.3).opacity(0.35 * Double(stream))))
    }

    // Glass: outline, rim light, and two vertical reflections per bulb.
    gc.stroke(glassPath, with: .color(Color.white.opacity(dark ? 0.35 : 0.95)), lineWidth: 1.6)
    gc.stroke(glassPath, with: .color(Color.black.opacity(dark ? 0.25 : 0.10)), lineWidth: 0.7)
    for upper in [true, false] {
        let y0 = upper ? top + (mid - top) * 0.12 : mid + (bot - mid) * 0.38
        let y1 = upper ? top + (mid - top) * 0.62 : bot - (bot - mid) * 0.12
        let x = cx - halfAt((y0 + y1) / 2) * 0.72
        gc.stroke(hourglassLine(pt(x, y0), pt(x - w * 0.02, y1)),
                  with: .linearGradient(Gradient(colors: [Color.white.opacity(0), Color.white.opacity(0.85), Color.white.opacity(0)]),
                                        startPoint: pt(0, y0), endPoint: pt(0, y1)),
                  style: StrokeStyle(lineWidth: w * 0.035, lineCap: .round))
        let xr = cx + halfAt((y0 + y1) / 2) * 0.82
        gc.stroke(hourglassLine(pt(xr, y0), pt(xr + w * 0.01, y1)),
                  with: .linearGradient(Gradient(colors: [Color.white.opacity(0), Color.white.opacity(0.4), Color.white.opacity(0)]),
                                        startPoint: pt(0, y0), endPoint: pt(0, y1)),
                  style: StrokeStyle(lineWidth: w * 0.012, lineCap: .round))
    }

    // Caps: palette face colour for coloured faces, warm wood for the glass look.
    let capBase: Color = (palette.solid ? palette.disc : nil) ?? Color(argb: 0xFFE7CFA6)
    let capDark = capBase.luminance < 0.35
    let capHi = Color.lerp(capBase, .white, capDark ? 0.22 : 0.5)
    let capLo = Color.lerp(capBase, .black, capDark ? 0.4 : 0.22)
    func cap(_ y: CGFloat) {
        let left = w * 0.02, right = w * 0.98
        let corner = capH / 2
        let bodyRect = CGRect(x: left, y: y, width: right - left, height: capH)
        gc.fill(Path(roundedRect: CGRect(x: left + 1, y: y + capH * 0.18, width: right - left, height: capH), cornerRadius: corner),
                with: .color(Color.black.opacity(dark ? 0.35 : 0.14)))
        gc.fill(Path(roundedRect: bodyRect, cornerRadius: corner),
                with: .linearGradient(Gradient(colors: [capHi, capBase, capLo]), startPoint: pt(0, y), endPoint: pt(0, y + capH)))
        // Top surface ellipse.
        gc.fill(Path(ellipseIn: CGRect(x: left + capH * 0.25, y: y + capH * 0.08, width: right - left - capH * 0.5, height: capH * 0.42)),
                with: .linearGradient(Gradient(colors: [capBase, capHi, capBase]), startPoint: pt(left, 0), endPoint: pt(right, 0)))
        gc.stroke(Path(roundedRect: bodyRect, cornerRadius: corner),
                  with: .color(Color.white.opacity(capDark ? 0.12 : 0.45)), lineWidth: 0.8)
    }
    cap(0)
    cap(h - capH)
}

#Preview("Hourglass") {
    let model = TimerDialModel(initialSeconds: 25 * 60)
    return HourglassTimerFace(
        ctx: TimerFaceContext(dialSize: 320, availableWidth: 360, phase: .running, progress: 0.6, runGeneration: 1,
                              restartedFromDone: false, remainingMs: 900_000, configuredSeconds: 1500, animated: true,
                              seconds: 900, palette: TimerPalettes.palette(id: "apple"), pageColor: .white, dark: false),
        model: model, onPrimary: {}, onTick: { _ in }
    )
}
