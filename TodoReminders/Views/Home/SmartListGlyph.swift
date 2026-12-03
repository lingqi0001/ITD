import SwiftUI

/// The app's own smart list glyphs (rounded solid style, drawn on a 24pt grid).
/// Monochrome: they take the current foreground style, and cut-outs show what is behind them.
/// Source drawings: design/icons/smartset.html (Today: design/icons/today-date-options.html, B0).
struct SmartListGlyph: View {
    let kind: SmartListKind

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 24
            context.translateBy(x: (size.width - 24 * scale) / 2, y: (size.height - 24 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            context.drawLayer { layer in
                Self.draw(kind, in: &layer)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private static func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    }

    private static func polyline(_ points: [CGPoint]) -> Path {
        var path = Path()
        path.addLines(points)
        return path
    }

    private static func draw(_ kind: SmartListKind, in ctx: inout GraphicsContext) {
        switch kind {
        case .today:
            // Calendar page: two binder tabs, a row of tear-off holes, today's date cut out (design B0 with tear-off holes).
            ctx.fill(Path(roundedRect: CGRect(x: 7, y: 2.4, width: 2.6, height: 5), cornerRadius: 1.3), with: .foreground)
            ctx.fill(Path(roundedRect: CGRect(x: 14.4, y: 2.4, width: 2.6, height: 5), cornerRadius: 1.3), with: .foreground)
            ctx.fill(Path(roundedRect: CGRect(x: 3.4, y: 4.8, width: 17.2, height: 17), cornerRadius: 3.2, style: .continuous), with: .foreground)
            ctx.blendMode = .destinationOut
            for x in [7.2, 10.4, 13.6, 16.8] as [CGFloat] {
                ctx.fill(circle(x, 10.1, 0.95), with: .color(.black))
            }
            let day = String(Calendar.current.component(.day, from: Date()))
            let date = Text(day)
                .font(.system(size: day.count > 1 ? 8.4 * 0.86 : 8.4, weight: .heavy, design: .rounded))
                .foregroundStyle(.black)
            // Baseline at y 19.4 as drawn; anchor the text's bottom slightly below to match.
            ctx.draw(date, at: CGPoint(x: 12, y: 16.3), anchor: .center)

        case .scheduled:
            // Clock: solid face with the hands cut out.
            ctx.fill(circle(12, 12, 9.2), with: .foreground)
            ctx.blendMode = .destinationOut
            ctx.stroke(
                polyline([CGPoint(x: 12, y: 7.4), CGPoint(x: 12, y: 12), CGPoint(x: 15.9, y: 12)]),
                with: .color(.black),
                style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round)
            )

        case .all:
            // Stacked cards.
            ctx.fill(Path(roundedRect: CGRect(x: 3.4, y: 3.6, width: 17.2, height: 8.4), cornerRadius: 2.6, style: .continuous), with: .foreground)
            ctx.fill(Path(roundedRect: CGRect(x: 5.2, y: 13.6, width: 13.6, height: 3.1), cornerRadius: 1.55), with: .foreground)
            ctx.fill(Path(roundedRect: CGRect(x: 7.4, y: 18.3, width: 9.2, height: 2.7), cornerRadius: 1.35), with: .foreground)

        case .flagged:
            // Starred: chubby star with rounded points.
            let points: [CGPoint] = [
                .init(x: 12, y: 4.4), .init(x: 14.59, y: 9.24), .init(x: 20.18, y: 10.14), .init(x: 16.18, y: 14.16),
                .init(x: 17.05, y: 19.76), .init(x: 12, y: 17.2), .init(x: 6.95, y: 19.76), .init(x: 7.82, y: 14.16),
                .init(x: 3.82, y: 10.14), .init(x: 9.41, y: 9.24)
            ]
            var star = Path()
            star.addLines(points)
            star.closeSubpath()
            ctx.fill(star, with: .foreground)
            ctx.stroke(star, with: .foreground, style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))

        case .urgent:
            // Bell: body, clapper and top knob.
            var bell = Path()
            bell.move(to: CGPoint(x: 12, y: 3.6))
            bell.addCurve(to: CGPoint(x: 6.3, y: 9.7), control1: CGPoint(x: 8.5, y: 3.6), control2: CGPoint(x: 6.3, y: 6.3))
            bell.addLine(to: CGPoint(x: 6.3, y: 13))
            bell.addCurve(to: CGPoint(x: 4.5, y: 16.4), control1: CGPoint(x: 6.3, y: 14.6), control2: CGPoint(x: 5.5, y: 15.6))
            bell.addCurve(to: CGPoint(x: 5.0, y: 17.8), control1: CGPoint(x: 3.9, y: 16.9), control2: CGPoint(x: 4.2, y: 17.8))
            bell.addLine(to: CGPoint(x: 19.0, y: 17.8))
            bell.addCurve(to: CGPoint(x: 19.5, y: 16.4), control1: CGPoint(x: 19.8, y: 17.8), control2: CGPoint(x: 20.1, y: 16.9))
            bell.addCurve(to: CGPoint(x: 17.7, y: 13), control1: CGPoint(x: 18.5, y: 15.6), control2: CGPoint(x: 17.7, y: 14.6))
            bell.addLine(to: CGPoint(x: 17.7, y: 9.7))
            bell.addCurve(to: CGPoint(x: 12, y: 3.6), control1: CGPoint(x: 17.7, y: 6.3), control2: CGPoint(x: 15.5, y: 3.6))
            bell.closeSubpath()
            var clapper = Path()
            clapper.move(to: CGPoint(x: 9.7, y: 19.4))
            clapper.addCurve(to: CGPoint(x: 12, y: 21.3), control1: CGPoint(x: 10.0, y: 20.5), control2: CGPoint(x: 10.9, y: 21.3))
            clapper.addCurve(to: CGPoint(x: 14.3, y: 19.4), control1: CGPoint(x: 13.1, y: 21.3), control2: CGPoint(x: 14.0, y: 20.5))
            clapper.closeSubpath()
            ctx.fill(bell, with: .foreground)
            ctx.fill(clapper, with: .foreground)
            ctx.fill(circle(12, 2.9, 1.2), with: .foreground)

        case .completed:
            // Solid disc with the check cut out.
            ctx.fill(circle(12, 12, 9.2), with: .foreground)
            ctx.blendMode = .destinationOut
            ctx.stroke(
                polyline([CGPoint(x: 7.75, y: 12.35), CGPoint(x: 10.45, y: 14.95), CGPoint(x: 16.15, y: 9.3)]),
                with: .color(.black),
                style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round)
            )
        }
    }
}

#Preview {
    HStack(spacing: 16) {
        ForEach(SmartListKind.allCases) { kind in
            SmartListGlyph(kind: kind).frame(width: 32, height: 32)
        }
    }
    .padding()
}
