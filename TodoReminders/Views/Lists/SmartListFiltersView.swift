import SwiftUI

/// Android `SmartListFiltersSheet`: "Include reminders matching [all/any] filters.", then the enabled
/// filters (Date and Time share one card), then the other filters. Opened from the New List / List
/// Info sheet's "Edit Filters" row and from a smart list's menu.
struct SmartListFiltersView: View {
    let onSave: (CustomSmartFilters) -> Void

    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss

    private let initial: CustomSmartFilters
    @State private var draft: CustomSmartFilters
    @State private var showDiscard = false
    @State private var showAddTag = false
    @State private var newTagName = ""
    /// Tags typed in this sheet that no reminder uses yet.
    @State private var addedTags: [String] = []
    @State private var rangeEndpoint: RangeEndpoint = .from
    @State private var showSelectList = false

    enum RangeEndpoint { case from, to }

    init(initial: CustomSmartFilters, onSave: @escaping (CustomSmartFilters) -> Void) {
        let normalized = initial.normalizedForEditing()
        self.initial = normalized
        self.onSave = onSave
        _draft = State(initialValue: normalized)
    }

    private var hasChanges: Bool { draft != initial }

    var body: some View {
        NavigationStack {
            AppForm {
                Section { matchModeRow }.pixelFormSection()

                let enabled = FilterKind.allCases.filter { $0.isEnabled(in: draft) }
                let other = FilterKind.allCases.filter { !$0.isEnabled(in: draft) }
                ForEach(Array(enabledGroups(enabled).enumerated()), id: \.offset) { index, group in
                    Section {
                        ForEach(group) { kind in filterContent(kind) }
                    } header: {
                        if index == 0 { sectionHeader("Enabled Filters") }
                    }.pixelFormSection()
                }
                if !other.isEmpty {
                    Section {
                        ForEach(other) { kind in filterContent(kind) }
                    } header: {
                        sectionHeader(enabled.isEmpty ? "Select Filters" : "Other Filters")
                    }.pixelFormSection()
                }
            }
            .animation(.snappy, value: draft)
            .navigationTitle("Filters")
            .menusPixelPage(title: "Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if hasChanges { showDiscard = true } else { dismiss() } } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                    .tint(.primary)
                    .keyboardShortcut(.cancelAction)
                    .discardChangesPopover(isPresented: $showDiscard) { dismiss() }
                }
                .pixelHidesGlass()
                ToolbarItem(placement: .confirmationAction) {
                    Button { onSave(draft); dismiss() } label: { Image(systemName: "checkmark") }
                        .appConfirmationButton()
                        .accessibilityLabel("Done")
                }
                .pixelHidesGlass()
            }
            .interactiveDismissDisabled(hasChanges)
            .alert("New Tag", isPresented: $showAddTag) {
                TextField("Tag Name", text: $newTagName)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button("Cancel", role: .cancel) { newTagName = "" }
                Button("Add") { addTag() }
            }
            .navigationDestination(isPresented: $showSelectList) {
                SelectListFilterView(draft: $draft)
            }
        }
    }

    // MARK: - Match mode

    private var matchModeRow: some View {
        TagFlowLayout(spacing: 6) {
            Text("Include reminders matching")
            AppMenu {
                AppMenuPicker("Match", selection: stringBinding(\.matchMode, fallback: "All")) {
                    Text("all").appMenuTag("All")
                    Text("any").appMenuTag("Any")
                }
            } label: {
                HStack(spacing: 4) {
                    Text(draft.matchMode == "Any" ? "any" : "all")
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .pixelAwareBackground(Color(.tertiarySystemFill), in: Capsule())
            }
            Text("filters.")
        }
        .padding(.vertical, 4)
    }

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.title3.bold())
            .foregroundStyle(.primary)
            .textCase(nil)
    }

    /// Android groups Date and Time into one card; every other enabled filter gets its own.
    private func enabledGroups(_ enabled: [FilterKind]) -> [[FilterKind]] {
        var groups: [[FilterKind]] = []
        if enabled.contains(.tags) { groups.append([.tags]) }
        let dateTime = [FilterKind.date, .time].filter { enabled.contains($0) }
        if !dateTime.isEmpty { groups.append(dateTime) }
        for kind in [FilterKind.location, .flag, .priority, .lists] where enabled.contains(kind) {
            groups.append([kind])
        }
        return groups
    }

    // MARK: - Filter rows

    @ViewBuilder
    private func filterContent(_ kind: FilterKind) -> some View {
        switch kind {
        case .tags:
            menuRow(kind, key: \.tags)
            if draft.tags == "AnySelectedTags" || draft.tags == "AllSelectedTags" {
                tagChips
            }
        case .date:
            menuRow(kind, key: \.date) { _ in rangeEndpoint = .from }
            dateDetail
        case .time:
            menuRow(kind, key: \.time)
        case .location:
            menuRow(kind, key: \.location) { raw in
                if raw == "Specific", (draft.locationPreset ?? "none") == "none" {
                    draft.locationPreset = ReminderLocationPreset.home.rawValue
                    draft.locationName = ReminderLocationPreset.home.title
                }
            }
            if draft.location == "Specific" { locationDetail }
        case .flag:
            menuRow(kind, key: \.flag)
        case .priority:
            menuRow(kind, key: \.priority)
        case .lists:
            menuRow(kind, key: \.lists) { raw in
                guard raw != "Off" else { return }
                if (draft.selectedListIds ?? []).isEmpty, let first = store.reminderLists.first {
                    draft.selectedListIds = [first.id]
                }
                showSelectList = true
            }
            if (draft.lists ?? "Off") != "Off" { listsSummaryRow }
        }
    }

    private func menuRow(_ kind: FilterKind, key: WritableKeyPath<CustomSmartFilters, String?>,
                         onChange: ((String) -> Void)? = nil) -> some View {
        let binding = Binding<String>(
            get: { draft[keyPath: key] ?? "Off" },
            set: { value in
                draft[keyPath: key] = value
                onChange?(value)
            }
        )
        return AppMenuPicker(selection: binding) {
            ForEach(Array(kind.optionGroups.enumerated()), id: \.offset) { _, group in
                AppMenuSection {
                    ForEach(group, id: \.raw) { option in
                        Text(option.label).appMenuTag(option.raw)
                    }
                }
            }
        } label: {
            Label {
                Text(kind.title)
            } icon: {
                SettingIcon(systemName: kind.symbol, color: kind.color)
            }
        }
        .pickerStyle(.menu)
    }

    // MARK: Tags

    private var availableTags: [String] {
        var seen = Set<String>()
        let all = store.allTags + addedTags + (draft.includedTags ?? []) + (draft.excludedTags ?? [])
        return all.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    private var tagChips: some View {
        TagFlowLayout(spacing: 8) {
            Button {
                newTagName = ""
                showAddTag = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(Color.accentColor.opacity(0.22), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New Tag")

            ForEach(availableTags, id: \.self) { tag in
                let state = tagState(tag)
                Button { toggleTag(tag) } label: {
                    Text("#" + tag)
                        .font(.system(size: 15, weight: .medium))
                        .strikethrough(state == .excluded)
                        .foregroundStyle(state == .included ? Color.white : (state == .excluded ? Color.accentColor : Color.primary))
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background {
                            switch state {
                            case .included: Capsule().pixelFill(Color.accentColor)
                            case .excluded: Capsule().pixelStrokeBorder(Color.accentColor, lineWidth: 1.5)
                            case .unselected: Capsule().pixelFill(Color(.tertiarySystemFill))
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }

    private enum TagState { case unselected, included, excluded }

    private func tagState(_ tag: String) -> TagState {
        if (draft.includedTags ?? []).contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { return .included }
        if (draft.excludedTags ?? []).contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { return .excluded }
        return .unselected
    }

    /// Android cycle: unselected → included → excluded → unselected.
    private func toggleTag(_ tag: String) {
        let state = tagState(tag)
        var included = (draft.includedTags ?? []).filter { $0.caseInsensitiveCompare(tag) != .orderedSame }
        var excluded = (draft.excludedTags ?? []).filter { $0.caseInsensitiveCompare(tag) != .orderedSame }
        switch state {
        case .unselected: included.append(tag)
        case .included: excluded.append(tag)
        case .excluded: break
        }
        draft.includedTags = included
        draft.excludedTags = excluded
    }

    private func addTag() {
        var name = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix("#") { name.removeFirst() }
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        newTagName = ""
        guard !name.isEmpty else { return }
        if !availableTags.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            addedTags.append(name)
        }
        if tagState(name) == .unselected { toggleTag(name) }
    }

    // MARK: Date

    @ViewBuilder
    private var dateDetail: some View {
        switch draft.date ?? "Off" {
        case "Today":
            includePastDueToggle
        case "OnADate", "BeforeADate", "AfterADate":
            dateRow("From", key: \.dateFromEpochDay, active: true, onTap: nil)
            graphicalPicker(\.dateFromEpochDay)
        case "SpecifiedRange":
            dateRow("From", key: \.dateFromEpochDay, active: rangeEndpoint == .from) { rangeEndpoint = .from }
            if rangeEndpoint == .from { graphicalPicker(\.dateFromEpochDay) }
            dateRow("To", key: \.dateToEpochDay, active: rangeEndpoint == .to) { rangeEndpoint = .to }
            if rangeEndpoint == .to { graphicalPicker(\.dateToEpochDay) }
        case "RelativeRange":
            relativeRange
            includePastDueToggle
        default:
            EmptyView()
        }
    }

    private var includePastDueToggle: some View {
        Toggle("Include Past Due Reminders", isOn: Binding(
            get: { draft.includePastDue ?? false },
            set: { draft.includePastDue = $0 }
        ))
    }

    private func dateRow(_ title: LocalizedStringKey, key: WritableKeyPath<CustomSmartFilters, Int64?>,
                         active: Bool, onTap: (() -> Void)?) -> some View {
        let date = CustomSmartFilters.date(fromEpochDay: draft[keyPath: key])
        let label = HStack {
            Text(title).foregroundStyle(.primary)
            Spacer()
            Text(date, format: .dateTime.year().month(.defaultDigits).day())
                .foregroundStyle(onTap != nil && active ? Color.accentColor : Color.secondary)
        }
        return Group {
            if let onTap {
                Button(action: { withAnimation(.snappy) { onTap() } }) { label.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
            } else {
                label
            }
        }
    }

    private func graphicalPicker(_ key: WritableKeyPath<CustomSmartFilters, Int64?>) -> some View {
        DatePicker("", selection: Binding(
            get: { CustomSmartFilters.date(fromEpochDay: draft[keyPath: key]) },
            set: { draft[keyPath: key] = CustomSmartFilters.epochDay(for: $0) }
        ), displayedComponents: .date)
        .datePickerStyle(.graphical)
        .labelsHidden()
    }

    private var relativeSummary: Text {
        let direction = draft.relativeDirection == "InThePast" ? Text("In the Past") : Text("In the Next")
        let amount = draft.relativeAmount ?? 1
        let unit = Text(LocalizedStringKey(RelativeUnit(rawValue: draft.relativeUnit ?? "Day")?.labelKey ?? "Filters.Day"))
        return amount > 1 ? Text("\(direction) \(amount) \(unit)") : Text("\(direction) \(unit)")
    }

    @ViewBuilder
    private var relativeRange: some View {
        HStack {
            Text("From")
            Spacer()
            relativeSummary.foregroundStyle(.secondary)
        }
        HStack(spacing: 0) {
            Picker("Direction", selection: stringBinding(\.relativeDirection, fallback: "InTheNext")) {
                Text("In the Next").tag("InTheNext")
                Text("In the Past").tag("InThePast")
            }
            .frame(maxWidth: .infinity)
            Picker("Amount", selection: Binding(
                get: { draft.relativeAmount ?? 1 },
                set: { draft.relativeAmount = $0 }
            )) {
                ForEach(1...99, id: \.self) { Text("\($0)").tag($0) }
            }
            .frame(width: 70)
            Picker("Unit", selection: stringBinding(\.relativeUnit, fallback: "Day")) {
                ForEach(RelativeUnit.allCases, id: \.rawValue) { unit in
                    Text(LocalizedStringKey(unit.labelKey)).tag(unit.rawValue)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .pickerStyle(.wheel)
        .labelsHidden()
        .frame(height: 170)
    }

    private enum RelativeUnit: String, CaseIterable {
        case Hour, Day, Week, Month, Year
        var labelKey: String { self == .Day ? "Filters.Day" : rawValue }
    }

    // MARK: Location

    private static let locationPresets: [ReminderLocationPreset] = [.current, .home, .gettingIn, .gettingOut, .custom]

    private static func locationSymbol(_ preset: ReminderLocationPreset) -> String {
        switch preset {
        case .current: "location.fill"
        case .home: "house.fill"
        case .gettingIn, .gettingOut: "car.fill"
        default: "ellipsis"
        }
    }

    @ViewBuilder
    private var locationDetail: some View {
        let selected = ReminderLocationPreset(rawValue: draft.locationPreset ?? "none") ?? .none
        HStack(alignment: .top, spacing: 0) {
            ForEach(Self.locationPresets, id: \.self) { preset in
                let isOn = preset == selected
                Button {
                    draft.locationPreset = preset.rawValue
                    draft.locationName = preset == .custom ? "" : preset.title
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: Self.locationSymbol(preset))
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(isOn ? Color.white : Color.primary)
                            .frame(width: 50, height: 50)
                            .background(isOn ? Color.accentColor : Color(.tertiarySystemFill), in: Circle())
                        Text(preset.title)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
        if selected == .custom {
            TextField("Enter location name or address", text: stringBinding(\.locationName, fallback: ""))
        } else if selected != .none {
            let name = (draft.locationName ?? "").isEmpty ? selected.title : (draft.locationName ?? "")
            HStack {
                Text("\(Text("Arriving")): \(name)").foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "info.circle").foregroundStyle(Color.accentColor)
            }
        }
    }

    // MARK: Lists

    private var listsSummaryRow: some View {
        let selected = store.reminderLists.filter { (draft.selectedListIds ?? []).contains($0.id) }
        let lead = selected.first
        return Button { showSelectList = true } label: {
            HStack(spacing: 12) {
                ListIconCircle(color: lead?.color ?? Color(argb: 0xFFFF9500), systemImage: lead?.icon ?? "list.bullet")
                Spacer()
                Group {
                    if selected.isEmpty { Text("None") } else { Text(selected.map(\.name).joined(separator: ", ")) }
                }
                .foregroundStyle(.secondary)
                .lineLimit(1)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func stringBinding(_ key: WritableKeyPath<CustomSmartFilters, String?>, fallback: String) -> Binding<String> {
        Binding(get: { draft[keyPath: key] ?? fallback }, set: { draft[keyPath: key] = $0 })
    }
}

// MARK: - Filter kinds

private enum FilterKind: CaseIterable, Identifiable {
    case tags, date, time, location, flag, priority, lists

    var id: Self { self }

    struct Option {
        let raw: String
        let label: LocalizedStringKey
    }

    var title: LocalizedStringKey {
        switch self {
        case .tags: "Tags"
        case .date: "Date"
        case .time: "Time"
        case .location: "Location"
        case .flag: "Star"
        case .priority: "Priority"
        case .lists: "Lists"
        }
    }

    var symbol: String {
        switch self {
        case .tags: "number"
        case .date: "calendar"
        case .time: "clock.fill"
        case .location: "location.fill"
        case .flag: "star.fill"
        case .priority: "exclamationmark"
        case .lists: "list.bullet"
        }
    }

    /// Android icon colours (light variants).
    var color: Color {
        switch self {
        case .tags: Color(argb: 0xFF6E7BF2)
        case .date, .priority: Color(argb: 0xFFFF3B30)
        case .time, .location: Color(argb: 0xFF007AFF)
        case .flag: Color(argb: 0xFFFF9500)
        case .lists: Color(argb: 0xFF32ADE6)
        }
    }

    func isEnabled(in f: CustomSmartFilters) -> Bool {
        let value: String?
        switch self {
        case .tags: value = f.tags
        case .date: value = f.date
        case .time: value = f.time
        case .location: value = f.location
        case .flag: value = f.flag
        case .priority: value = f.priority
        case .lists: value = f.lists
        }
        return (value ?? "Off") != "Off"
    }

    /// Menu options in Android order; each inner array is separated by a divider.
    var optionGroups: [[Option]] {
        let off = Option(raw: "Off", label: "Off")
        switch self {
        case .tags:
            return [[off],
                    [Option(raw: "AnyTag", label: "Any Tag"),
                     Option(raw: "AnySelectedTags", label: "Any Selected Tags"),
                     Option(raw: "AllSelectedTags", label: "All Selected Tags")],
                    [Option(raw: "NoTags", label: "No Tags")]]
        case .date:
            return [[off],
                    [Option(raw: "Any", label: "Any"),
                     Option(raw: "Today", label: "Today"),
                     Option(raw: "OnADate", label: "On a Date"),
                     Option(raw: "BeforeADate", label: "Before a Date"),
                     Option(raw: "AfterADate", label: "After a Date"),
                     Option(raw: "SpecifiedRange", label: "Specified Range"),
                     Option(raw: "RelativeRange", label: "Relative Range"),
                     Option(raw: "NoDate", label: "No Date")]]
        case .time:
            return [[off],
                    [Option(raw: "Any", label: "Any"),
                     Option(raw: "Morning", label: "Morning"),
                     Option(raw: "Afternoon", label: "Afternoon"),
                     Option(raw: "Evening", label: "Evening"),
                     Option(raw: "Night", label: "Night"),
                     Option(raw: "NoTime", label: "No Time")]]
        case .location:
            return [[off],
                    [Option(raw: "Specific", label: "Specific"),
                     Option(raw: "NoLocation", label: "No Location")]]
        case .flag:
            return [[off],
                    [Option(raw: "Flagged", label: "Starred"),
                     Option(raw: "NotFlagged", label: "Not Starred")]]
        case .priority:
            return [[off],
                    [Option(raw: "Any", label: "Any"),
                     Option(raw: "Low", label: "Low"),
                     Option(raw: "Medium", label: "Medium"),
                     Option(raw: "High", label: "High")],
                    [Option(raw: "NoPriority", label: "No Priority")]]
        case .lists:
            return [[off],
                    [Option(raw: "Include", label: "Filters.Include"),
                     Option(raw: "Exclude", label: "Exclude")]]
        }
    }
}

// MARK: - Select List

/// Android `SelectListFilterSheet`: a banner naming the chosen lists, then every list with a checkmark.
private struct SelectListFilterView: View {
    @Binding var draft: CustomSmartFilters
    @EnvironmentObject private var store: ReminderStore

    private var selectedIds: [String] { draft.selectedListIds ?? [] }

    var body: some View {
        let names = store.reminderLists.filter { selectedIds.contains($0.id) }.map(\.name).joined(separator: ", ")
        List {
            if !names.isEmpty {
                Section {
                    Text(draft.lists == "Exclude"
                         ? "Exclude reminders from “\(names)”"
                         : "Include reminders from “\(names)”")
                        .foregroundStyle(.secondary)
                }.pixelFormSection()
            }
            Section {
                ForEach(store.reminderLists) { list in
                    Button {
                        var ids = selectedIds
                        if let index = ids.firstIndex(of: list.id) { ids.remove(at: index) } else { ids.append(list.id) }
                        draft.selectedListIds = ids
                    } label: {
                        HStack(spacing: 12) {
                            ListIconCircle(color: list.color, systemImage: list.icon)
                            Text(list.name).foregroundStyle(.primary)
                            Spacer()
                            if selectedIds.contains(list.id) {
                                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }.pixelFormSection()
        }
        .navigationTitle("Select List")
        .menusPixelPage(title: "Select List")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Epoch-day helpers

extension CustomSmartFilters {
    /// Android stores dates as local epoch days (days since 1970-01-01 of the calendar date).
    static func epochDay(for date: Date) -> Int64 {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return Int64(floor((utc.date(from: components) ?? date).timeIntervalSince1970 / 86_400))
    }

    static func date(fromEpochDay day: Int64?) -> Date {
        guard let day else { return Calendar.current.startOfDay(for: Date()) }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = Date(timeIntervalSince1970: Double(day) * 86_400)
        return Calendar.current.date(from: utc.dateComponents([.year, .month, .day], from: date)) ?? Date()
    }

    /// Fills the optional fields with Android's defaults so "no change" compares equal.
    func normalizedForEditing() -> CustomSmartFilters {
        var f = self
        let today = Self.epochDay(for: Date())
        f.matchMode = f.matchMode ?? "All"
        f.tags = f.tags ?? "Off"
        f.includedTags = f.includedTags ?? []
        f.excludedTags = f.excludedTags ?? []
        f.date = f.date ?? "Off"
        f.includePastDue = f.includePastDue ?? false
        f.dateFromEpochDay = f.dateFromEpochDay ?? today
        f.dateToEpochDay = f.dateToEpochDay ?? today
        f.relativeDirection = f.relativeDirection ?? "InTheNext"
        f.relativeAmount = f.relativeAmount ?? 1
        f.relativeUnit = f.relativeUnit ?? "Day"
        f.time = f.time ?? "Off"
        f.location = f.location ?? "Off"
        f.locationPreset = f.locationPreset ?? "none"
        f.locationName = f.locationName ?? ""
        f.flag = f.flag ?? "Off"
        f.priority = f.priority ?? "Off"
        f.lists = f.lists ?? "Off"
        f.selectedListIds = f.selectedListIds ?? []
        return f
    }
}
