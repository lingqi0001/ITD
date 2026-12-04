import SwiftUI

/// Colors of the Chrono app icon: clay background, cream mark.
enum ChronoBrand {
    static let clay = Color(argb: 0xFFD07252)
    static let cream = Color(argb: 0xFFF5F1E3)
}

/// Full-width primary action in the app-icon colors (Continue, Get Started, Connect).
struct ChronoPrimaryButton: View {
    let title: LocalizedStringKey
    var busy = false
    let action: () -> Void

    init(_ title: LocalizedStringKey, busy: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.busy = busy
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title).opacity(busy ? 0 : 1)
                if busy { ProgressView().tint(ChronoBrand.cream) }
            }
            .font(.headline)
            .foregroundStyle(ChronoBrand.cream)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .modifier(ChronoProminentButtonStyle())
    }
}

/// Liquid Glass prominent capsule tinted with the brand clay; bordered prominent before iOS 26.
struct ChronoProminentButtonStyle: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.buttonStyle(.glassProminent).buttonBorderShape(.capsule).controlSize(.large).tint(ChronoBrand.clay)
        } else {
            content.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).tint(ChronoBrand.clay)
        }
        #else
        content.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large).tint(ChronoBrand.clay)
        #endif
    }
}

/// Secondary full-width action next to a ChronoPrimaryButton (e.g. "Not Now").
struct ChronoSecondaryButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .modifier(ChronoSecondaryButtonStyle())
    }
}

struct ChronoSecondaryButtonStyle: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large).tint(Color.primary)
        } else {
            content.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large).tint(Color.primary)
        }
        #else
        content.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large).tint(Color.primary)
        #endif
    }
}
