import Foundation

// Raw names match Android's SmartListFiltersState JSON values.
struct CustomSmartFilters: Codable, Equatable, Hashable {
    var matchMode: String? = "All"
    var tags: String? = "Off"
    var includedTags: [String]? = []
    var excludedTags: [String]? = []
    var date: String? = "Off"
    var includePastDue: Bool? = false
    var dateFromEpochDay: Int64?
    var dateToEpochDay: Int64?
    var relativeDirection: String? = "InTheNext"
    var relativeAmount: Int? = 1
    var relativeUnit: String? = "Day"
    var time: String? = "Off"
    var location: String? = "Off"
    var locationPreset: String? = "none"
    var locationName: String? = ""
    var flag: String? = "Off"
    var priority: String? = "Off"
    var lists: String? = "Off"
    var selectedListIds: [String]? = []

    func matches(_ reminder: Reminder, listId: String, now: Date = Date()) -> Bool {
        guard !reminder.completed else { return false }
        var checks: [Bool] = []
        func normalized(_ value: String) -> String {
            value.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "^#", with: "", options: .regularExpression).lowercased()
        }
        let tagSet = Set(reminder.tags.map(normalized))
        let included = (includedTags ?? []).map(normalized).filter { !$0.isEmpty }
        let excluded = (excludedTags ?? []).map(normalized).filter { !$0.isEmpty }
        switch tags ?? "Off" {
        case "AnyTag": checks.append(!tagSet.isEmpty)
        case "NoTags": checks.append(tagSet.isEmpty)
        case "AnySelectedTags": checks.append(excluded.allSatisfy { !tagSet.contains($0) } && (included.isEmpty || included.contains { tagSet.contains($0) }))
        case "AllSelectedTags": checks.append(excluded.allSatisfy { !tagSet.contains($0) } && included.allSatisfy { tagSet.contains($0) })
        case "Off": break
        default: checks.append(false)
        }
        var cal = Calendar.current
        cal.timeZone = reminder.timeZone
        let today = cal.startOfDay(for: now)
        let due = reminder.dateEnabled ? reminder.dueAt.map { cal.startOfDay(for: $0) } : nil
        func epochDate(_ day: Int64?) -> Date {
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0)!
            let d = Date(timeIntervalSince1970: TimeInterval(day ?? 0) * 86_400)
            return cal.date(from: utc.dateComponents([.year, .month, .day], from: d)) ?? today
        }
        let from = epochDate(dateFromEpochDay), to = epochDate(dateToEpochDay)
        switch date ?? "Off" {
        case "Any": checks.append(due != nil)
        case "NoDate": checks.append(due == nil)
        case "Today": checks.append(due.map { $0 == today || ((includePastDue ?? false) && $0 < today) } ?? false)
        case "OnADate": checks.append(due == from)
        case "BeforeADate": checks.append(due.map { $0 < from } ?? false)
        case "AfterADate": checks.append(due.map { $0 > from } ?? false)
        case "SpecifiedRange": checks.append(due.map { $0 >= min(from, to) && $0 <= max(from, to) } ?? false)
        case "RelativeRange":
            let amount = max(1, min(relativeAmount ?? 1, 99))
            let future = relativeDirection != "InThePast"
            if relativeUnit == "Hour" {
                let boundary = now.addingTimeInterval(Double(amount * 3600) * (future ? 1 : -1))
                let value = reminder.dateEnabled ? reminder.dueAt : nil
                checks.append(value.map { future ? ($0 <= boundary && ((includePastDue ?? false) || $0 >= now)) : ($0 >= boundary && $0 <= now) } ?? false)
            } else {
                let component: Calendar.Component
                switch relativeUnit { case "Week": component = .weekOfYear; case "Month": component = .month; case "Year": component = .year; default: component = .day }
                let boundary = cal.date(byAdding: component, value: amount * (future ? 1 : -1), to: today) ?? today
                checks.append(due.map { future ? ($0 <= boundary && ((includePastDue ?? false) || $0 >= today)) : ($0 >= boundary && $0 <= today) } ?? false)
            }
        case "Off": break
        default: checks.append(false)
        }
        let hasTime = reminder.timeEnabled && reminder.dueAt != nil
        let hour = reminder.dueAt.map { cal.component(.hour, from: $0) } ?? 0
        switch time ?? "Off" {
        case "Any": checks.append(hasTime)
        case "NoTime": checks.append(!hasTime)
        case "Morning": checks.append(hasTime && (6..<12).contains(hour))
        case "Afternoon": checks.append(hasTime && (12..<17).contains(hour))
        case "Evening": checks.append(hasTime && (17..<21).contains(hour))
        case "Night": checks.append(hasTime && (hour >= 21 || hour < 6))
        case "Off": break
        default: checks.append(false)
        }
        let hasLocation = reminder.locationEnabled && reminder.locationPreset != .none
        switch location ?? "Off" {
        case "NoLocation": checks.append(!hasLocation)
        case "Specific":
            let preset = locationPreset ?? "none"
            let name = (locationName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            checks.append(hasLocation && (preset == "none" || (reminder.locationPreset.rawValue == preset && (preset != "custom" || name.isEmpty || reminder.locationName.localizedCaseInsensitiveContains(name)))))
        case "Off": break
        default: checks.append(false)
        }
        switch flag ?? "Off" {
        case "Flagged": checks.append(reminder.flagged)
        case "NotFlagged": checks.append(!reminder.flagged)
        case "Off": break
        default: checks.append(false)
        }
        switch priority ?? "Off" {
        case "Any": checks.append(reminder.priority > 0)
        case "Low": checks.append(reminder.priority == 1)
        case "Medium": checks.append(reminder.priority == 2)
        case "High": checks.append(reminder.priority == 3)
        case "NoPriority": checks.append(reminder.priority == 0)
        case "Off": break
        default: checks.append(false)
        }
        switch lists ?? "Off" {
        case "Include": checks.append((selectedListIds ?? []).contains(listId))
        case "Exclude": checks.append(!(selectedListIds ?? []).contains(listId))
        case "Off": break
        default: checks.append(false)
        }
        guard !checks.isEmpty else { return false }
        return matchMode == "Any" ? checks.contains(true) : checks.allSatisfy { $0 }
    }
}
