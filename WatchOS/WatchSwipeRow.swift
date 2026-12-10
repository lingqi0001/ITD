import SwiftUI
import WatchKit

struct WatchSwipeAction {
    let title: LocalizedStringKey
    let systemImage: String
    let tint: Color
    var isDestructive: Bool = false
    let action: () -> Void
}

/// Watch-adapted liquid swipe row mirroring iOS `ScrollSwipeRow` (`ReminderRowActions.swift`):
/// - Trailing (swipe left): Pin / Delete with stretch, pop-in scale, and full-swipe destructive fill.
/// - Leading (swipe right): Indent / Outdent with full-swipe fill and haptic threshold feedback.
struct WatchSwipeRow<Content: View>: View {
    let rowID: String
    @Binding var activeID: String?
    let disabled: Bool
    let leading: WatchSwipeAction?
    let trailing: [WatchSwipeAction]
    @ViewBuilder let content: () -> Content

    @State private var offset: CGFloat = 0
    @State private var baseOffset: CGFloat = 0
    @State private var rowWidth: CGFloat = 170
    @State private var rowHeight: CGFloat = 48
    @State private var crossedFullSwipe = false
    @State private var lockedHorizontal: Bool? = nil

    private let buttonWidth: CGFloat = 34
    private let gap: CGFloat = 4

    private var pillHeight: CGFloat { min(max(rowHeight - 10, 28), 36) }
    private var trailingRestingWidth: CGFloat {
        CGFloat(trailing.count) * (buttonWidth + gap) + gap
    }
    private var leadingRestingWidth: CGFloat { buttonWidth + gap * 2 }
    private var leadingFullThreshold: CGFloat { max(rowWidth * 0.48, 72) }
    private var trailingFullThreshold: CGFloat { max(rowWidth * 0.62, trailingRestingWidth + 20) }

    private var hasFullDestructive: Bool {
        trailing.contains(where: \.isDestructive) && -offset >= trailingFullThreshold
    }
    private var hasFullLeading: Bool {
        leading != nil && offset >= leadingFullThreshold
    }

