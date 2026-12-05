import SwiftUI

// Mirrors com.todo.app.UserList / ListSection on Android (standard lists + groups only).

struct ListSection: Codable, Identifiable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var title: String
    var collapsed: Bool = false

    init(id: String = UUID().uuidString, title: String, collapsed: Bool = false) {
        self.id = id; self.title = title; self.collapsed = collapsed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = (try? c.decode(String.self, forKey: .id)) ?? ""
        id = rawId.isEmpty ? UUID().uuidString : rawId
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        collapsed = (try? c.decode(Bool.self, forKey: .collapsed)) ?? false
    }

    private enum CodingKeys: String, CodingKey { case id, title, collapsed }
}

enum ListSortOrder: String, Codable, CaseIterable, Identifiable {
    case manual, due, created, priority, title
    var id: String { rawValue }
    var titleKey: LocalizedStringKey {
        switch self {
        case .manual: "Manual"
        case .due: "Due Date"
        case .created: "Creation Date"
        case .priority: "Priority"
        case .title: "Title"
        }
    }
    var title: String {
        switch self {
        case .manual: String(localized: "Manual")
        case .due: String(localized: "Due Date")
        case .created: String(localized: "Creation Date")
        case .priority: String(localized: "Priority")
        case .title: String(localized: "Title")
        }
    }
}

struct ReminderList: Codable, Identifiable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var name: String
    /// ARGB packed like Android Color.toArgb().
    var colorArgb: UInt32 = ListPalette.defaultArgb
    var icon: String = "list.bullet"
    var reminders: [Reminder] = []
    var sections: [ListSection] = []
    var showCompleted: Bool = false
    var sort: ListSortOrder = .manual
    var ascending: Bool = true
    var isGroup: Bool = false
    var parentGroupId: String? = nil
    var templateId: String? = nil
    var listType: String = "standard"
    var smartFilters: CustomSmartFilters? = nil
    var columns: Bool = false
    var othersCollapsed: Bool = false
    /// Set when this list mirrors a list from Apple Reminders (see AppleRemindersSync).
    var externalSource: ExternalListSource? = nil
    var isSmartList: Bool { listType == "smart_list" }
    var isExternal: Bool { externalSource != nil }
    var isGrocery: Bool { listType == "grocery" || listType == "groceries" }

    init(id: String = UUID().uuidString, name: String, colorArgb: UInt32 = ListPalette.defaultArgb, icon: String = "list.bullet") {
        self.id = id; self.name = name; self.colorArgb = colorArgb; self.icon = icon
    }

    var color: Color { Color(argb: colorArgb) }

    var incompleteCount: Int { reminders.filter { !$0.completed }.count }

    /// Same ordering rule as Android sortedReminders().
    var sortedReminders: [Reminder] {
        let base: [Reminder]
        switch sort {
        case .manual: return reminders
        case .due: base = reminders.sorted { ($0.dueAt ?? .distantFuture) < ($1.dueAt ?? .distantFuture) }
        case .created: base = reminders.sorted { $0.createdAt < $1.createdAt }
        case .priority: base = reminders.sorted { $0.priority > $1.priority }
        case .title: base = reminders.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
        return ascending ? base : base.reversed()
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        if let argb = try? c.decode(UInt32.self, forKey: .colorArgb) {
            colorArgb = argb
        } else if let argb = try? c.decode(UInt32.self, forKey: .color) {
            colorArgb = argb
        } else if let signed = try? c.decode(Int64.self, forKey: .color) {
            colorArgb = UInt32(truncatingIfNeeded: signed)
        } else if let signed = try? c.decode(Int64.self, forKey: .colorArgb) {
            colorArgb = UInt32(truncatingIfNeeded: signed)
        } else {
            colorArgb = ListPalette.defaultArgb
        }
        icon = (try? c.decode(String.self, forKey: .icon)) ?? "list.bullet"
        reminders = (try? c.decode([Reminder].self, forKey: .reminders)) ?? []
        sections = (try? c.decode([ListSection].self, forKey: .sections)) ?? []
        showCompleted = (try? c.decode(Bool.self, forKey: .showCompleted)) ?? false
        sort = (try? c.decode(ListSortOrder.self, forKey: .sort)) ?? .manual
        ascending = (try? c.decode(Bool.self, forKey: .ascending)) ?? true
        isGroup = (try? c.decode(Bool.self, forKey: .isGroup)) ?? false
        parentGroupId = try? c.decodeIfPresent(String.self, forKey: .parentGroupId)
        templateId = try? c.decodeIfPresent(String.self, forKey: .templateId)
        listType = (try? c.decode(String.self, forKey: .listType)) ?? "standard"
        if listType == "groceries" { listType = "grocery" }
        smartFilters = try? c.decodeIfPresent(CustomSmartFilters.self, forKey: .smartFilters)
        columns = (try? c.decode(Bool.self, forKey: .columns)) ?? false
        othersCollapsed = (try? c.decode(Bool.self, forKey: .othersCollapsed)) ?? false
        externalSource = try? c.decodeIfPresent(ExternalListSource.self, forKey: .externalSource)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        // Android stores color as a signed 32-bit Int.
        try c.encode(Int32(bitPattern: colorArgb), forKey: .color)
        try c.encode(icon, forKey: .icon)
        try c.encode(reminders, forKey: .reminders)
        try c.encode(sections, forKey: .sections)
        try c.encode(showCompleted, forKey: .showCompleted)
        try c.encode(sort, forKey: .sort)
        try c.encode(ascending, forKey: .ascending)
        try c.encode(isGroup, forKey: .isGroup)
        try c.encodeIfPresent(parentGroupId, forKey: .parentGroupId)
        try c.encodeIfPresent(templateId, forKey: .templateId)
        try c.encode(listType == "grocery" ? "groceries" : listType, forKey: .listType)
        try c.encodeIfPresent(smartFilters, forKey: .smartFilters)
        try c.encode(columns, forKey: .columns)
        try c.encode(othersCollapsed, forKey: .othersCollapsed)
        try c.encodeIfPresent(externalSource, forKey: .externalSource)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, color, icon, reminders, sections, showCompleted, sort, ascending, isGroup, parentGroupId, templateId, listType, smartFilters, columns, othersCollapsed, colorArgb, externalSource
    }
}

