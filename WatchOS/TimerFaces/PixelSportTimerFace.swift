import SwiftUI

// Pixel Sport face: port of Android PixelSportTimerDial / drawPixelSport (TimerFacesNovelty.kt).
// The sport gauge rebuilt on a 48 x 48 cell grid: every cell is one solid square, so the body, the 16 arc blocks and
// the glow all step like pixel art. Time is drawn in a 3 x 5 pixel font. Drag the arc to set the time on an
// auto-scaled axis (hold at the end to step up the scale); drag a field of the readout up or down to bump it.

struct PixelSportTimerFace: View {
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

    @State private var anim = PsAnimator()
    @State private var drag = PsDragState()
    /// While a finger drags the arc the scale is frozen (or grows by holding at the end).
    @State private var dragMax: Int?
    @State private var activeField = -1
    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let size = ctx.dialSize
        let setup = ctx.phase == .setup
        let ringing = ctx.phase == .done
        let colors = psColorsOf(ctx.palette)
        let seconds = ctx.seconds
        let scaleMax: Int = dragMax ?? (setup ? psScale(seconds) : max((ctx.configuredSeconds + 30) / 60, 1))
        let frac: Double = {
            if setup { return min(max(Double(seconds) / 60 / Double(scaleMax), 0), 1) }
            if ringing { return 0 }
            return ctx.progress
        }()
        let digits = ringing ? "00:00" : psDigits(seconds, showHours: setup)
        let mode: PsAnimator.Mode = dragMax != nil ? .drag : (setup ? .setup : .run)
        let dark = ctx.dark
        let field = activeField

        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !onScreen || scenePhase != .active)) { timeline in
            let f = anim.advance(to: timeline.date, frac: frac, mode: mode)
            // Ringing: blink the readout four times a second, all blocks lit.
            let ringT = ringing ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) : 0
            let blinkOn = !ringing || Int(ringT * 4) % 2 == 0
            Canvas { gc, sz in
                Self.drawPixelSport(gc, size: sz, acc: colors.acc, face: colors.face, ink: colors.ink, dark: dark,
                                    value: f, scaleMax: scaleMax, digits: digits, digitsOn: blinkOn,
                                    activeField: field, allLit: ringing && blinkOn)
            }
            .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .gesture(gesture(size: size, digits: digits), including: setup ? .all : .subviews)
        .onAppear { onScreen = true }
        .onDisappear {
            onScreen = false
            drag.holdTask?.cancel()
        }
    }

    // MARK: - Gesture

    private func gesture(size: CGFloat, digits: String) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                let u = Double(size) / psN
                let nowMs = Int64(ProcessInfo.processInfo.systemUptime * 1000)
                if drag.mode == .none {
                    let p = CGPoint(x: Double(v.startLocation.x) / u, y: Double(v.startLocation.y) / u)
                    // The readout: drag a field (hours, minutes or seconds) up or down.
                    if abs(Double(p.x) - psCx) < 14 && Double(p.y) >= psDigitsMidY - 5 && Double(p.y) <= psDigitsMidY + 4 {
                        let ranges = psFieldRanges(digits)
                        guard !ranges.isEmpty else { drag.mode = .ignored; return }
                        var best = 0
                        var bestD = Double.infinity
                        for (i, r) in ranges.enumerated() {
                            let px = Double(p.x)
                            let d = (px >= r.lowerBound && px <= r.upperBound) ? 0 : min(abs(px - r.lowerBound), abs(px - r.upperBound))
                            if d < bestD { bestD = d; best = i }
                        }
                        drag.mode = .field
                        drag.field = best
                        drag.accY = 0
                        drag.lastY = Double(v.startLocation.y)
                        activeField = best
                    } else {
                        // The arc: the finger's angle along it sets the time on the current scale.
                        drag.mode = .arc
                        drag.max = psScale(ctx.seconds)
                        dragMax = drag.max
                        drag.lastFrac = min(max(Double(ctx.seconds) / 60 / Double(drag.max), 0), 1)
                        drag.lastSec = -1
                        drag.atEndSince = 0
                        drag.pos = v.startLocation
                        applyArc(v.startLocation, size: size, nowMs: nowMs)
                        startHoldTimer(size: size)
                        return
                    }
                }
                switch drag.mode {
                case .field:
                    let stepPx = 11.0
                    drag.accY += Double(v.location.y) - drag.lastY
                    drag.lastY = Double(v.location.y)
                    while drag.accY <= -stepPx { drag.accY += stepPx; if psBumpField(model, drag.field, 1) { onTick(false) } }
                    while drag.accY >= stepPx { drag.accY -= stepPx; if psBumpField(model, drag.field, -1) { onTick(false) } }
                case .arc:
                    drag.pos = v.location
                    applyArc(v.location, size: size, nowMs: nowMs)
                default:
                    break
                }
            }
            .onEnded { _ in
                drag.holdTask?.cancel()
                drag = PsDragState()
                dragMax = nil
                activeField = -1
            }
    }

    private func fracAt(_ q: CGPoint, size: CGFloat) -> Double {
        let u = Double(size) / psN
        let cx = psCx * u, cy = psCy * u
        let a = atan2(Double(q.y) - cy, Double(q.x) - cx) * 180 / .pi
        let rel = ((a - psStart).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        if rel <= psSweep { return rel / psSweep }
        // In the gap under the gauge: stay at whichever end the finger came from.
        return drag.lastFrac > 0.5 ? 1 : 0
    }

    private func applyArc(_ q: CGPoint, size: CGFloat, nowMs: Int64) {
        let f = fracAt(q, size: size)
        drag.lastFrac = f
        if f >= 0.995 { if drag.atEndSince == 0 { drag.atEndSince = nowMs } } else { drag.atEndSince = 0 }
        let stepMin: Double = drag.max <= 60 ? 1 : (drag.max <= 180 ? 5 : 15)
        let sec = Int((f * Double(drag.max) / stepMin).rounded() * stepMin * 60)
        if sec != drag.lastSec {
            if drag.lastSec >= 0 { onTick(false) }
            drag.lastSec = sec
            model.setTotal(sec)
        }
    }

    /// Holding at the end of the arc steps up to the next scale (checked every 60 ms like the Android loop).
    private func startHoldTimer(size: CGFloat) {
        drag.holdTask?.cancel()
        drag.holdTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000)
                if Task.isCancelled { return }
                let now = Int64(ProcessInfo.processInfo.systemUptime * 1000)
                if drag.mode == .arc, drag.atEndSince != 0, now - drag.atEndSince > 450 {
                    if let next = psScales.first(where: { $0 > drag.max }) {
                        drag.max = next
                        dragMax = next
                        drag.atEndSince = now
                        onTick(true)
                        applyArc(drag.pos, size: size, nowMs: now)
                    }
                }
            }
        }
    }

    // MARK: - Drawing

    private static func drawPixelText(_ gc: GraphicsContext, _ text: String, x0: Double, top: Double, p: Double, color: Color) {
        var x = x0
        var path = Path()
        for ch in text {
            guard let g = psGlyphs[ch] else { continue }
            for (r, row) in g.enumerated() {
                for (c, b) in Array(row).enumerated() where b == "#" {
                    path.addRect(CGRect(x: x + Double(c) * p, y: top + Double(r) * p, width: p + 0.4, height: p + 0.4))
                }
            }
            x += Double(g[0].count + 1) * p
        }
        gc.fill(path, with: .color(color))
    }

    private static func drawPixelSport(
        _ gc: GraphicsContext, size: CGSize, acc: Color, face: Color?, ink: Color, dark: Bool,
        value: Double, scaleMax: Int, digits: String, digitsOn: Bool, activeField: Int, allLit: Bool
    ) {
        let u = Double(min(size.width, size.height)) / psN
        let ox = (Double(size.width) - psN * u) / 2, oy = (Double(size.height) - psN * u) / 2
        let bodyR = 22.0, rr = 18.2, bw = 4.8
        let segs = 16.0
        let each = psSweep / segs
        let gapDeg = 3.6
        let lit = allLit ? psSweep : psSweep * min(max(value, 0), 1)
        let off: Color = face.map { $0.luminance > 0.5 ? Color.lerp($0, .black, 0.18) : Color.lerp($0, .white, 0.16) } ?? Color(argb: 0xFF47474C)
        let offHi: Color = face != nil ? Color.lerp(off, .white, 0.1) : Color(argb: 0xFF56565C)
        let accHi = Color.lerp(acc, .white, 0.32), accLo = Color.lerp(acc, .black, 0.22)
        let bands: [Color] = face.map { [psLift($0, 0.08), $0, psShade($0, 0.1), psShade($0, 0.2)] }
            ?? [Color(argb: 0xFF36363C), Color(argb: 0xFF2B2B30), Color(argb: 0xFF232326), Color(argb: 0xFF1B1B1D)]
        let rimHi: Color = face.map { psLift($0, 0.22) } ?? Color(argb: 0xFF4A4A50)
        let rimLo: Color = face.map { Color.lerp($0, .black, 0.45) } ?? Color(argb: 0xFF131315)
        let shadow = Color.black.opacity(dark ? 0.45 : 0.22)
        let n = Int(psN)

        // Cells are batched per colour into one path each.
        var order: [(Color, Path)] = []
        var index: [Color: Int] = [:]
        func add(_ col: Color, _ rect: CGRect) {
            if let k = index[col] { order[k].1.addRect(rect) } else {
                index[col] = order.count
                var p = Path()
                p.addRect(rect)
                order.append((col, p))
            }
        }

        for j in 0..<n {
            for i in 0..<n {
                let dx = Double(i) + 0.5 - psCx, dy = Double(j) + 0.5 - psCy
                let d = (dx * dx + dy * dy).squareRoot()
                let rel = ((atan2(dy, dx) * 180 / .pi - psStart).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
                var col: Color?
                var soft = false
                if d <= bodyR {
                    let m = rel.truncatingRemainder(dividingBy: each)
                    let inBlock = d >= rr - bw / 2 && d <= rr + bw / 2 && rel <= psSweep && m >= gapDeg / 2 && m <= each - gapDeg / 2
                    if inBlock && rel <= lit {
                        col = d > rr + bw / 2 - 1.1 ? accHi : (d < rr - bw / 2 + 1.1 ? accLo : acc)
                    } else if inBlock {
                        col = d > rr + bw / 2 - 1.1 ? offHi : off
                    } else if d > rr - bw / 2 - 1.3 && d < rr + bw / 2 + 1.3 && rel <= lit && rel <= psSweep {
                        // Lit blocks wash the body right next to them.
                        col = Color.lerp(bands[1], acc, 0.28)
                    } else if d > bodyR - 1 {
                        col = dy < 0 ? rimHi : rimLo
                    } else {
                        col = bands[min(max(Int((dy + bodyR) / (2 * bodyR) * 4), 0), 3)]
                    }
                } else {
                    let ds = (dx * dx + (dy - 1.3) * (dy - 1.3)).squareRoot()
                    if ds <= bodyR && dy > 0 {
                        col = shadow; soft = true
                    } else if d <= bodyR + 2.2 && rel <= lit && rel <= psSweep {
                        // Stepped halo outside the body beside the lit blocks.
                        col = acc.opacity(d <= bodyR + 1.1 ? 0.32 : 0.14); soft = true
                    }
                }
                if let col {
                    let s = soft ? u : u + 0.5
                    add(col, CGRect(x: ox + Double(i) * u, y: oy + Double(j) * u, width: s, height: s))
                }
            }
        }
        for (col, path) in order { gc.fill(path, with: .color(col)) }

        // Runner above the time.
        let rp = 0.8
        var runner = Path()
        for (r, row) in psRunner.enumerated() {
            for (c, b) in Array(row).enumerated() where b == "#" {
                runner.addRect(CGRect(x: ox + (psCx - 4 * rp + Double(c) * rp) * u, y: oy + (psCy - 10.8 + Double(r) * rp) * u,
                                      width: rp * u + 0.4, height: rp * u + 0.4))
            }
        }
        gc.fill(runner, with: .color(acc))

        // Time.
        let (p, x0) = psDigitsLayout(digits)
        let top = psDigitsMidY - 2.5 * p
        if digitsOn { drawPixelText(gc, digits, x0: ox + x0 * u, top: oy + top * u, p: p * u, color: ink) }
        let ranges = psFieldRanges(digits)
        if activeField >= 0, activeField < ranges.count {
            let r = ranges[activeField]
            gc.fill(Path(CGRect(x: ox + r.lowerBound * u, y: oy + (top + 5 * p + 0.6) * u, width: (r.upperBound - r.lowerBound) * u, height: 0.7 * u)),
                    with: .color(acc))
        }
        // Scale ends, in the gap under the arc.
        let lp = 0.8
        func label(_ t: String, _ deg: Double) {
            let a = deg * .pi / 180
            let cx = psCx + cos(a) * rr, cy = psCy + sin(a) * rr
            drawPixelText(gc, t, x0: ox + (cx - Double(psTextUnits(t)) * lp / 2) * u, top: oy + (cy - 2.5 * lp) * u, p: lp * u, color: ink.opacity(0.85))
        }
        label("0", psStart - 8)
        label(psScaleLabel(scaleMax), psStart + psSweep + 8)
    }
}

