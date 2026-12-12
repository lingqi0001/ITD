import Foundation
import Security
import CryptoKit

struct PocketBaseSession: Codable, Equatable {
    var userId: String
    var email: String
    var server: String
    var token: String
    var expiresAt: Date?
    /// PocketBase date of the scheduled account deletion, set only on a fresh sign-in response.
    var deleteAfter: String? = nil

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

    private enum CodingKeys: String, CodingKey {
        case id, snapshot, token, payload, owner, owner_email, participants, participant_emails, access_mode,
             used, used_by_email, shared_list, template_id, title, icon, color_argb, list_type,
             include_date_time, include_tags, include_locations
    }

    /// The collections are shared with Android and the web app, so one record with an unexpected field
    /// type (e.g. a JSON field instead of text, a float number, "" for an empty relation) must not make
    /// the whole page fail with "The data couldn't be read because it isn't in the correct format".
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func json(_ k: CodingKeys) -> BackupJSON? { (try? c.decodeIfPresent(BackupJSON.self, forKey: k)) ?? nil }
        func text(_ k: CodingKeys) -> String? {
            switch json(k) {
            case .string(let s)?: return s
            case .int(let i)?: return String(i)
            case .double(let d)?: return String(d)
            case .bool(let b)?: return String(b)
            // A JSON-typed field arrives as an object/array; keep its text so callers can still parse it.
            case let v? where v.object != nil || v.array != nil:
                return (try? JSONEncoder().encode(v)).map { String(decoding: $0, as: UTF8.self) }
            default: return nil
            }
        }
        func bool(_ k: CodingKeys) -> Bool? {
            switch json(k) {
            case .bool(let b)?: return b
            case .int(let i)?: return i != 0
            case .string(let s)?: return ["true", "1"].contains(s.lowercased())
            default: return nil
            }
        }
        id = text(.id) ?? ""
        snapshot = text(.snapshot)
        token = text(.token)
        payload = {
            // Some writers store the payload as a JSON string rather than a JSON field.
            if case .string(let s)? = json(.payload), let d = s.data(using: .utf8),
               let parsed = try? JSONDecoder().decode(BackupJSON.self, from: d) { return parsed }
            return json(.payload)
        }()
        owner = text(.owner)
        owner_email = text(.owner_email)
        participants = {
            guard let items = json(.participants)?.array ?? text(.participants).flatMap({
                try? JSONDecoder().decode(BackupJSON.self, from: Data($0.utf8)).array
            }) else { return nil }
            return items.compactMap { item in
                guard let email = item["email"]?.string, !email.isEmpty else { return nil }
                return ShareParticipant(email: email,
                                        role: item["role"]?.string ?? "participant",
                                        status: item["status"]?.string ?? "invited")
            }
        }()
        participant_emails = json(.participant_emails)?.array?.compactMap(\.string)
        access_mode = text(.access_mode)
        used = bool(.used)
        used_by_email = text(.used_by_email)
        shared_list = text(.shared_list)
        template_id = text(.template_id)
        title = text(.title)
        icon = text(.icon)
        color_argb = {
            switch json(.color_argb) {
            case .int(let i)?: return Int(i)
            case .double(let d)? where d.isFinite: return Int(d)
            case .string(let s)?: return Int(s)
            default: return nil
            }
        }()
        list_type = text(.list_type)
        include_date_time = bool(.include_date_time)
        include_tags = bool(.include_tags)
        include_locations = bool(.include_locations)
    }
}

struct PocketBasePage: Decodable {
    var items: [PocketBaseRecord]
    var page: Int = 1
    var perPage: Int = 100
    var totalItems: Int = 0
    var totalPages: Int = 1
}

struct SyncItemRecord: Codable, Equatable {
    var kind: String
    var entity_id: String
    var payload: BackupJSON?
    var deleted: Bool
    var version: Int
    var server_seq: Int64
    var updated_by: String?
    var client_updated_at: Int64?
    var deleted_at: Int64?

    private enum CodingKeys: String, CodingKey {
        case kind, entity_id, payload, deleted, version, server_seq, updated_by, client_updated_at, deleted_at
    }

