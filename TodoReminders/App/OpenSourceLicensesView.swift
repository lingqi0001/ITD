import SwiftUI

struct OpenSourceLicensesView: View {
    var body: some View {
        List {
            Text("No third-party Swift packages are configured in this iOS project.")
                .foregroundStyle(.secondary)
        }
        .navigationTitle("Open Source Licenses")
        .menusPixelPage(title: "Open Source Licenses")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }
}
