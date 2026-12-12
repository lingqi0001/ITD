import Observation
import SwiftUI
import UIKit

func journalSmoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
    guard edge1 > edge0 else { return x >= edge1 ? 1 : 0 }
    let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
    return t * t * (3 - 2 * t)
}

private func journalLerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
    a + (b - a) * t
}

private func journalLerpRect(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
    CGRect(
        x: journalLerp(a.minX, b.minX, t),
        y: journalLerp(a.minY, b.minY, t),
        width: journalLerp(a.width, b.width, t),
        height: journalLerp(a.height, b.height, t)
    )
}

/// Damped harmonic oscillator matching Compose `spring(dampingRatio, stiffness)` (unit mass).
struct JournalSpringSpec {
    let dampingRatio: Double
    let stiffness: Double
    let threshold: Double

    /// Enter: damping 0.88, stiffness 160 (Android GlasmioFluidZoomConfig).
    static let enter = JournalSpringSpec(dampingRatio: 0.88, stiffness: 160, threshold: 0.0005)
    /// Exit: damping 1.0, stiffness 195.
    static let exit = JournalSpringSpec(dampingRatio: 1.0, stiffness: 195, threshold: 0.0005)
    /// Recover progress/pull: damping 0.88, stiffness 200.
    static let recover = JournalSpringSpec(dampingRatio: 0.88, stiffness: 200, threshold: 0.0005)
    /// Recover drag offset (pixels): damping 0.88, stiffness 200.
    static let recoverOffset = JournalSpringSpec(dampingRatio: 0.88, stiffness: 200, threshold: 0.5)

    func evaluate(start: Double, target: Double, velocity: Double, elapsed t: Double) -> (value: Double, velocity: Double, settled: Bool) {
        let x0 = start - target
        let v0 = velocity
        let w0 = sqrt(stiffness)
        let zeta = dampingRatio
        let x: Double
        let v: Double

        if zeta < 1.0 {
            let wd = w0 * sqrt(1.0 - zeta * zeta)
            let decay = exp(-zeta * w0 * t)
            let a = x0
            let b = (v0 + zeta * w0 * x0) / wd
            let cosT = cos(wd * t)
            let sinT = sin(wd * t)
            x = decay * (a * cosT + b * sinT)
            v = decay * ((b * wd - a * zeta * w0) * cosT - (a * wd + b * zeta * w0) * sinT)
        } else {
            let decay = exp(-w0 * t)
            let c = v0 + w0 * x0
            x = decay * (x0 + c * t)
            v = decay * (c - w0 * (x0 + c * t))
        }

        let settled = abs(x) < threshold && abs(v) < threshold * 12.0
        return settled ? (target, 0, true) : (target + x, v, false)
    }
}

private struct SpringScalarTrack {
    var value: Double = 0
    var velocity: Double = 0
    private var startValue: Double = 0
    private var targetValue: Double = 0
    private var startVelocity: Double = 0
    private var startTime: CFTimeInterval = 0
    private var spec: JournalSpringSpec = .enter
    private(set) var isAnimating = false

    mutating func snap(to v: Double) {
        value = v
        targetValue = v
        velocity = 0
        isAnimating = false
    }

    mutating func animate(to target: Double, spec: JournalSpringSpec, now: CFTimeInterval, initialVelocity: Double? = nil) {
        startValue = value
        targetValue = target
        startVelocity = initialVelocity ?? velocity
        startTime = now
        self.spec = spec
        isAnimating = true
    }

    mutating func step(now: CFTimeInterval) -> Bool {
        guard isAnimating else { return false }
        let dt = max(0, now - startTime)
        let result = spec.evaluate(start: startValue, target: targetValue, velocity: startVelocity, elapsed: dt)
        value = result.value
        velocity = result.velocity
        if result.settled {
            isAnimating = false
            return true
        }
        return false
    }
}

struct JournalSourceRecord {
    let rect: CGRect
    let layoutSize: CGSize
}

struct JournalZoomFrame {
    let progress: CGFloat
    let rawProgress: CGFloat
    let outerRect: CGRect
    let sourceRect: CGRect
    let snapshotWidth: CGFloat
    let hostSize: CGSize
    let cornerRadius: CGFloat
    let outerContainerAlpha: CGFloat
    let isFallbackDismiss: Bool
    let isSettledOpen: Bool
    let isDragging: Bool
    let dragFraction: CGFloat
    let dragScale: CGFloat
}

/// Coordinates the Android-matched Journal note fluid zoom open/drag/close transition at display rate.
@MainActor
@Observable
final class CountdownJournalZoomController {
    private(set) var activeRoute: CountdownRoute?
    private(set) var retainedItem: CountdownItem?
    private(set) var retainedImportedSource: CountdownImportedSource?
    private(set) var frozenNoteItem: CountdownItem?
    private(set) var frozenNoteNow: Date = Date()
    private(set) var frozenNoteCover: UIImage?
    private(set) var slotIndex: Int = 0

    private(set) var isClosing = false
    private(set) var isDragging = false
    private(set) var isFallbackDismiss = false
    /// Opened from a magazine poster: the detail flies from / back onto the poster, not the journal note.
    private(set) var openedFromPoster = false
    /// The home poster's size when the flight began (the flying copy keeps its home layout at this size).
    private(set) var posterHomeSize: CGSize = .zero

    var hostSize: CGSize = .zero
    var scrollViewportRect: CGRect?
    var listPivot: CGPoint?

    private var sourceRecords: [String: JournalSourceRecord] = [:]
    private var posterRecords: [String: JournalSourceRecord] = [:]
    private var activeRecords: [String: JournalSourceRecord] { openedFromPoster ? posterRecords : sourceRecords }
    private var snapshotOriginRecord: JournalSourceRecord?
    private var dismissStartRect: CGRect?
    private var dismissStartProgress: CGFloat = 1
    private var dismissStartCornerRadius: CGFloat = 0
    private var dismissStartListScale: CGFloat = 1

