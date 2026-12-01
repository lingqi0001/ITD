import SwiftUI
import UIKit

/// Give the cards their own SwiftUI host so List doesn't use the entire grid row as the menu preview.
struct HomeCardGridHost<Content: View>: UIViewControllerRepresentable {
    let content: Content

    func makeUIViewController(context: Context) -> UnclippedCellHostingController<Content> {
        let controller = UnclippedCellHostingController(rootView: content)
        controller.safeAreaRegions = []
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: UnclippedCellHostingController<Content>, context: Context) {
        controller.rootView = content
        controller.attachToParentIfNeeded()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController controller: UnclippedCellHostingController<Content>, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return controller.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    static func dismantleUIViewController(_ controller: UnclippedCellHostingController<Content>, coordinator: ()) {
        if controller.parent != nil {
            controller.willMove(toParent: nil)
            controller.removeFromParent()
        }
    }
}

/// The grid sits in an inset-grouped List row with zero insets, so the row cell's own (larger)
/// corner mask was cutting the outer corners of the first/last cards, making their top corners
/// look rounder than the bottom ones. Turn that cell clipping off so every card keeps its 16pt radius.
/// Also attach this hosted controller to the enclosing view controller so UIContextMenuInteraction
/// inside the List cell has a valid presentation hierarchy.
final class UnclippedCellHostingController<Content: View>: UIHostingController<Content> {
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        attachToParentIfNeeded()
        var current = view.superview
        while let ancestor = current {
            ancestor.clipsToBounds = false
            ancestor.layer.cornerRadius = 0
            ancestor.layer.mask = nil
            if ancestor is UICollectionViewCell || ancestor is UITableViewCell { break }
            current = ancestor.superview
        }
    }

    func attachToParentIfNeeded(allowRetry: Bool = true) {
        var responder: UIResponder? = view.superview
        while let current = responder {
            if let host = current as? UIViewController, host !== self {
                if parent !== host {
                    if parent != nil {
                        willMove(toParent: nil)
                        removeFromParent()
                    }
                    host.addChild(self)
                    didMove(toParent: host)
                }
                return
            }
            responder = current.next
        }
        if allowRetry && parent == nil && view.superview != nil {
            DispatchQueue.main.async { [weak self] in
                self?.attachToParentIfNeeded(allowRetry: false)
            }
        }
    }
}

