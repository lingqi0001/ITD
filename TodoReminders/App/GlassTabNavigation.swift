import SwiftUI
import UIKit

/// Item layout read off the real system tab bar (iOS 26 system-bar mode), so the custom bar that
/// stands in for it while "More" is open draws its bottom row exactly where the system one was.
struct GlassTabItemStyle: Equatable {
    /// Point size giving the system bar's symbol size (Medium weight, Large scale).
    var iconPointSize: CGFloat
    /// Per bottom-row column, in tab order: vertical offset of the icon/label centre from the cell centre.
    var iconOffsets: [CGFloat]
    var labelOffsets: [CGFloat]
    var font: UIFont
    var selectedFont: UIFont
}

/// Where the system tab bar sits, in window coordinates.
struct NativeTabBarLayout: Equatable {
    var minX: CGFloat
    var maxX: CGFloat
    /// Centre line of the item row.
    var rowMidY: CGFloat
    var style: GlassTabItemStyle?
}

/// The compact bar and Mac's single-row top bar share the selection lens and navigation gestures.
struct GlassTabNavigation: View {
    enum Layout {
        case compact
        case macTop(glassStyle: String)
    }

    /// Redraws the dated Calendar tab icon when the day changes.
    @ObservedObject private var todayClock = TodayClock.shared
    let tabs: [AppTab]
    let selected: AppTab
    let tint: [AppTab: Color]
    @Binding var moreExpanded: Bool
    let headerHeight: CGFloat
    let onSelect: (AppTab) -> Void
    let onEdit: () -> Void
    /// Measured system-bar item layout; nil keeps the built-in metrics.
    var itemStyle: GlassTabItemStyle? = nil
    /// Up to this many tabs the bar shows them all; past it, four plus "More". Standing in for the
    /// iOS 26 system bar this is 5, its own limit, so both bars show the same items.
    var maxUnfoldedTabs: Int = 5
    var layout: Layout = .compact

    @Environment(\.appSkin) private var skin
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var touch: DragGesture.Value?
    @State private var lensMotion: UUID?
    @State private var lensOrigin: CGFloat?
    @State private var settling = false
    /// A tab picked while "More" is open: shown as selected at once, but the page switch waits
    /// until the fold has (logically) finished, so building the page cannot stall the fold.
    @State private var pendingTab: AppTab?

    /// What the bar draws as selected: the pending pick, else the real selection.
    private var shownSelection: AppTab { pendingTab ?? selected }

    private static let compactCellHeight: CGFloat = 54
    private static let inset: CGFloat = 4
    private static let rowSpacing: CGFloat = 8
    private static let compactCornerRadius: CGFloat = 31
    private static let space = "glass-tab-navigation"
    static let collapsedHeight = compactCellHeight + inset * 2
    static let defaultHeaderHeight: CGFloat = 30

    private var isMacTopBar: Bool {
        if case .macTop = layout { return true }
        return false
    }

    private var cellHeight: CGFloat { isMacTopBar ? 36 : Self.compactCellHeight }
    private var cornerRadius: CGFloat { isMacTopBar ? cellHeight / 2 + Self.inset : Self.compactCornerRadius }

    static func height(expanded: Bool, headerHeight: CGFloat) -> CGFloat {
        guard expanded else { return collapsedHeight }
        return collapsedHeight + compactCellHeight + rowSpacing * 2 + headerHeight + headerTopPadding(for: headerHeight)
    }

    /// The header and second row fade in with the panel, but fade out quickly on fold, so they are
    /// gone before the top edge reaches them.
    private static let upperRowTransition = AnyTransition.asymmetric(
        insertion: .opacity,
        removal: .opacity.animation(.easeOut(duration: 0.12))
    )

    private static func headerTopPadding(for height: CGFloat) -> CGFloat {
        max(0, compactCornerRadius - inset - height / 2)
    }

    private enum Slot: Equatable {
        case tab(AppTab)
        case more
    }

    private struct SelectionLens {
        let center: CGPoint
        let width: CGFloat
        let lifted: Bool
        /// Where the current tab-to-tab move started, used to stretch the lens mid-flight.
        let origin: CGFloat?
    }