    private var openTrack = SpringScalarTrack()
    private var pullTrack = SpringScalarTrack()
    private var offsetXTrack = SpringScalarTrack()
    private var offsetYTrack = SpringScalarTrack()

    private var liveGestureActive = false
    private var liveGesturePull: CGFloat = 0
    private var liveGestureOffset: CGSize = .zero

    private var displayLink: CADisplayLink?
    private var onCloseCompleted: (() -> Void)?

    // Config constants matching Android GlasmioFluidZoomConfig + MainActivity.
    static let backgroundHiddenScale: CGFloat = 0.82
    static let backgroundDimAlpha: CGFloat = 0.22
    static let movingCornerRadius: CGFloat = 18
    static let detachedCornerRadius: CGFloat = 36
    static let containerMinAlpha: CGFloat = 0.65
    static let dismissDragThreshold: CGFloat = 140
    static let dismissDistanceRange: CGFloat = 240
    static let dismissVelocityThreshold: CGFloat = 900

    var isActive: Bool { activeRoute != nil }

    var activeId: String? {
        switch activeRoute {
        case .own(let id), .imported(let id): return id
        case nil: return nil
        }
    }

    /// Journal note hidden while it is the zoom source.
    var hiddenSourceId: String? {
        guard let id = activeId, !isFallbackDismiss, !openedFromPoster else { return nil }
        return id
    }

    /// Carousel poster hidden (with its shadow) while it is the zoom source.
    var hiddenPosterId: String? {
        guard let id = activeId, !isFallbackDismiss, openedFromPoster else { return nil }
        return id
    }

    private var currentPull: CGFloat {
        liveGestureActive ? liveGesturePull : CGFloat(pullTrack.value)
    }

    private var currentOffset: CGSize {
        liveGestureActive ? liveGestureOffset : CGSize(width: offsetXTrack.value, height: offsetYTrack.value)
    }

    var effectiveProgress: CGFloat {
        let open = min(max(CGFloat(openTrack.value), 0), 1.05)
        if isClosing { return min(max(open, 0), 1) }
        let pull = min(max(currentPull, 0), 1)
        return min(max(open * (1 - pull * 0.50), 0), 1)
    }

    var listContentScale: CGFloat {
        guard activeRoute != nil else { return 1 }
        if isClosing {
            let denom = max(dismissStartProgress, 0.05)
            let closeT = 1 - min(max(CGFloat(openTrack.value) / denom, 0), 1)
            let fastStartSlowEnd = 1 - pow(1 - closeT, 1.25)
            return journalLerp(dismissStartListScale, 1, fastStartSlowEnd)
        }
        let open = min(max(CGFloat(openTrack.value), 0), 1)
        let pull = min(max(currentPull, 0), 1)
        let hiddenScale: CGFloat = open >= 0.85
            ? journalLerp(1, Self.backgroundHiddenScale, journalSmoothstep(0.85, 0.96, open))
            : 1
        if pull > 0 && hiddenScale < 1 {
            return journalLerp(hiddenScale, 1, journalSmoothstep(0, 1, pull) * 0.35)
        }
        return hiddenScale
    }

    func recordSourceFrame(id: String, frame: CGRect, layoutSize: CGSize) {
        guard let record = unscaledRecord(frame: frame, layoutSize: layoutSize) else { return }
        sourceRecords[id] = record
    }

    func recordPosterFrame(id: String, frame: CGRect, layoutSize: CGSize) {
        guard let record = unscaledRecord(frame: frame, layoutSize: layoutSize) else { return }
        posterRecords[id] = record
    }

    func removePosterFrame(id: String) {
        posterRecords.removeValue(forKey: id)
    }

    private func unscaledRecord(frame: CGRect, layoutSize: CGSize) -> JournalSourceRecord? {
        guard frame.width > 0, frame.height > 0, layoutSize.width > 0, layoutSize.height > 0 else { return nil }
        let scale = listContentScale
        let center: CGPoint
        if scale >= 0.5 && scale <= 0.9995, let pivot = listPivot {
            // Invert the background list scale around listPivot; geo.size inside .scaleEffect is unscaled,
            // and frame.midX/midY preserves the unrotated center of the tilted note.
            center = CGPoint(
                x: pivot.x + (frame.midX - pivot.x) / scale,
                y: pivot.y + (frame.midY - pivot.y) / scale
            )
        } else {
            center = CGPoint(x: frame.midX, y: frame.midY)
        }
        let unscaledRect = CGRect(
            x: center.x - layoutSize.width * 0.5,
            y: center.y - layoutSize.height * 0.5,
            width: layoutSize.width,
            height: layoutSize.height
        )
        return JournalSourceRecord(rect: unscaledRect, layoutSize: layoutSize)
    }

    func removeSourceFrame(id: String) {
        sourceRecords.removeValue(forKey: id)
    }

    private func visibleViewportRect() -> CGRect {
        if let scrollViewportRect, scrollViewportRect.width > 0, scrollViewportRect.height > 0 {
            return scrollViewportRect
        }
        return CGRect(origin: .zero, size: hostSize)
    }

    private func isVisibleInViewport(_ rect: CGRect) -> Bool {
        guard rect.width > 0, rect.height > 0 else { return false }
        let viewport = visibleViewportRect()
        guard viewport.width > 0, viewport.height > 0 else { return true }
        let intersection = rect.intersection(viewport)
        return !intersection.isNull && intersection.width > 1 && intersection.height > 4
    }

