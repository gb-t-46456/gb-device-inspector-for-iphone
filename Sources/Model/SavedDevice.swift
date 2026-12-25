import Foundation
import GBDeviceCoreKit

/// A device added to the iPhone inspector from a pairing QR code.
///
/// The QR payload already contains the LAN host, UDP port, DID and the
/// passcode settings needed for association, so the only secret persisted
/// later is the LTK / LTK ID derived by a successful association.
struct SavedDevice: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var host: String
    var port: UInt16
    var didHex: String
    var passcode: String
    var passcodeSourceRaw: UInt8
    var capability: UInt16
    var categoryID: String
    var categoryCodeHex: String
    var modelIDHex: String
    var productInfoQueryID: String
    var typeURN: String?
    var savedLTKHex: String?
    var savedLTKIDHex: String?
    var addedAt: Date
    var lastSeenAt: Date

    init(qr: GBDeviceQRCode) {
        let trimmedName = qr.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.id = UUID()
        self.name = trimmedName.isEmpty ? "\(qr.categoryID) Device" : trimmedName
        self.host = qr.host
        self.port = qr.port
        self.didHex = qr.did.hexString.uppercased()
        self.passcode = qr.passcode
        self.passcodeSourceRaw = qr.passcodeSource.rawValue
        self.capability = qr.capability
        self.categoryID = qr.categoryID
        self.categoryCodeHex = qr.categoryCode.hexString
        self.modelIDHex = qr.modelID.hexString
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
    /// preserving the local ID and any previously derived LTK. A different DID
    /// clears the saved LTK because it belongs to another device.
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
        capability = qr.capability
        categoryID = qr.categoryID
        categoryCodeHex = qr.categoryCode.hexString
        modelIDHex = qr.modelID.hexString
        productInfoQueryID = qr.productInfoQueryID
        typeURN = qr.typeURN
        lastSeenAt = now
    }
}