    private var keepCount: Int { max(1, maxUnfoldedTabs - 1) }
    private var overflow: [AppTab] {
        guard !isMacTopBar, tabs.count > maxUnfoldedTabs else { return [] }
        return Array(tabs.dropFirst(keepCount))
    }
    private var expanded: Bool { moreExpanded && !overflow.isEmpty }

    private var bottomRow: [Slot] {
        guard !overflow.isEmpty else { return tabs.map(Slot.tab) }
        return tabs.prefix(keepCount).map(Slot.tab) + [.more]
    }

    private var slotCount: Int { max(1, bottomRow.count) }
    private var selectedSlot: Slot {
        overflow.contains(shownSelection) ? .more : .tab(shownSelection)
    }

    /// Where the lens rests: on More while the second row is open, otherwise on the selection.
    private var lensSlot: Slot {
        expanded ? .more : selectedSlot
    }

    /// Springs from the Android port (Glasmio NavigationTabMotion): resting capsule travel,
    /// and the lens lift/drop on touch.
    private static let restingSpringModel = Spring(response: 0.40, dampingRatio: 0.85)
    static let restingSpring = Animation.spring(restingSpringModel)
    /// How long the resting spring takes to come fully to rest (not just "logically complete").
    static var restingSettleDuration: Duration { .seconds(restingSpringModel.settlingDuration) }
    /// When the fold is visually over: the resting spring is 99.6% of the way at 0.3 s (under half
    /// a point of a ~110 pt fold). A pick from the open panel switches the page only then.
    /// `.logicallyComplete` fired with the fold ~85% done, so building the page froze its last
    /// frames (the overflow row's labels hung above the bar) and the bar then jumped shut.
    private static let foldVisuallyDone: Duration = .milliseconds(300)
    private static let liftSpring = Animation.spring(response: 0.25, dampingFraction: 1)

    private var motion: Animation? {
        reduceMotion ? nil : Self.restingSpring
    }

    var body: some View {
        GeometryReader { proxy in
            panel(proxy.size)
        }
        .frame(height: isMacTopBar ? cellHeight + Self.inset * 2
               : Self.height(expanded: expanded, headerHeight: headerHeight))
        .onDisappear {
            // Never drop a pick if the bar goes away before its fold finished.
            if let tab = pendingTab { commitPending(tab) }
            lensMotion = nil
            lensOrigin = nil
            settling = false
        }
    }

    private var usesLiquidGlass: Bool {
        guard #available(iOS 26.0, *), skin == .liquid else { return false }
        if case .macTop(let glassStyle) = layout { return MacGlass.usesLiquid(glassStyle) }
        return true
    }