    private func currentTargetSourceRecord() -> JournalSourceRecord {
        if let id = activeId {
            if let live = activeRecords[id] {
                if isVisibleInViewport(live.rect) {
                    return live
                }
            } else if !isFallbackDismiss, let snap = snapshotOriginRecord, isVisibleInViewport(snap.rect) {
                return snap
            }
        }
        let w = hostSize.width > 0 ? hostSize.width : 390
        let h = hostSize.height > 0 ? hostSize.height : 844
        let rect = CGRect(x: w * 0.06, y: h * 0.44, width: w * 0.88, height: h * 0.10)
        return JournalSourceRecord(rect: rect, layoutSize: snapshotOriginRecord?.layoutSize ?? rect.size)
    }

    private func computeGestureTargetRect(fullRect: CGRect) -> CGRect {
        let pull = min(max(currentPull, 0), 1)
        let offset = currentOffset
        if pull <= 0.0001 && offset == .zero { return fullRect }
        let scale = journalLerp(1, 0.78, pull)
        let newW = fullRect.width * scale
        let newH = fullRect.height * scale
        let cx = fullRect.midX + offset.width
        let cy = fullRect.midY + offset.height
        return CGRect(x: cx - newW * 0.5, y: cy - newH * 0.5, width: newW, height: newH)
    }

    func currentFrame() -> JournalZoomFrame {
        let size = (hostSize.width > 0 && hostSize.height > 0) ? hostSize : CGSize(width: 390, height: 844)
        let fullRect = CGRect(origin: .zero, size: size)
        let srcRecord = currentTargetSourceRecord()
        let srcRect = srcRecord.rect
        let snapshotWidth = max(snapshotOriginRecord?.layoutSize.width ?? srcRecord.layoutSize.width, 1)
        let open = CGFloat(openTrack.value)
        let eff = effectiveProgress
        let pull = min(max(currentPull, 0), 1)

        let outerRect: CGRect
        var corner: CGFloat
        let containerAlpha: CGFloat

        let capturedStart = dismissStartRect
        let isFromFullScreenDismiss = isClosing && capturedStart != nil && !isFallbackDismiss &&
            abs(capturedStart!.minX) < 1 && abs(capturedStart!.minY) < 1 &&
            abs(capturedStart!.width - size.width) < 1 && abs(capturedStart!.height - size.height) < 1

        if isClosing, let capturedStart, !isFromFullScreenDismiss {
            let denom = max(dismissStartProgress, 0.05)
            let u = min(max(open / denom, 0), 1.02)
            if isFallbackDismiss {
                let fallbackRect = CGRect(x: size.width * 0.08, y: size.height * 0.14, width: size.width * 0.84, height: size.height * 0.72)
                outerRect = journalLerpRect(fallbackRect, capturedStart, u)
                corner = journalLerp(Self.detachedCornerRadius, dismissStartCornerRadius, min(max(u, 0), 1))
                containerAlpha = min(max(u, 0), 1)
            } else {
                outerRect = journalLerpRect(srcRect, capturedStart, u)
                let uc = min(max(u, 0), 1)
                corner = journalLerp(0, dismissStartCornerRadius, uc)
                let movingRadius = Self.movingCornerRadius * 4 * uc * (1 - uc)
                corner = max(corner, movingRadius)
                containerAlpha = journalLerp(Self.containerMinAlpha, 1, journalSmoothstep(0, 0.72, eff))
            }
        } else {
            let targetRect = computeGestureTargetRect(fullRect: fullRect)
            let oc = min(max(open, 0), 1)
            let tX = journalSmoothstep(0, 0.56, oc)
            let tTop = 1 - pow(1 - oc, 1.45)
            let tBottom = pow(oc, 1.18)
            let overshoot = max(open - 1, 0) * 0.4
            let xLeft = journalLerp(srcRect.minX, targetRect.minX, min(tX + overshoot, 1.02))
            let yTop = journalLerp(srcRect.minY, targetRect.minY, min(tTop + overshoot, 1.02))
            let xRight = journalLerp(srcRect.maxX, targetRect.maxX, min(tX + overshoot, 1.02))
            let yBottom = journalLerp(srcRect.maxY, targetRect.maxY, min(tBottom + overshoot, 1.02))
            outerRect = CGRect(x: xLeft, y: yTop, width: max(0, xRight - xLeft), height: max(0, yBottom - yTop))

            let detachBlend = journalSmoothstep(0, 0.25, pull)
            let endCorner = journalLerp(0, Self.detachedCornerRadius, detachBlend)
            corner = journalLerp(0, endCorner, oc)
            let movingRadius = Self.movingCornerRadius * 4 * oc * (1 - oc)
            corner = max(corner, movingRadius)
            containerAlpha = journalLerp(Self.containerMinAlpha, 1, journalSmoothstep(0, 0.72, eff))
        }

        let settledOpen = !isClosing &&
            !isDragging &&
            !liveGestureActive &&
            open >= 0.999 &&
            pull <= 0.001 &&
            currentOffset == .zero

        let liveDragScale: CGFloat
        if isClosing, let capturedStart, !isFromFullScreenDismiss {
            let u = min(max(open / max(dismissStartProgress, 0.05), 0), 1)
            liveDragScale = journalLerp(1, min(max(capturedStart.width / max(size.width, 1), 0.65), 1), u)
        } else {
            liveDragScale = journalLerp(1, 0.78, pull)
        }

        return JournalZoomFrame(
            progress: eff,
            rawProgress: min(max(open, 0), 1.03),
            outerRect: outerRect,
            sourceRect: srcRect,
            snapshotWidth: snapshotWidth,
            hostSize: size,
            cornerRadius: max(corner, 0),
            outerContainerAlpha: min(max(containerAlpha, 0), 1),
            isFallbackDismiss: isFallbackDismiss,
            isSettledOpen: settledOpen,
            isDragging: isDragging,
            dragFraction: pull,
            dragScale: liveDragScale
        )
    }

