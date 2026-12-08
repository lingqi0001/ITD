import Foundation
import CoreGraphics

/// Shared, platform-independent decisions for the pixel menu. Durations are an iOS recipe,
/// rather than a conversion of Compose's spring parameters.
enum PixelMenuMotion {
    static let openDuration = 0.21
    static let closeDuration = 0.15
    static let submenuDuration = 0.18
    static let switchDuration = 0.12

    static func stepped(_ progress: Double, steps: Int) -> Double {
        guard steps > 0 else { return 0 }
        let p = min(max(progress, 0), 1)
        return p >= 0.999 ? 1 : floor(p * Double(steps)) / Double(steps)
    }

    static func reveal(_ progress: Double, reducedMotion: Bool) -> (width: CGFloat, height: CGFloat, dip: CGFloat) {
        guard !reducedMotion else { return (1, 1, 0) }
        let frames: [(CGFloat, CGFloat, CGFloat)] = [
            (0.55, 0.12, 0), (0.70, 0.30, 0), (0.85, 0.52, 0),
            (1, 0.78, 0), (1, 1, 1), (1, 1, 0),
        ]
        let index = min(max(Int(min(max(progress, 0), 1) * Double(frames.count)), 0), frames.count - 1)
        return frames[index]
    }
}

struct PixelMenuPlacement {
    var frame: CGRect
    var opensAbove: Bool
    var pivotX: CGFloat

    static func resolve(viewport: CGRect, source: CGRect, contentHeight: CGFloat, preferredWidth: CGFloat = 300) -> Self {
        let safe = viewport.insetBy(dx: min(12, max(0, viewport.width / 8)),
                                    dy: min(8, max(0, viewport.height / 8)))
        let width = min(max(1, preferredWidth), max(1, safe.width))
        let below = min(safe.height, max(0, safe.maxY - source.maxY - 6))
        let above = min(safe.height, max(0, source.minY - safe.minY - 6))
        let wanted = max(44, contentHeight)
        let opensAbove = below < wanted && above > below
        let available = opensAbove ? above : below
        // A trigger near the centre of a very small viewport may leave neither side usable.
        // In that case use a scrollable panel within the viewport instead of a negative frame.
        let height = min(wanted, available >= 88 ? available : safe.height)
        let x = min(max(source.midX - width / 2, safe.minX), max(safe.minX, safe.maxX - width))
        let proposedY = opensAbove ? source.minY - 6 - height : source.maxY + 6
        let y = min(max(proposedY, safe.minY), max(safe.minY, safe.maxY - height))
        let pivot = min(max((source.midX - x) / width, 0), 1)
        return Self(frame: CGRect(x: x, y: y, width: width, height: height), opensAbove: opensAbove, pivotX: pivot)
    }
}

/// A completion from an old presentation must never close a newly opened menu.
struct PixelMenuLifecycle {
    enum Phase: Equatable { case hidden, opening, open, closing }
    private(set) var phase: Phase = .hidden
    private(set) var generation: UInt = 0

    mutating func begin() -> UInt {
        generation &+= 1
        phase = .opening
        return generation
    }

    mutating func opened(_ token: UInt) {
        if token == generation && phase == .opening { phase = .open }
    }

    mutating func close(_ token: UInt) -> Bool {
        guard token == generation, phase == .opening || phase == .open else { return false }
        phase = .closing
        return true
    }

    mutating func finish(_ token: UInt) -> Bool {
        guard token == generation, phase == .closing else { return false }
        phase = .hidden
        return true
    }
}
