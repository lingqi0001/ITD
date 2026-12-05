import Foundation
import CryptoKit

enum DesktopWidgetStorageError: Error { case appGroupUnavailable, invalidSnapshot, invalidCoverPath }

/// Small catalog the extension reads first. Entity queries and timelines never decode every card.
struct DesktopWidgetIndexEntry: Codable, Equatable {
    var id: String
    var kind: DesktopWidgetKind
    var title: String
    var file: String
    /// Content hash with the first projection date removed; the app reloads a kind only when it changes.
    var signature: String
    var validUntil: Date?
}

struct DesktopWidgetIndex: Codable, Equatable {
    static let currentVersion = 2
    var schemaVersion: Int = DesktopWidgetIndex.currentVersion
    var generatedAt: Date
    var validUntil: Date
    var timeZoneIdentifier: String
    var localeIdentifier: String
    var entries: [DesktopWidgetIndexEntry]

    func entry(kind: DesktopWidgetKind, selectedID: String?) -> DesktopWidgetIndexEntry? {
        // A deleted or wrong-kind selection stays missing; never silently choose another item.
        let id = kind.takesSelection ? selectedID : kind.singletonID
        guard let id else { return nil }
        return entries.first { $0.id == id && $0.kind == kind }
    }
}

enum DesktopWidgetIndexResult {
    case ready(DesktopWidgetIndex)
    case unavailable, missing, incompatible, corrupt
}

struct DesktopWidgetStorage {
    static let folder = "DesktopWidgets"
    static let indexFile = "index.json"
    static let legacySnapshotFile = "desktop-widgets-v1.json"
    static let coverFolder = "DesktopWidgetCovers"

    /// App Group container root.
    let directory: URL?
    /// The App Group identifier actually in use (for diagnostics).
    let groupIdentifier: String?

    init(directory: URL?, groupIdentifier: String? = nil) {
        self.directory = directory
        self.groupIdentifier = groupIdentifier
    }

