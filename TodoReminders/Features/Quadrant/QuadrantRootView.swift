import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Height of each overview card's scrolling list; all four cards share it.
private let quadrantOverviewListHeight: CGFloat = 225

struct QuadrantRootView: View {
    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @StateObject private var controller = QuadrantController()
    @SceneStorage("quadrant.path") private var pathData = Data()

    private var pathBinding: Binding<[Quadrant]> {
        Binding(get: { (try? JSONDecoder().decode([Quadrant].self, from: pathData)) ?? [] },
                set: { pathData = (try? JSONEncoder().encode($0)) ?? Data() })
    }

    var body: some View {
        let _ = DiagLog.shared.count("QuadrantRootView.body")
        NavigationStack(path: pathBinding) {
            QuadrantOverview(onOpen: { pathBinding.wrappedValue.append($0) })
                .appUtilityNavigation()
                .sidebarToggleButton()
                .navigationDestination(for: Quadrant.self) { QuadrantDetailView(quadrant: $0) }
                .chromeAddAction(.quadrant, id: "quadrant", enabled: !store.reminderLists.isEmpty, rootOnly: true) {
                    controller.editorMode = .new(listId: nil, preset: nil)
                }
        }
        .chromeDepth(.quadrant, pathBinding.wrappedValue.count)
        .onChromePopToRoot(.quadrant) { pathBinding.wrappedValue = [] }
        .environmentObject(controller)
        .modifier(QuadrantPresentations(controller: controller))
    }
}

private struct QuadrantOverview: View {
    let onOpen: (Quadrant) -> Void
    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var controller: QuadrantController
    @Environment(\.isPixel) private var isPixel

