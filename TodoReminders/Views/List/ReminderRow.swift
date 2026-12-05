import SwiftUI
import LinkPresentation

/// One reminder row (Android UserListContent row): completion circle in a 34pt column, 17pt title
/// with priority marks and the flag beside it, 14pt notes, a 14pt metadata line (list, date, repeat,
/// urgent, subtasks), #tags, location, a URL pill and image thumbnails. Tapping the row turns it into
/// Android's inline edit card: editable title and notes, an info button and the quick-action bar.
struct ReminderRow: View {
    let ref: ReminderRef
    var showListName: Bool = false
    /// Shows the completion date in the detail line (Completed smart list).
    var showCompletedDate: Bool = false
    var onInfo: () -> Void

    @EnvironmentObject private var store: ReminderStore
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    @State private var pendingCompletion = false
    @State private var feedbackTick = 0
    /// Android inline edit card: tapping the row turns it into an editable card with quick actions.
    @State private var isEditing = false
    @State private var draftTitle = ""
    @State private var draftNotes = ""
    @State private var presentingSheet = false
    @State private var isNewDraft = false
    /// Actions for a reminder that was deleted in Apple Reminders.
    @State private var showRemovedActions = false
    @FocusState private var focus: EditField?
    @ObservedObject private var coordinator = InlineEditCoordinator.shared

    private enum EditField: Hashable { case title, notes }

    private var reminder: Reminder { ref.reminder }
    private var list: ReminderList? { store.list(id: ref.listId) }
    private var tint: Color { list?.color ?? .accentColor }
    private var showsCompleted: Bool { reminder.completed || pendingCompletion }