    var body: some View {
        ZStack {
            if let leading, offset > 0.5 {
                liquidLeading(leading, distance: offset)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !trailing.isEmpty, offset < -0.5 {
                liquidTrailing(distance: -offset)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            content()
                .offset(x: offset)
                .simultaneousGesture(
                    TapGesture().onEnded {
                        if offset != 0 { close() }
                    },
                    including: offset != 0 ? .all : .subviews
                )
        }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        if geo.size.width > 1 { rowWidth = geo.size.width }
                        if geo.size.height > 1 { rowHeight = geo.size.height }
                    }
                    .onChange(of: geo.size) { _, newSize in
                        if newSize.width > 1 { rowWidth = newSize.width }
                        if newSize.height > 1 { rowHeight = newSize.height }
                    }
            }
        }
        .clipped()
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    guard !disabled else { return }
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if lockedHorizontal == nil {
                        guard abs(dx) > 6 || abs(dy) > 6 else { return }
                        lockedHorizontal = abs(dx) > abs(dy)
                        if lockedHorizontal == true {
                            baseOffset = offset
                            crossedFullSwipe = false
                            if activeID != rowID { activeID = rowID }
                        }
                    }
                    guard lockedHorizontal == true else { return }
                    updateOffset(forTranslationX: dx)
                }
                .onEnded { value in
                    let wasHorizontal = lockedHorizontal == true
                    lockedHorizontal = nil
                    guard wasHorizontal else { return }
                    finishSwipe(velocityX: value.predictedEndTranslation.width - value.translation.width)
                }
        )
        .onChange(of: activeID) { _, newID in
            if newID != rowID, offset != 0 { close() }
        }
        .onChange(of: disabled) { _, isDisabled in
            if isDisabled, offset != 0 { close() }
        }
    }

    private func liquidTrailing(distance d: CGFloat) -> some View {
        let n = trailing.count
        let stretch = max(0, d - trailingRestingWidth)
        let full = hasFullDestructive
        return ZStack(alignment: .trailing) {
            ForEach(Array(trailing.enumerated()), id: \.offset) { index, item in
                let k = CGFloat(n - 1 - index)
                let isEdge = index == n - 1
                let fills = full && item.isDestructive
                let progress = swipeRevealProgress(d, start: 8 + k * (buttonWidth + gap),
                                                   end: (k + 1) * (buttonWidth + gap) + gap)
                let width = fills ? max(d - gap * 2, buttonWidth) : (isEdge ? buttonWidth + stretch : buttonWidth)
                let fromEdge = (fills || isEdge) ? gap : gap + k * (buttonWidth + gap) + stretch
                liquidButton(item, width: width, progress: fills ? 1 : progress,
                             hidden: full && !item.isDestructive,
                             iconAlignment: fills ? .leading : .center) {
                    triggerAndClose(item.action)
                }
                .offset(x: -fromEdge)
            }
        }
        .frame(width: d, alignment: .trailing)
        .frame(maxHeight: .infinity)
        .clipped()
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: full)
    }

    private func liquidLeading(_ item: WatchSwipeAction, distance d: CGFloat) -> some View {
        let full = hasFullLeading
        let progress = swipeRevealProgress(d, start: 8, end: buttonWidth + gap * 2)
        return ZStack(alignment: .leading) {
            liquidButton(item, width: max(buttonWidth, d - gap * 2),
                         progress: full ? 1 : progress, hidden: false,
                         iconAlignment: full ? .trailing : .center) {
                triggerAndClose(item.action)
            }
            .offset(x: gap)
        }
        .frame(width: d, alignment: .leading)
        .frame(maxHeight: .infinity)
        .clipped()
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: full)
    }

    private func liquidButton(_ item: WatchSwipeAction, width: CGFloat, progress p: CGFloat, hidden: Bool,
                              iconAlignment: Alignment, onTap: @escaping () -> Void) -> some View {
        let eased = 1 - (1 - p) * (1 - p)
        let scale: CGFloat = hidden ? 0.01 : (p <= 0 ? 0.01 : 0.16 + 0.84 * eased)
        let popped = p >= 0.95
        return Button(action: onTap) {
            ZStack(alignment: iconAlignment) {
                Capsule(style: .continuous).fill(item.tint)
                Image(systemName: item.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, iconAlignment == .center ? 0 : 10)
            }
            .frame(width: width, height: pillHeight)
            .scaleEffect(popped ? 1 : 0.95)
            .animation(.spring(response: 0.28, dampingFraction: 0.55), value: popped)
            .scaleEffect(scale)
            .opacity(hidden ? 0 : min(1, p * 1.4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!hidden && p > 0.5)
        .accessibilityLabel(Text(item.title))
    }

    private func swipeRevealProgress(_ d: CGFloat, start: CGFloat, end: CGFloat) -> CGFloat {
        guard end > start else { return d >= end ? 1 : 0 }
        return min(1, max(0, (d - start) / (end - start)))
    }

    private func updateOffset(forTranslationX dx: CGFloat) {
        var raw = baseOffset + dx
        if leading == nil, raw > 0 { raw = 0 }
        if trailing.isEmpty, raw < 0 { raw = 0 }

        if raw > leadingFullThreshold {
            raw = leadingFullThreshold + (raw - leadingFullThreshold) * 0.35
        } else if raw < -trailingFullThreshold {
            raw = -trailingFullThreshold + (raw + trailingFullThreshold) * 0.35
        }

        let nowFull = (leading != nil && raw >= leadingFullThreshold)
            || (trailing.contains(where: \.isDestructive) && raw <= -trailingFullThreshold)
        if nowFull != crossedFullSwipe {
            crossedFullSwipe = nowFull
            WKInterfaceDevice.current().play(nowFull ? .directionUp : .click)
        }
        offset = raw
    }

    private func finishSwipe(velocityX: CGFloat) {
        let projected = offset + velocityX * 0.12
        if let leading, offset >= leadingFullThreshold || (baseOffset == 0 && projected >= leadingFullThreshold * 1.1) {
            triggerAndClose(leading.action)
            return
        }
        if let destructive = trailing.last(where: \.isDestructive),
           -offset >= trailingFullThreshold || (baseOffset == 0 && -projected >= trailingFullThreshold * 1.1) {
            triggerAndClose(destructive.action)
            return
        }

        let target: CGFloat
        if offset > 0, leading != nil {
            target = (offset > leadingRestingWidth * 0.45 || velocityX > 120) ? leadingRestingWidth : 0
        } else if offset < 0, !trailing.isEmpty {
            target = (-offset > trailingRestingWidth * 0.38 || velocityX < -120) ? -trailingRestingWidth : 0
        } else {
            target = 0
        }

        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            offset = target
        }
        if target == 0, activeID == rowID {
            activeID = nil
        }
    }

    private func triggerAndClose(_ action: @escaping () -> Void) {
        close()
        action()
    }

    private func close() {
        withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
            offset = 0
        }
        if activeID == rowID { activeID = nil }
    }
}
