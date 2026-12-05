import SwiftUI
import UniformTypeIdentifiers

struct BackupToolsView: View {
    @EnvironmentObject private var service: TodoBackupService
    @Environment(\.dismiss) private var dismiss
    @State private var importedURL: URL?
    @State private var envelope: TodoBackupEnvelope?
    @State private var mode: ImportMode = .merge
    @State private var plan: ImportPlan?
    @State private var expectedRevision: UInt64 = 0
    @State private var errorText: String?
    @State private var exporting = false
    @State private var showImporter = false
    @State private var shareEnvelope: ShareEnvelope?

    var body: some View {
        NavigationStack {
            AppForm {
                Section {
                    Button {
                        exporting = true
                        do {
                            let data = try service.export(includeMedia: true)
                            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Todo-\(Int(Date().timeIntervalSince1970)).json")
                            try data.write(to: url, options: .atomic)
                            shareEnvelope = ShareEnvelope(url: url)
                        } catch { errorText = error.localizedDescription }
                        exporting = false
                    } label: { Label("Export Backup", systemImage: "square.and.arrow.up") }
                    .disabled(exporting)
                } header: {
                    Text("Export")
                } footer: {
                    Text("Create an Android-compatible todo-backup JSON file containing reminders, lists, templates, calendar events, countdowns, timer data and settings.")
                }.pixelFormSection()
                Section("Restore") {
                    Button {
                        showImporter = true
                    } label: { Label("Choose Backup File", systemImage: "doc.badge.plus") }
                    if let envelope {
                        LabeledContent("Source", value: envelope.sourceId)
                        LabeledContent("Exported", value: BackupJSONCodec.parseISO(envelope.exportedAt)?.formatted() ?? envelope.exportedAt)
                        Picker("Import Mode", selection: $mode) {
                            ForEach(ImportMode.allCases) { Text($0.title).tag($0) }
                        }
                        Button("Preview Import") {
                            expectedRevision = service.reminders.revision
                            plan = service.plan(envelope, mode: mode)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }.pixelFormSection()
                if let plan { preview(plan) }
            }
            .navigationTitle("Backup & Restore")
            .menusPixelPage(title: "Backup & Restore")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.appConfirmationButton() }
            .pixelHidesGlass() }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    importedURL = url
                    do {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        envelope = try TodoBackupCodec.decode(Data(contentsOf: url)).envelope
                        plan = nil; errorText = nil
                    } catch { errorText = error.localizedDescription }
                case .failure(let failure): errorText = failure.localizedDescription
                }
            }
            .alert("Import Error", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK") { errorText = nil }
            } message: { Text(errorText ?? "") }
            .activityShare(isPresented: Binding(get: { shareEnvelope != nil },
                                                set: { if !$0 { shareEnvelope = nil } })) {
                shareEnvelope.map { [$0.url] } ?? []
            }
        }
    }

    private func preview(_ plan: ImportPlan) -> some View {
        Section("Import Preview") {
            row("New Lists", plan.counts.newLists)
            row("New Reminders", plan.counts.newReminders)
            row("New Templates", plan.counts.newTemplates)
            row("New Countdowns", plan.counts.newCountdowns)
            row("Duplicates Skipped", plan.counts.duplicatesSkipped)
            row("Conflict Copies", plan.counts.conflictCopies)
            if plan.mode == .replace {
                Text("Replace removes current reminder, calendar, countdown and timer data. A rollback snapshot is retained if the write fails.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(plan.warnings, id: \.self) { Text(LocalizedStringKey($0)).font(.footnote).foregroundStyle(.orange) }
            Button("Apply Import", role: .destructive) {
                do { try service.commit(plan, expectedRevision: expectedRevision); self.plan = nil; envelope = nil }
                catch { errorText = error.localizedDescription }
            }
            .buttonStyle(.borderedProminent)
        }.pixelFormSection()
    }

    private func row(_ title: String, _ value: Int) -> some View { LabeledContent(title, value: String(value)) }
}

private struct ShareEnvelope: Identifiable {
    let id = UUID()
    let url: URL
}
