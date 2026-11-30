import SwiftUI

/// Sheet opened from the timer's skin button: dial face, palette and glow (Android TimerSkinSheet).
@MainActor
struct TimerSkinSheet: View {
    @EnvironmentObject private var store: TimerStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appSkinController) private var appSkinController
    /// The faces only read the model while setting a time; previews never do.
    @State private var previewModel = TimerDialModel(initialSeconds: 25 * 60)

    var body: some View {
        let dark = colorScheme == .dark
        let cardColor = dark ? Color(argb: 0xFF1C1C1E) : Color(argb: 0xFFFFFFFF)
        let palette = TimerPalettes.palette(id: store.paletteId)
        let isCustom = TimerPalettes.isCustom(store.paletteId)
        let customChip = TimerPalettes.palette(id: isCustom ? store.paletteId : store.customPaletteId)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    TimerSectionLabel(text: "DIAL", plain: String(localized: "DIAL"))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                        ForEach(TimerDialStyle.allCases) { s in
                            StyleCard(style: s, palette: palette, selected: s == store.style, cardColor: cardColor,
                                      dark: dark, model: previewModel) {
                                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { store.style = s }
                                appSkinController?.selectForDial(s)
                                TimerHaptics.tick(false)
                            }
                        }
                    }
                    TimerSectionLabel(text: "COLOUR", plain: String(localized: "COLOUR")).padding(.top, 16)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 14) {
                        ForEach(TimerPalettes.all) { p in
                            PaletteChip(palette: p, label: p.displayName, selected: p.id == store.paletteId) {
                                store.paletteId = p.id
                            }
                        }
                        PaletteChip(palette: customChip, label: String(localized: "Custom"), selected: isCustom) {
                            store.paletteId = customChip.id
                            store.customPaletteId = customChip.id
                        }
                    }
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(cardColor))
                    if isCustom {
                        VStack(spacing: 0) {
                            ColorPicker("Face Colour", selection: customBinding(face: true), supportsOpacity: false)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                            Divider().padding(.leading, 16)
                            ColorPicker("Accent Colour", selection: customBinding(face: false), supportsOpacity: false)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                        }
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardColor))
                        .padding(.top, 12)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    if store.style == .classic {
                        Toggle("Animated Glow", isOn: $store.glowAnimated)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardColor))
                            .padding(.top, 24)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .animation(.easeInOut(duration: 0.25), value: isCustom)
                .animation(.easeInOut(duration: 0.25), value: store.style)
            }
            .timerPixelSurface()
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Skin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func sectionLabel(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.leading, 16)
    }

    /// Face or accent of the custom pairing; editing applies it immediately.
    private func customBinding(face: Bool) -> Binding<Color> {
        Binding(
            get: {
                let c = TimerPalettes.parseCustom(store.paletteId)
                    ?? (face: TimerPalettes.defaultCustomFace, accent: TimerPalettes.defaultCustomAccent)
                return Color(argb: face ? c.face : c.accent)
            },
            set: { newColor in
                let c = TimerPalettes.parseCustom(store.paletteId)
                    ?? (face: TimerPalettes.defaultCustomFace, accent: TimerPalettes.defaultCustomAccent)
                let argb = TimerPalettes.argb(of: newColor)
                let id = face ? TimerPalettes.customId(face: argb, accent: c.accent)
                              : TimerPalettes.customId(face: c.face, accent: argb)
                store.customPaletteId = id
                store.paletteId = id
            }
        )
    }
}

/// One dial card with a live, small preview of that face drawn in the current palette.
private struct StyleCard: View {
    let style: TimerDialStyle
    let palette: TimerPalette
    let selected: Bool
    let cardColor: Color
    let dark: Bool
    let model: TimerDialModel
    let action: () -> Void

    var body: some View {
        let ctx = TimerFaceContext(
            dialSize: 76, availableWidth: 96, phase: .paused, progress: 150.0 / 360.0, runGeneration: 0,
            restartedFromDone: false, remainingMs: 625_000, configuredSeconds: 1500, animated: false,
            seconds: 625, palette: palette, pageColor: cardColor, dark: dark
        )
        Button(action: action) {
            VStack(spacing: 8) {
                TimerFaceView(style: style, ctx: ctx, model: model)
                    .frame(width: 96, height: 92)
                    .clipped()
                    .allowsHitTesting(false)
                Text(style.title)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 4)
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .modifier(TimerCardSurface(selected: selected, accent: palette.accent, cardColor: cardColor, radius: 22))
            .scaleEffect(selected ? 1 : 0.97)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Little 2.5D swatch: lit face, accent crescent along the lower-right edge, selection ring (Android PaletteChip).
private struct PaletteChip: View {
    let palette: TimerPalette
    let label: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let p = palette
        let sel: Double = selected ? 1 : 0
        Button(action: action) {
            VStack(spacing: 6) {
                Canvas { gc, size in
                    let r = min(size.width, size.height) / 2
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    func circle(_ rad: CGFloat) -> Path {
                        Path(ellipseIn: CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2))
                    }
                    if sel > 0 {
                        gc.stroke(circle(r - 1), with: .color(Color.primary.opacity(0.9 * sel)), lineWidth: 2)
                    }
                    let inner = r - 5
                    let faceCol = (p.solid ? p.disc : nil) ?? Color(argb: 0xFFDCE6F7)
                    gc.fill(circle(inner), with: .linearGradient(
                        Gradient(colors: [Color.lerp(faceCol, .white, 0.25), faceCol, Color.lerp(faceCol, .black, 0.18)]),
                        startPoint: CGPoint(x: c.x - inner, y: c.y - inner), endPoint: CGPoint(x: c.x + inner, y: c.y + inner)))
                    var arc = Path()
                    arc.addArc(center: c, radius: inner * 0.78, startAngle: .degrees(-20), endAngle: .degrees(130), clockwise: false)
                    gc.stroke(arc, with: .color(p.accent), style: StrokeStyle(lineWidth: inner * 0.22, lineCap: .round))
                    gc.stroke(circle(inner), with: .color(Color.black.opacity(0.10)), lineWidth: 0.8)
                }
                .frame(width: 48, height: 48)
                .scaleEffect(0.92 + 0.08 * sel)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

#Preview("Skin") {
    Text("Timer")
        .sheet(isPresented: .constant(true)) {
            TimerSkinSheet().environmentObject(TimerStore())
        }
}
