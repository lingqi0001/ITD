import SwiftUI

struct CustomSmartListEditor: View {
    let listId: String?
    var initialTag: String? = nil
    var initialTags: [String] = []
    var anyTag = false
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var filters = CustomSmartFilters()
    @State private var included = ""
    @State private var excluded = ""
    @State private var loaded = false

    private func binding(_ key: WritableKeyPath<CustomSmartFilters, String?>, default fallback: String = "Off") -> Binding<String> {
        Binding(get: { filters[keyPath: key] ?? fallback }, set: { filters[keyPath: key] = $0 })
    }

    private func picker(_ title: LocalizedStringKey, key: WritableKeyPath<CustomSmartFilters, String?>, options: [(String, String)]) -> some View {
        Picker(title, selection: binding(key, default: options.first?.0 ?? "Off")) {
            ForEach(options.indices, id: \.self) { index in
                Text(LocalizedStringKey(options[index].1)).tag(options[index].0)
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("List Name", text: $name) }
                Section("Filters") {
                    picker("Match", key: \.matchMode, options: [("All", "All Filters"), ("Any", "Any Filter")])
                    picker("Tags", key: \.tags, options: [("Off", "Off"), ("AnyTag", "Any Tag"), ("AnySelectedTags", "Any Selected Tags"), ("AllSelectedTags", "All Selected Tags"), ("NoTags", "No Tags")])
                    if filters.tags == "AnySelectedTags" || filters.tags == "AllSelectedTags" {
                        TextField("Include tags, separated by commas", text: $included)
                        TextField("Exclude tags, separated by commas", text: $excluded)
                    }
                    picker("Date", key: \.date, options: [("Off", "Off"), ("Any", "Any Date"), ("Today", "Today"), ("OnADate", "On a Date"), ("BeforeADate", "Before a Date"), ("AfterADate", "After a Date"), ("SpecifiedRange", "Date Range"), ("RelativeRange", "Relative Range"), ("NoDate", "No Date")])
                    if ["OnADate", "BeforeADate", "AfterADate", "SpecifiedRange"].contains(filters.date ?? "") {
                        DatePicker("From", selection: epochBinding(\.dateFromEpochDay), displayedComponents: .date)
                    }
                    if filters.date == "SpecifiedRange" {
                        DatePicker("To", selection: epochBinding(\.dateToEpochDay), displayedComponents: .date)
                    }
                    if filters.date == "RelativeRange" {
                        picker("Direction", key: \.relativeDirection, options: [("InTheNext", "In the Next"), ("InThePast", "In the Past")])
                        Stepper(value: Binding(get: { filters.relativeAmount ?? 1 }, set: { filters.relativeAmount = $0 }), in: 1...99) {
                            Text("Amount: \(filters.relativeAmount ?? 1)")
                        }
                        picker("Unit", key: \.relativeUnit, options: [("Hour", "Hour"), ("Day", "Day"), ("Week", "Week"), ("Month", "Month"), ("Year", "Year")])
                    }
                    if filters.date == "Today" || (filters.date == "RelativeRange" && filters.relativeDirection != "InThePast") {
                        Toggle("Include Past Due", isOn: Binding(get: { filters.includePastDue ?? false }, set: { filters.includePastDue = $0 }))
                    }
                    picker("Time", key: \.time, options: [("Off", "Off"), ("Any", "Any Time"), ("Morning", "Morning"), ("Afternoon", "Afternoon"), ("Evening", "Evening"), ("Night", "Night"), ("NoTime", "No Time")])
                    picker("Location", key: \.location, options: [("Off", "Off"), ("Specific", "Location"), ("NoLocation", "No Location")])
                    if filters.location == "Specific" {
                        picker("Place", key: \.locationPreset, options: [("none", "Any Location"), ("current", "Current Location"), ("home", "My Home"), ("getting_in", "Getting in the Car"), ("getting_out", "Getting out of the Car"), ("custom", "Custom Location")])
                        if filters.locationPreset == "custom" {
                            TextField("Location Name", text: binding(\.locationName, default: ""))
                        }
                    }
                    picker("Flag", key: \.flag, options: [("Off", "Off"), ("Flagged", "Flagged"), ("NotFlagged", "Not Flagged")])
                    picker("Priority", key: \.priority, options: [("Off", "Off"), ("Any", "Any Priority"), ("Low", "Low"), ("Medium", "Medium"), ("High", "High"), ("NoPriority", "No Priority")])
                    picker("Lists", key: \.lists, options: [("Off", "Off"), ("Include", "Include"), ("Exclude", "Exclude")])
                    if filters.lists != nil && filters.lists != "Off" {
                        ForEach(store.reminderLists) { list in
                            Toggle(list.name, isOn: listBinding(list.id))
                        }
                    }
                }
            }
            .navigationTitle(listId == nil ? Text("New Smart List") : Text("Edit Smart List"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save() }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let listId, let list = store.list(id: listId) {
                    name = list.name
                    filters = list.smartFilters ?? CustomSmartFilters()
                    included = (filters.includedTags ?? []).joined(separator: ", ")
                    excluded = (filters.excludedTags ?? []).joined(separator: ", ")
                } else if anyTag {
                    name = String(localized: "All Tags")
                    filters.tags = "AnyTag"
                } else if !initialTags.isEmpty || initialTag != nil {
                    let tags = initialTags.isEmpty ? [initialTag].compactMap { $0 } : initialTags
                    name = tags.map { "#" + $0 }.joined(separator: ", ")
                    filters.tags = "AllSelectedTags"
                    included = tags.joined(separator: ", ")
                }
            }
        }
    }

    private func save() {
        func parse(_ text: String) -> [String] {
            text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        filters.includedTags = parse(included)
        filters.excludedTags = parse(excluded)
        let today = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let epochDay = Int64(floor((utc.date(from: today) ?? Date()).timeIntervalSince1970 / 86_400))
        if filters.dateFromEpochDay == nil { filters.dateFromEpochDay = epochDay }
        if filters.dateToEpochDay == nil { filters.dateToEpochDay = epochDay }
        store.saveSmartList(id: listId, name: name, filters: filters)
        dismiss()
    }

    private func listBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { (filters.selectedListIds ?? []).contains(id) }, set: { selected in
            var ids = filters.selectedListIds ?? []
            ids.removeAll { $0 == id }
            if selected { ids.append(id) }
            filters.selectedListIds = ids
        })
    }

    private func epochBinding(_ key: WritableKeyPath<CustomSmartFilters, Int64?>) -> Binding<Date> {
        Binding(get: {
            guard let day = filters[keyPath: key] else { return Date() }
            var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(secondsFromGMT: 0)!
            let date = Date(timeIntervalSince1970: Double(day) * 86_400)
            return Calendar.current.date(from: utc.dateComponents([.year, .month, .day], from: date)) ?? Date()
        }, set: { value in
            var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(secondsFromGMT: 0)!
            let components = Calendar.current.dateComponents([.year, .month, .day], from: value)
            filters[keyPath: key] = Int64(floor((utc.date(from: components) ?? value).timeIntervalSince1970 / 86_400))
        })
    }
}
