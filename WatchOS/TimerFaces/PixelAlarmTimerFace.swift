import SwiftUI

// Pixel Alarm face: port of Android PixelAlarmTimerDial / drawPixelAlarm / drawSevenSeg (TimerFacesNovelty.kt).
// A little LCD alarm clock on a 100-cell-wide grid (80 cells tall). `smooth` draws the same device as the
// glossy LCD clock (LcdAlarmTimerFace wires it that way, exactly like Android's `smooth = face == LcdAlarm`).

struct PixelAlarmTimerFace: View {
    let ctx: TimerFaceContext
    let model: TimerDialModel
    let onPrimary: () -> Void
    let onTick: (Bool) -> Void
    let smooth: Bool

    init(ctx: TimerFaceContext, model: TimerDialModel, onPrimary: @escaping () -> Void, onTick: @escaping (Bool) -> Void) {
        self.init(ctx: ctx, model: model, onPrimary: onPrimary, onTick: onTick, smooth: false)
    }

    init(ctx: TimerFaceContext, model: TimerDialModel, onPrimary: @escaping () -> Void, onTick: @escaping (Bool) -> Void, smooth: Bool) {
        self.ctx = ctx
        self.model = model
        self.onPrimary = onPrimary
        self.onTick = onTick
        self.smooth = smooth
    }

    @State private var pressed: PxaKey? = nil
    @State private var dragging = false
    /// The field -/+ and drags adjust while setting: 0 = hours, 1 = minutes, 2 = seconds. Tap a field to pick it.
    @State private var field = 1
    @State private var touch = PxaTouch()
    @State private var repeatTask: Task<Void, Never>? = nil
    @State private var fader = PxaFader()
    @State private var onScreen = false
    @State private var recentChange = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let setup = ctx.phase == .setup
        let ringing = ctx.phase == .done
        let col = PxaColors(palette: ctx.palette, dark: ctx.dark)
        // Never wider than the space it is given: a fixed 180pt floor made small previews (skin cards,
        // Watch picker tiles, the Watch timer page) draw the device far larger than its slot.
        let w = min(ctx.dialSize * 1.18, max(ctx.availableWidth - 40, ctx.dialSize))
        let h = w * 0.8
        let animating = setup || ringing || recentChange

        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !onScreen || scenePhase != .active || !animating)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            // Ringing: buzz for half a second, rest for half, with the digits flashing.
            let ringT: Double = ringing ? now.truncatingRemainder(dividingBy: 1) : 0
            let ticksAlpha = fader.value(target: (setup || ringing) ? 1 : 0, now: now)
            let blocks: Double = setup ? Double(min(ctx.seconds, 3600)) / 3600 : (ringing ? 0 : ctx.progress)
            let digits = ringing ? "00:00" : pxaDigits(ctx.seconds, showHours: setup)
            let colonOn = ctx.phase != .running || (ctx.remainingMs % 1000) >= 500
            let digitsOn = !ringing || Int(ringT * 4) % 2 == 0
            // The selected field blinks while idle and holds steady while it is being changed.
            let blinkT: Double = setup ? now.truncatingRemainder(dividingBy: 1) : 0
            let adjusting = dragging || pressed == .minus || pressed == .plus
            let selected = setup ? field : -1
            let selectedOn = adjusting || blinkT < 0.65
            let label: String = {
                switch ctx.phase {
                case .paused: return "PAUSED"
                case .done: return "TIME UP!"
                default: return "COUNTDOWN"
                }
            }()
            let pulse: Double = ringing ? (ringT < 0.5 ? 1 : 0.35) : 0
            let tilt: Double = (ringing && ringT < 0.5) ? sin(ringT * 2 * .pi * 7) * 2.2 : 0
            let pressedNow = pressed
            let running = ctx.phase == .running
            let dark = ctx.dark
            let smooth = self.smooth

            Canvas { gc, size in
                let p = PxaPainter(gc: gc, u: size.width / 100, smooth: smooth, col: col)
                p.draw(digits: digits, colonOn: colonOn, digitsOn: digitsOn, blocks: blocks, label: label,
                       pressed: pressedNow, running: running, editable: setup, selectedField: selected,
                       selectedOn: selectedOn,
                       ticks: ticksAlpha * (ringing ? (0.35 + 0.65 * pulse) : 1), tickPulse: pulse, dark: dark)
            }
            .frame(width: w, height: h)
            .rotationEffect(.degrees(tilt), anchor: UnitPoint(x: 0.5, y: 0.95))
        }
        .frame(width: w, height: h)
        .contentShape(Rectangle())
        .gesture(dialGesture(w: w, h: h, setup: setup, digits: ringing ? "00:00" : pxaDigits(ctx.seconds, showHours: setup)))
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false; repeatTask?.cancel(); repeatTask = nil }
        .onChange(of: ctx.phase) { _, _ in
            recentChange = true
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                recentChange = false
            }
            if ctx.phase != .setup { stopRepeat() }
        }
    }

    // MARK: - Gesture

    /// -/+ change only the selected field and wrap within it, like setting a digital clock.
    private func step(_ dir: Int) {
        if pxaBumpField(model, field: field, dir: dir) { onTick(false) }
    }

    private func stopRepeat() {
        repeatTask?.cancel()
        repeatTask = nil
    }

    /// Holding -/+ repeats, then speeds up.
    private func startRepeat(_ dir: Int) {
        stopRepeat()
        repeatTask = Task { @MainActor in
            step(dir)
            try? await Task.sleep(nanoseconds: 420_000_000)
            var n = 0
            while !Task.isCancelled {
                step(dir)
                n += 1
                try? await Task.sleep(nanoseconds: n > 14 ? 40_000_000 : 85_000_000)
            }
        }
    }

    private func dialGesture(w: CGFloat, h: CGFloat, setup: Bool, digits: String) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                let u = w / 100
                if !touch.began {
                    touch = PxaTouch()
                    touch.began = true
                    guard let key = pxaHit(CGPoint(x: v.startLocation.x / u, y: v.startLocation.y / u)) else { return }
                    if key == .screen {
                        // Touching the screen picks the field under the finger; dragging up/down then changes it.
                        if !setup { return }
                        let area = CGRect(x: 15 * u, y: 24 * u, width: 70 * u, height: 21 * u)
                        let picked = pxaFieldAt(digits, pxaSegLayout(digits, area: area), x: v.startLocation.x)
                        if picked != field { field = picked; onTick(false) }
                        touch.screen = true
                        touch.lastY = v.startLocation.y
                    } else {
                        if (key == .minus || key == .plus) && !setup { return }
                        touch.key = key
                        pressed = key
                        if key == .plus { startRepeat(1) } else if key == .minus { startRepeat(-1) }
                        return
                    }
                }
                guard touch.screen, setup else { return }
                let stepPx: CGFloat = 11
                touch.acc += v.location.y - touch.lastY
                touch.lastY = v.location.y
                if abs(touch.acc) > 4 { dragging = true }
                while touch.acc <= -stepPx { touch.acc += stepPx; step(1) }
                while touch.acc >= stepPx { touch.acc -= stepPx; step(-1) }
            }
            .onEnded { v in
                let key = touch.key
                touch = PxaTouch()
                dragging = false
                stopRepeat()
                if pressed != nil { pressed = nil }
                guard let key else { return }
                if CGRect(x: 0, y: 0, width: w, height: h).contains(v.location) {
                    switch key {
                    case .play: onTick(true); onPrimary()
                    case .top: onTick(true)
                    default: break
                    }
                }
            }
    }
}

