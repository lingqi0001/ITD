import SwiftUI

/// Apple-style "Custom" repeat page. Edits are written to the binding live (preset = .custom).
struct CustomRepeatView: View {
    @Binding var rule: ReminderRepeatRule?
    let startDate: Date

    @State private var work = ReminderRepeatRule()
    @State private var loaded = false
    @State private var showIntervalPicker = false

    init(rule: Binding<ReminderRepeatRule?>, startDate: Date = Date()) {
        self._rule = rule
        self.startDate = startDate
    }

    var body: some View {
        AppForm {
            Section {
                Picker("Frequency", selection: $work.frequency) {
                    ForEach(CustomRepeatFrequency.allCases) { f in
                        Text(f.title).tag(f)
                    }
                }
                .pickerStyle(.menu)

                Button {
                    withAnimation { showIntervalPicker.toggle() }
                } label: {
                    LabeledContent {
                        Text(intervalText)
                            .foregroundStyle(showIntervalPicker ? Color.accentColor : Color.secondary)
                    } label: {
                        Text("Every")
                            .foregroundStyle(Color.primary)
                    }
                    .contentShape(Rectangle())
                }

                if showIntervalPicker {
                    HStack(spacing: 0) {
                        Picker("Every", selection: $work.interval) {
                            ForEach(intervalRange, id: \.self) { n in
                                Text(String(n)).tag(n)
                            }
                        }
                        .pickerStyle(.wheel)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                        .clipped()
                        .contentShape(Rectangle())

                        Text(unit(for: work.interval))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } footer: {
                Text(RepeatEngine.summary(output(work)))
            }.pixelFormSection()

            switch work.frequency {
            case .weekly:
                weeklySection
            case .monthly:
                monthlySection
            case .yearly:
                yearlySection
            case .hourly, .daily:
                EmptyView()
            }
        }
        .navigationTitle("Custom")
        .menusPixelPage(title: "Custom")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .onChange(of: work) { _, newValue in
            guard loaded else { return }
            rule = output(newValue)
        }
    }

    // MARK: - Sections

    private var weeklySection: some View {
        Section {
            // Calendar.weekdaySymbols starts on Sunday (index 0); ISO numbering is 1 = Mon ... 7 = Sun.
            ForEach(0..<7, id: \.self) { index in
                let iso = index == 0 ? 7 : index
                Button {
                    toggle(iso, in: \.weekdays)
                } label: {
                    HStack {
                        Text(Calendar.current.weekdaySymbols[index])
                            .foregroundStyle(Color.primary)
                        Spacer()
                        if work.weekdays.contains(iso) {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .contentShape(Rectangle())
                }
            }
        }.pixelFormSection()
    }

    private var monthlySection: some View {
        Section {
            Picker("Pattern", selection: $work.patternMode) {
                Text("Each").tag(RepeatPatternMode.each)
                Text("On the…").tag(RepeatPatternMode.onThe)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if work.patternMode == .each {
                monthDayGrid
            } else {
                ordinalPickers
            }
        }.pixelFormSection()
    }

    private var yearlySection: some View {
        Group {
            Section {
                monthGrid
            }.pixelFormSection()
            Section {
                Toggle("Days of Week", isOn: daysOfWeekBinding)
                if work.patternMode == .onThe {
                    ordinalPickers
                }
            }.pixelFormSection()
        }
    }

    // MARK: - Pieces

    private var monthDayGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 8) {
            ForEach(1...31, id: \.self) { day in
                let selected = work.monthDays.contains(day)
                Button {
                    toggle(day, in: \.monthDays)
                } label: {
                    Text(String(day))
                        .font(.body)
                        .frame(width: 38, height: 38)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background(Circle().fill(selected ? Color.accentColor : Color.clear))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }

    private var monthGrid: some View {
        let symbols = Calendar.current.shortMonthSymbols
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 8) {
            ForEach(0..<12, id: \.self) { month in
                let selected = work.yearMonths.contains(month)
                Button {
                    toggle(month, in: \.yearMonths)
                } label: {
                    Text(month < symbols.count ? symbols[month] : String(month + 1))
                        .font(.body)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .pixelFill(selected ? Color.accentColor : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }

    private var ordinalPickers: some View {
        HStack(spacing: 0) {
            Picker("Ordinal", selection: $work.ordinal) {
                ForEach(RepeatOrdinal.allCases) { o in
                    Text(o.title).tag(o)
                }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .clipped()
            .contentShape(Rectangle())

            Picker("Day", selection: $work.weekdayOption) {
                ForEach(RepeatWeekdayOption.allCases) { w in
                    Text(w.title).tag(w)
                }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .clipped()
            .contentShape(Rectangle())
        }
    }

    private var daysOfWeekBinding: Binding<Bool> {
        Binding(
            get: { work.patternMode == .onThe },
            set: { on in withAnimation { work.patternMode = on ? .onThe : .each } }
        )
    }

    // MARK: - Helpers

    private var intervalRange: [Int] { Array(1...max(99, work.interval)) }

    private var intervalText: String {
        "\(work.interval) \(unit(for: work.interval))"
    }

    private func unit(for n: Int) -> String {
        let one = n == 1
        switch work.frequency {
        case .hourly: return one ? String(localized: "hour") : String(localized: "hours")
        case .daily: return one ? String(localized: "day") : String(localized: "days")
        case .weekly: return one ? String(localized: "week") : String(localized: "weeks")
        case .monthly: return one ? String(localized: "month") : String(localized: "months")
        case .yearly: return one ? String(localized: "year") : String(localized: "years")
        }
    }

    /// Toggles a value in one of the rule's sets, never leaving the set empty (Apple behaviour).
    private func toggle(_ value: Int, in keyPath: WritableKeyPath<ReminderRepeatRule, Set<Int>>) {
        var set = work[keyPath: keyPath]
        if set.contains(value) {
            guard set.count > 1 else { return }
            set.remove(value)
        } else {
            set.insert(value)
        }
        work[keyPath: keyPath] = set
    }

    private func load() {
        guard !loaded else { return }
        var w = rule ?? ReminderRepeatRule()
        if w.preset != .custom {
            // Seed the custom page from the current preset.
            switch w.preset {
            case .hourly: w.frequency = .hourly; w.interval = 1
            case .never, .daily, .custom: w.frequency = .daily; w.interval = 1
            case .weekdays: w.frequency = .weekly; w.interval = 1; w.weekdays = [1, 2, 3, 4, 5]
            case .weekends: w.frequency = .weekly; w.interval = 1; w.weekdays = [6, 7]
            case .weekly: w.frequency = .weekly; w.interval = 1
            case .biweekly: w.frequency = .weekly; w.interval = 2
            case .monthly: w.frequency = .monthly; w.interval = 1
            case .every3Months: w.frequency = .monthly; w.interval = 3
            case .every6Months: w.frequency = .monthly; w.interval = 6
            case .yearly: w.frequency = .yearly; w.interval = 1
            }
            w.patternMode = .each
            w.preset = .custom
        }
        let cal = Calendar.current
        let weekday = cal.component(.weekday, from: startDate) // 1 = Sunday ... 7 = Saturday
        let isoWeekday = weekday == 1 ? 7 : weekday - 1
        let day = cal.component(.day, from: startDate)
        let month = cal.component(.month, from: startDate) - 1
        if w.weekdays.isEmpty { w.weekdays = [isoWeekday] }
        if w.monthDays.isEmpty { w.monthDays = [min(max(day, 1), 31)] }
        if w.yearMonths.isEmpty { w.yearMonths = [min(max(month, 0), 11)] }
        if w.yearDays.isEmpty { w.yearDays = [min(max(day, 1), 31)] }
        w.interval = max(1, w.interval)
        work = w
        rule = output(w)
        loaded = true
    }

    /// Strips fields that do not apply to the chosen frequency (same as Android onConfirm).
    private func output(_ w: ReminderRepeatRule) -> ReminderRepeatRule {
        var r = w
        r.preset = .custom
        r.interval = max(1, w.interval)
        let monthlyOrYearly = w.frequency == .monthly || w.frequency == .yearly
        r.patternMode = monthlyOrYearly ? w.patternMode : .each
        r.weekdays = w.frequency == .weekly ? w.weekdays : []
        r.monthDays = (w.frequency == .monthly && w.patternMode == .each) ? w.monthDays : []
        r.yearMonths = w.frequency == .yearly ? w.yearMonths : []
        r.yearDays = (w.frequency == .yearly && w.patternMode == .each) ? w.yearDays : []
        return r
    }
}

#Preview {
    NavigationStack {
        CustomRepeatView(rule: .constant(nil))
    }
}
