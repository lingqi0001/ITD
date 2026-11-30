import SwiftUI

// Flip clock face: port of Android FlipClockTimerDial / FlipCard / CardHalf (TimerFacesRetro.kt).
// Split-flap cards for h / mm / ss: drag a card vertically to set its value (in setup); a changed digit flips.

struct FlipClockTimerFace: View {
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

    @State private var onScreen = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let setup = ctx.phase == .setup
        let done = ctx.phase == .done
        let col = FlipClockColors(palette: ctx.palette)
        let seconds = ctx.seconds
        let h = seconds / 3600, m = (seconds / 60) % 60, s = seconds % 60
        // Before starting, the hours card is always there to set; once running it drops away below an hour.
        let showHours = setup || seconds >= 3600
        let cards: Double = showHours ? 3 : 2
        let housingTarget = min(Double(ctx.availableWidth) - 32, Double(ctx.dialSize) * (showHours ? 1.25 : 1.1))
        let padTarget = housingTarget * 0.055
        let cardWTarget = (housingTarget - padTarget * (cards + 1)) / cards
        let cardHTarget = cardWTarget * (showHours ? 1.18 : 1.0)
        let key = FlipClockLayoutKey(showHours: showHours, housing: housingTarget, cardW: cardWTarget, cardH: cardHTarget)

        // The glow pulses while the timer is done; otherwise it is steady.
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !done || !onScreen || scenePhase != .active)) { timeline in
            let pulse: Double = {
                if !done { return 0.6 }
                let x = (timeline.date.timeIntervalSinceReferenceDate / 0.7).truncatingRemainder(dividingBy: 2)
                return 0.35 + 0.65 * (x < 1 ? x : 2 - x)
            }()
            FlipClockLayout(
                housingW: housingTarget, cardW: cardWTarget, cardH: cardHTarget, reveal: showHours ? 1 : 0,
                h: h, m: m, s: s, minuteMax: showHours ? 59 : 60,
                col: col, dark: ctx.dark, setup: setup, pulse: pulse,
                onTick: onTick,
                onHours: { model.setTotal($0 * 3600 + m * 60 + s) },
                onMinutes: { model.setTotal(h * 3600 + $0 * 60 + s) },
                onSeconds: { model.setTotal(h * 3600 + m * 60 + $0) }
            )
            // spring(dampingRatio = 0.8, stiffness = 260): response = 2π / √260.
            .animation(.spring(response: 0.39, dampingFraction: 0.8), value: key)
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }
}

private struct FlipClockLayoutKey: Equatable {
    var showHours: Bool
    var housing: Double
    var cardW: Double
    var cardH: Double
}

// MARK: - Colours (Android FlipColors / flipColorsOf)

private struct FlipClockColors {
    let housing: Color
    let card: Color
    let digit: Color
    let glow: Color

    init(palette: TimerPalette) {
        let housing: Color
        if palette.solid, let disc = palette.disc { housing = Color.lerp(disc, .black, 0.25) }
        else { housing = Color(argb: 0xFF161618) }
        let lightHousing = housing.luminance > 0.45
        let card = lightHousing ? Color.lerp(housing, .white, 0.45) : Color.lerp(housing, .white, 0.07)
        let digit: Color
        if abs(palette.accent.luminance - card.luminance) > 0.22 { digit = palette.accent }
        else { digit = lightHousing ? Color(argb: 0xFF1C1C1E) : .white }
        self.housing = housing
        self.card = card
        self.digit = digit
        self.glow = palette.accent
    }
}

// MARK: - Housing + row of cards (dimensions animate like animateDpAsState)

private struct FlipClockLayout: View, Animatable {
    var housingW: Double
    var cardW: Double
    var cardH: Double
    /// 0...1 width reveal of the hours card (AnimatedVisibility expand / shrink).
    var reveal: Double
    let h: Int
    let m: Int
    let s: Int
    let minuteMax: Int
    var hoursMax: Int = 24
    let col: FlipClockColors
    let dark: Bool
    let setup: Bool
    let pulse: Double
    let onTick: (Bool) -> Void
    let onHours: (Int) -> Void
    let onMinutes: (Int) -> Void
    let onSeconds: (Int) -> Void

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<Double, Double>> {
        get { AnimatablePair(AnimatablePair(housingW, cardW), AnimatablePair(cardH, reveal)) }
        set {
            housingW = newValue.first.first
            cardW = newValue.first.second
            cardH = newValue.second.first
            reveal = newValue.second.second
        }
    }

