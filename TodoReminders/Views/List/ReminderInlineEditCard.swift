import SwiftUI
import PhotosUI
import UIKit

/// Android `inlineEditCardColor`: the rounded card a reminder row turns into while it is edited inline.
enum InlineEditCardStyle {
    static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(argb: 0xFF232326) : Color(argb: 0xFFF3F3F8)
    }
    static func chip(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(argb: 0xFF333336) : Color(argb: 0xFFE4E4EA)
    }
}

/// Only one row is edited inline at a time (Android `activeInlineId`): starting another row closes the
/// current card.
final class InlineEditCoordinator: ObservableObject {
    static let shared = InlineEditCoordinator()
    @Published var activeId: String?
    /// A reminder just created by the floating "+": its row opens straight into the edit card.
    @Published var newDraftId: String?
}

/// Android ReminderInlineActionBar + ReminderInlineQuickMenu: the row of quick buttons under an inline
/// edit card. Schedule values that are set show as blue pills ([📅 Today] [🕒 3:00 PM] [⏰ Urgent]
/// [↻ Weekly]); the rest are grey circles. Every button opens the same menu as on Android and the
/// choice is saved immediately. "Custom…" entries open the Details page.
struct ReminderQuickActionBar: View {
    let reminder: Reminder
    /// Applies a change to the stored reminder (the row commits its text first).
    let apply: (_ change: (inout Reminder) -> Void) -> Void
    /// "Custom…" in a menu: open the full Details page.
    let openDetails: () -> Void
    /// True while one of the bar's sheets (tags, photo picker, camera) is up, so the card stays open.
    @Binding var presentingSheet: Bool

    @EnvironmentObject private var store: ReminderStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    @State private var showTags = false
    @State private var showPhotoPicker = false
    @State private var showCamera = false
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var tagDraft: [String] = []

