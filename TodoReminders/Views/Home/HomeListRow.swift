import SwiftUI

/// Row label for a user list on the home screen: colored icon circle, name, incomplete count.
struct HomeListRow: View {
    let list: ReminderList
    var indent: CGFloat = 0
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    var body: some View {
        HStack(spacing: 12) {
            ListIconCircle(color: list.color, systemImage: list.icon, size: 32)
            Text(list.name)
                .foregroundStyle(isPixel ? px.ink : Color.primary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if store.pinnedListIds.contains(list.id) {
                Image(systemName: "pin.fill").font(.caption).foregroundStyle(isPixel ? px.inkDim : Color.secondary)
            }
            Text(list.isSmartList ? store.customSmartReminders(for: list).count : list.incompleteCount, format: .number)
                .foregroundStyle(isPixel ? px.inkDim : Color.secondary)
        }
        .padding(.leading, indent)
        .frame(minHeight: 44)
    }
}

/// Filled circle in the list color with a white SF Symbol.
struct ListIconCircle: View {
    let color: Color
    let systemImage: String
    var size: CGFloat = 30

    var body: some View {
        Group {
            if systemImage == "list.bullet" {
                ChecklistBulletGlyph().frame(width: size * 0.5, height: size * 0.5)
            } else {
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.45, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background(color, in: Circle())
        .accessibilityHidden(true)
    }
}

/// Default list glyph (matches Android ChecklistBulletIcon): a check on the first row,
/// dots on the other two, each followed by a bar. Drawn on a 24-unit grid.
struct ChecklistBulletGlyph: View {
    var body: some View {
        Canvas { ctx, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            var strokes = Path()
            strokes.move(to: p(2.6, 6.2)); strokes.addLine(to: p(4.6, 8.2)); strokes.addLine(to: p(8.6, 3.8))
            for y in [6.2, 12.4, 18.6] as [CGFloat] {
                strokes.move(to: p(11.8, y)); strokes.addLine(to: p(21.2, y))
            }
            ctx.stroke(strokes, with: .foreground,
                       style: StrokeStyle(lineWidth: 2.6 * s, lineCap: .round, lineJoin: .round))
            var dots = Path()
            for y in [12.4, 18.6] as [CGFloat] {
                dots.addEllipse(in: CGRect(x: 3.6 * s, y: (y - 2) * s, width: 4 * s, height: 4 * s))
            }
            ctx.fill(dots, with: .foreground)
        }
    }
}
