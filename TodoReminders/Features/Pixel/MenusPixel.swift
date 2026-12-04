import SwiftUI

// Menus / sheets / pickers / settings pages in the Pixel skin.
// Android styles these through the shared glasmio pixel menu/controls (page = track colour, panels raised, accent
// blocks, bitmap titles). SwiftUI Form/List rows cannot be redrawn cell by cell, so the pixel treatment here is:
// track-coloured page, bitmap nav title, pixel toggles, accent tint, square presentation, monospaced body font.

private struct MenusPixelPageModifier: ViewModifier {
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    var title: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPixel {
            content
                .scrollContentBackground(.hidden)
                .background(px.track.ignoresSafeArea())
                .tint(px.accent)
                .fontDesign(.monospaced)
                .toggleStyle(.pixel)
                .listRowSeparatorTint(px.inkDim.opacity(0.5))
                .toolbarBackground(px.track, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .presentationBackground(px.track)
                .presentationCornerRadius(0)
                .toolbar {
                    if let title {
                        ToolbarItem(placement: .principal) {
                            PixelChromeText(title, color: px.ink, rows: 12, cell: 2, fit: true)
                        }
                        .pixelHidesGlass()
                    }
                }
        } else {
            content
        }
    }
}

extension View {
    /// Pixel styling for a Form / List page or sheet. No-op in the other skins. Pass the nav title to get the bitmap title.
    func menusPixelPage(title: LocalizedStringResource? = nil) -> some View {
        modifier(MenusPixelPageModifier(title: title.map { String(localized: $0) }))
    }
}

/// Segmented picker that becomes the pixel segmented control in the Pixel skin and the system segmented picker otherwise.
struct MenusSegmentedPicker<ID: Hashable>: View {
    @Environment(\.isPixel) private var isPixel
    var segments: [(id: ID, title: LocalizedStringResource)]
    @Binding var selection: ID

    var body: some View {
        if isPixel {
            PixelSegmentedControl(segments.map { PixelSegment($0.id, String(localized: $0.title)) }, selection: $selection, height: 40)
        } else {
            Picker("", selection: $selection) {
                ForEach(segments.indices, id: \.self) { i in
                    Text(segments[i].title).tag(segments[i].id)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }
}
