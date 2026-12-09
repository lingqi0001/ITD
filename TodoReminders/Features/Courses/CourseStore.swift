import Foundation
import SwiftUI

/// App-wide course book (Android CourseRepository + CourseOps). Every edit persists right away so
/// backups and sync read the latest book; class times themselves are calendar events in CalendarStore.
@MainActor
final class CourseStore: ObservableObject {
    @Published private(set) var book: CourseBook

    private static let key = "courses.book_v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let value = try? JSONDecoder().decode(CalendarJSONValue.self, from: data) {
            book = CourseJSON.book(from: value)
        } else {
            book = CourseBook()
        }
    }

    func update(_ transform: (inout CourseBook) -> Void) {
        var next = book
        transform(&next)
        next.updatedAt = TimerClock.nowMs()
        book = next
        persist()
    }

    func reorderCourses(_ drop: ListRowDrop, termID: String?) {
        guard book.currentTerm?.id == termID,
              let courses = book.coursesForDisplay.applyingCourseDrop(drop),
              courses != book.coursesForDisplay else { return }
        let visible = Set(courses.map(\.id))
        var ordered = courses.makeIterator()
        update { book in
            book.courses = book.courses.map { visible.contains($0.id) ? ordered.next() ?? $0 : $0 }
        }
    }

    /// Replaces the whole book (backup restore). Does not touch `updatedAt`.
    func replace(_ next: CourseBook) {
        book = next
        persist()
    }

    /// Android opens the course pages with a default term when there is none yet.
    func ensureTerm() {
        guard book.terms.isEmpty else { return }
        let term = defaultTerm()
        update { $0.terms = [term]; $0.currentTermId = term.id }
    }

    func addTerm() {
        let term = defaultTerm(existingTerms: book.terms)
        update { book in
            book.terms.append(term)
            book.currentTermId = term.id
        }
    }

    func deleteTerm(_ id: String) {
        guard book.canDeleteTerm(id) else { return }
        update { book in
            let wasCurrent = book.currentTerm?.id == id
            book.terms.removeAll { $0.id == id }
            if wasCurrent { book.currentTermId = book.terms.first?.id }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(CourseJSON.value(of: book)) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    // MARK: Backup bridge (Android backup "courses" section)

    var backupValue: BackupJSON {
        guard !book.isEmpty,
              let data = try? JSONEncoder().encode(CourseJSON.value(of: book)),
              let json = try? JSONDecoder().decode(BackupJSON.self, from: data) else { return .object([:]) }
        return json
    }

    func restore(from json: BackupJSON) {
        guard let data = try? JSONEncoder().encode(json),
              let value = try? JSONDecoder().decode(CalendarJSONValue.self, from: data) else { return }
        replace(CourseJSON.book(from: value))
    }

    // MARK: Calendar operations (Android CourseOps)

    /// The "Courses" calendar every class event lives in; hidden until enabled in Calendar.
    func calendarId(_ calendars: CalendarStore) -> String {
        if calendars.calendar(id: courseCalendarId) == nil {
            calendars.ensureCalendar(EventCalendar(id: courseCalendarId, name: String(localized: "Courses"), colorArgb: 0xFFFF9500, isVisible: false))
        }
        return courseCalendarId
    }

    /// Rebuilds every course event, e.g. after the bell schedule or a term changed. Pass what the
    /// change replaced so classes keep their times and cancellations follow their classes.
    func rebuildAll(_ calendars: CalendarStore, previousBell: BellSchedule? = nil, previousTerm: CourseTerm? = nil) {
        let calId = calendarId(calendars)
        for event in calendars.events {
            guard var slot = event.courseSlot,
                  let course = book.course(slot.courseId),
                  let term = book.term(course.termId) else { continue }
            if let previousBell { slot = slot.resolved(against: previousBell, new: book.bell) }
            if let previousTerm, previousTerm.id == term.id { slot = slot.remapped(from: previousTerm, to: term) }
            let rebuilt = buildCourseEvent(existing: event, course: course, slot: slot, term: term, bell: book.bell,
                                           calendarId: event.calendarId.isEmpty ? calId : event.calendarId)
            if let rebuilt {
                if rebuilt != event { calendars.saveEvent(rebuilt) }
            } else {
                calendars.deleteEvent(id: event.id)
            }
        }
    }

    @discardableResult
    func saveSlot(_ existing: CalendarEvent?, course: Course, slot: CourseSlot, calendars: CalendarStore) -> CalendarEvent? {
        guard let term = book.term(course.termId),
              let built = buildCourseEvent(existing: existing, course: course, slot: slot, term: term, bell: book.bell,
                                           calendarId: existing?.calendarId ?? calendarId(calendars)) else { return nil }
        calendars.saveEvent(built)
        return built
    }

    func deleteCourse(_ courseId: String, calendars: CalendarStore) {
        for event in courseEvents(of: courseId, in: calendars.events) { calendars.deleteEvent(id: event.id) }
        update { $0.courses.removeAll { $0.id == courseId } }
    }

    func deleteAllCourses(calendars: CalendarStore) {
        for event in calendars.events where event.courseSlot != nil {
            calendars.deleteEvent(id: event.id)
        }
        update { $0.courses.removeAll() }
    }

    /// Removes seeded examples without touching courses added by the user.
    func deletePreviewCourses(calendars: CalendarStore) {
        for event in calendars.events where event.courseSlot?.courseId.hasPrefix("demo-course-") == true {
            calendars.deleteEvent(id: event.id)
        }
        update { $0.courses.removeAll { $0.id.hasPrefix("demo-course-") } }
    }

    func setCourse(_ course: Course) {
        update { b in
            if let i = b.courses.firstIndex(where: { $0.id == course.id }) {
                b.courses[i] = course
            } else {
                b.courses.append(course)
            }
        }
    }

    func updateCourse(_ id: String, _ transform: (inout Course) -> Void) {
        update { b in
            guard let i = b.courses.firstIndex(where: { $0.id == id }) else { return }
            transform(&b.courses[i])
        }
    }

    /// Updates a term and rebuilds its classes so cancellations follow the new dates.
    func updateTerm(_ term: CourseTerm, calendars: CalendarStore) {
        let previous = book.terms.first { $0.id == term.id }
        update { b in
            if let i = b.terms.firstIndex(where: { $0.id == term.id }) { b.terms[i] = term }
        }
        rebuildAll(calendars, previousTerm: previous)
    }
}

// MARK: - Opening the course pages from anywhere (Android CourseNav)

enum CourseRoute: Hashable, Identifiable {
    case home
    case settings
    case detail(String)
    case edit(courseId: String?, weekday: Int = 1, periodStart: Int = 1, periodEnd: Int = 2)
    case reschedule(eventId: String, epochDay: Int64?, mode: RescheduleMode = .cancel)
    case addHoliday(termId: String)
    case link(courseId: String, kind: CourseLinkKind)
    case icsImport

    var id: String {
        switch self {
        case .home: "home"
        case .settings: "settings"
        case .detail(let id): "detail-\(id)"
        case .edit(let id, let wd, let ps, let pe): "edit-\(id ?? "new")-\(wd)-\(ps)-\(pe)"
        case .reschedule(let id, let day, let mode): "reschedule-\(id)-\(day ?? 0)-\(mode.rawValue)"
        case .addHoliday(let id): "holiday-\(id)"
        case .link(let id, let kind): "link-\(id)-\(kind.rawValue)"
        case .icsImport: "ics"
        }
    }
}

enum RescheduleMode: String, CaseIterable, Hashable {
    case cancel, move, makeup

    var title: LocalizedStringKey {
        switch self {
        case .cancel: "Cancel class"
        case .move: "Move class"
        case .makeup: "Make-up"
        }
    }
}

enum CourseLinkKind: String, Hashable {
    case lists, reminders, countdowns

    var title: LocalizedStringKey {
        switch self {
        case .lists: "Lists"
        case .reminders: "Reminders"
        case .countdowns: "Countdowns"
        }
    }
}

/// Presents the course sheet. All instances compare equal for the same reason as `OpenAppUtilityAction`:
/// a fresh closure from the root view on every render re-ran every page on each tab switch.
struct OpenCourseAction: Equatable {
    private let action: (CourseRoute) -> Void
    init(_ action: @escaping (CourseRoute) -> Void) { self.action = action }
    func callAsFunction(_ route: CourseRoute) { action(route) }
    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

private struct OpenCourseKey: EnvironmentKey {
    static let defaultValue = OpenCourseAction { _ in }
}

extension EnvironmentValues {
    /// Presents the course sheet at a route (calendar toolbar, event menu, timer link).
    var openCourse: OpenCourseAction {
        get { self[OpenCourseKey.self] }
        set { self[OpenCourseKey.self] = newValue }
    }
}