    private func panel(_ size: CGSize) -> some View {
        let lens = selectionLens(in: size)
        let receivesLens = usesLiquidGlass && !reduceMotion && lens?.lifted == true
        let response = GlassTabLensPosition(center: lens?.center ?? .zero,
                                            lift: receivesLens ? (settling ? 0.55 : 1) : 0)

        return ZStack(alignment: .bottom) {
            dockSurface(response)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if let lens {
                let lensSize = CGSize(width: lens.width, height: cellHeight)
                Capsule()
                    .pixelFill(Color.primary)
                    .opacity(lens.lifted ? (usesLiquidGlass ? 0 : 0.17) : 0.09)
                    .scaleEffect(lens.lifted && !usesLiquidGlass && !reduceMotion ? 1.08 : 1)
                    .modifier(LensTravel(center: lens.center, origin: lens.origin, panel: size,
                                         size: lensSize,
                                         reach: stretchReach(lens, in: size),
                                         fixedLayoutSize: isMacTopBar && usesLiquidGlass ? lensSize : nil))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            VStack(spacing: Self.rowSpacing) {
                if expanded {
                    HStack {
                        Text("More").font(.headline)
                        Spacer()
                        Button("Edit") {
                            setExpanded(false)
                            onEdit()
                        }
                    }
                    .padding(.horizontal, Self.compactCornerRadius - Self.inset)
                    .frame(height: headerHeight)
                    .padding(.top, Self.headerTopPadding(for: headerHeight))
                    .transition(Self.upperRowTransition)
                    row(overflow.map(Slot.tab), size: size, response: response, style: nil)
                        .transition(Self.upperRowTransition)
                }
                row(bottomRow, size: size, response: response,
                    style: itemStyle?.iconOffsets.count == bottomRow.count ? itemStyle : nil)
            }
            .padding(Self.inset)
            // Keep the rows inside the dock while it folds: the header and second row fade out
            // where they were, and the edge sliding down used to pass over them, leaving "More"
            // and the overflow icons drawn outside the bar.
            .frame(width: size.width, height: size.height, alignment: .bottom)
            .pixelAwareClip(RoundedRectangle(cornerRadius: cornerRadius))

            // Draw the lens after the icons so their pixels can show through it.
            if #available(iOS 26.0, *), usesLiquidGlass, let lens {
                foregroundLens(lens, reach: stretchReach(lens, in: size), panel: size)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .bottom)
        // Lift/drop the lens with the lift spring, but only when the update has no animation of
        // its own. `.animation(_:value:)` replaced the transaction outright, so releasing on More
        // (touch ends in the same update that folds the panel) ran the panel's contents on the
        // 0.25 s lift spring while the outer frame folded on the 0.40 s resting spring: two
        // curves pulling against each other, which made the fold stutter.
        .transaction(value: touch != nil) { transaction in
            if !reduceMotion, transaction.animation == nil { transaction.animation = Self.liftSpring }
        }
        .contentShape(Rectangle())
        .coordinateSpace(name: Self.space)
        // One gesture handles taps and drags, so a drag released over another tab always lands there.
        .gesture(navigationGesture(in: size))
    }

    @ViewBuilder
    private func dockSurface(_ response: GlassTabLensPosition) -> some View {
        if #available(iOS 26.0, *), usesLiquidGlass {
            GeometryReader { geometry in
                let margin = GlassTabOutline.overflow
                let size = geometry.size
                Color.clear
                    .frame(width: size.width + margin * 2, height: size.height + margin * 2)
                    .glassEffect(.regular, in: GlassTabOutline(radius: cornerRadius, lens: response))
                    .position(x: size.width / 2, y: size.height / 2)
            }
        } else {
            RoundedRectangle(cornerRadius: cornerRadius).pixelFill(.regularMaterial)
        }
    }

    private func row(_ slots: [Slot], size: CGSize, response: GlassTabLensPosition,
                     style: GlassTabItemStyle?) -> some View {
        let metrics = slotMetrics(in: size.width)
        let labelMaxWidth = labelMaxWidth(metrics: metrics)
        return ZStack(alignment: .leading) {
            ForEach(slots.indices, id: \.self) { column in
                let slot = slots[column]
                item(for: slot, column: column, style: style, labelMaxWidth: labelMaxWidth)
                    .foregroundStyle(color(for: slot))
                    .modifier(GlassTabIconMagnification(center: center(of: slot, in: size) ?? .zero,
                                                        lens: response, reach: metrics.slotWidth))
                    .frame(width: metrics.slotWidth, height: cellHeight)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(title(for: slot)))
                    .accessibilityAddTraits(isActive(slot) ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { activate(slot, from: nil, in: size) }
                    .crossScreenSpringLoad(enabled: !isActive(slot), highlightRadius: cellHeight / 2) {
                        activate(slot, from: nil, in: size)
                    }
                    .padding(.leading, CGFloat(column) * metrics.step)
            }
        }
        .frame(width: max(0, size.width - Self.inset * 2), height: cellHeight, alignment: .leading)
    }

    /// Native UIKit tab item metrics: 18pt Medium Large Symbol in a 28pt slot + 10pt label.
    @ViewBuilder
    private func item(for slot: Slot, column: Int, style: GlassTabItemStyle?, labelMaxWidth: CGFloat) -> some View {
        if isMacTopBar {
            Text(title(for: slot))
                .font(.subheadline.weight(isActive(slot) ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: labelMaxWidth)
        } else if let style, style.iconOffsets.indices.contains(column), style.labelOffsets.indices.contains(column) {
            // Placed from the system bar's measured item, so swapping bars moves nothing.
            ZStack {
                icon(for: slot)
                    .symbolVariant(.fill)
                    .font(.system(size: style.iconPointSize, weight: .medium))
                    .imageScale(.large)
                    .offset(y: style.iconOffsets[column])
                Text(title(for: slot))
                    .font(Font(isActive(slot) ? style.selectedFont as CTFont : style.font as CTFont))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: labelMaxWidth)
                    .offset(y: style.labelOffsets[column])
            }
        } else {
            defaultItem(for: slot, labelMaxWidth: labelMaxWidth)
        }
    }

