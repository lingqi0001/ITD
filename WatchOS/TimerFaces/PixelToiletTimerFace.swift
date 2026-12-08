import SwiftUI

// Pixel Toilet ("Flush Timer") face: port of Android PixelToiletTimerDial / drawPixelToilet / drawFlushedPoops.
// Top-down pixel toilet on a 100 x 110 cell grid. The bowl's swirling water is the dial: the arc on the rim shows the
// time, and when time is up the handle drops and the bowl flushes, over and over until restarted.
// Poop sprites are the 40 Android drawables, added to the iOS asset catalog as poop_01 ... poop_40.

struct PixelToiletTimerFace: View {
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

    @State private var anim = PtAnimator()
    @State private var track = PtTrack()
    @State private var activeField = -1
    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let w = ctx.dialSize / 1.1
        let h = w * 1.1
        let setup = ctx.phase == .setup
        let ringing = ctx.phase == .done
        let running = ctx.phase == .running
        let dark = ctx.dark
        let face = ptThemeFace(ctx.palette)
        let acc = ptAccentOf(ctx.palette)
        let target: Double = {
            switch ctx.phase {
            case .setup: return Double(min(ctx.seconds, 3600)) / 3600
            case .done: return 0
            default: return ctx.progress
            }
        }()
        let digits = ringing ? "00:00" : ptDigits(ctx.seconds, showHours: setup)
        let field = activeField

        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !onScreen || scenePhase != .active)) { timeline in
            let f = anim.advance(to: timeline.date, PtAnimator.Inputs(setup: setup, ringing: ringing, running: running, target: target))
            Canvas { gc, sz in
                let digitsOn = !ringing || Int(f.clock * 4) % 2 == 0
                Self.drawPixelToilet(gc, size: sz, acc: acc, face: face, dark: dark, arc: f.arc, swirl: f.swirl, drain: f.drain,
                                     digits: digits, digitsOn: digitsOn, activeField: field, handleDown: f.handleDown,
                                     ticks: f.ticks)
                if f.since >= 0 && f.since <= f.entry + ptFlushSecs {
                    Self.drawFlushedPoops(gc, size: sz, poops: f.poops, inT: f.since, outT: f.since - f.entry,
                                          waterR: ptWaterR * (1 - 0.93 * f.drain))
                }
            }
            .frame(width: w, height: h)
        }
        .frame(width: w, height: h)
        .contentShape(Rectangle())
        .gesture(gesture(width: w, height: h, setup: setup, ringing: ringing, digits: digits), including: .all)
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }

    // MARK: - Gesture

    /// Three inputs share one drag: turning around the bowl sets the time (360 degrees = 60 min), dragging a field of
    /// the digits bumps it, and tapping the tank or handle flushes by hand.
    private func gesture(width: CGFloat, height: CGFloat, setup: Bool, ringing: Bool, digits: String) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                let u = Double(width) / ptW
                let nowMs = Int64(ProcessInfo.processInfo.systemUptime * 1000)
                if track.mode == .none {
                    let px = Double(v.startLocation.x) / u, py = Double(v.startLocation.y) / u
                    let inDigits = abs(px - ptCx) < 22 && abs(py - ptCy) < 7
                    if ptInTank(px, py) {
                        track.mode = ringing ? .ignored : .tank
                        return
                    }
                    if !setup { track.mode = .ignored; return }
                    if inDigits {
                        let ranges = ptFieldRanges(digits)
                        guard !ranges.isEmpty else { track.mode = .ignored; return }
                        var best = 0
                        var bestD = Double.infinity
                        for (i, r) in ranges.enumerated() {
                            let d = (px >= r.lowerBound && px <= r.upperBound) ? 0 : min(abs(px - r.lowerBound), abs(px - r.upperBound))
                            if d < bestD { bestD = d; best = i }
                        }
                        track.mode = .field
                        track.field = best
                        track.accY = 0
                        track.lastY = Double(v.startLocation.y)
                        activeField = best
                    } else {
                        track.mode = .rotary
                        track.last = Self.angle(v.startLocation, u: u)
                        track.lastT = nowMs
                        track.lastTickMs = nil
                    }
                }
                switch track.mode {
                case .field:
                    let stepPx = 11.0
                    track.accY += Double(v.location.y) - track.lastY
                    track.lastY = Double(v.location.y)
                    while track.accY <= -stepPx { track.accY += stepPx; if ptBumpField(model, track.field, 1) { onTick(false) } }
                    while track.accY >= stepPx { track.accY -= stepPx; if ptBumpField(model, track.field, -1) { onTick(false) } }
                case .rotary:
                    let a = Self.angle(v.location, u: u)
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
                default:
                    break
                }
            }
            .onEnded { v in
                switch track.mode {
                case .rotary:
                    model.release()
                case .tank:
                    // A tap, not a drag, on the tank flushes by hand.
                    let dx = Double(v.location.x - v.startLocation.x), dy = Double(v.location.y - v.startLocation.y)
                    if (dx * dx + dy * dy).squareRoot() <= 24 {
                        anim.startManualFlush()
                        onTick(true)
                    }
                default:
                    break
                }
                track = PtTrack()
                activeField = -1
            }
    }

    private static func angle(_ p: CGPoint, u: Double) -> Double {
        atan2(Double(p.y) - ptCy * u, Double(p.x) - ptCx * u) * 180 / .pi
    }

    // MARK: - Drawing

    private static func drawPixelToilet(
        _ gc: GraphicsContext, size: CGSize, acc: Color, face: Color?, dark: Bool,
        arc: Double, swirl: Double, drain: Double, digits: String, digitsOn: Bool, activeField: Int,
        handleDown: Double, ticks: Double
    ) {
        let u = Double(size.width) / ptW

        func cells(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: Color) {
            gc.fill(Path(CGRect(x: x * u, y: y * u, width: w * u + 0.4, height: h * u + 0.4)), with: .color(c))
        }
        /// A filled pixel circle, one row of cells at a time.
        func disc(_ cx: Double, _ cy: Double, _ r: Double, _ c: Color) {
            var path = Path()
            var j = floor(cy - r)
            while j < cy + r {
                let dy = j + 0.5 - cy
                if abs(dy) <= r {
                    let half = (r * r - dy * dy).squareRoot().rounded()
                    if half > 0 { path.addRect(CGRect(x: (cx - half) * u, y: j * u, width: half * 2 * u + 0.4, height: u + 0.4)) }
                }
                j += 1
            }
            gc.fill(path, with: .color(c))
        }
        func pix(_ l: Double, _ t: Double, _ r: Double, _ b: Double, _ radius: Int, _ c: Color) {
            gc.fill(ptPixPath(u, l, t, r, b, radius), with: .color(c))
        }

        // Porcelain takes the theme's face colour (classic white on the glass theme).
        let porcelain = face ?? Color(argb: 0xFFF5F2EC)
        let outline: Color = {
            if face == nil { return dark ? Color(argb: 0xFF0E0E10) : Color(argb: 0xFF2A2A2E) }
            if porcelain.luminance < 0.12 { return Color.lerp(porcelain, .white, 0.3) }
            return Color.lerp(porcelain, .black, 0.6)
        }()
        let porcelainHi = face == nil ? Color.white : ptLift(porcelain, 0.3)
        let porcelainShade = face == nil ? Color(argb: 0xFFD8D2C8) : ptShade(porcelain, 0.14)
        let porcelainDeep = face == nil ? Color(argb: 0xFFBEB7AC) : ptShade(porcelain, 0.26)
        let metal = Color(argb: 0xFFB4B8C0), metalHi = Color(argb: 0xFFE2E5EA)

        // Wall tiles behind.
        let tile = (dark ? Color(argb: 0xFF34343A) : Color(argb: 0xFFDCDDE5)).opacity(0.7)
        for k in 0..<7 {
            let y = 8.0 + Double(k) * 14
            pix(2, y, 16, y + 12, 2, tile)
            pix(84, y, 98, y + 12, 2, tile)
        }
        // Shadow on the floor.
        let gx = 50 * u, gy = 104 * u
        var sg = gc
        sg.translateBy(x: gx, y: gy)
        sg.scaleBy(x: 1, y: 0.22)
        sg.translateBy(x: -gx, y: -gy)
        sg.fill(Path(ellipseIn: CGRect(x: gx - 40 * u, y: gy - 40 * u, width: 80 * u, height: 80 * u)),
                with: .radialGradient(Gradient(colors: [Color.black.opacity(dark ? 0.5 : 0.2), Color.black.opacity(0)]),
                                      center: CGPoint(x: gx, y: gy), startRadius: 0, endRadius: 40 * u))

        // Pedestal under the bowl.
        pix(33, 80, 67, 106, 3, outline)
        pix(34, 81, 66, 105, 2, porcelain)
        cells(58, 82, 7, 22, porcelainShade)
        cells(36, 84, 2, 18, porcelainHi)

        // Tank body, then the lid with its front lip.
        pix(19, 16, 81, 42, 3, outline)
        pix(20, 17, 80, 41, 2, porcelain)
        cells(70, 22, 9, 18, porcelainShade)
        pix(11, 1, 89, 25, 4, outline)
        pix(12, 2, 88, 24, 3, porcelainShade)
        pix(12, 2, 88, 18, 3, porcelain)
        cells(16, 3, 68, 1, porcelainHi)
        // Flush button.
        pix(42, 6, 58, 12, 2, outline)
        pix(43, 7, 57, 11, 2, metal)
        cells(45, 7.5, 10, 1, metalHi)

        // Handle: chrome lever from the tank's side, orange knob; it drops while flushing.
        let pivot = (x: 80.0, y: 28.0)
        let end = (x: 90.0, y: 22.0 + 7 * handleDown)
        pix(76, 25, 82, 31, 2, outline)
        pix(77, 26, 81, 30, 1, metal)
        let steps = 14
        for s in 0...steps {
            let t = Double(s) / Double(steps)
            let qx = pivot.x + (end.x - pivot.x) * t, qy = pivot.y + (end.y - pivot.y) * t
            cells(floor(qx) - 1, floor(qy) - 1, 2.4, 2.4, outline)
        }
        for s in 0...steps {
            let t = Double(s) / Double(steps)
            let qx = pivot.x + (end.x - pivot.x) * t, qy = pivot.y + (end.y - pivot.y) * t
            cells(floor(qx) - 0.5, floor(qy) - 0.5, 1.4, 1.4, metalHi)
        }
        let kex = floor(end.x), key = floor(end.y)
        pix(kex - 3.5, key - 3.5, kex + 3.5, key + 3.5, 2, outline)
        pix(kex - 2.5, key - 2.5, kex + 2.5, key + 2.5, 2, acc)
        cells(kex - 1.5, key - 1.5, 1.5, 1, Color.lerp(acc, .white, 0.45))
        // Ringing marks over the handle.
        if ticks > 0.01 {
            let ox = 92.0, oy = 12.0
            for deg in [-115.0, -70.0, -25.0] {
                let a = deg * .pi / 180
                var line = Path()
                line.move(to: CGPoint(x: (ox + cos(a) * 4) * u, y: (oy + sin(a) * 4) * u))
                line.addLine(to: CGPoint(x: (ox + cos(a) * 9) * u, y: (oy + sin(a) * 9) * u))
                gc.stroke(line, with: .color(acc.opacity(min(ticks, 1))), style: StrokeStyle(lineWidth: 2 * u, lineCap: .square))
            }
        }

        // Bowl: outline, porcelain rim, recessed inner edge.
        disc(ptCx, ptCy, 33.5, outline)
        disc(ptCx, ptCy, 32.5, porcelain)
        // Rim shading: lit top-left, shade bottom-right, done per cell in the ring band.
        let rimOuter = 32.5, rimInner = 25.2
        let lit = min(max(arc, 0), 1) * 360
        do {
            let n0 = Int(floor(ptCx - rimOuter)), n1 = Int(ceil(ptCx + rimOuter))
            let m0 = Int(floor(ptCy - rimOuter)), m1 = Int(ceil(ptCy + rimOuter))
            var batch = PtBatch()
            for j in m0..<m1 {
                for i in n0..<n1 {
                    let dx = Double(i) + 0.5 - ptCx, dy = Double(j) + 0.5 - ptCy
                    let d = (dx * dx + dy * dy).squareRoot()
                    if d > rimOuter || d < rimInner { continue }
                    let rel = ((atan2(dy, dx) * 180 / .pi + 90).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
                    var col: Color?
                    if d >= 27.4 && d <= 30.4 && rel <= lit && lit > 0.5 {
                        // Progress arc on the rim, from twelve o'clock clockwise.
                        col = d > 29.4 ? Color.lerp(acc, .white, 0.25) : acc
                    } else if d < rimInner + 1.2 {
                        col = porcelainDeep
                    } else if dx + dy > 22 {
                        col = porcelainShade
                    } else if dx + dy < -30 && d > rimOuter - 1.5 {
                        col = porcelainHi
                    }
                    if let col { batch.add(col, CGRect(x: Double(i) * u, y: Double(j) * u, width: u + 0.4, height: u + 0.4)) }
                }
            }
            batch.flush(gc)
            // Knob at the end of the arc.
            if lit > 0.5 {
                let a = (lit - 90) * .pi / 180
                let kx = floor(ptCx + cos(a) * 28.9) + 0.5, ky = floor(ptCy + sin(a) * 28.9) + 0.5
                disc(kx, ky, 3.6, outline)
                disc(kx, ky, 2.8, acc)
                disc(kx, ky, 1.8, .white)
            }
        }

        // Water: a spiral quantised into four blues. While flushing, the water pulls in and leaves wet porcelain behind.
        // Water takes the theme accent (the original blues on the glass theme).
        let water: Color? = face == nil ? nil : acc
        let deep = water.map { Color.lerp($0, .black, 0.3) } ?? Color(argb: 0xFF2B66BD)
        let mid = water ?? Color(argb: 0xFF3F86DB)
        let light = water.map { Color.lerp($0, .white, 0.35) } ?? Color(argb: 0xFF79B4F0)
        let foam = water.map { Color.lerp($0, .white, 0.65) } ?? Color(argb: 0xFFB9DCFA)
        let core = water.map { Color.lerp($0, .black, 0.5) } ?? Color(argb: 0xFF1F4F9E)
        let wet = water.map { Color.lerp(porcelain, $0, 0.2) } ?? Color(argb: 0xFFDCE8F4)
        let digitFill = water.map { Color.lerp($0, .white, 0.88) } ?? Color(argb: 0xFFE6F3FF)
        let rw = ptWaterR * (1 - 0.93 * drain)
        do {
            let n0 = Int(floor(ptCx - ptWaterR)), n1 = Int(ceil(ptCx + ptWaterR))
            let m0 = Int(floor(ptCy - ptWaterR)), m1 = Int(ceil(ptCy + ptWaterR))
            var batch = PtBatch()
            for j in m0..<m1 {
                for i in n0..<n1 {
                    let dx = Double(i) + 0.5 - ptCx, dy = Double(j) + 0.5 - ptCy
                    let d = (dx * dx + dy * dy).squareRoot()
                    if d > ptWaterR { continue }
                    let col: Color
                    if d > rw { col = wet } else {
                        let a = atan2(dy, dx)
                        let v = sin(2 * a - d * 0.33 + swirl)
                        if d < 3.2 { col = core }
                        else if v > 0.62 { col = light }
                        else if v > 0.05 { col = mid }
                        else if v > -0.55 { col = deep }
                        else { col = mid }
                    }
                    batch.add(col, CGRect(x: Double(i) * u, y: Double(j) * u, width: u + 0.4, height: u + 0.4))
                }
            }
            batch.flush(gc)
        }
        // Glint on the water, top-left.
        if rw > 12 {
            cells(34, 42, 4, 1, foam); cells(33, 43, 2, 2, foam); cells(36, 41, 2, 1, Color.white.opacity(0.8))
        }
        // Bubbles riding the swirl.
        for b in 0..<6 {
            let r = min(8 + Double(b) * 2.6, rw - 2.5)
            if r < 3 { continue }
            let a = Double(b) * 1.05 + swirl * (0.35 + 0.05 * Double(b))
            let bx = floor(ptCx + cos(a) * r), by = floor(ptCy + sin(a) * r)
            let bc = Color.white.opacity(0.85)
            cells(bx, by - 1, 1, 1, bc); cells(bx - 1, by, 1, 1, bc); cells(bx + 1, by, 1, 1, bc); cells(bx, by + 1, 1, 1, bc)
        }

        // Time: pale blue pixel digits with a dark blue outline.
        let (p, x0) = ptDigitsLayout(digits)
        let top = ptCy - 2.5 * p
        if digitsOn {
            let shade = water.map { Color.lerp($0, .black, 0.62) } ?? Color(argb: 0xFF173F80)
            for o in [(-p, 0.0), (p, 0.0), (0.0, -p), (0.0, p), (p, p)] {
                drawPixelText(gc, digits, x0: (x0 + o.0) * u, top: (top + o.1) * u, p: p * u, color: shade)
            }
            drawPixelText(gc, digits, x0: x0 * u, top: top * u, p: p * u, color: digitFill)
        }
        let ranges = ptFieldRanges(digits)
        if activeField >= 0, activeField < ranges.count {
            let r = ranges[activeField]
            cells(r.lowerBound, top + 5 * p + p * 0.8, r.upperBound - r.lowerBound, p * 0.6, digitFill)
        }
    }

    private static func drawPixelText(_ gc: GraphicsContext, _ text: String, x0: Double, top: Double, p: Double, color: Color) {
        var x = x0
        var path = Path()
        for ch in text {
            guard let g = ptGlyphs[ch] else { continue }
            for (r, row) in g.enumerated() {
                for (c, b) in Array(row).enumerated() where b == "#" {
                    path.addRect(CGRect(x: x + Double(c) * p, y: top + Double(r) * p, width: p + 0.4, height: p + 0.4))
                }
            }
            x += Double(g[0].count + 1) * p
        }
        gc.fill(path, with: .color(color))
    }

    /// Poops slide in from under the rim, bob a little, then get dragged down unevenly: each starts at its own moment and
    /// pace, speeds up as it nears the hole, wobbles and tumbles on the way, and sinks out of sight in the middle.
    /// `inT` is seconds since the tap, `outT` seconds since the handle went down (negative before).
    private static func drawFlushedPoops(_ gc: GraphicsContext, size: CGSize, poops: [PtPoop], inT: Double, outT: Double, waterR: Double) {
        if poops.isEmpty { return }
        let u = Double(size.width) / ptW
        func smooth(_ x: Double) -> Double { let t = min(max(x, 0), 1); return t * t * (3 - 2 * t) }
        func backOut(_ x: Double) -> Double { let c = 1.6; let y = min(max(x, 0), 1) - 1; return 1 + (c + 1) * y * y * y + c * y * y }
        let clipR = outT > 0 ? min(ptRimInner, waterR + 1.5) : ptRimInner
        var cg = gc
        cg.clip(to: Path(ellipseIn: CGRect(x: (ptCx - clipR) * u, y: (ptCy - clipR) * u, width: clipR * 2 * u, height: clipR * 2 * u)))
        for p in poops {
            // Entry: from just outside the rim, along its own heading, overshooting a touch as it settles.
            if inT < p.inDelay { continue }
            let ein = backOut((inT - p.inDelay) / 0.65)
            let edgeR = ptRimInner + p.height * 0.7
            var a = p.angle - p.inDrift * (1 - ein)
            var r = edgeR + (p.radius - edgeR) * ein
            // Idle bob on the surface.
            let bob = sin(inT * p.wobFreq * 0.6 + p.wobPhase)
            var sc = 1 + 0.04 * bob
            var rot = p.spin + 8 * bob
            var alpha = 1.0
            if outT > 0 {
                // Water starts pulling everything a little before this poop really lets go.
                let e = min(max((outT - p.outDelay) * p.outSpeed / 0.95, 0), 1)
                let pull = e * e * (1.4 - 0.4 * e)   // slow start, accelerating
                let surge = 0.12 * smooth(outT / 0.4) * (1 - e)
                let rr = p.radius * (1 - pull) * (1 - surge)
                // Turbulence: irregular radial jostle and lateral slosh, fading as it gets sucked in.
                let jostle = (sin(outT * p.wobFreq + p.wobPhase) * 1.6 + sin(outT * p.wobFreq * 2.3 + p.wobPhase * 1.7) * 0.8) * (1 - pull)
                // Stay inside the shrinking water.
                r = min(max(rr + jostle, 0), max(waterR - p.height * 0.3, 0))
                // Swirl speeds up toward the drain (closer = faster), with uneven gusts.
                a = p.angle + p.swirl * pull * (1 + pull) / 2 + 0.25 * sin(outT * 2.1 + p.wobPhase) * (1 - pull)
                    + 0.6 * smooth(outT / 0.6) * (p.swirl / 6)
                let sink = smooth((e - 0.62) / 0.38)
                sc = (1 - 0.92 * sink) * (1 + 0.06 * sin(outT * p.wobFreq * 1.4 + p.wobPhase))
                alpha = 1 - smooth((e - 0.85) / 0.15)
                rot = p.spin + p.tumble * outT * (0.4 + pull) + 18 * sin(outT * p.wobFreq + p.wobPhase)
                if alpha <= 0.01 || sc <= 0.03 { continue }
            }
            let cx = ptCx + cos(a) * r, cy = ptCy + sin(a) * r
            let resolved = cg.resolve(Image(String(format: "poop_%02d", p.sprite + 1)).interpolation(.none))
            let isz = resolved.size
            if isz.width <= 0 || isz.height <= 0 { continue }
            let h = p.height * sc
            let w = h * Double(isz.width) / Double(isz.height)
            let dw = max((w * u).rounded(), 1), dh = max((h * u).rounded(), 1)
            var ig = cg
            ig.opacity = alpha
            ig.translateBy(x: cx * u, y: cy * u)
            ig.rotate(by: .degrees(rot))
            ig.draw(resolved, in: CGRect(x: -dw / 2, y: -dh / 2, width: dw, height: dh))
        }
    }
}