    func open(
        route: CountdownRoute,
        item: CountdownItem,
        slot: Int,
        now: Date,
        cover: UIImage?,
        importedSource: CountdownImportedSource? = nil,
        fromPoster: Bool = false
    ) {
        let timestamp = CACurrentMediaTime()
        let resumingSame = activeRoute == route && openedFromPoster == fromPoster && (openTrack.value > 0.001 || isClosing)
        openedFromPoster = fromPoster
        if fromPoster { posterHomeSize = posterRecords[item.id]?.rect.size ?? .zero }
        retainedItem = item
        retainedImportedSource = importedSource
        frozenNoteItem = item
        frozenNoteNow = now
        frozenNoteCover = cover
        slotIndex = slot
        onCloseCompleted = nil

        if UIAccessibility.isReduceMotionEnabled {
            activeRoute = route
            snapshotOriginRecord = activeRecords[item.id]
            isClosing = false
            isFallbackDismiss = false
            isDragging = false
            liveGestureActive = false
            dismissStartRect = nil
            openTrack.snap(to: 1)
            pullTrack.snap(to: 0)
            offsetXTrack.snap(to: 0)
            offsetYTrack.snap(to: 0)
            stopDisplayLink()
            return
        }

        if resumingSame {
            let resumeFrame = currentFrame()
            isClosing = false
            isFallbackDismiss = false
            dismissStartRect = nil
            let fullCenter = CGPoint(x: resumeFrame.hostSize.width * 0.5, y: resumeFrame.hostSize.height * 0.5)
            let liveCenter = CGPoint(x: resumeFrame.outerRect.midX, y: resumeFrame.outerRect.midY)
            let resumedPull = min(max((1 - resumeFrame.outerRect.width / max(resumeFrame.hostSize.width, 1)) / 0.22, 0), 1)
            let resumedOpen = min(max(resumeFrame.progress, 0.05), 1)
            activeRoute = route
            liveGestureActive = false
            openTrack.snap(to: Double(resumedOpen))
            pullTrack.snap(to: Double(resumedPull))
            offsetXTrack.snap(to: Double(liveCenter.x - fullCenter.x))
            offsetYTrack.snap(to: Double(liveCenter.y - fullCenter.y))
            openTrack.animate(to: 1, spec: .enter, now: timestamp, initialVelocity: 0)
            pullTrack.animate(to: 0, spec: .recover, now: timestamp, initialVelocity: 0)
            offsetXTrack.animate(to: 0, spec: .recoverOffset, now: timestamp, initialVelocity: 0)
            offsetYTrack.animate(to: 0, spec: .recoverOffset, now: timestamp, initialVelocity: 0)
            startDisplayLink()
            return
        }

        snapshotOriginRecord = activeRecords[item.id]
        isClosing = false
        isFallbackDismiss = false
        isDragging = false
        liveGestureActive = false
        liveGesturePull = 0
        liveGestureOffset = .zero
        dismissStartRect = nil
        activeRoute = route
        openTrack.snap(to: 0)
        pullTrack.snap(to: 0)
        offsetXTrack.snap(to: 0)
        offsetYTrack.snap(to: 0)
        openTrack.animate(to: 1, spec: .enter, now: timestamp, initialVelocity: 0)
        startDisplayLink()
    }

    func close(initialVelocity: CGFloat = 0, completion: (() -> Void)? = nil) {
        guard let id = activeId, !isClosing else {
            completion?()
            return
        }
        onCloseCompleted = completion

        if UIAccessibility.isReduceMotionEnabled {
            finishCloseImmediately()
            return
        }

        let liveFrame = currentFrame()
        let liveBounds = activeRecords[id]?.rect
        let hasValidTarget = liveBounds.map(isVisibleInViewport) ?? false

        isFallbackDismiss = !hasValidTarget
        dismissStartRect = liveFrame.outerRect
        dismissStartProgress = max(liveFrame.progress, 0.05)
        dismissStartListScale = listContentScale
        dismissStartCornerRadius = liveFrame.cornerRadius
        isClosing = true
        isDragging = false
        liveGestureActive = false
        liveGesturePull = 0
        liveGestureOffset = .zero

        let now = CACurrentMediaTime()
        openTrack.snap(to: Double(dismissStartProgress))
        pullTrack.snap(to: 0)
        offsetXTrack.snap(to: 0)
        offsetYTrack.snap(to: 0)
        openTrack.animate(to: 0, spec: .exit, now: now, initialVelocity: Double(initialVelocity))
        startDisplayLink()
    }

    func updateGesture(pull: CGFloat, offset: CGSize) {
        guard !isClosing else { return }
        stopDisplayLink()
        isDragging = true
        liveGestureActive = true
        liveGesturePull = min(max(pull, 0), 1)
        liveGestureOffset = offset
    }

    func cancelGestureToOpen() {
        guard activeRoute != nil, !isClosing else { return }
        guard isDragging || liveGestureActive || currentPull > 0.001 || currentOffset != .zero else { return }
        let startPull = currentPull
        let startOffset = currentOffset
        isDragging = false
        liveGestureActive = false
        liveGesturePull = 0
        liveGestureOffset = .zero
        let now = CACurrentMediaTime()
        pullTrack.snap(to: Double(startPull))
        offsetXTrack.snap(to: Double(startOffset.width))
        offsetYTrack.snap(to: Double(startOffset.height))
        openTrack.animate(to: 1, spec: .recover, now: now, initialVelocity: 0)
        pullTrack.animate(to: 0, spec: .recover, now: now, initialVelocity: 0)
        offsetXTrack.animate(to: 0, spec: .recoverOffset, now: now, initialVelocity: 0)
        offsetYTrack.animate(to: 0, spec: .recoverOffset, now: now, initialVelocity: 0)
        startDisplayLink()
    }

