import SwiftUI

enum AppUtility: String, Identifiable {
    case settings, sync, timerSkin
    var id: String { rawValue }
}

private struct OpenAppUtilityKey: EnvironmentKey {
    static let defaultValue: (AppUtility) -> Void = { _ in }
}

extension EnvironmentValues {
    var openAppUtility: (AppUtility) -> Void {
        get { self[OpenAppUtilityKey.self] }
        set { self[OpenAppUtilityKey.self] = newValue }
    }
}

struct AppUtilityMenuItems: View {
    @Environment(\.openAppUtility) private var open
    var body: some View {
        Button { open(.timerSkin) } label: { Label("Timer Skin", systemImage: "paintpalette") }
        Button { open(.sync) } label: { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
        Button { open(.settings) } label: { Label("Settings", systemImage: "gearshape") }
    }
}

struct AppSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("app.appearance") private var appearance = "system"
    @AppStorage("app.language") private var appLanguage = "system"
    @AppStorage("navigation.calendar") private var showCalendar = true
    @AppStorage("navigation.countdown") private var showCountdown = true
    @AppStorage("navigation.quadrant") private var showQuadrant = true
    @AppStorage("navigation.timer") private var showTimer = true
    @AppStorage("navigation.courses") private var showCourses = false
    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                }
                Section {
                    Picker("Language", selection: $appLanguage) {
                        Text("System").tag("system")
                        Text("English").tag("en")
                        Text("Simplified Chinese").tag("zh")
                    }
                } header: {
                    Text("Language")
                } footer: {
                    Text("Changes apply immediately to system-localized controls.")
                }
                Section {
                    Toggle("Calendar", isOn: $showCalendar)
                    Toggle("Countdown", isOn: $showCountdown)
                    Toggle("Quadrant", isOn: $showQuadrant)
                    Toggle("Timer", isOn: $showTimer)
                    Toggle("Courses", isOn: $showCourses)
                } header: {
                    Text("Navigation")
                } footer: {
                    Text("Reminders always stays available in navigation.")
                }
                Section {
                    Text("Liquid Glass uses the system appearance on supported iOS versions.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
