import Foundation
import CoreGraphics

private var checks = 0
private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    if !condition() { fatalError("Pixel menu check failed: \(message)") }
}

var lifecycle = PixelMenuLifecycle()
let first = lifecycle.begin()
expect(lifecycle.phase == .opening, "opening begins")
lifecycle.opened(first)
expect(lifecycle.phase == .open, "matching completion enables input")
expect(lifecycle.close(first), "the first close is accepted")
expect(!lifecycle.close(first), "duplicate close cannot queue another action")
expect(lifecycle.finish(first), "close completes")
expect(!lifecycle.finish(first), "duplicate completion is ignored")
let second = lifecycle.begin()
lifecycle.opened(first)
expect(lifecycle.phase == .opening, "old opening completion cannot enable new input")
expect(!lifecycle.close(first), "old close cannot close the new presentation")
expect(!lifecycle.finish(first), "old dismissal cannot clear a new menu")
lifecycle.opened(second)
expect(lifecycle.phase == .open, "new presentation opens normally")
expect(lifecycle.close(second), "new close succeeds")
expect(lifecycle.finish(second), "new cleanup succeeds")

let interrupted = lifecycle.begin()
expect(lifecycle.close(interrupted), "an opening menu can be cancelled")
lifecycle.opened(interrupted)
expect(lifecycle.phase == .closing, "late opening completion cannot revive a cancelled menu")
expect(lifecycle.finish(interrupted), "cancelled opening can clean up")

expect(PixelMenuMotion.stepped(-1, steps: 3) == 0, "negative progress clamps")
expect(PixelMenuMotion.stepped(2, steps: 3) == 1, "overshoot clamps")
expect(PixelMenuMotion.stepped(0.5, steps: 3) == 1.0 / 3, "switch moves through discrete steps")
expect(PixelMenuMotion.stepped(0.5, steps: 0) == 0, "invalid step count is safe")
var previous = 0.0
for i in 0...100 {
    let value = PixelMenuMotion.stepped(Double(i) / 100, steps: 5)
    expect(value >= previous && value <= 1, "quantized reveal remains monotonic")
    previous = value
}
let settled = PixelMenuMotion.reveal(1, reducedMotion: false)
expect(settled.width == 1 && settled.height == 1 && settled.dip == 0, "reveal settles without an offset")
let reduced = PixelMenuMotion.reveal(0.1, reducedMotion: true)
expect(reduced.width == 1 && reduced.height == 1 && reduced.dip == 0, "reduce motion skips unrolling")
expect(PixelMenuMotion.closeDuration < PixelMenuMotion.openDuration, "dismissal is shorter than opening")

let viewports = [CGRect(x: 0, y: 0, width: 120, height: 100),
                 CGRect(x: 0, y: 24, width: 320, height: 580),
                 CGRect(x: 60, y: 40, width: 700, height: 420)]
for viewport in viewports {
    for point in [CGPoint(x: viewport.minX, y: viewport.minY),
                  CGPoint(x: viewport.maxX - 20, y: viewport.minY),
                  CGPoint(x: viewport.minX, y: viewport.maxY - 20),
                  CGPoint(x: viewport.midX, y: viewport.midY),
                  CGPoint(x: viewport.maxX + 100, y: viewport.maxY + 100)] {
        for height in [CGFloat(20), 200, 5000] {
            let placement = PixelMenuPlacement.resolve(viewport: viewport,
                                                       source: CGRect(origin: point, size: CGSize(width: 20, height: 20)),
                                                       contentHeight: height)
            expect(placement.frame.width > 0 && placement.frame.height > 0, "scrollable viewport has positive dimensions")
            expect(placement.frame.minX >= viewport.minX && placement.frame.maxX <= viewport.maxX, "horizontal bounds stay within the current window")
            expect(placement.frame.minY >= viewport.minY && placement.frame.maxY <= viewport.maxY, "vertical bounds stay within the current window")
            expect((0...1).contains(placement.pivotX), "anchor pivot remains valid")
        }
    }
}
let bottom = PixelMenuPlacement.resolve(viewport: CGRect(x: 0, y: 0, width: 390, height: 800),
                                        source: CGRect(x: 300, y: 740, width: 40, height: 40), contentHeight: 200)
expect(bottom.opensAbove, "a bottom toolbar menu opens upwards")
let top = PixelMenuPlacement.resolve(viewport: CGRect(x: 0, y: 0, width: 390, height: 800),
                                     source: CGRect(x: 300, y: 30, width: 40, height: 40), contentHeight: 200)
expect(!top.opensAbove, "a top toolbar menu opens downwards")
print("Pixel menu lifecycle, motion and placement: \(checks) checks passed")
