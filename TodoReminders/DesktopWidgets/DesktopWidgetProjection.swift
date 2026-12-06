import SwiftUI
import UIKit
import ImageIO
import CryptoKit

/// App-only adapter: uses the same palette, recurrence, agenda, course and run engines as in-app cards.
/// Stateless, so countdown cards can be built on the export queue.
enum DesktopWidgetProjection {
    static func background(argb: UInt32, coverPath: String? = nil) -> DesktopWidgetBackground {
        let palette = HomeCardPalette.forList(argb)
        return DesktopWidgetBackground(colors: palette.colors.map { TimerPalettes.argb(of: $0) }, centerX: Double(palette.centerX),
                                       coverFile: copyCover(coverPath))
    }

    static func card(kind: DesktopWidgetKind, id: String? = nil, title: String, symbol: String,
                     argb: UInt32, coverPath: String? = nil, states: [DesktopWidgetState]) -> DesktopWidgetCard {
        DesktopWidgetCard(id: id ?? kind.singletonID, kind: kind, title: title, symbol: symbol,
                          background: background(argb: argb, coverPath: coverPath), states: states)
    }

    private static func copyCover(_ storedPath: String?) -> String? {
        // The stored absolute path goes stale when the app container moves (update / reinstall),
        // so resolve it the same way the in-app cards do.
        guard let path = CountdownCoverStore.url(for: storedPath)?.path,
              let group = DesktopWidgetStorage.shared.directory,
              let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        let stamp = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let key = Data("\(path)|\(stamp)|\(attributes[.size] ?? 0)".utf8)
        let name = SHA256.hash(data: key).map { String(format: "%02x", $0) }.joined() + ".jpg"
        let directory = group.appendingPathComponent("DesktopWidgetCovers", isDirectory: true)
        let target = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) { return name }
        // Decode at widget resolution, avoiding full-size camera images in either process.
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1000
              ] as CFDictionary),
              let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.85) else { return nil }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return name
        } catch { return nil }
    }
}