// MARK: - Constants and layout helpers

private let ptW = 100.0
private let ptH = 110.0
private let ptCx = 50.0
private let ptCy = 58.0
private let ptWaterR = 24.0
private let ptFlushSecs = 3.0
/// Time the poops take to drift in from under the rim before the handle goes down.
private let ptEntrySecs = 1.15
/// Inner edge of the rim: poops are clipped to it so they slide out from under the porcelain.
private let ptRimInner = 25.2
/// When time is up: a fresh batch of poops drifts in, then gets flushed, over and over.
private let ptRingCycle = ptEntrySecs + ptFlushSecs

private let ptGlyphs: [Character: [String]] = [
    "0": ["###", "#.#", "#.#", "#.#", "###"],
    "1": [".#.", "##.", ".#.", ".#.", "###"],
    "2": ["###", "..#", "###", "#..", "###"],
    "3": ["###", "..#", "###", "..#", "###"],
    "4": ["#.#", "#.#", "###", "..#", "..#"],
    "5": ["###", "#..", "###", "..#", "###"],
    "6": ["###", "#..", "###", "#.#", "###"],
    "7": ["###", "..#", "..#", ".#.", ".#."],
    "8": ["###", "#.#", "###", "#.#", "###"],
    "9": ["###", "#.#", "###", "..#", "###"],
    "H": ["#.#", "#.#", "###", "#.#", "#.#"],
    ":": [".", "#", ".", "#", "."],
]