// MARK: - Touch / fade bookkeeping

fileprivate enum PxaKey { case top, minus, plus, play, screen }

fileprivate struct PxaTouch {
    var began = false
    var key: PxaKey? = nil
    var screen = false
    var lastY: CGFloat = 0
    var acc: CGFloat = 0
}

/// animateFloatAsState(tween(260)) equivalent, stepped from the timeline.
fileprivate final class PxaFader {
    private var from: Double = 0
    private var target: Double = 0
    private var start: TimeInterval = 0
    private var current: Double = 0
    private var initialized = false

    func value(target t: Double, now: TimeInterval) -> Double {
        if !initialized { initialized = true; from = t; target = t; current = t; start = now; return t }
        if t != target {
            from = current
            target = t
            start = now
        }
        let p = min(max((now - start) / 0.26, 0), 1)
        current = from + (target - from) * ClassicDialAnimator.fastOutSlowIn(p)
        return current
    }
}

// MARK: - Layout helpers (grid cells)

fileprivate let pxaTopBtn = CGRect(x: 36, y: 0, width: 28, height: 6)
fileprivate let pxaMinus = CGRect(x: 38, y: 61, width: 16, height: 9)
fileprivate let pxaPlus = CGRect(x: 57, y: 61, width: 16, height: 9)
fileprivate let pxaPlay = CGRect(x: 76, y: 61, width: 16, height: 9)
fileprivate let pxaLcd = CGRect(x: 11, y: 14, width: 78, height: 40)