    private var hasSchedulePills: Bool {
        reminder.dateEnabled || reminder.timeEnabled || reminder.urgent || (reminder.repeatRule?.isActive ?? false)
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if hasSchedulePills {
                    dateMenu
                    timeMenu
                    urgentMenu
                    repeatMenu
                } else {
                    dateMenu
                }
                locationMenu
                tagsMenu
                Button {
                    apply { $0.flagged.toggle() }
                } label: {
                    circle(reminder.flagged ? "star.fill" : "star", tint: reminder.flagged ? .orange : .primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(reminder.flagged ? Text("Unstar") : Text("Star"))
                photoMenu
            }
            .padding(.top, 8)
            .padding(.bottom, 2)
        }
        .contentMargins(.leading, 48, for: .scrollContent)
        .contentMargins(.trailing, 16, for: .scrollContent)
        .sheet(isPresented: $showTags, onDismiss: { presentingSheet = false }) {
            NavigationStack {
                TagsEditorView(tags: $tagDraft)
                    .navigationTitle("Edit Tags")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { showTags = false } label: { Image(systemName: "xmark") }
                                .accessibilityLabel("Close")
                                .tint(.primary)
                                .keyboardShortcut(.cancelAction)
                        }
                        .pixelHidesGlass()
                        ToolbarItem(placement: .confirmationAction) {
                            Button {
                                let tags = tagDraft.map { TagsEditorView.clean($0) }.filter { !$0.isEmpty }
                                apply { $0.tags = tags }
                                showTags = false
                            } label: { Image(systemName: "checkmark") }
                                .appConfirmationButton()
                                .accessibilityLabel("Done")
                        }
                        .pixelHidesGlass()
                    }
            }
            .appStores()
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $pickedPhotos, maxSelectionCount: 5, matching: .images)
        .onChange(of: showPhotoPicker) { _, shown in if !shown { presentingSheet = false } }
        .onChange(of: pickedPhotos) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var uris: [String] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), UIImage(data: data) != nil,
                       let saved = try? ReminderAttachments.save([data]) {
                        uris.append(contentsOf: saved)
                    }
                }
                pickedPhotos = []
                if !uris.isEmpty { apply { $0.imageUris.append(contentsOf: uris) } }
            }
        }
        .sheet(isPresented: $showCamera, onDismiss: { presentingSheet = false }) {
            CameraCaptureView { image in
                showCamera = false
                guard let data = image?.jpegData(compressionQuality: 0.9),
                      let uris = try? ReminderAttachments.save([data]) else { return }
                apply { $0.imageUris.append(contentsOf: uris) }
            }
            .ignoresSafeArea()
            .appStores()
        }
    }

    // MARK: Date

    private var dateMenu: some View {
        AppMenu {
            Button { apply(Self.clearDate) } label: { checkLabel("None", checked: !reminder.dateEnabled) }
            let cal = Calendar.current
            let today = cal.startOfDay(for: Date())
            Button { apply { Self.setDay(&$0, today) } } label: { Label("Today", systemImage: "calendar") }
            Button { apply { Self.setDay(&$0, cal.date(byAdding: .day, value: 1, to: today) ?? today) } } label: {
                Label("Tomorrow", systemImage: "calendar")
            }
            Button { apply { Self.setDay(&$0, Self.thisWeekend(from: today)) } } label: {
                Label("This Weekend", systemImage: "calendar")
            }
            Button { apply { Self.setDay(&$0, cal.date(byAdding: .day, value: 7, to: today) ?? today) } } label: {
                Label("Next Week", systemImage: "calendar")
            }
            Button(action: openDetails) { Label("Custom", systemImage: "ellipsis") }
        } label: {
            if reminder.dateEnabled, let due = reminder.dueAt {
                pill(Self.dayText(due), systemImage: "calendar")
            } else {
                circle("calendar")
            }
        }
        .accessibilityLabel(Text("Date"))
    }

    // MARK: Time

    private struct TimePreset: Identifiable {
        let hour: Int
        let label: LocalizedStringKey
        var id: Int { hour }
    }

    private static let timePresets: [TimePreset] = [
        TimePreset(hour: 9, label: "9:00 AM · Morning"), TimePreset(hour: 12, label: "12:00 PM · Noon"),
        TimePreset(hour: 15, label: "3:00 PM · Afternoon"), TimePreset(hour: 18, label: "6:00 PM · Evening"),
        TimePreset(hour: 21, label: "9:00 PM · Night"),
    ]

    private var timeMenu: some View {
        AppMenu {
            Button {
                apply { r in
                    r.timeEnabled = false
                    r.urgent = false
                    if let due = r.dueAt { r.dueAt = Self.calendar(for: r).startOfDay(for: due) }
                }
            } label: { checkLabel("None", checked: !reminder.timeEnabled) }
            ForEach(Self.timePresets) { preset in
                Button { apply { Self.setTime(&$0, hour: preset.hour) } } label: {
                    Label(preset.label, systemImage: "clock")
                }
            }
            Button(action: openDetails) { Label("Custom", systemImage: "ellipsis") }
        } label: {
            if reminder.timeEnabled, let due = reminder.dueAt {
                pill(Self.timeText(due, in: reminder.timeZone), systemImage: "clock")
            } else {
                circle("clock")
            }
        }
        .accessibilityLabel(Text("Time"))
    }

    // MARK: Urgent

    private var urgentMenu: some View {
        AppMenu {
            Button { apply { $0.urgent = false } } label: { checkLabel("None", checked: !reminder.urgent) }
            Button {
                UrgentAlarms.requestAuthorizationIfNeeded()
                apply { r in
                    if !r.timeEnabled { Self.setTime(&r, hour: Self.nextHour()) }
                    r.urgent = true
                }
            } label: { checkLabel("Mark as Urgent", checked: reminder.urgent, systemImage: "alarm") }
        } label: {
            if reminder.urgent {
                pill(String(localized: "Urgent"), systemImage: "alarm")
            } else {
                circle("alarm")
            }
        }
        .accessibilityLabel(Text("Urgent"))
    }

    // MARK: Repeat

    private static let repeatPresets: [RepeatPreset] = [.daily, .weekdays, .weekends, .weekly, .monthly, .yearly]

    private var repeatMenu: some View {
        let current = reminder.repeatRule?.isActive == true ? reminder.repeatRule?.preset : nil
        return AppMenu {
            Button { apply { $0.repeatRule = nil } } label: { checkLabel("Never", checked: current == nil) }
            ForEach(Self.repeatPresets) { preset in
                Button {
                    apply { r in
                        if !r.dateEnabled || r.dueAt == nil { Self.setDay(&r, Calendar.current.startOfDay(for: Date())) }
                        var rule = ReminderRepeatRule()
                        rule.preset = preset
                        if let old = r.repeatRule {
                            rule.endType = old.endType
                            rule.endDateEpochDay = old.endDateEpochDay
                        }
                        r.repeatRule = rule
                    }
                } label: { checkLabel(Text(preset.title), checked: current == preset) }
            }
            Button(action: openDetails) { Label("Custom", systemImage: "ellipsis") }
        } label: {
            if let rule = reminder.repeatRule, rule.isActive {
                pill(RepeatEngine.summary(rule), systemImage: "repeat")
            } else {
                circle("repeat")
            }
        }
        .accessibilityLabel(Text("Repeat"))
    }

    // MARK: Location

    private var locationMenu: some View {
        AppMenu {
            Button(action: openDetails) {
                checkLabel("Custom", checked: reminder.locationEnabled && reminder.locationPreset == .custom, systemImage: "ellipsis")
            }
            locationButton(.gettingOut, title: "Getting out of Car", systemImage: "car.fill")
            locationButton(.gettingIn, title: "Getting in Car", systemImage: "car.fill")
            locationButton(.home, title: "Arriving Home", systemImage: "house.fill")
            locationButton(.current, title: "Current location", systemImage: "location.fill")
            AppMenuDivider()
            Button { apply { $0.locationEnabled = false; $0.locationPreset = .none; $0.locationName = "" } } label: {
                checkLabel("None", checked: !reminder.locationEnabled)
            }
        } label: {
            circle(reminder.locationEnabled ? "location.fill" : "location", tint: reminder.locationEnabled ? .blue : .primary)
        }
        .accessibilityLabel(Text("Location"))
    }

    private func locationButton(_ preset: ReminderLocationPreset, title: LocalizedStringKey, systemImage: String) -> some View {
        Button {
            apply { r in
                r.locationEnabled = true
                r.locationPreset = preset
                r.locationName = ""
                r.locationTrigger = preset == .gettingOut ? .leaving : .arriving
            }
        } label: {
            checkLabel(title, checked: reminder.locationEnabled && reminder.locationPreset == preset, systemImage: systemImage)
        }
    }

    // MARK: Tags

    private var tagsMenu: some View {
        let available = (store.allTags + reminder.tags).reduce(into: [String]()) { acc, tag in
            if !acc.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { acc.append(tag) }
        }
        return AppMenu {
            Button {
                tagDraft = reminder.tags
                presentingSheet = true
                showTags = true
            } label: { Text("Edit Tags...") }
            if !available.isEmpty {
                AppMenuDivider()
                ForEach(available, id: \.self) { tag in
                    let selected = reminder.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
                    Button {
                        apply { r in
                            if selected {
                                r.tags.removeAll { $0.caseInsensitiveCompare(tag) == .orderedSame }
                            } else {
                                r.tags.append(tag)
                            }
                        }
                    } label: { checkLabel(Text(verbatim: "#" + tag), checked: selected) }
                }
            }
            AppMenuDivider()
            Button { apply { $0.tags = [] } } label: { Text("Clear Tags") }
                .disabled(reminder.tags.isEmpty)
        } label: {
            circle("number", tint: reminder.tags.isEmpty ? .primary : .blue)
        }
        .accessibilityLabel(Text("Tags"))
    }

    // MARK: Photo

    private var photoMenu: some View {
        AppMenu {
            Button {
                presentingSheet = true
                showPhotoPicker = true
            } label: { Label("Choose Photo", systemImage: "photo.on.rectangle") }
            Button {
                presentingSheet = true
                showCamera = true
            } label: { Label("Take Photo", systemImage: "camera") }
        } label: {
            circle("photo")
        }
        .accessibilityLabel(Text("Add Image..."))
    }

    // MARK: Building blocks

    private func circle(_ systemImage: String, tint: Color = .primary) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 15))
            .foregroundStyle(tint)
            .frame(width: 34, height: 34)
            .background { ListPixelChipShape(fill: isPixel ? px.panelShade : InlineEditCardStyle.chip(colorScheme), circle: true) }
            .contentShape(Rectangle())
    }

    private func pill(_ text: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage).font(.system(size: 14))
            Text(text).font(.system(size: 14)).lineLimit(1)
        }
        .foregroundStyle(Color.blue)
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background { ListPixelChipShape(fill: isPixel ? px.panelShade : InlineEditCardStyle.chip(colorScheme), circle: false) }
        .contentShape(Rectangle())
    }

    private func checkLabel(_ title: LocalizedStringKey, checked: Bool, systemImage: String? = nil) -> some View {
        checkLabel(Text(title), checked: checked, systemImage: systemImage)
    }

    /// Menu row; a selected option shows a checkmark in place of its icon.
    @ViewBuilder
    private func checkLabel(_ title: Text, checked: Bool, systemImage: String? = nil) -> some View {
        if checked {
            Label { title } icon: { Image(systemName: "checkmark") }
        } else if let systemImage {
            Label { title } icon: { Image(systemName: systemImage) }
        } else {
            title
        }
    }

    // MARK: Date math

    private static func calendar(for r: Reminder) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = r.timeZone
        return cal
    }

    private static func clearDate(_ r: inout Reminder) {
        r.dateEnabled = false
        r.timeEnabled = false
        r.urgent = false
        r.repeatRule = nil
        r.earlyReminderMinutes = nil
        r.dueAt = nil
    }

    /// Moves the reminder to `day`, keeping its time of day when it has one.
    private static func setDay(_ r: inout Reminder, _ day: Date) {
        let cal = calendar(for: r)
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: day)
        var target = DateComponents(year: comps.year, month: comps.month, day: comps.day)
        if r.timeEnabled, let due = r.dueAt {
            let t = cal.dateComponents([.hour, .minute], from: due)
            target.hour = t.hour
            target.minute = t.minute
        }
        r.dueAt = cal.date(from: target) ?? day
        r.dateEnabled = true
        if r.timeZoneId == nil { r.timeZoneId = TimeZone.current.identifier }
    }

    /// Sets the time of day; a reminder without a date gets today.
    private static func setTime(_ r: inout Reminder, hour: Int) {
        let cal = calendar(for: r)
        let base = (r.dateEnabled ? r.dueAt : nil) ?? Date()
        r.dueAt = cal.date(bySettingHour: hour, minute: 0, second: 0, of: base) ?? base
        r.dateEnabled = true
        r.timeEnabled = true
        if r.timeZoneId == nil { r.timeZoneId = TimeZone.current.identifier }
    }

    private static func timeText(_ date: Date, in zone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = zone
        return date.formatted(style)
    }

    private static func nextHour() -> Int {
        min(Calendar.current.component(.hour, from: Date()) + 1, 23)
    }

    /// Saturday of this week (today when it already is Saturday).
    private static func thisWeekend(from today: Date) -> Date {
        let cal = Calendar.current
        let weekday = cal.component(.weekday, from: today) // 1 = Sunday ... 7 = Saturday
        let offset = (7 - weekday + 7) % 7
        return cal.date(byAdding: .day, value: offset, to: today) ?? today
    }

    private static func dayText(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return String(localized: "Today") }
        if cal.isDateInTomorrow(date) { return String(localized: "Tomorrow") }
        if cal.isDateInYesterday(date) { return String(localized: "Yesterday") }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}