    private func finishCloseImmediately() {
        stopDisplayLink()
        openTrack.snap(to: 0)
        pullTrack.snap(to: 0)
        offsetXTrack.snap(to: 0)
        offsetYTrack.snap(to: 0)
        activeRoute = nil
        retainedItem = nil
        retainedImportedSource = nil
        frozenNoteItem = nil
        frozenNoteCover = nil
        isClosing = false
        isFallbackDismiss = false
        openedFromPoster = false
        isDragging = false
        liveGestureActive = false
        dismissStartRect = nil
        let done = onCloseCompleted
        onCloseCompleted = nil
        done?()
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let target = TickTarget { [weak self] link in
            guard let self else {
                link.invalidate()
                return
            }
            self.tick(link)
        }
        let link = CADisplayLink(target: target, selector: #selector(TickTarget.tick(_:)))
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        _ = openTrack.step(now: now)
        _ = pullTrack.step(now: now)
        _ = offsetXTrack.step(now: now)
        _ = offsetYTrack.step(now: now)

        if !openTrack.isAnimating && !pullTrack.isAnimating && !offsetXTrack.isAnimating && !offsetYTrack.isAnimating {
            if isClosing {
                finishCloseImmediately()
            } else {
                stopDisplayLink()
            }
        }
    }

    @MainActor
    private final class TickTarget: NSObject {
        let onTick: (CADisplayLink) -> Void
        init(_ onTick: @escaping (CADisplayLink) -> Void) { self.onTick = onTick }
        @objc func tick(_ link: CADisplayLink) { onTick(link) }
    }
}

/// Full-screen overlay hosting the Journal note's fluid zoom, cover preview pager, and title handover.
struct CountdownJournalZoomOverlay: View {
    @Bindable var controller: CountdownJournalZoomController
    let now: Date
    var onRestoreFocus: ((String) -> Void)? = nil

    @EnvironmentObject private var store: CountdownStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.appChrome) private var chrome
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var appColorScheme
    @AppStorage("navigation.timer") private var showTimerTab = true
    @State private var showSkin = false
    @State private var showPosterEditor = false

    @State private var pager = CountdownPreviewPager()
    @State private var highResCover: UIImage?
    @State private var titleRectInCard: CGRect = .zero
    @State private var cardFrame: CGRect = .zero
    @State private var pageFrame: CGRect = .zero
    @State private var showInfo = false
    @State private var sourceSheet: CalendarSheet?
    @State private var openTimerAfterDetails = false
    @State private var showingTimer = false
    @State private var activeDragMode: DragMode?
    @State private var lastOpenedId: String?
    @GestureState private var isDismissGestureActive = false
    @AccessibilityFocusState private var accessibilityFocus: AccessibilityTarget?

    private enum DragMode {
        case pullDown
        case leftEdgeBack
    }

    private enum AccessibilityTarget: Hashable {
        case back
    }

    private var currentItem: CountdownItem? {
        guard let route = controller.activeRoute else { return nil }
        switch route {
        case .own(let id):
            return store.item(id: id) ?? controller.retainedItem
        case .imported(let id):
            return importedItem(id: id)?.item ?? controller.retainedItem
        }
    }

    private func importedItem(id: String) -> CountdownImportedItem? {
        store.importedItems(
            from: reminderStore.lists,
            events: calendarStore.events,
            calendars: calendarStore.calendars,
            now: now
        ).first { $0.id == id }
    }

    private var homeWidgetEventId: String? {
        guard case .imported(let id) = controller.activeRoute else { return nil }
        return importedItem(id: id)?.eventId
    }

    private func showDetails() {
        guard let route = controller.activeRoute else { return }
        switch route {
        case .own:
            showInfo = true
        case .imported(let id):
            let source = importedItem(id: id)?.source ?? controller.retainedImportedSource
            guard let source else { return }
            switch source {
            case .reminder(_, let reminderId):
                sourceSheet = .viewReminder(id: reminderId)
            case .event(let eventId):
                sourceSheet = .viewEvent(id: eventId)
            }
        }
    }

    private func infoDismissed() {
        guard openTimerAfterDetails else { return }
        openTimerAfterDetails = false
        controller.close {
            if showTimerTab, let chrome {
                if chrome.tab != .timer { chrome.select(.timer) }
            } else {
                showingTimer = true
            }
        }
    }

