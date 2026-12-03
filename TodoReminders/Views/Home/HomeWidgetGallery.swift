import SwiftUI

// Add-widget gallery (port of Android HomeWidgetGallery.kt). Overview widgets get a live, scaled-down preview;
// specific countdowns, upcoming events, timer shortcuts and interval timers are compact rows. Tapping adds the
// widget and closes the sheet (same as Android). A calendar event is never converted silently: it is imported
// into Countdowns only after the user confirms the "Import to Countdowns?" alert.

/// A calendar event that could be imported into Countdowns and shown as a countdown widget.
private struct GalleryEvent: Identifiable {
    let event: CalendarEvent
    let target: Date
    let color: Color

    var id: String { event.id }
}

private enum GalleryMetrics {
    static let cell: CGFloat = 80
    static let gap: CGFloat = 8
    /// Previews are drawn at real grid size, then scaled down (Android GalleryScale).
    static let scale: CGFloat = 0.72
    static let eventHorizon: TimeInterval = 60 * 86_400
    static let eventLimit = 30

    static func fullSize(_ size: HomeCardSize) -> CGSize {
        CGSize(
            width: cell * CGFloat(size.w) + gap * CGFloat(size.w - 1),
            height: cell * CGFloat(size.h) + gap * CGFloat(size.h - 1)
        )
    }
}

