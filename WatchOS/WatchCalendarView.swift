import ImageIO
import SwiftUI

private enum WatchCalendarRoute: Hashable {
    case reminder(listID: String, rowID: String)
    case event(WatchCalendarEntry)
    case countdown(String)
}

struct WatchCalendarView: View {
    @EnvironmentObject private var store: WatchListStore
    @Environment(\.locale) private var locale

    @State private var selectedDay = Calendar.current.startOfDay(for: Date())
    @State private var now = Date()

    private var isChinese: Bool { locale.identifier.lowercased().hasPrefix("zh") }

    private var calendar: Calendar {
        var value = Calendar.current
        value.firstWeekday = 1
        return value
    }

    private var monthStart: Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: selectedDay))
            ?? calendar.startOfDay(for: selectedDay)
    }

    private var monthTitle: String {
        let year = calendar.component(.year, from: monthStart)
        let month = calendar.component(.month, from: monthStart)
        return isChinese ? "\(year)年\(month)月" : monthStart.formatted(.dateTime.month(.wide).year())
    }

    private var cells: [Date?] {
        let firstWeekday = calendar.component(.weekday, from: monthStart)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7
        let days = calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 30
        var result = Array<Date?>(repeating: nil, count: leading)
        for offset in 0..<days {
            result.append(calendar.date(byAdding: .day, value: offset, to: monthStart))
        }
        while result.count % 7 != 0 { result.append(nil) }
        return result
    }

    private var entries: [WatchCalendarEntry] {
        store.calendarEntries
    }

    private var selectedEntries: [WatchCalendarEntry] {
        entries.filter { calendar.isDate($0.day, inSameDayAs: selectedDay) }
    }

    private var highlightedDays: Set<Date> {
        Set(entries.filter { $0.kind != .reminder || !$0.isCompleted }
            .map { calendar.startOfDay(for: $0.day) })
    }

    private var countdownsByID: [String: WatchCountdown] {
        Dictionary(store.countdowns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 4) {
                Text(monthTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)

                HStack(spacing: 0) {
                    ForEach(Array(weekdayLabels.enumerated()), id: \.offset) { index, label in
                        Text(label)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color(argb: 0xFF8E8E93))
                            .frame(maxWidth: .infinity)
                            .accessibilityHidden(true)
                    }
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                        if let date {
                            dayCell(date)
                        } else {
                            Color.clear.frame(height: 22)
                        }
                    }
                }

                HStack(alignment: .firstTextBaseline) {
                    Text(selectedDayTitle)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color(argb: 0xFFFF5C5C))
                    Spacer()
                    Text("\(selectedEntries.count)")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                .padding(.horizontal, 4)
                .padding(.top, 8)
                .overlay(alignment: .top) {
                    Rectangle().fill(Color(argb: 0xFF2C2C2E)).frame(height: 0.5)
                }

                if selectedEntries.isEmpty {
                    Text(isChinese ? "没有日程或提醒" : "No Events or Reminders")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(argb: 0xFFA1A1A6))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .padding(.top, 10)
                } else {
                    ForEach(selectedEntries) { entry in
                        if entry.kind == .countdown {
                            if let countdownID = entry.countdownID {
                                NavigationLink(value: WatchCalendarRoute.countdown(countdownID)) {
                                    WatchCalendarCountdownCard(
                                        entry: entry,
                                        countdown: countdownsByID[countdownID],
                                        now: now,
                                        isChinese: isChinese
                                    )
                                }
                                .buttonStyle(.plain)
                            } else {
                                WatchCalendarCountdownCard(
                                    entry: entry,
                                    countdown: nil,
                                    now: now,
                                    isChinese: isChinese
                                )
                            }
                        } else {
                            NavigationLink(value: route(for: entry)) {
                                WatchCalendarEntryRow(entry: entry)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .background(Color.black.ignoresSafeArea())
        .navigationDestination(for: WatchCalendarRoute.self) { route in
            switch route {
            case .reminder(let listID, let rowID):
                WatchReminderDetailView(listID: listID, rowID: rowID)
            case .event(let entry):
                WatchCalendarEventDetailView(entry: entry, isChinese: isChinese)
            case .countdown(let id):
                WatchCountdownPreviewView(countdownID: id)
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 30).onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > abs(value.translation.height), abs(dx) > 30 else { return }
                let delta = dx < 0 ? 1 : -1
                let nextMonth = calendar.date(byAdding: .month, value: delta, to: monthStart) ?? monthStart
                withAnimation(.snappy) {
                    selectedDay = nextMonth
                }
            }
        )
        .onChange(of: monthStart) { _, month in
            guard !store.containsCalendarMonth(month) || store.lanConnected else { return }
            store.refresh(calendarMonth: month)
        }
        .task {
            if !store.containsCalendarMonth(monthStart) || store.lanConnected {
                store.refresh(calendarMonth: monthStart)
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
    }

    private func route(for entry: WatchCalendarEntry) -> WatchCalendarRoute {
        if entry.kind == .reminder {
            let candidateID = entry.id.hasPrefix("reminder:")
                ? String(entry.id.dropFirst("reminder:".count))
                : entry.id
            if let list = store.regularLists.first(where: { $0.rows.contains { $0.id == candidateID && $0.parentID == nil } }) {
                return .reminder(listID: list.id, rowID: candidateID)
            }
            if let list = store.regularLists.first(where: { $0.rows.contains { $0.title == entry.title && $0.parentID == nil } }),
               let row = list.rows.first(where: { $0.title == entry.title && $0.parentID == nil }) {
                return .reminder(listID: list.id, rowID: row.id)
            }
        }
        return .event(entry)
    }

    private var weekdayLabels: [String] {
        isChinese ? ["日", "一", "二", "三", "四", "五", "六"] : ["S", "M", "T", "W", "T", "F", "S"]
    }

    private var selectedDayTitle: String {
        let month = calendar.component(.month, from: selectedDay)
        let day = calendar.component(.day, from: selectedDay)
        return isChinese ? "\(month)月\(day)日" : selectedDay.formatted(.dateTime.month(.abbreviated).day())
    }

    private func dayCell(_ date: Date) -> some View {
        let selected = calendar.isDate(date, inSameDayAs: selectedDay)
        let hasItems = highlightedDays.contains(calendar.startOfDay(for: date))
        let number = calendar.component(.day, from: date)
        return Button {
            withAnimation(.snappy) { selectedDay = date }
        } label: {
            Text("\(number)")
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(selected ? .white : Color(argb: hasItems ? 0xFF65B6F2 : 0xFFFFFFFF))
                .frame(width: 20, height: 20)
                .background(selected ? Color(argb: 0xFFFF5C5C) : .clear, in: Circle())
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(date.formatted(date: .complete, time: .omitted)))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct WatchCalendarEntryRow: View {
    let entry: WatchCalendarEntry

    var body: some View {
        HStack(spacing: 6) {
            Text(entry.title)
                .font(.system(size: 12))
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !entry.meta.isEmpty {
                Text(entry.meta)
                    .font(.system(size: 10))
                    .foregroundStyle(Color(argb: 0xFFA1A1A6))
                    .lineLimit(1)
            }
        }
        .frame(minHeight: 26)
        .padding(.horizontal, 4)
        .opacity(entry.isCompleted ? 0.45 : 1)
        .accessibilityElement(children: .combine)
    }
}

private struct WatchCalendarCountdownCard: View {
    let entry: WatchCalendarEntry
    let countdown: WatchCountdown?
    let now: Date
    let isChinese: Bool

    private var dayDelta: Int {
        let target = entry.day
        var calendar = Calendar.current
        calendar.timeZone = TimeZone(identifier: countdown?.timeZoneIdentifier ?? "") ?? .current
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                       to: calendar.startOfDay(for: target)).day ?? 0
    }

    private var photo: CGImage? {
        guard let data = countdown?.coverData,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private var daysText: String {
        return countdown?.targetDate == nil ? "—" : "\(abs(dayDelta))"
    }

    private var dateText: String {
        return countdown?.dateLabel ?? ""
    }

    private var leadText: String {
        if dayDelta == 0 { return isChinese ? "今天" : "Today" }
        return dayDelta < 0 || countdown?.ended == true ? (isChinese ? "已经" : "Since") : (isChinese ? "还有" : "In")
    }

    var body: some View {
        // The text sets the card's size and the picture fills behind it. With the picture inside a ZStack,
        // scaledToFill made the stack as large as the image and pushed the text out of the clipped card.
        VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(entry.title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 2)
                    Text(dateText)
                        .font(.system(size: 11))
                        .opacity(0.85)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(leadText).font(.system(size: 12, weight: .semibold))
                    Text(daysText)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if countdown?.targetDate != nil && dayDelta != 0 {
                        Text(isChinese ? "天" : (abs(dayDelta) == 1 ? "day" : "days"))
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .frame(height: 92)
        .background { background }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var background: some View {
        if let photo {
            Image(decorative: photo, scale: 1, orientation: .up)
                .resizable()
                .scaledToFill()
                .overlay { Color.black.opacity(0.38) }
                .clipped()
        } else if let name = entry.countdownID.flatMap(WatchDemoData.coverImageName) {
            Image(name)
                .resizable()
                .scaledToFill()
                .overlay { Color.black.opacity(0.38) }
                .clipped()
        } else {
            LinearGradient(colors: [Color(argb: entry.calendarColorArgb).opacity(0.72),
                                    Color(argb: entry.calendarColorArgb).opacity(0.94)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

private struct WatchCalendarEventDetailView: View {
    let entry: WatchCalendarEntry
    let isChinese: Bool

    private var tint: Color { Color(argb: entry.calendarColorArgb) }

    private var dayText: String {
        if isChinese {
            let cal = Calendar.current
            return "\(cal.component(.year, from: entry.day))年\(cal.component(.month, from: entry.day))月\(cal.component(.day, from: entry.day))日"
        }
        return entry.day.formatted(date: .abbreviated, time: .omitted)
    }

    var body: some View {
        WatchCardStack(minimumTop: 28) { layout in
            detailCard(icon: "calendar", title: isChinese ? "标题" : "Title", value: entry.title, layout: layout)
            detailCard(icon: "clock", title: isChinese ? "日期与时间" : "Date & Time",
                       value: entry.meta.isEmpty ? dayText : "\(dayText) · \(entry.meta)",
                       layout: layout)
            if entry.kind == .reminder {
                detailCard(icon: entry.isCompleted ? "checkmark.circle.fill" : "circle",
                           title: isChinese ? "状态" : "Status",
                           value: entry.isCompleted ? (isChinese ? "已完成" : "Completed") : (isChinese ? "未完成" : "Incomplete"),
                           layout: layout)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .watchWhiteTitle(isChinese ? "详细信息" : "Details")
    }

    private func detailCard(icon: String, title: String, value: String, layout: WatchCardLayout) -> some View {
        let shape = RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius, style: .continuous)
        return HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text(value)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(argb: 0xFFA1A1A6))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 2)
        .watchCardSize(layout)
        .background(WatchCardLayout.surface, in: shape)
        .contentShape(shape)
        .watchCardScrollEffect(layout)
    }
}

#if DEBUG
#Preview("Calendar · 46 mm") {
    NavigationStack { WatchCalendarView() }
        .environmentObject(WatchListStore(preview: .init(version: 0, lists: [])))
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.dark)
}
#endif