    /// Resolved once per process. Resigners (Sideloadly, AltStore) rewrite App Group ids, so the
    /// Info.plist value alone is not enough: prefer the groups actually granted in the signing profile.
    static let shared: DesktopWidgetStorage = {
        #if os(iOS) || os(macOS)
        for group in candidateGroups() {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
                #if os(iOS)
                // iOS creates the container only for entitled groups.
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                #endif
                return DesktopWidgetStorage(directory: url, groupIdentifier: group)
            }
        }
        #endif
        return DesktopWidgetStorage(directory: nil)
    }()

    static func candidateGroups(bundle: Bundle = .main) -> [String] {
        let configured = (bundle.object(forInfoDictionaryKey: "TodoWidgetAppGroup") as? String)
            .flatMap { $0.isEmpty || $0.contains("$(") ? nil : $0 } ?? "group.com.lingqi.chrono"
        var result: [String] = []
        func add(_ value: String?) {
            guard let value, value.hasPrefix("group."), !result.contains(value) else { return }
            result.append(value)
        }
        // 1. Groups granted by the embedded profile (development / ad hoc / resigned builds).
        //    Sorted so the app and its extension pick the same one; groups resembling ours first.
        let granted = provisionedGroups(bundle: bundle)
        let base = configured.replacingOccurrences(of: "group.", with: "")
        for group in granted.sorted() where group.contains(base) { add(group) }
        for group in granted.sorted() where group.contains("chrono") || group.contains("todo") { add(group) }
        for group in granted.sorted() { add(group) }
        // 2. AltStore / SideStore record rewritten groups here.
        for group in (bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []).sorted() { add(group) }
        // 3. Build configuration (App Store / TestFlight have no embedded profile).
        add(configured)
        // 4. group.<host app bundle id>, the convention most resigners follow.
        if var id = bundle.bundleIdentifier {
            if bundle.bundleURL.pathExtension == "appex", let dot = id.lastIndex(of: ".") { id = String(id[..<dot]) }
            add("group." + id)
        }
        return result
    }

    private static func provisionedGroups(bundle: Bundle) -> [String] {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any] else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }

    private var root: URL? { directory?.appendingPathComponent(Self.folder, isDirectory: true) }

    static func fileName(for id: String) -> String {
        SHA256.hash(data: Data(id.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + ".json"
    }

    // MARK: Read (extension)

    func loadIndex() -> DesktopWidgetIndexResult {
        guard let root else { return .unavailable }
        let url = root.appendingPathComponent(Self.indexFile)
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        do {
            let index = try JSONDecoder().decode(DesktopWidgetIndex.self, from: Data(contentsOf: url))
            guard index.schemaVersion == DesktopWidgetIndex.currentVersion else { return .incompatible }
            guard TimeZone(identifier: index.timeZoneIdentifier) != nil, index.generatedAt < index.validUntil else { return .corrupt }
            return .ready(index)
        } catch { return .corrupt }
    }

    func loadCard(_ entry: DesktopWidgetIndexEntry) -> DesktopWidgetCard? {
        guard let root, !entry.file.contains("/"), !entry.file.contains("\\"), !entry.file.hasPrefix(".") else { return nil }
        let url = root.appendingPathComponent("cards", isDirectory: true).appendingPathComponent(entry.file)
        guard let data = try? Data(contentsOf: url),
              let card = try? JSONDecoder().decode(DesktopWidgetCard.self, from: data),
              card.id == entry.id, card.kind == entry.kind, Self.isValid(card) else { return nil }
        return card
    }

    /// Convenience used by tests and diagnostics: the full snapshot.
    func load() -> DesktopWidgetLoadResult {
        switch loadIndex() {
        case .unavailable: return .unavailable
        case .missing: return .missing
        case .incompatible: return .incompatible
        case .corrupt: return .corrupt
        case .ready(let index):
            let cards = index.entries.compactMap(loadCard)
            guard cards.count == index.entries.count else { return .corrupt }
            return .ready(DesktopWidgetSnapshot(generatedAt: index.generatedAt, validUntil: index.validUntil,
                                                timeZoneIdentifier: index.timeZoneIdentifier,
                                                localeIdentifier: index.localeIdentifier, cards: cards))
        }
    }

    func coverURL(_ name: String?) -> URL? {
        guard let directory, let name, !name.isEmpty,
              !name.contains("/"), !name.contains("\\"), name != ".", name != ".." else { return nil }
        return directory.appendingPathComponent(Self.coverFolder, isDirectory: true).appendingPathComponent(name)
    }

    // MARK: Write (app)

    /// Writes card files first, then the index atomically, then removes stale cards and covers.
    /// Returns the kinds whose visible content changed since the previous export.
    @discardableResult
    func save(_ input: DesktopWidgetSnapshot) throws -> Set<DesktopWidgetKind> {
        guard let directory, let root else { throw DesktopWidgetStorageError.appGroupUnavailable }
        var snapshot = input
        // Keep the first card for a duplicated id instead of failing the whole export.
        var seen = Set<String>()
        snapshot.cards = snapshot.cards.filter { seen.insert($0.id).inserted }
        guard Self.isValid(snapshot) else { throw DesktopWidgetStorageError.invalidSnapshot }

        let cardsDir = root.appendingPathComponent("cards", isDirectory: true)
        try FileManager.default.createDirectory(at: cardsDir, withIntermediateDirectories: true)
        var oldIndex: DesktopWidgetIndex?
        if case .ready(let old) = loadIndex() { oldIndex = old }
        let previous = Dictionary((oldIndex?.entries ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        let encoder = JSONEncoder()
        // Key order is not stable across encodes without this, which would change every signature.
        encoder.outputFormatting = [.sortedKeys]
        var entries: [DesktopWidgetIndexEntry] = []
        var changed = Set<DesktopWidgetKind>()
        for card in snapshot.cards {
            let data = try encoder.encode(card)
            var stable = card
            stable.states[0].date = .distantPast
            let signature = SHA256.hash(data: try encoder.encode(stable)).map { String(format: "%02x", $0) }.joined()
            let file = Self.fileName(for: card.id)
            try write(data, to: cardsDir.appendingPathComponent(file))
            if previous[card.id]?.signature != signature { changed.insert(card.kind) }
            entries.append(DesktopWidgetIndexEntry(id: card.id, kind: card.kind, title: card.title, file: file,
                                                   signature: signature, validUntil: card.validUntil))
        }
        for (id, old) in previous where !entries.contains(where: { $0.id == id }) { changed.insert(old.kind) }

        let index = DesktopWidgetIndex(generatedAt: snapshot.generatedAt, validUntil: snapshot.validUntil,
                                       timeZoneIdentifier: snapshot.timeZoneIdentifier,
                                       localeIdentifier: snapshot.localeIdentifier, entries: entries)
        // First export, time zone or language change: every kind must redraw.
        if oldIndex == nil || oldIndex?.timeZoneIdentifier != index.timeZoneIdentifier
            || oldIndex?.localeIdentifier != index.localeIdentifier {
            changed.formUnion(DesktopWidgetKind.allCases)
        }
        try write(try encoder.encode(index), to: root.appendingPathComponent(Self.indexFile))

        // Housekeeping: stale cards, unreferenced covers, the v1 monolithic snapshot.
        let liveFiles = Set(entries.map(\.file))
        for url in (try? FileManager.default.contentsOfDirectory(at: cardsDir, includingPropertiesForKeys: nil)) ?? []
        where !liveFiles.contains(url.lastPathComponent) { try? FileManager.default.removeItem(at: url) }
        let liveCovers = Set(snapshot.cards.flatMap { card in
            [card.background.coverFile] + card.states.map { $0.background?.coverFile }
        }.compactMap { $0 })
        let coverDir = directory.appendingPathComponent(Self.coverFolder, isDirectory: true)
        for url in (try? FileManager.default.contentsOfDirectory(at: coverDir, includingPropertiesForKeys: nil)) ?? []
        where !liveCovers.contains(url.lastPathComponent) { try? FileManager.default.removeItem(at: url) }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(Self.legacySnapshotFile))
        return changed
    }

    private func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    // MARK: Validation

    private static func isValid(_ card: DesktopWidgetCard) -> Bool {
        let validID = card.kind.takesSelection
            ? card.id.hasPrefix(card.kind.prefix) && card.id.count > card.kind.prefix.count
            : card.id == card.kind.singletonID
        return validID && card.background.colors.count == 3 && !card.states.isEmpty
            && zip(card.states, card.states.dropFirst()).allSatisfy { $0.0.date < $0.1.date }
    }

    private static func isValid(_ snapshot: DesktopWidgetSnapshot) -> Bool {
        guard snapshot.schemaVersion == DesktopWidgetSnapshot.currentVersion,
              snapshot.generatedAt < snapshot.validUntil,
              TimeZone(identifier: snapshot.timeZoneIdentifier) != nil,
              Set(snapshot.cards.map(\.id)).count == snapshot.cards.count else { return false }
        return snapshot.cards.allSatisfy(isValid)
    }
}
