import Foundation
import GBDeviceCoreKit
import GBInspectorKit

struct InspectorTarget: Equatable, Identifiable {
    var id: String
    var title: String
    var host: String
    var port: UInt16
    var deviceDIDHex: String?
    var isAssociatedService: Bool
    var transportKind: InspectorTransportKind = .udp
    var bleIdentifier: String?
    var savedDeviceID: UUID?

    var isBLE: Bool { transportKind == .ble }
}

enum InspectorFormatters {
    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    static func time(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }

    static func dateTime(_ date: Date) -> String {
        dateTimeFormatter.string(from: date)
    }

    static func hex(_ data: Data?) -> String {
        guard let data, !data.isEmpty else { return "—" }
        return data.hexString
    }

    static func bytes(_ count: Int) -> String {
        if count < 1024 { return "\(count) B" }
        return String(format: "%.1f KB", Double(count) / 1024.0)
    }

    static func milliseconds(_ interval: TimeInterval) -> String {
        String(format: "%.0f ms", interval * 1000)
    }

    static func utc(_ value: UInt32) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(value))
        return "\(value) · \(dateTimeFormatter.string(from: date))"
    }

    /// Normalizes a DID hex string, returning nil when it is not 11 bytes.
    static func validDIDHex(_ text: String) -> String? {
        let stripped = text.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
        guard stripped.count == 22, Data(hex: stripped)?.count == 11 else { return nil }
        return stripped.uppercased()
    }

    /// Parses a raw hex string (allows whitespace and `0x` prefixes).
    static func parseHex(_ text: String) -> Data? {
        let cleaned = text
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
            .filter { !$0.isWhitespace }
        guard cleaned.count % 2 == 0 else { return nil }
        return Data(hex: cleaned)
    }
}

/// Converts between text fields and GB property values for the inspector UI.
enum GBValueInput {
    static func parse(format: GBFormat, text: String) -> GBValue? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch format {
        case .bool:
            switch trimmed.lowercased() {
            case "true", "1", "on", "yes": return .bool(true)
            case "false", "0", "off", "no": return .bool(false)
            default: return nil
            }
        case .uint8, .uint16, .uint32, .bitmask8, .bitmask16:
            return UInt64(trimmed).map { .unsigned($0) }
        case .int8, .int16, .int32, .scaled16, .scaled32:
            return Int64(trimmed).map { .signed($0) }
        case .string:
            return .string(text)
        case .uint8Array:
            if trimmed.isEmpty { return .data(Data()) }
            return InspectorFormatters.parseHex(trimmed).map { .data($0) }
        }
    }

    static func rawString(format: GBFormat, value: GBValue) -> String {
        switch format {
        case .string:
            return value.stringValue ?? ""
        case .uint8Array:
            if case .data(let data) = value { return data.hexString }
            return ""
        default:
            if format == .scaled16 || format == .scaled32 {
                return value.int64Value.map(String.init) ?? ""
            }
            if let unsigned = value.uint64Value, format != .int8, format != .int16, format != .int32 {
                return String(unsigned)
            }
            return value.int64Value.map(String.init) ?? value.displayText
        }
    }

    static func placeholder(format: GBFormat) -> String {
        switch format {
        case .bool: return L("true / false", "true / false")
        case .uint8Array: return L("hex bytes", "十六进制字节", "十六進制位元組")
        case .string: return L("text", "文本", "文字")
        case .scaled16, .scaled32: return L("raw integer", "原始整数值", "原始整數值")
        default: return L("value", "数值", "數值")
        }
    }
}
