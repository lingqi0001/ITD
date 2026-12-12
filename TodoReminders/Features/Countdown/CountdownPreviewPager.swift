import Observation
import SwiftUI
import UIKit

/// The card track, rounded viewport and page indicator all read the same fractional page.
@MainActor
@Observable
final class CountdownPreviewPager {
    private enum Motion {
        case follow(CGFloat)
        case settle(from: CGFloat, to: Int, start: CFTimeInterval, duration: CFTimeInterval)
    }

    private let lastPage = CountdownPreviewStyle.allCases.count - 1
    private var motion: Motion?
    private var displayLink: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var caughtFinger = false

    private(set) var position: CGFloat = 0
    private(set) var selectedPage = 0

    func reset(to page: Int) {
        stop()
        position = CGFloat(page)
        selectedPage = page
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        motion = nil
        caughtFinger = false
    }

    func drag(to position: CGFloat) {
        self.position = min(max(position, 0), CGFloat(lastPage))
    }

    func scrub(to position: CGFloat) {
        if caughtFinger {
            drag(to: position)
        } else {
            motion = .follow(position)
            startDisplayLink()
        }
    }

    func settle(near goal: CGFloat, duration: CFTimeInterval = 0.42) {
        let page = Int(min(max(goal, 0), CGFloat(lastPage)).rounded())
        stop()
        guard position != CGFloat(page) else {
            selectedPage = page
            return
        }
        motion = .settle(from: position, to: page, start: CACurrentMediaTime(), duration: duration)
        startDisplayLink()
    }

    func travel(to page: Int) {
        let dots = abs(page - Int(position.rounded()))
        settle(near: CGFloat(page), duration: dots == 0 ? 0.42 : 0.46 + 0.04 * Double(dots - 1))
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        lastFrame = CACurrentMediaTime()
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

    private func tick(_ link: CADisplayLink) {
        switch motion {
        case .follow(let goal):
            // Match Android's 60 ms catch-up before tracking the finger directly.
            let elapsed = max(0, link.timestamp - lastFrame)
            lastFrame = link.timestamp
            if abs(goal - position) < 0.05 {
                stop()
                caughtFinger = true
                drag(to: goal)
            } else {
                drag(to: position + (goal - position) * CGFloat(1 - exp(-elapsed / 0.06)))
            }
        case .settle(let from, let page, let start, let duration):
            let fraction = min(max((link.timestamp - start) / duration, 0), 1)
            if fraction == 1 {
                reset(to: page)
            } else {
                drag(to: from + (CGFloat(page) - from) * settleProgress(fraction))
            }
        case nil:
            stop()
        }
    }

    private func settleProgress(_ fraction: Double) -> CGFloat {
        guard fraction > 0 else { return 0 }
        // Invert the time axis of Android's cubic Bézier (0.23, 1, 0.32, 1).
        var lower = 0.0
        var upper = 1.0
        for _ in 0..<12 {
            let t = (lower + upper) / 2
            let inv = 1 - t
            let time = 3 * inv * t * (0.23 * inv + 0.32 * t) + t * t * t
            if time < fraction { lower = t } else { upper = t }
        }
        let remaining = 1 - (lower + upper) / 2
        return CGFloat(1 - remaining * remaining * remaining)
    }

    @MainActor
    private final class TickTarget: NSObject {
        let onTick: (CADisplayLink) -> Void

        init(_ onTick: @escaping (CADisplayLink) -> Void) {
            self.onTick = onTick
        }

        @objc func tick(_ link: CADisplayLink) { onTick(link) }
    }
}

private struct CountdownPreviewLeftEdgeSpaceKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var countdownPreviewLeftEdgeSpace: String? {
        get { self[CountdownPreviewLeftEdgeSpaceKey.self] }
        set { self[CountdownPreviewLeftEdgeSpaceKey.self] = newValue }
    }
}

struct CountdownPreviewTrack<Face: View>: View {
    let pager: CountdownPreviewPager
    @ViewBuilder let face: (CountdownPreviewStyle) -> Face

    @Environment(\.countdownPreviewLeftEdgeSpace) private var leftEdgeSpace
    @GestureState private var dragging = false
    @State private var dragStart: CGFloat?

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let position = pager.position
            ZStack {
                ForEach(Array(CountdownPreviewStyle.allCases.enumerated()), id: \.element) { index, style in
                    let distance = CGFloat(index) - position
                    if abs(distance) < 2 {
                        face(style)
                            .frame(width: width, height: geometry.size.height)
                            .clipped()
                            .offset(x: distance * width)
                            .accessibilityHidden(index != pager.selectedPage)
                    }
                }
            }
            .frame(width: width, height: geometry.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(
                    minimumDistance: 8,
                    coordinateSpace: leftEdgeSpace.map { .named($0) } ?? .local
                )
                    .updating($dragging) { _, active, _ in active = true }
                    .onChanged { value in
                        if dragStart == nil {
                            if leftEdgeSpace != nil && value.startLocation.x < 24 && value.translation.width > 0 {
                                return
                            }
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            pager.stop()
                            dragStart = pager.position
                        }
                        guard let dragStart else { return }
                        pager.drag(to: dragStart - value.translation.width / width)
                    }
                    .onEnded { value in
                        guard let start = dragStart else { return }
                        dragStart = nil
                        pager.drag(to: start - value.translation.width / width)
                        let momentum = (value.translation.width - value.predictedEndTranslation.width) / width
                        pager.settle(near: pager.position + min(max(momentum * 0.6, -0.5), 0.5))
                    }
            )
            .onChange(of: dragging) { _, active in
                guard !active else { return }
                // GestureState also resets when the system cancels the gesture.
                Task { @MainActor in
                    guard !dragging, dragStart != nil else { return }
                    dragStart = nil
                    pager.settle(near: pager.position)
                }
            }
        }
    }
}