    var body: some View {
        GeometryReader { geo in
            let windowInsets = (UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive }?
                .windows.first { $0.isKeyWindow })?.safeAreaInsets ?? .zero
            let safeTop = max(geo.safeAreaInsets.top, windowInsets.top)
            let safeBottom = max(geo.safeAreaInsets.bottom, windowInsets.bottom)
            let hostSize = geo.size
            let frame = controller.currentFrame()

            Color.clear
                .onAppear { controller.hostSize = hostSize }
                .onChange(of: hostSize) { _, newSize in controller.hostSize = newSize }
                .overlay {
                    if let item = currentItem, controller.isActive {
                        overlayBody(item: item, frame: frame, hostSize: hostSize, safeTop: safeTop, safeBottom: safeBottom)
                            .simultaneousGesture(dismissGesture(hostSize: hostSize, safeBottom: safeBottom))
                            .accessibilityAddTraits(.isModal)
                            .accessibilityAction(.escape) {
                                controller.close()
                            }
                    }
                }
        }
        .ignoresSafeArea()
        .allowsHitTesting(controller.isActive)
        .onChange(of: controller.activeId) { oldId, newId in
            titleRectInCard = .zero
            activeDragMode = nil
            if let newId {
                lastOpenedId = newId
                let styles = CountdownPreviewStyle.allCases
                // Opened from its poster, the detail shows the poster page (Android initialPage = editorialPage).
                let saved: CountdownPreviewStyle = controller.openedFromPoster ? .editorial : CountdownPreviewStyleStore.get(newId)
                pager.reset(to: styles.firstIndex(of: saved) ?? 0)
                let path = currentItem?.imagePath
                highResCover = CountdownCoverStore.cachedImage(for: path, maxPixel: 1400)
                    ?? controller.frozenNoteCover
                DispatchQueue.main.async {
                    if controller.isActive {
                        accessibilityFocus = .back
                    }
                }
            } else {
                highResCover = nil
                accessibilityFocus = nil
                if let restoreId = oldId ?? lastOpenedId {
                    DispatchQueue.main.async {
                        onRestoreFocus?(restoreId)
                    }
                }
            }
        }
        .task(id: "\(controller.activeId ?? "")|\(currentItem?.imagePath ?? "")") {
            guard controller.isActive, let path = currentItem?.imagePath else { return }
            let loaded = await CountdownCoverStore.loadImage(for: path, maxPixel: 1400)
            guard !Task.isCancelled, controller.isActive else { return }
            if let loaded {
                highResCover = loaded
            }
        }
        .onChange(of: pager.selectedPage) { _, page in
            guard let id = controller.activeId else { return }
            CountdownPreviewStyleStore.set(id, CountdownPreviewStyle.allCases[page])
        }
        .onChange(of: store.items) { _, _ in
            if case .own(let id) = controller.activeRoute,
               store.item(id: id) == nil,
               !controller.isClosing {
                controller.close()
            }
        }
        .onChange(of: isDismissGestureActive) { _, active in
            guard !active else { return }
            // GestureState resets when the system cancels the drag without calling onEnded.
            Task { @MainActor in
                guard !isDismissGestureActive, activeDragMode != nil else { return }
                activeDragMode = nil
                if !controller.isClosing {
                    controller.cancelGestureToOpen()
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, activeDragMode != nil {
                activeDragMode = nil
                if !controller.isClosing {
                    controller.cancelGestureToOpen()
                }
            }
        }
        .sheet(isPresented: $showInfo, onDismiss: infoDismissed) {
            Group {
                if case .own(let id) = controller.activeRoute,
                   let item = store.item(id: id) ?? controller.retainedItem {
                    CountdownInfoSheet(item: item) {
                        openTimerAfterDetails = true
                        showInfo = false
                    }
                }
            }
            .appStores()
        }
        .calendarSheets($sourceSheet)
        .linkedTimerScreen(isPresented: $showingTimer)
        .sheet(isPresented: $showSkin) {
            CountdownSkinSheet {
                showSkin = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    showPosterEditor = true
                }
            }
        }
        .sheet(isPresented: $showPosterEditor) {
            if let item = currentItem {
                EditorialEditorSheet(
                    item: item,
                    data: CountdownStyleData(item: item, now: now),
                    photo: highResCover ?? CountdownCoverStore.cachedImage(for: item.imagePath, maxPixel: 1400)
                )
            }
        }
    }