    var body: some View {
        let groups = controller.grouped(store, calendars: calendarStore)
        ScrollView {
            // A true 2×2 matrix: both cards in a row share its top edge and its height.
            VStack(spacing: 12) {
                quadrantRow(.importantUrgent, .importantNotUrgent, groups)
                quadrantRow(.urgentNotImportant, .neither, groups)
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 28)
        }
        .background {
            if isPixel {
                ListPixelPageBackground()
            } else {
                Color(.systemGroupedBackground)
                    .ignoresSafeArea(.container, edges: [.top, .bottom])
            }
        }
        .navigationTitle("Matrix")
        // Same title placement as the Lists home page: on the toolbar row, beside the trailing button.
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            AppToolbarItemGroup(placement: .topBarTrailing) {
                AppMenu {
                    QuadrantOptionsMenuContent(onSelect: nil, quadrants: nil)
                    AppMenuDivider()
                    Button { QuadrantPrintTools.print(controller.sortedItems(store, calendars: calendarStore), reminders: store, calendars: calendarStore) } label: {
                        Label("Print", systemImage: "printer")
                    }
                    AppMenuDivider()
                    AppUtilityMenuItems()
                } label: { Image(systemName: "ellipsis") }
                .tint(.primary)
                .accessibilityLabel(Text("Matrix Options"))
            }
            .pixelHidesGlass()
        }
    }
    private func quadrantRow(_ leading: Quadrant, _ trailing: Quadrant, _ groups: [Quadrant: [QuadrantItem]]) -> some View {
        HStack(alignment: .top, spacing: 8) {
            card(leading, groups)
            card(trailing, groups)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ q: Quadrant, _ groups: [Quadrant: [QuadrantItem]]) -> some View {
        QuadrantCard(quadrant: q, items: groups[q] ?? [], onOpen: { onOpen(q) })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct QuadrantCard: View {
    let quadrant: Quadrant
    let items: [QuadrantItem]
    let onOpen: () -> Void
    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var controller: QuadrantController
    @State private var cardTargeted = false
    @State private var targetedRow: String?
    /// Android overview rows: at least 44 dp with a 26 dp completion circle.
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 44
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            header
            // Every card reserves the same list area, so all four cards match the tallest one.
            Group {
                if items.isEmpty {
                    ListPixelLabel(text: String(localized: "No Reminders"), color: isPixel ? px.inkDim : .secondary, rows: 9, smoothFont: .footnote)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    scrollingRows(items).scrollIndicators(.hidden)
                }
            }
            .frame(height: quadrantOverviewListHeight)
        }
        .padding(.horizontal, 6).padding(.top, 10).padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipShape(RoundedRectangle(cornerRadius: isPixel ? 0 : 20, style: .continuous))
        .background {
            if isPixel {
                ZStack {
                    PixelPanelBackground(style: .raised, shadow: true, shadowOpacity: 0.25)
                    if cardTargeted || targetedRow != nil { quadrant.accent.opacity(0.25).allowsHitTesting(false) }
                }
            } else {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .pixelFill(cardTargeted || targetedRow != nil ? quadrant.accent.opacity(0.25) : Color(.secondarySystemGroupedBackground))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture(perform: onOpen)
        .appContextMenu {
            Button { controller.beginQuickAdd(quadrant) } label: { Label("New Reminder", systemImage: "plus.circle") }
            Button { controller.eventEditorMode = .new(start: ReminderStore.quadrantNextHour()) } label: { Label("New Event", systemImage: "calendar.badge.plus") }
        }
        .dropDestination(for: String.self) { ids, _ in drop(ids, before: nil) } isTargeted: { cardTargeted = $0 }
        .crossScreenDropTarget(
            operation: .move,
            accepts: { $0.kind == .reminder || $0.kind == .event },
            onHoverChanged: { cardTargeted = $0 },
            onDrop: { payload, _ in dropPayload(payload, before: nil) }
        )
        .animation(.easeOut(duration: 0.15), value: cardTargeted || targetedRow != nil)
        .accessibilityAction(named: Text("Open")) { onOpen() }
    }

    @ViewBuilder private func scrollingRows(_ preview: [QuadrantItem]) -> some View {
        let scrollView = ScrollView { rows(preview) }
            .contentMargins(.vertical, 0, for: .scrollContent)
        if #available(iOS 26.0, *) {
            // These lists have no bars; the automatic edge effect obscures the card's rows.
            scrollView.scrollEdgeEffectHidden(true, for: .vertical)
        } else {
            scrollView
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 6) {
            QuadrantGlyph(color: quadrant.accent, highlight: quadrant.index).frame(width: 16, height: 16).padding(.top, 2)
            if isPixel {
                PixelTextFit(quadrant.title, color: quadrant.accent, rows: 10, cell: 1.5).padding(.top, 2)
                PixelText("\(items.count)", color: px.inkDim, rows: 10, cell: 1.5).padding(.top, 2)
            } else {
                Text(quadrant.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(quadrant.accent)
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                // Android: glyph, title and count only; new items come from the floating "+".
                Text("\(items.count)").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary).monospacedDigit()
            }
        }.padding(.horizontal, 4).frame(minHeight: 20, alignment: .top)
    }

    private func rows(_ preview: [QuadrantItem]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(preview.enumerated()), id: \.element.id) { index, item in
                VStack(spacing: 0) {
                    if index > 0 {
                        if isPixel { PixelDottedRule().padding(.leading, 28) } else { Divider().padding(.leading, 28) }
                    }
                    QuadrantCompactRow(item: item, quadrant: quadrant).frame(height: rowHeight)
                }
                .overlay(alignment: .top) {
                    if targetedRow == item.key { Capsule().pixelFill(quadrant.accent).frame(height: 3).padding(.leading, 26).offset(y: -1.5) }
                }
                .dropDestination(for: String.self) { ids, _ in drop(ids, before: item) } isTargeted: { on in
                    if on { targetedRow = item.key } else if targetedRow == item.key { targetedRow = nil }
                }
                .crossScreenDropTarget(
                    operation: .move,
                    accepts: { $0.kind == .reminder || $0.kind == .event },
                    onHoverChanged: { on in
                        if on { targetedRow = item.key } else if targetedRow == item.key { targetedRow = nil }
                    },
                    onDrop: { payload, _ in dropPayload(payload, before: item) }
                )
            }
        }
    }
    private func drop(_ ids: [String], before: QuadrantItem?) -> Bool {
        targetedRow = nil; cardTargeted = false
        guard let id = ids.first, let item = controller.find(id, reminders: store, calendars: calendarStore) else { return false }
        controller.move(item, to: quadrant, before: before, reminders: store, calendars: calendarStore)
        CrossScreenDrag.shared.markExternalCommit()
        return true
    }

    private func dropPayload(_ payload: CrossScreenDragPayload, before: QuadrantItem?) -> Bool {
        targetedRow = nil; cardTargeted = false
        guard let item = controller.resolveCrossScreenItem(payload, reminders: store, calendars: calendarStore) else { return false }
        controller.move(item, to: quadrant, before: before, reminders: store, calendars: calendarStore)
        return true
    }
}

