import SwiftUI
import UIKit

/// Leading (right-swipe) actions. Android `SwipeableReminderRow`: user lists indent under the row
/// above (brown pill); Today / Scheduled reschedule to Tomorrow / This Weekend / Date & Time;
/// Completed only offers Date & Time; Flagged has no right swipe.
enum ReminderLeadingSwipe {
    case none
    case indent
    case outdent
    case reschedule
    case dateTimeOnly
}

/// Swipe actions + long-press menu shared by every reminder and subtask row (port of Android
/// `ReminderRowInteractions` / `ReminderContextMenuOverlay`).
struct ReminderRowActions: ViewModifier {
    let ref: ReminderRef
    /// When set, `ref.reminder` represents a subtask under this parent reminder id.
    var parentId: String? = nil
    /// Reminder directly above this one (Android: indent target for the right swipe).
    var indentParentId: String? = nil
    var leading: ReminderLeadingSwipe = .indent
    /// When provided, uses ScrollView-compatible horizontal swipe actions instead of List `.swipeActions`.
    var scrollSwipe: Binding<String?>? = nil
    var dragDisabled: Bool = false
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
    private var isSubtask: Bool { parentId != nil }
    /// Live copy, so menus opened after an edit show the current state.
    private var reminder: Reminder {
        if let parentId, let found = store.subtask(id: reminderId, inParent: parentId) {
            var r = found.subtask.details ?? Reminder(title: found.subtask.title)
            r.id = found.subtask.id
            r.title = found.subtask.title
            r.completed = found.subtask.completed
            r.subtasks = []
            return r
        }
        return store.reminder(id: reminderId)?.reminder ?? ref.reminder
    }
    private var listId: String {
        if let parentId { return store.subtask(id: reminderId, inParent: parentId)?.listId ?? ref.listId }
        return store.reminder(id: reminderId)?.listId ?? ref.listId
    }
    private var sections: [ListSection] { store.list(id: listId)?.sections ?? [] }

    @ViewBuilder
    func body(content: Content) -> some View {
        Group {
            if let scrollSwipe {
                ScrollSwipeRow(
                    rowId: reminderId,
                    activeId: scrollSwipe,
                    dragDisabled: dragDisabled,
                    leading: scrollLeadingAction,
                    trailing: scrollTrailingActions
                ) {
                    content
                }
            } else {
                listRowWithSwipeActions(content)
            }
        }
        .appContextMenu { menu }
        .sheet(isPresented: $showingDateTime) {
            ReminderDateTimeSheet(reminder: reminder) { updated in
                if let parentId {
                    store.updateSubtaskReminder(updated, parentId: parentId, in: listId)
                } else {
                    store.updateReminder(updated, in: listId)
                }
            }
            .appStores()
        }
        .sheet(item: $countdownDraft, onDismiss: linkNewCountdown) { draft in
            CountdownItemEditor(original: nil, prefill: draft.item).appStores()
        }
        .linkedTimerScreen(isPresented: $showingTimer)
    }

    private var brownColor: Color { Color(argb: colorScheme == .dark ? 0xFFAC8E68 : 0xFFA2845E) }
    private var grayColor: Color { Color(argb: colorScheme == .dark ? 0xFF46454A : 0xFF8E8E93) }

