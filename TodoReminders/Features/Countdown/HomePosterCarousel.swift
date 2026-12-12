import SwiftUI
import UIKit

// The magazine poster carousel on top of the journal page and the poster's flight into the detail card,
// ported from Android HomePosterCarousel.kt.

let posterAspect: CGFloat = 0.74
/// Where the real detail card takes over from the morphing poster card (progress).
let posterHandoverStart: CGFloat = 0.9

@MainActor
func editorialWindowSize() -> CGSize {
    UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap(\.windows)
        .first { $0.isKeyWindow }?.bounds.size ?? CGSize(width: 390, height: 844)
}

/// One poster, exactly as the carousel and the detail's last page draw it.
struct JournalPosterCard: View {
    let item: CountdownItem
    let now: Date
    var corner: CGFloat = 30

    @State private var photo: UIImage?

    var body: some View {
        let cover = photo ?? CountdownCoverStore.cachedImage(for: item.imagePath, maxPixel: 900)
        EditorialPosterFace(item: item, data: CountdownStyleData(item: item, now: now), photo: cover)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .task(id: item.imagePath) {
                guard let path = item.imagePath else { photo = nil; return }
                if CountdownCoverStore.cachedImage(for: path, maxPixel: 900) != nil { return }
                photo = await CountdownCoverStore.loadImage(for: path, maxPixel: 900)
            }
    }
}

/// App-Store-"Today"-style magazine carousel at the top of the journal page, as wide as the notes below.
/// Portrait: one full-width card (as wide as the detail card, same 30pt corner, so open / close is a pure move).
/// Landscape / iPad: as many cards side by side as the list has columns, never taller than the screen allows.
struct JournalPosterCarousel<MenuContent: View>: View {
    let items: [CountdownItem]
    let now: Date
    /// Width of the page the journal list gets (the cards are inset 16 like the notes).
    let pageWidth: CGFloat
    let columns: Int
    let inkColor: Color
    let zoom: CountdownJournalZoomController
    let onOpen: (CountdownItem) -> Void
    @ViewBuilder let menu: (CountdownItem) -> MenuContent

    @State private var currentId: String?

    var body: some View {
        let cols = max(columns, 1)
        let gap: CGFloat = 12
        let screen = editorialWindowSize()
        let fullW = max(pageWidth - 32, 1)
        let cardW = max((fullW - gap * CGFloat(cols - 1)) / CGFloat(cols), 1)
        let aspect: CGFloat = (cols == 1 && screen.height > screen.width)
            ? posterAspect
            : min(max(cardW / min(cardW / posterAspect, screen.height * 0.72), posterAspect), 1.4)
        let corner: CGFloat = cols == 1 ? 30 : 24
        let cardH = cardW / aspect
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let activeIndex = items.firstIndex { $0.id == currentId } ?? 0

        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: gap) {
                    ForEach(items, id: \.id) { item in
                        JournalPosterCard(item: item, now: now, corner: corner)
                            .frame(width: cardW, height: cardH)
                            // The shadow sits on the card, so it is hidden together with it while the poster is open.
                            .background {
                                shape.fill(Color.black.opacity(0.001))
                                    .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
                            }
                            .background {
                                GeometryReader { geo in
                                    let frame = geo.frame(in: .named("countdownJournalHost"))
                                    Color.clear
                                        .onAppear { zoom.recordPosterFrame(id: item.id, frame: frame, layoutSize: geo.size) }
                                        .onChange(of: frame) { _, newFrame in
                                            zoom.recordPosterFrame(id: item.id, frame: newFrame, layoutSize: geo.size)
                                        }
                                }
                            }
                            .onDisappear { zoom.removePosterFrame(id: item.id) }
                            .opacity(zoom.hiddenPosterId == item.id ? 0 : 1)
                            .contentShape(shape)
                            .onTapGesture { onOpen(item) }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(item.title))
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { onOpen(item) }
                            // The lifted copy under the long-press menu is the card itself: no plate behind it.
                            .contentShape(.contextMenuPreview, shape)
                            .contextMenu { menu(item) }
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content.scaleEffect(CGFloat(1 - 0.04 * min(abs(phase.value), 1)))
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $currentId)
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollClipDisabled()
            // The page column is inset 16; the carousel reaches back out to the screen edges so the first card
            // lines up with the large title and the last with the toolbar.
            .padding(.horizontal, -16)
            .frame(height: cardH)