    var body: some View {
        let pad = housingW * 0.055
        let housingH = cardH + pad * 2
        let font = min(cardH * 0.62, cardW * 0.44)
        let r = max(min(reveal, 1), 0)
        ZStack {
            Color.clear
                .frame(width: housingW, height: housingH)
                .overlay {
                    // Canvas is larger than the housing so the shadow and glow are not clipped.
                    let margin: CGFloat = 60
                    Canvas { gc, sz in
                        var g = gc
                        g.translateBy(x: margin, y: margin)
                        FlipClockLayout.drawHousing(g, w: CGFloat(housingW), hh: CGFloat(housingH), col: col, dark: dark, pulse: pulse)
                    }
                    .frame(width: CGFloat(housingW) + margin * 2, height: CGFloat(housingH) + margin * 2)
                    .allowsHitTesting(false)
                }
            HStack(spacing: 0) {
                if r > 0.001 {
                    FlipClockCard(value: h, maxValue: hoursMax, w: CGFloat(cardW), h: CGFloat(cardH), font: CGFloat(font),
                                  col: col, editable: setup, onTick: onTick, onChange: onHours)
                        .frame(width: CGFloat(cardW), height: CGFloat(cardH))
                        .frame(width: CGFloat(cardW * r), alignment: .leading)
                        .clipped()
                        .opacity(r)
                    Color.clear.frame(width: CGFloat(pad * r), height: 1)
                }
                // The minutes card may go to 60 so a drag can carry into hours.
                FlipClockCard(value: m, maxValue: minuteMax, w: CGFloat(cardW), h: CGFloat(cardH), font: CGFloat(font),
                              col: col, editable: setup, onTick: onTick, onChange: onMinutes)
                Color.clear.frame(width: CGFloat(pad), height: 1)
                FlipClockCard(value: s, maxValue: 59, w: CGFloat(cardW), h: CGFloat(cardH), font: CGFloat(font),
                              col: col, editable: setup, onTick: onTick, onChange: onSeconds)
            }
        }
        .frame(width: CGFloat(housingW), height: CGFloat(housingH))
    }

    fileprivate static func drawHousing(_ gc: GraphicsContext, w: CGFloat, hh: CGFloat, col: FlipClockColors, dark: Bool, pulse: Double) {
        let corner = hh * 0.14
        let clear = col.glow.opacity(0)
        // 1. Soft contact shadow, straight down and tight to the body.
        let step: CGFloat = 1.2
        for i in 1...6 {
            let fi = CGFloat(i)
            let rect = CGRect(x: fi * 0.3, y: hh * 0.02 + fi * step, width: w - fi * 0.6, height: hh)
            gc.fill(Path(roundedRect: rect, cornerRadius: hh * 0.14 + fi * step * 0.6),
                    with: .color(Color.black.opacity(dark ? 0.06 : 0.022)))
        }
        // 2. Warm light leaking out from under the bottom edge onto the surface (drawn over the shadow).
        let gcPt = CGPoint(x: w / 2, y: hh)
        let gr = w * 0.44
        do {
            var g = gc
            g.translateBy(x: gcPt.x, y: gcPt.y)
            g.scaleBy(x: 1, y: 0.20)
            g.translateBy(x: -gcPt.x, y: -gcPt.y)
            g.fill(Path(ellipseIn: CGRect(x: gcPt.x - gr, y: gcPt.y - gr, width: gr * 2, height: gr * 2)),
                   with: .radialGradient(Gradient(stops: [
                    .init(color: col.glow.opacity(0.62 * pulse), location: 0),
                    .init(color: col.glow.opacity(0.34 * pulse), location: 0.3),
                    .init(color: col.glow.opacity(0.10 * pulse), location: 0.65),
                    .init(color: clear, location: 1),
                   ]), center: gcPt, startRadius: 0, endRadius: gr))
        }
        // 3. Housing.
        let body = Path(roundedRect: CGRect(x: 0, y: 0, width: w, height: hh), cornerRadius: corner)
        gc.fill(body, with: .linearGradient(
            Gradient(colors: [Color.lerp(col.housing, .white, 0.10), col.housing, Color.lerp(col.housing, .black, 0.25)]),
            startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: hh)))
        // Warm bounce light on the lower part of the body.
        gc.fill(body, with: .linearGradient(
            Gradient(stops: [
                .init(color: clear, location: 0),
                .init(color: clear, location: 0.72),
                .init(color: col.glow.opacity(0.16 * pulse), location: 1),
            ]), startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: hh)))
        gc.stroke(Path(roundedRect: CGRect(x: 1, y: 1, width: w - 2, height: hh - 2), cornerRadius: corner),
                  with: .color(Color.white.opacity(0.10)), lineWidth: 1)
        // 4. Rim light along the bottom edge, fading out towards the corners.
        var rim = Path()
        rim.move(to: CGPoint(x: w * 0.12, y: hh - 0.8))
        rim.addLine(to: CGPoint(x: w * 0.88, y: hh - 0.8))
        gc.stroke(rim, with: .linearGradient(
            Gradient(stops: [
                .init(color: clear, location: 0),
                .init(color: col.glow.opacity(0.95 * pulse), location: 0.5),
                .init(color: clear, location: 1),
            ]), startPoint: CGPoint(x: w * 0.12, y: 0), endPoint: CGPoint(x: w * 0.88, y: 0)),
                  style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
    }
}

