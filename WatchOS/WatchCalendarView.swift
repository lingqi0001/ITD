import ImageIO
import SwiftUI

struct WatchCalendarView: View {
    @EnvironmentObject private var store: WatchListStore
    @Environment(\.locale) private var locale

    let showsPreviewData: Bool
    @State private var selectedDay: Date
    @State private var now = Date()

    init(showsPreviewData: Bool = false) {
        self.showsPreviewData = showsPreviewData
        let calendar = Calendar.current
        let initialDay: Date
        if showsPreviewData {
            initialDay = calendar.date(from: DateComponents(year: 2026, month: 11, day: 7)) ?? Date()
        } else {
            initialDay = calendar.startOfDay(for: Date())
        }
        _selectedDay = State(initialValue: initialDay)
    }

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
        showsPreviewData ? Self.previewEntries : store.calendarEntries
    }

    private var selectedEntries: [WatchCalendarEntry] {
        entries.filter { calendar.isDate($0.day, inSameDayAs: selectedDay) }
    }

    private var highlightedDays: Set<Date> {
        Set(entries.filter { $0.kind != .reminder || !$0.isCompleted }
            .map { calendar.startOfDay(for: $0.day) })
    }

    private var countdownsByID: [String: WatchCountdown] {
        var result = Dictionary(uniqueKeysWithValues: store.countdowns.map { ($0.id, $0) })
        if showsPreviewData {
            result["demo-countdown-2027"] = Self.previewCountdown
        }
        return result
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
                            WatchCalendarCountdownCard(
                                entry: entry,
                                countdown: entry.countdownID.flatMap { countdownsByID[$0] },
                                now: now,
                                isChinese: isChinese,
                                showsPreviewData: showsPreviewData
                            )
                        } else {
                            WatchCalendarEntryRow(entry: entry)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 50)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .background(Color.black.ignoresSafeArea())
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
            guard !showsPreviewData,
                  !store.containsCalendarMonth(month) || store.lanConnected else { return }
            store.refresh(calendarMonth: month)
        }
        .task {
            if !showsPreviewData && (!store.containsCalendarMonth(monthStart) || store.lanConnected) {
                store.refresh(calendarMonth: monthStart)
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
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

    private static var previewEntries: [WatchCalendarEntry] {
        let calendar = Calendar.current
        func day(_ number: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 11, day: number)) ?? Date()
        }
        return [
            WatchCalendarEntry(id: "preview-weekly-report", day: day(7), kind: .reminder,
                               title: "提交周报", meta: "12:00"),
            WatchCalendarEntry(id: "preview-physics", day: day(7), kind: .reminder,
                               title: "交物理作业", meta: "18:00"),
            WatchCalendarEntry(id: "preview-new-year", day: day(7), kind: .countdown,
                               title: "2027", meta: "", calendarColorArgb: 0xFFFFA000,
                               countdownID: "demo-countdown-2027"),
            WatchCalendarEntry(id: "preview-room", day: day(8), kind: .reminder,
                               title: "预订会议室", meta: ""),
            WatchCalendarEntry(id: "preview-call", day: day(10), kind: .reminder,
                               title: "客户电话", meta: "14:30")
        ]
    }

    private static var previewCountdown: WatchCountdown {
        let date = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 1)) ?? Date()
        return WatchCountdown(id: "demo-countdown-2027", title: "2027", targetDate: date,
                              ended: false, timeEnabled: false, timeZoneIdentifier: TimeZone.current.identifier,
                              colorArgb: 0xFFFFA000, icon: "timer", dateLabel: "2027.1.1",
                              yearWeekdayLabel: "2027年1月1日 · 周五", coverData: nil)
    }
}

private struct WatchCalendarEntryRow: View {
    let entry: WatchCalendarEntry

    var body: some View {
        HStack(spacing: 6) {
            Text(entry.title)
                .font(.system(size: 12))
                .lineLimit(1)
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
    let showsPreviewData: Bool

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
        if showsPreviewData && entry.countdownID == "demo-countdown-2027" { return "25" }
        return countdown?.targetDate == nil ? "—" : "\(abs(dayDelta))"
    }

    private var dateText: String {
        if showsPreviewData && entry.countdownID == "demo-countdown-2027" { return "2027.1.1" }
        return countdown?.dateLabel ?? ""
    }

    private var leadText: String {
        if showsPreviewData && entry.countdownID == "demo-countdown-2027" { return "还有" }
        if dayDelta == 0 { return isChinese ? "今天" : "Today" }
        return dayDelta < 0 || countdown?.ended == true ? (isChinese ? "已经" : "Since") : (isChinese ? "还有" : "In")
    }

    var body: some View {
        ZStack {
            background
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
        }
        .frame(height: 92)
        .frame(maxWidth: .infinity)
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
        } else if entry.countdownID == "demo-countdown-2027" {
            Image("demo_firework")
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

#if DEBUG
#Preview("Calendar · 46 mm") {
    NavigationStack { WatchCalendarView(showsPreviewData: true) }
        .environmentObject(WatchListStore(preview: .designPreview))
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.dark)
}
#endif