    init(
        kind: String,
        entity_id: String,
        payload: BackupJSON? = nil,
        deleted: Bool = false,
        version: Int = 0,
        server_seq: Int64 = 0,
        updated_by: String? = nil,
        client_updated_at: Int64? = nil,
        deleted_at: Int64? = nil
    ) {
        self.kind = kind
        self.entity_id = entity_id
        self.payload = payload
        self.deleted = deleted
        self.version = version
        self.server_seq = server_seq
        self.updated_by = updated_by
        self.client_updated_at = client_updated_at
        self.deleted_at = deleted_at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        entity_id = try c.decode(String.self, forKey: .entity_id)
        let rawPayload = (try? c.decodeIfPresent(BackupJSON.self, forKey: .payload)) ?? nil
        if case .string(let s) = rawPayload,
           let d = s.data(using: .utf8),
           let parsed = try? JSONDecoder().decode(BackupJSON.self, from: d) {
            payload = parsed
        } else if case .null = rawPayload {
            payload = nil
        } else {
            payload = rawPayload
        }
        deleted = (try? c.decodeIfPresent(Bool.self, forKey: .deleted)) ?? false
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 0
        server_seq = (try? c.decodeIfPresent(Int64.self, forKey: .server_seq)) ?? 0
        updated_by = (try? c.decodeIfPresent(String.self, forKey: .updated_by)) ?? nil
        func optInt64(_ k: CodingKeys) -> Int64? {
            guard let json = (try? c.decodeIfPresent(BackupJSON.self, forKey: k)) ?? nil else { return nil }
            switch json {
            case .int(let i): return i
            case .double(let d) where d.isFinite: return Int64(d)
            case .string(let s): return Int64(s)
            default: return nil
            }
        }
        client_updated_at = optInt64(.client_updated_at)
        deleted_at = optInt64(.deleted_at)
    }
}

struct SyncChangesResponse: Decodable, Equatable {
    var reset_required: Bool
    var items: [SyncItemRecord]
    var next_seq: Int64
    var latest_seq: Int64
    var has_more: Bool

    private enum CodingKeys: String, CodingKey {
        case reset_required, items, next_seq, latest_seq, has_more
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reset_required = (try? c.decodeIfPresent(Bool.self, forKey: .reset_required)) ?? false
        items = (try? c.decodeIfPresent([SyncItemRecord].self, forKey: .items)) ?? []
        next_seq = (try? c.decodeIfPresent(Int64.self, forKey: .next_seq)) ?? 0
        latest_seq = (try? c.decodeIfPresent(Int64.self, forKey: .latest_seq)) ?? 0
        has_more = (try? c.decodeIfPresent(Bool.self, forKey: .has_more)) ?? false
    }
}

struct SyncBatchChange: Codable, Equatable {
    var kind: String
    var entity_id: String
    var op: String
    var base_version: Int?
    var client_updated_at: Int64
    var payload: BackupJSON?
}

struct SyncAppliedItem: Decodable, Equatable {
    var kind: String
    var entity_id: String
    var version: Int
    var server_seq: Int64
    var deleted: Bool

    private enum CodingKeys: String, CodingKey {
        case kind, entity_id, version, server_seq, deleted
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        entity_id = try c.decode(String.self, forKey: .entity_id)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 0
        server_seq = (try? c.decodeIfPresent(Int64.self, forKey: .server_seq)) ?? 0
        deleted = (try? c.decodeIfPresent(Bool.self, forKey: .deleted)) ?? false
    }
}

struct SyncConflictItem: Decodable, Equatable {
    var kind: String
    var entity_id: String
    var reason: String
    var server_item: SyncItemRecord?

    private enum CodingKeys: String, CodingKey {
        case kind, entity_id, reason, server_item
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        entity_id = try c.decode(String.self, forKey: .entity_id)
        reason = (try? c.decodeIfPresent(String.self, forKey: .reason)) ?? "version_mismatch"
        server_item = (try? c.decodeIfPresent(SyncItemRecord.self, forKey: .server_item)) ?? nil
    }
}

struct SyncBatchResponse: Decodable, Equatable {
    var applied: [SyncAppliedItem]
    var conflicts: [SyncConflictItem]
    var latest_seq: Int64

    private enum CodingKeys: String, CodingKey {
        case applied, conflicts, latest_seq
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        applied = (try? c.decodeIfPresent([SyncAppliedItem].self, forKey: .applied)) ?? []
        conflicts = (try? c.decodeIfPresent([SyncConflictItem].self, forKey: .conflicts)) ?? []
        latest_seq = (try? c.decodeIfPresent(Int64.self, forKey: .latest_seq)) ?? 0
    }
}

struct PocketBaseAuth: Decodable {
    var token: String
    var record: AuthRecord
    struct AuthRecord: Decodable { var id: String; var email: String?; var delete_after: String? }
}

struct SignInDiagnostic: Identifiable, Equatable {
    let id = UUID()
    let stage: String
    let summary: String
    let details: String
}

