import Foundation

enum CloudServiceAvailability: Equatable {
    case checking, available, mainlandChina, unknown

    static func storefront(_ countryCode: String?) -> Self {
        guard let countryCode else { return .unknown }
        let code = countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        // StoreKit documents alpha-3 codes. Also recognize CN defensively, but
        // never treat an empty, malformed, or unexpected short code as overseas.
        if code == "CHN" || code == "CN" { return .mainlandChina }
        guard code.utf8.count == 3, code.utf8.allSatisfy({ (65...90).contains($0) }) else { return .unknown }
        return .available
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