// MARK: - One card

private struct FlipClockCard: View {
    let value: Int
    let maxValue: Int
    let w: CGFloat
    let h: CGFloat
    let font: CGFloat
    let col: FlipClockColors
    let editable: Bool
    let onTick: (Bool) -> Void
    let onChange: (Int) -> Void

    @State private var current: String
    @State private var previous: String
    @State private var flipP: Double = 1
    @State private var acc: Double = 0
    @State private var lastY: Double = 0
    @State private var latest: Int

    init(value: Int, maxValue: Int, w: CGFloat, h: CGFloat, font: CGFloat, col: FlipClockColors, editable: Bool,
         onTick: @escaping (Bool) -> Void, onChange: @escaping (Int) -> Void) {
        self.value = value
        self.maxValue = maxValue
        self.w = w
        self.h = h
        self.font = font
        self.col = col
        self.editable = editable
        self.onTick = onTick
        self.onChange = onChange
        let t = String(format: "%02d", value)
        _current = State(initialValue: t)
        _previous = State(initialValue: t)
        _latest = State(initialValue: value)
    }

    private let stepPx = 16.0

    var body: some View {
        let text = String(format: "%02d", value)
        FlipClockCardFace(p: flipP, previous: previous, current: current, w: w, h: h, font: font, col: col)
            .frame(width: w, height: h)
            .background(alignment: .top) {
                RoundedRectangle(cornerRadius: w * 0.1)
                    .fill(Color.black.opacity(0.45))
                    .frame(width: w, height: h)
                    .offset(y: h * 0.03)
            }
            .contentShape(Rectangle())
            .gesture(drag, including: editable ? .all : .subviews)
            .onChange(of: text) { _, newText in
                latest = value
                guard newText != current else { return }
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) {
                    previous = current
                    current = newText
                    flipP = 0
                }
                DispatchQueue.main.async {
                    withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.46)) { flipP = 1 }
                }
            }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                let y = Double(v.translation.height)
                acc += y - lastY
                lastY = y
                var nv = latest
                while acc <= -stepPx { acc += stepPx; nv += 1 }
                while acc >= stepPx { acc -= stepPx; nv -= 1 }
                nv = min(max(nv, 0), maxValue)
                if nv != latest {
                    latest = nv
                    onChange(nv)
                    onTick(false)
                }
            }
            .onEnded { _ in
                acc = 0
                lastY = 0
            }
    }
}

/// The two static halves, the falling / landing flap, hinge line and side pegs. `p` is the flip progress 0...1.
private struct FlipClockCardFace: View, Animatable {
    var p: Double
    let previous: String
    let current: String
    let w: CGFloat
    let h: CGFloat
    let font: CGFloat
    let col: FlipClockColors

    var animatableData: Double {
        get { p }
        set { p = newValue }
    }

