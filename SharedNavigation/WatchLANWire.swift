import CryptoKit
import Foundation

enum WatchLANWire {
    static let path = "/chrono-watch/v1"
    static let maxRequestSize = 8_192
    static let maximumAge: TimeInterval = 60

    struct Request: Codable {
        let id: UUID
        let sentAt: Date
        let action: WatchListRequest

        init(action: WatchListRequest) {
            id = UUID()
            sentAt = Date()
            self.action = action
        }
    }

    struct Reply: Codable {
        let id: UUID
        let accepted: Bool
        let snapshot: WatchListsSnapshot
    }

    enum Direction: String { case request, reply }

    static func seal<T: Encodable>(_ payload: T, key: SymmetricKey, direction: Direction) throws -> Data {
        let data = try JSONEncoder().encode(payload)
        let box = try AES.GCM.seal(data, using: key, authenticating: context(direction))
        guard let combined = box.combined else { throw URLError(.cannotParseResponse) }
        return combined
    }

    static func open<T: Decodable>(_ type: T.Type, data: Data, key: SymmetricKey, direction: Direction) throws -> T {
        let box = try AES.GCM.SealedBox(combined: data)
        let body = try AES.GCM.open(box, using: key, authenticating: context(direction))
        return try JSONDecoder().decode(type, from: body)
    }

    private static func context(_ direction: Direction) -> Data {
        Data("chrono-watch-lan/v1/\(direction.rawValue)".utf8)
    }

    static func isLocalIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        guard parts.count == 4, octets.count == 4,
              zip(parts, octets).allSatisfy({ $0.0 == String($0.1) }) else { return false }
        return octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168) || (octets[0] == 169 && octets[1] == 254)
    }
}
