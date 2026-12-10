import SwiftUI
import WatchKit

/// Mirrors the iPhone `Quadrant` (raw values match what `WatchReminderPublisher` sends).
enum WatchQuadrant: String, CaseIterable, Identifiable, Hashable {
    case importantUrgent, importantNotUrgent, urgentNotImportant, neither

    var id: Self { self }

    var title: String {
        let zh = Locale.current.identifier.lowercased().hasPrefix("zh")
        return switch self {
        case .importantUrgent: zh ? "重要且紧急" : "Important & Urgent"
        case .importantNotUrgent: zh ? "重要不紧急" : "Important"
        case .urgentNotImportant: zh ? "紧急不重要" : "Urgent"
        case .neither: zh ? "不重要不紧急" : "Neither"
        }
    }

    var accent: Color {
        switch self {
        case .importantUrgent: Color(argb: 0xFFE85F5C)
        case .importantNotUrgent: Color(argb: 0xFF7D9BF0)
        case .urgentNotImportant: Color(argb: 0xFFE7A343)
        case .neither: Color(argb: 0xFF76A57D)
        }
    }
}

/// A reminder placed in a quadrant, with the list that owns it.
struct WatchQuadrantItem: Identifiable {
    var row: WatchReminderRow
    var listID: String
    var listName: String

    var id: String { row.id }
    var completed: Bool { row.completed }
}

struct WatchQuadrantView: View {
    @EnvironmentObject private var store: WatchListStore

    private let divider = Color(argb: 0xFF48484A)

    /// Top-level reminders of the regular lists, each once, in the given quadrant.
    static func items(in lists: [WatchReminderList], quadrant: WatchQuadrant) -> [WatchQuadrantItem] {
        var seen = Set<String>()
        return lists.filter { !$0.isSmartList }.flatMap { list in
            list.rows.compactMap { row -> WatchQuadrantItem? in
                guard row.parentID == nil, row.quadrant == quadrant.rawValue,
                      seen.insert(row.id).inserted else { return nil }
                return WatchQuadrantItem(row: row, listID: row.sourceListID ?? list.id, listName: list.name)
            }
        }
    }