private struct QuadrantCompactRow: View {
    let item: QuadrantItem
    let quadrant: Quadrant
    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var controller: QuadrantController

    var body: some View {
        let payload = CrossScreenDragPayload.quadrantItem(item, store: store, calendarStore: calendarStore)
        HStack(spacing: 4) {
            if let r = item.reminder {
                QuadrantCompletionButton(reminderId: r.id, completed: item.completed, tint: quadrant.accent, size: 22)
            } else {
                Image(systemName: "calendar").font(.system(size: 14))
                    .foregroundStyle(eventColor).frame(width: 26)
            }
            Text(item.title).font(.system(size: 14)).strikethrough(item.completed)
                .foregroundStyle(item.completed ? .secondary : .primary).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if item.flagged { Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(quadrant.accent) }
        }.padding(.trailing, 4).contentShape(Rectangle())
        .onTapGesture { open() }
        .appContextMenu { QuadrantItemMenu(item: item) }
        .draggable(payload.encodedString) {
            QuadrantDragPreview(title: item.title, tint: item.event.map { calendarStore.color(for: $0) } ?? quadrant.accent)
                .onAppear { CrossScreenDrag.shared.begin(payload: payload) }
        }
    }
    private var eventColor: Color { item.event.map { calendarStore.color(for: $0) } ?? quadrant.accent }
    private func open() {
        if item.event != nil { controller.eventEditorMode = .edit(eventId: item.eventId ?? "") }
        else if let id = item.reminderId { controller.editorMode = .edit(reminderId: id) }
    }
}

private struct QuadrantDragPreview: View {
    let title: String
    let tint: Color
    var body: some View {
        HStack(spacing: 8) {
            Circle().strokeBorder(tint, lineWidth: 1.5).frame(width: 18, height: 18)
            Text(title).font(.subheadline).lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        // Solid, not glass: a translucent preview reads as the item fading out while dragged.
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).pixelFill(Color(.secondarySystemGroupedBackground)))
        .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct QuadrantDetailView: View {
    let quadrant: Quadrant
    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var controller: QuadrantController
    @State private var selection = Set<String>()
    @State private var editMode: EditMode = .inactive
    @State private var confirmBulkDelete = false
    @State private var dropTargeted = false
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    var body: some View {
        let rows = controller.items(in: quadrant, reminders: store, calendars: calendarStore)
        List(selection: $selection) {
            ForEach(rows) { item in
                detailRow(item)
                    .appContextMenu(isEnabled: isPixel) {
                        let ids: Set<String> = selection.contains(item.key) ? selection : [item.key]
                        selectionMenu(ids, rows: rows)
                    }
                    .tag(item.key)
                    .listPixelRowRule(inset: 38)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button { controller.deletePrompt = item } label: { ListPixelSwipeLabel(title: "Delete", systemImage: "trash.fill") }.tint(.red)
                        Button { controller.bulkFlag([item], reminders: store, calendars: calendarStore) } label: {
                            ListPixelSwipeLabel(title: item.flagged ? "Unstar" : "Star", systemImage: item.flagged ? "star.slash.fill" : "star.fill")
                        }.tint(.orange)
                        Button { open(item) } label: { ListPixelSwipeLabel(title: "Details", systemImage: "info.circle") }.tint(.gray)
                    }
            }
            .onMove { controller.reorder(in: quadrant, from: $0, to: $1, reminders: store, calendars: calendarStore) }
            if rows.isEmpty {
                ListPixelLabel(text: String(localized: "No Reminders"), color: isPixel ? px.inkDim : .secondary, rows: 10, smoothFont: .footnote)
                    .frame(maxWidth: .infinity).padding(.vertical, 24).listRowSeparator(.hidden).selectionDisabled()
            }
            if !editMode.isEditing { quickAddRow }
        }
        .listStyle(.plain)
        .scrollContentBackground(isPixel ? .hidden : .automatic)
        .background { if isPixel { ListPixelPageBackground() } }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .pixelFill(quadrant.accent.opacity(0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .pixelStrokeBorder(quadrant.accent, lineWidth: 2)
                    )
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .crossScreenDropTarget(
            operation: .move,
            accepts: { $0.kind == .reminder || $0.kind == .event },
            onHoverChanged: { dropTargeted = $0 },
            onDrop: { payload, _ in
                dropTargeted = false
                guard let item = controller.resolveCrossScreenItem(payload, reminders: store, calendars: calendarStore) else {
                    return false
                }
                controller.move(item, to: quadrant, before: nil, reminders: store, calendars: calendarStore)
                return true
            }
        )
        .dropDestination(for: String.self) { ids, _ in
            dropTargeted = false
            guard let id = ids.first, let item = controller.find(id, reminders: store, calendars: calendarStore) else { return false }
            controller.move(item, to: quadrant, before: nil, reminders: store, calendars: calendarStore)
            CrossScreenDrag.shared.markExternalCommit()
            return true
        } isTargeted: { dropTargeted = $0 }
        .animation(.easeOut(duration: 0.15), value: dropTargeted)
        .appContextMenu(forSelectionType: String.self) { ids in selectionMenu(ids, rows: rows) } primaryAction: { ids in
            // Inline rows handle normal taps.
        }
        .environment(\.editMode, $editMode)
        .navigationTitle(quadrant.title).navigationBarTitleDisplayMode(.inline).tint(quadrant.accent)
        .toolbar { toolbarContent(rows) }
        .onChange(of: rows.map(\.key)) { _, keys in selection.formIntersection(keys) }
        .confirmationDialog(selection.count == 1 ? Text("Delete 1 item?") : Text("Delete \(selection.count) items?"),
                            isPresented: $confirmBulkDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                controller.bulkDelete(rows.filter { selection.contains($0.key) }, reminders: store, calendars: calendarStore); selection = []
            }
        } message: { Text("This cannot be undone.") }
    }

