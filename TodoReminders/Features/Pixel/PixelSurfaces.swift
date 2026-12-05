import SwiftUI

struct PixelZoomSource<ID: Hashable>: ViewModifier {
    let id: ID
    let namespace: Namespace.ID
    let cornerRadius: CGFloat
    @Environment(\.isPixel) private var isPixel
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.matchedTransitionSource(id: id, in: namespace) { source in
                // This configuration is not a View. Keep its supported RoundedRectangle
                // API, with a zero radius in the pixel skin.
                source.clipShape(RoundedRectangle(cornerRadius: isPixel ? 0 : cornerRadius, style: .continuous))
            }
        } else { content }
    }
}

/// Form's native inset-grouped clipping rounds even a square custom row background.
/// Pixel forms use a native grouped List with rectangular groups; the non-pixel branch
/// remains a Form. Row content, bindings, keyboard handling and move operations stay native.
struct AppForm<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.isPixel) private var isPixel
    var body: some View {
        if isPixel {
            List(content: content)
                .listStyle(.grouped)
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .scrollContentBackground(.hidden)
                .listSectionSeparator(.hidden)
        } else { Form(content: content) }
    }
}

private struct AppGroupedListStyle: ViewModifier {
    @Environment(\.isPixel) private var isPixel
    @ViewBuilder func body(content: Content) -> some View {
        if isPixel {
            content.listStyle(.grouped)
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .listSectionSeparator(.hidden)
        } else { content.listStyle(.insetGrouped) }
    }
}

private struct PixelAwareClip<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.isPixel) private var isPixel
    @ViewBuilder func body(content: Content) -> some View {
        if isPixel { content.clipShape(Rectangle()).contentShape(Rectangle()) }
        else { content.clipShape(shape) }
    }
}

private struct PixelShapeFill<S: Shape, Fill: ShapeStyle>: View {
    let shape: S
    let fill: Fill
    let style: FillStyle
    @Environment(\.isPixel) private var isPixel
    var body: some View {
        if isPixel { Rectangle().fill(fill, style: style) }
        else { shape.fill(fill, style: style) }
    }
}

private struct PixelShapeStroke<S: InsettableShape, Stroke: ShapeStyle>: View {
    let shape: S
    let stroke: Stroke
    let lineWidth: CGFloat
    @Environment(\.isPixel) private var isPixel
    var body: some View {
        if isPixel { Rectangle().strokeBorder(stroke, lineWidth: lineWidth) }
        else { shape.strokeBorder(stroke, lineWidth: lineWidth) }
    }
}

private struct PixelAwareBackground<S: Shape, Fill: ShapeStyle>: ViewModifier {
    let shape: S
    let fill: Fill
    @Environment(\.isPixel) private var isPixel
    @ViewBuilder func body(content: Content) -> some View {
        if isPixel { content.background(fill, in: Rectangle()) }
        else { content.background(fill, in: shape) }
    }
}

extension View {
    func appGroupedListStyle() -> some View { modifier(AppGroupedListStyle()) }
    func pixelAwareClip<S: Shape>(_ shape: S) -> some View { modifier(PixelAwareClip(shape: shape)) }
    func pixelAwareBackground<S: Shape, Fill: ShapeStyle>(_ fill: Fill, in shape: S) -> some View {
        modifier(PixelAwareBackground(shape: shape, fill: fill))
    }
}
extension Shape {
    func pixelFill<Fill: ShapeStyle>(_ fill: Fill, style: FillStyle = FillStyle()) -> some View {
        PixelShapeFill(shape: self, fill: fill, style: style)
    }
}
extension InsettableShape {
    func pixelStrokeBorder<Stroke: ShapeStyle>(_ stroke: Stroke, lineWidth: CGFloat = 1) -> some View {
        PixelShapeStroke(shape: self, stroke: stroke, lineWidth: lineWidth)
    }
}