/// Matches SmartCardContent and smartCardGradientForColor on Android.
struct HomeCardGradient: View {
    let colors: [Color]
    var centerX: CGFloat = 0.28
    var selected = false
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        if isPixel {
            HomePixelCardSurface(colors: colors, selected: selected)
        } else {
            gradient
        }
    }

    private var gradient: some View {
        GeometryReader { geometry in
            RadialGradient(
                gradient: Gradient(stops: [
                    .init(color: colors[0], location: 0),
                    .init(color: colors[1], location: 0.42),
                    .init(color: colors[2], location: 1)
                ]),
                center: UnitPoint(x: centerX, y: 0.35),
                startRadius: 0,
                endRadius: max(geometry.size.width * 0.90, 0.001)
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct HomeCardPalette {
    let colors: [Color]
    let centerX: CGFloat

    static func forList(_ argb: UInt32) -> HomeCardPalette {
        let values: [UInt32]
        switch argb {
        case 0xFFFF3B30, 0xFFFF453A: values = [0xFFF59C9C, 0xFFEE8486, 0xFFE36C6E]
        case 0xFFFF9500, 0xFFFF9F0A: values = [0xFFF8D174, 0xFFF2BF5C, 0xFFE8AA44]
        case 0xFFFFCC00, 0xFFFFD60A: values = [0xFFFAE27C, 0xFFF4D45E, 0xFFEAC242]
        case 0xFF34C759, 0xFF30D158: values = [0xFF9FE3B3, 0xFF8CD8A1, 0xFF71C789]
        case 0xFF5AC8FA, 0xFF64D2FF: values = [0xFF9AE0FC, 0xFF82D2F7, 0xFF64C0EE]
        case 0xFF007AFF, 0xFF0A84FF: values = [0xFF7AC6FC, 0xFF65B6F2, 0xFF4E9FE7]
        case 0xFF5856D6, 0xFF5E5CE6: values = [0xFFA9A8EE, 0xFF9391E6, 0xFF7B79DB]
        case 0xFFFF2D55, 0xFFFF375F, 0xFFFF5C7C, 0xFFFF6482: values = [0xFFF193B4, 0xFFEB7EA3, 0xFFE1658C]
        case 0xFFAF52DE, 0xFFBF5AF2: values = [0xFFDEC1F2, 0xFFCE9FE9, 0xFFBD85DD]
        case 0xFFA2845E, 0xFFAC8E68: values = [0xFFD9C3A6, 0xFFCBB08E, 0xFFBA9B76]
        case 0xFF5E646A, 0xFF5B626A, 0xFF686E75: values = [0xFFA8B0B7, 0xFF969EA6, 0xFF818991]
        case 0xFFC69C8E, 0xFFD49B92, 0xFFE0A39A: values = [0xFFECC2BA, 0xFFE1AFA6, 0xFFD3998F]
        default:
            let source = UIColor(red: CGFloat((argb >> 16) & 255) / 255,
                                 green: CGFloat((argb >> 8) & 255) / 255,
                                 blue: CGFloat(argb & 255) / 255, alpha: 1)
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
            source.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
            func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
                min(max(value, low), high)
            }
            return HomeCardPalette(colors: [
                Color(hue: Double(hue), saturation: Double(clamp(saturation * 0.45, 0.06, 0.55)), brightness: Double(max(brightness, 0.95))),
                Color(hue: Double(hue), saturation: Double(clamp(saturation * 0.56, 0.08, 0.65)), brightness: Double(clamp(brightness * 0.94, 0.84, 0.93))),
                Color(hue: Double(hue), saturation: Double(clamp(saturation * 0.66, 0.10, 0.75)), brightness: Double(clamp(brightness * 0.87, 0.76, 0.88)))
            ], centerX: 0.28)
        }
        let assigned: [UInt32] = [0xFF9FE3B3, 0xFF8CD8A1, 0xFF71C789]
        return HomeCardPalette(colors: values.map { Color(argb: $0) }, centerX: values == assigned ? 0.25 : 0.28)
    }
}

/// Apple Reminders style smart list tile: colored icon top-left, count top-right, title below.
struct SmartListCard: View {
    let kind: SmartListKind
    let count: Int
    let action: () -> Void
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: isPixel ? 0 : 16, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Image(systemName: kind == .today ? "\(Calendar.current.component(.day, from: Date())).calendar" : kind.systemImage)
                        .font(.system(size: 25, weight: .semibold))
                        .frame(width: 28, height: 28)
                    Spacer(minLength: 4)
                    if kind.showsCount {
                        HomeCountLabel(count: count)
                    }
                }
                Spacer(minLength: 0)
                Text(LocalizedStringKey(kind.englishTitle))
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 80)
            .foregroundStyle(.white)
            .background { HomeCardGradient(colors: kind.cardColors) }
            .clipShape(cardShape)
            .contentShape(cardShape)
            .contentShape(.contextMenuPreview, cardShape)
        }
        .buttonStyle(HomeCardPressStyle(pixel: isPixel))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(LocalizedStringKey(kind.englishTitle)))
        .accessibilityValue(kind.showsCount ? Text(count, format: .number) : Text(verbatim: ""))
        .accessibilityAddTraits(.isButton)
    }
}

/// Colored circle with a white glyph. Today shows the current day number inside the calendar glyph.
struct SmartListIcon: View {
    let kind: SmartListKind

    var body: some View {
        ZStack {
            Circle().fill(kind.tint)
            if kind == .today {
                TimelineView(.everyMinute) { context in
                    ZStack {
                        Image(systemName: "calendar")
                            .font(.system(size: 16, weight: .semibold))
                        Text(verbatim: "\(Calendar.current.component(.day, from: context.date))")
                            .font(.system(size: 8, weight: .heavy, design: .rounded))
                            .offset(y: 2.5)
                    }
                }
            } else {
                Image(systemName: kind.systemImage)
                    .font(.system(size: 15, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
        .frame(width: 32, height: 32)
    }
}

#Preview {
    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
        ForEach(SmartListKind.allCases) { kind in
            SmartListCard(kind: kind, count: 3) {}
        }
    }
    .padding()
    .background(Color(.systemGroupedBackground))
}
