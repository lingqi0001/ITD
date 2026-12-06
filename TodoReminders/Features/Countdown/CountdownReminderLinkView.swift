import SwiftUI

/// Builds the same native timer associations used by Android TimerLink and opens the existing
/// timer feature without changing the app-level tab binding.
enum FeatureTimerLinks {
    @MainActor
    static func open(_ link: TimerLink, mode: TimerMode, in store: TimerStore) {
        store.mode = mode
        store.setLink(mode, link)
        if mode == .countdown, (store.phase == .setup || store.phase == .done),
           let seconds = timerPrefillSeconds(for: link) {
            store.setDuration(seconds)
        }
    }

    static func event(_ occurrence: EventOccurrence, colorArgb: UInt32) -> TimerLink {
        TimerLink(
            kind: .event,
            targetId: occurrence.event.id,
            occurrenceStartAt: Int64(occurrence.start.timeIntervalSince1970 * 1000),
            occurrenceEndAt: Int64(occurrence.end.timeIntervalSince1970 * 1000),
            titleSnapshot: occurrence.event.title,
            colorArgb: colorArgb,
            allDay: occurrence.event.allDay
        )
    }

    static func countdown(_ item: CountdownItem) -> TimerLink {
        TimerLink(
            kind: .countdown,
            targetId: item.id,
            titleSnapshot: item.title,
            colorArgb: item.resolvedArgb
        )
    }
}

/// Full-screen timer opened from a linked course, reminder, calendar event or countdown.
struct LinkedTimerScreenModifier: ViewModifier {
    @Binding var isPresented: Bool

    // Not observing TimerStore here: this modifier sits on every reminder / calendar row.
    // The cover inherits the environment objects, TimerStore included.
    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $isPresented) {
            LinkedTimerPresentation(isPresented: $isPresented).appStores()
        }
    }
}

extension View {
    func linkedTimerScreen(isPresented: Binding<Bool>) -> some View {
        modifier(LinkedTimerScreenModifier(isPresented: isPresented))
    }
}

/// Countdown-side association picker. It establishes the same `Reminder.countdownId` relation
/// as Android's "Add to Countdown" action without requiring edits to the shared reminder editor.
struct CountdownReminderLinkView: View {
    let itemId: String

    @EnvironmentObject private var countdownStore: CountdownStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if matchingLists.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .listRowBackground(Color.clear)
                }
                ForEach(matchingLists) { list in
                    Section {
                        ForEach(matchingReminders(in: list)) { ref in
                            Button {
                                toggle(ref)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: ref.reminder.countdownId == itemId ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(ref.reminder.countdownId == itemId ? Color.accentColor : Color.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(ref.reminder.title)
                                            .foregroundStyle(ref.reminder.completed ? .secondary : .primary)
                                        if let due = ReminderFormatting.dueText(ref.reminder) {
                                            Text(due).font(.subheadline).foregroundStyle(.secondary)
                                        }
                                        if let linked = ref.reminder.countdownId, linked != itemId {
                                            Text("Linked to another countdown")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if ref.reminder.countdownId == itemId {
                                    Button(role: .destructive) { toggle(ref) } label: {
                                        Label("Unlink", systemImage: "link.slash")
                                    }
                                }
                            }
                        }
                    } header: {
                        Text(list.name)
                    }
                }
            }
            .appGroupedListStyle()
            .navigationTitle("Link Reminder")
            .menusPixelPage(title: "Link Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: Text("Search reminders"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                .pixelHidesGlass()
            }
        }
        .overlay {
            if countdownStore.item(id: itemId) == nil {
                ContentUnavailableView("Countdown Not Found", systemImage: "hourglass")
            }
        }
    }

    private var lists: [ReminderList] {
        reminderStore.lists.filter { !$0.isGroup && !$0.isSmartList }
    }

    private var matchingLists: [ReminderList] {
        lists.filter { list in
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            return q.isEmpty || list.name.localizedCaseInsensitiveContains(q) || !matchingReminders(in: list).isEmpty
        }
    }

    private func matchingReminders(in list: ReminderList) -> [ReminderRef] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return list.reminders
            .filter {
                q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) ||
                $0.notes.localizedCaseInsensitiveContains(q) || list.name.localizedCaseInsensitiveContains(q)
            }
            .sorted {
                if $0.completed != $1.completed { return !$0.completed }
                return ($0.dueAt ?? .distantFuture) < ($1.dueAt ?? .distantFuture)
            }
            .map { ReminderRef(listId: list.id, reminder: $0) }
    }

    private func toggle(_ ref: ReminderRef) {
        var reminder = ref.reminder
        reminder.countdownId = reminder.countdownId == itemId ? nil : itemId
        reminderStore.updateReminder(reminder, in: ref.listId)
    }
}
