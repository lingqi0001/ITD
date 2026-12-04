import Combine
import StoreKit
import SwiftUI

enum CloudServiceAvailability: Equatable {
    case checking, available, mainlandChina, unknown

    static func storefront(_ countryCode: String?) -> Self {
        guard let countryCode, !countryCode.isEmpty else { return .unknown }
        return countryCode.uppercased() == "CHN" ? .mainlandChina : .available
    }

    var message: String {
        switch self {
        case .mainlandChina:
            return String(localized: "Accounts are used only for cloud sync. Due to applicable laws and regulations, this service is currently unavailable in mainland China. You can still use local network sync.")
        case .checking:
            return String(localized: "Checking service availability…")
        case .unknown:
            return String(localized: "Unable to verify your App Store region. You can still use local network sync.")
        case .available:
            return ""
        }
    }
}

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
    var isAvailable: Bool { availability == .available }
    private var lookupRevision = 0
    private var storefrontUpdates: Task<Void, Never>?

    private init() {
        storefrontUpdates = Task { [weak self] in
            for await storefront in Storefront.updates {
                guard !Task.isCancelled, let self else { return }
                self.lookupRevision += 1
                self.availability = .storefront(storefront.countryCode)
            }
        }
        Task { [weak self] in await self?.refresh() }
    }

    func refresh() async {
        lookupRevision += 1
        let revision = lookupRevision
        availability = .checking
        let storefront = await Storefront.current
        // An update or a newer lookup wins over an older suspended request.
        guard revision == lookupRevision else { return }
        availability = .storefront(storefront?.countryCode)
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
