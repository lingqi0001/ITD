import Foundation
import CryptoKit

/// JSON representation used at the Android wire boundary. Object key order is never significant.
indirect enum BackupJSON: Codable, Equatable, Hashable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([BackupJSON])
    case object([String: BackupJSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let i = try? c.decode(Int64.self) { self = .int(i) }
        else if let d = try? c.decode(Double.self) { self = .double(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([BackupJSON].self) { self = .array(a) }
        else if let o = try? c.decode([String: BackupJSON].self) { self = .object(o) }
        else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unsupported JSON value")) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    var object: [String: BackupJSON]? { if case .object(let v) = self { return v }; return nil }
    var array: [BackupJSON]? { if case .array(let v) = self { return v }; return nil }
    var string: String? { if case .string(let v) = self { return v }; return nil }
    var int: Int64? { if case .int(let v) = self { return v }; return nil }
    var bool: Bool? { if case .bool(let v) = self { return v }; return nil }

    subscript(key: String) -> BackupJSON? { object?[key] }

    /// Android canonical JSON: lexicographically sorted keys, no insignificant whitespace.
    var canonicalString: String {
        switch self {
        case .null: return "null"
        case .bool(let v): return v ? "true" : "false"
        case .int(let v): return String(v)
        case .double(let v): return v == 0 ? "0" : String(v)
        case .string(let v): return androidQuote(v)
        case .array(let v): return "[" + v.map(\.canonicalString).joined(separator: ",") + "]"
        case .object(let v): return "{" + v.keys.sorted().map { androidQuote($0) + ":" + v[$0]!.canonicalString }.joined(separator: ",") + "}"
        }
    }

    var digest: String { SHA256.hash(data: Data(canonicalString.utf8)).map { String(format: "%02x", $0) }.joined() }

    private func androidQuote(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if scalar.value < 0x20 { out += String(format: "\\u%04x", scalar.value) }
                else { out.unicodeScalars.append(scalar) }
            }
        }
        return out + "\""
    }
}

enum BackupJSONCodec {
    static let milliseconds: JSONEncoder.DateEncodingStrategy = .custom { date, encoder in
        var container = encoder.singleValueContainer()
        let raw = (date.timeIntervalSince1970 * 1000.0).rounded()
        let clamped = raw.isFinite ? min(max(raw, -9_000_000_000_000_000_000.0), 9_000_000_000_000_000_000.0) : 0.0
        try container.encode(Int64(clamped))
    }
    static let dateDecoder: JSONDecoder.DateDecodingStrategy = .millisecondsSince1970

    static func object<T: Encodable>(_ value: T, stripMedia: Bool = false) throws -> BackupJSON {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = milliseconds
        encoder.outputFormatting = .sortedKeys
        return try decoder().decode(BackupJSON.self, from: encoder.encode(value))
    }

    static func decode<T: Decodable>(_ value: BackupJSON, as type: T.Type) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = dateDecoder
        return try decoder.decode(type, from: JSONEncoder().encode(value))
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = dateDecoder
        return d
    }

    static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    /// Accepts Android's `Instant.toString()` (0–9 fractional digits, e.g. `…57.183087Z`), PocketBase's
    /// space-separated form (`2026-11-27 00:52:57.183Z`) and plain ISO-8601. ISO8601DateFormatter only
    /// handles millisecond fractions reliably, so the fraction is normalised to 3 digits first.
    static func parseISO(_ value: String) -> Date? {
        var text = value.trimmingCharacters(in: .whitespaces)
        if text.count > 10, text[text.index(text.startIndex, offsetBy: 10)] == " " {
            text.replaceSubrange(text.index(text.startIndex, offsetBy: 10)...text.index(text.startIndex, offsetBy: 10), with: "T")
        }
        if let dot = text.firstIndex(of: "."), let tzStart = text[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
            let digits = text[text.index(after: dot)..<tzStart]
            if !digits.isEmpty, digits.allSatisfy(\.isNumber) {
                let ms = String(digits.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
                text.replaceSubrange(text.index(after: dot)..<tzStart, with: ms)
            }
        }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    /// Turns Swift's generic "The data couldn't be read because it isn't in the correct format" into a
    /// message that names the offending field, e.g. `data.lists[2].colorArgb: expected Int32`.
    static func describe(_ error: Error) -> Error {
        guard let decoding = error as? DecodingError else { return error }
        func path(_ ctx: DecodingError.Context) -> String {
            let p = ctx.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
            return p.hasPrefix(".") ? String(p.dropFirst()) : (p.isEmpty ? "(root)" : p)
        }
        switch decoding {
        case .typeMismatch(let type, let ctx): return BackupError("\(path(ctx)): expected \(type)")
        case .valueNotFound(let type, let ctx): return BackupError("\(path(ctx)): missing \(type) value")
        case .keyNotFound(let key, let ctx):
            let base = path(ctx)
            return BackupError("\(base == "(root)" ? "" : base + ".")\(key.stringValue): missing field")
        case .dataCorrupted(let ctx): return BackupError("\(path(ctx)): \(ctx.debugDescription)")
        @unknown default: return error
        }
    }
}

struct BackupError: LocalizedError {
    let message: String
    /// Messages are English keys; look them up so the alert follows the app language.
    var errorDescription: String? { AppLanguage.stringsBundle.localizedString(forKey: message, value: message, table: nil) }
    init(_ message: String) { self.message = message }
}
