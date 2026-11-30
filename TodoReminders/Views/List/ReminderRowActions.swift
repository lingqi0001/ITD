import SwiftUI
import UIKit

/// Leading (right-swipe) actions. Android `SwipeableReminderRow`: user lists indent under the row
/// above (brown pill); Today / Scheduled reschedule to Tomorrow / This Weekend / Date & Time;
/// Completed only offers Date & Time; Flagged has no right swipe.
enum ReminderLeadingSwipe {
    case none
    case indent
    case reschedule
    case dateTimeOnly
}

/// Swipe actions + long-press menu shared by every reminder row (port of Android
/// `ReminderRowInteractions` / `ReminderContextMenuOverlay`).
struct ReminderRowActions: ViewModifier {
    let ref: ReminderRef
    /// Reminder directly above this one (Android: indent target for the right swipe).
    var indentParentId: String? = nil
    var leading: ReminderLeadingSwipe = .indent
    var onDetails: () -> Void

    @EnvironmentObject private var store: ReminderStore
    @Environment(\.timerStoreRef) private var timerStore
    @Environment(\.countdownStoreRef) private var countdownStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var showingTimer = false
    @State private var showingDateTime = false
    @State private var countdownDraft: CountdownDraft?
    /// Id of the prefilled countdown, kept past dismissal (`countdownDraft` is cleared first).
    @State private var pendingCountdownId: String?

