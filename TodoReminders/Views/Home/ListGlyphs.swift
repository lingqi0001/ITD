import SwiftUI

/// List icon that swaps the three default list symbols for the app's own glyphs
/// (Android ListGlyphIcons.kt / ChecklistBulletIcon). Other symbols render as SF Symbols.
/// `size` is the glyph box; SF Symbols use `fontSize`.
struct ListGlyph: View {
    let systemName: String
    var size: CGFloat
    var fontSize: CGFloat

    var body: some View {
        switch systemName {
        case "list.bullet": ChecklistBulletGlyph().frame(width: size, height: size)
        case "carrot.fill": GroceryBagGlyph().frame(width: size, height: size)
        case "line.3.horizontal.decrease.circle.fill": SmartSlidersGlyph().frame(width: size, height: size)
        default:
            if let subject = SubjectIcon.named(systemName) {
                SubjectGlyph(icon: subject).frame(width: size, height: size)
            } else {
                Image(systemName: systemName).font(.system(size: fontSize, weight: .semibold))
            }
        }
    }
}

/// Draws on a 24-unit grid scaled to the canvas, using the foreground style.
private struct GridGlyph: View {
    let draw: (inout GraphicsContext, (CGFloat, CGFloat) -> CGPoint, CGFloat) -> Void

    var body: some View {
        Canvas { ctx, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24
            let ox = (canvasSize.width - 24 * s) / 2, oy = (canvasSize.height - 24 * s) / 2
            draw(&ctx, { CGPoint(x: ox + $0 * s, y: oy + $1 * s) }, s)
        }
    }
}

private func glyphStroke(_ s: CGFloat, _ width: CGFloat = 2.6) -> StrokeStyle {
    StrokeStyle(lineWidth: width * s, lineCap: .round, lineJoin: .round)
}

private func dot(_ p: (CGFloat, CGFloat) -> CGPoint, _ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> CGRect {
    let a = p(cx - r, cy - r), b = p(cx + r, cy + r)
    return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
}

/// Default list: a check on the first row, dots on the other two, each followed by a bar.
struct ChecklistBulletGlyph: View {
    var body: some View {
        GridGlyph { ctx, p, s in
            var lines = Path()
            lines.move(to: p(2.6, 6.2)); lines.addLine(to: p(4.6, 8.2)); lines.addLine(to: p(8.6, 3.8))
            for y in [6.2, 12.4, 18.6] as [CGFloat] { lines.move(to: p(11.8, y)); lines.addLine(to: p(21.2, y)) }
            ctx.stroke(lines, with: .foreground, style: glyphStroke(s))
            var dots = Path()
            for y in [12.4, 18.6] as [CGFloat] { dots.addEllipse(in: dot(p, 5.6, y, 2)) }
            ctx.fill(dots, with: .foreground)
        }
    }
}

/// Groceries: shopping bag with a check.
struct GroceryBagGlyph: View {
    var body: some View {
        GridGlyph { ctx, p, s in
            var bag = Path()
            bag.move(to: p(4.5, 8)); bag.addLine(to: p(19.5, 8)); bag.addLine(to: p(18.5, 20.2))
            bag.addLine(to: p(5.5, 20.2)); bag.closeSubpath()
            bag.move(to: p(8.8, 8)); bag.addLine(to: p(8.8, 6.8))
            bag.addArc(center: p(12, 6.8), radius: 3.2 * s, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            bag.addLine(to: p(15.2, 8))
            ctx.stroke(bag, with: .foreground, style: glyphStroke(s))
            var check = Path()
            check.move(to: p(9, 14)); check.addLine(to: p(11.2, 16.2)); check.addLine(to: p(15.2, 11.8))
            ctx.stroke(check, with: .foreground, style: glyphStroke(s, 2.2))
        }
    }
}

/// Smart list: three slider tracks with offset knobs.
struct SmartSlidersGlyph: View {
    var body: some View {
        GridGlyph { ctx, p, s in
            var tracks = Path()
            for y in [6, 12, 18] as [CGFloat] { tracks.move(to: p(3, y)); tracks.addLine(to: p(21, y)) }
            var faded = ctx
            faded.opacity = 0.55
            faded.stroke(tracks, with: .foreground, style: glyphStroke(s))
            var knobs = Path()
            for (x, y) in [(15.5, 6.0), (8.0, 12.0), (13.0, 18.0)] as [(CGFloat, CGFloat)] { knobs.addEllipse(in: dot(p, x, y, 2.6)) }
            ctx.fill(knobs, with: .foreground)
        }
    }
}
