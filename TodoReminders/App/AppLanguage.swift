import Foundation

/// The in-app language picker ("app.language": system / en / zh).
///
/// SwiftUI text follows `.environment(\.locale)` at once. `String(localized:)` would only follow
/// `AppleLanguages` from the next launch, so the overloads below look strings up in `stringsBundle`.
/// The key is still written for system UI and the first-launch seed data.
enum AppLanguage {
    static let storageKey = "app.language"
    private static let appleLanguagesKey = "AppleLanguages"

    static func apply(_ value: String) {
        let d = UserDefaults.standard
        switch value {
        case "en": d.set(["en"], forKey: appleLanguagesKey)
        case "zh": d.set(["zh-Hans"], forKey: appleLanguagesKey)
        default: d.removeObject(forKey: appleLanguagesKey)
        }
    }

    /// Re-applies the saved choice (keeps `AppleLanguages` in step for users who picked it before this existed).
    static func applySaved() {
        apply(UserDefaults.standard.string(forKey: storageKey) ?? "system")
    }

    /// The .lproj matching the picker right now.
    static var stringsBundle: Bundle {
        let code: String
        switch UserDefaults.standard.string(forKey: storageKey) {
        case "en": code = "en"
        case "zh": code = "zh-Hans"
        default: code = Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "zh-Hans" : "en"
        }
        return Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    }

    /// The language the process started in.
    static var bundleIsChinese: Bool { Bundle.main.preferredLocalizations.first?.hasPrefix("zh") ?? false }
}

extension String {
    init(localized key: String.LocalizationValue) {
        self.init(localized: key, table: nil, bundle: AppLanguage.stringsBundle)
    }

    init(localized key: StaticString, defaultValue: String.LocalizationValue) {
        self.init(localized: key, defaultValue: defaultValue, table: nil, bundle: AppLanguage.stringsBundle)
    }
}

/// Default calendars and first-launch starter content are stored as plain text, so whatever language was active
/// when they were written sticks. When the app now runs in Chinese, rename the ones still carrying the original
/// English text. Only exact, untouched English values are replaced, so user edits are never overwritten.
@MainActor
enum StarterContentLocalizer {
    static func apply(countdowns: CountdownStore, calendars: CalendarStore, timer: TimerStore, courses: CourseStore) {
        guard AppLanguage.bundleIsChinese else { return }

        let calendarNames: [String: (en: String, zh: String)] = [
            EventCalendar.personalId: ("Personal", "个人"),
            EventCalendar.workId: ("Work", "工作"),
            courseCalendarId: ("Courses", "课程"),
        ]
        for cal in calendars.calendars {
            guard let names = calendarNames[cal.id], cal.name == names.en else { continue }
            var renamed = cal
            renamed.name = names.zh
            calendars.updateCalendar(renamed)
        }

        let text: [String: String] = [
            "New Year fireworks": "新年烟花",
            "Gaokao finished": "高考结束",
            "Past record": "过往记录",
            "First met": "初次见面",
            "The day we started getting things done": "从这天开始，一起把事情做完",
            "Try Timer": "体验计时器",
            "Plan this week": "规划这一周",
            "Focus 35 min": "专注 35 分钟",
            "Calculus": "高数",
            "Prof. Chen": "陈教授",
            "English": "英语",
            "Ms. Lin": "林老师",
            "Physics": "物理",
            "Prof. Zhou": "周教授",
            "Coding": "编程",
            "Mr. Zhang": "张老师",
            "Algebra": "线代",
            "Dr. Wu": "吴老师",
            "Psych": "心理",
            "Ms. Su": "苏老师",
            "Design": "设计",
            "Ms. Xu": "许老师",
            "PE": "体育",
            "Coach Liu": "刘教练",
            "Gym": "体育馆",
        ]
        for id in [DemoSeed.newYearId, DemoSeed.gaokaoId, DemoSeed.firstMeetId] {
            guard var item = countdowns.items.first(where: { $0.id == id }) else { continue }
            var changed = false
            if let zh = text[item.reminder.title] { item.reminder.title = zh; changed = true }
            if let zh = text[item.descriptionText] { item.descriptionText = zh; changed = true }
            if changed { countdowns.save(item) }
        }
        for event in calendars.events where event.id.hasPrefix("demo-event-") {
            guard let zh = text[event.title] else { continue }
            var renamed = event
            renamed.title = zh
            calendars.saveEvent(renamed)
        }
        if var seq = timer.sequences.first(where: { $0.id == DemoSeed.intervalId }), let zh = text[seq.title] {
            seq.title = zh
            timer.saveSequence(seq)
        }
        for course in courses.book.courses where course.id.hasPrefix("demo-course-") {
            var updated = course
            var changed = false
            if let zh = text[course.name] { updated.name = zh; changed = true }
            if let zh = text[course.teacher] { updated.teacher = zh; changed = true }
            if changed { courses.setCourse(updated) }
        }
        for event in calendars.events where event.id.hasPrefix("demo-course-") {
            var updated = event
            var changed = false
            if let zh = text[event.title] { updated.title = zh; changed = true }
            if let zh = text[event.locationName] { updated.locationName = zh; changed = true }
            if var slot = updated.courseSlot, let zh = text[slot.room] {
                slot.room = zh
                updated.courseSlot = slot
                changed = true
            }
            if changed { calendars.saveEvent(updated) }
        }
    }
}