    private var reminderId: String { ref.reminder.id }
    /// Live copy, so menus opened after an edit show the current state.
    private var reminder: Reminder { store.reminder(id: reminderId)?.reminder ?? ref.reminder }
    private var listId: String { store.reminder(id: reminderId)?.listId ?? ref.listId }
    private var sections: [ListSection] { store.list(id: listId)?.sections ?? [] }

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .leading, allowsFullSwipe: true) { leadingButtons }
            // Android left swipe: Details · Flag · Delete; a full swipe deletes.
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive) {
                    withAnimation { store.deleteReminder(reminderId) }
                } label: {
                    ListPixelSwipeLabel(title: "Delete", systemImage: "trash.fill")
                }
                .tint(.red)
                Button {
                    store.toggleFlag(reminderId)
                } label: {
                    ListPixelSwipeLabel(title: reminder.flagged ? "Unflag" : "Flag",
                                        systemImage: reminder.flagged ? "flag.slash.fill" : "flag.fill")
                }
                .tint(Color(argb: 0xFFFF9500))
                Button(action: onDetails) {
                    ListPixelSwipeLabel(title: "Details", systemImage: "info.circle")
                }
                .tint(Color(argb: colorScheme == .dark ? 0xFF46454A : 0xFF8E8E93))
            }
            .contextMenu { menu }
            .sheet(isPresented: $showingDateTime) {
                ReminderDateTimeSheet(reminder: reminder) { updated in
                    store.updateReminder(updated, in: listId)
                }
            }
            .sheet(item: $countdownDraft, onDismiss: linkNewCountdown) { draft in
                CountdownItemEditor(original: nil, prefill: draft.item)
            }
            .linkedTimerScreen(isPresented: $showingTimer)
    }

    // MARK: - Swipe

    @ViewBuilder
    private var leadingButtons: some View {
        switch leading {
        case .none:
            EmptyView()
        case .indent:
            if let indentParentId {
                Button {
                    withAnimation { store.indentReminder(reminderId, into: indentParentId) }
                } label: {
                    ListPixelSwipeLabel(title: "Indent", systemImage: "increase.indent")
                }
                .tint(Color(argb: colorScheme == .dark ? 0xFFAC8E68 : 0xFFA2845E))
            }
        case .reschedule:
            Button { reschedule(to: Self.tomorrow()) } label: {
                ListPixelSwipeLabel(title: "Tomorrow", systemImage: "sunrise")
            }
            .tint(Color(argb: 0xFF2855A5))
            Button { reschedule(to: Self.thisWeekend()) } label: {
                ListPixelSwipeLabel(title: "This Weekend", systemImage: "sofa")
            }
            .tint(Color(argb: 0xFF5CA4FA))
            dateTimeButton
        case .dateTimeOnly:
            dateTimeButton
        }
    }

    private var dateTimeButton: some View {
        Button { showingDateTime = true } label: {
            ListPixelSwipeLabel(title: "Date & Time", systemImage: "calendar.badge.clock")
        }
        .tint(Color(argb: colorScheme == .dark ? 0xFF636366 : 0xFFAEAEB2))
    }

    // MARK: - Long-press menu (Android order)

    @ViewBuilder
    private var menu: some View {
        // Android header row: Details · Flag · Delete.
        ControlGroup {
            Button(action: onDetails) { Label("Details", systemImage: "info.circle") }
            Button { store.toggleFlag(reminderId) } label: { flagLabel }
            Button(role: .destructive) {
                withAnimation { store.deleteReminder(reminderId) }
            } label: {
                Label("Delete", systemImage: "trash").foregroundStyle(.red)
            }
        }

        Menu {
            Button {
                let item = prefilledCountdown()
                pendingCountdownId = item.id
                countdownDraft = CountdownDraft(item: item)
            } label: {
                Label("New Countdown", systemImage: "plus")
            }
            Menu {
                Button { setCountdown(nil) } label: {
                    if reminder.countdownId == nil { Label("None", systemImage: "checkmark") } else { Text("None") }
                }
                ForEach(countdownStore?.items ?? []) { item in
                    Button { setCountdown(item.id) } label: {
                        if reminder.countdownId == item.id {
                            Label(item.reminder.title, systemImage: "checkmark")
                        } else {
                            Text(item.reminder.title)
                        }
                    }
                }
            } label: {
                Label("Link Countdown", systemImage: "link")
            }
        } label: {
            Label("Add to Countdown", systemImage: "hourglass")
        }

        Menu {
            Button { startTimer(.countdown) } label: { Label("Timer", systemImage: "timer") }
            Button { startTimer(.stopwatch) } label: { Label("Stopwatch", systemImage: "stopwatch") }
        } label: {
            Label("Start Timer", systemImage: "timer")
        }

        Button {
            withAnimation { store.toggleCompleted(reminderId) }
        } label: {
            Label(reminder.completed ? "Mark as Incomplete" : "Mark as Completed", systemImage: "checkmark.circle")
        }

        Menu {
            Button("Today") { setDue(daysFromToday: 0) }
            Button("Tomorrow") { setDue(daysFromToday: 1) }
            Button("Next Week") { setDue(daysFromToday: 7) }
            Divider()
            Button(role: .destructive) {
                update { $0.dateEnabled = false; $0.timeEnabled = false; $0.dueAt = nil }
            } label: {
                Text("Clear Date")
            }
        } label: {
            Label("Due Date", systemImage: "calendar")
        }

        Button {
            update { $0.urgent.toggle() }
        } label: {
            Label(reminder.urgent ? "Remove Urgent" : "Mark as Urgent", systemImage: "bell.badge")
        }

        Section {
            let targets = store.reminderLists
            if !targets.isEmpty {
                Menu {
                    ForEach(targets) { list in
                        Button {
                            guard list.id != listId else { return }
                            var moved = reminder
                            moved.sectionId = nil
                            withAnimation { store.updateReminder(moved, in: list.id) }
                        } label: {
                            if list.id == listId { Label(list.name, systemImage: "checkmark") } else { Text(list.name) }
                        }
                    }
                } label: {
                    Label("Move to List", systemImage: "list.bullet")
                }
            }

            if !sections.isEmpty {
                Menu {
                    Button { moveToSection(nil) } label: {
                        if currentSectionId == nil { Label("Others", systemImage: "checkmark") } else { Text("Others") }
                    }
                    ForEach(sections) { s in
                        Button { moveToSection(s.id) } label: {
                            if currentSectionId == s.id { Label(s.title, systemImage: "checkmark") } else { Text(s.title) }
                        }
                    }
                } label: {
                    Label("Move to Section", systemImage: "folder")
                }
            }

            let tags = store.allTags
            if !tags.isEmpty {
                Menu {
                    ForEach(tags, id: \.self) { tag in
                        let selected = reminder.tags.contains(tag)
                        Button {
                            update { r in
                                if selected { r.tags.removeAll { $0 == tag } } else { r.tags.append(tag) }
                            }
                        } label: {
                            if selected { Label("#\(tag)", systemImage: "checkmark") } else { Text(verbatim: "#\(tag)") }
                        }
                    }
                } label: {
                    Label("Tags", systemImage: "number")
                }
            }

            Menu {
                ForEach(ReminderPriority.allCases) { p in
                    Button {
                        update { $0.priority = p.rawValue }
                    } label: {
                        if reminder.priorityLevel == p { Label(p.title, systemImage: "checkmark") } else { Text(p.title) }
                    }
                }
            } label: {
                Label("Priority", systemImage: "exclamationmark")
            }

            if leading == .indent, let indentParentId {
                Button {
                    withAnimation { store.indentReminder(reminderId, into: indentParentId) }
                } label: {
                    Label("Indent Reminder", systemImage: "increase.indent")
                }
            }
        }

        Section {
            Button {
                var text = reminder.title
                if !reminder.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text += "\n" + reminder.notes }
                UIPasteboard.general.string = text
                withAnimation { store.deleteReminder(reminderId) }
            } label: {
                Label("Cut", systemImage: "scissors")
            }
            Button {
                UIPasteboard.general.string = reminder.title
            } label: {
                Label("Copy Title", systemImage: "doc.on.doc")
            }
        }
    }

    @ViewBuilder
    private var flagLabel: some View {
        if reminder.flagged {
            Label("Unflag", systemImage: "flag.slash")
        } else {
            Label("Flag", systemImage: "flag")
        }
    }

    // MARK: - Mutations

    private var currentSectionId: String? {
        let current = reminder.sectionId
        return sections.contains { $0.id == current } ? current : nil
    }

    private func update(_ change: (inout Reminder) -> Void) {
        guard let found = store.reminder(id: reminderId) else { return }
        var updated = found.reminder
        change(&updated)
        withAnimation { store.updateReminder(updated, in: found.listId) }
    }

    private func moveToSection(_ sectionId: String?) {
        withAnimation { store.moveReminder(reminderId, toSection: sectionId, in: listId) }
    }

    /// Android context menu dates: 23:59 on the chosen day, date only.
    private func setDue(daysFromToday days: Int) {
        let cal = Calendar.current
        let day = cal.date(byAdding: .day, value: days, to: cal.startOfDay(for: Date())) ?? Date()
        let due = cal.date(bySettingHour: 23, minute: 59, second: 0, of: day) ?? day
        update { $0.dateEnabled = true; $0.dueAt = due }
    }

    /// Android `rescheduleTo`: keeps the existing time when one is set, otherwise start of day.
    private func reschedule(to day: Date) {
        update { r in
            let cal = Calendar.current
            var due = cal.startOfDay(for: day)
            if r.timeEnabled, let old = r.dueAt {
                let t = cal.dateComponents([.hour, .minute], from: old)
                due = cal.date(bySettingHour: t.hour ?? 0, minute: t.minute ?? 0, second: 0, of: due) ?? due
            }
            r.dateEnabled = true
            r.dueAt = due
        }
    }

    private static func tomorrow() -> Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date())) ?? Date()
    }

    /// Next Saturday; on a weekend, the following one (Android `weekendDate`).
    private static func thisWeekend() -> Date {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekday = cal.component(.weekday, from: today) // 1 = Sunday, 7 = Saturday
        let isWeekend = weekday == 1 || weekday == 7
        var offset = (7 - weekday + 7) % 7
        if isWeekend && offset == 0 { offset = 7 }
        return cal.date(byAdding: .day, value: offset, to: today) ?? today
    }

    private func startTimer(_ mode: TimerMode) {
        let color = store.list(id: listId)?.colorArgb ?? ListPalette.defaultArgb
        let r = reminder
        let link = TimerLink(
            kind: .reminder,
            targetId: r.id,
            occurrenceStartAt: r.effectiveDueAt.map { Int64($0.timeIntervalSince1970 * 1000) },
            containerId: listId,
            titleSnapshot: r.title,
            colorArgb: color
        )
        guard let timerStore else { return }
        FeatureTimerLinks.open(link, mode: mode, in: timerStore)
        showingTimer = true
    }

    private func setCountdown(_ countdownId: String?) {
        update { $0.countdownId = countdownId }
    }

    private func prefilledCountdown() -> CountdownItem {
        let r = reminder
        var seed = Reminder(title: r.title)
        seed.notes = r.notes
        seed.dateEnabled = true
        seed.timeEnabled = r.timeEnabled
        let cal = Calendar.current
        seed.dueAt = r.effectiveDueAt ?? cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))
        return CountdownItem(reminder: seed)
    }

    /// Links the reminder once the prefilled countdown was actually saved.
    private func linkNewCountdown() {
        defer { pendingCountdownId = nil }
        guard let id = pendingCountdownId, countdownStore?.item(id: id) != nil else { return }
        setCountdown(id)
    }
}

