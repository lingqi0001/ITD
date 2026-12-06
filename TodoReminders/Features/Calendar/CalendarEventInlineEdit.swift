import SwiftUI
import PhotosUI
import UIKit

/// Android CalendarEventRow inline card's ReminderInlineActionBar (event flavour): date, time, alert
/// bell, repeat, location, star and photo. Every choice is saved immediately; "Custom" opens Details.
struct EventQuickActionBar: View {
    let event: CalendarEvent
    /// Applies a change to the stored event (the row commits its typed text first).
    let apply: (_ change: (inout CalendarEvent) -> Void) -> Void
    /// "Custom" in a menu: open the full event editor.
    let openDetails: () -> Void
    /// True while the photo picker or camera is up, so the card stays open.
    @Binding var presentingSheet: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isPixel) private var isPixel
    @PixelTheme private var px

    @State private var showPhotoPicker = false
    @State private var showCamera = false
    @State private var pickedPhotos: [PhotosPickerItem] = []

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                dateMenu
                timeMenu
                alertMenu
                repeatMenu
                locationMenu
                Button {
                    apply { $0.flagged.toggle() }
                } label: {
                    circle(event.flagged ? "star.fill" : "star", tint: event.flagged ? .orange : .primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(event.flagged ? Text("Unstar") : Text("Star"))
                photoMenu
            }
            .padding(.top, 8)
            .padding(.bottom, 2)
        }
        .contentMargins(.leading, 16, for: .scrollContent)
        .contentMargins(.trailing, 16, for: .scrollContent)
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
            let cal = Calendar.current
            let today = cal.startOfDay(for: Date())
            Button { apply { Self.moveToDay(&$0, today) } } label: { Label("Today", systemImage: "calendar") }
            Button { apply { Self.moveToDay(&$0, cal.date(byAdding: .day, value: 1, to: today) ?? today) } } label: {
                Label("Tomorrow", systemImage: "calendar")
            }
            Button { apply { Self.moveToDay(&$0, Self.thisWeekend(from: today)) } } label: {
                Label("This Weekend", systemImage: "calendar")
            }
            Button { apply { Self.moveToDay(&$0, cal.date(byAdding: .day, value: 7, to: today) ?? today) } } label: {
                Label("Next Week", systemImage: "calendar")
            }
            Button(action: openDetails) { Label("Custom", systemImage: "ellipsis") }
        } label: {
            pill(Self.dayText(event.startAt), systemImage: "calendar")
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
            Button { apply(Self.makeAllDay) } label: { checkLabel("all-day", checked: event.allDay) }
            ForEach(Self.timePresets) { preset in
                Button { apply { Self.setTime(&$0, hour: preset.hour) } } label: {
                    Label(preset.label, systemImage: "clock")
                }
            }
            Button(action: openDetails) { Label("Custom", systemImage: "ellipsis") }
        } label: {
            if event.allDay {
                circle("clock")
            } else {
                pill(Self.timeText(event.startAt, in: event.timeZone), systemImage: "clock")
            }
        }
        .accessibilityLabel(Text("Time"))
    }

    // MARK: Alert

    private var alertMenu: some View {
        AppMenu {
            ForEach(EventLabels.alertOptions, id: \.self) { minutes in
                Button {
                    apply { e in
                        e.alertMinutes = minutes
                        e.extraAlertMinutes = minutes == nil ? [] : e.extraAlertMinutes.filter { $0 != minutes }
                    }
                } label: {
                    checkLabel(Text(EventLabels.alert(minutes)), checked: event.alertMinutes == minutes)
                }
            }
        } label: {
            if event.alertMinutes != nil {
                pill(EventLabels.alert(event.alertMinutes), systemImage: "bell")
            } else {
                circle("bell")
            }
        }
        .accessibilityLabel(Text("Alert"))
    }

    // MARK: Repeat

    private static let repeatPresets: [RepeatPreset] = [.daily, .weekdays, .weekends, .weekly, .monthly, .yearly]

    private var repeatMenu: some View {
        let current = event.repeatRule?.isActive == true ? event.repeatRule?.preset : nil
        return AppMenu {
            Button { apply { $0.repeatRule = nil } } label: { checkLabel("Never", checked: current == nil) }
            ForEach(Self.repeatPresets) { preset in
                Button {
                    apply { e in
                        var rule = ReminderRepeatRule()
                        rule.preset = preset
                        if let old = e.repeatRule {
                            rule.endType = old.endType
                            rule.endDateEpochDay = old.endDateEpochDay
                        }
                        e.repeatRule = rule
                    }
                } label: { checkLabel(Text(preset.title), checked: current == preset) }
            }
            Button(action: openDetails) { Label("Custom", systemImage: "ellipsis") }
        } label: {
            if let text = EventLabels.repeatText(event.repeatRule) {
                pill(text, systemImage: "repeat")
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
                checkLabel("Custom", checked: event.locationEnabled && event.locationPreset == .custom, systemImage: "ellipsis")
            }
            locationButton(.gettingOut, title: "Getting out of Car", systemImage: "car.fill")
            locationButton(.gettingIn, title: "Getting in Car", systemImage: "car.fill")
            locationButton(.home, title: "Arriving Home", systemImage: "house.fill")
            locationButton(.current, title: "Current location", systemImage: "location.fill")
            AppMenuDivider()
            Button { apply { $0.locationEnabled = false; $0.locationPreset = .none; $0.locationName = "" } } label: {
                checkLabel("None", checked: !event.locationEnabled)
            }
        } label: {
            circle(event.locationEnabled ? "location.fill" : "location", tint: event.locationEnabled ? .blue : .primary)
        }
        .accessibilityLabel(Text("Location"))
    }

    private func locationButton(_ preset: ReminderLocationPreset, title: LocalizedStringKey, systemImage: String) -> some View {
        Button {
            apply { e in
                e.locationEnabled = true
                e.locationPreset = preset
                e.locationName = preset.title
                e.locationTrigger = preset == .gettingOut ? .leaving : .arriving
            }
        } label: {
            checkLabel(title, checked: event.locationEnabled && event.locationPreset == preset, systemImage: systemImage)
        }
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

    // MARK: Date math (Android CalendarEventRow onSelectDate / onSelectTime)

    private static func calendar(for e: CalendarEvent) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = e.timeZone
        return cal
    }

    /// Moves the event to `day`, keeping its time of day and duration.
    static func moveToDay(_ e: inout CalendarEvent, _ day: Date) {
        let cal = calendar(for: e)
        let duration = max(e.endAt.timeIntervalSince(e.startAt), e.allDay ? 86_400 : 3_600)
        let d = Calendar.current.dateComponents([.year, .month, .day], from: day)
        var target = DateComponents(year: d.year, month: d.month, day: d.day)
        if !e.allDay {
            let t = cal.dateComponents([.hour, .minute], from: e.startAt)
            target.hour = t.hour
            target.minute = t.minute
        }
        let start = cal.date(from: target) ?? day
        e.startAt = start
        e.endAt = start.addingTimeInterval(duration)
    }

    /// Timed event at `hour` on its current day; a former all-day event gets one hour.
    static func setTime(_ e: inout CalendarEvent, hour: Int) {
        let duration = e.allDay ? 3_600 : max(e.endAt.timeIntervalSince(e.startAt), 1_800)
        if e.allDay, e.timeZoneId == nil { e.timeZoneId = TimeZone.current.identifier }
        e.allDay = false
        let cal = calendar(for: e)
        let start = cal.date(bySettingHour: hour, minute: 0, second: 0, of: e.startAt) ?? e.startAt
        e.startAt = start
        e.endAt = start.addingTimeInterval(duration)
    }

    /// All-day on the event's start date.
    static func makeAllDay(_ e: inout CalendarEvent) {
        let day = Calendar.current.startOfDay(for: e.startAt)
        e.allDay = true
        e.startAt = day
        e.endAt = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day
    }

    private static func timeText(_ date: Date, in zone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = zone
        return date.formatted(style)
    }

    private static func thisWeekend(from today: Date) -> Date {
        let cal = Calendar.current
        let weekday = cal.component(.weekday, from: today)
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