private let ptSpriteCount = 40

private func ptGlyphW(_ ch: Character) -> Int { ch == ":" ? 1 : 3 }
private func ptTextUnits(_ t: String) -> Int { t.reduce(0) { $0 + ptGlyphW($1) + 1 } - 1 }

/// Font pixel size and left edge (cells) of the time on the water.
private func ptDigitsLayout(_ text: String) -> (Double, Double) {
    let units = Double(ptTextUnits(text))
    let p = min(2, 40 / units)
    return (p, ptCx - units * p / 2)
}

private func ptFieldRanges(_ text: String) -> [ClosedRange<Double>] {
    let (p, x0) = ptDigitsLayout(text)
    var out: [ClosedRange<Double>] = []
    var x = x0
    var start = -1.0
    for ch in text {
        if ch == ":" {
            if start >= 0 { out.append(start...(x - p)) }
            start = -1
        } else if start < 0 { start = x }
        x += Double(ptGlyphW(ch) + 1) * p
    }
    if start >= 0 { out.append(start...(x - p)) }
    return out
}

private func ptDigits(_ seconds: Int, showHours: Bool) -> String {
    let h = seconds / 3600, m = (seconds / 60) % 60, s = seconds % 60
    return (showHours || h > 0) ? String(format: "%02d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
}

private func ptBumpField(_ model: TimerDialModel, _ field: Int, _ dir: Int) -> Bool {
    let t = model.totalSeconds
    var h = t / 3600, m = (t / 60) % 60, s = t % 60
    switch field {
    case 0: h = (h + dir + 25) % 25
    case 1: m = (m + dir + 60) % 60
    default: s = (s + dir + 60) % 60
    }
    let n = min(max(h * 3600 + m * 60 + s, 1), 24 * 3600)
    if n == t { return false }
    model.setTotal(n)
    return true
}

/// Tank lid, flush button and handle: tapping here flushes by hand.
private func ptInTank(_ x: Double, _ y: Double) -> Bool {
    // Never the bowl itself: the rim is where the time is turned.
    let dx = x - ptCx, dy = y - ptCy
    if dx * dx + dy * dy < 35 * 35 { return false }
    return (y < 43 && x >= 10 && x <= 90) || (x >= 74 && x <= 96 && y < 34)
}

/// Water level during one flush cycle (0 = full, 1 = drained): pours out, sits empty a moment, then refills.
private func ptDrain(_ t: Double) -> Double {
    func sm(_ x: Double) -> Double { let k = min(max(x, 0), 1); return k * k * (3 - 2 * k) }
    if t < 0.4 { return sm(t / 0.4) }
    if t < 0.55 { return 1 }
    return 1 - sm((t - 0.55) / 0.4)
}

/// A rounded rectangle whose corners step in whole cells (Android pixPath). Coordinates in cells, `u` = cell size in px.
private func ptPixPath(_ u: Double, _ l: Double, _ t: Double, _ rt: Double, _ bt: Double, _ radius: Int) -> Path {
    let r = max(min(radius, Int(min(rt - l, bt - t) / 2)), 0)
    func inset(_ i: Int) -> Double {
        if i >= r { return 0 }
        let q = Double(r - i) - 0.5
        return (Double(r) - (Double(r * r) - q * q).squareRoot()).rounded()
    }
    func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * u, y: y * u) }
    var p = Path()
    p.move(to: pt(l + inset(0), t))
    p.addLine(to: pt(rt - inset(0), t))
    for i in 0..<r {
        p.addLine(to: pt(rt - inset(i), t + Double(i) + 1))
        p.addLine(to: pt(rt - inset(i + 1), t + Double(i) + 1))
    }
    p.addLine(to: pt(rt, bt - Double(r)))
    for j in stride(from: r - 1, through: 0, by: -1) {
        p.addLine(to: pt(rt - inset(j), bt - Double(j) - 1))
        p.addLine(to: pt(rt - inset(j), bt - Double(j)))
    }
    p.addLine(to: pt(l + inset(0), bt))
    for j in 0..<r {
        p.addLine(to: pt(l + inset(j), bt - Double(j) - 1))
        p.addLine(to: pt(l + inset(j + 1), bt - Double(j) - 1))
    }
    p.addLine(to: pt(l, t + Double(r)))
    for i in stride(from: r - 1, through: 0, by: -1) {
        p.addLine(to: pt(l + inset(i), t + Double(i) + 1))
        p.addLine(to: pt(l + inset(i), t + Double(i)))
    }
    p.closeSubpath()
    return p
}