    private func defaultItem(for slot: Slot, labelMaxWidth: CGFloat) -> some View {
        VStack(spacing: 1) {
            icon(for: slot)
                // The system tab bar draws every item with the fill variant, selected or not.
                .symbolVariant(.fill)
                .font(.system(size: 18, weight: .medium))
                .imageScale(.large)
                .frame(height: 28)
            Text(title(for: slot))
                .font(.system(size: 10, weight: isActive(slot) ? .semibold : .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: labelMaxWidth)
        }
    }

    private func selectionLens(in size: CGSize) -> SelectionLens? {
        guard var point = center(of: lensSlot, in: size) else { return nil }
        let width = slotMetrics(in: size.width).slotWidth
        let lifted = touch != nil || lensMotion != nil
        if let value = touch, isDrag(value) {
            // Follow the finger, but only along the bottom row.
            point.x = clampedLensX(value.location.x, in: size, lensWidth: width)
        }

        return SelectionLens(center: point, width: width, lifted: lifted,
                             origin: touch == nil && lensMotion != nil ? lensOrigin : nil)
    }

    private func clampedLensX(_ x: CGFloat, in size: CGSize, lensWidth: CGFloat) -> CGFloat {
        let left = min(Self.inset + lensWidth / 2, size.width / 2)
        return min(max(x, left), size.width - left)
    }

    private func stretchReach(_ lens: SelectionLens, in size: CGSize) -> CGFloat {
        guard let origin = lens.origin, !reduceMotion else { return 0 }
        return min(slotMetrics(in: size.width).slotWidth * 0.55, abs(lens.center.x - origin) * 0.3)
    }

    @available(iOS 26.0, *)
    private func foregroundLens(_ lens: SelectionLens, reach: CGFloat, panel: CGSize) -> some View {
        let raised = lens.lifted && !reduceMotion
        let raisedExpansion: CGFloat = 16
        let extra: CGFloat = raised ? (settling ? 8 : raisedExpansion) : 0
        let raisedSize = CGSize(width: lens.width + raisedExpansion, height: cellHeight + raisedExpansion)
        return GlassEffectContainer(spacing: 0) {
            ZStack {
                if lens.lifted {
                    Color.clear
                        .glassEffect(.clear, in: Capsule())
                        .glassEffectTransition(.materialize)
                }
            }
        }
        .modifier(LensTravel(center: lens.center, origin: lens.origin, panel: panel,
                             size: CGSize(width: lens.width, height: cellHeight),
                             reach: reach,
                             fixedLayoutSize: isMacTopBar && !reduceMotion ? raisedSize : nil,
                             expansion: extra))
    }

    private func slotMetrics(in width: CGFloat) -> (slotWidth: CGFloat, step: CGFloat) {
        if isMacTopBar {
            let slotWidth = max(0, width - Self.inset * 2) / CGFloat(slotCount)
            return (slotWidth, slotWidth)
        }
        return Self.slotMetrics(width: width, slotCount: slotCount)
    }

    /// The bar's left and right edges whose item centres land on `firstCenter` and `lastCenter`
    /// under these metrics (the same layout UIKit uses), found by bisection on the bar width.
    static func platterSpan(firstCenter: CGFloat, lastCenter: CGFloat, slotCount: Int) -> (minX: CGFloat, maxX: CGFloat)? {
        let distance = lastCenter - firstCenter
        guard slotCount > 1, distance > 0 else { return nil }
        func spread(_ width: CGFloat) -> CGFloat {
            slotMetrics(width: width, slotCount: slotCount).step * CGFloat(slotCount - 1)
        }
        var low = distance
        var high = distance * 2 + 200
        guard spread(high) >= distance else { return nil }
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if spread(mid) < distance { low = mid } else { high = mid }
        }
        let minX = firstCenter - inset - slotMetrics(width: high, slotCount: slotCount).slotWidth / 2
        return (minX, minX + high)
    }

