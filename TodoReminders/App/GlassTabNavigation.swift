import SwiftUI

/// The floating compact bar. Its two rows share one surface and one selection lens.
struct GlassTabNavigation: View {
    let tabs: [AppTab]
    let selected: AppTab
    let tint: [AppTab: Color]
    @Binding var moreExpanded: Bool
    let headerHeight: CGFloat
    let onSelect: (AppTab) -> Void
    let onEdit: () -> Void

    @Environment(\.appSkin) private var skin
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var touch: DragGesture.Value?
    @State private var lensMotion: UUID?
    @State private var settling = false

    private static let cellHeight: CGFloat = 52
    private static let inset: CGFloat = 8
    private static let rowSpacing: CGFloat = 8
    private static let cornerRadius: CGFloat = 32
    static let collapsedHeight = cellHeight + inset * 2
    static let defaultHeaderHeight: CGFloat = 30

    static func height(expanded: Bool, headerHeight: CGFloat) -> CGFloat {
        guard expanded else { return collapsedHeight }
        return collapsedHeight + cellHeight + rowSpacing * 2 + headerHeight + headerTopPadding(for: headerHeight)
    }

    private static func headerTopPadding(for height: CGFloat) -> CGFloat {
        max(0, cornerRadius - inset - height / 2)
    }

    private enum Slot: Equatable {
        case tab(AppTab)
        case more
    }

    private struct SelectionLens {
        let center: CGPoint
        let width: CGFloat
        let lifted: Bool
    }

    private var overflow: [AppTab] { Array(tabs.dropFirst(4)) }
    private var expanded: Bool { moreExpanded && !overflow.isEmpty }

    private var bottomRow: [Slot] {
        guard !overflow.isEmpty else { return tabs.map(Slot.tab) }
        return tabs.prefix(4).map(Slot.tab) + [.more]
    }

    private var slotCount: Int { max(1, bottomRow.count) }
    private var selectedSlot: Slot {
        overflow.contains(selected) && !expanded ? .more : .tab(selected)
    }

    private var motion: Animation? {
        reduceMotion ? nil : .spring(response: 0.33, dampingFraction: 0.86)
    }

    var body: some View {
        GeometryReader { proxy in
            panel(proxy.size)
        }
        .frame(height: Self.height(expanded: expanded, headerHeight: headerHeight))
        .onDisappear {
            lensMotion = nil
            settling = false
        }
    }