// MARK: - Theme colours

private func ptBodyAccent(_ p: TimerPalette) -> Color {
    if p.accent.luminance > 0.6, p.solid, let disc = p.disc { return disc }
    return p.accent
}

private func ptThemeFace(_ p: TimerPalette) -> Color? { p.solid ? p.disc : nil }

private func ptInkOn(_ p: TimerPalette, _ surface: Color) -> Color {
    if p.solid, let t = p.text, abs(t.luminance - surface.luminance) >= 0.3 { return t }
    return surface.luminance > 0.55 ? Color(argb: 0xFF1C1C1E) : .white
}

private func ptShade(_ c: Color, _ k: Double) -> Color {
    c.luminance < 0.12 ? Color.lerp(c, .white, k * 0.5) : Color.lerp(c, .black, k)
}

private func ptLift(_ c: Color, _ k: Double) -> Color { Color.lerp(c, .white, k) }

/// Handle knob, rim arc and water colour: the accent, kept visible against the theme's porcelain.
private func ptAccentOf(_ p: TimerPalette) -> Color {
    if let face = ptThemeFace(p) {
        return abs(p.accent.luminance - face.luminance) >= 0.18 ? p.accent : ptInkOn(p, face)
    }
    return ptBodyAccent(p)
}

/// Collects cells per colour so each colour is filled as a single path.
private struct PtBatch {
    private var order: [(Color, Path)] = []
    private var index: [Color: Int] = [:]

