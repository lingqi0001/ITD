import SwiftUI

struct WatchCourseView: View {
    @EnvironmentObject private var store: WatchListStore
    @Environment(\.locale) private var locale

    @State private var dayOffset = 0
    @State private var now = Date()

    private var isChinese: Bool { locale.identifier.lowercased().hasPrefix("zh") }

    private var dayDate: Date {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: dayOffset, to: today) ?? today
    }

    private var dayLabel: String {
        if dayOffset == 0 { return isChinese ? "今天" : "Today" }
        let calendar = Calendar.current
        if (1...6).contains(dayOffset) {
            if isChinese {
                let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
                let index = calendar.component(.weekday, from: dayDate) - 1
                if weekdays.indices.contains(index) { return weekdays[index] }
            }
            return dayDate.formatted(.dateTime.weekday(.abbreviated))
        }
        let month = calendar.component(.month, from: dayDate)
        let day = calendar.component(.day, from: dayDate)
        return "\(month)/\(String(format: "%02d", day))"
    }

    static func initialFocusID(in courses: [WatchCourseOccurrence], now: Date) -> String? {
        if let active = courses.first(where: { $0.startAt <= now && now < $0.endAt }) {
            return active.id
        }
        return courses.first(where: { $0.startAt > now })?.id
    }

    var body: some View {
        let dayCourses = store.courses(on: dayDate, now: now)
        let focusID = dayOffset == 0 ? Self.initialFocusID(in: dayCourses, now: now) : nil

        let header = HStack(spacing: 6) {
                Text(dayLabel)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    dayOffset -= 1
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Color(argb: 0xFF2C2C2E), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(isChinese ? "前一天" : "Previous day"))

                Button {
                    dayOffset += 1
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Color(argb: 0xFF2C2C2E), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(isChinese ? "后一天" : "Next day"))
            }
            .padding(.horizontal, 14)
            .frame(maxHeight: .infinity, alignment: .center)

        VStack(spacing: 0) {
            if dayCourses.isEmpty {
                header.frame(height: 32)
                VStack(spacing: 6) {
                    Text(isChinese ? "这一天没有课程" : "No classes")
                        .font(.headline)
                    if store.snapshot == nil && !store.demoDataEnabled {
                        Text(isChinese ? "在配对的 iPhone 上打开 Chrono 同步课程表。" : "Open Chrono on your paired iPhone to sync courses.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(12)
            } else {
                WatchCourseDayStack(
                    courses: dayCourses,
                    now: now,
                    isToday: dayOffset == 0,
                    isChinese: isChinese,
                    initialScrollID: focusID,
                    snapshotVersion: store.snapshot?.version,
                    header: AnyView(header)
                )
                .id(dayOffset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black.ignoresSafeArea())
        .task {
            if store.snapshot == nil || store.lanConnected { store.refresh() }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
    }
}

private struct WatchCourseDayStack: View {
    let courses: [WatchCourseOccurrence]
    let now: Date
    let isToday: Bool
    let isChinese: Bool
    let snapshotVersion: UInt64?
    /// Day title and previous/next buttons; scrolls up with the cards instead of staying pinned.
    let header: AnyView

    @State private var scrollID: String?

    init(courses: [WatchCourseOccurrence], now: Date, isToday: Bool, isChinese: Bool,
         initialScrollID: String?, snapshotVersion: UInt64?, header: AnyView) {
        self.header = header
        self.courses = courses
        self.now = now
        self.isToday = isToday
        self.isChinese = isChinese
        self.snapshotVersion = snapshotVersion
        _scrollID = State(initialValue: initialScrollID)
    }

    private var nextUpcomingID: String? {
        guard isToday else { return nil }
        return courses.first(where: { $0.startAt > now })?.id
    }

    private func tag(for course: WatchCourseOccurrence) -> String {
        guard isToday else { return "" }
        if now >= course.endAt { return isChinese ? "已结束" : "Ended" }
        if course.startAt <= now && now < course.endAt { return isChinese ? "进行中" : "In Class" }
        if course.id == nextUpcomingID { return isChinese ? "下一节" : "Next" }
        return ""
    }

    var body: some View {
        WatchCardStack(
            fullCards: 2,
            peekFraction: 0.08,
            allowsTopAlignmentForLastCard: true,
            scrollPosition: $scrollID,
            headerHeight: 32,
            header: header
        ) { layout in
            ForEach(courses) { course in
                // Short slots (42 mm) get a two-line card so nothing spills past the card.
                WatchCourseCard(course: course, tag: tag(for: course), compact: layout.cardHeight < 62)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: layout.cardHeight, maxHeight: layout.largeText ? nil : layout.cardHeight)
                    .clipShape(RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius, style: .continuous))
                    .watchCardScrollEffect(layout)
                    .id(course.id)
            }
        }
        .onChange(of: snapshotVersion) { _, _ in
            guard isToday else { return }
            if scrollID == nil || !courses.contains(where: { $0.id == scrollID }) {
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    scrollID = WatchCourseView.initialFocusID(in: courses, now: now)
                }
            }
        }
    }
}

private struct WatchCourseCard: View {
    let course: WatchCourseOccurrence
    let tag: String
    var compact = false

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    private var backgroundColor: Color {
        if course.isPastelColor == true { return Color(argb: course.colorArgb) }
        let raw = Color(argb: course.colorArgb)
        if HomeCardPalette.luma(of: raw) > 0.65 { return raw }
        return HomeCardPalette.forList(course.colorArgb).colors[0]
    }

    private var timeRange: String {
        "\(Self.timeFormatter.string(from: course.startAt)) – \(Self.timeFormatter.string(from: course.endAt))"
    }

    private var placeText: String {
        [course.room, course.teacher]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius, style: .continuous)

        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(course.name)
                    .font(.system(size: 15, weight: .bold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if !tag.isEmpty {
                    Text(tag)
                        .font(.system(size: 12, weight: .semibold))
                        .opacity(0.75)
                        .lineLimit(1)
                }
            }

            if compact {
                // Time and room share one line.
                Text([timeRange, course.room.trimmingCharacters(in: .whitespacesAndNewlines)]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            } else {
                Text(timeRange)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
            }

            if !compact && !placeText.isEmpty {
                Text(placeText)
                    .font(.system(size: 12))
                    .opacity(0.75)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .foregroundStyle(Color(argb: 0xFF1C1C1E))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(backgroundColor, in: shape)
        .clipShape(shape)
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
#Preview("Courses · 46 mm") {
    NavigationStack { WatchCourseView() }
        .environmentObject(WatchListStore(preview: .init(version: 0, lists: [])))
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.dark)
}
#endif