// MARK: - Constants and layout helpers

private let psN = 48.0
private let psCx = 24.0
private let psCy = 25.0
private let psStart = 155.0
private let psSweep = 230.0
private let psDigitsMidY = 24.0

private let psGlyphs: [Character: [String]] = [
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

private let psRunner = ["...##...", "...##...", ".#####..", "#..##.#.", "...##...", "..#..#..", ".#...#..", ".#....#."]

private let psScales = [5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240, 360, 480, 720, 1440]

/// Scale end (minutes): the smallest round number that holds the time.
private func psScale(_ sec: Int) -> Int {
    let m = max(Int((Double(sec) / 60).rounded(.up)), 1)
    return psScales.first(where: { $0 >= m }) ?? 1440
}

private func psScaleLabel(_ m: Int) -> String { m >= 120 && m % 60 == 0 ? "\(m / 60)H" : String(m) }
private func psGlyphW(_ ch: Character) -> Int { ch == ":" ? 1 : 3 }
private func psTextUnits(_ t: String) -> Int { t.reduce(0) { $0 + psGlyphW($1) + 1 } - 1 }

/// Font pixel size and left edge of the readout, in cells.
private func psDigitsLayout(_ text: String) -> (Double, Double) {
    let units = Double(psTextUnits(text))
    let p = min(1.3, 25 / units)
    return (p, psCx - units * p / 2)
}

/// Horizontal extent of each colon-separated field of the readout, in cells.
private func psFieldRanges(_ text: String) -> [ClosedRange<Double>] {
    let (p, x0) = psDigitsLayout(text)
    var out: [ClosedRange<Double>] = []
    var x = x0
    var start = -1.0
    for ch in text {
        if ch == ":" {
            if start >= 0 { out.append(start...(x - p)) }
            start = -1
        } else if start < 0 { start = x }
        x += Double(psGlyphW(ch) + 1) * p
    }
    if start >= 0 { out.append(start...(x - p)) }
    return out
}

/// HH:MM:SS while setting and from an hour up; MM:SS otherwise.
private func psDigits(_ seconds: Int, showHours: Bool) -> String {
    let h = seconds / 3600, m = (seconds / 60) % 60, s = seconds % 60
    return (showHours || h > 0) ? String(format: "%02d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
}

/// Steps one field of h:mm:ss (0 = hours, 1 = minutes, 2 = seconds), wrapping within it. True if the time changed.
private func psBumpField(_ model: TimerDialModel, _ field: Int, _ dir: Int) -> Bool {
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

// MARK: - Theme colours (Android themeFaceOf / themeInkOn / themeAccentOn / shadeOf / liftOf / pixelSportColorsOf)

private func psShade(_ c: Color, _ k: Double) -> Color {
    c.luminance < 0.12 ? Color.lerp(c, .white, k * 0.5) : Color.lerp(c, .black, k)
}

private func psLift(_ c: Color, _ k: Double) -> Color { Color.lerp(c, .white, k) }

private func psInkOn(_ p: TimerPalette, _ surface: Color) -> Color {
    if p.solid, let t = p.text, abs(t.luminance - surface.luminance) >= 0.3 { return t }
    return surface.luminance > 0.55 ? Color(argb: 0xFF1C1C1E) : .white
}

private func psAccentOn(_ p: TimerPalette, _ surface: Color) -> Color {
    abs(p.accent.luminance - surface.luminance) >= 0.18 ? p.accent : psInkOn(p, surface)
}

/// Accent, body and digit colours, taken from the theme (the glass palette keeps its own dark body).
private func psColorsOf(_ p: TimerPalette) -> (acc: Color, face: Color?, ink: Color) {
    guard p.solid, let face = p.disc else {
        var a = p.accent
        if a.luminance > 0.6, p.solid, let disc = p.disc { a = disc }
        return (a.luminance < 0.12 ? Color(argb: 0xFFFF8A1F) : a, nil, .white)
    }
    return (psAccentOn(p, face), face, psInkOn(p, face))
}

// MARK: - State

private struct PsDragState {
    enum Mode { case none, ignored, field, arc }
    var mode: Mode = .none
    var field = 0
    var accY = 0.0
    var lastY = 0.0
    var max = 5
    var lastFrac = 0.0
    var lastSec = -1
    var atEndSince: Int64 = 0
    var pos = CGPoint.zero
    var holdTask: Task<Void, Never>?
}

/// Spring on the lit fraction (Android animateFloatAsState); stepped from the TimelineView each frame.
private final class PsAnimator {
    enum Mode { case drag, setup, run }

    private var initialized = false
    private var lastTime: TimeInterval = 0
    private var value = 0.0
    private var vel = 0.0

    func advance(to date: Date, frac: Double, mode: Mode) -> Double {
        let now = date.timeIntervalSinceReferenceDate
        if !initialized {
            initialized = true
            value = frac
            lastTime = now
            return value
        }
        let dt = min(max(now - lastTime, 0), 0.1)
        lastTime = now
        if dt <= 0 { return value }
        switch mode {
        case .drag: ClassicDialAnimator.spring(&value, &vel, target: frac, damping: 1, stiffness: 10000, dt: dt)
        case .setup: ClassicDialAnimator.spring(&value, &vel, target: frac, damping: 0.75, stiffness: 420, dt: dt)
        case .run: ClassicDialAnimator.spring(&value, &vel, target: frac, damping: 0.85, stiffness: 160, dt: dt)
        }
        return value
    }
}
