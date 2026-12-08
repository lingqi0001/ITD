import ImageIO
import SwiftUI

struct WatchCountdownView: View {
    @EnvironmentObject private var store: WatchListStore
    @Environment(\.locale) private var locale
    var showsPreviewData = false

    @State private var now = Date()

    private var items: [WatchCountdown] {
        showsPreviewData ? Self.designCountdowns(now: now) : store.countdowns
    }
    private var isChinese: Bool { locale.identifier.lowercased().hasPrefix("zh") }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(isChinese ? "倒数日" : "Countdown")
                    .font(.headline)
                Spacer(minLength: 4)
                Text("\(items.count)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.top, 3)
            .padding(.bottom, 5)

            if items.isEmpty {
                VStack(spacing: 6) {
                    Text(store.snapshot == nil
                         ? (isChinese ? "等待 iPhone 同步" : "Waiting for iPhone")
                         : (isChinese ? "还没有倒数日" : "No countdowns yet"))
                        .font(.headline)
                    Text(store.snapshot == nil
                         ? (isChinese ? "在配对的 iPhone 上打开 Chrono 同步倒数日。" : "Open Chrono on your paired iPhone to sync countdowns.")
                         : (isChinese ? "在 iPhone 上的 Chrono 添加倒数日。" : "Add a countdown in Chrono on your iPhone."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(12)
            } else {
                WatchCardStack(minimumTop: 32, fullCards: 2) { layout in
                    ForEach(items) { item in
                        WatchCountdownCard(item: item, now: now, layout: layout)
                            .watchCardScrollEffect(layout)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.black.ignoresSafeArea())
        .task {
            if !showsPreviewData && (store.snapshot == nil || store.lanConnected) { store.refresh() }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
    }

    private static func designCountdowns(now: Date) -> [WatchCountdown] {
        let calendar = Calendar.current
        let newYear = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)) ?? now
        let firstMeet = calendar.date(byAdding: .day, value: -12, to: now) ?? now
        let gaokao = calendar.date(from: DateComponents(year: 2026, month: 6, day: 8)) ?? now
        return [
            previewItem("demo-countdown-2027", "2027", target: newYear, ended: false,
                        color: 0xFFFF_A000, icon: "timer"),
            previewItem("demo-countdown-first-meet", "初次见面", target: firstMeet, ended: true,
                        color: 0xFF8B_A446, icon: "timer"),
            previewItem("demo-countdown-gaokao", "高考结束", target: gaokao, ended: true,
                        color: 0xFF34_C759, icon: "timer")
        ]
    }

    private static func previewItem(_ id: String, _ title: String, target: Date, ended: Bool,
                                    color: UInt32, icon: String) -> WatchCountdown {
        let zone = TimeZone.current
        let previewLocale = Locale(identifier: "zh-Hans")
        let firstLine = target.formatted(Date.FormatStyle(date: .numeric, time: .omitted,
                                                           locale: previewLocale, timeZone: zone)
            .year().month(.defaultDigits).day())
        let secondLine = target.formatted(Date.FormatStyle(date: .numeric, time: .omitted,
                                                            locale: previewLocale, timeZone: zone)
            .year().weekday(.wide))
        return WatchCountdown(id: id, title: title, targetDate: target, ended: ended, timeEnabled: false,
                              timeZoneIdentifier: zone.identifier, colorArgb: color, icon: icon,
                              dateLabel: firstLine, yearWeekdayLabel: secondLine, coverData: nil)
    }
}

private struct WatchCountdownCard: View {
    @Environment(\.locale) private var locale
    let item: WatchCountdown
    let now: Date
    let layout: WatchCardLayout

    private var calendar: Calendar {
        var value = Calendar.current
        value.timeZone = TimeZone(identifier: item.timeZoneIdentifier) ?? .current
        return value
    }

    private var dayDelta: Int {
        guard let target = item.targetDate else { return 0 }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                       to: calendar.startOfDay(for: target)).day ?? 0
    }

    private var timedValue: (value: String, unit: String) {
        let minutes = max(0, Int((item.targetDate?.timeIntervalSince(now) ?? 0) / 60))
        if minutes >= 60 {
            return ("\(minutes / 60)", isChinese ? "小时" : "hr")
        }
        return ("\(minutes)", isChinese ? "分钟" : "min")
    }

    private var isChinese: Bool {
        locale.identifier.lowercased().hasPrefix("zh")
    }

    private var photo: CGImage? {
        guard let coverData = item.coverData,
              let source = CGImageSourceCreateWithData(coverData as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            background

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 5) {
                    Text(item.title)
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 2)
                    Text(item.dateLabel.isEmpty ? (isChinese ? "无日期" : "No date") : item.dateLabel)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .foregroundStyle(.white.opacity(0.82))
                }

                Spacer(minLength: 2)

                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    if item.targetDate != nil && dayDelta != 0 {
                        Text(dayDelta < 0 || item.ended ? (isChinese ? "已经" : "Since") : (isChinese ? "还有" : "In"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    if item.targetDate == nil {
                        Text("—")
                            .font(.system(size: 34, weight: .heavy, design: .rounded))
                    } else if dayDelta == 0 && item.timeEnabled && !item.ended {
                        Text(timedValue.value)
                            .font(.system(size: 34, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                        Text(timedValue.unit)
                            .font(.system(size: 12, weight: .bold))
                    } else if dayDelta == 0 {
                        Text(isChinese ? "今天" : "Today")
                            .font(.system(size: 25, weight: .heavy, design: .rounded))
                    } else {
                        Text("\(abs(dayDelta))")
                            .font(.system(size: 41, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                        Text(isChinese ? "天" : (abs(dayDelta) == 1 ? "day" : "days"))
                            .font(.system(size: 13, weight: .bold))
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .foregroundStyle(.white)

                if !item.yearWeekdayLabel.isEmpty {
                    Text(item.yearWeekdayLabel)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.77))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .watchCardSize(layout)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1) }
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var background: some View {
        if let photo {
            Image(decorative: photo, scale: 1, orientation: .up)
                .resizable()
                .scaledToFill()
                .overlay {
                    LinearGradient(colors: [.black.opacity(0.16), .black.opacity(0.38)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .clipped()
        } else if item.id == "demo-countdown-2027" {
            Image("demo_firework")
                .resizable()
                .scaledToFill()
                .overlay { Color.black.opacity(0.36) }
                .clipped()
        } else if item.id == "demo-countdown-first-meet" {
            Image("demo_mask")
                .resizable()
                .scaledToFill()
                .overlay { Color.black.opacity(0.40) }
                .clipped()
        } else {
            ZStack {
                LinearGradient(colors: [Color(argb: item.colorArgb).opacity(0.78),
                                        Color(argb: item.colorArgb).opacity(0.92),
                                        Color.black.opacity(0.7)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: item.icon)
                    .font(.system(size: 54, weight: .medium))
                    .foregroundStyle(.white.opacity(0.16))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(14)
            }
        }
    }
}

#if DEBUG
#Preview("Countdown · 46 mm") {
    NavigationStack { WatchCountdownView(showsPreviewData: true) }
        .environmentObject(WatchListStore(preview: .designPreview))
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.dark)
}
#endif
