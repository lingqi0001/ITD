import SwiftUI
import WatchKit

struct WatchMyListsView: View {
    @EnvironmentObject private var store: WatchListStore

    var body: some View {
        Group {
            if store.myLists.isEmpty {
                WatchListEmptyState(
                    title: store.snapshot == nil ? "Waiting for iPhone" : "No lists yet",
                    message: store.snapshot == nil ? "Open Chrono on your paired iPhone to sync your lists." : "Create a list in Chrono on your iPhone.",
                    showsLANLink: store.snapshot == nil
                )
            } else {
                WatchCardStack(minimumTop: 32) { layout in
                    ForEach(store.myLists) { list in
                        NavigationLink(value: list.id) {
                            WatchListCard(list: list, layout: layout)
                        }
                        .buttonStyle(.plain)
                        .watchCardScrollEffect(layout)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("My Lists")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: String.self) { listID in
            WatchListDetailView(listID: listID)
        }
        .onAppear { if store.snapshot == nil || store.lanConnected { store.refresh() } }
    }
}

struct WatchExternalListsView: View {
    let accountID: String
    let title: String

    @EnvironmentObject private var store: WatchListStore

    private var lists: [WatchReminderList] {
        store.externalAccountGroups.first { $0.id == accountID }?.lists ?? []
    }

    var body: some View {
        Group {
            if lists.isEmpty {
                WatchListEmptyState(
                    title: "No lists yet",
                    message: "This account has no synced lists on your iPhone."
                )
            } else {
                WatchCardStack(minimumTop: 32) { layout in
                    ForEach(lists) { list in
                        NavigationLink(value: list.id) {
                            WatchListCard(list: list, layout: layout)
                        }
                        .buttonStyle(.plain)
                        .watchCardScrollEffect(layout)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(Text("List From \(title)"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: String.self) { listID in
            WatchListDetailView(listID: listID)
        }
        .onAppear { if store.snapshot == nil || store.lanConnected { store.refresh() } }
    }
}

private struct WatchListCard: View {
    let list: WatchReminderList
    let layout: WatchCardLayout

    private let subtitleColor = Color(red: 161 / 255, green: 161 / 255, blue: 166 / 255)

    var body: some View {
        let iconTint = HomeCardPalette.forList(list.colorArgb).colors[0]
        let shape = RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius)

        HStack(spacing: 10) {
            ListGlyph(systemName: list.icon, size: 22, fontSize: 20)
                .foregroundStyle(iconTint)
                .frame(width: 26)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(list.name)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(list.latestItemTitle ?? String(localized: "No reminders"))
                    .font(.caption2)
                    .foregroundStyle(subtitleColor)
            }
            .lineLimit(layout.largeText ? nil : 1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(list.displayedCount, format: .number)
                .font(.callout.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.85))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .watchCardSize(layout)
        .background(WatchCardLayout.surface, in: shape)
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }
}

struct WatchReminderDetailRoute: Hashable {
    let listID: String
    let rowID: String
}

struct WatchListDetailView: View {
    let listID: String

    @EnvironmentObject private var store: WatchListStore
    @State private var showsAddReminder = false
    @State private var showsError = false
    @State private var isSaving = false
    @State private var showsCompleted: Bool?
    /// Rows just ticked while completed ones are hidden: they stay put briefly so a mis-tap can be undone.
    @State private var lingering: Set<String> = []
    @State private var activeSwipeID: String? = nil
    @State private var pendingDelete: WatchReminderRow? = nil

    var body: some View {
        Group {
            if let list = store.lists.first(where: { $0.id == listID }) {
                listPage(list)
            } else {
                WatchListEmptyState(title: "List unavailable", message: "This list is no longer on your iPhone.")
            }
        }
        .background(Color.black.ignoresSafeArea())
        .navigationDestination(for: WatchReminderDetailRoute.self) { route in
            WatchReminderDetailView(listID: route.listID, rowID: route.rowID)
        }
        .alert("Delete Reminder?", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let row = pendingDelete {
                    pendingDelete = nil
                    performDelete(row)
                }
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            if let row = pendingDelete {
                Text(row.title)
            }
        }
        .alert("Couldn’t update reminder", isPresented: $showsError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.lanError ?? String(localized: "Open Chrono on your paired iPhone and try again."))
        }
    }

    private func listPage(_ list: WatchReminderList) -> some View {
        let colors = HomeCardPalette.forList(list.colorArgb).colors
        let tint = colors[1]
        let showingCompleted = showsCompleted ?? list.showCompleted
        let visibleIDs = Set(list.visibleRows(showingCompleted: showingCompleted).map(\.id))
        let visibleRows = list.rows.filter { row in
            visibleIDs.contains(row.id) || lingering.contains(row.id) || lingering.contains(row.parentID ?? "")
        }

        return VStack(spacing: 0) {
            // The title scrolls up with the reminders rather than staying pinned.
            WatchCardStack(headerHeight: 30,
                           header: AnyView(WatchListHeader(title: Text(list.name), count: list.displayedCount, tint: tint)
                               .frame(maxHeight: .infinity, alignment: .bottom))) { layout in
                ForEach(visibleRows) { row in
                    WatchSwipeRow(
                        rowID: row.id,
                        activeID: $activeSwipeID,
                        disabled: list.isReadOnly,
                        leading: leadingSwipeAction(for: row, in: visibleRows, list: list),
                        trailing: trailingSwipeActions(for: row, list: list)
                    ) {
                        if row.parentID != nil {
                            Button {
                                toggle(row)
                            } label: {
                                reminderCard(row, list: list, tint: tint, layout: layout)
                            }
                            .buttonStyle(.plain)
                            .disabled(list.isReadOnly)
                        } else {
                            reminderRowCard(row, list: list, tint: tint, layout: layout)
                        }
                    }
                    .watchCardScrollEffect(layout)
                    .transition(.asymmetric(insertion: .opacity,
                                            removal: .opacity.combined(with: .scale(scale: 0.88))))
                }
                if visibleRows.isEmpty {
                    Text(store.snapshot == nil && !store.lanConnected ? "Waiting for iPhone" : "No reminders to show")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                if !list.isCompletedSmartList && !list.isReadOnly {
                    Button {
                        showsAddReminder = true
                    } label: {
                        Label("New Reminder", systemImage: "plus")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .watchCardSize(layout)
                            .foregroundStyle(HomeCardPalette.isLightGradient([colors[2]]) ? HomeCardPalette.darkInk : .white)
                            .background(colors[2], in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSaving || (!WatchDemoData.isDemo(listID) && store.snapshot == nil && !store.lanConnected))
                    .watchCardScrollEffect(layout)
                }

                if list.rows.contains(where: \.completed) {
                    Button {
                        withAnimation(.snappy) { showsCompleted = !showingCompleted }
                    } label: {
                        completedToggleCard(showing: showingCompleted, count: list.rows.filter(\.completed).count,
                                            layout: layout)
                    }
                    .buttonStyle(.plain)
                    .watchCardScrollEffect(layout)
                }
            }
            .animation(.snappy, value: visibleRows.map(\.id))
        }
        .sheet(isPresented: $showsAddReminder) {
            WatchNewReminderView(listID: listID, tint: tint)
        }
    }

    private func reminderRowCard(_ row: WatchReminderRow, list: WatchReminderList, tint: Color, layout: WatchCardLayout) -> some View {
        let shape = RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius, style: .continuous)
        let ownerListID = row.sourceListID ?? list.id

        return HStack(spacing: 8) {
            Button {
                toggle(row)
            } label: {
                ZStack {
                    if row.completed {
                        Circle().fill(tint)
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.black)
                    } else {
                        Circle().strokeBorder(tint, lineWidth: 2)
                    }
                }
                .frame(width: 21, height: 21)
                .frame(width: 28, height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(list.isReadOnly)
            .accessibilityLabel(row.completed ? Text("Completed") : Text("Incomplete"))

            NavigationLink(value: WatchReminderDetailRoute(listID: ownerListID, rowID: row.id)) {
                Text(row.title)
                    .font(.body)
                    .foregroundStyle(row.completed ? .secondary : .primary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .watchCardSize(layout)
        .background(WatchCardLayout.surface, in: shape)
        .contentShape(shape)
        .animation(.snappy(duration: 0.2), value: row.completed)
    }

    private func reminderCard(_ row: WatchReminderRow, list: WatchReminderList, tint: Color, layout: WatchCardLayout) -> some View {
        let child = row.parentID != nil
        let shape = RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius, style: .continuous)

        return HStack(spacing: 10) {
            ZStack {
                if row.completed {
                    Circle().fill(tint)
                    Image(systemName: "checkmark")
                        .font(.system(size: child ? 9 : 11, weight: .bold))
                        .foregroundStyle(.black)
                } else {
                    Circle().strokeBorder(tint, lineWidth: 2)
                }
            }
            .frame(width: child ? 17 : 21, height: child ? 17 : 21)
            .accessibilityHidden(true)

            Text(row.title)
                .font(child ? .subheadline : .body)
                .foregroundStyle(row.completed ? .secondary : .primary)
                .lineLimit(2)
                .truncationMode(.tail)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .watchCardSize(layout)
        .background(WatchCardLayout.surface, in: shape)
        .contentShape(shape)
        .padding(.leading, child ? 16 : 0)
        .animation(.snappy(duration: 0.2), value: row.completed)
        .accessibilityValue(row.completed ? Text("Completed") : Text("Incomplete"))
    }

    /// Same card as the reminders above, in muted ink: eye icon, label, and how many are done.
    private func completedToggleCard(showing: Bool, count: Int, layout: WatchCardLayout) -> some View {
        let shape = RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius, style: .continuous)
        return HStack(spacing: 10) {
            Image(systemName: showing ? "eye.slash" : "eye")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 21)
                .accessibilityHidden(true)
            Text(LocalizedStringKey(showing ? "Hide Completed" : "Show Completed"))
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(count, format: .number)
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
        }
        .foregroundStyle(Color(argb: 0xFFA1A1A6))
        .watchCardSize(layout)
        .background(WatchCardLayout.surface, in: shape)
        .contentShape(shape)
    }

    private func toggle(_ row: WatchReminderRow) {
        // The store flips the row at once; only a failure needs the user's attention.
        WKInterfaceDevice.current().play(.click)
        let list = store.lists.first { $0.id == listID }
        if !row.completed, !(showsCompleted ?? list?.showCompleted ?? true) {
            lingering.insert(row.id)
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                withAnimation(.snappy) { _ = lingering.remove(row.id) }
            }
        }
        Task {
            let accepted = await store.submit(.init(action: .toggle, listID: listID, row: row))
            if !accepted { showsError = true }
        }
    }

    private func leadingSwipeAction(for row: WatchReminderRow, in visibleRows: [WatchReminderRow],
                                    list: WatchReminderList) -> WatchSwipeAction? {
        guard !list.isSmartList, !list.isReadOnly else { return nil }
        let brown = Color(argb: 0xFFA2845E)
        if row.parentID != nil {
            return WatchSwipeAction(title: "Outdent", systemImage: "decrease.indent", tint: brown) {
                performOutdent(row)
            }
        }
        guard let idx = visibleRows.firstIndex(where: { $0.id == row.id }),
              let prevParent = visibleRows[..<idx].last(where: { $0.parentID == nil }) else {
            return nil
        }
        return WatchSwipeAction(title: "Indent", systemImage: "increase.indent", tint: brown) {
            performIndent(row, into: prevParent.id)
        }
    }

    private func trailingSwipeActions(for row: WatchReminderRow, list: WatchReminderList) -> [WatchSwipeAction] {
        guard !list.isReadOnly else { return [] }
        var actions: [WatchSwipeAction] = []
        if row.parentID == nil {
            let pinned = row.flagged ?? false
            actions.append(WatchSwipeAction(
                title: pinned ? "Unpin" : "Pin",
                systemImage: pinned ? "pin.slash.fill" : "pin.fill",
                tint: Color(argb: 0xFFFF9500)
            ) {
                performTogglePin(row)
            })
        }
        actions.append(WatchSwipeAction(
            title: "Delete",
            systemImage: "trash.fill",
            tint: Color(argb: 0xFFFF453A),
            isDestructive: true
        ) {
            pendingDelete = row
        })
        return actions
    }

    private func performTogglePin(_ row: WatchReminderRow) {
        WKInterfaceDevice.current().play(.click)
        var updated = row
        updated.flagged = !(row.flagged ?? false)
        let ownerListID = row.sourceListID ?? listID
        Task {
            let accepted = await store.submit(.init(action: .update, listID: ownerListID, row: updated))
            if !accepted { showsError = true }
        }
    }

    private func performDelete(_ row: WatchReminderRow) {
        WKInterfaceDevice.current().play(.click)
        let ownerListID = row.sourceListID ?? listID
        Task {
            let accepted = await store.submit(.init(action: .delete, listID: ownerListID, row: row))
            if !accepted { showsError = true }
        }
    }

    private func performIndent(_ row: WatchReminderRow, into parentID: String) {
        WKInterfaceDevice.current().play(.click)
        let ownerListID = row.sourceListID ?? listID
        Task {
            let accepted = await store.submit(.init(action: .indent, listID: ownerListID,
                                                    targetParentID: parentID, row: row))
            if !accepted { showsError = true }
        }
    }

    private func performOutdent(_ row: WatchReminderRow) {
        WKInterfaceDevice.current().play(.click)
        let ownerListID = row.sourceListID ?? listID
        Task {
            let accepted = await store.submit(.init(action: .outdent, listID: ownerListID, row: row))
            if !accepted { showsError = true }
        }
    }
}

private struct WatchNewReminderView: View {
    let listID: String
    let tint: Color

    @EnvironmentObject private var store: WatchListStore
    @Environment(\.dismiss) private var dismiss
    @State private var draftID = UUID().uuidString
    @State private var title = ""
    @State private var isSaving = false
    @State private var showsError = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    TextField("Title", text: $title)
                        .disabled(isSaving)
                        .onChange(of: title) { _, _ in draftID = UUID().uuidString }

                    Button("Add", action: save)
                        .buttonStyle(.borderedProminent)
                        .tint(tint)
                        .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 8)
            }
            .navigationTitle("New Reminder")
            .alert("Couldn’t update reminder", isPresented: $showsError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.lanError ?? String(localized: "Open Chrono on your paired iPhone and try again."))
            }
        }
    }

    private func save() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSaving = true
        Task {
            let row = WatchReminderRow(id: draftID, title: trimmed, completed: false)
            let accepted = await store.submit(.init(action: .add, listID: listID, row: row))
            isSaving = false
            if accepted { dismiss() } else { showsError = true }
        }
    }
}

private struct WatchListHeader: View {
    let title: Text
    var count: Int? = nil
    var tint: Color = .primary

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            title.font(.headline.weight(.bold))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if let count {
                Text(count, format: .number).font(.title3.weight(.bold)).monospacedDigit()
            }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 14)
    }
}

private struct WatchListEmptyState: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    var showsLANLink = false

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text(title).font(.headline)
                Text(message).font(.caption).foregroundStyle(.secondary)
                if showsLANLink {
                    NavigationLink("Local Network Sync") { WatchLANSettingsView() }
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding()
        }
    }
}

#if DEBUG
#Preview("My Lists") {
    NavigationStack { WatchMyListsView() }
        .environmentObject(WatchListStore(preview: .init(version: 0, lists: [])))
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.dark)
}

#Preview("List Details") {
    NavigationStack { WatchListDetailView(listID: "demo-list-work") }
        .environmentObject(WatchListStore(preview: .init(version: 0, lists: [])))
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.dark)
}
#endif
