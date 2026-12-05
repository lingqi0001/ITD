import SwiftUI
import UIKit

/// Settings › Diagnostics › Add Widget Log: the crash-safe log written while the add-widget sheet opens and is
/// used (newest at the bottom), with copy, share and clear.
struct DiagLogView: View {
    @State private var text = ""
    @State private var copied = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Group {
                    if text.isEmpty {
                        Text("No log yet. Tap Add Widget on Reminders Home, then come back here.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text(verbatim: text)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                Color.clear.frame(height: 1).id("end")
            }
            .onAppear {
                text = DiagLog.shared.read()
                DispatchQueue.main.async { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
        .navigationTitle("Add Widget Log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            AppToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = text
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
                .accessibilityLabel(Text("Copy"))
                .disabled(text.isEmpty)
                if FileManager.default.fileExists(atPath: DiagLog.fileURL.path) {
                    AppMenuShareLink(item: DiagLog.fileURL) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel(Text("Share"))
                }
                Button(role: .destructive) {
                    DiagLog.shared.clear()
                    text = ""
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel(Text("Clear"))
            }
            .pixelHidesGlass()
        }
    }
}
