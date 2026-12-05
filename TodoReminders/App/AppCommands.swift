import SwiftUI

/// Connects the menu bar (Mac) and the keyboard-shortcut list (iPad with a keyboard) to the window's
/// tab chrome. The root view attaches itself on appear; menu items do nothing until it has.
@MainActor
final class AppCommandCenter: ObservableObject {
    static let shared = AppCommandCenter()

    /// Visible tabs in their user-chosen order (Go menu, ⌘1…⌘9).
    @Published var tabs: [AppTab] = []
    @Published var sidebarShown = false
    private weak var chrome: AppChrome?
    private var openUtility: ((AppUtility) -> Void)?

    private init() {}

    func attach(chrome: AppChrome, openUtility: @escaping (AppUtility) -> Void) {
        self.chrome = chrome
        self.openUtility = openUtility
        sidebarShown = chrome.sidebarExpanded
    }

    /// Same as the page's own "+" button: new reminder, event, countdown, timer… for the current tab.
    func newItem() {
        guard let chrome, let action = chrome.addAction(for: chrome.tab) else { return }
        action.perform()
    }

    func show(_ tab: AppTab) {
        chrome?.select(tab)
    }

    func toggleSidebar() {
        guard let chrome else { return }
        withAnimation(.snappy) { chrome.sidebarExpanded.toggle() }
    }

    func open(_ utility: AppUtility) {
        openUtility?(utility)
    }
}

/// Menu bar items and their shortcuts. Standard Mac keys: ⌘N new, ⌘, settings, ⌃⌘S sidebar,
/// ⌘1…⌘9 tabs (Go menu, in the user's tab order).
///
/// Rule: a shortcut the system already gives a standard command (⌘N New Window, ⌘, Settings,
/// ⌃⌘S Show Sidebar…) must live in a `CommandGroup(replacing:)` of that command's placement, never
/// `before:`/`after:` or a custom menu. UIKit aborts the whole main-menu rebuild when two items share
/// a shortcut, which crashes the app on the next key press (iPad, TestFlight 1.0.1 (14)).
struct AppCommands: Commands {
    @ObservedObject var center: AppCommandCenter

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New") { center.newItem() }
                .keyboardShortcut("n")
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { center.open(.settings) }
                .keyboardShortcut(",")
            Button("Sync") { center.open(.sync) }
        }
        // Replace (not insert before) the system sidebar group: when a split-view sidebar is on screen,
        // iPadOS adds its own "Show/Hide Sidebar" there, and two such items make the main-menu rebuild
        // abort with a duplicate-element assertion (crash on the next key press, TestFlight 1.0.1 (14)).
        CommandGroup(replacing: .sidebar) {
            Button(center.sidebarShown ? "Hide Sidebar" : "Show Sidebar") { center.toggleSidebar() }
                .keyboardShortcut("s", modifiers: [.command, .control])
        }
        CommandMenu("Go") {
            ForEach(Array(center.tabs.prefix(9).enumerated()), id: \.element) { index, tab in
                Button(tab.title) { center.show(tab) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
        }
    }
}