struct CountdownPreviewAppearance {
    let glow: Color
    let coverRim: Color
    let photoRim: Color?

    init(argb: UInt32, cover: UIImage?, transparent: Bool = false) {
        let base = CountdownPalette.gradient(for: argb)[0]
        let dominant = cover?.dominantCoverColor
        glow = dominant?.opacity(0.75) ?? (transparent ? Color.black.opacity(0.35) : base.opacity(0.75))
        coverRim = transparent
            ? Color.white.opacity(0.30)
            : CountdownPalette.mix(base, Color.white, 0.55).opacity(0.75)
        photoRim = cover.map { _ in
            CountdownPalette.mix(dominant ?? Color(argb: argb), Color.white, 0.55).opacity(0.75)
        }
    }

    func frame(at position: CGFloat) -> CountdownPreviewFrame {
        CountdownPreviewFrame(position: position, appearance: self)
    }
}

struct CountdownPreviewViewport<Face: View>: View {
    let pager: CountdownPreviewPager
    let appearance: CountdownPreviewAppearance
    @ViewBuilder let face: (CountdownPreviewStyle) -> Face

    var body: some View {
        CountdownPreviewTrack(pager: pager, face: face)
            .modifier(appearance.frame(at: pager.position))
    }
}

struct CountdownDetailFace: View {
    let style: CountdownPreviewStyle
    let item: CountdownItem
    let now: Date
    let cover: UIImage?
    let palette: CountdownStylePalette
    let data: CountdownStyleData

    var body: some View {
        if style == .cover {
            CountdownDetailCard(item: item, now: now, cover: cover)
        } else if style == .editorial {
            EditorialPosterFace(item: item, data: data, photo: cover)
        } else {
            CountdownStyleFace(style: style, data: data, palette: palette, photo: cover)
        }
    }
}

private struct CountdownPreviewGlowHiddenKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Set while the detail card flies from a magazine poster: the halo then follows the morphing card instead.
    var countdownPreviewGlowHidden: Bool {
        get { self[CountdownPreviewGlowHiddenKey.self] }
        set { self[CountdownPreviewGlowHiddenKey.self] = newValue }
    }
}

/// The card outline with the ticket's two punched notches (CountdownTicketGeometry: r = 14 × clamp(w / 270, 0.8, 1.4)
/// at 66% height, as on Android), so the glow and shadow follow the notched outline instead of filling the holes.
struct CountdownTicketCardShape: Shape {
    var cornerRadius: CGFloat = 30

    func path(in rect: CGRect) -> Path {
        let base = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect)
        let r = CountdownTicketGeometry.notchRadius(width: rect.width)
        let y = rect.minY + rect.height * CountdownTicketGeometry.perforationAt
        var holes = Path()
        holes.addEllipse(in: CGRect(x: rect.minX - r, y: y - r, width: r * 2, height: r * 2))
        holes.addEllipse(in: CGRect(x: rect.maxX - r, y: y - r, width: r * 2, height: r * 2))
        return base.subtracting(holes)
    }
}

struct CountdownPreviewFrame: ViewModifier {
    let position: CGFloat
    let appearance: CountdownPreviewAppearance
    @Environment(\.countdownPreviewGlowHidden) private var glowHidden

    func body(content: Content) -> some View {
        let styles = CountdownPreviewStyle.allCases
        let printPage = styles.firstIndex(of: .polaroid) ?? 0
        let ticketPage = styles.firstIndex(of: .ticket) ?? 0
        let shape = RoundedRectangle(cornerRadius: 30 - 20 * pageWeight(printPage), style: .continuous)
        let ticketness = pageWeight(ticketPage)
        let coverWeight = pageWeight(0)
        let photoWeight = appearance.photoRim == nil ? 0 : (styles.indices
            .filter { [.sentence, .grid, .flip].contains(styles[$0]) }
            .map(pageWeight).max() ?? 0)
        let rimColor = photoWeight > coverWeight ? (appearance.photoRim ?? appearance.coverRim) : appearance.coverRim

        content
            .clipShape(shape)
            .background {
                Group {
                    if ticketness > 0.5 {
                        glow(CountdownTicketCardShape(cornerRadius: 30))
                    } else {
                        glow(shape)
                    }
                }
                .opacity(glowHidden ? 0 : 1)
                .allowsHitTesting(false)
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(0.10), location: 0),
                            .init(color: .white.opacity(0.06), location: 0.55),
                            .init(color: rimColor, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    ),
                    lineWidth: 1.2
                )
                .opacity(max(coverWeight, photoWeight))
                .allowsHitTesting(false)
            }
    }

    private func glow<S: Shape>(_ shape: S) -> some View {
        shape.fill(.black)
            .shadow(color: appearance.glow, radius: 30)
            .overlay { shape.fill(.black).blendMode(.destinationOut) }
            .compositingGroup()
    }

    private func pageWeight(_ page: Int) -> CGFloat {
        max(0, 1 - abs(position - CGFloat(page)))
    }
}