    mutating func add(_ col: Color, _ rect: CGRect) {
        if let k = index[col] { order[k].1.addRect(rect) } else {
            index[col] = order.count
            var p = Path()
            p.addRect(rect)
            order.append((col, p))
        }
    }

    func flush(_ gc: GraphicsContext) {
        for (col, path) in order { gc.fill(path, with: .color(col)) }
    }
}

// MARK: - Poops

/// One poop floating in the bowl during a flush: where it starts and how big it is, in cells.
private struct PtPoop {
    let sprite: Int
    let angle: Double
    let radius: Double
    let height: Double
    let spin: Double
    /// Entry: start delay (s) and how far round the bowl it drifts while coming in (rad).
    let inDelay: Double
    let inDrift: Double
    /// Flush: start delay (s), how fast it goes down, how much it swirls, its wobble and tumble.
    let outDelay: Double
    let outSpeed: Double
    let swirl: Double
    let wobPhase: Double
    let wobFreq: Double
    let tumble: Double
}

/// 0-10 distinct poops (out of all sprites) scattered over the water, kept a little apart.
private func ptRandomPoops() -> [PtPoop] {
    let count = Int.random(in: 0...10)
    let sprites = Array(0..<ptSpriteCount).shuffled().prefix(count)
    var out: [PtPoop] = []
    for sp in sprites {
        var best: PtPoop?
        for _ in 0..<12 {
            let h = 7 + Double.random(in: 0..<1) * 3
            func r(_ a: Double, _ b: Double) -> Double { a + Double.random(in: 0..<1) * (b - a) }
            let cand = PtPoop(
                sprite: sp, angle: r(0, 2 * .pi), radius: Double.random(in: 0..<1).squareRoot() * (ptWaterR - h * 0.75),
                height: h, spin: r(-20, 20),
                inDelay: r(0, 0.45), inDrift: r(-0.5, 0.5),
                outDelay: r(0, 0.22), outSpeed: r(0.85, 1.25), swirl: r(3.2, 6.5),
                wobPhase: r(0, 6.28), wobFreq: r(3, 7), tumble: r(-260, 260))
            best = cand
            let cx = cos(cand.angle) * cand.radius, cy = sin(cand.angle) * cand.radius
            let apart = out.allSatisfy { o in
                let dx = cos(o.angle) * o.radius - cx, dy = sin(o.angle) * o.radius - cy
                return dx * dx + dy * dy > 49
            }
            if apart { break }
        }
        if let best { out.append(best) }
    }
    return out
}

