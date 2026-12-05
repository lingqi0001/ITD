import Foundation
import SwiftUI

enum ShareAccessMode: String, Codable, CaseIterable, Identifiable {
    case anyoneWithLink = "anyone_with_link", peopleYouChoose = "people_you_choose"
    var id: String { rawValue }
    var title: String { self == .anyoneWithLink ? String(localized: "Anyone with Link") : String(localized: "People You Choose") }
}

struct ShareParticipant: Codable, Equatable, Hashable {
    var email: String
    var role: String = "participant"
    var status: String = "invited"
}

struct SharedLinkItem: Codable, Equatable, Identifiable {
    var id: String
    var remoteId: String?
    var token: String
    var url: String
    var used: Bool = false
    var usedByEmail: String?
    var createdAtMillis: Int64
}

struct ListShareState: Codable, Equatable {
    var listId: String
    var remoteRecordId: String?
    var isShared = false
    var ownerEmail = ""
    var ownerUserId = ""
    var isOwner = true
    var accessMode: ShareAccessMode = .peopleYouChoose
    var notifyAdding = true
    var notifyCompleting = false
    var participants: [ShareParticipant] = []
    var links: [SharedLinkItem] = []
    var lastLinkCreatedAtMillis: Int64?
}

struct TemplateShareConfig: Codable, Equatable {
    var includeDateAndTime = true
    var includeTags = true
    var includeLocations = false
}

struct TemplateShareState: Codable, Equatable {
    var templateId: String
    var remoteRecordId: String?
    var token = ""
    var url = ""
    var isShared = false
    var ownerEmail = ""
    var ownerUserId = ""
    var config = TemplateShareConfig()
    var lastSyncedDigest = ""
    var updatedAtMillis: Int64 = 0
}

@MainActor
final class SharingService: ObservableObject {
    @Published private(set) var listStates: [String: ListShareState] = [:]
    @Published private(set) var templateStates: [String: TemplateShareState] = [:]
    private let defaults = UserDefaults.standard

    init() {
        if let data = defaults.data(forKey: "share.lists"), let states = try? BackupJSONCodec.decoder().decode([String: ListShareState].self, from: data) { listStates = states }
        if let data = defaults.data(forKey: "share.templates"), let states = try? BackupJSONCodec.decoder().decode([String: TemplateShareState].self, from: data) { templateStates = states }
    }

    func listState(_ list: ReminderList, session: PocketBaseSession?) -> ListShareState {
        listStates[list.id] ?? ListShareState(listId: list.id, ownerEmail: session?.email ?? "", ownerUserId: session?.userId ?? "")
    }

    func saveList(_ state: ListShareState) {
        listStates[state.listId] = state
        if let data = try? JSONEncoder().encode(listStates) { defaults.set(data, forKey: "share.lists") }
    }

    func removeList(_ id: String) {
        listStates[id] = nil
        if let data = try? JSONEncoder().encode(listStates) { defaults.set(data, forKey: "share.lists") }
    }

    func saveTemplate(_ state: TemplateShareState) {
        templateStates[state.templateId] = state
        if let data = try? JSONEncoder().encode(templateStates) { defaults.set(data, forKey: "share.templates") }
    }

    func removeTemplate(_ id: String) {
        templateStates[id] = nil
        if let data = try? JSONEncoder().encode(templateStates) { defaults.set(data, forKey: "share.templates") }
    }

    func upsertList(_ list: ReminderList, _ state: ListShareState, client: PocketBaseClient, session: PocketBaseSession) async throws -> ListShareState {
        var state = state
        state.isShared = true
        state.ownerEmail = state.ownerEmail.isEmpty ? session.email : state.ownerEmail
        state.ownerUserId = state.ownerUserId.isEmpty ? session.userId : state.ownerUserId
        var recordId = state.remoteRecordId
        if recordId == nil { recordId = try await lookup(client, collection: "shared_lists", filter: "(owner='\(escape(session.userId))' && list_id='\(escape(list.id))')") }
        let body = listBody(list, state, session: session)
        let record: PocketBaseRecord
        if let recordId { record = try await client.update("shared_lists", id: recordId, body) }
        else { record = try await client.create("shared_lists", body) }
        state.remoteRecordId = record.id
        saveList(state)
        return state
    }

