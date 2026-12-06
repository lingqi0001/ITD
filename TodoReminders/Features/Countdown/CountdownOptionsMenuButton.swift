import SwiftUI
import UIKit

/// The Countdown "…" toolbar menu in the glass skin, as a native UIKit menu.
///
/// A SwiftUI `Menu` is rebuilt (and closed by the system) whenever its content changes, so switching a
/// reminder list or calendar always closed it. This UIKit menu is never replaced while it is open: the
/// source rows are `keepsMenuPresented`, and choosing one only updates the visible checkmarks in place. The menu still closes the system way (tap outside, or
/// collapse the submenu). The pixel skin keeps its own menu.
struct CountdownOptionsMenuButton: UIViewRepresentable {
    let store: CountdownStore
    let reminderStore: ReminderStore
    let calendarStore: CalendarStore
    let canEdit: Bool
    let importBirthdays: () -> Void
    let editCountdowns: () -> Void
    let openUtility: (AppUtility) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "ellipsis")
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .body, scale: .large)
        config.baseForegroundColor = .label
        let button = MenuButton(configuration: config)
        button.accessibilityLabel = String(localized: "Countdown Options")
        button.showsMenuAsPrimaryAction = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .vertical)
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.button = button
        // Once the menu has closed, bring it up to date for the next opening.
        button.onMenuClosed = { [weak coordinator] in coordinator?.rebuild() }
        coordinator.rebuild()
        return button
    }

    /// While the menu is open it is never replaced (that would close it); the source rows update their
    /// checkmarks in place instead.
    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.parent = self
        context.coordinator.rebuild()
    }

    /// Knows whether its menu is on screen.
    final class MenuButton: UIButton {
        private(set) var isMenuOpen = false
        var onMenuClosed: (() -> Void)?

        override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                             willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                             animator: (any UIContextMenuInteractionAnimating)?) {
            super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
            isMenuOpen = true
        }

        override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                             willEndFor configuration: UIContextMenuConfiguration,
                                             animator: (any UIContextMenuInteractionAnimating)?) {
            super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
            isMenuOpen = false
            if let animator {
                animator.addCompletion { [weak self] in self?.onMenuClosed?() }
            } else {
                onMenuClosed?()
            }
        }
    }

    @MainActor
    final class Coordinator {
        var parent: CountdownOptionsMenuButton?
        weak var button: MenuButton?

        private static let listPrefix = "countdown.source.list."
        private static let calendarPrefix = "countdown.source.calendar."
        private static let listsMenuId = UIMenu.Identifier("countdown.source.lists")
        private static let calendarsMenuId = UIMenu.Identifier("countdown.source.calendars")

        /// Puts a fresh menu on the button, unless it is open.
        func rebuild() {
            guard let button, !button.isMenuOpen else { return }
            button.menu = UIMenu(children: items())
        }

        func items() -> [UIMenuElement] {
            guard let p = parent else { return [] }
            let store = p.store

            let importBirthdays = UIAction(title: String(localized: "Import Birthdays"),
                                           image: UIImage(systemName: "birthday.cake")) { _ in p.importBirthdays() }
            let edit = UIAction(title: String(localized: "Edit Countdowns"),
                                image: UIImage(systemName: "rectangle.and.pencil.and.ellipsis"),
                                attributes: p.canEdit ? [] : .disabled) { _ in p.editCountdowns() }
            let hidden = store.showHidden
                ? UIAction(title: String(localized: "Hide Hidden Items"), image: UIImage(systemName: "eye")) { _ in
                    store.showHidden.toggle()
                }
                : UIAction(title: String(localized: "Show Hidden Items"), image: UIImage(systemName: "eye.slash")) { _ in
                    store.showHidden.toggle()
                }

            let lists = p.reminderStore.reminderLists.map { list in
                sourceAction(title: list.name, id: Self.listPrefix + list.id, isOn: store.isListIncluded(list)) {
                    store.toggleListIncluded(list)
                }
            }
            let listsMenu = UIMenu(title: String(localized: "Reminder Lists"),
                                   image: UIImage(systemName: "list.bullet"),
                                   identifier: Self.listsMenuId, children: lists)
            listsMenu.subtitle = listsSubtitle()

            let calendars = p.calendarStore.calendars.map { calendar in
                sourceAction(title: calendar.name, id: Self.calendarPrefix + calendar.id,
                             isOn: store.isCalendarIncluded(calendar)) {
                    store.toggleCalendarIncluded(calendar)
                }
            }
            let calendarsMenu = UIMenu(title: String(localized: "Calendars"),
                                       image: UIImage(systemName: "calendar"),
                                       identifier: Self.calendarsMenuId, children: calendars)
            calendarsMenu.subtitle = calendarsSubtitle()

            let utilities = UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Timer Skin"), image: UIImage(systemName: "paintpalette")) { _ in
                    p.openUtility(.timerSkin)
                },
                UIAction(title: String(localized: "Sync"), image: UIImage(systemName: "arrow.triangle.2.circlepath")) { _ in
                    p.openUtility(.sync)
                },
                UIAction(title: String(localized: "Settings"), image: UIImage(systemName: "gearshape")) { _ in
                    p.openUtility(.settings)
                },
            ])

            return [importBirthdays, edit, hidden, listsMenu, calendarsMenu, utilities]
        }

        /// A source row: switches at once and leaves the menu open.
        private func sourceAction(title: String, id: String, isOn: Bool, toggle: @escaping () -> Void) -> UIAction {
            UIAction(title: title, identifier: UIAction.Identifier(id),
                     attributes: .keepsMenuPresented, state: isOn ? .on : .off) { [weak self] action in
                toggle()
                guard let self else { return }
                // The chosen row shows its new checkmark at once; the rest of the open menu follows.
                if let on = self.isOn(id) { action.state = on ? .on : .off }
                self.refreshVisibleMenu()
            }
        }

        /// Updates checkmarks and "x of y shown" in the open menu without replacing it.
        private func refreshVisibleMenu() {
            guard let interaction = button?.contextMenuInteraction else { return }
            interaction.updateVisibleMenu { [weak self] menu in
                self?.refreshed(menu) ?? menu
            }
        }

        private func refreshed(_ menu: UIMenu) -> UIMenu {
            let children = menu.children.map { element -> UIMenuElement in
                if let action = element as? UIAction, let on = isOn(action.identifier.rawValue) {
                    action.state = on ? .on : .off
                    return action
                }
                if let sub = element as? UIMenu { return refreshed(sub) }
                return element
            }
            let updated = menu.replacingChildren(children)
            if menu.identifier == Self.listsMenuId { updated.subtitle = listsSubtitle() }
            if menu.identifier == Self.calendarsMenuId { updated.subtitle = calendarsSubtitle() }
            return updated
        }

        private func isOn(_ id: String) -> Bool? {
            guard let p = parent else { return nil }
            if id.hasPrefix(Self.listPrefix) {
                let listId = String(id.dropFirst(Self.listPrefix.count))
                return p.reminderStore.reminderLists.first { $0.id == listId }.map(p.store.isListIncluded)
            }
            if id.hasPrefix(Self.calendarPrefix) {
                let calendarId = String(id.dropFirst(Self.calendarPrefix.count))
                return p.calendarStore.calendars.first { $0.id == calendarId }.map(p.store.isCalendarIncluded)
            }
            return nil
        }

        private func listsSubtitle() -> String? {
            guard let p = parent else { return nil }
            let lists = p.reminderStore.reminderLists
            let shown = lists.filter { p.store.isListIncluded($0) }.count
            return String(localized: "\(shown) of \(lists.count) shown")
        }

        private func calendarsSubtitle() -> String? {
            guard let p = parent else { return nil }
            let calendars = p.calendarStore.calendars
            let shown = calendars.filter { p.store.isCalendarIncluded($0) }.count
            return String(localized: "\(shown) of \(calendars.count) shown")
        }
    }
}
