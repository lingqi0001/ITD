import Foundation
import SwiftUI

/// Android TimerLink kinds.
enum TimerLinkKind: String, Codable, CaseIterable, Identifiable {
    case event, reminder, countdown, course
    var id: String { rawValue }
    var title: String {
        switch self {
        case .event: String(localized: "Events")
        case .reminder: String(localized: "Reminders")
        case .countdown: String(localized: "Countdowns")
        case .course: String(localized: "Courses")
        }
    }
    var icon: String {
        switch self {
        case .event: "calendar"
        case .reminder: "checklist"
        case .countdown: "hourglass"
        case .course: "book"
        }
    }
}

struct TimerLink: Codable, Equatable, Hashable, Identifiable {
    var kind: TimerLinkKind
    var targetId: String
    var occurrenceStartAt: Int64? = nil
    var occurrenceEndAt: Int64? = nil
    var containerId: String? = nil
    var titleSnapshot: String = ""
    var colorArgb: UInt32? = nil
    var allDay: Bool = false

    var id: String { "\(kind.rawValue):\(targetId):\(occurrenceStartAt ?? 0)" }
    func sameTarget(_ other: TimerLink?) -> Bool {
        guard let other else { return false }
        return kind == other.kind && targetId == other.targetId && occurrenceStartAt == other.occurrenceStartAt
    }
    var color: Color { Color(argb: colorArgb ?? 0xFF007AFF) }
    var startDate: Date? { occurrenceStartAt.map { Date(timeIntervalSince1970: Double($0) / 1000) } }
    var endDate: Date? { occurrenceEndAt.map { Date(timeIntervalSince1970: Double($0) / 1000) } }
    var durationSeconds: Int? {
        guard let start = occurrenceStartAt, let end = occurrenceEndAt, end > start else { return nil }
        return Int((end - start) / 1000)
    }
}

extension TimerLink {
    private enum CodingKeys: String, CodingKey {
        case kind, targetId, occurrenceStartAt, occurrenceEndAt, containerId, allDay
        case title, color, titleSnapshot, colorArgb
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        kind = try values.decode(TimerLinkKind.self, forKey: .kind)
        targetId = try values.decode(String.self, forKey: .targetId)
        occurrenceStartAt = try values.decodeIfPresent(Int64.self, forKey: .occurrenceStartAt)
        occurrenceEndAt = try values.decodeIfPresent(Int64.self, forKey: .occurrenceEndAt)
        containerId = try values.decodeIfPresent(String.self, forKey: .containerId)
        titleSnapshot = try values.decodeIfPresent(String.self, forKey: .title)
            ?? values.decodeIfPresent(String.self, forKey: .titleSnapshot) ?? ""
        let color = try values.decodeIfPresent(Int64.self, forKey: .color)
            ?? values.decodeIfPresent(Int64.self, forKey: .colorArgb)
        colorArgb = color.map { UInt32(truncatingIfNeeded: $0) }
        allDay = try values.decodeIfPresent(Bool.self, forKey: .allDay) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(kind, forKey: .kind)
        try values.encode(targetId, forKey: .targetId)
        try values.encodeIfPresent(occurrenceStartAt, forKey: .occurrenceStartAt)
        try values.encodeIfPresent(occurrenceEndAt, forKey: .occurrenceEndAt)
        try values.encodeIfPresent(containerId, forKey: .containerId)
        try values.encode(titleSnapshot, forKey: .title)
        try values.encodeIfPresent(colorArgb.map { Int32(bitPattern: $0) }, forKey: .color)
        try values.encode(allDay, forKey: .allDay)
    }
}

enum TimerShortcutTheme: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }
}

struct AdditionalTimerLink: Codable, Equatable {
    var link: TimerLink
    var baselineMs: Int64 = 0
    var startedAt: Int64 = 0
}

struct TimerModeLinkState: Codable, Equatable {
    var primary: TimerLink? = nil
    var additional: [AdditionalTimerLink] = []
    var settledMs: Int64 = 0
    var segmentStartedAt: Int64 = 0
    var links: [TimerLink] { [primary].compactMap { $0 } + additional.map(\.link) }
}

struct TimeLogEntry: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var link: TimerLink
    var mode: TimerMode
    var startedAt: Int64
    var endedAt: Int64
    var activeMs: Int64
    var createdAt: Int64 = TimerClock.nowMs()
    var deletedAt: Int64? = nil
}

enum TimerLogLimits { static let minimumMs: Int64 = 30_000 }

/// Feature-local persistence; this intentionally does not change the shared Android backup codec.
@MainActor
final class TimerLogStore: ObservableObject {
    @Published private(set) var entries: [TimeLogEntry] = []
    private let defaults: UserDefaults
    private let key: String
    init(defaults: UserDefaults = .standard, key: String = "timer.timeLogs") {
        self.defaults = defaults; self.key = key
        if let data = defaults.data(forKey: key), let saved = try? JSONDecoder().decode([TimeLogEntry].self, from: data) {
            entries = saved
        }
    }
    func append(_ entries: [TimeLogEntry]) {
        guard !entries.isEmpty else { return }
        self.entries.append(contentsOf: entries)
        persist()
    }
    func undo(_ ids: Set<String>) {
        let now = TimerClock.nowMs()
        for i in entries.indices where ids.contains(entries[i].id) { entries[i].deletedAt = now }
        persist()
    }
    func replaceEntries(_ newEntries: [TimeLogEntry]) {
        entries = newEntries
        persist()
    }
    var activeEntries: [TimeLogEntry] { entries.filter { $0.deletedAt == nil } }
    func total(activeMs: Int64, for link: TimerLink) -> Int64 {
        activeEntries.filter { $0.link.sameTarget(link) }.reduce(0) { $0 + $1.activeMs }
    }
    private func persist() { defaults.set(try? JSONEncoder().encode(entries), forKey: key) }
}

struct TimerReminderCompletion: Identifiable {
    let id = UUID()
    let link: TimerLink
    let completed: Bool
}

struct TimerShortNotice: Identifiable {
    let id = UUID()
    let entries: [TimeLogEntry]
    var mode: TimerMode { entries.first?.mode ?? .countdown }
    var totalMs: Int64 { entries.reduce(0) { $0 + $1.activeMs } }
}

/// Android's prefillSecondsFor: running event = remaining time, otherwise event duration.
func timerPrefillSeconds(for link: TimerLink, now: Date = Date()) -> Int? {
    let seconds: Int?
    if let start = link.startDate, let end = link.endDate, start <= now, now < end {
        seconds = Int(ceil(end.timeIntervalSince(now) / 60))
    } else {
        seconds = link.durationSeconds.map { Int(ceil(Double($0) / 60)) }
    }
    guard let seconds, (60...86_400).contains(seconds) else { return nil }
    return min(seconds, TimerLimits.maxSeconds)
}

func timerLogWords(_ ms: Int64) -> String {
    let seconds = Int((Double(max(ms, 0)) / 60_000).rounded())
    if seconds < 1 { return String(localized: "Less than a minute") }
    if seconds < 60 { return String(localized: "\(seconds) min") }
    let h = seconds / 60, m = seconds % 60
    return m == 0 ? String(localized: "\(h) hr") : String(localized: "\(h) hr \(m) min")
}
