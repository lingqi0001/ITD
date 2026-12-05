import Combine
import StoreKit
import SwiftUI

private struct CloudServiceAccessError: LocalizedError {
    let availability: CloudServiceAvailability
    var errorDescription: String? { availability.message }
}

/// App Store account region only: never infer it from language, device locale, or IP,
/// and never persist storefront information with the app's account profile.
@MainActor
final class CloudServiceRegion: ObservableObject {
    static let shared = CloudServiceRegion()
    @Published private(set) var availability: CloudServiceAvailability = .checking
    @Published private(set) var lastCountryCode: String?
    @Published private(set) var lastStorefrontID: String?
    @Published private(set) var checkedAt: Date?
    @Published private(set) var checkSource = "—"
    static let policyVersion = "2"
    var isAvailable: Bool { availability == .available }
    private var lookupRevision = 0
    private var storefrontUpdates: Task<Void, Never>?

    private init() {
        storefrontUpdates = Task { [weak self] in
            for await storefront in Storefront.updates {
                guard !Task.isCancelled, let self else { return }
                self.lookupRevision += 1
                self.apply(storefront, source: "Storefront.updates")
            }
        }
        Task { [weak self] in await self?.refresh() }
    }

    func refresh(showChecking: Bool = true) async {
        lookupRevision += 1
        let revision = lookupRevision
        if showChecking || availability == .checking || availability == .unknown {
            availability = .checking
        }
        let storefront = await Storefront.current
        // An update or a newer lookup wins over an older suspended request.
        guard revision == lookupRevision else { return }
        apply(storefront, source: "Storefront.current")
    }

    private func apply(_ storefront: Storefront?, source: String) {
        // Diagnostic data stays in memory and is never attached to a user profile.
        lastCountryCode = storefront?.countryCode
        lastStorefrontID = storefront?.id
        checkedAt = Date()
        checkSource = source
        let next = CloudServiceAvailability.storefront(storefront?.countryCode)
        if next != availability { availability = next }
    }

    var diagnosticSummary: String {
        """
        Cloud service region policy: \(Self.policyVersion)
        Availability: \(availability)
        Storefront country: \(lastCountryCode ?? "nil")
        Storefront ID: \(lastStorefrontID ?? "nil")
        Source: \(checkSource)
        Checked at: \(checkedAt?.ISO8601Format() ?? "—")
        App version: \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
        App build: \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—")
        """
    }

    func requireAvailable() throws {
        guard availability == .available else {
            throw CloudServiceAccessError(availability: availability)
        }
    }
}

/// Lives inside the same Form row as the account UI; primary text follows both themes.
struct CloudServiceAvailabilityMessage: View {
    @ObservedObject private var region = CloudServiceRegion.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(region.availability.message)
                .font(.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            if region.availability == .checking {
                ProgressView()
            } else if region.availability == .unknown {
                Button("Try Again") { Task { await CloudServiceRegion.shared.refresh() } }
            }
        }
        .padding(.vertical, 4)
    }
}
