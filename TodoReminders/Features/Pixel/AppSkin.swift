import SwiftUI
import Observation

// App-wide skin (Android AppSkin.kt). iOS offers only Liquid glass and Pixel: Android's Frosted
// option exists there for performance, which iOS does not need. Choosing a pixel timer dial
// switches the app to Pixel; leaving it restores Liquid.

/// The look of the whole app (Android AppSkin). Raw values equal the Android enum names so backups stay compatible.
enum AppSkin: String, CaseIterable, Identifiable {
    case liquid = "Liquid"
    case pixel = "Pixel"

    var id: String { rawValue }

    /// Reads a stored or backed-up value. Android's "Frosted" (and older iOS installs that
    /// chose it) maps to Liquid, the only glass skin on iOS.
    init?(stored raw: String) {
        if raw == "Frosted" { self = .liquid } else { self.init(rawValue: raw) }
    }

    /// English name.
    var en: String {
        switch self {
        case .liquid: "Liquid Glass"
        case .pixel: "Pixel"
        }
    }

    /// Chinese name.
    var zh: String {
        switch self {
        case .liquid: "液态玻璃"
        case .pixel: "像素"
        }
    }

    /// Name in the requested language.
    func title(chinese: Bool) -> String { chinese ? zh : en }
}

extension TimerDialStyle {
    /// Pixel Alarm, Pixel Sport and Flush Timer (Android `TimerDialStyle.isPixel()`).
    var isPixel: Bool { self == .pixelAlarm || self == .pixelSport || self == .pixelToilet }
}

/// Holds and persists the current skin with the same semantics as Android AppSkinController
/// (`skin`, `last_glass`, `selectForDial`). Inject once at the root with `pixelSkinRoot(_:)`.
@Observable
final class AppSkinController {
    private enum Keys {
        static let skin = "todo_skin.skin"
        static let lastGlass = "todo_skin.last_glass"
        static let welcome = "todo_skin.welcome_complete"
        static let timerStyle = "timer.style"
    }

    /// The skin in effect now.
    private(set) var current: AppSkin

    @ObservationIgnored private let defaults: UserDefaults

    /// The controller the app root runs on (set by `pixelSkinRoot`), for code that cannot read the
    /// environment, such as toolbar content.
    fileprivate(set) static var live: AppSkinController?

    /// True while the Pixel skin is active (observable through `live`).
    static var isPixelNow: Bool { live?.current == .pixel }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let stored = defaults.string(forKey: Keys.skin), let skin = AppSkin(stored: stored) {
            current = skin
            if stored != skin.rawValue { defaults.set(skin.rawValue, forKey: Keys.skin) }
        } else {
            // Android: no stored skin -> Pixel when the saved timer dial is a pixel one, else Liquid.
            let dial = defaults.string(forKey: Keys.timerStyle).flatMap(TimerDialStyle.init(rawValue:))
            current = (dial?.isPixel ?? false) ? .pixel : .liquid
        }
    }

    /// Re-reads the stored skin after a backup restore wrote the preferences directly.
    func reload() {
        if let stored = defaults.string(forKey: Keys.skin), let skin = AppSkin(stored: stored) {
            current = skin
            if stored != skin.rawValue { defaults.set(skin.rawValue, forKey: Keys.skin) }
        }
    }

    /// Switches skin and remembers it; a glass skin is also remembered as the one to return to.
    func select(_ skin: AppSkin) {
        current = skin
        defaults.set(skin.rawValue, forKey: Keys.skin)
        if skin != .pixel { defaults.set(skin.rawValue, forKey: Keys.lastGlass) }
    }

    /// Call when the user picks a timer dial: a pixel dial switches to Pixel, any other dial restores the last glass skin.
    func selectForDial(_ style: TimerDialStyle) {
        if style.isPixel {
            select(.pixel)
        } else if current == .pixel {
            let last = defaults.string(forKey: Keys.lastGlass).flatMap { AppSkin(stored: $0) } ?? .liquid
            select(last)
        }
    }

    // MARK: Welcome screen state (Android SkinWelcomeScreen.kt)

    /// First launch only: nothing chosen yet, no timer skin saved, and not an install that predates this feature.
    static func shouldShowWelcome(defaults: UserDefaults = .standard) -> Bool {
        if defaults.bool(forKey: Keys.welcome) { return false }
        if defaults.object(forKey: Keys.skin) != nil { return false }
        if defaults.object(forKey: Keys.timerStyle) != nil { return false }
        // Do not interrupt an existing installation after an app update.
        if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
           let attrs = try? FileManager.default.attributesOfItem(atPath: docs.path),
           let created = attrs[.creationDate] as? Date,
           Date().timeIntervalSince(created) > 2 * 24 * 3600 {
            return false
        }
        return true
    }

    /// Records that the welcome screen was dealt with.
    static func markWelcomeComplete(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: Keys.welcome)
    }

    /// Skin suggested on the welcome screen.
    static var recommendedSkin: AppSkin { .liquid }
}

// MARK: - Environment

private struct AppSkinKey: EnvironmentKey {
    static var defaultValue: AppSkin { .liquid }
}

private struct AppSkinControllerKey: EnvironmentKey {
    static var defaultValue: AppSkinController? { nil }
}

extension EnvironmentValues {
    /// The current skin (cheap value; views re-render when it changes).
    var appSkin: AppSkin {
        get { self[AppSkinKey.self] }
        set { self[AppSkinKey.self] = newValue }
    }

    /// The controller, for views that change the skin. Nil outside the app root (previews).
    var appSkinController: AppSkinController? {
        get { self[AppSkinControllerKey.self] }
        set { self[AppSkinControllerKey.self] = newValue }
    }

    /// True when `appSkin == .pixel`.
    var isPixel: Bool { appSkin == .pixel }
}

// MARK: - Root injection

/// Injects `\.appSkin`, `\.appSkinController` and `\.pixelPalette`, and shows the first-run skin welcome.
private struct PixelSkinRootModifier: ViewModifier {
    let controller: AppSkinController
    @AppStorage("timer.palette") private var paletteId = ""
    @State private var checkedWelcome = false
    @State private var showWelcome = false

    func body(content: Content) -> some View {
        if AppSkinController.live !== controller { AppSkinController.live = controller }
        return content
            .environment(\.appSkin, controller.current)
            .environment(\.appSkinController, controller)
            .environment(\.pixelPalette, TimerPalettes.palette(id: paletteId.isEmpty ? nil : paletteId))
            .task {
                guard !checkedWelcome else { return }
                checkedWelcome = true
                if AppSkinController.shouldShowWelcome() { showWelcome = true }
            }
            .fullScreenCover(isPresented: $showWelcome) {
                FirstRunFlow { picked in
                    controller.select(picked)
                    AppSkinController.markWelcomeComplete()
                } onFinish: {
                    showWelcome = false
                }
                .interactiveDismissDisabled()
                .appStores()
            }
    }
}

extension View {
    /// Apply once to the root view: provides the skin, the pixel palette and the first-run welcome.
    func pixelSkinRoot(_ controller: AppSkinController) -> some View {
        modifier(PixelSkinRootModifier(controller: controller))
    }
}