    static func slotMetrics(width: CGFloat, slotCount: Int) -> (slotWidth: CGFloat, step: CGFloat) {
        let slotCount = max(1, slotCount)
        let contentWidth = max(1, width - Self.inset * 2)
        let slotWidth: CGFloat
        if slotCount == 4 || slotCount == 5 {
            let edgeInset: CGFloat = slotCount == 4 ? 24 : 22
            let available = width - 2 * edgeInset
            let gapCount = CGFloat(slotCount - 1)
            if (available - CGFloat(slotCount) * 54) / gapCount < 14 {
                slotWidth = min(contentWidth, (width - 28) / CGFloat(slotCount) + 22)
            } else {
                let outset = edgeInset - 4
                let allocation = max(min(54, (available - 2 * gapCount) / CGFloat(slotCount)),
                                     available / CGFloat(slotCount) - outset)
                slotWidth = min(contentWidth, allocation + 2 * outset)
            }
        } else {
            slotWidth = contentWidth / CGFloat(slotCount)
        }
        let step = slotCount > 1 ? (contentWidth - slotWidth) / CGFloat(slotCount - 1) : 0
        return (max(1, slotWidth), max(0, step))
    }

    private func labelMaxWidth(metrics: (slotWidth: CGFloat, step: CGFloat)) -> CGFloat {
        let available = slotCount > 1 ? min(metrics.slotWidth, metrics.step) : metrics.slotWidth
        return max(1, available - 4)
    }

    private func rowCenter(in height: CGFloat, upper: Bool) -> CGFloat {
        let bottom = height - Self.inset - cellHeight / 2
        return upper ? bottom - cellHeight - Self.rowSpacing : bottom
    }

    private func center(of slot: Slot, in size: CGSize) -> CGPoint? {
        let upper = !bottomRow.contains(slot)
        guard let column = (upper && expanded ? overflow.map(Slot.tab) : bottomRow).firstIndex(of: slot)
        else { return nil }
        let metrics = slotMetrics(in: size.width)
        let distance = Self.inset + metrics.slotWidth / 2 + CGFloat(column) * metrics.step
        return CGPoint(x: layoutDirection == .rightToLeft ? size.width - distance : distance,
                       y: rowCenter(in: size.height, upper: upper))
    }

    private func columnIndex(at x: CGFloat, in size: CGSize, clamp: Bool) -> Int? {
        let contentWidth = max(0, size.width - Self.inset * 2)
        guard contentWidth > 0 else { return nil }
        let localX = (layoutDirection == .rightToLeft ? size.width - x : x) - Self.inset
        if !clamp && (localX < 0 || localX > contentWidth) { return nil }
        let metrics = slotMetrics(in: size.width)
        guard slotCount > 1, metrics.step > 0 else { return 0 }
        let raw = Int(((localX - metrics.slotWidth / 2) / metrics.step).rounded())
        return min(max(raw, 0), slotCount - 1)
    }

    private func slot(at location: CGPoint, in size: CGSize) -> Slot? {
        guard let column = columnIndex(at: location.x, in: size, clamp: false) else { return nil }

        if abs(location.y - rowCenter(in: size.height, upper: false)) <= cellHeight / 2 {
            return bottomRow.indices.contains(column) ? bottomRow[column] : nil
        }
        if expanded, abs(location.y - rowCenter(in: size.height, upper: true)) <= cellHeight / 2 {
            return overflow.indices.contains(column) ? .tab(overflow[column]) : nil
        }
        return nil
    }

    /// The bottom-row slot under (or nearest to) a horizontal position, ignoring vertical drift.
    private func nearestBottomSlot(to x: CGFloat, in size: CGSize) -> Slot? {
        guard !bottomRow.isEmpty, let column = columnIndex(at: x, in: size, clamp: true) else { return nil }
        return bottomRow[min(column, bottomRow.count - 1)]
    }