    func createListLink(_ list: ReminderList, _ initial: ListShareState, client: PocketBaseClient, session: PocketBaseSession) async throws -> (ListShareState, SharedLinkItem) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var state = initial; state.lastLinkCreatedAtMillis = now
        state = try await upsertList(list, state, client: client, session: session)
        guard let recordId = state.remoteRecordId else { throw BackupError("Shared list record is missing") }
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24).lowercased()
        let body: BackupJSON = .object(["shared_list": .string(recordId), "owner": .string(state.ownerUserId),
            "token": .string(String(token)), "used": .bool(false), "used_by_email": .string("")])
        let record = try await client.create("shared_links", body)
        let link = SharedLinkItem(id: record.id, remoteId: record.id, token: String(token),
            url: session.server + "/share/\(token)", used: false, createdAtMillis: now)
        state.links.append(link)
        saveList(state)
        return (state, link)
    }

    func refreshList(_ state: ListShareState, client: PocketBaseClient, session: PocketBaseSession) async throws -> ListShareState {
        var recordId = state.remoteRecordId
        if recordId == nil { recordId = try await lookup(client, collection: "shared_lists",
            filter: "(owner='\(escape(session.userId))' && list_id='\(escape(state.listId))')") }
        guard let recordId else { return state }
        let records = try await client.list("shared_lists", filter: "id='\(escape(recordId))'")
        guard let record = records.first else { return state }
        let links = try await client.list("shared_links", filter: "shared_list='\(escape(recordId))'")
        var result = state
        result.remoteRecordId = record.id
        result.isOwner = record.owner == session.userId
        result.ownerEmail = record.owner_email ?? result.ownerEmail
        result.ownerUserId = record.owner ?? result.ownerUserId
        result.accessMode = ShareAccessMode(rawValue: record.access_mode ?? "") ?? result.accessMode
        result.participants = record.participants ?? result.participants
        if result.isOwner {
            result.links = links.map { SharedLinkItem(id: $0.id, remoteId: $0.id, token: $0.token ?? "",
                url: session.server + "/share/\($0.token ?? "")", used: $0.used ?? false,
                usedByEmail: $0.used_by_email, createdAtMillis: Int64(Date().timeIntervalSince1970 * 1000)) }
        }
        saveList(result)
        return result
    }

    func removeUnusedLinks(_ state: ListShareState, client: PocketBaseClient, session: PocketBaseSession) async throws -> ListShareState {
        let current = try await refreshList(state, client: client, session: session)
        for link in current.links where !link.used { try? await client.remove("shared_links", id: link.id) }
        var result = current; result.links.removeAll { !$0.used }; result.lastLinkCreatedAtMillis = nil
        saveList(result)
        return result
    }

    func stopListSharing(_ state: ListShareState, client: PocketBaseClient, session: PocketBaseSession) async throws {
        if state.isOwner, let id = state.remoteRecordId { try await client.remove("shared_lists", id: id) }
        else if let id = state.remoteRecordId {
            let records = try await client.list("shared_lists", filter: "id='\(escape(id))'")
            if var record = records.first, var payload = record.payload?.object {
                let participants = (record.participants ?? []).filter { $0.email.caseInsensitiveCompare(session.email) != .orderedSame }
                payload["participants"] = try? BackupJSONCodec.object(participants)
                payload["participant_emails"] = try? BackupJSONCodec.object(participants.map(\.email))
                _ = try await client.update("shared_lists", id: id, .object(payload))
            }
        }
        removeList(state.listId)
    }

    func joinList(_ input: String, client: PocketBaseClient, session: PocketBaseSession, reminders: ReminderStore) async throws {
        let token = try token(input, marker: "/share/")
        let links = try await client.list("shared_links", filter: "token='\(escape(token))'")
        guard let link = links.first, let remoteListId = link.shared_list else { throw BackupError("Shared list link not found") }
        let records = try await client.list("shared_lists", filter: "id='\(escape(remoteListId))'")
        guard let record = records.first else { throw BackupError("Shared list not found") }
        if record.access_mode == "people_you_choose" && !(record.participants ?? []).contains(where: { $0.email.caseInsensitiveCompare(session.email) == .orderedSame }) {
            throw BackupError("This shared list is limited to invited people.")
        }
        guard let payload = record.payload, let wrapper = try? BackupJSONCodec.decode(payload, as: AndroidBackupList.self) else { throw BackupError("Shared list payload is invalid") }
        var list = wrapper.list
        list.id = uniqueListId(list.id, reminders: reminders)
        list.parentGroupId = nil
        list.templateId = nil
        var snapshot = reminders.snapshot(); snapshot.lists.append(AndroidBackupList(list).list)
        _ = try reminders.applyThrowing(snapshot)
        var participants = record.participants ?? []
        if let index = participants.firstIndex(where: { $0.email.caseInsensitiveCompare(session.email) == .orderedSame }) { participants[index].status = "joined" }
        else { participants.append(ShareParticipant(email: session.email.lowercased(), status: "joined")) }
        var body = record.payload?.object ?? [:]
        body["participants"] = try? BackupJSONCodec.object(participants)
        body["participant_emails"] = try? BackupJSONCodec.object(participants.map(\.email))
        _ = try await client.update("shared_lists", id: record.id, .object(body))
        try await client.update("shared_links", id: link.id, .object(["used": .bool(true), "used_by_email": .string(session.email.lowercased())]))
        saveList(ListShareState(listId: list.id, remoteRecordId: record.id, isShared: true,
            ownerEmail: record.owner_email ?? "", ownerUserId: record.owner ?? "", isOwner: false,
            accessMode: ShareAccessMode(rawValue: record.access_mode ?? "") ?? .peopleYouChoose, participants: participants))
    }

    func pullSharedList(_ state: ListShareState, client: PocketBaseClient, session: PocketBaseSession, reminders: ReminderStore) async throws {
        guard let id = state.remoteRecordId else { return }
        let records = try await client.list("shared_lists", filter: "id='\(escape(id))'")
        guard let record = records.first, let payload = record.payload,
              let wrapper = try? BackupJSONCodec.decode(payload, as: AndroidBackupList.self) else { throw BackupError("Shared list payload is invalid") }
        var list = wrapper.list; list.id = state.listId
        var snapshot = reminders.snapshot()
        guard let index = snapshot.lists.firstIndex(where: { $0.id == list.id }) else { return }
        snapshot.lists[index] = list
        _ = try reminders.applyThrowing(snapshot)
        reminders.rescheduleAll()
    }

    func shareTemplate(_ template: ListTemplate, config: TemplateShareConfig, existing: TemplateShareState?,
                       client: PocketBaseClient, session: PocketBaseSession) async throws -> TemplateShareState {
        let sanitized = Self.sanitize(template, config: config)
        let payload = AndroidBackupTemplate(sanitized)
        let token = existing?.token.isEmpty == false ? existing!.token : String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24)).lowercased()
        var recordId = existing?.remoteRecordId
        if recordId == nil { recordId = try await lookup(client, collection: "shared_templates",
            filter: "(owner='\(escape(session.userId))' && template_id='\(escape(template.id))')") }
        let body: BackupJSON = .object(["template_id": .string(template.id), "owner": .string(session.userId),
            "owner_email": .string(session.email.lowercased()), "title": .string(template.snapshot.name),
            "color_argb": .int(Int64(Int32(bitPattern: template.snapshot.colorArgb))), "icon": .string(template.snapshot.icon),
            "token": .string(token), "include_date_time": .bool(config.includeDateAndTime),
            "include_tags": .bool(config.includeTags), "include_locations": .bool(config.includeLocations),
            "payload": (try? BackupJSONCodec.object(payload)) ?? .object([:])])
        let record: PocketBaseRecord
        if let recordId { record = try await client.update("shared_templates", id: recordId, body) }
        else { record = try await client.create("shared_templates", body) }
        let result = TemplateShareState(templateId: template.id, remoteRecordId: record.id, token: record.token ?? token,
            url: session.server + "/template/\(record.token ?? token)", isShared: true,
            ownerEmail: session.email, ownerUserId: session.userId, config: config,
            lastSyncedDigest: (try? BackupJSONCodec.object(AndroidBackupTemplate(template)))?.digest ?? "",
            updatedAtMillis: Int64(Date().timeIntervalSince1970 * 1000))
        saveTemplate(result)
        return result
    }

    func stopTemplateSharing(_ state: TemplateShareState, client: PocketBaseClient) async throws {
        if let id = state.remoteRecordId { try await client.remove("shared_templates", id: id) }
        removeTemplate(state.templateId)
    }

    func importTemplate(_ input: String, server: String?, client: PocketBaseClient?, reminders: ReminderStore) async throws -> ListTemplate {
        let parsed = try link(input, marker: "/template/", fallbackServer: server)
        let transport = client ?? PocketBaseClient(PocketBaseSession(userId: "", email: "", server: parsed.server, token: ""))
        let records = try await transport.list("shared_templates", filter: "token='\(escape(parsed.token))'")
        guard let record = records.first, let payload = record.payload,
              var template = try? BackupJSONCodec.decode(payload, as: AndroidBackupTemplate.self).template else { throw BackupError("Shared template not found or invalid") }
        template.id = reminders.templates.contains(where: { $0.id == template.id }) ? UUID().uuidString : template.id
        var snapshot = reminders.snapshot(); snapshot.templates.append(template)
        _ = try reminders.applyThrowing(snapshot)
        return template
    }

    static func sanitize(_ template: ListTemplate, config: TemplateShareConfig) -> ListTemplate {
        func clean(_ reminder: Reminder) -> Reminder {
            var r = reminder
            r.imageUris = []
            if !config.includeDateAndTime { r.dueAt = nil; r.dateEnabled = false; r.timeEnabled = false; r.repeatRule = nil; r.earlyReminderMinutes = nil }
            if !config.includeTags { r.tags = [] }
            if !config.includeLocations { r.locationEnabled = false; r.locationPreset = .none; r.locationName = ""; r.whenMessagingEnabled = false; r.messagingContactName = "" }
            r.subtasks = r.subtasks.map { s in var s = s; s.details = s.details.map(clean); return s }
            return r
        }
        var result = template
        result.snapshot.reminders = result.snapshot.reminders.map(clean)
        return result
    }

    private func listBody(_ list: ReminderList, _ state: ListShareState, session: PocketBaseSession) -> BackupJSON {
        var body = (try? BackupJSONCodec.object(AndroidBackupList(list)))?.object ?? [:]
        body["list_id"] = .string(list.id); body["owner"] = .string(state.ownerUserId)
        body["owner_email"] = .string(state.ownerEmail.lowercased()); body["title"] = .string(list.name)
        body["color_argb"] = .int(Int64(Int32(bitPattern: list.colorArgb))); body["icon"] = .string(list.icon)
        body["list_type"] = .string(list.isGrocery ? "groceries" : list.listType)
        body["access_mode"] = .string(state.accessMode.rawValue)
        body["notify_adding"] = .bool(state.notifyAdding); body["notify_completing"] = .bool(state.notifyCompleting)
        body["participants"] = (try? BackupJSONCodec.object(state.participants)) ?? .array([])
        body["participant_emails"] = (try? BackupJSONCodec.object(Array(Set(state.participants.map { $0.email.lowercased() })).sorted())) ?? .array([])
        if let at = state.lastLinkCreatedAtMillis { body["last_link_created_at"] = .string(BackupJSONCodec.iso(Date(timeIntervalSince1970: Double(at) / 1000))) }
        return .object(body)
    }

    private func lookup(_ client: PocketBaseClient, collection: String, filter: String) async throws -> String? {
        let records = try await client.list(collection, filter: filter)
        return records.first?.id
    }

    private func uniqueListId(_ id: String, reminders: ReminderStore) -> String {
        reminders.list(id: id) == nil ? id : UUID().uuidString
    }

    private func escape(_ value: String) -> String { value.replacingOccurrences(of: "'", with: "\\'") }
    private func token(_ input: String, marker: String) throws -> String { try link(input, marker: marker, fallbackServer: nil).token }
    private func link(_ input: String, marker: String, fallbackServer: String?) throws -> (server: String, token: String) {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = value.components(separatedBy: marker)
        let token: String
        let server: String
        if parts.count > 1 {
            // A link ending right after the marker (or only "?…" / "#…") has no token; never force-unwrap here.
            let tail = parts.last ?? ""
            let beforeQuery = tail.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let beforeFragment = beforeQuery.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            token = String(beforeFragment).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            server = parts.dropLast().joined(separator: marker).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        } else {
            token = value
            guard let fallbackServer else { throw BackupError("Enter a full sharing link or sign in first") }
            server = fallbackServer
        }
        guard !token.isEmpty, !token.contains(" "), URL(string: server)?.host != nil else { throw BackupError("Invalid sharing link or token") }
        return (server, token)
    }
}
