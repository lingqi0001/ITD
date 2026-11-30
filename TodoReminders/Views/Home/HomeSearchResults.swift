import SwiftUI

/// Search results grouped by list, shown in place of the home content while searching.
struct HomeSearchResults: View {
    @EnvironmentObject private var store: ReminderStore
    let query: String
    let onInfo: (String) -> Void
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    private struct ResultGroup: Identifiable {
        let list: ReminderList
        let refs: [ReminderRef]
        var id: String { list.id }
    }

    private var groups: [ResultGroup] {
        let results = store.search(query)
        let byList = Dictionary(grouping: results, by: \.listId)
        return store.reminderLists.compactMap { list -> ResultGroup? in
            guard let refs = byList[list.id], !refs.isEmpty else { return nil }
            return ResultGroup(list: list, refs: refs)
        }
    }

    var body: some View {
        let groups = self.groups
        if groups.isEmpty {
            if isPixel {
                VStack(spacing: 10) {
                    PixelText(String(localized: "No Results"), rows: 14, cell: 2)
                    Text("No results for \"\(query)\".").font(.subheadline).foregroundStyle(px.inkDim)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView.search(text: query)
            }
        } else {
            List {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.refs) { ref in
                            ReminderRow(ref: ref, showListName: false) {
                                onInfo(ref.reminder.id)
                            }
                            .reminderRowActions(ref, leading: .none) { onInfo(ref.reminder.id) }
                        }
                    } header: {
                        if isPixel {
                            PixelText(group.list.name, color: group.list.color, rows: 13, cell: 1.5)
                                .textCase(nil)
                        } else {
                            Text(group.list.name)
                                .font(.title3.bold())
                                .foregroundStyle(group.list.color)
                                .textCase(nil)
                        }
                    }
                }
            }
            .homeListStyle(pixel: isPixel)
            .homePixelListChrome()
            .safeAreaPadding(.bottom, 72)
        }
    }
}
