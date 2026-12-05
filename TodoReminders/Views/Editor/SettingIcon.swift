import SwiftUI

/// Apple Settings / Reminders style icon: a white SF Symbol on a colored rounded square.
struct SettingIcon: View {
    let systemName: String
    let color: Color

    init(systemName: String, color: Color) {
        self.systemName = systemName
        self.color = color
    }

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 29, height: 29)
            .pixelAwareBackground(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }
}

#Preview {
    AppForm {
        Label { Text("Date") } icon: { SettingIcon(systemName: "calendar", color: .red) }
        Label { Text("Time") } icon: { SettingIcon(systemName: "clock.fill", color: .blue) }
        Label { Text("Star") } icon: { SettingIcon(systemName: "star.fill", color: .orange) }
    }
}