/// Identifiable wrapper so the countdown sheet can be driven by `.sheet(item:)`.
struct CountdownDraft: Identifiable {
    let item: CountdownItem
    var id: String { item.id }
}

/// Android swipe "Date & Time" picker: a compact date + optional time sheet.
struct ReminderDateTimeSheet: View {
    let reminder: Reminder
    let onSave: (Reminder) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var includeTime: Bool

    init(reminder: Reminder, onSave: @escaping (Reminder) -> Void) {
        self.reminder = reminder
        self.onSave = onSave
        _date = State(initialValue: reminder.effectiveDueAt ?? Date())
        _includeTime = State(initialValue: reminder.timeEnabled)
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Date", selection: $date, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                Toggle("Time", isOn: $includeTime.animation())
                if includeTime {
                    DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute)
                }
            }
            .navigationTitle("Date & Time")
            .menusPixelPage(title: "Date & Time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        var updated = reminder
                        updated.dateEnabled = true
                        updated.timeEnabled = includeTime
                        updated.dueAt = includeTime ? date : Calendar.current.startOfDay(for: date)
                        onSave(updated)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.large])
    }
}

extension View {
    /// Android reminder row gestures: right swipe (indent / reschedule), left swipe
    /// (Details · Flag · Delete, full swipe deletes) and the long-press menu.
    func reminderRowActions(_ ref: ReminderRef, indentParentId: String? = nil,
                            leading: ReminderLeadingSwipe = .indent,
                            onDetails: @escaping () -> Void) -> some View {
        modifier(ReminderRowActions(ref: ref, indentParentId: indentParentId, leading: leading, onDetails: onDetails))
    }
}