    private func navigationGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .updating($touch) { value, point, _ in
                // Only bottom-row touches lift the lens; the overflow row is plain taps. A press on
                // More lifts it only once it turns into a drag: a plain tap there opens or folds the
                // panel, and dropping a lifted glass lens (materialize, outline warp, icon zoom) in
                // the same frames as the fold made closing stutter while opening, which starts from
                // the system bar with no lens, stayed smooth.
                if let start = slot(at: value.startLocation, in: size), bottomRow.contains(start),
                   start != .more || isDrag(value) {
                    point = value
                }
            }
            .onEnded { value in
                guard let start = slot(at: value.startLocation, in: size) else { return }
                if bottomRow.contains(start) {
                    let dragged = isDrag(value)
                    FramePacingProbe.shared.burst("glass bar \(dragged ? "drag" : "tap") released")
                    guard let target = dragged ? nearestBottomSlot(to: value.location.x, in: size) : start
                    else { return }
                    if dragged && target == lensSlot {
                        if isMacTopBar && usesLiquidGlass {
                            let width = slotMetrics(in: size.width).slotWidth
                            animateLens(from: clampedLensX(value.location.x, in: size, lensWidth: width)) {}
                        }
                        return
                    }
                    activate(target, from: dragged ? value.location.x : nil, in: size)
                } else if slot(at: value.location, in: size) == start {
                    activate(start, from: nil, in: size)
                }
            }
    }

    private func isDrag(_ value: DragGesture.Value) -> Bool {
        abs(value.translation.width) >= 6 || abs(value.translation.height) >= 6
    }

    private func activate(_ slot: Slot, from fingerX: CGFloat?, in size: CGSize) {
        switch slot {
        case .more:
            // `lensSlot` follows `expanded`: the gray lens slides to More on open and back
            // to the selected tab on close. It stays unlifted so the dock outline does not warp
            // while the panel resizes.
            setExpanded(!expanded)
        case .tab(let tab):
            guard tab != shownSelection else {
                pendingTab = nil
                onSelect(tab)
                setExpanded(false)
                return
            }
            guard expanded else {
                // Plain bottom-row switch: nothing is folding, switch at once. A pick still
                // waiting on a fold is overtaken, so its late commit cannot undo this one.
                let width = slotMetrics(in: size.width).slotWidth
                let origin = fingerX.map { clampedLensX($0, in: size, lensWidth: width) }
                    ?? center(of: lensSlot, in: size)?.x
                animateLens(from: origin) {
                    pendingTab = nil
                    onSelect(tab)
                }
                return
            }

            // Fold first, with the lens resting (no lift, so the glass outline is not warped and
            // re-pathed on every frame of the fold); the gray lens slides on the same spring. The
            // page switch (which builds or refreshes the page on the main thread) waits until the
            // fold is visually over, so it can no longer freeze the fold part-way.
            guard let motion else {
                pendingTab = tab
                moreExpanded = false
                commitPending(tab)
                return
            }
            withAnimation(motion) {
                pendingTab = tab
                moreExpanded = false
            }
            Task { @MainActor in
                try? await Task.sleep(for: Self.foldVisuallyDone)
                commitPending(tab)
            }
        }
    }

    /// Hands a pending pick to the app. The bar already shows it as selected, so swap the
    /// pending state for the real selection without animation.
    private func commitPending(_ tab: AppTab) {
        guard pendingTab == tab else { return }
        var swap = Transaction()
        swap.disablesAnimations = true
        withTransaction(swap) {
            onSelect(tab)
            pendingTab = nil
        }
    }

    private func animateLens(from origin: CGFloat?, _ update: () -> Void) {
        guard let motion else {
            lensMotion = nil
            lensOrigin = nil
            settling = false
            update()
            return
        }

        let request = UUID()
        lensOrigin = origin
        withAnimation(motion, completionCriteria: .logicallyComplete) {
            lensMotion = request
            settling = false
            update()
        } completion: {
            settleLens(request)
        }
        // Backstop: if that completion never arrives (the transaction was taken over mid-flight,
        // e.g. by a page switch during a drag), the lens would stay lifted and warp the bar until
        // the next tap. Drop it once the travel must long be over.
        Task { @MainActor in
            try? await Task.sleep(for: Self.restingSettleDuration + .milliseconds(400))
            guard lensMotion == request else { return }
            withAnimation(motion) {
                settling = false
                lensMotion = nil
                lensOrigin = nil
            }
        }
    }

    private func settleLens(_ request: UUID) {
        guard lensMotion == request else { return }
        // The Mac travel spring may still be moving when the lift starts to settle.
        // Keep its stretch continuous until the lens drops.
        if !isMacTopBar { lensOrigin = nil }
        guard usesLiquidGlass && !reduceMotion else {
            withAnimation(motion) {
                lensMotion = nil
                lensOrigin = nil
            }
            return
        }

        withAnimation(.easeOut(duration: 0.08), completionCriteria: .logicallyComplete) {
            settling = true
        } completion: {
            guard lensMotion == request else { return }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.87)) {
                settling = false
                lensMotion = nil
                lensOrigin = nil
            }
        }
    }

    private func setExpanded(_ value: Bool) {
        guard moreExpanded != value else { return }
        withAnimation(motion) { moreExpanded = value }
    }

    private func isActive(_ slot: Slot) -> Bool {
        slot == selectedSlot || slot == .tab(shownSelection)
    }

    private func icon(for slot: Slot) -> Image {
        switch slot {
        case .tab(.calendar): CalendarTabIcon.image(day: todayClock.day)
        case .tab(let tab): Image(systemName: tab.symbol)
        case .more: Image(systemName: "ellipsis")
        }
    }

    private func title(for slot: Slot) -> LocalizedStringKey {
        switch slot {
        case .tab(let tab): tab.title
        case .more: "More"
        }
    }

    private func color(for slot: Slot) -> Color {
        isActive(slot) && !isMacTopBar ? (tint[shownSelection] ?? .accentColor) : .primary
    }
}

