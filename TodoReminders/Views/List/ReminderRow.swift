import SwiftUI

/// One reminder row, styled like Apple Reminders: completion circle, title (tap to edit inline),
/// notes, a detail line (date, repeat, urgent, location, subtasks, list) and trailing flag + info button.
struct ReminderRow: View {
    let ref: ReminderRef
    var showListName: Bool = false
    /// Shows the completion date in the detail line (Completed smart list).
    var showCompletedDate: Bool = false
    var onInfo: () -> Void

    @EnvironmentObject private var store: ReminderStore
    @Environment(\.openURL) private var openURL

    @State private var pendingCompletion = false
    @State private var feedbackTick = 0
    @State private var isEditingTitle = false
    @State private var draftTitle = ""
    @FocusState private var titleFocused: Bool

    private var reminder: Reminder { ref.reminder }
    private var list: ReminderList? { store.list(id: ref.listId) }
    private var tint: Color { list?.color ?? .accentColor }
    private var showsCompleted: Bool { reminder.completed || pendingCompletion }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            completionButton
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                titleView

                if !reminder.notes.isEmpty {
                    Text(reminder.notes)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                if let subtitle {
                    subtitle
                        .font(.subheadline)
                        .lineLimit(2)
                }

                if !trimmedURL.isEmpty {
                    Text(trimmedURL)
                        .font(.subheadline)
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .onTapGesture {
                            if let linkURL { openURL(linkURL) }
                        }
                }

                if !reminder.tags.isEmpty {
                    Text(reminder.tags.map { "#" + $0 }.joined(separator: " "))
                        .font(.subheadline)
                        .foregroundStyle(.blue)
                        .lineLimit(1)
                }
                if !reminder.imageUris.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            ForEach(Array(reminder.imageUris.prefix(5).enumerated()), id: \.offset) { entry in
                                if let image = ReminderAttachments.image(for: entry.element) {
                                    Image(uiImage: image).resizable().scaledToFill()
                                        .frame(width: 64, height: 64).clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                } else {
                                    Image(systemName: "photo.badge.exclamationmark")
                                        .frame(width: 64, height: 64)
                                        .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                    }.padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                if reminder.flagged {
                    Image(systemName: "flag.fill")
                        .foregroundStyle(.orange)
                        .accessibilityLabel(Text("Flagged"))
                }
                Button(action: onInfo) {
                    Image(systemName: "info.circle")
                        .imageScale(.large)
                }
                .buttonStyle(.borderless)
                .tint(tint)
                .accessibilityLabel(Text("Show Details"))
            }
        }
        .padding(.vertical, 4)
        .sensoryFeedback(.success, trigger: feedbackTick)
        .onChange(of: titleFocused) { _, focused in
            if !focused && isEditingTitle { commitTitle() }
        }
    }

    // MARK: - Completion

    private var completionButton: some View {
        Button(action: toggleCompletion) {
            ZStack {
                Circle()
                    .strokeBorder(showsCompleted ? tint : tint.opacity(0.55), lineWidth: 1.5)
                if showsCompleted {
                    Circle()
                        .fill(tint)
                        .padding(4)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: 22, height: 22)
            .contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(reminder.completed ? Text("Mark as Incomplete") : Text("Mark as Completed"))
    }

    /// Like Apple: the circle fills immediately and the reminder completes a moment later,
    /// so a second tap in between cancels it.
    private func toggleCompletion() {
        feedbackTick += 1
        if pendingCompletion {
            withAnimation(.easeOut(duration: 0.15)) { pendingCompletion = false }
            return
        }
        if reminder.completed {
            withAnimation { store.toggleCompleted(reminder.id) }
            return
        }
        withAnimation(.easeOut(duration: 0.15)) { pendingCompletion = true }
        let id = reminder.id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard pendingCompletion else { return }
            withAnimation { store.toggleCompleted(id) }
            pendingCompletion = false
        }
    }

    // MARK: - Title

    @ViewBuilder
    private var titleView: some View {
        if isEditingTitle {
            TextField("Title", text: $draftTitle)
                .focused($titleFocused)
                .submitLabel(.done)
                .onSubmit(commitTitle)
        } else {
            titleText
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: beginEditingTitle)
        }
    }

    private var titleText: Text {
        let title = reminder.title.isEmpty ? String(localized: "New Reminder") : reminder.title
        let base = Text(title).foregroundColor(showsCompleted ? .secondary : .primary)
        let marks = reminder.priorityLevel.marks
        guard !marks.isEmpty else { return base }
        return Text(marks + " ").foregroundColor(showsCompleted ? .secondary : tint) + base
    }

    private func beginEditingTitle() {
        draftTitle = reminder.title
        isEditingTitle = true
        DispatchQueue.main.async { titleFocused = true }
    }

    private func commitTitle() {
        let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditingTitle = false
        titleFocused = false
        guard !trimmed.isEmpty, trimmed != reminder.title, let found = store.reminder(id: reminder.id) else { return }
        var updated = found.reminder
        updated.title = trimmed
        store.updateReminder(updated, in: found.listId)
    }

    // MARK: - Detail line

    private var subtitle: Text? {
        var parts: [Text] = []
        if showCompletedDate, let done = reminder.completedAt {
            parts.append(Text(ReminderFormatting.completedText(done)).foregroundColor(.secondary))
        }
        if let due = ReminderFormatting.dueText(reminder) {
            parts.append(Text(due).foregroundColor(reminder.isOverdue ? .red : .secondary))
        }
        if reminder.repeatRule?.isActive == true {
            parts.append(Text(Image(systemName: "repeat")).foregroundColor(.secondary))
        }
        if reminder.urgent {
            parts.append(Text(Image(systemName: "alarm")).foregroundColor(.secondary))
        }
        let locationName = reminder.locationName.isEmpty ? reminder.locationPreset.title : reminder.locationName
        if reminder.locationEnabled, !locationName.isEmpty {
            parts.append((Text(Image(systemName: "location")) + Text(verbatim: " " + locationName)).foregroundColor(.secondary))
        }
        if !reminder.subtasks.isEmpty {
            let done = reminder.subtasks.filter(\.completed).count
            parts.append((Text(Image(systemName: "checklist")) + Text(verbatim: " \(done)/\(reminder.subtasks.count)")).foregroundColor(.secondary))
        }
        if showListName, let list {
            parts.append(Text(list.name).foregroundColor(list.color))
        }
        guard let first = parts.first else { return nil }
        return parts.dropFirst().reduce(first) { $0 + Text(verbatim: "  ") + $1 }
    }

    private var trimmedURL: String { reminder.url.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var linkURL: URL? {
        let s = trimmedURL
        guard !s.isEmpty else { return nil }
        if let u = URL(string: s), u.scheme != nil { return u }
        return URL(string: "https://" + s)
    }
}

