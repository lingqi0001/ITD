import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Settings › Diagnostics › Start Performance Recording: records frame pacing, main-thread stalls, which views
/// recompute, tab switches and glass-bar gestures for a minute, so a tester can share the log without a debugger.
struct PerfRecordingButton: View {
    static let seconds: TimeInterval = 60
    @State private var until: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = until.map { max(Int($0.timeIntervalSince(context.date).rounded(.up)), 0) } ?? 0
            Button {
                DiagLog.shared.startPerfRecording(seconds: Self.seconds)
                until = Date().addingTimeInterval(Self.seconds)
            } label: {
                LabeledContent {
                    if left > 0 { Text(verbatim: "\(left) s").monospacedDigit() }
                } label: {
                    if left > 0 { Text("Recording…") } else { Text("Start Performance Recording") }
                }
            }
            .disabled(left > 0)
        }
    }
}

extension DiagLog {
    @MainActor
    func startPerfRecording(seconds: TimeInterval) {
        startPerfProbe(seconds: seconds)
        let info = ProcessInfo.processInfo
        let platform: String
        if info.isMacCatalystApp { platform = "Mac Catalyst" }
        else if info.isiOSAppOnMac { platform = "iPad app on Mac" }
        else { platform = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
        let model = MacGlass.isMac ? ProcessStats.sysctlString("hw.model") : ProcessStats.sysctlString("hw.machine")
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene?.keyWindow
        let size = window?.bounds.size ?? .zero
        let traits = window?.traitCollection ?? UITraitCollection.current
        let defaults = UserDefaults.standard
        let lines = [
            "device: \(platform) · model \(model) · OS \(info.operatingSystemVersionString)",
            "hardware: \(info.activeProcessorCount)/\(info.processorCount) cores · RAM \(info.physicalMemory / 1_073_741_824) GB · app memory \(ProcessStats.footprintMB()) MB",
            "power: low power \(info.isLowPowerModeEnabled) · thermal \(ProcessStats.thermal())",
            "window: \(Int(size.width))×\(Int(size.height)) pt · scale \(scene?.screen.scale ?? 0)x · display max \(scene?.screen.maximumFramesPerSecond ?? 0) Hz · windows open \(UIApplication.shared.connectedScenes.count)",
            "look: \(traits.userInterfaceStyle == .dark ? "dark" : "light") · size class \(traits.horizontalSizeClass == .regular ? "regular" : "compact") · glass style \(defaults.string(forKey: MacGlass.storageKey) ?? MacGlass.liquid) · sidebar \(defaults.bool(forKey: "app.sidebarExpanded") ? "shown" : "hidden")",
            "accessibility: reduce transparency \(UIAccessibility.isReduceTransparencyEnabled) · reduce motion \(UIAccessibility.isReduceMotionEnabled) · increase contrast \(UIAccessibility.isDarkerSystemColorsEnabled)",
            "locale: \(Locale.preferredLanguages.prefix(3).joined(separator: ", "))",
            "legend: ▶︎ = action · frame N after … = each frame for 1 s after it · main busy = main thread working in that frame · LATE = frame took >1.5× its budget",
        ]
        lines.forEach { log($0) }
    }

    static var exportFileName: String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmm"
        return "diagnostics-\(f.string(from: Date()))"
    }
}

/// The whole diagnostic log as a plain-text file for `fileExporter` (the Mac shows its Save panel).
struct DiagTextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text: String

    init(text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

/// Settings › Diagnostics › Export Diagnostic Log: saves everything recorded as a .txt where the user picks.
struct DiagExportButton: View {
    @State private var document: DiagTextDocument?
    @State private var exporting = false
    @State private var empty = false

    var body: some View {
        Button {
            let text = DiagLog.shared.exportText()
            guard !text.isEmpty else { empty = true; return }
            document = DiagTextDocument(text: text)
            exporting = true
        } label: {
            Text("Export Diagnostic Log (.txt)")
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .plainText,
                      defaultFilename: DiagLog.exportFileName) { _ in document = nil }
        .alert("No log yet. Start a performance recording first.", isPresented: $empty) {
            Button("OK", role: .cancel) {}
        }
    }
}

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