    var body: some View {
        ZStack {
            // Static halves: new top above, old bottom below until the flap lands.
            VStack(spacing: 0) {
                FlipClockHalf(text: current, top: true, w: w, h: h, font: font, col: col, shade: 0)
                FlipClockHalf(text: p < 1 ? previous : current, top: false, w: w, h: h, font: font, col: col, shade: 0)
            }
            if p < 0.5 {
                // Old top flap falls forward.
                FlipClockHalf(text: previous, top: true, w: w, h: h, font: font, col: col, shade: p * 1.2)
                    .rotation3DEffect(.degrees(-180 * p), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.5)
                    .frame(width: w, height: h, alignment: .top)
            } else if p < 1 {
                // New bottom flap lands.
                FlipClockHalf(text: current, top: false, w: w, h: h, font: font, col: col, shade: (1 - p) * 1.2)
                    .rotation3DEffect(.degrees(180 * (1 - p)), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.5)
                    .frame(width: w, height: h, alignment: .bottom)
            }
            // Hinge line and side pegs (canvas has a margin so the pegs can poke out of the card).
            let margin: CGFloat = 10
            Canvas { gc, sz in
                let y = margin + h / 2
                var hinge = Path()
                hinge.move(to: CGPoint(x: margin, y: y))
                hinge.addLine(to: CGPoint(x: margin + w, y: y))
                gc.stroke(hinge, with: .color(Color.black.opacity(0.75)), lineWidth: 1.6)
                var hl = Path()
                hl.move(to: CGPoint(x: margin, y: y + 1.4))
                hl.addLine(to: CGPoint(x: margin + w, y: y + 1.4))
                gc.stroke(hl, with: .color(Color.white.opacity(0.06)), lineWidth: 0.8)
                let pw = w * 0.045, ph = h * 0.16
                for x in [-pw * 0.45, w - pw * 0.55] {
                    let rx = margin + x
                    gc.fill(Path(roundedRect: CGRect(x: rx, y: y - ph / 2, width: pw, height: ph), cornerRadius: pw / 2),
                            with: .linearGradient(
                                Gradient(colors: [Color(argb: 0xFF3A3A3D), Color(argb: 0xFF151516), Color(argb: 0xFF3A3A3D)]),
                                startPoint: CGPoint(x: rx, y: 0), endPoint: CGPoint(x: rx + pw, y: 0)))
                }
            }
            .frame(width: w + margin * 2, height: h + margin * 2)
            .allowsHitTesting(false)
        }
        .frame(width: w, height: h)
    }
}

/// Top or bottom half of a card face (Android CardHalf).
private struct FlipClockHalf: View {
    let text: String
    let top: Bool
    let w: CGFloat
    let h: CGFloat
    let font: CGFloat
    let col: FlipClockColors
    let shade: Double

    var body: some View {
        let r = w * 0.1
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: top ? r : 0, bottomLeadingRadius: top ? 0 : r,
            bottomTrailingRadius: top ? 0 : r, topTrailingRadius: top ? r : 0)
        ZStack {
            // The full card, positioned so only this half shows.
            ZStack {
                LinearGradient(
                    colors: [Color.lerp(col.card, .white, 0.06), col.card, Color.lerp(col.card, .black, 0.18)],
                    startPoint: .top, endPoint: .bottom)
                Text(text)
                    .font(.system(size: font, weight: .bold).monospacedDigit())
                    .foregroundStyle(col.digit)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(width: w, height: h)
            .offset(y: top ? h / 4 : -h / 4)
            if shade > 0 {
                Color.black.opacity(min(max(0.45 * shade, 0), 0.5))
            }
        }
        .frame(width: w, height: h / 2)
        .clipShape(shape)
    }
}

// MARK: - Stopwatch (Android FlipClockStopwatch)

/// Count-up flip clock: hours appear once the run passes an hour; the cards are not draggable.
struct FlipClockStopwatchFace: View {
    let elapsedMs: Int64
    let dialSize: CGFloat
    let availableWidth: CGFloat
    let palette: TimerPalette
    let dark: Bool

    var body: some View {
        let col = FlipClockColors(palette: palette)
        let total = Int(elapsedMs / 1000)
        let h = total / 3600, m = (total / 60) % 60, s = total % 60
        let showHours = h > 0
        let cards: Double = showHours ? 3 : 2
        let housingTarget = min(Double(availableWidth) - 32, Double(dialSize) * (showHours ? 1.25 : 1.1))
        let padTarget = housingTarget * 0.055
        let cardWTarget = (housingTarget - padTarget * (cards + 1)) / cards
        let cardHTarget = cardWTarget * (showHours ? 1.18 : 1.0)
        let key = FlipClockLayoutKey(showHours: showHours, housing: housingTarget, cardW: cardWTarget, cardH: cardHTarget)
        FlipClockLayout(
            housingW: housingTarget, cardW: cardWTarget, cardH: cardHTarget, reveal: showHours ? 1 : 0,
            h: h, m: m, s: s, minuteMax: 59, hoursMax: 99,
            col: col, dark: dark, setup: false, pulse: 0.6,
            onTick: { _ in }, onHours: { _ in }, onMinutes: { _ in }, onSeconds: { _ in }
        )
        .animation(.spring(response: 0.39, dampingFraction: 0.8), value: key)
    }
}
