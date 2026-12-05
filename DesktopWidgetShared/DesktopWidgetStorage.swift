import Foundation

enum DesktopWidgetStorageError: Error { case appGroupUnavailable, invalidSnapshot, invalidCoverPath }

struct DesktopWidgetStorage {
    static let snapshotFile = "desktop-widgets-v1.json"
    let directory: URL?

    init(directory: URL?) { self.directory = directory }

    static var shared: Self {
        let configured = Bundle.main.object(forInfoDictionaryKey: "TodoWidgetAppGroup") as? String
        let group = configured.flatMap { $0.isEmpty || $0.contains("$(") ? nil : $0 }
            ?? "group.com.todo.app.ios"
        #if os(iOS) || os(macOS)
        return Self(directory: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group))
        #else
        return Self(directory: nil)
        #endif
    }

    func load() -> DesktopWidgetLoadResult {
        guard let directory else { return .unavailable }
        let url = directory.appendingPathComponent(Self.snapshotFile)
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        do {
            let data = try Data(contentsOf: url)
            let snapshot = try JSONDecoder().decode(DesktopWidgetSnapshot.self, from: data)
            guard snapshot.schemaVersion == DesktopWidgetSnapshot.currentVersion else { return .incompatible }
            guard Self.isValid(snapshot) else { return .corrupt }
            return .ready(snapshot)
        } catch { return .corrupt }
    }

    func save(_ snapshot: DesktopWidgetSnapshot) throws {
        guard let directory else { throw DesktopWidgetStorageError.appGroupUnavailable }
        guard Self.isValid(snapshot) else { throw DesktopWidgetStorageError.invalidSnapshot }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(snapshot)
        let url = directory.appendingPathComponent(Self.snapshotFile)
        try data.write(to: url, options: .atomic)
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
    }

    func coverURL(_ name: String?) -> URL? {
        guard let directory, let name, !name.isEmpty,
              !name.contains("/"), !name.contains("\\"), name != ".", name != ".." else { return nil }
        return directory.appendingPathComponent("DesktopWidgetCovers", isDirectory: true).appendingPathComponent(name)
    }

    private static func isValid(_ snapshot: DesktopWidgetSnapshot) -> Bool {
        guard snapshot.schemaVersion == DesktopWidgetSnapshot.currentVersion,
              snapshot.generatedAt < snapshot.validUntil,
              TimeZone(identifier: snapshot.timeZoneIdentifier) != nil,
              Set(snapshot.cards.map(\.id)).count == snapshot.cards.count else { return false }
        return snapshot.cards.allSatisfy { card in
            let validID = card.kind.takesSelection
                ? card.id.hasPrefix(card.kind.prefix) && card.id.count > card.kind.prefix.count
                : card.id == card.kind.singletonID
            return validID && card.background.colors.count == 3 && !card.states.isEmpty
                && zip(card.states, card.states.dropFirst()).allSatisfy { $0.0.date < $0.1.date }
        }
    }
}