    private var usesLiquidGlass: Bool {
        if #available(iOS 26.0, *) { return skin == .liquid }
        return false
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
                Capsule()
                    .fill(Color.primary)
                    .opacity(lens.lifted ? (usesLiquidGlass ? 0 : 0.17) : 0.09)
                    .frame(width: lens.width, height: Self.cellHeight - 8)
                    .scaleEffect(lens.lifted && !usesLiquidGlass && !reduceMotion ? 1.10 : 1)
                    .position(lens.center)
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
                    .padding(.horizontal, Self.cornerRadius - Self.inset)
                    .frame(height: headerHeight)
                    .padding(.top, Self.headerTopPadding(for: headerHeight))
                    .transition(.opacity)
                    row(overflow.map(Slot.tab), size: size, response: response)
                        .transition(.opacity)
                }
                row(bottomRow, size: size, response: response)
            }
            .padding(Self.inset)

            // Draw the lens after the icons so their pixels can show through it.
            if #available(iOS 26.0, *), usesLiquidGlass, let lens {
                foregroundLens(lens)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .bottom)
        .animation(motion, value: touch != nil)
        .coordinateSpace(name: "glass-tab-navigation")
        .simultaneousGesture(navigationGesture(in: size))
    }

    @ViewBuilder
    private func dockSurface(_ response: GlassTabLensPosition) -> some View {
        if #available(iOS 26.0, *), usesLiquidGlass {
            GeometryReader { geometry in
                let margin = GlassTabOutline.overflow
                let size = geometry.size
                Color.clear
                    .frame(width: size.width + margin * 2, height: size.height + margin * 2)
                    .glassEffect(.regular, in: GlassTabOutline(radius: Self.cornerRadius, lens: response))
                    .position(x: size.width / 2, y: size.height / 2)
            }
        } else {
            RoundedRectangle(cornerRadius: Self.cornerRadius).fill(.regularMaterial)
        }
    }

    private func row(_ slots: [Slot], size: CGSize, response: GlassTabLensPosition) -> some View {
        let width = cellWidth(in: size.width)
        return HStack(spacing: 0) {
            ForEach(0..<slotCount, id: \.self) { column in
                if column < slots.count {
                    let slot = slots[column]
                    Button {
                        activate(slot)
                    } label: {
                        Image(systemName: symbol(for: slot))
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(color(for: slot))
                            .modifier(GlassTabIconMagnification(center: center(of: slot, in: size) ?? .zero,
                                                                lens: response, reach: width))
                            .frame(width: width, height: Self.cellHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(title(for: slot)))
                    .accessibilityAddTraits(slot == selectedSlot ? .isSelected : [])
                } else {
                    Color.clear
                        .frame(width: width, height: Self.cellHeight)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func selectionLens(in size: CGSize) -> SelectionLens? {
        guard let restingCenter = center(of: selectedSlot, in: size) else { return nil }
        let width = max(0, cellWidth(in: size.width) - 6)
        let lifted = touch != nil || lensMotion != nil
        let left = min(Self.inset + width / 2, size.width / 2)
        var point = touch.flatMap { value -> CGPoint? in
            guard isDrag(value) else { return nil }
            return CGPoint(x: min(max(value.location.x, left), size.width - left),
                           y: min(max(value.location.y, rowCenter(in: size.height, upper: expanded)),
                                  rowCenter(in: size.height, upper: false)))
        } ?? restingCenter

        if usesLiquidGlass && lifted && !reduceMotion { point.y -= settling ? 1 : 4 }
        return SelectionLens(center: point, width: width, lifted: lifted)
    }

    @available(iOS 26.0, *)
    private func foregroundLens(_ lens: SelectionLens) -> some View {
        let raised = lens.lifted && !reduceMotion
        let extraWidth = raised ? min(24, lens.width * (settling ? 0.29 : 0.23)) : 0
        let extraHeight: CGFloat = raised ? (settling ? 8 : 20) : 0
        return GlassEffectContainer(spacing: 0) {
            ZStack {
                if lens.lifted {
                    Color.clear
                        .glassEffect(.clear, in: Capsule())
                        .glassEffectTransition(.materialize)
                }
            }
            .frame(width: lens.width + extraWidth, height: Self.cellHeight - 8 + extraHeight)
        }
        .position(lens.center)
    }

    private func cellWidth(in width: CGFloat) -> CGFloat {
        max(0, width - Self.inset * 2) / CGFloat(slotCount)
    }

    private func rowCenter(in height: CGFloat, upper: Bool) -> CGFloat {
        let bottom = height - Self.inset - Self.cellHeight / 2
        return upper ? bottom - Self.cellHeight - Self.rowSpacing : bottom
    }

    private func center(of slot: Slot, in size: CGSize) -> CGPoint? {
        let upper = !bottomRow.contains(slot)
        guard let column = (upper && expanded ? overflow.map(Slot.tab) : bottomRow).firstIndex(of: slot)
        else { return nil }
        let distance = Self.inset + cellWidth(in: size.width) * (CGFloat(column) + 0.5)
        return CGPoint(x: layoutDirection == .rightToLeft ? size.width - distance : distance,
                       y: rowCenter(in: size.height, upper: upper))
    }

    private func slot(at location: CGPoint, in size: CGSize) -> Slot? {
        let width = cellWidth(in: size.width)
        let distance = (layoutDirection == .rightToLeft ? size.width - location.x : location.x) - Self.inset
        guard width > 0, distance >= 0, distance < width * CGFloat(slotCount) else { return nil }
        let column = Int(distance / width)

        if abs(location.y - rowCenter(in: size.height, upper: false)) <= Self.cellHeight / 2 {
            return bottomRow.indices.contains(column) ? bottomRow[column] : nil
        }
        if expanded, abs(location.y - rowCenter(in: size.height, upper: true)) <= Self.cellHeight / 2 {
            return overflow.indices.contains(column) ? .tab(overflow[column]) : nil
        }
        return nil
    }

    private func navigationGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("glass-tab-navigation"))
            .updating($touch) { value, point, _ in
                if slot(at: value.startLocation, in: size) != nil { point = value }
            }
            .onEnded { value in
                guard isDrag(value), let start = slot(at: value.startLocation, in: size),
                      let target = slot(at: value.location, in: size), start != target else { return }
                activate(target)
            }
    }

    private func isDrag(_ value: DragGesture.Value) -> Bool {
        abs(value.translation.width) >= 6 || abs(value.translation.height) >= 6
    }

    private func activate(_ slot: Slot) {
        switch slot {
        case .more:
            setExpanded(!expanded)
        case .tab(let tab):
            guard tab != selected else {
                onSelect(tab)
                setExpanded(false)
                return
            }
            animateLens(collapseAfter: expanded) { onSelect(tab) }
        }
    }

    private func animateLens(collapseAfter: Bool = false, _ update: () -> Void) {
        guard let motion else {
            lensMotion = nil
            settling = false
            update()
            if collapseAfter { moreExpanded = false }
            return
        }

        let request = UUID()
        withAnimation(motion, completionCriteria: .logicallyComplete) {
            lensMotion = request
            settling = false
            update()
        } completion: {
            guard lensMotion == request else { return }
            if collapseAfter && moreExpanded {
                // Overflow selections settle on More when the upper row folds away.
                withAnimation(motion, completionCriteria: .logicallyComplete) {
                    moreExpanded = false
                } completion: {
                    settleLens(request)
                }
            } else {
                settleLens(request)
            }
        }
    }

    private func settleLens(_ request: UUID) {
        guard lensMotion == request else { return }
        guard usesLiquidGlass && !reduceMotion else {
            lensMotion = nil
            return
        }

        withAnimation(.easeOut(duration: 0.08), completionCriteria: .logicallyComplete) {
            settling = true
        } completion: {
            guard lensMotion == request else { return }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.87)) {
                settling = false
                lensMotion = nil
            }
        }
    }

    private func setExpanded(_ value: Bool) {
        guard moreExpanded != value else { return }
        if overflow.contains(selected) {
            animateLens { moreExpanded = value }
        } else {
            withAnimation(motion) {
                lensMotion = nil
                settling = false
                moreExpanded = value
            }
        }
    }

    private func symbol(for slot: Slot) -> String {
        switch slot {
        case .tab(let tab): tab.symbol
        case .more: "ellipsis"
        }
    }

    private func title(for slot: Slot) -> LocalizedStringKey {
        switch slot {
        case .tab(let tab): tab.title
        case .more: "More"
        }
    }

    private func color(for slot: Slot) -> Color {
        slot == selectedSlot ? (tint[selected] ?? .accentColor) : .primary
    }
}

private struct GlassTabLensPosition: Animatable {
    var center: CGPoint
    var lift: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(center.x, center.y), lift) }
        set {
            center = CGPoint(x: newValue.first.first, y: newValue.first.second)
            lift = newValue.second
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
        content.scaleEffect(x: 1 + 0.15 * focus, y: 1 + 0.09 * focus)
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
            return CGPoint(x: point.x + (right - left) * amount, y: point.y + (bottom - top) * amount)
        }

        var path = Path()
        var current = CGPoint.zero
        outline.forEach { element in
            switch element {
            case .move(to: let end):
                path.move(to: warp(end))
                current = end
            case .line(to: let end):
                // Subdivide the straight edges so a local bulge can travel along them.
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