            if items.count > cols {
                HStack(spacing: 6) {
                    ForEach(items.indices, id: \.self) { i in
                        let active = i == activeIndex
                        Capsule()
                            .fill(inkColor.opacity(active ? 0.75 : 0.22))
                            .frame(width: active ? 16 : 6, height: 6)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: activeIndex)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
                .accessibilityHidden(true)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 18)
    }
}

/// The morphing card's clip: the layer's width, a moving height, continuous corners.
private struct PosterMorphShape: Shape {
    var height: CGFloat
    var corner: CGFloat

    func path(in rect: CGRect) -> Path {
        let h = min(max(height, 1), max(rect.height, 1))
        let r = min(corner, min(rect.width, h) / 2)
        return RoundedRectangle(cornerRadius: r, style: .continuous)
            .path(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: h))
    }
}

/// What flies between the carousel and the detail card: one 30pt rounded card whose rect goes from the home
/// poster to the detail card, its home layout cross-fading into the detail layout as it grows. It is the real
/// home card at progress 0 and the real detail card at the hand-over, so neither end flashes.
struct PosterFlyingSnapshot: View {
    let item: CountdownItem
    let now: Date
    let frame: JournalZoomFrame
    /// Unscaled size of the detail card.
    let restSize: CGSize
    /// Top edge of the detail card for this frame (shared with the real card).
    let top: CGFloat
    /// The home poster's size when the flight began.
    let homeSize: CGSize

    var body: some View {
        let src = frame.sourceRect
        let t: CGFloat = frame.isFallbackDismiss ? 1 : min(max(frame.rawProgress / posterHandoverStart, 0), 1)
        let restW = restSize.width * frame.dragScale
        let restH = restSize.height * frame.dragScale
        let w = src.width + (restW - src.width) * t
        let h = src.height + (restH - src.height) * t
        let cx = src.midX + (frame.outerRect.midX - src.midX) * t
        let sc = max(w / max(restSize.width, 1), 0.05)
        let morph = t
        let detailAlpha = journalSmoothstep(0.15, 0.85, morph)
        let homeW = max(homeSize.width, 1)
        let homeAspect = (homeSize.width > 1 && homeSize.height > 1)
            ? min(max(homeSize.width / homeSize.height, 0.4), 1.6)
            : posterAspect
        let k = restSize.width / homeW
        let paper = EditorialPalette(argb: item.resolvedArgb).paper
        let shadow = 16 * (1 - journalSmoothstep(0.25, 1, morph))
        let alpha: CGFloat = frame.isFallbackDismiss ? 0 : 1 - journalSmoothstep(posterHandoverStart, 1, frame.progress)

        ZStack(alignment: .topLeading) {
            Color(paper)
            JournalPosterCard(item: item, now: now, corner: 0)
                .frame(width: restSize.width, height: restSize.height)
                .opacity(detailAlpha)
            JournalPosterCard(item: item, now: now, corner: 0)
                .frame(width: homeW, height: homeW / homeAspect)
                .scaleEffect(k, anchor: .topLeading)
                .frame(width: restSize.width, height: restSize.height, alignment: .topLeading)
                .opacity(1 - detailAlpha)
        }
        .frame(width: restSize.width, height: restSize.height, alignment: .topLeading)
        .clipShape(PosterMorphShape(height: h / sc, corner: 30 / sc))
        .scaleEffect(sc, anchor: .topLeading)
        .compositingGroup()
        .shadow(color: .black.opacity(0.28 * min(shadow / 16, 1)), radius: shadow * 0.75, y: shadow * 0.35)
        .offset(x: cx - w / 2, y: top)
        .opacity(alpha)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