    @ViewBuilder private func detailRow(_ item: QuadrantItem) -> some View {
        if editMode.isEditing {
            QuadrantDetailRow(item: item, quadrant: quadrant, listName: sourceName(item))
        } else if let reminder = item.reminder, let listId = item.listId {
            ReminderRow(ref: ReminderRef(listId: listId, reminder: reminder), showListName: true) { open(item) }
                .draggable(CrossScreenDragPayload.quadrantItem(item, store: store, calendarStore: calendarStore).encodedString) {
                    QuadrantDragPreview(title: item.title, tint: quadrant.accent)
                        .onAppear { CrossScreenDrag.shared.begin(payload: CrossScreenDragPayload.quadrantItem(item, store: store, calendarStore: calendarStore)) }
                }
        } else if let event = item.event {
            CalendarEventRow(occurrence: EventOccurrence(event: event, start: event.startAt, end: event.endAt), showsDate: true,
                             onDelete: { _ in controller.deletePrompt = item }, onDetails: { _ in open(item) }, onOpen: { _ in open(item) })
                .draggable(CrossScreenDragPayload.quadrantItem(item, store: store, calendarStore: calendarStore).encodedString) {
                    QuadrantDragPreview(title: item.title, tint: calendarStore.color(for: event))
                        .onAppear { CrossScreenDrag.shared.begin(payload: CrossScreenDragPayload.quadrantItem(item, store: store, calendarStore: calendarStore)) }
                }
        }
    }