// MARK: - State

private struct PtTrack {
    enum Mode { case none, ignored, rotary, field, tank }
    var mode: Mode = .none
    var field = 0
    var accY = 0.0
    var lastY = 0.0
    var last = 0.0
    var lastT: Int64 = 0
    var lastTickMs: Int64? = nil
}

/// Arc spring, swirl and clock, the manual flush and the ringing flush cycle. Stepped from the TimelineView each frame.
private final class PtAnimator {
    struct Inputs {
        var setup: Bool
        var ringing: Bool
        var running: Bool
        var target: Double
    }

    struct Frame {
        var arc = 0.0
        var swirl = 0.0
        var clock = 0.0
        var drain = 0.0
        var handleDown = 0.0
        var ticks = 0.0
        var since = -1.0
        var entry = 0.0
        var poops: [PtPoop] = []
    }

    private var initialized = false
    private var lastTime: TimeInterval = 0
    private var arc = 0.0
    private var arcVel = 0.0
    private var swirl = 0.0
    private var clock = 0.0
    private var flushAt = -1.0
    private var poops: [PtPoop] = []
    private var ringCycle = -1
    private var ringPoops: [PtPoop] = []
    private var wasRinging = false
    private var ticksAlpha = 0.0
    private var frame = Frame()

    /// Tap on the tank or handle: a fresh batch of poops drifts in, then the bowl flushes.
    func startManualFlush() {
        poops = ptRandomPoops()
        flushAt = clock
    }

