import ImageIO
import SwiftUI

private struct WatchCountdownPreviewRoute: Hashable {
    let id: String
}

private enum WatchCountdownFilter: String, CaseIterable, Identifiable {
    case all, countdown, countup
    var id: String { rawValue }

    func title(isChinese: Bool) -> String {
        switch self {
        case .all: isChinese ? "全部" : "All"
        case .countdown: isChinese ? "倒数日" : "Countdowns"
        case .countup: isChinese ? "正数日" : "Count-ups"
        }
    }
}

struct WatchCountdownView: View {
    @EnvironmentObject private var store: WatchListStore
    @Environment(\.locale) private var locale

    @State private var now = Date()
    @State private var filter: WatchCountdownFilter = .all
    @State private var showsFilterSheet = false

    private var items: [WatchCountdown] {
        store.countdowns
    }

    private var isChinese: Bool { locale.identifier.lowercased().hasPrefix("zh") }

    private func isCountup(_ item: WatchCountdown) -> Bool {
        WatchCountdownDisplay(item: item, now: now, isChinese: isChinese).isPast
    }

    private var filteredItems: [WatchCountdown] {
        switch filter {
        case .all: items
        case .countdown: items.filter { !isCountup($0) }
        case .countup: items.filter { isCountup($0) }
        }
    }

    private var pinnedItems: [WatchCountdown] {
        filteredItems.filter { $0.pinned == true }
    }

    private var unpinnedCountdowns: [WatchCountdown] {
        guard filter != .countup else { return [] }
        return filteredItems.filter { $0.pinned != true && !isCountup($0) }
    }

    private var unpinnedCountups: [WatchCountdown] {
        guard filter != .countdown else { return [] }
        return filteredItems.filter { $0.pinned != true && isCountup($0) }
    }

