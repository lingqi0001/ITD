import SwiftUI
import UIKit

/// First launch: choose the look, then the Apple guide.
struct FirstRunFlow: View {
    var onSkin: (AppSkin) -> Void
    var onFinish: () -> Void
    @State private var showGuide = false

    var body: some View {
        ZStack {
            if showGuide {
                AppleOnboardingView(onFinish: onFinish)
                    .transition(.move(edge: .trailing))
            } else {
                SkinWelcomeView { picked in
                    onSkin(picked)
                    if AppleRemindersSync.shared.connected || AppleCalendarSync.shared.connected {
                        onFinish()
                    } else {
                        withAnimation(.smooth) { showGuide = true }
                    }
                }
                .transition(.move(edge: .leading))
            }
        }
    }
}

/// First-run guide shown after the look is chosen: whether to bring in Apple Reminders and
/// Calendar, what can and cannot come over, the sync mode, and the result.
struct AppleOnboardingView: View {
    var onFinish: () -> Void

    @ObservedObject private var reminders = AppleRemindersSync.shared
    @ObservedObject private var calendar = AppleCalendarSync.shared
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [Step] = []
    @State private var wantsReminders = true
    @State private var wantsCalendar = true
    @State private var mode: AppleRemindersSync.Mode = .twoWay
    @State private var connecting = false
    @State private var remindersGranted = false
    @State private var calendarGranted = false

    private enum Step: Hashable { case contents, mode, done }