    @ViewBuilder
    private func listRowWithSwipeActions(_ content: Content) -> some View {
        let base = content
            .swipeActions(edge: .leading, allowsFullSwipe: true) { leadingButtons }
            // Android left swipe: Details · Flag · Delete; a full swipe deletes.
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive) {
                    performDelete()
                } label: {
                    ListPixelSwipeLabel(title: "Delete", systemImage: "trash.fill")
                }
                .tint(.red)
                Button {
                    performToggleFlag()
                } label: {
                    ListPixelSwipeLabel(title: reminder.flagged ? "Unstar" : "Star",
                                        systemImage: reminder.flagged ? "star.slash.fill" : "star.fill")
                }
                .tint(Color(argb: 0xFFFF9500))
                Button(action: onDetails) {
                    ListPixelSwipeLabel(title: "Details", systemImage: "info.circle")
                }
                .tint(grayColor)
            }
        if !isSubtask {
            base.crossScreenReminderDraggable(ref, list: store.list(id: listId))
        } else {
            base
        }
    }

    private var scrollLeadingAction: ScrollSwipeAction? {
        switch leading {
        case .indent:
            guard let indentParentId else { return nil }
            return ScrollSwipeAction(title: "Indent", systemImage: "increase.indent", tint: brownColor) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                    store.indentReminder(reminderId, into: indentParentId)
                }
            }
        case .outdent:
            guard let parentId else { return nil }
            return ScrollSwipeAction(title: "Outdent", systemImage: "decrease.indent", tint: brownColor) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                    store.outdentSubtask(reminderId, from: parentId)
                }
            }
        default:
            return nil
        }
    }

    private var scrollTrailingActions: [ScrollSwipeAction] {
        [
            ScrollSwipeAction(title: "Details", systemImage: "info.circle", tint: grayColor, action: onDetails),
            ScrollSwipeAction(
                title: reminder.flagged ? "Unstar" : "Star",
                systemImage: reminder.flagged ? "star.slash.fill" : "star.fill",
                tint: Color(argb: 0xFFFF9500),
                action: performToggleFlag
            ),
            ScrollSwipeAction(title: "Delete", systemImage: "trash.fill", tint: Color(argb: 0xFFFF453A), isDestructive: true, action: performDelete),
        ]
    }

    private func performToggleFlag() {
        if let parentId { store.toggleSubtaskFlag(reminderId, parentId: parentId) }
        else { store.toggleFlag(reminderId) }
    }

    private func performDelete() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
            if let parentId { store.deleteSubtask(reminderId, from: parentId) }
            else { store.deleteReminder(reminderId) }
        }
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
                .tint(brownColor)
            }
        case .outdent:
            if let parentId {
                Button {
                    withAnimation { store.outdentSubtask(reminderId, from: parentId) }
                } label: {
                    ListPixelSwipeLabel(title: "Outdent", systemImage: "decrease.indent")
                }
                .tint(brownColor)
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
        AppMenuControlGroup {
            Button(action: onDetails) { Label("Details", systemImage: "info.circle") }
            Button(action: performToggleFlag) { flagLabel }
            ContextMenuDeleteButton(action: performDelete)
        }

        AppMenu {
            Button {
                let item = prefilledCountdown()
                pendingCountdownId = item.id
                countdownDraft = CountdownDraft(item: item)
            } label: {
                Label("New Countdown", systemImage: "plus")
            }
            AppMenu {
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

        AppMenu {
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

        if !isSubtask, store.list(id: listId)?.isGrocery == true {
            Button {
                withAnimation { store.moveGroceryReminderToSuggested(reminderId, in: listId) }
            } label: {
                Label("Move to Suggested Category", systemImage: "sparkles")
            }
        }

        AppMenu {
            Button("Today") { setDue(daysFromToday: 0) }
            Button("Tomorrow") { setDue(daysFromToday: 1) }
            Button("Next Week") { setDue(daysFromToday: 7) }
            AppMenuDivider()
            Button("Clear Date") {
                update { $0.dateEnabled = false; $0.timeEnabled = false; $0.dueAt = nil }
            }
        } label: {
            Label("Due Date", systemImage: "calendar")
        }

        Button {
            if !reminder.urgent { UrgentAlarms.requestAuthorizationIfNeeded() }
            update { $0.urgent.toggle() }
        } label: {
            Label(reminder.urgent ? "Remove Urgent" : "Mark as Urgent", systemImage: "bell.badge")
        }

        AppMenuSection {
            if !isSubtask {
                let targets = store.reminderLists
                if !targets.isEmpty {
                    AppMenu {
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
                    AppMenu {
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
            }

            let tags = store.allTags
            if !tags.isEmpty {
                AppMenu {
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

            AppMenu {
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
            } else if leading == .outdent, let parentId {
                Button {
                    withAnimation { store.outdentSubtask(reminderId, from: parentId) }
                } label: {
                    Label("Outdent Reminder", systemImage: "decrease.indent")
                }
            }
        }

        AppMenuSection {
            Button {
                var text = reminder.title
                if !reminder.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text += "\n" + reminder.notes }
                UIPasteboard.general.string = text
                performDelete()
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
            Label("Unstar", systemImage: "star.slash")
        } else {
            Label("Star", systemImage: "star")
        }
    }

    // MARK: - Mutations

    private var currentSectionId: String? {
        let current = reminder.sectionId
        return sections.contains { $0.id == current } ? current : nil
    }

    private func update(_ change: (inout Reminder) -> Void) {
        if let parentId {
            var updated = reminder
            change(&updated)
            withAnimation { store.updateSubtaskReminder(updated, parentId: parentId, in: listId) }
            return
        }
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
            AppForm {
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
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        var updated = reminder
                        updated.dateEnabled = true
                        updated.timeEnabled = includeTime
                        updated.dueAt = includeTime ? date : Calendar.current.startOfDay(for: date)
                        onSave(updated)
                        dismiss()
                    }
                        .appConfirmationButton()
                }
                .pixelHidesGlass()
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: - ScrollView Swipe Row

struct ScrollSwipeAction {
    let title: LocalizedStringKey
    let systemImage: String
    let tint: Color
    var isDestructive: Bool = false
    let action: () -> Void
}

private struct VerticalSwipeLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 4) {
            configuration.icon
                .font(.system(size: 18, weight: .medium))
            configuration.title
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
    }
}

private let scrollSwipeGap: CGFloat = 8

/// 0 → 1 as the swipe distance moves through `start...end`.
private func swipeRevealProgress(_ distance: CGFloat, start: CGFloat, end: CGFloat) -> CGFloat {
    min(max((distance - start) / max(end - start, 1), 0), 1)
}

/// iOS 26 swipe button shape by row height: a wide capsule on a single-line row, a circle on a
/// taller one, and a circle with its title underneath on a tall row.
private struct SwipeButtonMetrics {
    let width: CGFloat
    let height: CGFloat
    let showsTitle: Bool
    let iconSize: CGFloat

    init(rowHeight: CGFloat) {
        if rowHeight < 56 {
            let h = min(max(rowHeight - 12, 30), 40)
            width = (h * 1.4).rounded(); height = h; showsTitle = false; iconSize = 16
        } else if rowHeight <= 88 {
            let d = min(max(rowHeight - 16, 40), 52)
            width = d; height = d; showsTitle = false; iconSize = 19
        } else {
            width = 48; height = 48; showsTitle = true; iconSize = 19
        }
    }
}

struct ScrollSwipeRow<Content: View>: View {
    let rowId: String
    @Binding var activeId: String?
    let dragDisabled: Bool
    let leading: ScrollSwipeAction?
    let trailing: [ScrollSwipeAction]
    @ViewBuilder var content: () -> Content

    init(
        rowId: String,
        activeId: Binding<String?>,
        dragDisabled: Bool = false,
        leading: ScrollSwipeAction? = nil,
        trailing: [ScrollSwipeAction] = [],
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.rowId = rowId
        self._activeId = activeId
        self.dragDisabled = dragDisabled
        self.leading = leading
        self.trailing = trailing
        self.content = content
    }

    @State private var offset: CGFloat = 0
    @State private var baseOffset: CGFloat = 0
    @State private var rowWidth: CGFloat = 340
    @State private var rowHeight: CGFloat = 44
    @State private var crossedFullSwipe = false
    @Environment(\.isPixel) private var isPixel

    private var metrics: SwipeButtonMetrics { SwipeButtonMetrics(rowHeight: rowHeight) }
    private var trailingRestingWidth: CGFloat {
        isPixel ? CGFloat(trailing.count) * 74
            : CGFloat(trailing.count) * (metrics.width + scrollSwipeGap) + scrollSwipeGap
    }
    private var leadingRestingWidth: CGFloat { isPixel ? 82 : metrics.width + scrollSwipeGap * 2 }
    private var leadingFullThreshold: CGFloat { max(rowWidth * 0.45, 132) }
    private var trailingFullThreshold: CGFloat { max(rowWidth * 0.58, trailingRestingWidth + 48) }
    private var hasFullDestructive: Bool {
        trailing.contains(where: \.isDestructive) && -offset >= trailingFullThreshold
    }
    private var hasFullLeading: Bool {
        leading != nil && offset >= leadingFullThreshold
    }

    var body: some View {
        ZStack {
            if isPixel {
                if let leading, offset > 0.5 {
                    HStack(spacing: 0) {
                        actionButton(leading, width: offset) {
                            triggerAndClose(leading.action)
                        }
                        Spacer(minLength: 0)
                    }
                }

                if !trailing.isEmpty, offset < -0.5 {
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        trailingStrip(totalWidth: -offset)
                    }
                }
            } else {
                if let leading, offset > 0.5 {
                    liquidLeading(leading, distance: offset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !trailing.isEmpty, offset < -0.5 {
                    liquidTrailing(distance: -offset)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .offset(x: offset)
                .simultaneousGesture(
                    TapGesture().onEnded {
                        if offset != 0 { close() }
                    },
                    including: offset != 0 ? .all : .subviews
                )
        }
        .clipped()
        .background(
            HorizontalPanBridge(
                dragDisabled: dragDisabled,
                canSwipeRight: leading != nil || offset < 0,
                canSwipeLeft: !trailing.isEmpty || offset > 0,
                onBegan: { size in
                    if size.width > 1 { rowWidth = size.width }
                    if size.height > 1 { rowHeight = size.height }
                    baseOffset = offset
                    crossedFullSwipe = false
                    if activeId != rowId { activeId = rowId }
                },
                onChanged: { dx in
                    updateOffset(forTranslationX: dx)
                },
                onEnded: { velocityX in
                    finishSwipe(velocityX: velocityX)
                }
            )
        )
        .onChange(of: activeId) { _, newId in
            if newId != rowId, offset != 0 {
                close()
            }
        }
        .onChange(of: dragDisabled) { _, disabled in
            if disabled, offset != 0 {
                close()
            }
        }
    }

    @ViewBuilder
    private func trailingStrip(totalWidth: CGFloat) -> some View {
        let fullDelete = hasFullDestructive
        HStack(spacing: 0) {
            ForEach(Array(trailing.enumerated()), id: \.offset) { _, item in
                let width: CGFloat = if fullDelete {
                    item.isDestructive ? totalWidth : 0
                } else {
                    totalWidth / CGFloat(max(trailing.count, 1))
                }
                if width > 0.5 {
                    actionButton(item, width: width) {
                        triggerAndClose(item.action)
                    }
                }
            }
        }
        .frame(width: totalWidth)
        .clipped()
        .animation(.spring(response: 0.22, dampingFraction: 0.85), value: fullDelete)
    }

    /// Pixel skin: full-height bevel-free tiles that share the revealed width.
    private func actionButton(_ item: ScrollSwipeAction, width: CGFloat, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            ListPixelSwipeLabel(title: item.title, systemImage: item.systemImage)
                .labelStyle(VerticalSwipeLabelStyle())
                .foregroundStyle(.white)
                .frame(width: max(width, 0)).frame(maxHeight: .infinity)
                .background(item.tint)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clipped()
    }

    // MARK: iOS 26 swipe actions

    /// iOS 26 / Android `SwipeableListRow`: buttons sit at fixed slots from the trailing edge and are
    /// uncovered by the sliding row; each grows in turn (edge button first) with a small pop, the edge
    /// button stretches past the resting width, and past the full-swipe point the others give way
    /// while the destructive one fills the space with its icon riding the leading edge.
    private func liquidTrailing(distance d: CGFloat) -> some View {
        let m = metrics
        let g = scrollSwipeGap
        let n = trailing.count
        let stretch = max(0, d - trailingRestingWidth)
        let full = hasFullDestructive
        return ZStack(alignment: .trailing) {
            ForEach(Array(trailing.enumerated()), id: \.offset) { index, item in
                let k = CGFloat(n - 1 - index)
                let isEdge = index == n - 1
                let fills = full && item.isDestructive
                let progress = swipeRevealProgress(d, start: 12 + k * (m.width + g), end: (k + 1) * (m.width + g) + g)
                let width = fills ? max(d - g * 2, m.width) : (isEdge ? m.width + stretch : m.width)
                let fromEdge = (fills || isEdge) ? g : g + k * (m.width + g) + stretch
                liquidButton(item, width: width, progress: fills ? 1 : progress,
                             hidden: full && !item.isDestructive,
                             iconAlignment: fills ? .leading : .center) {
                    triggerAndClose(item.action)
                }
                .offset(x: -fromEdge)
            }
        }
        .frame(width: d, alignment: .trailing)
        .frame(maxHeight: .infinity)
        .clipped()
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: full)
    }

    private func liquidLeading(_ item: ScrollSwipeAction, distance d: CGFloat) -> some View {
        let m = metrics
        let g = scrollSwipeGap
        let full = hasFullLeading
        let progress = swipeRevealProgress(d, start: 12, end: m.width + g * 2)
        return ZStack(alignment: .leading) {
            liquidButton(item, width: max(m.width, d - g * 2), progress: full ? 1 : progress, hidden: false,
                         iconAlignment: full ? .trailing : .center) {
                triggerAndClose(item.action)
            }
            .offset(x: g)
        }
        .frame(width: d, alignment: .leading)
        .frame(maxHeight: .infinity)
        .clipped()
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: full)
    }

    private func liquidButton(_ item: ScrollSwipeAction, width: CGFloat, progress p: CGFloat, hidden: Bool,
                              iconAlignment: Alignment, onTap: @escaping () -> Void) -> some View {
        let m = metrics
        let eased = 1 - (1 - p) * (1 - p)
        let scale: CGFloat = hidden ? 0.01 : (p <= 0 ? 0.01 : 0.16 + 0.84 * eased)
        let popped = p >= 0.95
        return Button(action: onTap) {
            VStack(spacing: 5) {
                ZStack(alignment: iconAlignment) {
                    Capsule(style: .continuous).pixelFill(item.tint)
                    Image(systemName: item.systemImage)
                        .font(.system(size: m.iconSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, iconAlignment == .center ? 0 : 14)
                }
                .frame(width: width, height: m.height)
                if m.showsTitle {
                    Text(item.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            // Android `listPopSpring`: a slight bounce once the button is fully out.
            .scaleEffect(popped ? 1 : 0.95)
            .animation(.spring(response: 0.28, dampingFraction: 0.55), value: popped)
            .scaleEffect(scale)
            .opacity(hidden ? 0 : min(1, p * 1.4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!hidden && p > 0.5)
        .accessibilityLabel(Text(item.title))
    }

    private func updateOffset(forTranslationX dx: CGFloat) {
        var raw = baseOffset + dx
        if leading == nil, raw > 0 { raw = 0 }
        if trailing.isEmpty, raw < 0 { raw = 0 }

        if raw > leadingFullThreshold {
            raw = leadingFullThreshold + (raw - leadingFullThreshold) * 0.35
        } else if raw < -trailingFullThreshold {
            raw = -trailingFullThreshold + (raw + trailingFullThreshold) * 0.35
        }

        let nowFull = (leading != nil && raw >= leadingFullThreshold)
            || (trailing.contains(where: \.isDestructive) && raw <= -trailingFullThreshold)
        if nowFull != crossedFullSwipe {
            crossedFullSwipe = nowFull
            UIImpactFeedbackGenerator(style: nowFull ? .medium : .light).impactOccurred()
        }
        offset = raw
    }

    private func finishSwipe(velocityX: CGFloat) {
        let projected = offset + velocityX * 0.08
        if let leading, offset >= leadingFullThreshold || (baseOffset == 0 && projected >= leadingFullThreshold * 1.1) {
            triggerAndClose(leading.action)
            return
        }
        if let destructive = trailing.last(where: \.isDestructive),
           -offset >= trailingFullThreshold || (baseOffset == 0 && -projected >= trailingFullThreshold * 1.1) {
            triggerAndClose(destructive.action)
            return
        }

        let target: CGFloat
        if offset > 0, leading != nil {
            target = (offset > leadingRestingWidth * 0.45 || velocityX > 320) ? leadingRestingWidth : 0
        } else if offset < 0, !trailing.isEmpty {
            target = (-offset > trailingRestingWidth * 0.38 || velocityX < -320) ? -trailingRestingWidth : 0
        } else {
            target = 0
        }

        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            offset = target
        }
        if target == 0, activeId == rowId {
            activeId = nil
        }
    }

    private func triggerAndClose(_ action: @escaping () -> Void) {
        close()
        action()
    }

    private func close() {
        withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
            offset = 0
        }
        if activeId == rowId {
            activeId = nil
        }
    }
}

private struct HorizontalPanBridge: UIViewRepresentable {
    let dragDisabled: Bool
    let canSwipeRight: Bool
    let canSwipeLeft: Bool
    let onBegan: (CGSize) -> Void
    let onChanged: (CGFloat) -> Void
    let onEnded: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> PanAnchorView {
        let view = PanAnchorView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: PanAnchorView, context: Context) {
        context.coordinator.parent = self
        view.coordinator = context.coordinator
        view.attachIfNeeded()
    }

    static func dismantleUIView(_ view: PanAnchorView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class PanAnchorView: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                coordinator?.detach()
            } else {
                attachIfNeeded()
            }
        }

        func attachIfNeeded() {
            coordinator?.attach(anchor: self)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HorizontalPanBridge
        private weak var anchorView: UIView?
        private weak var lastSuperview: UIView?
        private weak var attachedHost: UIView?
        private weak var hostScrollView: UIScrollView?
        private var pan: UIPanGestureRecognizer?

        init(parent: HorizontalPanBridge) {
            self.parent = parent
        }

        func attach(anchor: UIView) {
            anchorView = anchor
            if anchor.superview === lastSuperview, attachedHost != nil, pan != nil {
                return
            }
            var candidate = anchor.superview
            var contextHost: UIView?
            var fallbackHost: UIView? = anchor.superview
            var scroll: UIScrollView?
            while let view = candidate {
                if let s = view as? UIScrollView {
                    scroll = s
                    break
                }
                if view.hasAppMenuInteraction {
                    contextHost = view
                }
                fallbackHost = view
                candidate = view.superview
            }
            hostScrollView = scroll
            let targetHost = contextHost ?? fallbackHost
            guard let host = targetHost else { return }
            lastSuperview = anchor.superview
            if attachedHost === host, pan != nil { return }
            detach()

            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            recognizer.maximumNumberOfTouches = 1
            // Two-finger trackpad swipes (iPad trackpad, Mac) arrive as scroll events, not touches.
            recognizer.allowedScrollTypesMask = .continuous
            recognizer.delegate = self
            host.addGestureRecognizer(recognizer)
            attachedHost = host
            pan = recognizer
        }

        func detach() {
            if let pan, let host = attachedHost {
                host.removeGestureRecognizer(pan)
            }
            pan = nil
            attachedHost = nil
            lastSuperview = nil
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard !parent.dragDisabled,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let anchor = anchorView, anchor.window != nil,
                  let host = gestureRecognizer.view else { return false }

            let locationInAnchor = pan.location(in: anchor)
            guard anchor.bounds.contains(locationInAnchor) else { return false }

            let velocity = pan.velocity(in: host)
            guard abs(velocity.x) > abs(velocity.y) * 1.25 else { return false }

            // Preserve the system back-swipe gesture from the leading screen edge.
            if let window = anchor.window, pan.location(in: window).x < 22, velocity.x > 0 {
                return false
            }
            if velocity.x > 0 && !parent.canSwipeRight { return false }
            if velocity.x < 0 && !parent.canSwipeLeft { return false }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let host = recognizer.view else { return }
            switch recognizer.state {
            case .began:
                if let scrollPan = hostScrollView?.panGestureRecognizer, scrollPan.isEnabled {
                    scrollPan.isEnabled = false
                    scrollPan.isEnabled = true
                }
                parent.onBegan(anchorView?.bounds.size ?? .zero)
            case .changed:
                parent.onChanged(recognizer.translation(in: host).x)
            case .ended, .cancelled, .failed:
                parent.onEnded(recognizer.velocity(in: host).x)
            default:
                break
            }
        }
    }
}

extension View {
    /// Android reminder row gestures: right swipe (indent / reschedule), left swipe
    /// (Details · Flag · Delete, full swipe deletes) and the long-press menu.
    func reminderRowActions(_ ref: ReminderRef, indentParentId: String? = nil,
                            leading: ReminderLeadingSwipe = .indent,
                            scrollSwipe: Binding<String?>? = nil,
                            dragDisabled: Bool = false,
                            onDetails: @escaping () -> Void) -> some View {
        modifier(ReminderRowActions(
            ref: ref,
            indentParentId: indentParentId,
            leading: leading,
            scrollSwipe: scrollSwipe,
            dragDisabled: dragDisabled,
            onDetails: onDetails
        ))
    }

    /// Subtask row gestures inside ScrollView: right swipe Outdent, left swipe Details · Flag · Delete,
    /// and the long-press menu.
    func subtaskRowActions(_ subtask: ReminderSubtask, parentId: String, listId: String,
                           scrollSwipe: Binding<String?>? = nil,
                           dragDisabled: Bool = false,
                           onDetails: @escaping () -> Void) -> some View {
        var r = subtask.details ?? Reminder(title: subtask.title)
        r.id = subtask.id
        r.title = subtask.title
        r.completed = subtask.completed
        r.subtasks = []
        let ref = ReminderRef(listId: listId, reminder: r)
        return modifier(ReminderRowActions(
            ref: ref,
            parentId: parentId,
            indentParentId: nil,
            leading: .outdent,
            scrollSwipe: scrollSwipe,
            dragDisabled: dragDisabled,
            onDetails: onDetails
        ))
    }
}