fileprivate func pxaHit(_ p: CGPoint) -> PxaKey? {
    func hit(_ r: CGRect, _ m: CGFloat) -> Bool {
        p.x >= r.minX - m && p.x <= r.maxX + m && p.y >= r.minY - m && p.y <= r.maxY + m
    }
    if hit(pxaPlay, 1.5) { return .play }
    if hit(pxaPlus, 1.5) { return .plus }
    if hit(pxaMinus, 1.5) { return .minus }
    if hit(pxaTopBtn, 1.5) { return .top }
    if hit(pxaLcd, 0) { return .screen }
    return nil
}

/// HH:MM:SS while setting (all three fields are editable) and from an hour up; MM:SS otherwise.
fileprivate func pxaDigits(_ seconds: Int, showHours: Bool) -> String {
    let h = seconds / 3600, m = (seconds / 60) % 60, s = seconds % 60
    return (showHours || h > 0) ? String(format: "%02d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
}

/// Steps one field of h:mm:ss (0 = hours, 1 = minutes, 2 = seconds), wrapping within it. True if the time changed.
fileprivate func pxaBumpField(_ model: TimerDialModel, field: Int, dir: Int) -> Bool {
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

/// Where each character of a seven-segment string lands inside an area (px).
fileprivate struct PxaSegLayout {
    var xs: [CGFloat]
    var ws: [CGFloat]
    var y: CGFloat
    var dh: CGFloat
}

fileprivate func pxaSegLayout(_ text: String, area: CGRect) -> PxaSegLayout {
    let chars = Array(text)
    let wDigit: CGFloat = 0.56, gapK: CGFloat = 0.14, colonK: CGFloat = 0.24
    var units: CGFloat = 0
    for (i, ch) in chars.enumerated() {
        units += ch == ":" ? colonK : wDigit
        if i < chars.count - 1 { units += gapK }
    }
    let dh = min(area.height, area.width / units)
    var xs = [CGFloat](repeating: 0, count: chars.count)
    var ws = [CGFloat](repeating: 0, count: chars.count)
    var x = area.midX - units * dh / 2
    for (i, ch) in chars.enumerated() {
        xs[i] = x
        ws[i] = (ch == ":" ? colonK : wDigit) * dh
        x += ws[i] + (i < chars.count - 1 ? gapK * dh : 0)
    }
    return PxaSegLayout(xs: xs, ws: ws, y: area.midY - dh / 2, dh: dh)
}

/// Horizontal extent (px) of each colon-separated field.
fileprivate func pxaFieldRanges(_ text: String, _ l: PxaSegLayout) -> [ClosedRange<CGFloat>] {
    let chars = Array(text)
    var out: [ClosedRange<CGFloat>] = []
    var start = -1
    for i in 0...chars.count {
        if i == chars.count || chars[i] == ":" {
            if start >= 0 { out.append(l.xs[start]...(l.xs[i - 1] + l.ws[i - 1])) }
            start = -1
        } else if start < 0 {
            start = i
        }
    }
    return out
}

/// The field under x, or the nearest one.
fileprivate func pxaFieldAt(_ text: String, _ l: PxaSegLayout, x: CGFloat) -> Int {
    let ranges = pxaFieldRanges(text, l)
    var best = 0
    var bestD = CGFloat.greatestFiniteMagnitude
    for (i, r) in ranges.enumerated() {
        let d: CGFloat = r.contains(x) ? 0 : min(abs(x - r.lowerBound), abs(x - r.upperBound))
        if d < bestD { bestD = d; best = i }
    }
    return best
}

// MARK: - Colours (Android pixelColorsOf)

fileprivate func pxaLum(_ c: Color) -> Double { c.luminance }

fileprivate func pxaShade(_ c: Color, _ k: Double) -> Color {
    pxaLum(c) < 0.12 ? Color.lerp(c, .white, k * 0.5) : Color.lerp(c, .black, k)
}

fileprivate func pxaLift(_ c: Color, _ k: Double) -> Color { Color.lerp(c, .white, k) }

fileprivate struct PxaColors {
    var outline: Color, body: Color, bodyHi: Color, bodyShade: Color, bezel: Color, frame: Color
    var lcdTop: Color, lcdBottom: Color, ink: Color
    var accent: Color, accentHi: Color, accentShade: Color
    var key: Color, keyShade: Color, keyInk: Color, grille: Color

    init(palette p: TimerPalette, dark: Bool) {
        let lcdTop = Color(argb: 0xFFBDC9AB), lcdBottom = Color(argb: 0xFFA7B694), lcdInk = Color(argb: 0xFF1C261C)
        if p.solid, let face = p.disc {
            // themeAccentOn / themeInkOn
            func inkOn(_ surface: Color) -> Color {
                if p.solid, let t = p.text, abs(pxaLum(t) - pxaLum(surface)) >= 0.3 { return t }
                return pxaLum(surface) > 0.55 ? Color(argb: 0xFF1C1C1E) : .white
            }
            let acc: Color = abs(pxaLum(p.accent) - pxaLum(face)) >= 0.18 ? p.accent : inkOn(face)
            let deep = pxaLum(face) < 0.12
            let key = pxaLift(face, deep ? 0.12 : 0.4)
            self.outline = deep ? Color.lerp(face, .white, 0.28) : Color.lerp(face, .black, 0.45)
            self.body = face
            self.bodyHi = pxaLift(face, deep ? 0.16 : 0.3)
            self.bodyShade = pxaShade(face, 0.22)
            self.bezel = pxaShade(face, 0.12)
            self.frame = Color.lerp(face, .black, 0.55)
            self.lcdTop = lcdTop; self.lcdBottom = lcdBottom; self.ink = lcdInk
            self.accent = acc
            self.accentHi = Color.lerp(acc, .white, 0.32)
            self.accentShade = Color.lerp(acc, .black, 0.26)
            self.key = key
            self.keyShade = pxaShade(face, 0.26)
            self.keyInk = inkOn(key)
            self.grille = pxaShade(face, 0.4)
        } else {
            // bodyAccentOf: a pale solid accent falls back to the face colour (never taken here, no disc).
            let acc = p.accent
            let body = dark ? Color(argb: 0xFFE6E0D5) : Color(argb: 0xFFF8F4EC)
            let warmGrey = Color(argb: 0xFF8A8170)
            self.outline = dark ? Color(argb: 0xFFA29C92) : Color(argb: 0xFF8D8880)
            self.body = body
            self.bodyHi = .white
            self.bodyShade = Color.lerp(body, warmGrey, 0.30)
            self.bezel = Color.lerp(body, warmGrey, 0.16)
            self.frame = Color(argb: 0xFF5F5A53)
            self.lcdTop = lcdTop; self.lcdBottom = lcdBottom; self.ink = lcdInk
            self.accent = acc
            self.accentHi = Color.lerp(acc, .white, 0.32)
            self.accentShade = Color.lerp(acc, .black, 0.26)
            self.key = Color.lerp(body, .white, 0.55)
            self.keyShade = Color.lerp(body, warmGrey, 0.34)
            self.keyInk = Color(argb: 0xFF4A4740)
            self.grille = Color(argb: 0xFF6E6A63)
        }
    }
}

// MARK: - Painter (Android drawPixelAlarm + drawSevenSeg)

fileprivate let pxaHourglassBits = ["#######", ".#...#.", "..#.#..", "...#...", "..#.#..", ".#####.", "#######"]
fileprivate let pxaGrilleBits = ["..#..", ".#.#.", "#.#.#", ".#.#.", "..#.."]
// Segments a..g as bits 0..6.
fileprivate let pxaSegMask: [Int] = [0b0111111, 0b0000110, 0b1011011, 0b1001111, 0b1100110, 0b1101101, 0b1111101, 0b0000111, 0b1111111, 0b1101111]

fileprivate struct PxaPainter {
    var gc: GraphicsContext
    let u: CGFloat
    let smooth: Bool
    let col: PxaColors

    /// A rounded rectangle whose corners step in whole cells. b is in cells.
    private func pixPath(_ b: CGRect, _ radius: Int) -> Path {
        let r = max(0, min(radius, Int(min(b.width, b.height) / 2)))
        func inset(_ i: Int) -> CGFloat {
            if i >= r { return 0 }
            let d = CGFloat(r - i) - 0.5
            return (CGFloat(r) - (CGFloat(r * r) - d * d).squareRoot()).rounded()
        }
        let l = b.minX, t = b.minY, rt = b.maxX, bt = b.maxY
        let R = CGFloat(r)
        var p = Path()
        p.move(to: CGPoint(x: (l + inset(0)) * u, y: t * u))
        p.addLine(to: CGPoint(x: (rt - inset(0)) * u, y: t * u))
        for i in 0..<r {
            p.addLine(to: CGPoint(x: (rt - inset(i)) * u, y: (t + CGFloat(i) + 1) * u))
            p.addLine(to: CGPoint(x: (rt - inset(i + 1)) * u, y: (t + CGFloat(i) + 1) * u))
        }
        p.addLine(to: CGPoint(x: rt * u, y: (bt - R) * u))
        for j in stride(from: r - 1, through: 0, by: -1) {
            p.addLine(to: CGPoint(x: (rt - inset(j)) * u, y: (bt - CGFloat(j) - 1) * u))
            p.addLine(to: CGPoint(x: (rt - inset(j)) * u, y: (bt - CGFloat(j)) * u))
        }
        p.addLine(to: CGPoint(x: (l + inset(0)) * u, y: bt * u))
        for j in 0..<r {
            p.addLine(to: CGPoint(x: (l + inset(j)) * u, y: (bt - CGFloat(j) - 1) * u))
            p.addLine(to: CGPoint(x: (l + inset(j + 1)) * u, y: (bt - CGFloat(j) - 1) * u))
        }
        p.addLine(to: CGPoint(x: l * u, y: (t + R) * u))
        for i in stride(from: r - 1, through: 0, by: -1) {
            p.addLine(to: CGPoint(x: (l + inset(i)) * u, y: (t + CGFloat(i) + 1) * u))
            p.addLine(to: CGPoint(x: (l + inset(i)) * u, y: (t + CGFloat(i)) * u))
        }
        p.closeSubpath()
        return p
    }

    private func R(_ l: CGFloat, _ t: CGFloat, _ r: CGFloat, _ b: CGFloat) -> CGRect {
        CGRect(x: l, y: t, width: r - l, height: b - t)
    }

    private func shape(_ b: CGRect, _ r: Int) -> Path {
        if smooth {
            let cr = CGFloat(r) * 1.15 * u
            return Path(roundedRect: CGRect(x: b.minX * u, y: b.minY * u, width: b.width * u, height: b.height * u),
                        cornerSize: CGSize(width: cr, height: cr), style: .circular)
        }
        return pixPath(b, r)
    }

    private func cells(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: Color) {
        let rect = CGRect(x: x * u, y: y * u, width: w * u, height: h * u)
        if smooth {
            let cr = min(min(w, h) / 2, 0.8) * u
            gc.fill(Path(roundedRect: rect, cornerSize: CGSize(width: cr, height: cr)), with: .color(c))
        } else {
            gc.fill(Path(rect), with: .color(c))
        }
    }

    private func fill(_ path: Path, _ c: Color) { gc.fill(path, with: .color(c)) }

    private func line(_ a: CGPoint, _ b: CGPoint, _ c: Color, _ width: CGFloat, round: Bool) {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        gc.stroke(p, with: .color(c), style: StrokeStyle(lineWidth: width, lineCap: round ? .round : .square))
    }

    func draw(
        digits: String, colonOn: Bool, digitsOn: Bool, blocks: Double, label: String, pressed: PxaKey?,
        running: Bool, editable: Bool, selectedField: Int, selectedOn: Bool,
        ticks: Double, tickPulse: Double, dark: Bool
    ) {
        // Contact shadow on the table.
        do {
            var s = gc
            s.translateBy(x: 50 * u, y: 79.5 * u)
            s.scaleBy(x: 1, y: 0.12)
            let rad = 54 * u
            s.fill(Path(ellipseIn: CGRect(x: -rad, y: -rad, width: rad * 2, height: rad * 2)),
                   with: .radialGradient(Gradient(colors: [Color.black.opacity(dark ? 0.5 : 0.18), Color.black.opacity(0)]),
                                         center: .zero, startRadius: 0, endRadius: rad))
        }

        // Ringing marks beside the top-right corner.
        if ticks > 0.01 {
            let ox: CGFloat = 95, oy: CGFloat = 5
            let tp = CGFloat(tickPulse)
            for deg in [-118.0, -78.0, -38.0] {
                let a = CGFloat(deg * .pi / 180)
                let dx = cos(a), dy = sin(a)
                let r0 = 7 + tp * 1.2, r1 = 12.5 + tp * 2.2
                line(CGPoint(x: (ox + dx * r0) * u, y: (oy + dy * r0) * u),
                     CGPoint(x: (ox + dx * r1) * u, y: (oy + dy * r1) * u),
                     col.accent.opacity(ticks), 2.2 * u, round: smooth)
            }
        }

        // Feet.
        for x in [CGFloat(12), 74] {
            fill(shape(R(x, 71, x + 14, 80), 2), col.accentShade)
            fill(shape(R(x, 71, x + 14, 78.2), 2), col.accent)
        }
        // Top (snooze) button; sinks when pressed.
        let topDown: CGFloat = pressed == .top ? 1.5 : 0
        fill(shape(R(36, topDown, 64, 8), 2), col.accentShade)
        fill(shape(R(36, topDown, 64, 5.8), 2), col.accent)
        cells(38, topDown + 1, 24, 1, col.accentHi)

        // Body: outline, shaded underside, lit face.
        if smooth {
            for k in 1...5 {
                let kk = CGFloat(k)
                fill(shape(R(0 - kk * 0.2, 4 + kk * 0.5, 100 + kk * 0.2, 76 + kk * 0.6), 13),
                     Color.black.opacity(dark ? 0.08 : 0.03))
            }
        }
        fill(shape(R(0, 4, 100, 76), 13), col.outline)
        fill(shape(R(1, 5, 99, 75), 12), col.bodyShade)
        gc.fill(shape(R(1, 5, 99, 72.5), 12), with: .linearGradient(
            Gradient(colors: [col.bodyHi, col.body]),
            startPoint: CGPoint(x: 0, y: 5 * u), endPoint: CGPoint(x: 0, y: 40 * u)))
        cells(14, 6, 72, 1, Color.white.opacity(0.85))

        // Screen surround, frame and LCD.
        fill(shape(R(8, 11, 92, 57), 9), col.bezel)
        cells(16, 56, 68, 1, Color.white.opacity(0.7))
        fill(shape(R(10, 13, 90, 55), 7), col.frame)
        gc.fill(shape(pxaLcd, 6), with: .linearGradient(
            Gradient(colors: [col.lcdTop, col.lcdBottom]),
            startPoint: CGPoint(x: 0, y: pxaLcd.minY * u), endPoint: CGPoint(x: 0, y: pxaLcd.maxY * u)))
        cells(15, 14, 70, 1, col.ink.opacity(0.12))
        cells(11, 19, 1, 30, col.ink.opacity(0.08))

        // Status row: hourglass, label, battery.
        let px: CGFloat = 0.85
        if smooth {
            // Vector hourglass: frame bars, glass outline, sand settled at the bottom.
            let l = 15.2 * u, r = 20.6 * u, t = 16.8 * u, b = 22.6 * u
            let mx = (l + r) / 2, my = (t + b) / 2
            let sw = 0.6 * u
            line(CGPoint(x: l - 0.3 * u, y: t), CGPoint(x: r + 0.3 * u, y: t), col.ink, sw * 1.3, round: true)
            line(CGPoint(x: l - 0.3 * u, y: b), CGPoint(x: r + 0.3 * u, y: b), col.ink, sw * 1.3, round: true)
            var glass = Path()
            glass.move(to: CGPoint(x: l + 0.5 * u, y: t))
            glass.addLine(to: CGPoint(x: mx - 0.35 * u, y: my))
            glass.addLine(to: CGPoint(x: l + 0.5 * u, y: b))
            glass.move(to: CGPoint(x: r - 0.5 * u, y: t))
            glass.addLine(to: CGPoint(x: mx + 0.35 * u, y: my))
            glass.addLine(to: CGPoint(x: r - 0.5 * u, y: b))
            gc.stroke(glass, with: .color(col.ink), style: StrokeStyle(lineWidth: sw, lineCap: .round))
            var sand = Path()
            sand.move(to: CGPoint(x: mx, y: my + 1.2 * u))
            sand.addLine(to: CGPoint(x: r - 1.2 * u, y: b - 0.4 * u))
            sand.addLine(to: CGPoint(x: l + 1.2 * u, y: b - 0.4 * u))
            sand.closeSubpath()
            fill(sand, col.ink)
        } else {
            for (r, row) in pxaHourglassBits.enumerated() {
                for (c, ch) in row.enumerated() where ch == "#" {
                    cells(15 + CGFloat(c) * px, 16.8 + CGFloat(r) * px, px, px, col.ink)
                }
            }
        }
        // Label, vertically centred on y = 19.8 cells.
        let labelText: Text = smooth
            ? Text(label).font(.system(size: 4.4 * u, weight: .semibold)).tracking(0.12 * u)
            : Text(label).font(.system(size: 4.4 * u, weight: .bold, design: .monospaced)).tracking(0.25 * u)
        gc.draw(labelText.foregroundStyle(col.ink), at: CGPoint(x: 23 * u, y: 19.8 * u), anchor: .leading)
        cells(78, 17.4, 7, 0.8, col.ink); cells(78, 21, 7, 0.8, col.ink)
        cells(78, 17.4, 0.8, 4.4, col.ink); cells(84.2, 17.4, 0.8, 4.4, col.ink)
        cells(85, 18.6, 0.9, 2, col.ink)
        for i in 0..<3 { cells(79.3 + CGFloat(i) * 1.6, 18.7, 1.2, 1.8, col.ink) }

        // Digits: unlit segments ghost through, lit ones cast a faint shadow on the glass.
        let area = CGRect(x: 15 * u, y: 24 * u, width: 70 * u, height: 21 * u)
        let hidden = (selectedField >= 0 && !selectedOn) ? selectedField : -1
        drawSevenSeg(digits, area.offsetBy(dx: 0.5 * u, dy: 0.6 * u), on: col.ink.opacity(0.13), ghost: nil,
                     colonOn: colonOn, digitsOn: digitsOn, hiddenField: hidden)
        drawSevenSeg(digits, area, on: col.ink, ghost: col.ink.opacity(0.06),
                     colonOn: colonOn, digitsOn: digitsOn, hiddenField: hidden)
        // Underline the field being set.
        if selectedField >= 0 {
            let layout = pxaSegLayout(digits, area: area)
            let ranges = pxaFieldRanges(digits, layout)
            if selectedField < ranges.count {
                let r = ranges[selectedField]
                gc.fill(Path(CGRect(x: r.lowerBound, y: layout.y + layout.dh + 0.9 * u,
                                    width: r.upperBound - r.lowerBound, height: 0.9 * u)), with: .color(col.ink))
            }
        }

        // Progress blocks.
        let n = 16
        let gap: CGFloat = 0.8
        let bw = (70 - gap * CGFloat(n - 1)) / CGFloat(n)
        let filled = min(max(Int(ceil(blocks * Double(n) - 0.001)), 0), n)
        for i in 0..<n {
            let x = 15 + CGFloat(i) * (bw + gap)
            if i < filled {
                cells(x, 47.5, bw, 4, col.ink)
            } else if smooth {
                gc.stroke(Path(roundedRect: CGRect(x: x * u, y: 47.5 * u, width: bw * u, height: 4 * u),
                               cornerSize: CGSize(width: 0.6 * u, height: 0.6 * u)),
                          with: .color(col.ink.opacity(0.28)), lineWidth: 0.45 * u)
            } else {
                gc.stroke(Path(CGRect(x: x * u, y: 47.5 * u, width: bw * u, height: 4 * u)),
                          with: .color(col.ink.opacity(0.28)), lineWidth: 0.5 * u)
            }
        }

        // Speaker grille.
        for (r, row) in pxaGrilleBits.enumerated() {
            for (c, ch) in row.enumerated() where ch == "#" {
                if smooth {
                    let rad = 0.65 * u
                    let cx = (9.55 + CGFloat(c) * 2) * u, cy = (62.05 + CGFloat(r) * 2) * u
                    fill(Path(ellipseIn: CGRect(x: cx - rad, y: cy - rad, width: rad * 2, height: rad * 2)), col.grille.opacity(0.75))
                } else {
                    cells(9 + CGFloat(c) * 2, 61.5 + CGFloat(r) * 2, 1.1, 1.1, col.grille)
                }
            }
        }

        // Keys.
        func key(_ b: CGRect, _ down: Bool, _ face: Color, _ shade: Color, _ outline: Color, _ hi: Color) -> CGPoint {
            let d: CGFloat = down ? 1.2 : 0
            fill(shape(b, 3), outline)
            fill(shape(R(b.minX + 0.8, b.minY + 0.8 + d, b.maxX - 0.8, b.maxY - 0.8), 3), shade)
            let top = b.minY + 0.8 + d, bottom = b.maxY - 2.2 + d
            fill(shape(R(b.minX + 0.8, top, b.maxX - 0.8, bottom), 3), face)
            cells(b.minX + 3, top + 0.8, b.width - 6, 0.7, hi)
            return CGPoint(x: b.midX, y: (top + bottom) / 2)
        }
        let keyInk = col.keyInk.opacity(editable ? 1 : 0.35)
        let m = key(pxaMinus, pressed == .minus, col.key, col.keyShade, col.outline, Color.white.opacity(0.8))
        cells(m.x - 2.5, m.y - 0.6, 5, 1.2, keyInk)
        let p = key(pxaPlus, pressed == .plus, col.key, col.keyShade, col.outline, Color.white.opacity(0.8))
        cells(p.x - 2.5, p.y - 0.6, 5, 1.2, keyInk); cells(p.x - 0.6, p.y - 2.5, 1.2, 5, keyInk)
        let g = key(pxaPlay, pressed == .play, col.accent, col.accentShade, col.accentShade, col.accentHi)
        if running {
            cells(g.x - 2, g.y - 2.2, 1.4, 4.4, .white); cells(g.x + 0.6, g.y - 2.2, 1.4, 4.4, .white)
        } else {
            var tri = Path()
            tri.move(to: CGPoint(x: (g.x - 1.6) * u, y: (g.y - 2.5) * u))
            tri.addLine(to: CGPoint(x: (g.x + 2.6) * u, y: g.y * u))
            tri.addLine(to: CGPoint(x: (g.x - 1.6) * u, y: (g.y + 2.5) * u))
            tri.closeSubpath()
            fill(tri, .white)
        }
    }

    /// Draws text as LCD segments; the field numbered hiddenField shows only its unlit ghost.
    private func drawSevenSeg(_ text: String, _ area: CGRect, on: Color, ghost: Color?, colonOn: Bool, digitsOn: Bool, hiddenField: Int) {
        let l = pxaSegLayout(text, area: area)
        let dh = l.dh, y = l.y
        let t = dh * 0.14, g = t * 0.2
        var fieldIndex = 0
        for (i, ch) in Array(text).enumerated() {
            let x = l.xs[i]
            if ch == ":" {
                fieldIndex += 1
                let cx = x + l.ws[i] / 2
                guard let c = colonOn ? on : ghost else { continue }
                fill(Path(CGRect(x: cx - t / 2, y: y + dh * 0.3 - t / 2, width: t, height: t)), c)
                fill(Path(CGRect(x: cx - t / 2, y: y + dh * 0.7 - t / 2, width: t, height: t)), c)
            } else {
                let digit = min(max((ch.wholeNumberValue ?? 0), 0), 9)
                let mask = pxaSegMask[digit]
                let shown = digitsOn && fieldIndex != hiddenField
                for seg in 0..<7 {
                    let lit = shown && (mask & (1 << seg)) != 0
                    guard let c = lit ? on : ghost else { continue }
                    fill(segPath(seg, x, y, l.ws[i], dh, t, g), c)
                }
            }
        }
    }

    private func segPath(_ seg: Int, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ t: CGFloat, _ g: CGFloat) -> Path {
        let l = x + t / 2, r = x + w - t / 2, tp = y + t / 2, m = y + h / 2, b = y + h - t / 2
        switch seg {
        case 0: return hSeg(l + g, r - g, tp, t)
        case 1: return vSeg(r, tp + g, m - g, t)
        case 2: return vSeg(r, m + g, b - g, t)
        case 3: return hSeg(l + g, r - g, b, t)
        case 4: return vSeg(l, m + g, b - g, t)
        case 5: return vSeg(l, tp + g, m - g, t)
        default: return hSeg(l + g, r - g, m, t)
        }
    }

    private func hSeg(_ x1: CGFloat, _ x2: CGFloat, _ y: CGFloat, _ t: CGFloat) -> Path {
        let k = t / 2
        var p = Path()
        p.move(to: CGPoint(x: x1, y: y))
        p.addLine(to: CGPoint(x: x1 + k, y: y - k))
        p.addLine(to: CGPoint(x: x2 - k, y: y - k))
        p.addLine(to: CGPoint(x: x2, y: y))
        p.addLine(to: CGPoint(x: x2 - k, y: y + k))
        p.addLine(to: CGPoint(x: x1 + k, y: y + k))
        p.closeSubpath()
        return p
    }

    private func vSeg(_ x: CGFloat, _ y1: CGFloat, _ y2: CGFloat, _ t: CGFloat) -> Path {
        let k = t / 2
        var p = Path()
        p.move(to: CGPoint(x: x, y: y1))
        p.addLine(to: CGPoint(x: x + k, y: y1 + k))
        p.addLine(to: CGPoint(x: x + k, y: y2 - k))
        p.addLine(to: CGPoint(x: x, y: y2))
        p.addLine(to: CGPoint(x: x - k, y: y2 - k))
        p.addLine(to: CGPoint(x: x - k, y: y1 + k))
        p.closeSubpath()
        return p
    }
}

#Preview("Pixel Alarm") {
    let model = TimerDialModel(initialSeconds: 25 * 60)
    return PixelAlarmTimerFace(
        ctx: TimerFaceContext(dialSize: 320, availableWidth: 360, phase: .setup, progress: 1, runGeneration: 0,
                              restartedFromDone: false, remainingMs: 0, configuredSeconds: 1500, animated: true,
                              seconds: model.totalSeconds, palette: TimerPalettes.all[0], pageColor: .white, dark: false),
        model: model, onPrimary: {}, onTick: { _ in }
    )
}
