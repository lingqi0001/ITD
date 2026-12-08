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

/// Smart list tile: glyph, count and title, laid out for the card's footprint on the home grid.
struct SmartListCard: View {
    let kind: SmartListKind
    let count: Int
    var size: HomeCardSize = .default
    var previews: [HomeCardPreview] = []
    let action: () -> Void
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        Button(action: action) {
            SmartListCardFace(kind: kind, count: count, size: size, previews: previews)
        }
        .buttonStyle(HomeCardPressStyle(pixel: isPixel))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(LocalizedStringKey(kind.englishTitle)))
        .accessibilityValue(kind.showsCount ? Text(count, format: .number) : Text(verbatim: ""))
        .accessibilityAddTraits(.isButton)
    }
}

/// The card's visuals without a button, for the home grid where tap / long-press / drag are composed by hand.
struct SmartListCardFace: View {
    let kind: SmartListKind
    let count: Int
    var size: HomeCardSize = .default
    var previews: [HomeCardPreview] = []
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: isPixel ? 0 : 16, style: .continuous)
        HomeCardBody(
            title: Text(LocalizedStringKey(kind.englishTitle)),
            count: kind.showsCount ? count : nil,
            size: size,
            previews: previews
        ) {
            SmartListGlyph(kind: kind).frame(width: 28, height: 28)
        }
        .background { HomeCardGradient(colors: kind.cardColors) }
        .clipShape(cardShape)
        .contentShape(cardShape)
        .contentShape(.contextMenuPreview, cardShape)
    }
}

/// Colored circle with the white smart list glyph.
struct SmartListIcon: View {
    let kind: SmartListKind

    var body: some View {
        ZStack {
            Circle().fill(kind.tint)
            SmartListGlyph(kind: kind)
                .frame(width: 19, height: 19)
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