    var body: some View {
        NavigationStack(path: $path) {
            ask
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .contents: contents
                    case .mode: modeStep
                    case .done: done
                    }
                }
        }
        .tint(Color.primary)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reconcileAccessOnReturn() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            reconcileAccessOnReturn()
        }
    }

    // MARK: 1. Connect?

    private var ask: some View {
        page(title: "Bring In Your Reminders and Events",
             subtitle: "Chrono can show what is in Apple Reminders and Calendar on this iPhone, so you do not have to enter it again.") {
            card {
                sourceRow(isOn: $wantsReminders, symbol: "checklist", title: "Apple Reminders",
                          detail: "Every list in iCloud, Exchange and other accounts")
                Divider().padding(.leading, 52)
                sourceRow(isOn: $wantsCalendar, symbol: "calendar", title: "Apple Calendar",
                          detail: "Including subscribed, holiday and birthday calendars")
            }
            note("Your data stays on this iPhone and is not uploaded. You can change or disconnect this anytime in Settings → Apple Integration.")
        } buttons: {
            ChronoPrimaryButton("Continue") { path.append(.contents) }
                .disabled(!wantsReminders && !wantsCalendar)
            ChronoSecondaryButton("Not Now") { onFinish() }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func sourceRow(isOn: Binding<Bool>, symbol: String, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .frame(width: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                    Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(isOn.wrappedValue ? Color.primary : Color.secondary.opacity(0.5))
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }

    // MARK: 2. What comes over

    private var contents: some View {
        page(title: "What Will Be Synced", subtitle: nil) {
            group("Syncs Both Ways", symbol: "checkmark", items: syncItems)
            group("View Only", symbol: "eye", items: viewOnlyItems)
            group("Apple-only functions will not be imported", symbol: "xmark", items: notImportedItems)
            note("You can add sections, subtasks, tags and more to Apple items in Chrono. They are kept in Chrono only and do not appear in Apple's apps.")
        } buttons: {
            ChronoPrimaryButton("Got It") { path.append(.mode) }
        }
    }

    private var syncItems: [LocalizedStringKey] {
        var items: [LocalizedStringKey] = [
            "Title, notes and URL",
            "Date, time, time zone and repeat",
            "Alerts, and arriving or leaving a place",
        ]
        if wantsReminders { items.append("Priority and completion") }
        items.append("Names and colors of lists and calendars")
        if wantsCalendar { items.append("Event location and all-day") }
        return items
    }

    private var viewOnlyItems: [LocalizedStringKey] {
        var items: [LocalizedStringKey] = []
        if wantsCalendar {
            items.append("Invitees, organizer and replies")
            items.append("Busy or free status")
        }
        items.append("Birthday, holiday and subscribed calendars")
        items.append("Lists and calendars shared with you without edit permission")
        return items
    }

    private var notImportedItems: [LocalizedStringKey] {
        var items: [LocalizedStringKey] = []
        if wantsReminders {
            items.append("Sections")
            items.append("Subtasks under a parent reminder (they become separate reminders)")
            items.append("Tags, flags, list groups and smart lists")
            items.append("Attachments and images, grocery categories, list icons")
        }
        if wantsCalendar { items.append("Event attachments and travel time") }
        return items
    }

    private func group(_ title: LocalizedStringKey, symbol: String, items: [LocalizedStringKey]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            card {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if index > 0 { Divider().padding(.leading, 34) }
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: symbol)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(symbol == "xmark" ? Color.secondary : Color.primary)
                            .frame(width: 22)
                        Text(item).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 11)
                }
            }
        }
    }

    // MARK: 3. Mode and permission

    private var modeStep: some View {
        page(title: "Choose How to Sync", subtitle: nil) {
            card {
                modeRow(.readOnly, title: "Read Only", detail: "View, link and time them in Chrono without changing Apple's data")
                Divider().padding(.leading, 4)
                modeRow(.twoWay, title: "Two-Way Sync", detail: "Changes you make in Chrono are written back to Apple, so both stay the same")
            }
            note(wantsReminders && wantsCalendar
                 ? "After you tap Connect, iOS asks for access to Reminders and then to Calendar. Choose Allow Full Access."
                 : "After you tap Connect, iOS asks for access. Choose Allow Full Access.")
        } buttons: {
            ChronoPrimaryButton("Connect", busy: connecting) { connect() }
                .disabled(connecting)
        }
    }

    private func modeRow(_ value: AppleRemindersSync.Mode, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        Button {
            mode = value
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                    Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if mode == value {
                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                }
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(mode == value ? .isSelected : [])
    }

    private func connect() {
        connecting = true
        Task {
            if wantsReminders {
                remindersGranted = await reminders.requestAccess()
                if remindersGranted { reminders.connect(mode: mode, hidden: []) }
            }
            if wantsCalendar {
                calendarGranted = await calendar.requestAccess()
                if calendarGranted { calendar.connect(mode: mode, hidden: []) }
            }
            if remindersGranted { await reminders.syncNow() }
            if calendarGranted { await calendar.syncNow() }
            connecting = false
            path.append(.done)
        }
    }

    // MARK: 4. Done

    private var remindersConnected: Bool {
        wantsReminders && (remindersGranted || reminders.access == .full)
    }

    private var calendarConnected: Bool {
        wantsCalendar && (calendarGranted || calendar.access == .full)
    }

    private var done: some View {
        let remindersOK = remindersConnected
        let calendarOK = calendarConnected
        let anyConnected = remindersOK || calendarOK
        let needsReconnect = (wantsReminders && !remindersOK) || (wantsCalendar && !calendarOK)
        return page(title: anyConnected ? "Connected" : "Not Connected", subtitle: nil, header: {
            Image(systemName: anyConnected ? "checkmark" : "xmark")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(anyConnected ? ChronoBrand.cream : Color.secondary)
                .frame(width: 68, height: 68)
                .background(Circle().fill(anyConnected ? ChronoBrand.clay : Color(uiColor: .tertiarySystemFill)))
                .padding(.bottom, 4)
        }) {
            if anyConnected {
                card {
                    if remindersOK {
                        resultRow(symbol: "checklist",
                                  text: String(localized: "Reminders: \(reminderListCount) lists, \(reminders.mirroredItemCount) items"))
                    }
                    if remindersOK && calendarOK { Divider().padding(.leading, 34) }
                    if calendarOK {
                        resultRow(symbol: "calendar", text: String(localized: "Calendar: \(calendarCount) calendars"))
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    if remindersOK { hint("Lists from iCloud appear on Home below My Lists") }
                    if calendarOK { hint("Apple Calendar events appear on the Calendar page") }
                    hint("Items deleted on the Apple side are struck through, and you decide what to do with them")
                }
                .padding(.horizontal, 4)
            }
            if wantsReminders && !remindersOK {
                note("Reminders not allowed · You can turn it on later in Settings")
            }
            if wantsCalendar && !calendarOK {
                note("Calendar not allowed · You can turn it on later in Settings")
            }
        } buttons: {
            if needsReconnect {
                ChronoPrimaryButton("Reconnect", busy: connecting) { reconnect() }
                    .disabled(connecting)
                ChronoSecondaryButton("Skip") { onFinish() }
            } else {
                ChronoPrimaryButton("Get Started") { onFinish() }
            }
        }
        .navigationBarBackButtonHidden()
        .onAppear { reconcileAccessOnReturn() }
    }

    private func reconnect() {
        let needRemindersPrompt = wantsReminders && reminders.access == .notDetermined
        let needCalendarPrompt = wantsCalendar && calendar.access == .notDetermined
        if needRemindersPrompt || needCalendarPrompt {
            connecting = true
            Task {
                if needRemindersPrompt {
                    let ok = await reminders.requestAccess()
                    remindersGranted = ok
                    if ok {
                        reminders.connect(mode: mode, hidden: [])
                        await reminders.syncNow()
                    }
                }
                if needCalendarPrompt {
                    let ok = await calendar.requestAccess()
                    calendarGranted = ok
                    if ok {
                        calendar.connect(mode: mode, hidden: [])
                        await calendar.syncNow()
                    }
                }
                connecting = false
            }
            return
        }
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
    }

    private func reconcileAccessOnReturn() {
        guard path.last == .done else { return }
        reminders.refreshAccess()
        calendar.refreshAccess()
        remindersGranted = reminders.access == .full
        calendarGranted = calendar.access == .full
        let needReminders = wantsReminders && reminders.access == .full && !reminders.connected
        let needCalendar = wantsCalendar && calendar.access == .full && !calendar.connected
        guard needReminders || needCalendar else { return }
        connecting = true
        Task {
            if needReminders {
                reminders.connect(mode: mode, hidden: [])
                await reminders.syncNow()
            }
            if needCalendar {
                calendar.connect(mode: mode, hidden: [])
                await calendar.syncNow()
            }
            connecting = false
        }
    }

    private var reminderListCount: Int {
        reminders.accounts.flatMap(\.calendars).count
    }

    private var calendarCount: Int {
        calendar.accounts.flatMap(\.calendars).count
    }

    private func resultRow(symbol: String, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(width: 22)
            Text(text).font(.body)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
    }

    private func hint(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "arrow.turn.down.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Layout

    private func page<Content: View, Buttons: View>(
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey?,
        @ViewBuilder content: () -> Content,
        @ViewBuilder buttons: () -> Buttons
    ) -> some View {
        page(title: title, subtitle: subtitle, header: { EmptyView() }, content: content, buttons: buttons)
    }

    private func page<Header: View, Content: View, Buttons: View>(
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey?,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: () -> Content,
        @ViewBuilder buttons: () -> Buttons
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header()
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.largeTitle.weight(.bold)).fixedSize(horizontal: false, vertical: true)
                    if let subtitle {
                        Text(subtitle).font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                content()
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) { buttons() }
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color(uiColor: .secondarySystemGroupedBackground)))
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}
