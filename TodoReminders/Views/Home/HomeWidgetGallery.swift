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

/// One live preview in the gallery: a widget id, its name and an optional source hint (Event / Reminder).
private struct GalleryEntry: Identifiable {
    let id: String
    let name: String
    var hint: String? = nil
}

/// Sheet listing every widget that can be added, as live, scaled-down previews in horizontal rows per section
/// (Countdowns, Schedule, Timer Shortcuts, Interval Timers), same as Android. Upcoming calendar events are compact
/// rows under Schedule. `onAdd(id)` adds a widget id; `onAddEvent(eventId)` is called only after the user confirms
/// importing a calendar event into Countdowns.
struct HomeWidgetGallerySheet: View {
    /// Home grid cell width. Passed in, not measured here: measuring the sheet's width into state while the
    /// self-sizing list rows (with horizontal scroll views inside) re-laid out on it fed a layout loop that froze
    /// the app until the system killed it (watchdog 0x8BADF00D during the sheet's presentation).
    let cellWidth: CGFloat
    let onAdd: (String) -> Void
    let onAddEvent: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.homeWidgetData) private var data
    @State private var query = ""
    @State private var confirmEvent: CalendarEvent?
    /// Computed once when the sheet opens: every event's next occurrence is too costly to redo on each redraw.
    @State private var upcoming: [GalleryEvent] = []

    var body: some View {
        let _ = DiagLog.shared.count("Gallery.body")
        let _ = DiagLog.shared.mark("HomeWidgetGallerySheet.body")
        let cellW = cellWidth
        let countdowns = DiagLog.shared.measure("Gallery.countdownEntries") { countdownEntries }
        let schedule = DiagLog.shared.measure("Gallery.scheduleEntries") { scheduleEntries }
        let events = upcoming.filter { matches($0.event.title) }
        let timers = DiagLog.shared.measure("Gallery.timerEntries") { timerEntries }
        let intervals = DiagLog.shared.measure("Gallery.intervalEntries") { intervalEntries }

        NavigationStack {
            // A plain scroll view with lazy sections instead of a List: no self-sizing collection-view cells
            // around the horizontal preview rows (part of the layout loop above).
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                if !countdowns.isEmpty {
                    sectionHeader("Countdowns")
                    previewRow(countdowns, cellW: cellW)
                }
                if !schedule.isEmpty || !events.isEmpty {
                    sectionHeader("Schedule")
                    if !schedule.isEmpty { previewRow(schedule, cellW: cellW) }
                    if !events.isEmpty {
                        VStack(spacing: 0) {
                        ForEach(Array(events.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { Divider().padding(.leading, 58) }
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
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        }
                        }
                        .pixelAwareBackground(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(.horizontal, 16)
                    }
                }
                if !timers.isEmpty {
                    sectionHeader("Timer Shortcuts")
                    previewRow(timers, cellW: cellW)
                }
                if !intervals.isEmpty {
                    sectionHeader("Interval Timers")
                    previewRow(intervals, cellW: cellW)
                }
                }
                .padding(.bottom, 24)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .onAppear { DiagLog.shared.log("HomeWidgetGallerySheet.onAppear · \(countdowns.count) countdowns, \(schedule.count) schedule, \(timers.count) timers, \(intervals.count) intervals · cell \(Int(cellW))") }
            .onDisappear { DiagLog.shared.log("HomeWidgetGallerySheet.onDisappear") }
            .navigationTitle("Add Widget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        DiagLog.shared.log("HomeWidgetGallerySheet.closeTapped")
                        dismiss()
                    } label: {
                        Label("Close", systemImage: "xmark")
                    }
                    .tint(.primary)
                    .keyboardShortcut(.cancelAction)
                }
                .pixelHidesGlass()
            }
        }
        .presentationDetents([.large])
        // Every event's next occurrence (repeat rules can take thousands of steps each) is worked out off the
        // main thread, so the sheet opens and scrolls at once; the event rows appear when it is done.
        .task {
            let snapshot = data
            let now = Date()
            DiagLog.shared.log("HomeWidgetGallerySheet.task start · events=\(snapshot.events.count)")
            let result = await Task.detached(priority: .userInitiated) {
                DiagLog.shared.measure("galleryEvents (background)", "events=\(snapshot.events.count)", alwaysLog: true) {
                    galleryEvents(snapshot, now: now)
                }
            }.value
            DiagLog.shared.log("HomeWidgetGallerySheet.task done · upcoming=\(result.count)")
            upcoming = result
        }
        .alert(
            "Import to Countdowns?",
            isPresented: Binding(
                get: { confirmEvent != nil },
                set: { if !$0 { confirmEvent = nil } }
            ),
            presenting: confirmEvent
        ) { event in
            Button("Cancel", role: .cancel) {
                DiagLog.shared.log("HomeWidgetGallerySheet.importEvent.cancel eventId=\(event.id)")
                confirmEvent = nil
            }
            Button("Import and Add") {
                DiagLog.shared.log("HomeWidgetGallerySheet.importEvent.confirm eventId=\(event.id)")
                confirmEvent = nil
                onAddEvent(event.id)
                dismiss()
            }
        } message: { _ in
            Text("An event has to be imported into Countdowns before it can show as a countdown widget on Reminders Home.")
        }
    }

    /// Grouped-list style section title.
    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .padding(.horizontal, 32)
            .padding(.top, 22)
            .padding(.bottom, 2)
    }

    /// Horizontal row of live previews, edge to edge.
    private func previewRow(_ entries: [GalleryEntry], cellW: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .bottom, spacing: 14) {
                ForEach(entries) { entry in
                    GalleryPreviewCard(
                        id: entry.id,
                        name: entry.name,
                        hint: entry.hint,
                        cellW: cellW,
                        added: isAdded(entry.id),
                        onTap: { add(entry.id) }
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Content

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func matches(_ text: String) -> Bool {
        let q = trimmedQuery
        return q.isEmpty || text.localizedCaseInsensitiveContains(q)
    }

    private func filtered(_ entries: [GalleryEntry]) -> [GalleryEntry] {
        entries.filter { matches($0.name) || ($0.hint.map(matches) ?? false) }
    }

    private static func titled(_ title: String, _ fallback: String.LocalizationValue) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? String(localized: fallback) : t
    }

    /// The countdown list, own countdowns, then ones imported from events / reminders (with a source hint).
    private var countdownEntries: [GalleryEntry] {
        var out = [GalleryEntry(id: HomeWidgetKind.countdownList.id(), name: String(localized: "Countdown List"))]
        out += data.countdowns.map {
            GalleryEntry(id: HomeWidgetKind.countdown.id($0.id), name: Self.titled($0.title, "Countdown"))
        }
        out += data.imported.map { imported in
            let hint: String
            switch imported.source {
            case .event: hint = String(localized: "Event")
            case .reminder: hint = String(localized: "Reminder")
            }
            return GalleryEntry(id: HomeWidgetKind.countdown.id(imported.item.id), name: Self.titled(imported.item.title, "Countdown"), hint: hint)
        }
        return filtered(out)
    }

    private var scheduleEntries: [GalleryEntry] {
        filtered([
            GalleryEntry(id: HomeWidgetKind.agenda.id(), name: String(localized: "Today's Agenda")),
            GalleryEntry(id: HomeWidgetKind.course.id(), name: String(localized: "Course Table")),
        ])
    }

    private var timerEntries: [GalleryEntry] {
        filtered(data.presets.map {
            GalleryEntry(id: HomeWidgetKind.timerShortcut.id($0.id), name: $0.displayTitle(String(localized: "Timer")))
        })
    }

    private var intervalEntries: [GalleryEntry] {
        filtered(data.sequences.map {
            GalleryEntry(id: HomeWidgetKind.interval.id($0.id), name: Self.titled($0.title, "Interval Timer"))
        })
    }

    private func isAdded(_ id: String) -> Bool { data.addedIds.contains(id) }

    private func add(_ id: String) {
        guard !isAdded(id) else { return }
        DiagLog.shared.log("HomeWidgetGallerySheet.add id=\(id)")
        onAdd(id)
        dismiss()
    }
}

// MARK: - Rows

/// Live preview of a widget at its default size (drawn at real grid size, then scaled down), name underneath.
private struct GalleryPreviewCard: View {
    let id: String
    let name: String
    let hint: String?
    let cellW: CGFloat
    let added: Bool
    let onTap: () -> Void

    var body: some View {
        let _ = DiagLog.shared.count("Gallery.previewCard")
        let _ = DiagLog.shared.mark("GalleryPreviewCard.body(\(id))")
        let size = HomeWidgetKind.of(id)?.defaultSize ?? .default
        let full = CGSize(
            width: cellW * CGFloat(size.w) + GalleryMetrics.gap * CGFloat(size.w - 1),
            height: GalleryMetrics.cell * CGFloat(size.h) + GalleryMetrics.gap * CGFloat(size.h - 1)
        )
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
                                .background(Circle().fill(HomeDoneButtonStyle.blue))
                                .padding(6)
                        }
                    }
                Text(verbatim: name)
                    .font(.footnote)
                    .foregroundStyle(added ? Color.secondary : Color.primary)
                    .lineLimit(1)
                if let hint {
                    Text(verbatim: hint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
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
