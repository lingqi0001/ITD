import SwiftUI
import UIKit

private struct PixelMenuContentHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct PixelMenuOverlay: View {
    @ObservedObject var presenter: PixelMenuPresenter
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appSkinController) private var skin
    @PixelTheme private var px
    @State private var contentHeight: CGFloat = 100
    @AccessibilityFocusState private var menuFocused: Bool

    var body: some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let viewport = CGRect(x: insets.leading, y: insets.top,
                                  width: max(1, geometry.size.width - insets.leading - insets.trailing),
                                  height: max(1, geometry.size.height - insets.top - insets.bottom))
            let placement = PixelMenuPlacement.resolve(viewport: viewport,
                                                       source: presenter.anchor(in: viewport),
                                                       contentHeight: contentHeight + 16)
            ZStack(alignment: .topLeading) {
                // A real hit-testable backdrop consumes the dismissal tap instead of forwarding it
                // to a task underneath. It does not participate in the menu content's button style.
                Color.black.opacity(0.06)
                    .contentShape(Rectangle())
                    .onTapGesture { presenter.back() }
                    .accessibilityHidden(true)
                if let page = presenter.pages.last {
                    ZStack(alignment: .topLeading) {
                        PixelMenuAnimatedSurface(progress: presenter.progress, pivotX: placement.pivotX,
                                                 opensAbove: placement.opensAbove, reducedMotion: presenter.reducedMotion)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                if let heading = page.heading {
                                    Button { presenter.back() } label: {
                                        HStack(spacing: 12) {
                                            PixelSymbol("chevron.left", color: px.ink, rows: 8, cell: 1.5)
                                            heading.frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                    }
                                    .buttonStyle(PixelMenuRowStyle())
                                    .accessibilityHint(Text("Back"))
                                    PixelDottedRule(color: px.inkDim.opacity(0.7)).padding(.vertical, 6)
                                }
                                page.content
                                    .buttonStyle(PixelMenuActionStyle(presenter: presenter))
                                    .toggleStyle(PixelMenuToggleStyle(presenter: presenter))
                                    .labelStyle(PixelMenuLabelStyle())
                                    .font(.body)
                                    .foregroundStyle(px.ink)
                                    .tint(px.accent)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .background {
                                GeometryReader { content in
                                    Color.clear.preference(key: PixelMenuContentHeight.self, value: content.size.height)
                                        .onAppear {
                                            let height = content.size.height
                                            DispatchQueue.main.async {
                                                if height <= 0 { presenter.cancel() }
                                                else {
                                                    contentHeight = height
                                                    presenter.measured()
                                                }
                                            }
                                        }
                                }
                            }
                        }
                        .id(page.id)
                        .scrollBounceBehavior(.basedOnSize)
                        .padding(8)
                        .mask(PixelMenuRevealMask(progress: presenter.progress, pivotX: placement.pivotX,
                                                  opensAbove: placement.opensAbove, reducedMotion: presenter.reducedMotion))
                        .allowsHitTesting(presenter.acceptsInput)
                        .accessibilityHidden(!presenter.acceptsInput)
                    }
                    .frame(width: placement.frame.width, height: placement.frame.height)
                    .position(x: placement.frame.midX, y: placement.frame.midY)
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                    .accessibilityFocused($menuFocused)
                    .accessibilityAction(.escape) { presenter.back() }
                }
            }
            .onPreferenceChange(PixelMenuContentHeight.self) { height in
                guard height > 0 else { return }
                if presenter.pages.count > 1 && presenter.acceptsInput {
                    withAnimation(presenter.reducedMotion ? nil : .linear(duration: PixelMenuMotion.submenuDuration)) {
                        contentHeight = height
                    }
                } else { contentHeight = height }
                presenter.measured()
            }
        }
        .ignoresSafeArea()
        .onChange(of: presenter.acceptsInput) { _, ready in if ready { menuFocused = true } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { presenter.cancel() } }
        .onChange(of: skin?.current) { _, value in if value != .pixel { presenter.cancel() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in presenter.cancel() }
    }
}

private func pixelMenuRevealRect(size: CGSize, progress: Double, pivotX: CGFloat, opensAbove: Bool,
                                 reducedMotion: Bool, cell: CGFloat) -> CGRect {
    guard progress > 0 else { return .zero }
    let frame = PixelMenuMotion.reveal(progress, reducedMotion: reducedMotion)
    let width = min(size.width, max(cell * 6, floor(size.width * frame.width / cell) * cell))
    let height = min(size.height, max(cell * 4, floor(size.height * frame.height / cell) * cell))
    let x = floor((size.width - width) * pivotX / cell) * cell
    let y = opensAbove ? size.height - height - frame.dip * cell : frame.dip * cell
    return CGRect(x: x, y: y, width: width, height: height)
}

