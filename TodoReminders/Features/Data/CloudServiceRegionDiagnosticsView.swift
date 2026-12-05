import SwiftUI
import UIKit

/// Explicit diagnostics for StoreKit responses; no account identifiers are collected.
struct CloudServiceRegionDiagnosticsView: View {
    @ObservedObject private var region = CloudServiceRegion.shared

    var body: some View {
        AppForm {
            Section("Service Availability") {
                Text(region.isAvailable ? String(localized: "Cloud services are available.") : region.availability.message)
                    .foregroundStyle(.primary)
                LabeledContent("Region Policy Version", value: CloudServiceRegion.policyVersion)
                LabeledContent("Storefront Country", value: region.lastCountryCode ?? "—")
                LabeledContent("Storefront ID", value: region.lastStorefrontID ?? "—")
                LabeledContent("Checked At", value: region.checkedAt?.formatted(date: .abbreviated, time: .standard) ?? "—")
            }
            Section {
                Button("Check Again") { Task { await region.refresh() } }
                    .disabled(region.availability == .checking)
                Button("Copy Diagnostics") { UIPasteboard.general.string = region.diagnosticSummary }
            }
        }
        .navigationTitle("Service Availability")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }
}
