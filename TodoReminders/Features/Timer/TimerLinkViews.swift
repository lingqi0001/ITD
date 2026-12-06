import SwiftUI
import UniformTypeIdentifiers

// MARK: - Header above the dial (Android TimerLinkHeader)

/// Centered Liquid Glass capsule above the countdown / stopwatch dial. Shows the linked item, or for
/// a few seconds a toast in its place ("Logged 25 min to …", "Not logged: under 30 s", …).
/// Hidden in full screen, as on Android.
@MainActor
struct TimerLinkHeader: View {
    let mode: TimerMode
    var fullscreen = false

    var body: some View {
        if !fullscreen { TimerLinkHeaderContent(mode: mode) }
    }
}

/// Hugs its content up to `maxWidth`. `.frame(maxWidth:)` alone stretches to the cap, which left the
/// link capsule 300pt wide around a short label.
private struct CappedWidth: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(.unspecified).width
        let width = min(ideal, maxWidth, proposal.width ?? maxWidth)
        return child.sizeThatFits(ProposedViewSize(width: width, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// What the link picker is opened for (Android onOpenPicker(add, target)).
struct TimerLinkPickerRequest: Identifiable {
    let id = UUID()
    var adding = false
    var target: TimerLink? = nil
}

@MainActor
private struct TimerLinkHeaderContent: View {
    let mode: TimerMode
    @EnvironmentObject private var store: TimerStore
    @State private var picker: TimerLinkPickerRequest?
    @State private var sourceLink: TimerLink?
    @State private var logLink: TimerLink?
    @State private var dropTargeted = false
    @State private var replaceTargeted = false
    @State private var addTargeted = false
    @State private var pendingDrop: TimerLink?
    @ObservedObject private var crossDrag = CrossScreenDrag.shared
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    /// Android toast lifetime and the age after which a logged entry is no longer announced.
    private static let toastSeconds: UInt64 = 5
    private static let toastMaxAgeMs: Int64 = 10 * 60_000

    private enum Toast {
        case short(TimerShortNotice)
        case restored
        case completion(TimerReminderCompletion)
        case record([TimeLogEntry])

        var key: String {
            switch self {
            case .short(let n): "short-\(n.id)"
            case .restored: "restored"
            case .completion(let n): "completion-\(n.id)-\(n.completed)"
            case .record(let entries): "record-\(entries.first?.id ?? "")"
            }
        }
    }

    /// Android priority: short-run notice, restored, reminder completion, logged record.
    private var toast: Toast? {
        if let notice = store.shortTimerNotice, notice.mode == mode { return .short(notice) }
        if store.restoredMode == mode { return .restored }
        if mode == .countdown, let notice = store.reminderCompletionNotice { return .completion(notice) }
        if let first = store.lastRecordGroup.first, first.mode == mode { return .record(store.lastRecordGroup) }
        return nil
    }

    var body: some View {
        let current = toast
        ZStack {
            if let dragLink = crossDrag.active?.timerLink {
                crossDragDropRow(for: dragLink)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else if let current {
                toastView(current)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                chip
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
        .animation(.easeInOut(duration: 0.2), value: current?.key)
        .animation(.snappy(duration: 0.22), value: crossDrag.active?.id)
        // Arriving on Timer with drag state left over from a press that never became a drag.
        .onAppear { crossDrag.healIfStale() }
        .task(id: current?.key) { await autoDismiss(current) }
        .sheet(item: $picker) { request in
            TimerLinkPickerSheet(mode: mode, current: request.target, adding: request.adding).appStores()
        }
        .timerLinkSource($sourceLink)
        .sheet(item: $logLink) { link in
            NavigationStack {
                TimerLinkDetailView(link: link)
                    .navigationTitle("Logged Time").navigationBarTitleDisplayMode(.inline)
                    .menusPixelPage()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { logLink = nil }.appConfirmationButton() }
                    .pixelHidesGlass() }
            }
            .appStores()
        }
        .confirmationDialog("Choose Link to Change", isPresented: Binding(
            get: { pendingDrop != nil }, set: { if !$0 { pendingDrop = nil } }
        ), titleVisibility: .visible) {
            ForEach(store.links(for: mode)) { item in
                Button(item.titleSnapshot) {
                    if let replacement = pendingDrop { store.replaceLink(mode, target: item, replacement: replacement) }
                    pendingDrop = nil
                }
            }
            Button("Add Link") {
                if let link = pendingDrop { store.addLink(mode, link) }
                pendingDrop = nil
            }
            Button("Cancel", role: .cancel) { pendingDrop = nil }
        }
    }

    // MARK: Chip

    private var links: [TimerLink] { store.links(for: mode) }

    @ViewBuilder private var chip: some View {
        if isPixel { pixelChip } else { glassChip }
    }

    /// Android TimerLinkChip, pixel branch: a raised bevelled panel with bitmap type and a square "+N" chip.
    private var pixelChip: some View {
        let link = store.link(for: mode)
        return CappedWidth(maxWidth: 300) { HStack(spacing: 0) {
            if link == nil {
                Button { picker = TimerLinkPickerRequest() } label: { pixelChipLabel(link) }
                    .buttonStyle(.plain)
            } else {
                AppMenu { linkMenu } label: { pixelChipLabel(link) }
                    .buttonStyle(.plain)
            }
            if let link {
                Button { store.removeLink(mode, target: link) } label: {
                    PixelSymbol("xmark", color: px.inkDim, rows: 7)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Unlink")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, link != nil ? 2 : 14)
        .frame(height: 40) }
        .background(PixelPanelBackground(style: .raised, fill: dropTargeted ? px.panelHi : nil, shadow: true))
        .animation(.snappy, value: dropTargeted)
        .dropDestination(for: String.self) { values, _ in
            guard let link = values.first.flatMap(TimerDropLink.read) else { return false }
            handleDrop(link)
            return true
        } isTargeted: { dropTargeted = $0 }
    }

    private func pixelChipLabel(_ link: TimerLink?) -> some View {
        let title = link.map { $0.titleSnapshot.isEmpty ? String(localized: "Untitled") : $0.titleSnapshot }
            ?? (dropTargeted ? String(localized: "Drop to Link") : String(localized: "Link Item"))
        return HStack(spacing: 8) {
            PixelSymbol(link?.kind.icon ?? "link", color: link?.color ?? px.inkDim, rows: 8)
            ViewThatFits(in: .horizontal) {
                PixelChromeText(title, color: link == nil ? px.inkDim : px.ink, rows: 10, cell: 2)
                PixelChromeText(title, color: link == nil ? px.inkDim : px.ink, rows: 10, cell: 2, fit: true)
            }
            .layoutPriority(-1)
            if let link { pixelDetail(link) }
            if links.count > 1 {
                PixelChromeText("+\(links.count - 1)", rows: 8, cell: 1.5)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .pixelChip(fill: px.panelShade)
            }
        }
        .contentShape(Rectangle())
        .frame(height: 40)
    }

    @ViewBuilder
    private func pixelDetail(_ link: TimerLink) -> some View {
        let canRunOver = mode == .stopwatch && store.stopwatch.running && !link.allDay && link.endDate != nil
        if canRunOver {
            TimelineView(.periodic(from: .now, by: 15)) { context in
                pixelDetailLabel(link, now: context.date)
            }
        } else {
            pixelDetailLabel(link, now: nil)
        }
    }

    @ViewBuilder
    private func pixelDetailLabel(_ link: TimerLink, now: Date?) -> some View {
        let detail = timerLinkDetailString(link, overtimeAt: now)
        if !detail.isEmpty {
            PixelChromeText(detail, color: px.inkDim, rows: 8, cell: 1.5)
                .fixedSize()
        }
    }

    private var glassChip: some View {
        let link = store.link(for: mode)
        return CappedWidth(maxWidth: 300) { HStack(spacing: 0) {
            if link == nil {
                Button { picker = TimerLinkPickerRequest() } label: { chipLabel(link) }
                    .buttonStyle(.plain)
            } else {
                AppMenu { linkMenu } label: { chipLabel(link) }
                    .buttonStyle(.plain)
            }
            if let link {
                Button { store.removeLink(mode, target: link) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Unlink")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, link != nil ? 4 : 16)
        .frame(height: 40) }
        .background {
            if dropTargeted { Capsule().pixelFill(Color.accentColor.opacity(0.22)) }
        }
        .reminderGlass(cornerRadius: 20)
        .scaleEffect(dropTargeted ? 1.04 : 1)
        .animation(.snappy, value: dropTargeted)
        .dropDestination(for: String.self) { values, _ in
            guard let link = values.first.flatMap(TimerDropLink.read) else { return false }
            handleDrop(link)
            return true
        } isTargeted: { dropTargeted = $0 }
    }

    private func chipLabel(_ link: TimerLink?) -> some View {
        HStack(spacing: 7) {
            Image(systemName: link?.kind.icon ?? "link")
                .font(.system(size: 14))
                .foregroundStyle(link?.color ?? Color.secondary)
            Text(link.map { $0.titleSnapshot.isEmpty ? String(localized: "Untitled") : $0.titleSnapshot }
                 ?? (dropTargeted ? String(localized: "Drop to Link") : String(localized: "Link Item")))
                .font(.system(size: 15))
                .foregroundStyle(link == nil ? Color.secondary : Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)
            if let link { detailText(link) }
            if links.count > 1 {
                Text("+\(links.count - 1)")
                    .font(.system(size: 12))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .pixelAwareBackground(Color.secondary.opacity(0.16), in: Capsule())
            }
        }
        .contentShape(Rectangle())
        .frame(height: 40)
    }

    /// Time range of the linked occurrence, plus "+N min" while the stopwatch runs past an event's end.
    @ViewBuilder
    private func detailText(_ link: TimerLink) -> some View {
        let canRunOver = mode == .stopwatch && store.stopwatch.running && !link.allDay && link.endDate != nil
        if canRunOver {
            TimelineView(.periodic(from: .now, by: 15)) { context in
                detailLabel(link, now: context.date)
            }
        } else {
            detailLabel(link, now: nil)
        }
    }

    @ViewBuilder
    private func detailLabel(_ link: TimerLink, now: Date?) -> some View {
        let range = timerLinkTimeRange(link)
        let overtime: String? = {
            guard let now, let end = link.endDate else { return nil }
            let minutes = Int(now.timeIntervalSince(end) / 60)
            return minutes > 0 ? String(localized: "+\(minutes) min") : nil
        }()
        let detail = [range, overtime].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        if !detail.isEmpty {
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    // MARK: Menu (Android GlasmioCascadingMenu)

    @ViewBuilder
    private var linkMenu: some View {
        if links.count == 1, let current = links.first {
            itemActions(current)
        }
        if links.count > 1 {
            ForEach(links) { item in
                AppMenu {
                    itemActions(item)
                } label: {
                    Label(item.titleSnapshot, systemImage: item.kind.icon)
                }
            }
        }
        AppMenuSection {
            Button { picker = TimerLinkPickerRequest(adding: true) } label: {
                Label("Add Link", systemImage: "link.badge.plus")
            }
            if mode == .countdown, links.contains(where: { $0.kind == .reminder }) {
                Button { store.setCompleteReminderOnFinish(!store.completeReminderOnFinish) } label: {
                    if store.completeReminderOnFinish {
                        Label("Complete When Finished", systemImage: "checkmark")
                    } else {
                        Text("Complete When Finished")
                    }
                }
            }
            if links.count > 1 {
                Button(role: .destructive) { store.unlinkAll(mode) } label: {
                    Label("Unlink All", systemImage: "link.slash")
                }
            }
        }
    }

    @ViewBuilder
    private func itemActions(_ item: TimerLink) -> some View {
        Button { sourceLink = item } label: {
            Label(viewTitle(item), systemImage: links.count > 1 ? "eye" : item.kind.icon)
        }
        Button { picker = TimerLinkPickerRequest(target: item) } label: {
            Label("Change", systemImage: "arrow.triangle.2.circlepath")
        }
        Button { logLink = item } label: {
            Label("Logged Time", systemImage: "clock.arrow.circlepath")
        }
        Button(role: .destructive) { store.removeLink(mode, target: item) } label: {
            Label("Unlink", systemImage: "link.slash")
        }
    }

    private func viewTitle(_ link: TimerLink) -> LocalizedStringKey {
        switch link.kind {
        case .event: "View Event"
        case .reminder: "View Reminder"
        case .countdown: "View Countdown"
        case .course: "View Course"
        }
    }

    /// Android drop handling: link when empty, replace a single link, ask which one when several.
    private func handleDrop(_ link: TimerLink) {
        let linked = links
        if linked.contains(where: { $0.sameTarget(link) }) { return }
        switch linked.count {
        case 0: store.setLink(mode, link)
        case 1: store.replaceLink(mode, target: linked[0], replacement: link)
        default: pendingDrop = link
        }
    }

    private func handleAddDrop(_ link: TimerLink) {
        if !links.contains(where: { $0.sameTarget(link) }) {
            store.addLink(mode, link)
        }
    }

    /// Prominent drop capsules revealed while dragging a reminder or event across the app (Android TimerLinkUi).
    @ViewBuilder
    private func crossDragDropRow(for fallbackLink: TimerLink) -> some View {
        if links.isEmpty {
            dropCapsule(
                title: String(localized: "Drop to Link"),
                hovered: $replaceTargeted,
                fallback: fallbackLink,
                action: handleDrop
            )
        } else {
            HStack(spacing: 8) {
                dropCapsule(
                    title: String(localized: "Change Link"),
                    hovered: $replaceTargeted,
                    fallback: fallbackLink,
                    action: handleDrop
                )
                dropCapsule(
                    title: String(localized: "Add Link"),
                    hovered: $addTargeted,
                    fallback: fallbackLink,
                    action: handleAddDrop
                )
            }
        }
    }

    private func dropCapsule(
        title: String,
        hovered: Binding<Bool>,
        fallback: TimerLink,
        action: @escaping (TimerLink) -> Void
    ) -> some View {
        let targeted = hovered.wrappedValue
        return Group {
            if isPixel {
                PixelChromeText(title, color: px.ink, rows: 10, cell: 2, fit: true)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 56, maxHeight: 56)
                    .background(PixelPanelBackground(style: .raised, fill: targeted ? px.panelHi : nil, shadow: true))
            } else {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 58, maxHeight: 58)
                    .background {
                        if targeted { Capsule().pixelFill(Color.accentColor.opacity(0.22)) }
                    }
                    .reminderGlass(cornerRadius: 29)
            }
        }
        .scaleEffect(targeted ? 1.04 : 1)
        .animation(.snappy(duration: 0.18), value: targeted)
        .crossScreenDropTarget(
            operation: .copy,
            accepts: { $0.timerLink != nil },
            onHoverChanged: { hovered.wrappedValue = $0 },
            onDrop: { payload, _ in
                let link = payload.timerLink ?? fallback
                action(link)
                hovered.wrappedValue = false
                return true
            }
        )
        .dropDestination(for: String.self) { values, _ in
            guard let link = values.first.flatMap(TimerDropLink.read) ?? CrossScreenDrag.shared.active?.timerLink else {
                return false
            }
            action(link)
            hovered.wrappedValue = false
            CrossScreenDrag.shared.markExternalCommit()
            return true
        } isTargeted: { hovered.wrappedValue = $0 }
    }

    // MARK: Toasts

    @ViewBuilder
    private func toastView(_ toast: Toast) -> some View {
        if isPixel { pixelToastView(toast) } else { glassToastView(toast) }
    }

    /// Android pixel toasts: the same messages on a raised bevelled panel, actions in the accent colour.
    @ViewBuilder
    private func pixelToastView(_ toast: Toast) -> some View {
        switch toast {
        case .short:
            TimerPixelToast(lines: [String(localized: "Not logged: under 30 s")], action: String(localized: "Log"),
                            onAction: { store.logShortRun() }, onDismiss: { store.dismissShortNotice() })
        case .restored:
            TimerPixelToast(lines: [String(localized: "Previous timer restored")], onDismiss: { store.dismissRestoredNotice() })
        case .completion(let notice):
            let title = notice.link.titleSnapshot
            TimerPixelToast(
                lines: [notice.completed ? String(localized: "Completed “\(title)”") : String(localized: "Complete “\(title)”?")],
                action: notice.completed ? String(localized: "Undo") : String(localized: "Reminder.Complete"),
                onAction: { notice.completed ? store.undoReminderCompletion() : store.completePendingReminder() },
                onDismiss: { store.dismissReminderCompletion() })
        case .record(let entries):
            let lines: [String] = entries.count > 1
                ? [String(localized: "Time logged to \(entries.count) items")]
                : [String(localized: "Logged \(timerLogWords(entries.first?.activeMs ?? 0)) to “\(entries.first?.link.titleSnapshot ?? "")”")]
            TimerPixelToast(lines: lines, action: String(localized: "Undo"),
                            onAction: { store.undoLastRecord() }, onDismiss: { store.dismissLogToast() })
        }
    }

    @ViewBuilder
    private func glassToastView(_ toast: Toast) -> some View {
        switch toast {
        case .short:
            toastCapsule(message: Text("Not logged: under 30 s"), action: Text("Log"),
                         onAction: { store.logShortRun() }, onDismiss: { store.dismissShortNotice() })
        case .restored:
            Button { store.dismissRestoredNotice() } label: {
                Text("Previous timer restored")
                    .font(.system(size: 15))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 18)
                    .frame(height: 40)
            }
            .buttonStyle(.plain)
            .reminderGlass(cornerRadius: 20)
        case .completion(let notice):
            let title = notice.link.titleSnapshot
            toastCapsule(message: notice.completed ? Text("Completed “\(title)”") : Text("Complete “\(title)”?"),
                         action: notice.completed ? Text("Undo") : Text("Reminder.Complete"),
                         onAction: { notice.completed ? store.undoReminderCompletion() : store.completePendingReminder() },
                         onDismiss: { store.dismissReminderCompletion() })
        case .record(let entries):
            let message: Text = entries.count > 1
                ? Text("Time logged to \(entries.count) items")
                : Text("Logged \(timerLogWords(entries.first?.activeMs ?? 0)) to “\(entries.first?.link.titleSnapshot ?? "")”")
            toastCapsule(icon: "checkmark", message: message, action: Text("Undo"),
                         onAction: { store.undoLastRecord() }, onDismiss: { store.dismissLogToast() })
        }
    }

    private func toastCapsule(icon: String? = nil, message: Text, action: Text,
                              onAction: @escaping () -> Void, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color(argb: 0xFF34C759))
            }
            message
                .font(.system(size: 15))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onAction) {
                action.font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(minHeight: 40)
        .frame(maxWidth: 340)
        .contentShape(Rectangle())
        .onTapGesture(perform: onDismiss)
        .reminderGlass(cornerRadius: 20)
    }

    private func autoDismiss(_ toast: Toast?) async {
        guard let toast else { return }
        if case .record(let entries) = toast, let first = entries.first,
           TimerClock.nowMs() - first.createdAt > Self.toastMaxAgeMs {
            store.dismissLogToast()
            return
        }
        // A completion still waiting for "Complete" stays until answered, as on Android.
        if case .completion(let notice) = toast, !notice.completed { return }
        try? await Task.sleep(nanoseconds: Self.toastSeconds * 1_000_000_000)
        guard !Task.isCancelled else { return }
        switch toast {
        case .short: store.dismissShortNotice()
        case .restored: store.dismissRestoredNotice()
        case .completion: store.dismissReminderCompletion()
        case .record: store.dismissLogToast()
        }
    }
}

/// "10:00 – 11:00", with "Dec 1, " for another day and "All-day" for all-day items (Android timerLinkTimeRange).
func timerLinkTimeRange(_ link: TimerLink) -> String {
    if link.allDay { return String(localized: "All-day") }
    guard let start = link.startDate else { return "" }
    let end = link.endDate ?? start
    let prefix = Calendar.current.isDateInToday(start) ? "" : start.formatted(.dateTime.month(.abbreviated).day()) + " "
    return prefix + start.formatted(date: .omitted, time: .shortened) + "–" + end.formatted(date: .omitted, time: .shortened)
}

// MARK: - Opening the linked item (Android View Event / Reminder / Countdown)

private struct TimerLinkSourceModifier: ViewModifier {
    @Binding var link: TimerLink?
    @EnvironmentObject private var countdownStore: CountdownStore

    func body(content: Content) -> some View {
        content.sheet(item: $link) { link in
            Group {
                switch link.kind {
                case .event:
                    CalendarEventEditorView(mode: .edit(eventId: link.targetId))
                case .reminder:
                    ReminderEditorView(mode: .edit(reminderId: link.targetId))
                case .countdown:
                    NavigationStack {
                        if countdownStore.item(id: link.targetId) != nil {
                            CountdownItemDetailView(route: .own(link.targetId))
                        } else {
                            ContentUnavailableView("Countdown Deleted", systemImage: "trash")
                        }
                    }
                case .course:
                    CourseNavigator(initial: .detail(link.targetId), inSheet: true)
                }
            }
            .appStores()
        }
    }
}

extension View {
    func timerLinkSource(_ link: Binding<TimerLink?>) -> some View {
        modifier(TimerLinkSourceModifier(link: link))
    }
}

// MARK: - Picker (Android TimerLinkPickerSheet)

/// Events / Reminders / Countdowns / Courses picker. Single mode links, changes (`current`) or adds
/// (`adding`); multiple mode (timer shortcuts) collects a selection and hands it to `onSelect`.
@MainActor
struct TimerLinkPickerSheet: View {
    let mode: TimerMode
    var current: TimerLink?
    var adding: Bool
    var allowsMultiple: Bool
    var onSelect: (([TimerLink]) -> Void)?

    @EnvironmentObject private var timerStore: TimerStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @EnvironmentObject private var courseStore: CourseStore
    @Environment(\.dismiss) private var dismiss
    @State private var kind: TimerLinkKind
    @State private var query = ""
    @State private var eventDate: Date?
    @State private var showDatePicker = false
    @State private var selected: [TimerLink]

    init(mode: TimerMode, current: TimerLink? = nil, adding: Bool = false,
         initialSelection: Set<TimerLink> = [], allowsMultiple: Bool = false,
         onSelect: (([TimerLink]) -> Void)? = nil) {
        self.mode = mode
        self.current = current
        self.adding = adding
        self.allowsMultiple = allowsMultiple
        self.onSelect = onSelect
        _kind = State(initialValue: current?.kind ?? .event)
        _selected = State(initialValue: initialSelection.sorted { $0.titleSnapshot < $1.titleSnapshot })
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var selectedLinks: [TimerLink] { allowsMultiple ? selected : timerStore.links(for: mode) }

    private var title: Text {
        if allowsMultiple { return Text("Link Items") }
        if let current { return Text("Change “\(current.titleSnapshot)”") }
        return Text("Link To")
    }

    var body: some View {
        NavigationStack {
            List {
                switch kind {
                case .event: eventSections
                case .reminder: reminderSections
                case .countdown: countdownSection
                case .course: courseSection
                }
                if !adding, !allowsMultiple, let current {
                    Section {
                        Button("Don’t Link", role: .destructive) { pick(nil, replacing: current) }
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("Category", selection: $kind) {
                    ForEach(TimerLinkKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(Color(.systemGroupedBackground))
            }
            .timerPixelSurface()
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search items"))
            .navigationTitle(title)
            .menusPixelPage()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                        .tint(.primary)
                        .keyboardShortcut(.cancelAction)
                }
                .pixelHidesGlass()
                if allowsMultiple {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { onSelect?(selected); dismiss() } label: { Image(systemName: "checkmark") }
                            .appConfirmationButton()
                            .accessibilityLabel("Done")
                    }
                    .pixelHidesGlass()
                }
            }
        }
    }

    // MARK: Events

    private enum EventGroup: Hashable {
        case now, later, earlier, allDay, search

        var title: LocalizedStringKey {
            switch self {
            case .now: "Happening Now"
            case .later: "Later Today"
            case .earlier: "Earlier Today"
            case .allDay: "All-Day"
            case .search: "Within 7 Days"
            }
        }
    }

    private func occurrences(on day: Date) -> [EventOccurrence] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: day)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return calendarStore.occurrences(from: start, to: end).sorted { $0.start < $1.start }
    }

    private var eventGroups: [(EventGroup, [EventOccurrence])] {
        let q = trimmedQuery
        func matches(_ occ: EventOccurrence) -> Bool { q.isEmpty || occ.event.title.localizedCaseInsensitiveContains(q) }
        if let eventDate {
            return [(EventGroup.search, occurrences(on: eventDate).filter(matches))].filter { !$0.1.isEmpty }
        }
        if !q.isEmpty {
            let cal = Calendar.current
            let today = cal.startOfDay(for: Date())
            let from = cal.date(byAdding: .day, value: -7, to: today) ?? today
            let to = cal.date(byAdding: .day, value: 8, to: today) ?? today
            var seen = Set<String>()
            let hits = calendarStore.occurrences(from: from, to: to)
                .filter(matches)
                .filter { seen.insert($0.id).inserted }
                .sorted { $0.start < $1.start }
            return [(EventGroup.search, hits)].filter { !$0.1.isEmpty }
        }
        let now = Date()
        let all = occurrences(on: now)
        let allDay = all.filter { $0.event.allDay }
        let timed = all.filter { !$0.event.allDay }
        return [
            (EventGroup.now, timed.filter { $0.start <= now && now < $0.end }),
            (EventGroup.later, timed.filter { $0.start > now }),
            (EventGroup.earlier, timed.filter { $0.end <= now }.sorted { $0.start > $1.start }),
            (EventGroup.allDay, allDay),
        ].filter { !$0.1.isEmpty }
    }

    private func eventLink(_ occ: EventOccurrence) -> TimerLink {
        TimerLink(kind: .event, targetId: occ.event.id,
                  occurrenceStartAt: Int64(occ.start.timeIntervalSince1970 * 1000),
                  occurrenceEndAt: Int64(occ.end.timeIntervalSince1970 * 1000),
                  containerId: occ.event.calendarId, titleSnapshot: occ.event.title,
                  colorArgb: calendarStore.calendar(id: occ.event.calendarId)?.colorArgb, allDay: occ.event.allDay)
    }

    @ViewBuilder
    private var eventSections: some View {
        if allowsMultiple {
            Section {
                HStack {
                    Label("Date", systemImage: "calendar")
                    Spacer()
                    Button {
                        showDatePicker.toggle()
                    } label: {
                        Group {
                            if let eventDate { Text(eventDate, format: .dateTime.year().month().day()) } else { Text("Today") }
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    if eventDate != nil {
                        Button { eventDate = nil; showDatePicker = false } label: {
                            Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear date")
                    }
                }
                if showDatePicker {
                    DatePicker("", selection: Binding(get: { eventDate ?? Date() }, set: { eventDate = $0 }),
                               displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                }
            }
        }
        let groups = eventGroups
        if groups.isEmpty {
            Section {
                Text(LocalizedStringKey(trimmedQuery.isEmpty && eventDate == nil ? "No events today" : "No results"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        ForEach(Array(groups.enumerated()), id: \.offset) { _, entry in
            let group = entry.0
            let items = entry.1
            Section {
                ForEach(items) { occ in
                    let link = eventLink(occ)
                    pickerRow(link, title: occ.event.title.isEmpty ? String(localized: "Untitled") : occ.event.title,
                              subtitle: allowsMultiple
                                ? occ.start.formatted(date: .abbreviated, time: occ.event.allDay ? .omitted : .shortened)
                                : timerLinkTimeRange(link),
                              dot: link.color)
                }
            } header: {
                Text(allowsMultiple && group == .search ? "Events" : group.title)
            }
        }
    }

    // MARK: Reminders

    @ViewBuilder
    private var reminderSections: some View {
        let q = trimmedQuery
        let candidates = reminderStore.reminderLists.flatMap { list in
            list.reminders.filter { !$0.completed }.map { ReminderCandidate(list: list, reminder: $0) }
        }
        let matching = candidates.filter { c in
            q.isEmpty || c.reminder.title.localizedCaseInsensitiveContains(q) || c.reminder.notes.localizedCaseInsensitiveContains(q)
        }
        let todayItems = matching.filter { c in c.reminder.effectiveDueAt.map { Calendar.current.isDateInToday($0) } ?? false }
        let todayIds = Set(todayItems.map(\.id))
        let flaggedItems = matching.filter { c in c.reminder.flagged && !todayIds.contains(c.id) }
        let grouped = todayIds.union(flaggedItems.map(\.id))
        let rest = (allowsMultiple || !q.isEmpty) ? matching.filter { !grouped.contains($0.id) } : []
        let groups: [(LocalizedStringKey, [ReminderCandidate])] = [
            (LocalizedStringKey("Due Today"), todayItems),
            (LocalizedStringKey("Starred"), flaggedItems),
            (LocalizedStringKey(q.isEmpty ? "Other Reminders" : "Search Results"), rest),
        ]
        if groups.allSatisfy({ $0.1.isEmpty }) {
            Section {
                Text("No reminders").foregroundStyle(.secondary).frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
            if !group.1.isEmpty {
                Section {
                    ForEach(group.1) { candidate in
                        let list = candidate.list
                        let reminder = candidate.reminder
                        let link = TimerLink(kind: .reminder, targetId: reminder.id,
                                             occurrenceStartAt: reminder.effectiveDueAt.map { Int64($0.timeIntervalSince1970 * 1000) },
                                             containerId: list.id, titleSnapshot: reminder.title, colorArgb: list.colorArgb)
                        pickerRow(link, title: reminder.title, subtitle: list.name, dot: list.color)
                    }
                } header: {
                    Text(group.0)
                }
            }
        }
    }

    private struct ReminderCandidate: Identifiable {
        let list: ReminderList
        let reminder: Reminder
        var id: String { reminder.id }
    }

    // MARK: Countdowns

    @ViewBuilder
    private var countdownSection: some View {
        let q = trimmedQuery
        let matching = countdownStore.items.filter {
            q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) || $0.descriptionText.localizedCaseInsensitiveContains(q)
        }
        if matching.isEmpty {
            Section {
                Text("No countdowns").foregroundStyle(.secondary).frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        } else {
            Section {
                ForEach(matching) { item in
                    let date = item.displayDate() ?? item.reminder.dueAt
                    let link = TimerLink(kind: .countdown, targetId: item.id,
                                         occurrenceStartAt: date.map { Int64($0.timeIntervalSince1970 * 1000) },
                                         containerId: nil, titleSnapshot: item.title, colorArgb: item.resolvedArgb)
                    pickerRow(link, title: item.title,
                              subtitle: item.descriptionText.isEmpty ? nil : item.descriptionText,
                              icon: item.icon)
                }
            }
        }
    }

    // MARK: Courses

    @ViewBuilder
    private var courseSection: some View {
        let q = trimmedQuery
        let book = courseStore.book
        let matching = book.courses.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
        if matching.isEmpty {
            Section {
                Text("No courses").foregroundStyle(.secondary).frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        } else {
            Section {
                ForEach(matching) { course in
                    let next = nextCourseOccurrence(course.id, events: calendarStore.events, book: book)
                    pickerRow(course.timerLink, title: course.displayName,
                              subtitle: next.map { "\(CourseDay.label($0.day)) \(minuteText(CourseDay.minuteOfDay($0.start)))" },
                              dot: course.color)
                }
            }
        }
    }

    // MARK: Rows

    private func pickerRow(_ link: TimerLink, title: String, subtitle: String?, dot: Color? = nil, icon: String? = nil) -> some View {
        let isSelected = selectedLinks.contains { $0.sameTarget(link) }
        let enabled = allowsMultiple || !isSelected || link.sameTarget(current)
        return Button { pick(link, replacing: current) } label: {
            HStack(spacing: 12) {
                if let dot {
                    Circle().fill(dot).frame(width: 10, height: 10)
                } else if let icon {
                    Image(systemName: icon).foregroundStyle(link.color).frame(width: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary).lineLimit(2)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }

    /// Android onPick: add, replace, unlink or set, then close (multiple mode just toggles).
    private func pick(_ link: TimerLink?, replacing target: TimerLink?) {
        if allowsMultiple {
            guard let link else { return }
            if let index = selected.firstIndex(where: { $0.sameTarget(link) }) { selected.remove(at: index) } else { selected.append(link) }
            return
        }
        if adding, let link {
            timerStore.addLink(mode, link)
        } else if let target, let link {
            timerStore.replaceLink(mode, target: target, replacement: link)
        } else if let target {
            timerStore.removeLink(mode, target: target)
        } else {
            timerStore.setLink(mode, link)
        }
        dismiss()
    }
}

// MARK: - Logged time for one linked item

@MainActor
private struct TimerLinkDetailView: View {
    let link: TimerLink
    @EnvironmentObject private var store: TimerStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var reminderStore: ReminderStore
    @EnvironmentObject private var countdownStore: CountdownStore
    @Environment(\.dismiss) private var dismiss
    @State private var eventEditor: CalendarEventEditorView.Mode?
    @State private var reminderEditor: ReminderEditorView.Mode?
    @State private var showCountdownEditor = false
    @State private var showCourse = false
    var body: some View {
        let entries = store.logs.activeEntries.filter { $0.link.sameTarget(link) }.sorted { $0.endedAt > $1.endedAt }
        List {
            Section {
                Button { viewSource() } label: { Label("View", systemImage: "arrow.up.forward.app") }
                Label(link.titleSnapshot, systemImage: link.kind.icon).foregroundStyle(link.color)
                if let start = link.startDate {
                    LabeledContent("Date", value: start.formatted(date: .abbreviated, time: link.allDay ? .omitted : .shortened))
                }
                if let end = link.endDate {
                    LabeledContent("Duration", value: timerLogWords(Int64(end.timeIntervalSince(link.startDate ?? end) * 1000)))
                }
            }
            Section("Logged Time") {
                HStack {
                    Text("Total").font(.headline)
                    Spacer()
                    Text(timerLogWords(entries.reduce(0) { $0 + $1.activeMs })).font(.headline).monospacedDigit()
                }
                if entries.isEmpty { Text("No time logged").foregroundStyle(.secondary) }
                ForEach(entries) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.mode.title)
                            Text(Date(timeIntervalSince1970: Double(entry.startedAt) / 1000), format: .dateTime.month().day().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(timerLogWords(entry.activeMs)).monospacedDigit()
                    }.swipeActions(edge: .trailing) {
                        Button(role: .destructive) { store.logs.undo([entry.id]) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
        }
        .sheet(isPresented: Binding(get: { eventEditor != nil }, set: { if !$0 { eventEditor = nil } })) {
            Group {
                if let mode = eventEditor {
                    CalendarEventEditorView(mode: mode)
                }
            }
            .appStores()
        }
        .sheet(item: $reminderEditor) { ReminderEditorView(mode: $0).appStores() }
        .sheet(isPresented: $showCourse) {
            CourseNavigator(initial: .detail(link.targetId), inSheet: true).appStores()
        }
        .sheet(isPresented: $showCountdownEditor) {
            Group {
                if let item = countdownStore.item(id: link.targetId) {
                    CountdownItemEditor(original: item)
                } else {
                    ContentUnavailableView("Countdown Deleted", systemImage: "trash")
                }
            }
            .appStores()
        }
    }
    private func viewSource() {
        switch link.kind {
        case .event: eventEditor = .edit(eventId: link.targetId)
        case .reminder: reminderEditor = .edit(reminderId: link.targetId)
        case .countdown: showCountdownEditor = true
        case .course: showCourse = true
        }
    }
}
enum TimerDropLink {
    static let typeId = "com.glasmio.timer.link"
    static func write(_ link: TimerLink) -> String {
        guard let data = try? JSONEncoder().encode(link), let text = String(data: data, encoding: .utf8) else { return "" }
        UIPasteboard.general.setItems([[typeId: text]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
        return text
    }
    static func read(_ text: String) -> TimerLink? {
        if let direct = try? JSONDecoder().decode(TimerLink.self, from: Data(text.utf8)) {
            return direct
        }
        return CrossScreenDragPayload.read(text)?.timerLink
    }
}