    private var quickAddRow: some View {
        HStack(spacing: 10) {
            Button(action: beginNewReminder) {
                HStack(spacing: 10) {
                    Image(systemName: "plus.circle.fill").font(.system(size: 22)).foregroundStyle(quadrant.accent)
                    Text("New Reminder").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.borderless)
            if let pasted = QuadrantClipboard.read(store: store) {
                Button { paste(pasted) } label: { Image(systemName: "doc.on.clipboard") }.buttonStyle(.borderless)
            }
        }.padding(.vertical, 6).listRowSeparator(.hidden).selectionDisabled()
    }
    private func beginNewReminder() {
        guard let list = store.reminderLists.first(where: { controller.isListIncluded($0.id) }) else { return }
        var draft = Reminder(title: "")
        if quadrant.isUrgent {
            draft.dateEnabled = true; draft.timeEnabled = true; draft.dueAt = ReminderStore.quadrantNextHour()
        }
        draft = quadrantReminder(draft, movedTo: quadrant) ?? draft
        InlineEditCoordinator.shared.newDraftId = draft.id
        withAnimation { store.addReminder(draft, to: list.id) }
    }
    private func paste(_ item: QuadrantItem) {
        QuadrantClipboard.clear()
        controller.move(item, to: quadrant, reminders: store, calendars: calendarStore)
    }
    private func sourceName(_ item: QuadrantItem) -> String {
        item.event.flatMap { calendarStore.calendar(id: $0.calendarId)?.name }
            ?? item.listId.flatMap { store.list(id: $0)?.name } ?? ""
    }
    private func open(_ item: QuadrantItem) {
        if let id = item.eventId { controller.eventEditorMode = .edit(eventId: id) }
        else if let id = item.reminderId { controller.editorMode = .edit(reminderId: id) }
    }

    @ToolbarContentBuilder private func toolbarContent(_ rows: [QuadrantItem]) -> some ToolbarContent {
        if editMode.isEditing {
            ToolbarItem(placement: .topBarTrailing) { Button("Done") { editMode = .inactive; selection = [] }.appConfirmationButton().fontWeight(.semibold) }
            .pixelHidesGlass()
            ToolbarItemGroup(placement: .bottomBar) {
                AppMenu {
                    ForEach(Quadrant.allCases) { q in Button(q.title) {
                        controller.bulkMove(rows.filter { selection.contains($0.key) }, to: q, reminders: store, calendars: calendarStore); selection = []
                    } }
                } label: { Label("Move to Quadrant", systemImage: "square.grid.2x2") }
                Spacer()
                Button { controller.bulkFlag(rows.filter { selection.contains($0.key) }, reminders: store, calendars: calendarStore) } label: { Label("Star", systemImage: "star") }
                Spacer()
                Button { controller.bulkComplete(rows.filter { selection.contains($0.key) }, reminders: store); selection = [] } label: { Label("Reminder.Complete", systemImage: "checkmark.circle") }
                Spacer()
                Button(role: .destructive) { confirmBulkDelete = true } label: { Label("Delete", systemImage: "trash") }
            }
            .pixelHidesGlass()
        } else {
            AppToolbarItemGroup(placement: .topBarTrailing) {
                AppMenu {
                    QuadrantOptionsMenuContent(onSelect: { selection = []; editMode = .active }, quadrants: [quadrant])
                    Button { QuadrantPrintTools.print(rows, quadrant: quadrant, reminders: store, calendars: calendarStore) } label: { Label("Print", systemImage: "printer") }
                } label: { Image(systemName: "ellipsis") }
                .tint(.primary)
                .accessibilityLabel(Text("Matrix Options"))
            }
            .pixelHidesGlass()
        }
    }
    @ViewBuilder private func selectionMenu(_ ids: Set<String>, rows: [QuadrantItem]) -> some View {
        let selected = rows.filter { ids.contains($0.key) }
        if selected.count == 1, let item = selected.first { QuadrantItemMenu(item: item) }
        else if selected.count > 1 {
            AppMenu {
                ForEach(Quadrant.allCases) { q in Button(q.title) { controller.bulkMove(selected, to: q, reminders: store, calendars: calendarStore) } }
            } label: { Label("Move to Quadrant", systemImage: "square.grid.2x2") }
            Button { controller.bulkFlag(selected, reminders: store, calendars: calendarStore) } label: { Label("Star", systemImage: "star") }
            Button { controller.bulkComplete(selected, reminders: store) } label: { Label("Reminder.Complete", systemImage: "checkmark.circle") }
        }
    }
}

private struct QuadrantDetailRow: View {
    let item: QuadrantItem
    let quadrant: Quadrant
    let listName: String
    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var controller: QuadrantController

