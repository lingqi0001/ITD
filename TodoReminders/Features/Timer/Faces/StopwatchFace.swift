import SwiftUI

// The count-up counterpart of TimerFaceView (Android TimerFacesStopwatch.kt). A stopwatch has no total, so no dial can
// "run down"; every face instead gets one lap of a ring per minute, tinted by the face's palette. The Classic face
// shows the bare digits (as Android's StandardTimerContent does). In the Pixel skin every face gives way to TimerPixelStopwatch.

struct StopwatchFace: View {
    let face: TimerDialStyle
    let elapsedMs: Int64
    let running: Bool
    let dialSize: CGFloat
    let availableWidth: CGFloat
    let palette: TimerPalette
    let pageColor: Color
    let dark: Bool

    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            // Android PixelStopwatch: 5 x 7 pixel digits and a 30-cell minute bar, whatever the dial.
            TimerPixelStopwatch(elapsedMs: elapsedMs, availableWidth: availableWidth)
        } else if face == .classic {
            PlainStopwatchDigits(elapsedMs: elapsedMs, availableWidth: availableWidth, large: dialSize > 400)
        } else if face == .flipClock {
            FlipClockStopwatchFace(elapsedMs: elapsedMs, dialSize: dialSize, availableWidth: availableWidth,
                                   palette: palette, dark: dark)
        } else {
            RingStopwatch(face: face, elapsedMs: elapsedMs, running: running, dialSize: dialSize,
                          palette: palette, pageColor: pageColor, dark: dark)
        }
    }
}

/// Classic: big tabular digits with the hundredths in a smaller, dimmer weight.
private struct PlainStopwatchDigits: View {
    let elapsedMs: Int64
    let availableWidth: CGFloat
    let large: Bool

    var body: some View {
        let em: CGFloat = elapsedMs / 3_600_000 > 0 ? 5.6 : 4.4
        let size = min(max(availableWidth / em, 34), large ? 140 : 84)
        HStack(alignment: .lastTextBaseline, spacing: 0) {
            Text(TimerFormat.stopwatchMain(elapsedMs))
                .font(.system(size: size, weight: .light).monospacedDigit())
                .foregroundStyle(.primary)
            Text(TimerFormat.stopwatchFraction(elapsedMs))
                .font(.system(size: size * 0.5, weight: .light).monospacedDigit())
                .foregroundStyle(Color.primary.opacity(0.6))
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// Every other face: a ring that turns once a minute around the digits, coloured like that face.
private struct RingStopwatch: View {
    let face: TimerDialStyle
    let elapsedMs: Int64
    let running: Bool
    let dialSize: CGFloat
    let palette: TimerPalette
    let pageColor: Color
    let dark: Bool

    var body: some View {
        let fc = FaceColors(palette: palette, dark: dark, pageColor: pageColor)
        let diameter = dialSize * 0.9
        let lap = Double(elapsedMs % 60_000) / 60_000
        let long = elapsedMs >= 3_600_000
        // The tick style follows the face family so Classic / Gauge keep a dial feel and the rest stay quiet.
        let ticks: Int = {
            switch face {
            case .classic, .knob, .compass, .timeDisc, .gaugeClassic, .gaugeSport, .gaugeMulti: return 60
            default: return 0
            }
        }()
        let elapsed = elapsedMs
        let isRunning = running
        ZStack {
            Canvas { gc, sz in
                let stroke = Double(diameter) * 0.045
                // Inset by a full stroke so the leading dot (radius 0.9 * stroke) stays inside the Canvas bounds.
                let r = (Double(min(sz.width, sz.height)) - stroke * 2.0) / 2
                let c = CGPoint(x: sz.width / 2, y: sz.height / 2)
                func circle(_ p: CGPoint, _ rad: Double) -> Path {
                    Path(ellipseIn: CGRect(x: Double(p.x) - rad, y: Double(p.y) - rad, width: rad * 2, height: rad * 2))
                }
                gc.stroke(circle(c, r), with: .color(fc.ink.opacity(0.10)), lineWidth: stroke)
                if ticks > 0 {
                    let inner = r - stroke * 1.9
                    for i in 0..<ticks {
                        let a = Double(i) / Double(ticks) * 2 * .pi - .pi / 2
                        let major = i % 5 == 0
                        let from = inner - (major ? stroke * 0.9 : 0)
                        let to = inner + stroke * 0.5
                        var line = Path()
                        line.move(to: CGPoint(x: Double(c.x) + cos(a) * from, y: Double(c.y) + sin(a) * from))
                        line.addLine(to: CGPoint(x: Double(c.x) + cos(a) * to, y: Double(c.y) + sin(a) * to))
                        gc.stroke(line, with: .color(fc.ink.opacity(major ? 0.55 : 0.22)),
                                  style: StrokeStyle(lineWidth: major ? 1.6 : 0.9, lineCap: .round))
                    }
                }
                if elapsed > 0 {
                    var arc = Path()
                    arc.addArc(center: c, radius: r, startAngle: .degrees(-90),
                               endAngle: .degrees(-90 + 360 * max(lap, 0.002)), clockwise: false)
                    gc.stroke(arc, with: .color(fc.pageAccent), style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                    // A dot rides the leading edge while the clock is going.
                    if isRunning {
                        let a = lap * 2 * .pi - .pi / 2
                        let p = CGPoint(x: Double(c.x) + cos(a) * r, y: Double(c.y) + sin(a) * r)
                        gc.fill(circle(p, stroke * 0.9), with: .color(fc.pageAccent))
                        gc.fill(circle(p, stroke * 0.35), with: .color(Color.white.opacity(0.85)))
                    }
                }
            }
            .frame(width: diameter, height: diameter)
            VStack(spacing: 2) {
                let size = diameter * (long ? 0.15 : 0.2)
                Text(TimerFormat.stopwatchMain(elapsedMs))
                    .font(.system(size: size, weight: .light).monospacedDigit())
                    .foregroundStyle(.primary)
                Text(TimerFormat.stopwatchFraction(elapsedMs))
                    .font(.system(size: size * 0.5, weight: .light).monospacedDigit())
                    .foregroundStyle(Color.primary.opacity(0.6))
            }
            .lineLimit(1)
            .fixedSize()
        }
        .frame(width: diameter, height: diameter)
    }
}

#Preview("Stopwatch faces") {
    VStack(spacing: 24) {
        StopwatchFace(face: .classic, elapsedMs: 83_450, running: true, dialSize: 300, availableWidth: 360,
                      palette: TimerPalettes.all[0], pageColor: .white, dark: false)
        StopwatchFace(face: .knob, elapsedMs: 83_450, running: true, dialSize: 300, availableWidth: 360,
                      palette: TimerPalettes.all[1], pageColor: .white, dark: false)
    }
}