// MARK: - Preview data

extension ReminderStore {
    /// In-memory-ish store with sample data for the list views' previews.
    static func listViewsPreviewStore() -> ReminderStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("list-preview-\(UUID().uuidString).json")
        let store = ReminderStore(fileURL: url)
        let listId = store.lists.first?.id ?? "reminders"
        store.addSection("Errands", to: listId)

        var milk = Reminder(title: "Buy milk")
        milk.dateEnabled = true
        milk.dueAt = Date()
        milk.timeEnabled = true
        milk.priority = 2
        milk.flagged = true
        milk.tags = ["groceries"]
        store.addReminder(milk, to: listId)

        var report = Reminder(title: "Send report")
        report.notes = "Quarterly numbers for the team"
        report.dateEnabled = true
        report.dueAt = Calendar.current.date(byAdding: .day, value: -1, to: Date())
        report.urgent = true
        report.url = "example.com/report"
        report.subtasks = [ReminderSubtask(title: "Draft", completed: true), ReminderSubtask(title: "Review")]
        store.addReminder(report, to: listId)

        var bank = Reminder(title: "Go to the bank")
        bank.sectionId = store.list(id: listId)?.sections.first?.id
        bank.dateEnabled = true
        bank.dueAt = Calendar.current.date(byAdding: .day, value: 3, to: Date())
        var rule = ReminderRepeatRule()
        rule.preset = .weekly
        bank.repeatRule = rule
        store.addReminder(bank, to: listId)

        var done = Reminder(title: "Call mom")
        done.completed = true
        done.completedAt = Date()
        store.addReminder(done, to: listId)
        return store
    }
}

#Preview {
    let store = ReminderStore.listViewsPreviewStore()
    return List {
        ForEach(store.reminders(for: .all)) { ref in
            ReminderRow(ref: ref, showListName: true) {}
        }
    }
    .listStyle(.plain)
    .environmentObject(store)
}