/// Upcoming events in visible calendars (no course meetings) that are not already imported into Countdowns,
/// by next occurrence (repeats included) within the next 60 days. Same rule as Android galleryEvents().
private func galleryEvents(_ data: HomeWidgetData, now: Date) -> [GalleryEvent] {
    let calendarById = Dictionary(data.calendars.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let importedIds = Set(data.imported.map(\.id))
    let todayStart = Calendar.current.startOfDay(for: now)
    let horizon = now.addingTimeInterval(GalleryMetrics.eventHorizon)
    var out: [GalleryEvent] = []
    for event in data.events where event.course == nil {
        let importedId = "\(CountdownImportedItem.idPrefix)e:\(event.id)"
        guard !importedIds.contains(importedId),
              let calendar = calendarById[event.calendarId], calendar.isVisible else { continue }
        // Same probe CountdownStore.importedItems builds, so the date matches the countdown it would become.
        var reminder = Reminder(title: event.title)
        reminder.id = importedId
        reminder.dateEnabled = true
        reminder.timeEnabled = !event.allDay
        reminder.dueAt = event.startAt
        reminder.timeZoneId = event.timeZoneId
        reminder.repeatRule = event.repeatRule
        guard let target = CountdownItem(reminder: reminder).targetDate(now: now) else { continue }
        if target < (event.allDay ? todayStart : now) || target > horizon { continue }
        out.append(GalleryEvent(event: event, target: target, color: calendar.color))
    }
    return Array(out.sorted { $0.target < $1.target }.prefix(GalleryMetrics.eventLimit))
}

/// Sheet listing every widget that can be added: overview widgets, 倒数日 / 日程 / 快捷计时 / 间歇计时.
/// `onAdd(id)` adds a widget id; `onAddEvent(eventId)` is called only after the user confirms importing
/// a calendar event into Countdowns.
struct HomeWidgetGallerySheet: View {
    let onAdd: (String) -> Void
    let onAddEvent: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.homeWidgetData) private var data
    @State private var query = ""
    @State private var confirmEvent: CalendarEvent?

    var body: some View {
        let overview = overviewIds
        let countdowns = countdownRows
        let events = eventRows
        let presets = presetRows
        let sequences = sequenceRows
        let isEmpty = overview.isEmpty && countdowns.isEmpty && events.isEmpty && presets.isEmpty && sequences.isEmpty

        NavigationStack {
            List {
                if !overview.isEmpty {
                    Section("Overview") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .bottom, spacing: 14) {
                                ForEach(overview, id: \.self) { id in
                                    GalleryPreviewCard(
                                        id: id,
                                        title: overviewTitle(id),
                                        added: isAdded(id),
                                        onTap: { add(id) }
                                    )
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        }
                        .listRowInsets(EdgeInsets())
                    }
                }

                if !countdowns.isEmpty {
                    Section("Countdowns") {
                        ForEach(countdowns, id: \.id) { item in
                            let id = HomeWidgetKind.countdown.id(item.id)
                            GalleryRow(
                                symbol: item.icon,
                                color: item.badgeColor,
                                title: item.title,
                                subtitle: CountdownFormat.rowDate(for: item),
                                placeholder: "Countdown",
                                added: isAdded(id),
                                onTap: { add(id) }
                            )
                        }
                    }
                }

                if !events.isEmpty {
                    Section("Schedule") {
                        ForEach(events) { entry in
                            GalleryRow(
                                symbol: "calendar",
                                color: entry.color,
                                title: entry.event.title,
                                subtitle: CountdownFormat.shortDate(
                                    entry.target, withTime: !entry.event.allDay, timeZone: entry.event.timeZone
                                ),
                                placeholder: "New Event",
                                added: isAdded(homeEventCountdownWidgetId(entry.event.id)),
                                onTap: { confirmEvent = entry.event }
                            )
                        }
                    }
                }

                if !presets.isEmpty {
                    Section("Timer Shortcuts") {
                        ForEach(presets) { preset in
                            let id = HomeWidgetKind.timerShortcut.id(preset.id)
                            GalleryRow(
                                symbol: preset.icon,
                                color: .orange,
                                title: preset.displayTitle(String(localized: "Timer")),
                                subtitle: TimerFormat.words(preset.seconds),
                                added: isAdded(id),
                                onTap: { add(id) }
                            )
                        }
                    }
                }

                if !sequences.isEmpty {
                    Section("Interval Timers") {
                        ForEach(sequences) { seq in
                            let id = HomeWidgetKind.interval.id(seq.id)
                            GalleryRow(
                                symbol: seq.icon,
                                color: seq.badgeColor,
                                title: sequenceTitle(seq),
                                subtitle: "\(TimerFormat.clock(seq.totalSeconds)) · \(seq.summary)",
                                added: isAdded(id),
                                onTap: { add(id) }
                            )
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .overlay {
                if isEmpty && !trimmedQuery.isEmpty {
                    ContentUnavailableView.search(text: trimmedQuery)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .navigationTitle("Add Widget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Label("Close", systemImage: "xmark")
                    }
                }
            }
        }
        .presentationDetents([.large])
        .alert(
            "Import to Countdowns?",
            isPresented: Binding(
                get: { confirmEvent != nil },
                set: { if !$0 { confirmEvent = nil } }
            ),
            presenting: confirmEvent
        ) { event in
            Button("Cancel", role: .cancel) { confirmEvent = nil }
            Button("Import and Add") {
                confirmEvent = nil
                onAddEvent(event.id)
                dismiss()
            }
        } message: { _ in
            Text("An event has to be imported into Countdowns before it can show as a countdown widget on Reminders Home.")
        }
    }

    // MARK: - Content

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func matches(_ text: String) -> Bool {
        let q = trimmedQuery
        return q.isEmpty || text.localizedCaseInsensitiveContains(q)
    }

    private var overviewIds: [String] {
        [HomeWidgetKind.countdownList.id(), HomeWidgetKind.agenda.id(), HomeWidgetKind.course.id()]
            .filter { matches(String(localized: overviewTitle($0))) }
    }

    private func overviewTitle(_ id: String) -> String.LocalizationValue {
        switch HomeWidgetKind.of(id) {
        case .countdownList: "Countdown List"
        case .agenda: "Today's Agenda"
        case .course: "Course Table"
        default: "Widget"
        }
    }

    /// Own countdowns, then ones already imported from reminders / events.
    private var countdownRows: [CountdownItem] {
        (data.countdowns + data.imported.map(\.item)).filter { matches($0.title) }
    }

    private var eventRows: [GalleryEvent] {
        galleryEvents(data, now: Date()).filter { matches($0.event.title) }
    }

    private var presetRows: [TimerPreset] {
        data.presets.filter { matches($0.displayTitle(String(localized: "Timer"))) }
    }

    private var sequenceRows: [IntervalSequence] {
        data.sequences.filter { matches(sequenceTitle($0)) }
    }

    private func sequenceTitle(_ seq: IntervalSequence) -> String {
        let t = seq.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? String(localized: "Interval Timer") : t
    }

    private func isAdded(_ id: String) -> Bool { data.addedIds.contains(id) }

    private func add(_ id: String) {
        guard !isAdded(id) else { return }
        onAdd(id)
        dismiss()
    }
}

// MARK: - Rows

/// Live preview of an overview widget at its default size, scaled down, with its name underneath.
private struct GalleryPreviewCard: View {
    let id: String
    let title: String.LocalizationValue
    let added: Bool
    let onTap: () -> Void

    var body: some View {
        let size = HomeWidgetKind.of(id)?.defaultSize ?? .default
        let full = GalleryMetrics.fullSize(size)
        let scale = GalleryMetrics.scale
        Button(action: onTap) {
            VStack(spacing: 6) {
                HomeWidgetContent(id: id, size: size)
                    .frame(width: full.width, height: full.height)
                    .allowsHitTesting(false)
                    .scaleEffect(scale)
                    .frame(width: full.width * scale, height: full.height * scale)
                    .opacity(added ? 0.45 : 1)
                    .overlay(alignment: .topTrailing) {
                        if added {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(Color.accentColor))
                                .padding(6)
                        }
                    }
                Text(String(localized: title))
                    .font(.footnote)
                    .foregroundStyle(added ? Color.secondary : Color.primary)
                    .lineLimit(1)
                if added {
                    Text("Added")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: max(full.width * scale, 72))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(added)
        .accessibilityElement(children: .combine)
    }
}

/// One addable item: colored icon, title, subtitle, and a plus (or "Added" checkmark).
private struct GalleryRow: View {
    let symbol: String
    let color: Color
    let title: String
    let subtitle: String
    /// Shown when the title is blank.
    var placeholder: LocalizedStringKey = "Widget"
    let added: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(color))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Group {
                        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(placeholder)
                        } else {
                            Text(verbatim: title)
                        }
                    }
                    .font(.body)
                    .foregroundStyle(added ? Color.secondary : Color.primary)
                    .lineLimit(1)
                    Text(verbatim: subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if added {
                    Label("Added", systemImage: "checkmark")
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(added)
    }
}