enum PocketBaseError: LocalizedError {
    case invalidServer, httpsRequired, http(Int, String), invalidResponse, expiredSession
    case diagnosed(message: String, diagnostic: SignInDiagnostic)

    var errorDescription: String? {
        switch self {
        case .invalidServer: return String(localized: "Enter a valid PocketBase server URL.")
        case .httpsRequired: return String(localized: "This build only connects to HTTPS servers. Use an https:// address.")
        case .http(let code, let body): return "PocketBase HTTP \(code): \(body)"
        case .invalidResponse: return String(localized: "PocketBase returned an invalid response.")
        case .expiredSession: return String(localized: "Sign in again to continue.")
        case .diagnosed(let message, _): return message
        }
    }

    var diagnostic: SignInDiagnostic? {
        if case .diagnosed(_, let info) = self { return info }
        return nil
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
    private var cancelled = false

    init(_ session: PocketBaseSession) {
        active = session
        self.session = URLSession(configuration: .ephemeral)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    func update(_ session: PocketBaseSession) { active = session }

    /// Cancels in-flight tasks without invalidating the underlying URLSession while actor calls may
    /// still reach `session.data(for:)`; invalidation happens in `deinit` once no callers remain.
    nonisolated func cancelRequests() {
        session.getAllTasks { tasks in
            for task in tasks { task.cancel() }
        }
        Task { await self.markCancelled() }
    }

    private func markCancelled() {
        cancelled = true
    }

    static func normalizeServer(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"), let host = url.host, !host.isEmpty,
              url.user == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/" else { throw PocketBaseError.invalidServer }
        #if !DEBUG
        // Matches Android: plain HTTP is only for local testing in debug builds. Release builds have no
        // ATS exception, so an http:// server would otherwise fail later with an opaque network error.
        guard scheme == "https" else { throw PocketBaseError.httpsRequired }
        #endif
        return trimmed
    }

    func signIn(server: String, email: String, password: String) async throws -> PocketBaseSession {
        let normalized: String
        do {
            normalized = try Self.normalizeServer(server)
        } catch {
            throw PocketBaseError.diagnosed(
                message: error.localizedDescription,
                diagnostic: SignInDiagnostic(
                    stage: "Server URL",
                    summary: "Invalid server URL",
                    details: "Input: \(server)"
                )
            )
        }
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let body: BackupJSON = .object(["identity": .string(trimmedEmail),
                                       "password": .string(password)])
        do {
            let response = try await request(.POST, path: "/api/collections/users/auth-with-password", body: body,
                                             token: nil, server: normalized)
            let auth = try decodeAuth(response, server: normalized, email: trimmedEmail)
            active = auth
            return auth
        } catch let pb as PocketBaseError {
            throw Self.wrapAuthError(pb, stage: "Sign-In Request", server: normalized, isSignUp: false)
        } catch {
            throw PocketBaseError.diagnosed(
                message: error.localizedDescription,
                diagnostic: SignInDiagnostic(
                    stage: "Sign-In Connection",
                    summary: error.localizedDescription,
                    details: "Server: \(normalized)\nError: \(String(describing: error))"
                )
            )
        }
    }

    func signUp(server: String, email: String, password: String, passwordConfirm: String) async throws -> PocketBaseSession {
        let normalized: String
        do {
            normalized = try Self.normalizeServer(server)
        } catch {
            throw PocketBaseError.diagnosed(
                message: error.localizedDescription,
                diagnostic: SignInDiagnostic(
                    stage: "Server URL",
                    summary: "Invalid server URL",
                    details: "Input: \(server)"
                )
            )
        }
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let body: BackupJSON = .object([
            "email": .string(trimmedEmail),
            "password": .string(password),
            "passwordConfirm": .string(passwordConfirm),
        ])
        do {
            _ = try await request(.POST, path: "/api/collections/users/records", body: body,
                                  token: nil, server: normalized)
        } catch let pb as PocketBaseError {
            throw Self.wrapAuthError(pb, stage: "Registration Request", server: normalized, isSignUp: true)
        } catch {
            throw PocketBaseError.diagnosed(
                message: error.localizedDescription,
                diagnostic: SignInDiagnostic(
                    stage: "Registration Connection",
                    summary: error.localizedDescription,
                    details: "Server: \(normalized)\nError: \(String(describing: error))"
                )
            )
        }
        return try await signIn(server: normalized, email: trimmedEmail, password: password)
    }

    private static func wrapAuthError(_ error: PocketBaseError, stage: String, server: String, isSignUp: Bool) -> PocketBaseError {
        switch error {
        case .diagnosed:
            return error
        case .http(let code, let body):
            let friendly: String
            if isSignUp && (code == 400 || code == 403) {
                friendly = String(localized: "Registration was rejected by the server. Check your email and password.")
            } else if !isSignUp && (code == 400 || code == 401) {
                friendly = String(localized: "Incorrect email or password.")
            } else {
                friendly = String(localized: "Could not connect to the server. Check your connection and try again.")
            }
            return .diagnosed(
                message: friendly,
                diagnostic: SignInDiagnostic(
                    stage: stage,
                    summary: "HTTP \(code)",
                    details: "Server: \(server)\nStatus: \(code)\nResponse: \(body)"
                )
            )
        case .httpsRequired:
            return .diagnosed(
                message: String(localized: "This build only connects to HTTPS servers. Use an https:// address."),
                diagnostic: SignInDiagnostic(stage: "Server URL", summary: "HTTPS required", details: "Server: \(server)")
            )
        case .invalidServer:
            return .diagnosed(
                message: String(localized: "Enter a valid PocketBase server URL."),
                diagnostic: SignInDiagnostic(stage: "Server URL", summary: "Invalid URL", details: "Server: \(server)")
            )
        case .invalidResponse:
            return .diagnosed(
                message: String(localized: "PocketBase returned an invalid response."),
                diagnostic: SignInDiagnostic(stage: stage, summary: "Invalid response payload", details: "Server: \(server)")
            )
        case .expiredSession:
            return .diagnosed(
                message: String(localized: "Sign in again to continue."),
                diagnostic: SignInDiagnostic(stage: stage, summary: "Expired session", details: "Server: \(server)")
            )
        }
    }

    /// Changes the signed-in user's password. PocketBase invalidates every existing token of the
    /// account when the password changes, so this signs in again and returns the new session.
    func changePassword(oldPassword: String, newPassword: String) async throws -> PocketBaseSession {
        if active.userId.isEmpty { active = try await refresh() }
        let body: BackupJSON = .object([
            "oldPassword": .string(oldPassword),
            "password": .string(newPassword),
            "passwordConfirm": .string(newPassword),
        ])
        do {
            _ = try await authorized(.PATCH, path: "/api/collections/users/records/\(active.userId)", body: body)
        } catch PocketBaseError.http(400, let text) where text.contains("oldPassword") {
            throw PocketBaseError.diagnosed(
                message: String(localized: "Current password is incorrect."),
                diagnostic: SignInDiagnostic(stage: "Change Password", summary: "HTTP 400", details: text)
            )
        } catch PocketBaseError.http(let code, let text) {
            throw PocketBaseError.diagnosed(
                message: String(localized: "Could not connect to the server. Check your connection and try again."),
                diagnostic: SignInDiagnostic(stage: "Change Password", summary: "HTTP \(code)", details: text)
            )
        }
        return try await signIn(server: active.server, email: active.email, password: newPassword)
    }

    /// Schedules the account for deletion in 7 days and signs out every device (server checks the
    /// password). Returns the PocketBase date of the final deletion.
    func requestAccountDeletion(password: String) async throws -> String {
        let data: Data
        do {
            data = try await authorized(.POST, path: "/api/todo/account/delete",
                                        body: .object(["password": .string(password)]))
        } catch PocketBaseError.http(400, let text) where text.contains("wrong_password") {
            throw PocketBaseError.diagnosed(
                message: String(localized: "Password is incorrect."),
                diagnostic: SignInDiagnostic(stage: "Delete Account", summary: "HTTP 400", details: text)
            )
        } catch PocketBaseError.http(let code, let text) {
            throw PocketBaseError.diagnosed(
                message: String(localized: "Could not connect to the server. Check your connection and try again."),
                diagnostic: SignInDiagnostic(stage: "Delete Account", summary: "HTTP \(code)", details: text)
            )
        }
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return json?["delete_after"] as? String ?? ""
    }

    /// Cancels a scheduled deletion for the account this client has just signed in to.
    func restoreAccount() async throws {
        do {
            _ = try await raw(.POST, path: "/api/todo/account/restore", body: .object([:]),
                              token: active.token, server: active.server)
        } catch PocketBaseError.http(let code, let text) {
            throw PocketBaseError.diagnosed(
                message: String(localized: "Could not connect to the server. Check your connection and try again."),
                diagnostic: SignInDiagnostic(stage: "Restore Account", summary: "HTTP \(code)", details: text)
            )
        }
        active.deleteAfter = nil
    }

    func refresh() async throws -> PocketBaseSession {
        let response: Data
        do {
            response = try await raw(.POST, path: "/api/collections/users/auth-refresh", body: nil,
                                     token: active.token, server: active.server)
        } catch PocketBaseError.http(let code, _) where [400, 401, 403, 404].contains(code) {
            // The token is past its lifetime (PocketBase default: 7 days), revoked, or the user is gone.
            // Only a fresh sign-in can recover, so surface that instead of a raw HTTP error.
            throw PocketBaseError.expiredSession
        }
        active = try decodeAuth(response, server: active.server, email: active.email)
        return active
    }

    /// The session currently used for requests, including tokens refreshed after a 401/403 retry.
    func currentSession() -> PocketBaseSession { active }

    /// Decodes a server response, naming the failing field instead of Swift's generic format error.
    private static func decodeRecord<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw BackupJSONCodec.describe(error) }
    }