    var body: some View {
        let payload = CrossScreenDragPayload.quadrantItem(item, store: store, calendarStore: calendarStore)
        HStack(alignment: .top, spacing: 10) {
            if let r = item.reminder {
                QuadrantCompletionButton(reminderId: r.id, completed: item.completed, tint: quadrant.accent, size: 22)
            } else {
                Image(systemName: "calendar").foregroundStyle(item.event.map { calendarStore.color(for: $0) } ?? quadrant.accent)
                    .frame(width: 28).padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.body).strikethrough(item.completed)
                    .foregroundStyle(item.completed ? .secondary : .primary).lineLimit(6)
                if item.flagged || !attributes.isEmpty {
                    HStack(spacing: 4) {
                        if item.flagged { Image(systemName: "star.fill").font(.caption).foregroundStyle(quadrant.accent) }
                        if !attributes.isEmpty { Text(attributes).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    }
                }
                if !item.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(item.notes).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 6).contentShape(Rectangle())
        .draggable(payload.encodedString) {
            QuadrantDragPreview(title: item.title, tint: item.event.map { calendarStore.color(for: $0) } ?? quadrant.accent)
                .onAppear { CrossScreenDrag.shared.begin(payload: payload) }
        }
    }
    private var attributes: String {
        var parts: [String] = []
        if !listName.isEmpty { parts.append(listName) }
        if item.priority > 0 { parts.append(String(repeating: "!", count: min(item.priority, 3))) }
        if let due = item.dueAt { parts.append(due.formatted(date: .abbreviated, time: item.event?.allDay == false ? .shortened : .omitted)) }
        return parts.joined(separator: " · ")
    }
}

private struct QuadrantCompletionButton: View {
    let reminderId: String
    let completed: Bool
    let tint: Color
    var size: CGFloat = 22
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px
    @State private var pending = false
    @State private var feedbackTick = 0
    var body: some View {
        Button(action: toggle) {
            if isPixel {
                PixelCheckBox(isOn: completed || pending, ring: completed || pending ? tint : px.inkDim.opacity(0.65), fill: tint)
                    .frame(width: size + 6, height: size + 6).contentShape(Rectangle())
            } else {
            ZStack {
                Circle().strokeBorder(completed || pending ? tint : Color.secondary.opacity(0.5), lineWidth: 1.5)
                if completed || pending { Circle().fill(tint).padding(size * 0.18).transition(.scale.combined(with: .opacity)) }
            }.frame(width: size, height: size).frame(width: size + 6, height: size + 6).contentShape(Rectangle())
            }
        }.buttonStyle(.borderless).sensoryFeedback(.success, trigger: feedbackTick)
            .accessibilityLabel(completed ? Text("Mark as Incomplete") : Text("Mark as Completed"))
    }
    private func toggle() {
        feedbackTick += 1
        if pending { pending = false; return }
        if completed { withAnimation { store.toggleCompleted(reminderId) }; return }
        withAnimation(.easeOut(duration: 0.15)) { pending = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard pending else { return }
            withAnimation { store.toggleCompleted(reminderId) }; pending = false
        }
    }
}

private struct QuadrantItemMenu: View {
    let item: QuadrantItem
    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var controller: QuadrantController
    private var readOnly: Bool { item.event.map { calendarStore.isReadOnly($0) } ?? false }

