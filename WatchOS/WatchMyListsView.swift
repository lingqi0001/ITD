import SwiftUI

struct WatchMyListsView: View {
    @EnvironmentObject private var store: WatchListStore

    var body: some View {
        VStack(spacing: 0) {
            WatchListHeader(title: Text("My Lists"))

            if store.lists.isEmpty {
                WatchListEmptyState(
                    title: store.snapshot == nil ? "Waiting for iPhone" : "No lists yet",
                    message: store.snapshot == nil ? "Open Chrono on your paired iPhone to sync your lists." : "Create a list in Chrono on your iPhone.",
                    showsLANLink: store.snapshot == nil
                )
            } else {
                WatchCardStack { layout in
                    ForEach(store.lists) { list in
                        NavigationLink(value: list.id) {
                            WatchListCard(list: list, layout: layout)
                        }
                        .buttonStyle(.plain)
                        .watchCardScrollEffect(layout)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.black.ignoresSafeArea())
        .navigationDestination(for: String.self) { listID in
            WatchListDetailView(listID: listID)
        }
        .onAppear { if store.snapshot == nil || store.lanConnected { store.refresh() } }
    }
}

private struct WatchListCard: View {
    let list: WatchReminderList
    let layout: WatchCardLayout

    var body: some View {
        let palette = HomeCardPalette.forList(list.colorArgb)
        let shape = RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius, style: .continuous)

        HStack(spacing: 10) {
            ListGlyph(systemName: list.icon, size: 24, fontSize: 21)
                .frame(width: 26)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(list.name).font(.headline)
                if let title = list.firstIncompleteTitle {
                    Text(title).font(.caption2).opacity(0.82)
                }
            }
            .lineLimit(layout.largeText ? nil : 1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(list.displayedCount, format: .number)
                .font(.title3.weight(.bold))
                .monospacedDigit()
        }
        .foregroundStyle(palette.isLight ? HomeCardPalette.darkInk : .white)
        .watchCardSize(layout)
        .background {
            HomeCardGradient(colors: palette.colors, centerX: palette.centerX,
                             cornerRadius: WatchCardLayout.cornerRadius)
        }
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }
}

struct WatchListDetailView: View {
    let listID: String

    @EnvironmentObject private var store: WatchListStore
    @State private var showsAddReminder = false
    @State private var showsError = false
    @State private var isSaving = false
    @State private var showsCompleted: Bool?

    var body: some View {
        Group {
            if let list = store.lists.first(where: { $0.id == listID }) {
                listPage(list)
            } else {
                WatchListEmptyState(title: "List unavailable", message: "This list is no longer on your iPhone.")
            }
        }
        .background(Color.black.ignoresSafeArea())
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
        let visibleRows = list.visibleRows(showingCompleted: showingCompleted)

        return VStack(spacing: 0) {
            WatchListHeader(title: Text(list.name), count: list.displayedCount, tint: tint)

            WatchCardStack { layout in
                ForEach(visibleRows) { row in
                    Button {
                        toggle(row)
                    } label: {
                        reminderCard(row, tint: tint, layout: layout)
                    }
                    .buttonStyle(.plain)
                    .disabled(isSaving)
                    .watchCardScrollEffect(layout)
                }
                if visibleRows.isEmpty {
                    Text(store.snapshot == nil && !store.lanConnected ? "Waiting for iPhone" : "No reminders to show")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                if !list.isCompletedSmartList {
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
                    .disabled(isSaving || (store.snapshot == nil && !store.lanConnected))
                    .watchCardScrollEffect(layout)
                }

                if list.rows.contains(where: \.completed) {
                    Button(LocalizedStringKey(showingCompleted ? "Hide Completed" : "Show Completed")) {
                        showsCompleted = !showingCompleted
                    }
                    .font(.caption)
                }
            }
        }
        .sheet(isPresented: $showsAddReminder) {
            WatchNewReminderView(listID: listID, tint: tint)
        }
    }

    private func reminderCard(_ row: WatchReminderRow, tint: Color, layout: WatchCardLayout) -> some View {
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
                .strikethrough(row.completed)
                .lineLimit(layout.largeText ? nil : (layout.cardHeight < 44 ? 1 : 2))
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .watchCardSize(layout)
        .background(WatchCardLayout.surface, in: shape)
        .contentShape(shape)
        .padding(.leading, child ? 16 : 0)
        .accessibilityValue(row.completed ? Text("Completed") : Text("Incomplete"))
    }

    private func toggle(_ row: WatchReminderRow) {
        isSaving = true
        Task {
            let accepted = await store.submit(.init(action: .toggle, listID: listID, row: row))
            isSaving = false
            showsError = !accepted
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
extension WatchListsSnapshot {
    static let designPreview = WatchListsSnapshot(version: 0, lists: [
        previewList("工作", color: 0xFF007AFF, icon: "briefcase.fill", titles: [
            "提交周报", "准备周三评审", "回复客户邮件", "预订会议室", "更新项目文档", "约下周一对一", "发出反馈", "检查设计稿"
        ]),
        previewList("买菜", color: 0xFF34C759, icon: "cart.fill", titles: ["牛奶", "鸡蛋", "面包", "水果"]),
        previewList("读书", color: 0xFFFF9500, icon: "book.fill", titles: ["读完第 6 章", "整理摘录", "写读书笔记"]),
        previewList("生日礼物", color: 0xFFFFCC00, icon: "gift.fill", titles: ["买包装纸", "写生日贺卡"])
    ])

    private static func previewList(_ name: String, color: UInt32, icon: String, titles: [String]) -> WatchReminderList {
        WatchReminderList(id: name, name: name, colorArgb: color, icon: icon, showCompleted: true,
                          rows: titles.map { WatchReminderRow(id: $0, title: $0, completed: false) })
    }
}

#Preview("My Lists") {
    NavigationStack { WatchMyListsView() }
        .environmentObject(WatchListStore(preview: .designPreview))
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.dark)
}

#Preview("List Details") {
    NavigationStack { WatchListDetailView(listID: "工作") }
        .environmentObject(WatchListStore(preview: .designPreview))
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.dark)
}
#endif
