import SwiftUI

/// Swipe actions + context menu shared by the list and smart-list screens.
struct ReminderRowActions: ViewModifier {
    let ref: ReminderRef
    var onDetails: () -> Void

    @EnvironmentObject private var store: ReminderStore

    private var reminderId: String { ref.reminder.id }
    private var sections: [ListSection] { store.list(id: ref.listId)?.sections ?? [] }

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive) {
                    withAnimation { store.deleteReminder(reminderId) }
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                Button {
                    store.toggleFlag(reminderId)
                } label: {
                    flagLabel
                }
                .tint(.orange)
                Button(action: onDetails) {
                    Label("Details", systemImage: "info.circle")
                }
                .tint(.gray)
            }
            .contextMenu {
                Button {
                    store.toggleFlag(reminderId)
                } label: {
                    flagLabel
                }

                Picker(selection: priorityBinding) {
                    ForEach(ReminderPriority.allCases) { p in
                        Text(p.title).tag(p)
                    }
                } label: {
                    Label("Priority", systemImage: "exclamationmark")
                }
                .pickerStyle(.menu)

                if !sections.isEmpty {
                    Picker(selection: sectionBinding) {
                        Text("Others").tag(String?.none)
                        ForEach(sections) { s in
                            Text(s.title).tag(Optional(s.id))
                        }
                    } label: {
                        Label("Move to Section", systemImage: "rectangle.stack")
                    }
                    .pickerStyle(.menu)
                }

                Button(action: onDetails) {
                    Label("Show Details", systemImage: "info.circle")
                }

                Divider()

                Button(role: .destructive) {
                    withAnimation { store.deleteReminder(reminderId) }
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
    }

    @ViewBuilder
    private var flagLabel: some View {
        if ref.reminder.flagged {
            Label("Unflag", systemImage: "flag.slash")
        } else {
            Label("Flag", systemImage: "flag")
        }
    }

    private var priorityBinding: Binding<ReminderPriority> {
        Binding(
            get: { store.reminder(id: reminderId)?.reminder.priorityLevel ?? ReminderPriority.none },
            set: { newValue in
                guard let found = store.reminder(id: reminderId) else { return }
                var updated = found.reminder
                updated.priority = newValue.rawValue
                store.updateReminder(updated, in: found.listId)
            }
        )
    }

    private var sectionBinding: Binding<String?> {
        Binding(
            get: {
                let current = store.reminder(id: reminderId)?.reminder.sectionId
                return sections.contains { $0.id == current } ? current : nil
            },
            set: { newValue in
                guard let found = store.reminder(id: reminderId) else { return }
                withAnimation { store.moveReminder(reminderId, toSection: newValue, in: found.listId) }
            }
        )
    }
}

extension View {
    /// Apple Reminders swipe actions (Delete / Flag / Details) and long-press menu for a reminder row.
    func reminderRowActions(_ ref: ReminderRef, onDetails: @escaping () -> Void) -> some View {
        modifier(ReminderRowActions(ref: ref, onDetails: onDetails))
    }
}