    var body: some View {
        Button { open() } label: { Label("Show Details", systemImage: "info.circle") }
        Button { controller.bulkFlag([item], reminders: store, calendars: calendarStore) } label: {
            Label(item.flagged ? "Unstar" : "Star", systemImage: item.flagged ? "star.slash" : "star")
        }.disabled(readOnly)
        if let r = item.reminder {
            Button { withAnimation { store.toggleCompleted(r.id) } } label: {
                Label(item.completed ? "Mark as Incomplete" : "Mark as Completed", systemImage: item.completed ? "circle" : "checkmark.circle")
            }
            AppMenuPicker(selection: Binding(get: { store.reminder(id: r.id)?.reminder.priorityLevel ?? .none }, set: { store.quadrantSetPriority(r.id, $0) })) {
                ForEach(ReminderPriority.allCases) { Text($0.title).appMenuTag($0) }
            } label: { Label("Priority", systemImage: "exclamationmark") }.pickerStyle(.menu)
            moveListMenu(r)
            sectionMenu(r)
            Button { QuadrantClipboard.write(item, store: store); controller.delete(item, reminders: store, calendars: calendarStore) } label: {
                Label("Cut", systemImage: "scissors")
            }
        }
        AppMenu {
            ForEach(Quadrant.allCases) { q in
                Button { controller.move(item, to: q, reminders: store, calendars: calendarStore) } label: {
                    if q == item.quadrant { Label(q.title, systemImage: "checkmark") } else { Text(q.title) }
                }
            }
        } label: { Label("Move to Quadrant", systemImage: "square.grid.2x2") }.disabled(readOnly)
        Button { controller.toggleUrgent(item, reminders: store, calendars: calendarStore) } label: {
            Label(item.urgent ? "Not Urgent" : "Urgent", systemImage: item.urgent ? "bell.slash" : "alarm")
        }.disabled(readOnly)
        if !readOnly {
            AppMenuDivider()
            ContextMenuDeleteButton { controller.deletePrompt = item }
        }
    }
    private func open() {
        if let id = item.eventId { controller.eventEditorMode = .edit(eventId: id) }
        else if let id = item.reminderId { controller.editorMode = .edit(reminderId: id) }
    }
    @ViewBuilder private func moveListMenu(_ r: Reminder) -> some View {
        AppMenu {
            ForEach(store.quadrantSourceLists) { list in
                Button { withAnimation { store.updateReminder(r, in: list.id) } } label: {
                    if item.listId == list.id { Label(list.name, systemImage: "checkmark") } else { Text(list.name) }
                }
            }
        } label: { Label("Move to List", systemImage: "folder") }
    }
    @ViewBuilder private func sectionMenu(_ r: Reminder) -> some View {
        if let listId = item.listId, let sections = store.list(id: listId)?.sections, !sections.isEmpty {
            AppMenu {
                Button { store.moveReminder(r.id, toSection: nil, in: listId) } label: {
                    if r.sectionId == nil { Label("None", systemImage: "checkmark") } else { Text("None") }
                }
                ForEach(sections) { section in
                    Button { store.moveReminder(r.id, toSection: section.id, in: listId) } label: {
                        if r.sectionId == section.id { Label(section.title, systemImage: "checkmark") } else { Text(section.title) }
                    }
                }
            } label: { Label("Move to Section", systemImage: "list.bullet.indent") }
        }
    }
}

private struct QuadrantOptionsMenuContent: View {
    let onSelect: (() -> Void)?
    let quadrants: [Quadrant]?
    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @EnvironmentObject private var controller: QuadrantController
    var body: some View {
        AppMenuPicker(selection: $controller.sort) { ForEach(QuadrantSort.allCases) { Text($0.title).appMenuTag($0) } } label: { Label("Sort By", systemImage: "arrow.up.arrow.down") }.pickerStyle(.menu)
        Toggle(isOn: $controller.reverse) { Label("Reverse Order", systemImage: "arrow.uturn.down") }
        Button { withAnimation { controller.showCompleted.toggle() } } label: { Label(controller.showCompleted ? "Hide Completed" : "Show Completed", systemImage: controller.showCompleted ? "eye.slash" : "eye") }
        if let onSelect { Button(action: onSelect) { Label("Select Reminders", systemImage: "checkmark.circle") } }
        if store.quadrantSourceLists.count > 1 {
            AppMenuDivider()
            AppMenu {
                ForEach(store.quadrantSourceLists) { list in
                    Toggle(list.name, isOn: Binding(get: { controller.isListIncluded(list.id) }, set: { controller.setList(list.id, included: $0) }))
                }
            } label: { Label("Lists", systemImage: "list.bullet") }
        }
        if calendarStore.calendars.count > 1 {
            AppMenu {
                ForEach(calendarStore.calendars) { calendar in
                    Toggle(calendar.name, isOn: Binding(get: { controller.isCalendarIncluded(calendar.id) }, set: { controller.setCalendar(calendar.id, included: $0) }))
                }
            } label: { Label("Calendars", systemImage: "calendar") }
        }
    }
}

private struct QuadrantGlyph: View {
    let color: Color
    let highlight: Int
    var body: some View {
        GeometryReader { geo in
            let gap = geo.size.width * 0.12, cell = (geo.size.width - gap) / 2
            VStack(spacing: gap) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0..<2, id: \.self) { col in
                            RoundedRectangle(cornerRadius: cell * 0.3, style: .continuous)
                                .pixelFill(row * 2 + col == highlight ? color : color.opacity(0.3)).frame(width: cell, height: cell)
                        }
                    }
                }
            }
        }.accessibilityHidden(true)
    }
}

