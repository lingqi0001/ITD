import Foundation
import Security
import CryptoKit

struct PocketBaseSession: Codable, Equatable {
    var userId: String
    var email: String
    var server: String
    var token: String
    var expiresAt: Date?

    var accountKey: String { server.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased() + "|" + (userId.isEmpty ? email : userId).lowercased() }
}

struct PocketBaseRecord: Decodable {
    var id: String
    var snapshot: String?
    var token: String?
    var payload: BackupJSON?
    var owner: String?
    var owner_email: String?
    var participants: [ShareParticipant]?
    var participant_emails: [String]?
    var access_mode: String?
    var used: Bool?
    var used_by_email: String?
    var shared_list: String?
    var template_id: String?
    var title: String?
    var icon: String?
    var color_argb: Int?
    var list_type: String?
    var include_date_time: Bool?
    var include_tags: Bool?
    var include_locations: Bool?
}

struct PocketBasePage: Decodable {
    var items: [PocketBaseRecord]
    var page: Int = 1
    var perPage: Int = 100
    var totalItems: Int = 0
    var totalPages: Int = 1
}

struct PocketBaseAuth: Decodable {
    var token: String
    var record: AuthRecord
    struct AuthRecord: Decodable { var id: String; var email: String? }
}

enum PocketBaseError: LocalizedError {
    case invalidServer, http(Int, String), invalidResponse, expiredSession
    var errorDescription: String? {
        switch self {
        case .invalidServer: return "Enter a valid PocketBase server URL."
        case .http(let code, let body): return "PocketBase HTTP \(code): \(body)"
        case .invalidResponse: return "PocketBase returned an invalid response."
        case .expiredSession: return "Sign in again to continue."
        }
    }
}

enum KeychainSessionStore {
    private static let service = "com.todo.reminders.pocketbase"

    static func load() -> PocketBaseSession? {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "session",
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let session = try? BackupJSONCodec.decoder().decode(PocketBaseSession.self, from: data) else { return nil }
        return session
    }

    @discardableResult
    static func save(_ session: PocketBaseSession) -> Bool {
        guard let data = try? JSONEncoder().encode(session) else { return false }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "session"]
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemDelete(query as CFDictionary)
        return SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) == errSecSuccess
    }

    static func clear() { SecItemDelete([kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service, kSecAttrAccount as String: "session"] as CFDictionary) }
}

/// URLSession transport for the Android PocketBase REST protocol. Authentication is retried once after refresh.
actor PocketBaseClient {
    let session: URLSession
    private var active: PocketBaseSession

    init(_ session: PocketBaseSession) {
        active = session
        self.session = URLSession(configuration: .ephemeral)
    }

    func update(_ session: PocketBaseSession) { active = session }

    static func normalizeServer(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"), let host = url.host, !host.isEmpty,
              url.user == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/" else { throw PocketBaseError.invalidServer }
        return trimmed
    }

    func signIn(server: String, email: String, password: String) async throws -> PocketBaseSession {
        let normalized = try Self.normalizeServer(server)
        let body: BackupJSON = .object(["identity": .string(email.trimmingCharacters(in: .whitespaces)),
                                       "password": .string(password)])
        let response = try await request(.POST, path: "/api/collections/users/auth-with-password", body: body,
                                         token: nil, server: normalized)
        let auth = try decodeAuth(response, server: normalized, email: email)
        active = auth
        return auth
    }

    func refresh() async throws -> PocketBaseSession {
        let response = try await raw(.POST, path: "/api/collections/users/auth-refresh", body: nil,
                                     token: active.token, server: active.server)
        active = try decodeAuth(response, server: active.server, email: active.email)
        return active
    }

    func list(_ collection: String, filter: String? = nil) async throws -> [PocketBaseRecord] {
        var items: [PocketBaseRecord] = []
        var page = 1
        while true {
            var query = "perPage=100&page=\(page)"
            if let filter { query += "&filter=" + filter.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)! }
            let response = try await authorized(.GET, path: "/api/collections/\(collection)/records?\(query)", body: nil)
            let decoded = try JSONDecoder().decode(PocketBasePage.self, from: response)
            items.append(contentsOf: decoded.items)
            if page >= max(decoded.totalPages, 1) { return items }
            page += 1
        }
    }

    func create(_ collection: String, _ body: BackupJSON) async throws -> PocketBaseRecord {
        let data = try await authorized(.POST, path: "/api/collections/\(collection)/records", body: body)
        return try JSONDecoder().decode(PocketBaseRecord.self, from: data)
    }

    func update(_ collection: String, id: String, _ body: BackupJSON) async throws -> PocketBaseRecord {
        let data = try await authorized(.PATCH, path: "/api/collections/\(collection)/records/\(id)", body: body)
        return try JSONDecoder().decode(PocketBaseRecord.self, from: data)
    }

    func remove(_ collection: String, id: String) async throws {
        _ = try await authorized(.DELETE, path: "/api/collections/\(collection)/records/\(id)", body: nil)
    }

    private func authorized(_ method: HTTPMethod, path: String, body: BackupJSON?) async throws -> Data {
        if Self.expiresSoon(active.token) || active.userId.isEmpty { active = try await refresh() }
        do { return try await raw(method, path: path, body: body, token: active.token, server: active.server) }
        catch PocketBaseError.http(401, _) { active = try await refresh(); return try await raw(method, path: path, body: body, token: active.token, server: active.server) }
        catch PocketBaseError.http(403, _) { active = try await refresh(); return try await raw(method, path: path, body: body, token: active.token, server: active.server) }
    }

    private func request(_ method: HTTPMethod, path: String, body: BackupJSON?, token: String?, server: String) async throws -> Data {
        try await raw(method, path: path, body: body, token: token, server: server)
    }

    private func raw(_ method: HTTPMethod, path: String, body: BackupJSON?, token: String?, server: String) async throws -> Data {
        guard let url = URL(string: server + path) else { throw PocketBaseError.invalidServer }
        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        request.timeoutInterval = 20
        request.httpShouldHandleCookies = false
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body { request.httpBody = try JSONEncoder().encode(body); request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw PocketBaseError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let text = String(decoding: data, as: UTF8.self)
            if http.statusCode == 404 { throw PocketBaseError.http(404, text) }
            throw PocketBaseError.http(http.statusCode, text)
        }
        return data
    }

    private func decodeAuth(_ data: Data, server: String, email: String) throws -> PocketBaseSession {
        let auth = try JSONDecoder().decode(PocketBaseAuth.self, from: data)
        guard !auth.token.isEmpty, !auth.record.id.isEmpty else { throw PocketBaseError.invalidResponse }
        return PocketBaseSession(userId: auth.record.id, email: auth.record.email ?? email,
            server: server, token: auth.token, expiresAt: Self.expiration(auth.token))
    }

    private enum HTTPMethod: String { case GET, POST, PATCH, DELETE }

    static func expiration(_ token: String) -> Date? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = json["exp"] as? TimeInterval else { return nil }
        return Date(timeIntervalSince1970: exp)
    }

    static func expiresSoon(_ token: String) -> Bool {
        guard let date = expiration(token) else { return true }
        return date.timeIntervalSinceNow < 24 * 3600
    }
}