    var body: some View {
        let _ = DiagLog.shared.count("ReminderRow.body")
        Group {
            if isEditing {
                editCard
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
            } else {
                displayRow
                    .transition(.opacity)
            }
        }
        .padding(.vertical, 5)
        .listPixelRowRule(inset: 34)
        .sensoryFeedback(.success, trigger: feedbackTick)
        .onAppear {
            // Created by the "+": open the edit card right away (Android inline composer).
            if coordinator.newDraftId == reminder.id {
                coordinator.newDraftId = nil
                isNewDraft = true
                beginEditing()
            }
        }
        .onChange(of: focus) { _, newFocus in
            // Android collapses the card when the keyboard goes away (scroll, tap elsewhere).
            guard isEditing, newFocus == nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if isEditing && focus == nil && !presentingSheet { finishEditing() }
            }
        }
        .onChange(of: coordinator.activeId) { _, active in
            if isEditing && active != reminder.id { finishEditing() }
        }
    }

    // MARK: - Display row

    private var displayRow: some View {
        HStack(alignment: .center, spacing: 0) {
            completionButton
                .frame(width: 34, alignment: .leading)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 8) {
                    titleText
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if reminder.flagged {
                        Image(systemName: "star.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(showsCompleted ? Color.secondary : Color.orange)
                            .accessibilityLabel(Text("Starred"))
                    }
                }

                if !reminder.notes.isEmpty {
                    Text(reminder.notes)
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .padding(.top, 3)
                }

                detailBlock
            }
            .padding(.top, 4)
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                if reminder.externalRemoved { showRemovedActions = true } else { beginEditing() }
            }
        }
        .confirmationDialog(removedDialogTitle, isPresented: $showRemovedActions, titleVisibility: .visible) {
            Button("Re-create in \(accountTitle)") { AppleRemindersSync.shared.recreateRemoved(reminder.id) }
            Button("Keep as Chrono Reminder") { AppleRemindersSync.shared.keepRemovedAsLocal(reminder.id) }
            Button("Delete", role: .destructive) { withAnimation { store.deleteReminder(reminder.id) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var accountTitle: String {
        list?.externalSource?.accountTitle ?? String(localized: "Apple Reminders")
    }

    private var removedDialogTitle: String {
        let title = reminder.title.isEmpty ? String(localized: "New Reminder") : reminder.title
        return String(localized: "\"\(title)\" was deleted in \(accountTitle)")
    }

    /// Metadata line, #tags, location, URL pill and image strip (shared by the row and the card).
    @ViewBuilder
    private var detailBlock: some View {
        metadataLine

        if !reminder.tags.isEmpty {
            Text(reminder.tags.map { "#" + $0 }.joined(separator: "  "))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tagColor)
                .lineLimit(2)
                .padding(.top, 3)
        }

        if let locationName {
            Label(locationName, systemImage: "location.fill")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.top, 3)
        }

        if !trimmedURL.isEmpty { urlPill.padding(.top, 6) }

        if !reminder.imageUris.isEmpty { imageStrip.padding(.top, 6) }
    }

    // MARK: - Inline edit card

    private var editCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                completionButton
                    .frame(width: 34, alignment: .leading)
                if !reminder.priorityLevel.marks.isEmpty {
                    Text(reminder.priorityLevel.marks + " ")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(tint)
                }
                TextField("Title", text: $draftTitle)
                    .font(.system(size: 17))
                    .focused($focus, equals: .title)
                    .submitLabel(.done)
                    .onSubmit { finishEditing() }
                Button(action: openInfo) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 20))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.borderless)
                .tint(.primary)
                .accessibilityLabel(Text("Show Details"))
            }
            .padding(.leading, 14)
            .padding(.trailing, 16)

            VStack(alignment: .leading, spacing: 0) {
                TextField("Add Note", text: $draftNotes, axis: .vertical)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .lineLimit(1...6)
                    .focused($focus, equals: .notes)
                    .padding(.top, 2)

                detailBlock
            }
            .padding(.leading, 48)
            .padding(.trailing, 16)

            ReminderQuickActionBar(
                reminder: reminder,
                apply: applyChange,
                openDetails: openInfo,
                presentingSheet: $presentingSheet
            )
        }
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background { ListPixelCardBackground(fill: InlineEditCardStyle.background(colorScheme)) }
    }

    private func beginEditing() {
        draftTitle = reminder.title
        draftNotes = reminder.notes
        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) { isEditing = true }
        coordinator.activeId = reminder.id
        DispatchQueue.main.async { focus = .title }
    }

    /// Saves the title / notes and closes the card.
    private func finishEditing(discardEmptyDraft: Bool = true) {
        guard isEditing else { return }
        if isNewDraft && discardEmptyDraft
            && draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && draftNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            isNewDraft = false
            focus = nil
            if coordinator.activeId == reminder.id { coordinator.activeId = nil }
            store.discardReminder(reminder.id)
            return
        }
        isNewDraft = false
        applyChange { _ in }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { isEditing = false }
        focus = nil
        if coordinator.activeId == reminder.id { coordinator.activeId = nil }
    }

    private func openInfo() {
        finishEditing(discardEmptyDraft: false)
        onInfo()
    }

    /// Writes the typed title / notes plus `change` to the stored reminder. An emptied title keeps the old one.
    private func applyChange(_ change: (inout Reminder) -> Void) {
        guard let found = store.reminder(id: reminder.id) else { return }
        var updated = found.reminder
        if isEditing {
            let title = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { updated.title = title }
            updated.notes = draftNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        change(&updated)
        if updated != found.reminder { store.updateReminder(updated, in: found.listId) }
    }

    /// Android tag colour (0xFF174A7E), lifted in dark mode so it stays readable.
    private var tagColor: Color {
        colorScheme == .dark
            ? Color(red: 0.45, green: 0.66, blue: 0.95)
            : Color(red: 0x17 / 255, green: 0x4A / 255, blue: 0x7E / 255)
    }

    private var locationName: String? {
        guard reminder.locationEnabled else { return nil }
        let name = reminder.locationName.isEmpty ? reminder.locationPreset.title : reminder.locationName
        return name.isEmpty ? nil : name
    }

    /// Android ReminderUrlPillChip: host name on a grey 12pt-radius pill.
    private var urlPill: some View {
        let host = linkURL?.host ?? trimmedURL
        return Button {
            if let linkURL { openURL(linkURL) }
        } label: {
            HStack(spacing: 6) {
                ReminderWebsiteIcon(url: linkURL)
                Text(host)
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                ListPixelSurface(fill: isPixel ? px.panelShade : (colorScheme == .dark
                    ? Color(red: 0x2C / 255, green: 0x2C / 255, blue: 0x2E / 255)
                    : Color(red: 0xE5 / 255, green: 0xE5 / 255, blue: 0xEA / 255)))
            )
        }
        .buttonStyle(.borderless)
    }

    /// Android ReminderImageStrip: 44 x 34 thumbnails with a 9pt radius.
    private var imageStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(Array(reminder.imageUris.enumerated()), id: \.offset) { entry in
                    ZStack {
                        Color.secondary.opacity(0.2)
                        if let image = ReminderAttachments.image(for: entry.element) {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    }
                    .frame(width: 44, height: 34)
                    .pixelAwareClip(isPixel ? AnyShape(PixelNotchedRect()) : AnyShape(RoundedRectangle(cornerRadius: 9, style: .continuous)))
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Completion

    /// Android ReminderCircle: a 26pt box with an 18pt ring (grey until completed) and a 12pt fill.
    private var completionButton: some View {
        Button(action: toggleCompletion) {
            if isPixel {
                // Android `drawPixelCheckBox`: notched ring, stepped fill when done.
                PixelCheckBox(isOn: showsCompleted, ring: showsCompleted ? tint : px.inkDim.opacity(0.65), fill: tint, cell: 2)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            } else {
            ZStack {
                Circle()
                    .strokeBorder(showsCompleted ? tint : Color.secondary.opacity(0.65), lineWidth: 1.5)
                    .frame(width: 18, height: 18)
                Circle()
                    .fill(tint)
                    .frame(width: 12, height: 12)
                    .scaleEffect(showsCompleted ? 1 : 0.01)
                    .opacity(showsCompleted ? 1 : 0)
            }
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
            }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(reminder.completed ? Text("Mark as Incomplete") : Text("Mark as Completed"))
    }

    /// Like Apple: the circle fills immediately and the reminder completes a moment later,
    /// so a second tap in between cancels it.
    private func toggleCompletion() {
        if reminder.externalRemoved { showRemovedActions = true; return }
        // Android: completing from the card saves the typed text and closes the card.
        if isEditing { finishEditing() }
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

    private var titleText: Text {
        let title = reminder.title.isEmpty ? String(localized: "New Reminder") : reminder.title
        let removed = reminder.externalRemoved
        let base = Text(title).font(.system(size: 17)).foregroundColor(showsCompleted || removed ? .secondary : .primary)
            .strikethrough(removed)
        let marks = reminder.priorityLevel.marks
        guard !marks.isEmpty else { return base }
        return Text(marks + " ").font(.system(size: 17, weight: .semibold))
            .foregroundColor(showsCompleted ? .secondary : tint) + base
    }

    // MARK: - Detail line

    /// Android ReminderMetadataDisplay: list name, date (red when overdue), repeat summary,
    /// urgent alarm and "2 Subtasks" in blue, 14pt with 8pt gaps.
    @ViewBuilder
    private var metadataLine: some View {
        let dueColor: Color = reminder.isOverdue && !showsCompleted ? .red : .secondary
        let due = ReminderFormatting.dueText(reminder)
        let repeatText: String? = reminder.repeatRule.flatMap { $0.isActive ? RepeatEngine.summary($0) : nil }
        let completed: String? = showCompletedDate ? reminder.completedAt.map { ReminderFormatting.completedText($0) } : nil
        let listName: String? = showListName ? list?.name : nil
        if reminder.externalRemoved {
            Text("This reminder was deleted in \(accountTitle)")
                .font(.system(size: 14))
                .foregroundStyle(.orange)
                .lineLimit(1)
                .padding(.top, 3)
        } else if due != nil || repeatText != nil || reminder.urgent || !reminder.subtasks.isEmpty || listName != nil || completed != nil {
            ReminderMetaFlow(spacing: 8) {
                if let listName {
                    Text(listName).foregroundStyle(.secondary)
                }
                if let completed {
                    Text(completed).foregroundStyle(.secondary)
                }
                if let due {
                    Text(due).foregroundStyle(dueColor)
                }
                if let repeatText {
                    HStack(spacing: 4) {
                        Image(systemName: "repeat").font(.system(size: 12))
                        Text(repeatText)
                    }
                    .foregroundStyle(dueColor)
                }
                if reminder.urgent {
                    Image(systemName: "alarm").font(.system(size: 13)).foregroundStyle(dueColor)
                }
                if !reminder.subtasks.isEmpty {
                    Text("\(reminder.subtasks.count) Subtasks")
                        .foregroundStyle(Color(red: 0x0A / 255, green: 0x84 / 255, blue: 1))
                }
            }
            .font(.system(size: 14))
            .lineLimit(1)
            .padding(.top, 3)
        }
    }

    private var trimmedURL: String { reminder.url.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var linkURL: URL? {
        let s = trimmedURL
        guard !s.isEmpty else { return nil }
        if let u = URL(string: s), u.scheme != nil { return u }
        return URL(string: "https://" + s)
    }
}

/// Uses the website's own icon and colors, falling back to Android's gray globe.
private struct ReminderWebsiteIcon: View {
    let url: URL?
    @State private var icon: UIImage?
    private static let cache = NSCache<NSURL, UIImage>()

    var body: some View {
        Group {
            if let icon {
                Image(uiImage: icon).resizable().scaledToFit()
                    .frame(width: 18, height: 18)
            } else {
                Image(systemName: "globe")
                    .resizable().scaledToFit()
                    .frame(width: 16, height: 16)
                    .foregroundStyle(Color(red: 0x77 / 255, green: 0x77 / 255, blue: 0x77 / 255))
            }
        }
        .frame(width: 22, height: 22)
        .background(.white, in: Circle())
        .clipShape(Circle())
        .task(id: url) {
            icon = nil
            guard let url, let scheme = url.scheme?.lowercased(),
                  ["http", "https"].contains(scheme), url.host != nil else { return }
            if let cached = Self.cache.object(forKey: url as NSURL) {
                icon = cached
                return
            }
            guard let metadata = try? await LPMetadataProvider().startFetchingMetadata(for: url),
                  let provider = metadata.iconProvider,
                  provider.canLoadObject(ofClass: UIImage.self) else { return }
            let image: UIImage? = await withCheckedContinuation { continuation in
                _ = provider.loadObject(ofClass: UIImage.self) { object, _ in
                    continuation.resume(returning: object as? UIImage)
                }
            }
            guard !Task.isCancelled, let image else { return }
            Self.cache.setObject(image, forKey: url as NSURL)
            icon = image
        }
    }
}

/// Wrapping row for the metadata items (Android FlowRow, 8pt across, 4pt down).
struct ReminderMetaFlow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            let fitted = min(size.width, width)
            if x > 0 && x + fitted > width {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            x += fitted + spacing
            maxX = max(maxX, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            let fitted = min(size.width, bounds.width)
            if x > bounds.minX && x + fitted > bounds.maxX {
                y += lineHeight + lineSpacing
                x = bounds.minX
                lineHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: fitted, height: size.height))
            x += fitted + spacing
            lineHeight = max(lineHeight, size.height)
        }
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