/// Where a mirrored list comes from: an Apple Reminders list on one account of this device.
extension ReminderList {
    /// Apple fields of this list's reminders cannot be changed in Chrono (shared without edit
    /// permission, or Apple Reminders connected read only). Chrono's own fields stay editable.
    var isAppleReadOnly: Bool {
        guard let source = externalSource else { return false }
        return !source.allowsItemChanges || AppleRemindersSync.readOnlyMode
    }
}

struct ExternalListSource: Codable, Equatable, Hashable {
    /// EKCalendar.calendarIdentifier (local to this device).
    var calendarId: String
    /// EKSource.sourceIdentifier and its display title ("iCloud", "Exchange"...).
    var accountId: String
    var accountTitle: String
    /// False when the account or sharer does not let this device change items in the list.
    var allowsItemChanges: Bool = true
    var allowsListChanges: Bool = true
}

/// Apple Reminders list colors (light variants), same order as Android NewListSheet.
enum ListPalette {
    static let defaultArgb: UInt32 = 0xFFFF9500

    static let colors: [UInt32] = [
        0xFFFF3B30, // red
        0xFFFF9500, // orange
        0xFFFFCC00, // yellow
        0xFF34C759, // green
        0xFF5AC8FA, // light blue
        0xFF007AFF, // blue
        0xFF5856D6, // indigo
        0xFFFF5C7C, // pink
        0xFFAF52DE, // purple
        0xFFA2845E, // brown
        0xFF5B626A, // gray
        0xFFD49B92, // rose taupe
    ]

    static let icons: [String] = [
        "face.smiling", "list.bullet", "bookmark.fill", "key.fill", "gift.fill", "birthday.cake.fill", "graduationcap.fill",
        "backpack.fill", "pencil.and.ruler.fill", "doc.fill", "book.fill", "wallet.pass.fill", "creditcard.fill",
        "banknote.fill", "dumbbell.fill", "figure.run", "fork.knife", "wineglass.fill", "pills.fill",
        "stethoscope", "chair.lounge.fill", "house.fill", "building.2.fill", "building.columns.fill", "tent.fill",
        "tv.fill", "music.note", "tv.and.mediabox", "gamecontroller.fill", "headphones", "leaf.fill",
        "carrot.fill", "figure.stand", "figure.2", "figure.2.and.child.holdinghands",
    ]

    /// List icons followed by the subject icons (icon pickers outside Courses).
    static let iconsWithSubjects: [String] = icons + SubjectIcon.names
}

extension Color {
    init(argb: UInt32) {
        self.init(
            .sRGB,
            red: Double((argb >> 16) & 0xFF) / 255,
            green: Double((argb >> 8) & 0xFF) / 255,
            blue: Double(argb & 0xFF) / 255,
            opacity: Double((argb >> 24) & 0xFF) / 255
        )
    }
}
