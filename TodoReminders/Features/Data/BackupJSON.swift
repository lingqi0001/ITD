import Foundation
import CryptoKit

/// JSON representation used at the Android wire boundary. Object key order is never significant.
indirect enum BackupJSON: Codable, Equatable {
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

    static func parseISO(_ value: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

struct BackupError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}
