import SwiftUI

/// Apple-style "Repeat" page: preset rows with a checkmark plus a "Custom" page.
struct RepeatPickerView: View {
    @Binding var rule: ReminderRepeatRule?
    let startDate: Date
    @Environment(\.dismiss) private var dismiss

    init(rule: Binding<ReminderRepeatRule?>, startDate: Date = Date()) {
        self._rule = rule
        self.startDate = startDate
    }

    private var current: RepeatPreset {
        guard let rule, rule.isActive else { return .never }
        return rule.preset
    }

    var body: some View {
        AppForm {
            Section {
                ForEach(RepeatPreset.allCases.filter { $0 != .custom }) { preset in
                    Button {
                        select(preset)
                    } label: {
                        HStack {
                            Text(preset.title)
                                .foregroundStyle(.primary)
                            Spacer()
                            if current == preset {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                }
            }.pixelFormSection()

            Section {
                NavigationLink {
                    CustomRepeatView(rule: $rule, startDate: startDate)
                } label: {
                    HStack {
                        Text("Custom")
                        Spacer()
                        if current == .custom {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
            } footer: {
                if current == .custom, let rule {
                    Text(RepeatEngine.summary(rule))
                }
            }.pixelFormSection()
        }
        .navigationTitle("Repeat")
        .menusPixelPage(title: "Repeat")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func select(_ preset: RepeatPreset) {
        if preset == .never {
            rule = nil
        } else {
            var next = ReminderRepeatRule()
            next.preset = preset
            if let old = rule {
                next.endType = old.endType
                next.endDateEpochDay = old.endDateEpochDay
            }
            rule = next
        }
        dismiss()
    }
}

#Preview {
    NavigationStack {
        RepeatPickerView(rule: .constant(nil))
    }
}