    @ViewBuilder
    private func overlayBody(
        item: CountdownItem,
        frame: JournalZoomFrame,
        hostSize: CGSize,
        safeTop: CGFloat,
        safeBottom: CGFloat
    ) -> some View {
        let cover = highResCover
            ?? CountdownCoverStore.cachedImage(for: item.imagePath, maxPixel: 1400)
            ?? controller.frozenNoteCover
        let pageDark = cover != nil || item.isTransparent || CountdownPalette.pageIsDark(item.resolvedArgb)
        let palette = CountdownStylePalette(argb: item.resolvedArgb)
        let data = CountdownStyleData(item: item, now: now)
        let appearance = CountdownPreviewAppearance(argb: item.resolvedArgb, cover: cover, transparent: item.isTransparent)
        let styles = CountdownPreviewStyle.allCases
        let selectedPage = pager.selectedPage
        let backdrop = CountdownDetailBackdrop(argb: item.resolvedArgb, cover: cover, transparent: item.isTransparent)

        let restTop = safeTop + 8 + 44 + 16
        let restBottom = safeBottom + 58
        let restHeight = max(hostSize.height - restTop - restBottom, 1)
        let restWidth = max(hostSize.width - 32, 1)
        let cardScale = frame.dragScale
        let fromPoster = controller.openedFromPoster
        let endTopY = frame.outerRect.minY + restTop * cardScale
        // From a poster the card grows out of the poster itself: its top starts at the poster's top.
        let currentTopY = frame.isFallbackDismiss
            ? endTopY
            : journalLerp(fromPoster ? frame.sourceRect.minY : frame.sourceRect.maxY, endTopY, min(max(frame.rawProgress, 0), 1.03))
        // From a poster the morphing poster card is the only thing in flight; the real card takes over only at
        // the very end, where the two are the same picture.
        let cardAlpha = frame.isFallbackDismiss
            ? frame.outerContainerAlpha
            : (fromPoster ? journalSmoothstep(posterHandoverStart, 1, frame.progress) : journalSmoothstep(0.08, 0.56, frame.progress))
        let posterFlying = fromPoster && !frame.isFallbackDismiss
        // Geometry of the morphing poster card (Android PosterFlight.rect / morph).
        let morph: CGFloat = frame.isFallbackDismiss ? 1 : min(max(frame.rawProgress / posterHandoverStart, 0), 1)
        let flightRect: CGRect = {
            let w = journalLerp(frame.sourceRect.width, restWidth * cardScale, morph)
            let h = journalLerp(frame.sourceRect.height, restHeight * cardScale, morph)
            let cx = journalLerp(frame.sourceRect.midX, frame.outerRect.midX, morph)
            return CGRect(x: cx - w / 2, y: currentTopY, width: w, height: h)
        }()

        let titleReveal: CGFloat = {
            if pager.selectedPage != 0 || titleRectInCard.height <= 0 {
                return cardAlpha
            }
            let top = currentTopY + titleRectInCard.minY * cardScale
            let h = max(titleRectInCard.height * cardScale, 1)
            let visibleBottom = min(frame.outerRect.maxY, hostSize.height)
            return cardAlpha * min(max((visibleBottom - top) / h, 0), 1)
        }()

        let snapshotAlpha: CGFloat = (frame.isFallbackDismiss || fromPoster)
            ? 0
            : 1 - max(
                journalSmoothstep(0.10, 0.90, titleReveal),
                journalSmoothstep(0.30, 0.85, frame.progress)
            )

        let tilt = CountdownJournalMetrics.tilt(for: controller.slotIndex) * (1 - journalSmoothstep(0, 0.42, frame.progress))
        let snapshotWidth = frame.snapshotWidth
        let snapshotScale = max(1, frame.outerRect.width / snapshotWidth)
        let noteItem = controller.frozenNoteItem ?? item
        let noteNow = controller.frozenNoteNow
        let noteCoverSource: CountdownJournalNote.CoverSource = controller.frozenNoteItem != nil
            ? .fixed(controller.frozenNoteCover)
            : .automatic

        let containerClip = RoundedRectangle(cornerRadius: frame.cornerRadius, style: .continuous)

        ZStack(alignment: .topLeading) {
            // Dim scrim behind the flying container.
            // From a poster no dim falls over the home page: it would show through the half-faded detail page as
            // a muddy veil mid-flight. The home page simply cross-fades into the detail page around the card.
            Color.black
                .opacity(fromPoster ? 0 : CountdownJournalZoomController.backgroundDimAlpha * frame.progress)
                .ignoresSafeArea()
                .accessibilityHidden(true)

            // Clipped zoom container holding ambient backdrop, preview card, page dots, flying note, and toolbar.
            ZStack(alignment: .topLeading) {
                // 1. Ambient outer backdrop (fades out early so journal paper shows through on close).
                backdrop
                    .frame(width: hostSize.width, height: hostSize.height)
                    .opacity(frame.outerContainerAlpha * journalSmoothstep(0.06, 0.40, frame.progress))
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { pageFrame = $0 }
                    .accessibilityHidden(true)

                // 2a. From a poster the colored halo belongs to the morphing card: it grows with its height and fades
                // in with the morph (smoothstep 0.25…1) instead of popping in at the hand-over.
                if posterFlying {
                    let haloShape = RoundedRectangle(cornerRadius: 30 * cardScale, style: .continuous)
                    haloShape.fill(.black)
                        .shadow(color: appearance.glow, radius: 30)
                        .overlay { haloShape.fill(.black).blendMode(.destinationOut) }
                        .compositingGroup()
                        .frame(width: flightRect.width, height: flightRect.height)
                        .position(x: flightRect.midX, y: flightRect.midY)
                        .opacity(journalSmoothstep(0.25, 1, morph) * (1 - frame.dragFraction * 0.4))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                // 2. Portrait preview card & horizontal style pager.
                CountdownPreviewViewport(pager: pager, appearance: appearance) { style in
                    CountdownDetailFace(style: style, item: item, now: now, cover: cover, palette: palette, data: data)
                }
                .environment(\.countdownTitleGeometryReport) { rect in
                    if titleRectInCard != rect { titleRectInCard = rect }
                }
                .environment(\.countdownPreviewLeftEdgeSpace, "countdownJournalOverlay")
                .environment(\.countdownPreviewGlowHidden, posterFlying)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { cardFrame = $0 }
                .frame(width: restWidth, height: restHeight)
                .scaleEffect(cardScale, anchor: .center)
                .position(x: frame.outerRect.midX, y: currentTopY + restHeight * cardScale * 0.5)
                .opacity(cardAlpha)

                // 3. Page dots at bottom outside captured card.
                CountdownPreviewPagerControls(pager: pager)
                    .frame(maxWidth: .infinity)
                    .position(x: frame.outerRect.midX, y: frame.outerRect.maxY - safeBottom - 28 * cardScale)
                    .opacity(journalSmoothstep(0.70, 1.0, frame.progress) * (1 - frame.dragFraction))

                // 4a. Flying poster: one rounded card from the home poster to the detail card.
                if posterFlying && frame.progress < 0.999 {
                    PosterFlyingSnapshot(
                        item: noteItem,
                        now: noteNow,
                        frame: frame,
                        restSize: CGSize(width: restWidth, height: restHeight),
                        top: currentTopY,
                        homeSize: controller.posterHomeSize
                    )
                }

                // 4. Flying journal note snapshot (text + polaroid + tape move, un-tilt, and hand over together).
                if snapshotAlpha > 0.001 {
                    CountdownJournalNote(
                        item: noteItem,
                        index: controller.slotIndex,
                        now: noteNow,
                        coverSource: noteCoverSource
                    )
                    .frame(width: snapshotWidth, alignment: .leading)
                    .rotationEffect(.degrees(tilt), anchor: .center)
                    .scaleEffect(snapshotScale, anchor: .topLeading)
                    .offset(x: frame.outerRect.minX, y: frame.outerRect.minY)
                    .opacity(snapshotAlpha)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }

                // 5. Top toolbar controls anchored to outerRect.
                toolbarRow(
                    item: item,
                    frame: frame,
                    safeTop: safeTop,
                    pageDark: pageDark,
                    selectedFace: {
                        ZStack(alignment: .topLeading) {
                            backdrop
                            CountdownDetailFace(
                                style: styles[selectedPage], item: item, now: now, cover: cover, palette: palette, data: data
                            )
                            .modifier(appearance.frame(at: CGFloat(selectedPage)))
                            .frame(width: cardFrame.width, height: cardFrame.height)
                            .offset(x: cardFrame.minX - pageFrame.minX, y: cardFrame.minY - pageFrame.minY)
                        }
                    }
                )
            }
            .frame(width: hostSize.width, height: hostSize.height, alignment: .topLeading)
            .mask {
                if frame.isSettledOpen {
                    Rectangle()
                } else {
                    containerClip
                        .frame(width: max(frame.outerRect.width, 1), height: max(frame.outerRect.height, 1))
                        .position(x: frame.outerRect.midX, y: frame.outerRect.midY)
                }
            }
            .contentShape(Rectangle())
        }
        .frame(width: hostSize.width, height: hostSize.height)
        .coordinateSpace(name: "countdownJournalOverlay")
    }

    @ViewBuilder
    private func toolbarRow<ShareScene: View>(
        item: CountdownItem,
        frame: JournalZoomFrame,
        safeTop: CGFloat,
        pageDark: Bool,
        @ViewBuilder selectedFace: @escaping () -> ShareScene
    ) -> some View {
        let restTopY = safeTop + 8
        let toolbarPresence = journalSmoothstep(0.24, 0.72, frame.progress)
        let toolbarScale = journalLerp(0.88, 1.0, journalSmoothstep(0.24, 0.78, frame.progress))
        let yOffset = frame.outerRect.minY + restTopY * frame.dragScale

        HStack(spacing: 10) {
            Button {
                controller.close()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .toolbarGlassCircle()
            .accessibilityLabel("Back")
            .accessibilityFocused($accessibilityFocus, equals: .back)
            .offset(x: frame.outerRect.minX)

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                // Skin: texture weight and the poster editor; not on the cover page. ("Add to Home" was removed
                // from the detail toolbar; it stays in the list's long-press menu.)
                if pager.selectedPage != 0 {
                    Button {
                        showSkin = true
                    } label: {
                        Image(systemName: "paintpalette")
                            .font(.system(size: 17, weight: .medium))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .toolbarGlassCircle()
                    .accessibilityLabel(Text("Editorial.skin"))
                    .transition(.blurReplace.combined(with: .scale(scale: 0.6)))
                }

                // The share menu follows the app's light / dark appearance, not the photo-driven page glass.
                PreviewCardShareMenu(size: pageFrame.size, menuColorScheme: appColorScheme, card: selectedFace) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(pageDark ? Color.white : Color.black)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .toolbarGlassCircle()

                Button {
                    showDetails()
                } label: {
                    Text("Details")
                        .font(.system(size: 17, weight: .medium))
                        .padding(.horizontal, 16)
                        .frame(height: 44)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .toolbarGlassCapsule()
            }
            .animation(.spring(response: 0.38, dampingFraction: 0.82), value: pager.selectedPage != 0)
            .offset(x: frame.outerRect.maxX - frame.hostSize.width)
        }
        .foregroundStyle(.primary)
        .tint(.primary)
        .environment(\.colorScheme, pageDark ? .dark : .light)
        .padding(.horizontal, 18)
        .offset(y: yOffset)
        .scaleEffect(toolbarScale, anchor: .top)
        .opacity(toolbarPresence)
    }

    private func dismissGesture(hostSize: CGSize, safeBottom: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .local)
            .updating($isDismissGestureActive) { _, active, _ in active = true }
            .onChanged { value in
                guard !controller.isClosing else { return }
                // The page indicator owns the full bottom control strip, including vertical drift.
                guard value.startLocation.y < hostSize.height - safeBottom - 58 else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if activeDragMode == nil {
                    if dy > 10 && dy > abs(dx) * 1.15 {
                        activeDragMode = .pullDown
                    } else if value.startLocation.x < 24 && dx > 12 && dx > abs(dy) * 1.15 {
                        activeDragMode = .leftEdgeBack
                    } else {
                        return
                    }
                }
                switch activeDragMode {
                case .pullDown:
                    let resistedY = dy >= 0 ? dy : dy * 0.25
                    let resistedX = dx * 0.85
                    let pull = min(max(max(resistedY, 0) / CountdownJournalZoomController.dismissDistanceRange, 0), 1)
                    controller.updateGesture(pull: pull, offset: CGSize(width: resistedX, height: resistedY))
                case .leftEdgeBack:
                    let progress = min(max(dx / max(hostSize.width * 0.55, 1), 0), 1)
                    let pull = min(max(progress * 0.85, 0), 1)
                    controller.updateGesture(pull: pull, offset: CGSize(width: dx * 0.35, height: 18 * progress))
                case nil:
                    break
                }
            }
            .onEnded { value in
                guard let mode = activeDragMode else { return }
                activeDragMode = nil
                guard !controller.isClosing else { return }
                switch mode {
                case .pullDown:
                    let dy = value.translation.height
                    let velocityY = value.velocity.height
                    let shouldDismiss = velocityY > CountdownJournalZoomController.dismissVelocityThreshold ||
                        (dy > CountdownJournalZoomController.dismissDragThreshold &&
                         velocityY > -CountdownJournalZoomController.dismissVelocityThreshold * 0.25)
                    if shouldDismiss {
                        let normVel = min(max(-abs(velocityY) / CountdownJournalZoomController.dismissDistanceRange, -6), -0.5)
                        controller.close(initialVelocity: normVel)
                    } else {
                        controller.cancelGestureToOpen()
                    }
                case .leftEdgeBack:
                    let dx = value.translation.width
                    let velocityX = value.velocity.width
                    if velocityX > 650 || (dx > 88 && velocityX > -200) {
                        controller.close(initialVelocity: -1.2)
                    } else {
                        controller.cancelGestureToOpen()
                    }
                }
            }
    }
}

private extension View {
    @ViewBuilder
    func toolbarGlassCircle() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassOrPixel(in: Circle())
        } else {
            self.reminderGlass(cornerRadius: 22)
        }
        #else
        self.reminderGlass(cornerRadius: 22)
        #endif
    }

    @ViewBuilder
    func toolbarGlassCapsule() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassOrPixel(in: Capsule())
        } else {
            self.reminderGlass(cornerRadius: 22)
        }
        #else
        self.reminderGlass(cornerRadius: 22)
        #endif
    }
}