    var body: some View {
        // Both rows share the whole screen below the back button, down to the bottom edge.
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                cell(.importantUrgent)
                    .overlay(alignment: .trailing) { divider.frame(width: 0.5) }
                cell(.importantNotUrgent)
            }
            .frame(maxHeight: .infinity)
            .overlay(alignment: .bottom) { divider.frame(height: 0.5) }
            HStack(spacing: 0) {
                cell(.urgentNotImportant)
                    .overlay(alignment: .trailing) { divider.frame(width: 0.5) }
                cell(.neither)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.top, 2)
        .ignoresSafeArea(edges: .bottom)
        .background(Color.black.ignoresSafeArea())
        .watchWhiteTitle("Quadrant")
        .navigationDestination(for: WatchQuadrant.self) { WatchQuadrantDetailView(quadrant: $0) }
        .task { if store.snapshot == nil || store.lanConnected { store.refresh() } }
    }

    private func cell(_ quadrant: WatchQuadrant) -> some View {
        let open = Self.items(in: store.lists, quadrant: quadrant).filter { !$0.completed }
        return NavigationLink(value: quadrant) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(quadrant.title)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(quadrant.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .truncationMode(.tail)
                    Spacer(minLength: 2)
                    Text("\(open.count)")
                        .font(.system(size: 17, weight: .bold))
                        .monospacedDigit()
                }
                // As many whole lines as the cell really has room for, measured from its height
                // (ViewThatFits was offered too little height and kept falling back to two).
                GeometryReader { geo in
                    let lineHeight: CGFloat = 18
                    let fit = max(1, Int((geo.size.height + 2) / lineHeight))
                    itemLines(Array(open.prefix(fit)))
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func itemLines(_ items: [WatchQuadrantItem]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(items) { item in
                Text(item.row.title)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(argb: 0xFFD1D1D6))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }
}

struct WatchQuadrantDetailView: View {
    let quadrant: WatchQuadrant

    @EnvironmentObject private var store: WatchListStore
    @State private var showsError = false
    /// Items just ticked: they keep their place briefly (so a mis-tap is easy to undo), then slide down to the done group.
    @State private var lingering: Set<String> = []
    @State private var activeSwipeID: String? = nil
    @State private var pendingDelete: WatchQuadrantItem? = nil

    private var items: [WatchQuadrantItem] {
        let all = WatchQuadrantView.items(in: store.lists, quadrant: quadrant)
        let settled = { (item: WatchQuadrantItem) in item.completed && !lingering.contains(item.id) }
        return all.filter { !settled($0) } + all.filter(settled)
    }

    var body: some View {
        let openCount = items.filter { !$0.completed }.count
        let header = HStack(alignment: .firstTextBaseline) {
            Text(quadrant.title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(quadrant.accent)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("\(openCount)")
                .font(.system(size: 20, weight: .bold))
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity, alignment: .bottom)

        VStack(spacing: 0) {
            // The title scrolls up with the cards rather than staying pinned, like the list pages.
            WatchCardStack(headerHeight: 30, header: AnyView(header)) { layout in
                ForEach(items) { item in
                    let isReadOnly = store.regularLists.first(where: { $0.id == item.listID })?.isReadOnly == true
                    WatchSwipeRow(
                        rowID: item.id,
                        activeID: $activeSwipeID,
                        disabled: isReadOnly,
                        leading: leadingSwipeAction(for: item, in: items),
                        trailing: trailingSwipeActions(for: item)
                    ) {
                        card(item, layout: layout)
                    }
                    .watchCardScrollEffect(layout)
                }
            }
            .animation(.snappy, value: items.map(\.id))
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.black.ignoresSafeArea())
        .navigationDestination(for: WatchReminderDetailRoute.self) { route in
            WatchReminderDetailView(listID: route.listID, rowID: route.rowID)
        }
        .alert("Delete Reminder?", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let item = pendingDelete {
                    pendingDelete = nil
                    performDelete(item)
                }
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            if let item = pendingDelete {
                Text(item.row.title)
            }
        }
        .alert("Couldn’t reach iPhone", isPresented: $showsError) { Button("OK", role: .cancel) {} }
    }

    private func card(_ item: WatchQuadrantItem, layout: WatchCardLayout) -> some View {
        let shape = RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius)
        let isReadOnly = store.regularLists.first(where: { $0.id == item.listID })?.isReadOnly == true
        return HStack(spacing: 8) {
            Button { toggle(item) } label: {
                ZStack {
                    if item.completed {
                        Circle().fill(quadrant.accent)
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.black)
                    } else {
                        Circle().strokeBorder(quadrant.accent, lineWidth: 2)
                    }
                }
                .frame(width: 22, height: 22)
                .frame(width: 28, height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isReadOnly)

            NavigationLink(value: WatchReminderDetailRoute(listID: item.listID, rowID: item.id)) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.row.title)
                        .font(.system(size: 15))
                        .foregroundStyle(item.completed ? Color(argb: 0xFF8E8E93) : .white)
                        .lineLimit(2)
                        .truncationMode(.tail)
                    Text(subline(item))
                        .font(.system(size: 12))
                        .foregroundStyle(Color(argb: 0xFFA1A1A6))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(WatchCardLayout.surface, in: shape)
        .contentShape(shape)
        .animation(.snappy(duration: 0.2), value: item.completed)
    }

    /// 「今天 12:00 · 工作」, or just the list name when there is no due date.
    private func subline(_ item: WatchQuadrantItem) -> String {
        guard let due = item.row.dueAt else { return item.listName }
        let calendar = Calendar.current
        let time = due.formatted(date: .omitted, time: .shortened)
        let day: String
        if calendar.isDateInToday(due) {
            day = String(localized: "Today")
        } else if calendar.isDateInTomorrow(due) {
            day = String(localized: "Tomorrow")
        } else {
            day = due.formatted(.dateTime.month(.defaultDigits).day())
        }
        return "\(day) \(time) · \(item.listName)"
    }

    private func toggle(_ item: WatchQuadrantItem) {
        WKInterfaceDevice.current().play(.click)
        if !item.completed {
            lingering.insert(item.id)
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                withAnimation(.snappy) { _ = lingering.remove(item.id) }
            }
        }
        Task {
            let accepted = await store.submit(.init(action: .toggle, listID: item.listID, row: item.row))
            if !accepted { showsError = true }
        }
    }

    private func leadingSwipeAction(for item: WatchQuadrantItem, in allItems: [WatchQuadrantItem]) -> WatchSwipeAction? {
        guard let idx = allItems.firstIndex(where: { $0.id == item.id }),
              let prevSameList = allItems[..<idx].last(where: { $0.listID == item.listID }) else {
            return nil
        }
        return WatchSwipeAction(title: "Indent", systemImage: "increase.indent", tint: Color(argb: 0xFFA2845E)) {
            WKInterfaceDevice.current().play(.click)
            Task {
                let accepted = await store.submit(.init(action: .indent, listID: item.listID,
                                                        targetParentID: prevSameList.id, row: item.row))
                if !accepted { showsError = true }
            }
        }
    }

    private func trailingSwipeActions(for item: WatchQuadrantItem) -> [WatchSwipeAction] {
        let pinned = item.row.flagged ?? false
        return [
            WatchSwipeAction(
                title: pinned ? "Unpin" : "Pin",
                systemImage: pinned ? "pin.slash.fill" : "pin.fill",
                tint: Color(argb: 0xFFFF9500)
            ) {
                WKInterfaceDevice.current().play(.click)
                var updated = item.row
                updated.flagged = !pinned
                Task {
                    let accepted = await store.submit(.init(action: .update, listID: item.listID, row: updated))
                    if !accepted { showsError = true }
                }
            },
            WatchSwipeAction(
                title: "Delete",
                systemImage: "trash.fill",
                tint: Color(argb: 0xFFFF453A),
                isDestructive: true
            ) {
                pendingDelete = item
            }
        ]
    }

    private func performDelete(_ item: WatchQuadrantItem) {
        WKInterfaceDevice.current().play(.click)
        Task {
            let accepted = await store.submit(.init(action: .delete, listID: item.listID, row: item.row))
            if !accepted { showsError = true }
        }
    }
}

#if DEBUG
#Preview("Quadrant") {
    NavigationStack { WatchQuadrantView() }
        .environmentObject(WatchListStore(preview: .init(version: 0, lists: [])))
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.dark)
}
#endif
