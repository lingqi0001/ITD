import SwiftUI

/// Android TodoCalendarScreen mode-switch animation specs and effects.
///
/// Android drives two springs: zoomProgress (Year <-> Month/Week/Day, the camera zooms into the tapped
/// mini month) and weekProgress (Month <-> Week collapse). Compose spring(stiffness k) has an undamped
/// period of 2*pi/sqrt(k), which is SwiftUI's `response`.
enum CalendarTransitionSpecs {
    /// CalendarZoomSpring: damping 0.98, stiffness 270.
    static let zoomSpring = Animation.spring(response: 0.3824, dampingFraction: 0.98)
    /// CalendarWeekSpring: damping 1.0, stiffness 340.
    static let weekSpring = Animation.spring(response: 0.3407, dampingFraction: 1.0)
    /// Month grid row-count height spring: damping 0.92, stiffness 360.
    static let pagerHeightSpring = Animation.spring(response: 0.3311, dampingFraction: 0.92)
    /// Year header slide: tween(200) with the default FastOutSlowIn easing.
    static let yearHeaderSlide = Animation.timingCurve(0.4, 0, 0.2, 1, duration: 0.2)
}

/// Android nonLinearRevealAlpha: smoothstep of (progress - start) / (end - start).
func calendarReveal(_ progress: CGFloat, _ start: CGFloat, _ end: CGFloat) -> CGFloat {
    let t = min(max((progress - start) / (end - start), 0), 1)
    return t * t * (3 - 2 * t)
}

/// Where the tapped mini month's day grid sits in the calendar content space (Android miniMonthGeometries).
struct CalendarZoomSource: Equatable {
    var gridRect: CGRect

    static let fallback = CalendarZoomSource(gridRect: CGRect(x: 130, y: 120, width: 110, height: 96))
}

/// Collects each rendered mini month's frame (in the "calendarContent" space) without re-rendering on scroll.
final class CalendarMiniFrameStore {
    var frames: [Date: CGRect] = [:]
}

struct CalendarMiniFrameKey: PreferenceKey {
    static let defaultValue: [Date: CGRect] = [:]
    static func reduce(value: inout [Date: CGRect], nextValue: () -> [Date: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Layout constants of the Month layer, in content space (title row + weekday row, then the grid).
private let calendarZoomGridTop = CalendarMetrics.titleHeight + CalendarMetrics.weekdayHeight

// MARK: - Year layer (camera zoom pushing the other months off every edge)

/// Android LAYER 1: the year grid scales about the tapped month's grid centre and translates so that
/// month lands on the Month grid, fading out over 0.05...0.78 of the zoom. p = 0 is the Year state.
struct CalendarYearZoomEffect: ViewModifier, Animatable {
    var p: CGFloat
    let source: CalendarZoomSource
    let rows: Int
    let width: CGFloat

    var animatableData: CGFloat {
        get { p }
        set { p = newValue }
    }

    func body(content: Content) -> some View {
        let grid = source.gridRect
        let rowH = max(grid.height / 6, 1)
        let activeH = rowH * CGFloat(rows)
        let src = CGPoint(x: grid.midX, y: grid.minY + activeH / 2)
        let dst = CGPoint(x: width / 2,
                          y: calendarZoomGridTop + CGFloat(rows) * CalendarMetrics.cellHeight / 2)
        let gridW = max(width - CalendarMetrics.sidePadding * 2, 1)
        let targetX = min(max(gridW / max(grid.width, 1), 1.5), 5)
        let targetY = min(max(CalendarMetrics.cellHeight / rowH, 1.5), 5)
        let sx = 1 + (targetX - 1) * p
        let sy = 1 + (targetY - 1) * p
        let tx = src.x * (1 - sx) + (dst.x - src.x) * p
        let ty = src.y * (1 - sy) + (dst.y - src.y) * p
        content
            .scaleEffect(x: sx, y: sy, anchor: .topLeading)
            .offset(x: tx, y: ty)
            .opacity(1 - calendarReveal(p, 0.05, 0.78))
    }
}

// MARK: - Month / Week / Day layer

struct CalendarZoomState: Equatable {
    var p: CGFloat = 1
    var source = CalendarZoomSource.fallback
    var rows = 5
    var width: CGFloat = 390
}

private struct CalendarZoomStateKey: EnvironmentKey {
    static let defaultValue = CalendarZoomState()
}

extension EnvironmentValues {
    var calendarZoom: CalendarZoomState {
        get { self[CalendarZoomStateKey.self] }
        set { self[CalendarZoomStateKey.self] = newValue }
    }
}

/// Transition root for the Month layer: publishes the zoom progress (p = 1 settled) to the header and
/// body wrappers below, as Android animates each piece from the one zoomProgress value.
struct CalendarMonthZoomEnter: ViewModifier, Animatable {
    var p: CGFloat
    let source: CalendarZoomSource
    let rows: Int
    let width: CGFloat

    var animatableData: CGFloat {
        get { p }
        set { p = newValue }
    }

    func body(content: Content) -> some View {
        content.environment(\.calendarZoom, CalendarZoomState(p: p, source: source, rows: rows, width: width))
    }
}

/// Stationary month title and weekday row: opacity reveal 0.24...0.92, no translation.
struct CalendarZoomHeaderFade: ViewModifier {
    @Environment(\.calendarZoom) private var zoom

    func body(content: Content) -> some View {
        content.opacity(calendarReveal(zoom.p, 0.24, 0.92))
    }
}

/// Grid + day list: grow from the mini month's size and position to the full layout while fading in.
struct CalendarZoomBodyEffect: ViewModifier {
    @Environment(\.calendarZoom) private var zoom

    func body(content: Content) -> some View {
        let p = zoom.p
        let grid = zoom.source.gridRect
        let rowH = max(grid.height / 6, 1)
        let gridW = max(zoom.width - CalendarMetrics.sidePadding * 2, 1)
        let startScale = min(max(grid.width / gridW, 0.22), 0.6)
        let s = startScale + (1 - startScale) * p
        // Local space: origin is the top of the month grid.
        let src = CGPoint(x: grid.midX,
                          y: grid.minY + rowH * CGFloat(zoom.rows) / 2 - calendarZoomGridTop)
        let dst = CGPoint(x: zoom.width / 2, y: CGFloat(zoom.rows) * CalendarMetrics.cellHeight / 2)
        let tx = src.x + (dst.x - src.x) * p - s * dst.x
        let ty = src.y + (dst.y - src.y) * p - s * dst.y
        content
            .scaleEffect(s, anchor: .topLeading)
            .offset(x: tx, y: ty)
            .opacity(calendarReveal(p, 0.02, 0.5))
    }
}

// MARK: - Month <-> Week collapse

/// Android weekProgress on the grid: the selected week slides up to row 0 under the weekday row while
/// the other rows go behind it and fade. q = 0 is the full month grid.
struct CalendarWeekCollapseEffect: ViewModifier, Animatable {
    var q: CGFloat
    let shift: CGFloat
    let height: CGFloat

    var animatableData: CGFloat {
        get { q }
        set { q = newValue }
    }

    func body(content: Content) -> some View {
        content
            .offset(y: -shift * q)
            .frame(height: height, alignment: .top)
            .clipped()
            .opacity(1 - calendarReveal(q, 0.35, 0.95))
    }
}

/// The week strip fades in as the selected row arrives (q = 1 is the full month grid).
struct CalendarWeekStripReveal: ViewModifier, Animatable {
    var q: CGFloat

    var animatableData: CGFloat {
        get { q }
        set { q = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(calendarReveal(1 - q, 0.55, 1))
    }
}
