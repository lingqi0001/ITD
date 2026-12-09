import SwiftUI

/// How app-drawn Liquid Glass renders on a Mac. iPhone and iPad always get interactive Liquid Glass.
///
/// TEMPORARY comparison switch (Settings > Appearance, Mac only): the Mac build lagged badly in the glass
/// skin and was smooth in the pixel skin, so the Mac can draw the pre-iOS 26 frosted material instead.
/// Remove the switch once one style is chosen.
enum MacGlass {
    static let storageKey = "mac.glassStyle"
    static let liquid = "liquid"
    static let frosted = "frosted"

    static var isMac: Bool {
        ProcessInfo.processInfo.isMacCatalystApp || ProcessInfo.processInfo.isiOSAppOnMac
    }

    /// Whether Liquid Glass is drawn for the stored style (always on iPhone and iPad).
    static func usesLiquid(_ style: String) -> Bool {
        !isMac || style != frosted
    }

    /// Interactive glass follows the pointer, so on a Mac it re-renders on every mouse move.
    static var interactive: Bool { !isMac }

    /// TEMPORARY test switch (Settings > Diagnostics, Mac only, off by default): lays out the Timer page's
    /// trailing toolbar strip at its full content width. On the Mac only its first button (the palette)
    /// showed; this checks whether the title bar was squeezing it. Off keeps the original layout.
    static let timerToolbarFitKey = "mac.timerToolbarFit"
}