private struct PixelMenuAnimatedSurface: View, Animatable {
    var progress: Double
    let pivotX: CGFloat
    let opensAbove: Bool
    let reducedMotion: Bool
    @PixelTheme private var px
    @PixelCell(2) private var u
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let colors = px, cell = u, progress = progress
        Canvas { context, size in
            let rect = pixelMenuRevealRect(size: size, progress: progress, pivotX: pivotX,
                                           opensAbove: opensAbove, reducedMotion: reducedMotion, cell: cell)
            guard !rect.isEmpty else { return }
            let w = Int(rect.width / cell), h = Int(rect.height / cell) - 1
            context.pixelCells(cell, x0: rect.minX, y0: rect.minY, x: 1, y: 2, w: w - 1, h: h - 1,
                               color: colors.shadow.opacity(0.35))
            context.drawPixelPanel(u: cell, x0: rect.minX, y0: rect.minY, w: w, h: h,
                                   fill: colors.panel, hi: colors.panelHi, shade: colors.panelShade, outline: colors.outline)
        }
        .allowsHitTesting(false)
    }
}

private struct PixelMenuRevealMask: Shape {
    var progress: Double
    var pivotX: CGFloat
    var opensAbove: Bool
    var reducedMotion: Bool
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let reveal = pixelMenuRevealRect(size: rect.size, progress: progress, pivotX: pivotX,
                                         opensAbove: opensAbove, reducedMotion: reducedMotion, cell: 2)
        guard !reveal.isEmpty else { return Path() }
        return Path(reveal.insetBy(dx: 2, dy: 2))
    }
}

struct PixelMenuLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.icon.frame(width: 22)
            configuration.title.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Public SwiftUI button configuration forwards the original action; no view reflection or
/// duplicate business closures are needed when rendering existing menu content as ordinary views.
struct PixelMenuActionStyle: PrimitiveButtonStyle {
    let presenter: PixelMenuPresenter
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role) { presenter.perform { configuration.trigger() } } label: {
            configuration.label
        }
        .buttonStyle(PixelMenuRowStyle(role: configuration.role))
    }
}

/// Submenu navigation and native sharing already manage their lifetime. This overrides the
/// inherited action interceptor while keeping Button's native accessibility and cancellation.
struct PixelMenuDirectStyle: PrimitiveButtonStyle {
    var role: ButtonRole? = nil
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(PixelMenuRowStyle(role: role ?? configuration.role))
    }
}

struct PixelMenuRowStyle: ButtonStyle {
    var role: ButtonRole? = nil
    func makeBody(configuration: Configuration) -> some View {
        PixelMenuRowBody(configuration: configuration, role: role)
    }
}

private struct PixelMenuRowBody: View {
    let configuration: ButtonStyleConfiguration
    let role: ButtonRole?
    @Environment(\.isEnabled) private var enabled
    @PixelTheme private var px
    @PixelCell(2) private var u
    var body: some View {
        let pressed = enabled && configuration.isPressed
        let ink = role == .destructive ? Color.red : (pressed ? px.onAccent : px.ink)
        configuration.label
        .labelStyle(PixelMenuLabelStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .offset(x: pressed ? u : 0)
        .foregroundStyle(ink)
        .environment(\.pixelForeground, ink)
        .background {
            if pressed { PixelPanelBackground(style: .accent, shadow: false) }
        }
        .overlay(alignment: .leading) {
            if pressed {
                PixelIcon(grid: ["#...", "##..", "###.", "##..", "#..."], color: px.onAccent, cell: 1)
                    .padding(.leading, 3).allowsHitTesting(false)
            }
        }
        .opacity(enabled ? 1 : 0.45)
        .contentShape(Rectangle())
        .transaction { $0.animation = nil }
    }
}

struct PixelMenuToggleStyle: ToggleStyle {
    let presenter: PixelMenuPresenter
    func makeBody(configuration: Configuration) -> some View {
        Button {
            presenter.perform { configuration.isOn.toggle() }
        } label: {
            HStack {
                configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                PixelCheckBox(isOn: configuration.isOn)
            }
        }
        .buttonStyle(PixelMenuDirectStyle())
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? Text("On") : Text("Off"))
    }
}