/// Cross-root drag requires the shared Android drag context. Within this feature, Cut/Paste uses a private UIPasteboard type.
@MainActor
enum QuadrantClipboard {
    static let typeId = "com.glasmio.quadrant.item"
    static func write(_ item: QuadrantItem, store: ReminderStore) {
        UIPasteboard.general.setItems([[typeId: item.key]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
    }
    static func read(store: ReminderStore) -> QuadrantItem? {
        guard UIPasteboard.general.contains(pasteboardTypes: [typeId]),
              let data = UIPasteboard.general.data(forPasteboardType: typeId),
              let key = String(data: data, encoding: .utf8) else { return nil }
        return store.quadrantItems(showCompleted: true, excludedListIds: []).first { $0.key == key }
    }
    static func clear() { UIPasteboard.general.setItems([], options: [.localOnly: true]) }
}

private struct QuadrantPresentations: ViewModifier {
    @ObservedObject var controller: QuadrantController
    @EnvironmentObject private var store: ReminderStore
    @EnvironmentObject private var calendarStore: CalendarStore
    func body(content: Content) -> some View {
        content
            .sheet(item: $controller.editorMode) { ReminderEditorView(mode: $0).appStores() }
            .sheet(isPresented: Binding(get: { controller.eventEditorMode != nil }, set: { if !$0 { controller.eventEditorMode = nil } })) {
                Group {
                    if let mode = controller.eventEditorMode {
                        CalendarEventEditorView(mode: mode)
                    }
                }
                .appStores()
            }
            .sheet(item: $controller.scheduleRequest) { request in
                QuadrantScheduleSheet(reminderTitle: controller.find(request.itemKey, reminders: store, calendars: calendarStore)?.title ?? "",
                                      initialDate: initialDate(for: request)) { date in
                    controller.applySchedule(request, date: date, reminders: store, calendars: calendarStore)
                }
                .appStores()
            }
            .alert("Delete Item?", isPresented: presence(\.deletePrompt), presenting: controller.deletePrompt) { item in
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { controller.delete(item, reminders: store, calendars: calendarStore) }
            } message: { Text($0.title) }
            .alert("Set Date and Time", isPresented: presence(\.schedulePrompt), presenting: controller.schedulePrompt) { request in
                Button("Cancel", role: .cancel) { controller.declineSchedulePrompt(request) }
                Button("Set") { controller.acceptSchedulePrompt(request) }
            } message: { _ in Text("Urgent reminders need a date, time and notification permission.") }
            .alert("Move to a non-urgent quadrant?", isPresented: presence(\.fallbackPrompt), presenting: controller.fallbackPrompt) { request in
                Button("Cancel", role: .cancel) {}
                Button("Move") { controller.applyFallback(request, reminders: store, calendars: calendarStore) }
            } message: { _ in Text("The chosen importance will be kept.") }
            .alert("New Reminder", isPresented: presence(\.quickAddTarget), presenting: controller.quickAddTarget) { q in
                TextField("Title", text: $controller.quickAddTitle)
                Button("Cancel", role: .cancel) { controller.quickAddTitle = "" }
                Button("Add") { controller.commitQuickAdd(q, reminders: store) }
            } message: { Text($0.title) }
            .alert("Some Items Not Moved", isPresented: presence(\.notice), presenting: controller.notice) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
    }
    private func presence<T>(_ keyPath: ReferenceWritableKeyPath<QuadrantController, T?>) -> Binding<Bool> {
        Binding(get: { controller[keyPath: keyPath] != nil }, set: { if !$0 { controller[keyPath: keyPath] = nil } })
    }
    private func initialDate(for request: QuadrantMoveRequest) -> Date {
        if let item = controller.find(request.itemKey, reminders: store, calendars: calendarStore), let r = item.reminder, r.dateEnabled, let due = r.dueAt {
            if r.timeEnabled { return due }
            return Calendar.current.date(bySettingHour: Calendar.current.component(.hour, from: ReminderStore.quadrantNextHour()), minute: 0, second: 0, of: due) ?? due
        }
        return ReminderStore.quadrantNextHour()
    }
}

private struct QuadrantScheduleSheet: View {
    let reminderTitle: String
    let initialDate: Date
    let onSet: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    init(reminderTitle: String, initialDate: Date, onSet: @escaping (Date) -> Void) {
        self.reminderTitle = reminderTitle; self.initialDate = initialDate; self.onSet = onSet; _date = State(initialValue: initialDate)
    }
    var body: some View {
        NavigationStack {
            AppForm {
                if !reminderTitle.isEmpty { Section { Text(reminderTitle).font(.headline) } }
                Section {
                    DatePicker("Date", selection: $date, displayedComponents: .date).datePickerStyle(.graphical)
                    DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute)
                } footer: { Text("Urgent reminders need a date and time.") }
            }.navigationTitle("Set Date and Time").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) { Button("Set") { onSet(date); dismiss() }.appConfirmationButton().fontWeight(.semibold) }
                .pixelHidesGlass()
            }
        }
    }
}

#Preview {
    QuadrantRootView().environmentObject(ReminderStore.listViewsPreviewStore()).environmentObject(CalendarStore())
}
