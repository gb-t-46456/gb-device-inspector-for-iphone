import Foundation
import GBDeviceCoreKit
import GBInspectorKit

/// A device added to the iPhone inspector from a pairing QR code.
///
/// Appendix E.1 QR payloads carry the vendor/brand/description codes,
/// capability, product info query ID and E.1.7 static passcode; the LAN host
/// and full DID come from the optional `m` vendor extension. Legacy QR payloads
/// may additionally carry category/model/type metadata. Model and category
/// details are also refreshed from plaintext product info after connecting.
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
    var formatVersion: UInt8?
    var vendorIDHex: String?
    var brandID: String?
    var descriptionCodeHex: String?
    var savedLTKHex: String?
    var savedLTKIDHex: String?
    var addedAt: Date
    var lastSeenAt: Date
    /// Transport used to reach the device: `udp` (LAN) or `ble`.
    /// Nil records written before BLE support are treated as `udp`.
    var transportKindRaw: String?
    /// CoreBluetooth peripheral identifier (UUID string) for BLE devices.
    var bleIdentifier: String?
    /// Last advertised local name seen over BLE.
    var bleName: String?

    enum TransportKind: String, Codable {
        case udp
        case ble
    }

    init(qr: GBDeviceQRCode) {
        let didHex = qr.did.hexString.uppercased()
        self.id = UUID()
        self.name = Self.defaultName(forDIDHex: didHex)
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
        self.formatVersion = qr.formatVersion
        self.vendorIDHex = qr.vendorID?.hexString.uppercased()
        self.brandID = qr.brandID
        self.descriptionCodeHex = qr.descriptionCode?.hexString.uppercased()
        self.savedLTKHex = nil
        self.savedLTKIDHex = nil
        let now = Date()
        self.addedAt = now
        self.lastSeenAt = now
        self.transportKindRaw = TransportKind.udp.rawValue
        self.bleIdentifier = nil
        self.bleName = nil
    }

    init(
        bleAdvertisement advertisement: GBBLEAdvertisement,
        identifier: String,
        name: String?,
        passcode: String,
        passcodeSource: GBPasscodeSource,
        now: Date = Date()
    ) {
        let didHex = advertisement.deviceID.hexString.uppercased()
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.id = UUID()
        self.name = trimmedName.isEmpty ? Self.defaultName(forDIDHex: didHex) : trimmedName
        self.host = ""
        self.port = 0
        self.didHex = didHex
        self.passcode = passcode
        self.passcodeSourceRaw = passcodeSource.rawValue
        self.capability = advertisement.capability
        self.categoryID = advertisement.categoryID
        self.categoryCodeHex = nil
        self.modelIDHex = nil
        self.productInfoQueryID = advertisement.productInfoQueryID
        self.typeURN = nil
        self.formatVersion = nil
        self.vendorIDHex = Data(advertisement.deviceID.prefix(3)).hexString.uppercased()
        self.brandID = advertisement.brandID
        self.descriptionCodeHex = Data(advertisement.descriptionCode.utf8).hexString.uppercased()
        self.savedLTKHex = nil
        self.savedLTKIDHex = nil
        self.addedAt = now
        self.lastSeenAt = now
        self.transportKindRaw = TransportKind.ble.rawValue
        self.bleIdentifier = identifier
        self.bleName = trimmedName.isEmpty ? nil : trimmedName
    }

    var transportKind: TransportKind {
        guard let transportKindRaw, let kind = TransportKind(rawValue: transportKindRaw) else {
            return .udp
        }
        return kind
    }

    var isBLE: Bool { transportKind == .ble }

    var hasBLEIdentifier: Bool {
        !(bleIdentifier ?? "").isEmpty
    }

    var endpointText: String {
        if isBLE {
            let identifier = bleIdentifier ?? ""
            return identifier.isEmpty ? "BLE" : "BLE · \(identifier)"
        }
        return "\(host):\(port)"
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
        if let formatVersion = qr.formatVersion { self.formatVersion = formatVersion }
        if let vendorID = qr.vendorID { vendorIDHex = vendorID.hexString.uppercased() }
        if let brandID = qr.brandID { self.brandID = brandID }
        if let descriptionCode = qr.descriptionCode { descriptionCodeHex = descriptionCode.hexString.uppercased() }
        lastSeenAt = now
    }

    /// Refreshes BLE advertisement metadata while preserving the local ID,
    /// saved name, credentials and any derived LTK. A different DID clears the
    /// saved LTK because it belongs to another device.
    mutating func update(
        fromBLEAdvertisement advertisement: GBBLEAdvertisement,
        identifier: String,
        name: String?,
        now: Date = Date()
    ) {
        let newDID = advertisement.deviceID.hexString.uppercased()
        if newDID.caseInsensitiveCompare(didHex) != .orderedSame {
            savedLTKHex = nil
            savedLTKIDHex = nil
            didHex = newDID
        }
        capability = advertisement.capability
        categoryID = advertisement.categoryID
        if !advertisement.brandID.isEmpty { brandID = advertisement.brandID }
        descriptionCodeHex = Data(advertisement.descriptionCode.utf8).hexString.uppercased()
        if let productInfoQueryID = advertisement.productInfoQueryID {
            self.productInfoQueryID = productInfoQueryID
        }
        if vendorIDHex == nil {
            vendorIDHex = Data(advertisement.deviceID.prefix(3)).hexString.uppercased()
        }
        transportKindRaw = TransportKind.ble.rawValue
        bleIdentifier = identifier
        if let name {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { bleName = trimmed }
        }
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

    static func defaultName(forDIDHex didHex: String) -> String {
        "GB Device \(didHex.suffix(4).uppercased())"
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