    var body: some View {
        let header = Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                showsFilterSheet = true
            }
        } label: {
            HStack(spacing: 4) {
                Text(filter.title(isChinese: isChinese))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        Group {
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
            } else if filteredItems.isEmpty {
                VStack(spacing: 0) {
                    header.frame(height: 30)
                    VStack(spacing: 6) {
                        Text(filter == .countdown
                             ? (isChinese ? "没有倒数日" : "No Countdowns")
                             : (isChinese ? "没有正数日" : "No Count-ups"))
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(12)
                }
            } else {
                WatchCardStack(fullCards: 2, peekFraction: 0.08, headerHeight: 30, header: AnyView(header)) { layout in
                    if !pinnedItems.isEmpty {
                        sectionHeader(isChinese ? "置顶" : "Pinned")
                        ForEach(pinnedItems) { item in
                            countdownCardLink(item, layout: layout)
                        }
                    }
                    if !unpinnedCountdowns.isEmpty {
                        if !pinnedItems.isEmpty || !unpinnedCountups.isEmpty {
                            sectionHeader(isChinese ? "倒数日" : "Countdowns")
                        }
                        ForEach(unpinnedCountdowns) { item in
                            countdownCardLink(item, layout: layout)
                        }
                    }
                    if !unpinnedCountups.isEmpty {
                        if !pinnedItems.isEmpty || !unpinnedCountdowns.isEmpty {
                            sectionHeader(isChinese ? "正数日" : "Count-ups")
                        }
                        ForEach(unpinnedCountups) { item in
                            countdownCardLink(item, layout: layout)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black.ignoresSafeArea())
        .navigationBarBackButtonHidden(showsFilterSheet)
        .toolbar {
            if showsFilterSheet {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                            showsFilterSheet = false
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .accessibilityLabel(Text(isChinese ? "返回" : "Back"))
                }
            }
        }
        .overlay {
            if showsFilterSheet {
                filterMenuOverlay
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .navigationDestination(for: WatchCountdownPreviewRoute.self) { route in
            WatchCountdownPreviewView(countdownID: route.id)
        }
        .task {
            if store.snapshot == nil || store.lanConnected { store.refresh() }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
    }

    private var filterMenuOverlay: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                        showsFilterSheet = false
                    }
                }

            VStack(spacing: 8) {
                ForEach(WatchCountdownFilter.allCases) { option in
                    Button {
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                            filter = option
                            showsFilterSheet = false
                        }
                    } label: {
                        HStack {
                            Spacer(minLength: 18)
                            Text(option.title(isChinese: isChinese))
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                            Spacer(minLength: 4)
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.green)
                                .opacity(filter == option ? 1 : 0)
                                .frame(width: 18)
                        }
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Color(argb: 0xFF3A3A3C).opacity(0.92), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.bold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }

    private func countdownCardLink(_ item: WatchCountdown, layout: WatchCardLayout) -> some View {
        NavigationLink(value: WatchCountdownPreviewRoute(id: item.id)) {
            WatchCountdownCard(item: item, now: now, isChinese: isChinese)
                .frame(maxWidth: .infinity)
                .frame(minHeight: layout.cardHeight, maxHeight: layout.largeText ? nil : layout.cardHeight)
                .clipShape(RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .watchCardScrollEffect(layout)
    }
}

private struct WatchCountdownDisplay {
    let item: WatchCountdown
    let now: Date
    let isChinese: Bool

    var calendar: Calendar {
        var value = Calendar.current
        value.timeZone = TimeZone(identifier: item.timeZoneIdentifier) ?? .current
        return value
    }

    var dayDelta: Int {
        guard let target = item.targetDate else { return 0 }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                       to: calendar.startOfDay(for: target)).day ?? 0
    }

    var isPast: Bool {
        item.targetDate != nil && (dayDelta < 0 || item.ended)
    }

    var isTodayTimed: Bool {
        item.targetDate != nil && dayDelta == 0 && item.timeEnabled && !item.ended
    }

    var isToday: Bool {
        item.targetDate != nil && dayDelta == 0 && !isTodayTimed
    }

    var photo: CGImage? {
        guard let coverData = item.coverData,
              let source = CGImageSourceCreateWithData(coverData as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    var coverImageName: String? {
        WatchDemoData.coverImageName(for: item.id)
    }

    var hasCover: Bool {
        photo != nil || coverImageName != nil
    }

    var palette: HomeCardPalette {
        HomeCardPalette.forList(item.colorArgb)
    }

    var foregroundColor: Color {
        hasCover ? .white : (palette.isLight ? HomeCardPalette.darkInk : .white)
    }

    func leadText(includeFuture: Bool) -> String? {
        guard item.targetDate != nil, !isToday else { return nil }
        if isPast { return isChinese ? "已经" : "Since" }
        return includeFuture ? (isChinese ? "还有" : "In") : nil
    }

    var valueText: String {
        guard let target = item.targetDate else { return "—" }
        if isTodayTimed {
            let minutes = max(0, Int(target.timeIntervalSince(now) / 60))
            return minutes >= 60 ? "\(minutes / 60)" : "\(minutes)"
        }
        if isToday { return isChinese ? "今天" : "Today" }
        return "\(abs(dayDelta))"
    }

    var unitText: String? {
        guard let target = item.targetDate, !isToday else { return nil }
        if isTodayTimed {
            let minutes = max(0, Int(target.timeIntervalSince(now) / 60))
            return minutes >= 60 ? (isChinese ? "小时" : "hr") : (isChinese ? "分钟" : "min")
        }
        return isChinese ? "天" : (abs(dayDelta) == 1 ? "day" : "days")
    }

    var dateText: String {
        item.dateLabel.isEmpty ? (isChinese ? "无日期" : "No date") : item.dateLabel
    }
}

private struct WatchCountdownCard: View {
    let item: WatchCountdown
    let now: Date
    let isChinese: Bool

    var body: some View {
        let display = WatchCountdownDisplay(item: item, now: now, isChinese: isChinese)
        let shape = RoundedRectangle(cornerRadius: WatchCardLayout.cornerRadius, style: .continuous)

        ZStack {
            cardBackground(display)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(display.dateText)
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .opacity(0.85)
                }

                Spacer(minLength: 2)

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let lead = display.leadText(includeFuture: true) {
                        Text(lead)
                            .font(.system(size: 12, weight: .semibold))
                            .opacity(0.9)
                    }
                    Text(display.valueText)
                        .font(.system(size: display.isToday ? 20 : 25, weight: .bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if let unit = display.unitText {
                        Text(unit)
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
            }
            .foregroundStyle(display.foregroundColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            // Take exactly the slot the card stack gives (not the content's own height), so the picture,
            // the clip and the text all stay inside the card instead of spilling onto the next one.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func cardBackground(_ display: WatchCountdownDisplay) -> some View {
        if let photo = display.photo {
            Color.clear
                .overlay {
                    Image(decorative: photo, scale: 1, orientation: .up)
                        .resizable()
                        .scaledToFill()
                }
                .overlay { Color.black.opacity(0.38) }
                .clipped()
        } else if let name = display.coverImageName {
            Color.clear
                .overlay {
                    Image(name)
                        .resizable()
                        .scaledToFill()
                }
                .overlay { Color.black.opacity(0.38) }
                .clipped()
        } else {
            let palette = display.palette
            HomeCardGradient(colors: palette.colors, centerX: palette.centerX,
                             cornerRadius: WatchCardLayout.cornerRadius)
        }
    }
}

struct WatchCountdownPreviewView: View {
    let countdownID: String

    @EnvironmentObject private var store: WatchListStore
    @Environment(\.locale) private var locale

    @State private var now = Date()

    private var isChinese: Bool { locale.identifier.lowercased().hasPrefix("zh") }

    var body: some View {
        Group {
            if let item = store.countdowns.first(where: { $0.id == countdownID }) {
                previewContent(item)
            } else {
                Text(isChinese ? "倒数日不可用" : "Countdown unavailable")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black.ignoresSafeArea())
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
    }

    @ViewBuilder
    private func previewContent(_ item: WatchCountdown) -> some View {
        let display = WatchCountdownDisplay(item: item, now: now, isChinese: isChinese)

        // The text decides the layout and is pinned to the bottom of the screen; the photo only fills behind it.
        // (With the photo inside a ZStack, scaledToFill made the stack taller than the screen and the
        // "bottom" text landed near the middle.)
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                Text(item.title)
                    .font(.system(size: 15, weight: .bold))
                    .lineLimit(1)
                    .truncationMode(.tail)

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let lead = display.leadText(includeFuture: false) {
                        Text(lead)
                            .font(.system(size: 13, weight: .semibold))
                            .opacity(0.9)
                    }
                    Text(display.valueText)
                        .font(.system(size: display.isToday ? 36 : 48, weight: .heavy))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    if let unit = display.unitText {
                        Text(unit)
                            .font(.system(size: 14, weight: .semibold))
                            .opacity(0.9)
                    }
                }

                if !item.yearWeekdayLabel.isEmpty {
                    Text(item.yearWeekdayLabel)
                        .font(.system(size: 12, weight: .medium))
                        .opacity(0.78)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.top, 2)
                }
            }
            .foregroundStyle(display.foregroundColor)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            // Sit lower, nearer the bottom edge of the screen, rather than above the bottom safe area.
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea(edges: .bottom)
        .background {
            previewBackground(display)
                .ignoresSafeArea()
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func previewBackground(_ display: WatchCountdownDisplay) -> some View {
        if let photo = display.photo {
            photoBackdrop(Image(decorative: photo, scale: 1, orientation: .up))
        } else if let name = display.coverImageName {
            photoBackdrop(Image(name))
        } else {
            let colors = display.palette.colors
            GeometryReader { geo in
                let compact = geo.size.height < 220
                let glowSize: CGFloat = compact ? 104 : 130
                let iconSize: CGFloat = compact ? 58 : 76
                let topOffset: CGFloat = compact ? 12 : 20

                ZStack(alignment: .top) {
                    LinearGradient(
                        stops: [
                            .init(color: colors[0], location: 0),
                            .init(color: colors[1], location: 0.55),
                            .init(color: colors[2], location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    ZStack {
                        Circle()
                            .fill(RadialGradient(colors: [Color.white.opacity(0.28), .clear],
                                                 center: .center, startRadius: 0, endRadius: glowSize / 2))
                            .frame(width: glowSize, height: glowSize)
                        AppSymbol(display.item.icon)
                            .frame(width: iconSize, height: iconSize)
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.22), radius: 3, x: 0, y: 6)
                    }
                    .padding(.top, topOffset)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    private func photoBackdrop(_ image: Image) -> some View {
        Color.clear
            .overlay {
                image
                    .resizable()
                    .scaledToFill()
            }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.15), location: 0),
                        .init(color: .black.opacity(0.05), location: 0.40),
                        .init(color: .black.opacity(0.60), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .clipped()
    }
}

#if DEBUG
#Preview("Countdown · 46 mm") {
    NavigationStack { WatchCountdownView() }
        .environmentObject(WatchListStore(preview: .init(version: 0, lists: [])))
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.dark)
}
#endif
