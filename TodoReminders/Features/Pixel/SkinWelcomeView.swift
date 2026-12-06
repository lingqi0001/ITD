import SwiftUI

// Skin picker (Android SkinWelcomeScreen.kt): shown on first launch and from Settings > Skin.

/// Full-screen "Choose your look" picker with a live navigation preview per skin.
struct SkinWelcomeView: View {
    var initial: AppSkin? = nil
    var onContinue: (AppSkin) -> Void

    @State private var selected: AppSkin
    @AppStorage(AppLanguage.storageKey) private var language = "system"
    @Environment(\.colorScheme) private var scheme

    init(initial: AppSkin? = nil, onContinue: @escaping (AppSkin) -> Void) {
        self.initial = initial
        self.onContinue = onContinue
        _selected = State(initialValue: initial ?? AppSkinController.recommendedSkin)
    }

    var body: some View {
        let dark = scheme == .dark
        let background = dark ? Color(argb: 0xFF14151B) : Color(argb: 0xFFF5F5FA)
        let card = dark ? Color(argb: 0xFF22242E) : Color.white
        let foreground = dark ? Color(argb: 0xFFF5F5FA) : Color(argb: 0xFF20212A)
        let secondary = dark ? Color(argb: 0xFFB7B9C8) : Color(argb: 0xFF686B7A)
        let accent = Color(argb: 0xFF7463E8)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("SkinWelcome.Title")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(foreground)
                    Spacer(minLength: 12)
                    languageMenu(foreground: foreground)
                }
                Text("SkinWelcome.SettingsHint")
                    .font(.system(size: 15))
                    .foregroundStyle(secondary)
                    .padding(.bottom, 12)
                ForEach(AppSkin.allCases) { skin in
                    skinCard(skin, card: card, foreground: foreground, secondary: secondary, accent: accent, dark: dark)
                }
                Button {
                    onContinue(selected)
                } label: {
                    Text("Continue")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(ChronoBrand.cream)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .modifier(ChronoProminentButtonStyle())
                .padding(.top, 4)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 28)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(background.ignoresSafeArea())
    }

    /// Same options as Settings > Language; the page switches at once.
    private func languageMenu(foreground: Color) -> some View {
        Menu {
            Picker(selection: $language) {
                Text("System").tag("system")
                ForEach(AppLanguage.available, id: \.self) { code in
                    Text(verbatim: AppLanguage.displayName(code)).tag(code)
                }
            } label: {
                EmptyView()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "translate")
                if AppLanguage.normalized(language) == "system" {
                    Text("System")
                } else {
                    Text(verbatim: AppLanguage.displayName(AppLanguage.normalized(language)))
                }
            }
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(foreground)
        }
    }

    private func description(_ skin: AppSkin) -> LocalizedStringKey {
        switch skin {
        case .liquid:
            return "SkinWelcome.LiquidDescription"
        case .pixel:
            return "SkinWelcome.PixelDescription"
        }
    }

    private func skinCard(_ skin: AppSkin, card: Color, foreground: Color, secondary: Color, accent: Color, dark: Bool) -> some View {
        let active = selected == skin
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Button {
            selected = skin
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(skin.title)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(foreground)
                            if skin == AppSkinController.recommendedSkin {
                                Text("SkinWelcome.Suggested")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(accent)
                            }
                        }
                        Text(description(skin))
                            .font(.system(size: 13))
                            .foregroundStyle(secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    ZStack {
                        Circle().strokeBorder(active ? accent : secondary.opacity(0.5), lineWidth: 2)
                        if active { Circle().fill(accent).padding(5) }
                    }
                    .frame(width: 22, height: 22)
                }
                SkinNavigationPreview(skin: skin)
            }
            .padding(18)
            .background(shape.fill(card))
            .overlay(shape.strokeBorder(active ? accent : foreground.opacity(0.08), lineWidth: active ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isSelected, .isButton] : .isButton)
    }
}

/// A two-tab navigation bar drawn in the given skin, so the cards show what each look feels like.
private struct SkinNavigationPreview: View {
    let skin: AppSkin
    @State private var tab = "reminders"

    var body: some View {
        let items = [
            PixelNavItem(id: "reminders", title: "Reminders", symbol: "checklist"),
            PixelNavItem(id: "calendar", title: "Calendar", symbol: "calendar"),
        ]
        Group {
            if skin == .pixel {
                PixelNavBar(items: items, selection: tab) { tab = $0 }
                    .environment(\.pixelPalette, TimerPalettes.palette(id: "black_orange"))
            } else {
                GlassPreviewBar(items: items, selection: $tab)
            }
        }
        .frame(maxWidth: .infinity)
        .allowsHitTesting(true)
    }
}

private struct GlassPreviewBar: View {
    let items: [PixelNavItem<String>]
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                let on = selection == item.id
                Button {
                    withAnimation(.snappy) { selection = item.id }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 19, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(on ? Color.accentColor : Color.primary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background {
                        if on { Capsule().pixelFill(Color.primary.opacity(0.09)).padding(.horizontal, 3) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .pixelAwareBackground(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .pixelStrokeBorder(Color.white.opacity(0.35), lineWidth: 1)
        }
    }
}

/// Settings row that shows the current skin and opens the skin picker full screen (Android Settings > Skin).
struct SkinSettingsRow: View {
    @Environment(\.appSkinController) private var controller
    @State private var presenting = false

    var body: some View {
        if let controller {
            Button {
                presenting = true
            } label: {
                HStack {
                    Label("Skin", systemImage: "paintpalette")
                    Spacer()
                    Text(controller.current.title)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fullScreenCover(isPresented: $presenting) {
                SkinWelcomeView(initial: controller.current) { picked in
                    controller.select(picked)
                    presenting = false
                }
                .appStores()
            }
        }
    }
}