/// Sizes and places the lens. While it travels between tabs it stretches along the
/// direction of motion and flattens slightly, peaking halfway, like a moving droplet.
/// The lens is placed from the panel's bottom edge, like the rows, so it stays put on the
/// bottom row while the panel grows or shrinks.
private struct LensTravel: ViewModifier, Animatable {
    var x: CGFloat
    var expansion: CGFloat
    let target: CGFloat
    let origin: CGFloat?
    let size: CGSize
    let reach: CGFloat
    let panelWidth: CGFloat
    let fixedLayoutSize: CGSize?
    /// Distance from the panel's bottom edge to the lens centre.
    let fromBottom: CGFloat

    init(center: CGPoint, origin: CGFloat?, panel: CGSize, size: CGSize, reach: CGFloat,
         fixedLayoutSize: CGSize?, expansion: CGFloat = 0) {
        self.x = center.x
        self.expansion = expansion
        self.target = center.x
        self.origin = origin
        self.size = size
        self.reach = reach
        self.panelWidth = panel.width
        self.fixedLayoutSize = fixedLayoutSize
        self.fromBottom = panel.height - center.y
    }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(x, fixedLayoutSize == nil ? 0 : expansion) }
        set {
            x = newValue.first
            if fixedLayoutSize != nil { expansion = newValue.second }
        }
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        let stretch = self.stretch
        let width = size.width + expansion + reach * stretch
        let height = (size.height + expansion) * (1 - 0.1 * stretch)
        if let fixedLayoutSize {
            // Give the glass a stable layout size during the Mac spring. Its rendered
            // outline can still stretch and lift around the same centre.
            let baseWidth = max(fixedLayoutSize.width, 1)
            content
                .frame(width: baseWidth, height: fixedLayoutSize.height)
                .scaleEffect(x: width / baseWidth, y: height / fixedLayoutSize.height)
                .offset(x: x - panelWidth / 2, y: fixedLayoutSize.height / 2 - fromBottom)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        } else {
            content
                .frame(width: width, height: height)
                .offset(x: x - panelWidth / 2, y: height / 2 - fromBottom)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }

    // `x` is the in-flight value; `target` is where it is heading.
    private var stretch: CGFloat {
        guard let origin, reach > 0, abs(target - origin) > 1 else { return 0 }
        let progress = min(max((x - origin) / (target - origin), 0), 1)
        return sin(.pi * progress)
    }
}