    func list(_ collection: String, filter: String? = nil) async throws -> [PocketBaseRecord] {
        var items: [PocketBaseRecord] = []
        var page = 1
        while true {
            var query = "perPage=100&page=\(page)"
            if let filter { query += "&filter=" + filter.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)! }
            let response = try await authorized(.GET, path: "/api/collections/\(collection)/records?\(query)", body: nil)
            let decoded = try Self.decodeRecord(PocketBasePage.self, from: response)
            items.append(contentsOf: decoded.items)
            if page >= max(decoded.totalPages, 1) { return items }
            page += 1
        }
    }

    func create(_ collection: String, _ body: BackupJSON) async throws -> PocketBaseRecord {
        let data = try await authorized(.POST, path: "/api/collections/\(collection)/records", body: body)
        return try Self.decodeRecord(PocketBaseRecord.self, from: data)
    }

    func update(_ collection: String, id: String, _ body: BackupJSON) async throws -> PocketBaseRecord {
        let data = try await authorized(.PATCH, path: "/api/collections/\(collection)/records/\(id)", body: body)
        return try Self.decodeRecord(PocketBaseRecord.self, from: data)
    }

    func remove(_ collection: String, id: String) async throws {
        _ = try await authorized(.DELETE, path: "/api/collections/\(collection)/records/\(id)", body: nil)
    }

    func syncChanges(sinceSeq: Int64, limit: Int = 500) async throws -> SyncChangesResponse {
        let clampedLimit = max(1, min(limit, 500))
        let data = try await authorized(.GET, path: "/api/todo/sync/changes?since_seq=\(sinceSeq)&limit=\(clampedLimit)", body: nil)
        return try Self.decodeRecord(SyncChangesResponse.self, from: data)
    }

    func syncBatch(sourceId: String, changes: [SyncBatchChange]) async throws -> SyncBatchResponse {
        let encodedChanges: [BackupJSON] = changes.map { change in
            var obj: [String: BackupJSON] = [
                "kind": .string(change.kind),
                "entity_id": .string(change.entity_id),
                "op": .string(change.op),
                "client_updated_at": .int(change.client_updated_at),
            ]
            if let baseVersion = change.base_version {
                obj["base_version"] = .int(Int64(baseVersion))
            }
            if let payload = change.payload {
                obj["payload"] = payload
            }
            return .object(obj)
        }
        let body: BackupJSON = .object([
            "source_id": .string(sourceId),
            "changes": .array(encodedChanges),
        ])
        let data = try await authorized(.POST, path: "/api/todo/sync/batch", body: body)
        return try Self.decodeRecord(SyncBatchResponse.self, from: data)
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
        try Task.checkCancellation()
        if cancelled { throw CancellationError() }
        // Also covers sharing, unauthenticated template imports, refreshes, and retries.
        try await CloudServiceRegion.shared.requireAvailable()
        try Task.checkCancellation()
        if cancelled { throw CancellationError() }
        guard let url = URL(string: server + path) else { throw PocketBaseError.invalidServer }
        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        request.timeoutInterval = 20
        request.httpShouldHandleCookies = false
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body { request.httpBody = try JSONEncoder().encode(body); request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        try await CloudServiceRegion.shared.requireAvailable()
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
        let deleteAfter = auth.record.delete_after?.trimmingCharacters(in: .whitespaces)
        return PocketBaseSession(userId: auth.record.id, email: auth.record.email ?? email,
            server: server, token: auth.token, expiresAt: Self.expiration(auth.token),
            deleteAfter: (deleteAfter?.isEmpty ?? true) ? nil : deleteAfter)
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
