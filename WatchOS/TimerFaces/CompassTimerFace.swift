import SwiftUI

// Compass face: port of Android CompassTimerDial / drawCompassFace (TimerFacesPie.kt). A two-tone face (dial colour /
// its contrast) with the time as an arc outside the rim and the readout on a silver-collared hub.
// Shared helpers (PieFaceKit, PieFaceSweepAnimator, PieFaceRotaryInput, PieFaceReadout) are defined in PieTimerFace.swift.

struct CompassTimerFace: View {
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

    private static let hub: CGFloat = 0.18

    var body: some View {
        let size = ctx.dialSize
        let setup = ctx.phase == .setup
        let dark = ctx.dark
        let fc = ctx.colors
        let font = size * ((setup || ctx.seconds >= 3600) ? 0.074 : 0.115)

        ZStack {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !onScreen || scenePhase != .active)) { timeline in
                let sweep = anim.advance(to: timeline.date, phase: ctx.phase, seconds: ctx.seconds, remainingMs: ctx.remainingMs)
                let canvasSize = size * 1.16
                Canvas { gc, sz in
                    Self.drawCompassFace(gc, canvas: sz, dial: size, fc: fc, dark: dark, sweep: sweep)
                }
                .frame(width: canvasSize, height: canvasSize)
                .frame(width: size, height: size)
            }
            .allowsHitTesting(false)

            PieFaceReadout(phase: ctx.phase, seconds: ctx.seconds, fontSize: font, color: fc.ink,
                           weight: .semibold, model: model, onTick: onTick)
        }
        .frame(width: size, height: size)
        .modifier(PieFaceRotaryInput(enabled: setup, model: model, size: size, hub: Self.hub, onTick: onTick))
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }

    // MARK: - Drawing (drawCompassFace)

    private static func drawCompassFace(_ gc: GraphicsContext, canvas: CGSize, dial: CGFloat, fc: FaceColors, dark: Bool, sweep: Double) {
        typealias K = PieFaceKit
        let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
        let h = dial / 2
        let arcR = h * 0.935
        let arcW = h * 0.05
        let rimR = h * 0.85
        let plateR = h * 0.815
        let face = fc.face
        let other = K.compassContrast(face)
        K.discShadow(gc, c: c, r: rimR, h: h, dark: dark)
        // Outer time arc on the page.
        let deg = min(max(sweep, 0), 360)
        gc.stroke(K.circle(c, arcR), with: .color(fc.pageAccent.opacity(0.10)), lineWidth: arcW)
        if deg > 0.3 {
            gc.stroke(K.arc(c, arcR, start: -90, sweep: min(deg, 359.9)), with: .color(fc.pageAccent),
                      style: StrokeStyle(lineWidth: arcW, lineCap: .round))
        }
        // Rim and the two halves: dial colour on the left, its contrast on the right.
        gc.fill(K.circle(c, rimR), with: K.metal(c, rimR, dark))
        gc.fill(K.sector(c, plateR, start: 90, sweep: 180), with: .color(face))
        gc.fill(K.sector(c, plateR, start: -90, sweep: 180), with: .color(other))
        gc.fill(K.circle(c, plateR), with: .linearGradient(
            Gradient(colors: [Color.white.opacity(0.10), Color.black.opacity(0), Color.black.opacity(0.10)]),
            startPoint: CGPoint(x: c.x - plateR, y: c.y - plateR), endPoint: CGPoint(x: c.x + plateR, y: c.y + plateR)))
        // The scale, split down the middle so 0 and 30 change colour with the face.
        var leftHalf = gc
        leftHalf.clip(to: Path(CGRect(x: 0, y: -canvas.height, width: c.x, height: canvas.height * 3)))
        K.minuteScale(leftHalf, c: c, r: plateR, ink: K.onColor(face),
                      outer: 0.95, majorIn: 0.84, minorIn: 0.895, numeralAt: 0.705, numeralSize: 0.13)
        var rightHalf = gc
        rightHalf.clip(to: Path(CGRect(x: c.x, y: -canvas.height, width: canvas.width * 2, height: canvas.height * 3)))
        K.minuteScale(rightHalf, c: c, r: plateR, ink: K.onColor(other),
                      outer: 0.95, majorIn: 0.84, minorIn: 0.895, numeralAt: 0.705, numeralSize: 0.13)
        gc.fill(K.circle(c, plateR), with: .radialGradient(
            Gradient(stops: [
                .init(color: Color.black.opacity(0), location: 0),
                .init(color: Color.black.opacity(0), location: 0.9),
                .init(color: Color.black.opacity(0.14), location: 1),
            ]), center: c, startRadius: 0, endRadius: plateR))
        // Hub: silver collar around a raised disc in the dial colour, with a pointer at 0.
        let hubR = h * hub * 2
        let hs = CGPoint(x: c.x, y: c.y + h * 0.03)
        let hubShadow = dark ? 0.5 : 0.25
        gc.fill(K.circle(hs, hubR * 1.25), with: .radialGradient(
            Gradient(stops: [
                .init(color: Color.black.opacity(hubShadow), location: 0),
                .init(color: Color.black.opacity(hubShadow), location: 0.7),
                .init(color: Color.black.opacity(0), location: 1),
            ]), center: hs, startRadius: 0, endRadius: hubR * 1.25))
        gc.fill(K.circle(c, hubR * 1.1), with: K.metal(c, hubR * 1.1, dark))
        K.raisedHub(gc, c: c, r: hubR, h: h, face: face, dark: dark)
        let tip = c.y - hubR * 0.86
        let tw = hubR * 0.13
        var pointer = Path()
        pointer.move(to: CGPoint(x: c.x, y: tip))
        pointer.addLine(to: CGPoint(x: c.x + tw, y: tip + tw * 1.5))
        pointer.addLine(to: CGPoint(x: c.x - tw, y: tip + tw * 1.5))
        pointer.closeSubpath()
        let la = K.lum(fc.accent), lf = K.lum(face)
        gc.fill(pointer, with: .color((la - lf > 0.15 || lf - la > 0.15) ? fc.accent : K.onColor(face)))
        K.handle(gc, p: K.at(c, arcR, -90 + deg), r: h * 0.062, ring: fc.pageAccent)
    }
}

#Preview("Compass") {
    let model = TimerDialModel(initialSeconds: 25 * 60)
    return CompassTimerFace(
        ctx: TimerFaceContext(dialSize: 320, availableWidth: 360, phase: .setup, progress: 1, runGeneration: 0,
                              restartedFromDone: false, remainingMs: 0, configuredSeconds: 1500, animated: true,
                              seconds: model.totalSeconds, palette: TimerPalettes.all[0], pageColor: .white, dark: false),
        model: model, onPrimary: {}, onTick: { _ in }
    )
}
