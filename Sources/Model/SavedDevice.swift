import Foundation
import GBDeviceCoreKit
import GBInspectorKit

/// A device added to the iPhone inspector from a pairing QR code.
///
/// The current QR payload carries only the LAN host, UDP port, DID, pairing
/// passcode settings and an optional name. Model / category / product-info
/// metadata are filled in from plaintext product info after connecting.
struct SavedDevice: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var host: String
    var port: UInt16
    var didHex: String
    var passcode: String
    var passcodeSourceRaw: UInt8
    var capability: UInt16?
    var categoryID: String?
    var categoryCodeHex: String?
    var modelIDHex: String?
    var productInfoQueryID: String?
    var typeURN: String?
    var savedLTKHex: String?
    var savedLTKIDHex: String?
    var addedAt: Date
    var lastSeenAt: Date

    init(qr: GBDeviceQRCode) {
        let trimmedName = qr.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let didHex = qr.did.hexString.uppercased()
        self.id = UUID()
        self.name = trimmedName.isEmpty ? "GB Device \(didHex.suffix(4))" : trimmedName
        self.host = qr.host
        self.port = qr.port
        self.didHex = didHex
        self.passcode = qr.passcode
        self.passcodeSourceRaw = qr.passcodeSource.rawValue
        self.capability = qr.capability
        self.categoryID = qr.categoryID
        self.categoryCodeHex = qr.categoryCode?.hexString
        self.modelIDHex = qr.modelID?.hexString
        self.productInfoQueryID = qr.productInfoQueryID
        self.typeURN = qr.typeURN
        self.savedLTKHex = nil
        self.savedLTKIDHex = nil
        let now = Date()
        self.addedAt = now
        self.lastSeenAt = now
    }

    var passcodeSource: GBPasscodeSource {
        GBPasscodeSource(rawValue: passcodeSourceRaw) ?? .staticPasscode
    }

    var hasSavedLTK: Bool {
        if let hex = savedLTKHex, let data = Data(hex: hex), data.count == 16 { return true }
        return false
    }

    /// Refreshes connection and pairing fields from a re-scanned QR code while
    /// preserving the local ID, previously learned product metadata and any
    /// derived LTK. A different DID clears the saved LTK because it belongs to
    /// another device.
    mutating func update(from qr: GBDeviceQRCode, now: Date = Date()) {
        let newDID = qr.did.hexString.uppercased()
        if newDID.caseInsensitiveCompare(didHex) != .orderedSame {
            savedLTKHex = nil
            savedLTKIDHex = nil
        }
        if let trimmedName = qr.name?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedName.isEmpty {
            name = trimmedName
        }
        host = qr.host
        port = qr.port
        didHex = newDID
        passcode = qr.passcode
        passcodeSourceRaw = qr.passcodeSource.rawValue
        if let capability = qr.capability { self.capability = capability }
        if let categoryID = qr.categoryID { self.categoryID = categoryID }
        if let categoryCode = qr.categoryCode { categoryCodeHex = categoryCode.hexString }
        if let modelID = qr.modelID { modelIDHex = modelID.hexString }
        if let productInfoQueryID = qr.productInfoQueryID { self.productInfoQueryID = productInfoQueryID }
        if let typeURN = qr.typeURN, !typeURN.isEmpty { self.typeURN = typeURN }
        lastSeenAt = now
    }

    /// Updates model / category / product-info metadata learned from a
    /// plaintext ProductInfoResponse after connecting.
    mutating func update(fromProductInfo info: GBProductInfo, now: Date = Date()) {
        modelIDHex = info.modelIDHex
        categoryCodeHex = info.categoryCode.hexString
        productInfoQueryID = info.productInfoQueryID
        if categoryID == nil {
            categoryID = Self.categoryID(fromCategoryCode: info.categoryCode)
        }
        lastSeenAt = now
    }

    private static func categoryID(fromCategoryCode data: Data) -> String? {
        guard data.count >= 2 else { return nil }
        let bytes = [data[data.startIndex], data[data.startIndex + 1]]
        guard bytes.allSatisfy({ byte in
            (byte >= 0x30 && byte <= 0x39)
                || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A)
        }) else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }
}