private struct GlassTabLensPosition: Animatable {
    var center: CGPoint
    var lift: CGFloat

    /// Only x and lift animate. `center.y` is measured from the panel's top, which moves when
    /// the second row opens, so it takes the new layout's value at once (the lens never leaves
    /// the bottom row).
    ///
    /// x travels weighted by lift (x·lift, lift). A resting lens (lift 0 at both ends) then has
    /// identical animatable data however far it slides, so the glass outline and every icon
    /// are not re-evaluated each frame while the plain gray capsule moves (e.g. More closing).
    /// While lifting in or out at one spot, x·lift / lift stays exactly x.
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(center.x * lift, lift) }
        set {
            lift = newValue.second
            if lift > 0.001 { center.x = newValue.first / lift }
        }
    }

    func influence(at point: CGPoint, horizontalReach: CGFloat, verticalReach: CGFloat) -> CGFloat {
        let x = (point.x - center.x) / max(1, horizontalReach)
        let y = (point.y - center.y) / max(1, verticalReach)
        let remaining = max(0, 1 - x * x - y * y)
        return min(max(0, lift), 1) * remaining * remaining
    }
}

private struct GlassTabIconMagnification: ViewModifier, Animatable {
    let center: CGPoint
    var lens: GlassTabLensPosition
    let reach: CGFloat

    var animatableData: GlassTabLensPosition.AnimatableData {
        get { lens.animatableData }
        set { lens.animatableData = newValue }
    }

    func body(content: Content) -> some View {
        let focus = lens.influence(at: center, horizontalReach: reach, verticalReach: 37)
        content.scaleEffect(1 + 0.16 * focus)
    }
}

private struct GlassTabOutline: Shape {
    static let overflow: CGFloat = 5

    let radius: CGFloat
    var lens: GlassTabLensPosition

    var animatableData: GlassTabLensPosition.AnimatableData {
        get { lens.animatableData }
        set { lens.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let dock = rect.insetBy(dx: Self.overflow, dy: Self.overflow)
        guard !dock.isEmpty else { return Path() }
        let outline = RoundedRectangle(cornerRadius: radius).path(in: dock)
        guard lens.lift > 0 else { return outline }

        let horizontalReach = max(58, min(dock.width * 0.27, 100))
        func warp(_ point: CGPoint) -> CGPoint {
            let local = CGPoint(x: point.x - dock.minX, y: point.y - dock.minY)
            let amount = Self.overflow * lens.influence(at: local, horizontalReach: horizontalReach, verticalReach: 108)
            let left = max(0, 1 - (point.x - dock.minX) / radius)
            let right = max(0, 1 - (dock.maxX - point.x) / radius)
            let top = max(0, 1 - (point.y - dock.minY) / radius)
            let bottom = max(0, 1 - (dock.maxY - point.y) / radius)
            // Pull the edge in toward the bar's middle around the pressed lens.
            return CGPoint(x: point.x - (right - left) * amount, y: point.y - (bottom - top) * amount)
        }

        var path = Path()
        var current = CGPoint.zero
        outline.forEach { element in
            switch element {
            case .move(to: let end):
                path.move(to: warp(end))
                current = end
            case .line(to: let end):
                // Subdivide the straight edges so a local dent can travel along them.
                let dx = end.x - current.x
                let dy = end.y - current.y
                let steps = max(1, Int(ceil(max(abs(dx), abs(dy)) / 6)))
                for index in 1...steps {
                    let fraction = CGFloat(index) / CGFloat(steps)
                    path.addLine(to: warp(CGPoint(x: current.x + dx * fraction, y: current.y + dy * fraction)))
                }
                current = end
            case .quadCurve(to: let end, control: let control):
                path.addQuadCurve(to: warp(end), control: warp(control))
                current = end
            case .curve(to: let end, control1: let first, control2: let second):
                path.addCurve(to: warp(end), control1: warp(first), control2: warp(second))
                current = end
            case .closeSubpath:
                path.closeSubpath()
            }
        }
        return path
    }
}
