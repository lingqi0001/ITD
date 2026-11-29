import Foundation
import UIKit

enum ReminderAttachments {
    private static var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ReminderAttachments", isDirectory: true)
    }

    static func image(for reference: String) -> UIImage? {
        // Android content URIs and remote files are not local iOS attachment names.
        guard reference.hasPrefix("attachment:"),
              let name = reference.split(separator: ":", maxSplits: 1).last,
              !name.contains("/"), !name.contains("\\") else { return nil }
        return UIImage(contentsOfFile: directory.appendingPathComponent(String(name)).path)
    }

    static func save(_ images: [Data]) throws -> [String] {
        guard !images.isEmpty else { return [] }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var saved: [String] = []
        do {
            for data in images {
                guard let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.88) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                let name = UUID().uuidString + ".jpg"
                try jpeg.write(to: directory.appendingPathComponent(name), options: .atomic)
                saved.append(name)
            }
            return saved.map { "attachment:" + $0 }
        } catch {
            for name in saved { try? FileManager.default.removeItem(at: directory.appendingPathComponent(name)) }
            throw error
        }
    }
}