    func advance(to date: Date, _ i: Inputs) -> Frame {
        let now = date.timeIntervalSinceReferenceDate
        if !initialized {
            initialized = true
            arc = i.target
            ticksAlpha = (i.setup || i.ringing) ? 1 : 0
            lastTime = now
            wasRinging = i.ringing
            if i.ringing { clock = 0 }
        }
        let raw = now - lastTime
        lastTime = now
        if raw > 0 {
            let dt = min(max(raw, 0.001), 0.05)
            // Restart the flush cycle from the top each time the timer finishes.
            if i.ringing && !wasRinging { clock = 0; flushAt = -1; poops = [] }
            wasRinging = i.ringing

            ClassicDialAnimator.spring(&arc, &arcVel, target: i.target,
                                       damping: i.setup ? 0.8 : 0.85, stiffness: i.setup ? 500 : 160, dt: min(raw, 0.1))
            let since0 = clock - flushAt - (poops.isEmpty ? 0 : ptEntrySecs)
            let flushing: Bool = i.ringing
                ? clock.truncatingRemainder(dividingBy: ptRingCycle) >= ptEntrySecs
                : (flushAt >= 0 && since0 >= 0 && since0 <= ptFlushSecs)
            swirl += dt * (flushing ? 7 : ((i.ringing || i.running) ? 1.3 : 0.5))
            clock += dt
            // Tick marks fade over 260 ms.
            let goal: Double = (i.setup || i.ringing) ? 1 : 0
            let step = raw / 0.26
            ticksAlpha = ticksAlpha < goal ? min(ticksAlpha + step, goal) : max(ticksAlpha - step, goal)
        }

        // Flush cycle while ringing: handle down, water swirls out and the bowl refills, every 4 s.
        // Manual flush: the poops drift in first (entry), then the handle drops and the bowl flushes.
        if i.ringing {
            let c = Int(clock / ptRingCycle)
            if c != ringCycle { ringCycle = c; ringPoops = ptRandomPoops() }
        } else { ringCycle = -1 }
        let batch = i.ringing ? ringPoops : poops
        let entry = i.ringing ? ptEntrySecs : (poops.isEmpty ? 0 : ptEntrySecs)
        let since: Double = {
            if i.ringing { return clock.truncatingRemainder(dividingBy: ptRingCycle) }
            if flushAt >= 0 { return clock - flushAt }
            return -1
        }()
        let flushT = since >= entry ? (since - entry) / ptFlushSecs : -1
        let flushingNow = flushT >= 0 && flushT <= 1
        let t = flushingNow ? flushT : 0
        let drain = flushingNow ? ptDrain(t) : 0
        let handleDown = (flushingNow && t < 0.3) ? 1.0 : 0.0
        let ticks = ticksAlpha * (i.ringing ? (handleDown > 0 ? 1 : 0.4) : 1)
        frame = Frame(arc: arc, swirl: swirl, clock: clock, drain: drain, handleDown: handleDown, ticks: ticks,
                      since: since, entry: entry, poops: batch)
        return frame
    }
}
