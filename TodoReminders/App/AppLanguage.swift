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

    /// The .lproj name for a picker value; "system" follows the device's first preferred language.
    static func code(for value: String?) -> String {
        switch value {
        case "en": return "en"
        case "zh": return "zh-Hans"
        default: return Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "zh-Hans" : "en"
        }
    }

    /// The .lproj matching the picker right now.
    static var stringsBundle: Bundle {
        bundle(for: code(for: UserDefaults.standard.string(forKey: storageKey)))
    }

    /// Locale for SwiftUI text when the picker is "system".
    /// `Locale.current` can be e.g. `zh_CN` (no script), which SwiftUI does not match to `zh-Hans.lproj`
    /// and so falls back to English. Keep the device's region and formats, but use the app's language code.
    static var systemLocale: Locale {
        var components = Locale.Components(locale: .current)
        components.languageComponents = Locale.Language.Components(identifier: code(for: "system"))
        return Locale(components: components)
    }

    /// Locale for SwiftUI text, following the saved picker value.
    static var currentLocale: Locale {
        switch UserDefaults.standard.string(forKey: storageKey) {
        case "en": return Locale(identifier: "en")
        case "zh": return Locale(identifier: "zh-Hans")
        default: return systemLocale
        }
    }

    private static func bundle(for code: String) -> Bundle {
        Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
    }

    /// Looks up a previous display name when matching existing saved data.
    static func text(_ key: String, in language: String) -> String {
        bundle(for: language).localizedString(forKey: key, value: nil, table: nil)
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

        let calendarKeys = [
            EventCalendar.personalId: "Personal",
            EventCalendar.workId: "Work",
            courseCalendarId: "Courses",
        ]
        for cal in calendars.calendars {
            guard let key = calendarKeys[cal.id], cal.name == AppLanguage.text(key, in: "en") else { continue }
            var renamed = cal
            renamed.name = AppLanguage.text(key, in: "zh-Hans")
            calendars.updateCalendar(renamed)
        }

        let starterKeys = [
            "StarterContent.new_year_fireworks",
            "StarterContent.gaokao_finished",
            "StarterContent.past_record",
            "StarterContent.first_met",
            "StarterContent.the_day_we_started_getting_things_done",
            "StarterContent.try_timer",
            "StarterContent.plan_this_week",
            "StarterContent.focus_35_min",
            "StarterContent.calculus",
            "StarterContent.prof_chen",
            "StarterContent.english",
            "StarterContent.ms_lin",
            "StarterContent.physics",
            "StarterContent.prof_zhou",
            "StarterContent.coding",
            "StarterContent.mr_zhang",
            "StarterContent.algebra",
            "StarterContent.dr_wu",
            "StarterContent.psych",
            "StarterContent.ms_su",
            "StarterContent.design",
            "StarterContent.ms_xu",
            "StarterContent.pe",
            "StarterContent.coach_liu",
            "StarterContent.gym",
        ]
        let text = Dictionary(uniqueKeysWithValues: starterKeys.map { key in
            (AppLanguage.text(key, in: "en"), AppLanguage.text(key, in: "zh-Hans"))
        })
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
