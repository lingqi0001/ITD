import SwiftUI

struct WatchCardStack<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var minimumTop: CGFloat = 0
    var fullCards: CGFloat = 3
    var peekFraction: CGFloat = 0.38
    var allowsTopAlignmentForLastCard: Bool = false
    var scrollPosition: Binding<String?>? = nil
    /// A title that scrolls away with the cards instead of staying pinned. The cards are sized as if it
    /// took `headerHeight` off the screen, so the resting layout matches a page with a fixed title.
    var headerHeight: CGFloat = 0
    var header: AnyView? = nil
    @ViewBuilder var content: (WatchCardLayout) -> Content

    var body: some View {
        GeometryReader { viewport in
            // The root navigation screen can extend under the system clock.
            let topInset = max(0, minimumTop - viewport.frame(in: .global).minY)
            let layout = WatchCardLayout(viewportHeight: viewport.size.height - topInset - headerHeight,
                                         headerHeight: headerHeight,
                                         largeText: dynamicTypeSize.isAccessibilitySize, reduceMotion: reduceMotion,
                                         fullCards: fullCards, peekFraction: peekFraction,
                                         allowsTopAlignmentForLastCard: allowsTopAlignmentForLastCard)
            Group {
                if let scrollPosition {
                    ScrollView {
                        if let header {
                            header.frame(height: headerHeight)
                        }
                        VStack(spacing: layout.spacing) {
                            content(layout)
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal, 8)
                        .padding(.top, layout.topPadding)
                        .padding(.bottom, layout.bottomPadding)
                    }
                    .scrollPosition(id: scrollPosition, anchor: .top)
                } else {
                    ScrollView {
                        if let header {
                            header.frame(height: headerHeight)
                        }
                        LazyVStack(spacing: layout.spacing) {
                            content(layout)
                        }
                        .padding(.horizontal, 8)
                        .padding(.top, layout.topPadding)
                        .padding(.bottom, layout.bottomPadding)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .padding(.top, topInset)
        }
    }
}

struct WatchCardLayout: Sendable {
    static let cornerRadius: CGFloat = 20
    static let surface = Color(argb: 0xFF222224)

    let topPadding: CGFloat = 4
    let spacing: CGFloat
    let cardHeight: CGFloat
    let bottomPadding: CGFloat
    let largeText: Bool
    let reduceMotion: Bool
    let fullCards: CGFloat
    let headerHeight: CGFloat

    private var rowStride: CGFloat { cardHeight + spacing }
    private var thirdCardTop: CGFloat { headerHeight + topPadding + (fullCards - 1) * rowStride }

    init(viewportHeight: CGFloat, headerHeight: CGFloat = 0, largeText: Bool, reduceMotion: Bool, fullCards: CGFloat = 3,
         peekFraction: CGFloat = 0.38, allowsTopAlignmentForLastCard: Bool = false) {
        self.headerHeight = headerHeight
        self.largeText = largeText
        self.reduceMotion = reduceMotion
        self.fullCards = fullCards
        let minimumCardHeight: CGFloat = 44
        let availableHeight = viewportHeight - topPadding
        let visibleCards = fullCards + peekFraction

        let maxSpacing: CGFloat = fullCards <= 2.2 ? 10 : 6
        spacing = min(maxSpacing, max(3, (availableHeight - minimumCardHeight * visibleCards) / fullCards))
        let fittedCardHeight = max(1, (availableHeight - fullCards * spacing) / visibleCards)
        cardHeight = largeText ? max(minimumCardHeight, fittedCardHeight) : fittedCardHeight
        if allowsTopAlignmentForLastCard {
            bottomPadding = max(16, availableHeight - cardHeight - topPadding)
        } else {
            bottomPadding = max(16, availableHeight - fullCards * cardHeight - (fullCards - 1) * spacing)
        }
    }

    func cardScale(at top: CGFloat) -> CGFloat {
        guard !largeText, !reduceMotion else { return 1 }
        let progress = min(1, max(0, (top - thirdCardTop) / rowStride))
        let easedProgress = progress * progress * (3 - 2 * progress)
        return 1 - 0.12 * easedProgress
    }

    func cardOffset(at top: CGFloat) -> CGFloat {
        guard !largeText, !reduceMotion else { return 0 }
        // The visual scale leaves each row's layout height intact. Close the
        // space left by the scaled cards above this one.
        var previousTop = top - rowStride
        var offset: CGFloat = 0
        while previousTop > thirdCardTop {
            offset -= cardHeight * (1 - cardScale(at: previousTop))
            previousTop -= rowStride
        }
        return offset
    }
}

extension View {
    func watchCardSize(_ layout: WatchCardLayout) -> some View {
        padding(.horizontal, 12)
            .padding(.vertical, layout.largeText ? 8 : 3)
            .frame(minHeight: layout.cardHeight, maxHeight: layout.largeText ? nil : layout.cardHeight)
    }

    func watchCardScrollEffect(_ layout: WatchCardLayout) -> some View {
        visualEffect { content, geometry in
            let top = geometry.frame(in: .scrollView).minY
            return content
                .scaleEffect(layout.cardScale(at: top), anchor: .top)
                .offset(x: 0, y: layout.cardOffset(at: top))
        }
    }

    func watchWhiteTitle(_ title: LocalizedStringKey) -> some View {
        navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
    }

    func watchWhiteTitle(_ title: String) -> some View {
        watchWhiteTitle(LocalizedStringKey(title))
    }
}
