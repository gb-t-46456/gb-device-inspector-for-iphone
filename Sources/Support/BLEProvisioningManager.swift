import Foundation
import CoreBluetooth
import GBDeviceCoreKit
import GBInspectorKit

/// One GB device discovered from a BLE legacy advertisement carrying the
/// 0xFFF0 service data (Part 1 §7.1.5 / §8.1 BLE advertisement).
struct BLEDiscoveredDevice: Identifiable, Equatable {
    let id: String
    var name: String
    var advertisement: GBBLEAdvertisement
    var rssi: Int
    var lastSeen: Date

    var didHex: String {
        advertisement.deviceID.hexString.uppercased()
    }

    /// Capability bit 11: 1 means the device is associated / not configurable.
    var isNotConfigurable: Bool {
        advertisement.capability & GBDeviceCapability.notConfigurable != 0
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return SavedDevice.defaultName(forDIDHex: didHex)
    }
}

enum BLEProvisioningError: LocalizedError {
    case busy
    case bluetoothUnavailable(BLEProvisioningManager.Availability)
    case connectTimeout
    case connectFailed(String?)
    case disconnected(String?)
    case serviceNotFound
    case characteristicNotFound
    case notifyUnsupported
    case notifyFailed(String?)
    case notConnected
    case cancelled

    var errorDescription: String? {
        switch self {
        case .busy:
            return L(
                "Another BLE connection attempt is already in progress.",
                "另一个 BLE 连接操作正在进行中。",
                "另一個 BLE 連線操作正在進行中。"
            )
        case .bluetoothUnavailable(let availability):
            return L(
                "Bluetooth is unavailable: \(availability.localizedTitle).",
                "蓝牙不可用：\(availability.localizedTitle)。",
                "藍牙不可用：\(availability.localizedTitle)。"
            )
        case .connectTimeout:
            return L(
                "Timed out connecting to the BLE device.",
                "连接 BLE 设备超时。",
                "連線 BLE 裝置逾時。"
            )
        case .connectFailed(let detail):
            if let detail, !detail.isEmpty {
                return L(
                    "Failed to connect to the BLE device: \(detail)",
                    "连接 BLE 设备失败：\(detail)",
                    "連線 BLE 裝置失敗：\(detail)"
                )
            }
            return L(
                "Failed to connect to the BLE device.",
                "连接 BLE 设备失败。",
                "連線 BLE 裝置失敗。"
            )
        case .disconnected(let detail):
            if let detail, !detail.isEmpty {
                return L(
                    "BLE disconnected before the connection was ready: \(detail)",
                    "BLE 在连接就绪前断开：\(detail)",
                    "BLE 在連線就緒前中斷：\(detail)"
                )
            }
            return L(
                "BLE disconnected before the connection was ready.",
                "BLE 在连接就绪前断开。",
                "BLE 在連線就緒前中斷。"
            )
        case .serviceNotFound:
            return L(
                "The BLE device does not expose the GB provisioning service (0xFFF0).",
                "该 BLE 设备未提供 GB 配网服务（0xFFF0）。",
                "該 BLE 裝置未提供 GB 配網服務（0xFFF0）。"
            )
        case .characteristicNotFound:
            return L(
                "The BLE device is missing the GB provisioning characteristics (0xFFF1/0xFFF2).",
                "该 BLE 设备缺少 GB 配网特征（0xFFF1/0xFFF2）。",
                "該 BLE 裝置缺少 GB 配網特徵（0xFFF1/0xFFF2）。"
            )
        case .notifyUnsupported:
            return L(
                "The BLE device does not support notifications on 0xFFF1.",
                "该 BLE 设备的 0xFFF1 特征不支持通知。",
                "該 BLE 裝置的 0xFFF1 特徵不支援通知。"
            )
        case .notifyFailed(let detail):
            if let detail, !detail.isEmpty {
                return L(
                    "Failed to enable BLE notifications: \(detail)",
                    "启用 BLE 通知失败：\(detail)",
                    "啟用 BLE 通知失敗：\(detail)"
                )
            }
            return L(
                "Failed to enable BLE notifications.",
                "启用 BLE 通知失败。",
                "啟用 BLE 通知失敗。"
            )
        case .notConnected:
            return L(
                "No BLE device is connected.",
                "当前没有已连接的 BLE 设备。",
                "目前沒有已連線的 BLE 裝置。"
            )
        case .cancelled:
            return L(
                "BLE connection cancelled.",
                "BLE 连接已取消。",
                "BLE 連線已取消。"
            )
        }
    }
}

/// CoreBluetooth central manager for GB BLE provisioning.
///
/// The central is created lazily so launching the app does not trigger the
/// Bluetooth permission prompt. Each GATT write on 0xFFF2 and notification on
/// 0xFFF1 carries one complete GB transport frame; the application MSS is
/// derived from the negotiated ATT MTU (`max(23, ATT_MTU) - 7`).
final class BLEProvisioningManager: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum Availability: Equatable {
        case unknown
        case poweredOff
        case unauthorized
        case unsupported
        case resetting
        case poweredOn

        var localizedTitle: String {
            switch self {
            case .unknown:
                return L("Unknown", "未知", "未知")
            case .poweredOff:
                return L("Bluetooth is off", "蓝牙已关闭", "藍牙已關閉")
            case .unauthorized:
                return L("Bluetooth permission denied", "蓝牙权限被拒绝", "藍牙權限被拒絕")
            case .unsupported:
                return L("Bluetooth is not supported on this device", "此设备不支持蓝牙", "此裝置不支援藍牙")
            case .resetting:
                return L("Bluetooth is resetting", "蓝牙正在重置", "藍牙正在重置")
            case .poweredOn:
                return L("Bluetooth is ready", "蓝牙已就绪", "藍牙已就緒")
            }
        }

        var logLabel: String {
            switch self {
            case .unknown: return "unknown"
            case .poweredOff: return "poweredOff"
            case .unauthorized: return "unauthorized"
            case .unsupported: return "unsupported"
            case .resetting: return "resetting"
            case .poweredOn: return "poweredOn"
            }
        }
    }

    private static let serviceUUID = CBUUID(string: "FFF0")
    private static let notifyUUID = CBUUID(string: "FFF1")
    private static let writeUUID = CBUUID(string: "FFF2")

    private struct PendingConnect {
        let identifier: String
        let continuation: CheckedContinuation<UInt16, Error>
        let timeout: DispatchWorkItem
    }

    private let logger: InspectorLogger

    /// Delivered on the main queue.
    var onDevicesChanged: (([BLEDiscoveredDevice], Bool) -> Void)?
    var onAvailabilityChanged: ((Availability) -> Void)?
    var onFrame: ((Data) -> Void)?
    var onATTMutated: ((UInt16, String) -> Void)?
    var onDisconnected: ((String, String?) -> Void)?

    private var central: CBCentralManager?
    private(set) var availability: Availability = .unknown
    private(set) var isScanRequested = false
    private(set) var isScanning = false
    private var devices: [String: BLEDiscoveredDevice] = [:]
    private var peripherals: [String: CBPeripheral] = [:]

    private var pendingConnect: PendingConnect?
    private var pendingConnectStarted = false
    private var connectingPeripheral: CBPeripheral?

    private var activePeripheral: CBPeripheral?
    private(set) var activeIdentifier: String?
    private(set) var activeName: String?
    private var notifyCharacteristic: CBCharacteristic?
    private var writeCharacteristic: CBCharacteristic?
    private var isReady = false
    private var outboundQueue: [Data] = []
    private var awaitingWriteResponse = false
    private var reportedAttMTU: UInt16?

    private var intentionalDisconnects: Set<String> = []

    init(logger: InspectorLogger) {
        self.logger = logger
        super.init()
    }

    // MARK: - Public API (call from the main thread)

    func startScan() {
        if Thread.isMainThread {
            startScanOnMain()
        } else {
            DispatchQueue.main.async { [weak self] in self?.startScanOnMain() }
        }
    }

    func stopScan() {
        if Thread.isMainThread {
            stopScanOnMain()
        } else {
            DispatchQueue.main.async { [weak self] in self?.stopScanOnMain() }
        }
    }

    /// Connects to a discovered or system-known peripheral and enables
    /// 0xFFF1 notifications. Returns the negotiated ATT MTU.
    func connect(identifier: String, timeout: TimeInterval = 15) async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            let begin: () -> Void = { [weak self] in
                guard let self else {
                    continuation.resume(throwing: BLEProvisioningError.cancelled)
                    return
                }
                self.beginConnect(identifier: identifier, timeout: timeout, continuation: continuation)
            }
            if Thread.isMainThread {
                begin()
            } else {
                DispatchQueue.main.async {
                    begin()
                }
            }
        }
    }

    /// Sends one complete encoded transport frame over 0xFFF2.
    func sendFrame(_ data: Data) {
        if Thread.isMainThread {
            sendFrameOnMain(data)
        } else {
            DispatchQueue.main.async { [weak self] in self?.sendFrameOnMain(data) }
        }
    }

    func disconnect() {
        if Thread.isMainThread {
            disconnectOnMain()
        } else {
            DispatchQueue.main.async { [weak self] in self?.disconnectOnMain() }
        }
    }

    func currentAttMTU() -> UInt16? {
        reportedAttMTU
    }

    // MARK: - Scanning

    private func startScanOnMain() {
        isScanRequested = true
        ensureCentral()
        guard availability == .poweredOn else {
            logger.log(
                .info,
                .system,
                "BLE scan requested",
                "state=\(availability.logLabel)"
            )
            if availability != .unknown {
                logger.log(
                    .warning,
                    .system,
                    "BLE scan waiting for Bluetooth",
                    "state=\(availability.logLabel)"
                )
            }
            return
        }
        if pendingConnect != nil && !pendingConnectStarted {
            startPendingConnectIfPossible()
        } else if pendingConnect == nil {
            startScanInternal()
        }
    }

    private func stopScanOnMain() {
        isScanRequested = false
        // A pending connection may still be scanning to locate its target.
        if pendingConnectStarted && connectingPeripheral == nil {
            logger.log(.info, .transport, "BLE scan paused (connect in progress)", "identifier=\(pendingConnect?.identifier ?? "-")")
            return
        }
        stopScanInternal()
        logger.log(.info, .transport, "BLE scan stopped", "")
    }

    private func startScanInternal() {
        guard !isScanning, availability == .poweredOn, let central else { return }
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        isScanning = true
        logger.log(.info, .transport, "BLE scan started", "filter=0xFFF0 service data")
        notifyDevices()
    }

    private func stopScanInternal() {
        guard isScanning else { return }
        central?.stopScan()
        isScanning = false
        notifyDevices()
    }

    private func notifyDevices() {
        let sorted = devices.values.sorted { lhs, rhs in
            if lhs.rssi != rhs.rssi { return lhs.rssi > rhs.rssi }
            if lhs.displayName != rhs.displayName { return lhs.displayName < rhs.displayName }
            return lhs.id < rhs.id
        }
        onDevicesChanged?(sorted, isScanning)
    }

    // MARK: - Connection

    private func ensureCentral() {
        guard central == nil else { return }
        central = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [CBCentralManagerOptionShowPowerAlertKey: false]
        )
    }

    private func beginConnect(
        identifier: String,
        timeout: TimeInterval,
        continuation: CheckedContinuation<UInt16, Error>
    ) {
        if pendingConnect != nil {
            continuation.resume(throwing: BLEProvisioningError.busy)
            return
        }
        if activeIdentifier != nil {
            disconnectOnMain()
        }
        let timeoutItem = DispatchWorkItem { [weak self] in
            guard let self, let pending = self.pendingConnect, pending.identifier == identifier else { return }
            self.logger.log(.warning, .transport, "BLE connect timeout", "identifier=\(identifier) timeout=\(Int(timeout))s")
            self.failPendingConnect(BLEProvisioningError.connectTimeout)
        }
        pendingConnect = PendingConnect(
            identifier: identifier,
            continuation: continuation,
            timeout: timeoutItem
        )
        pendingConnectStarted = false
        connectingPeripheral = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1, timeout), execute: timeoutItem)

        ensureCentral()
        switch mapState(central?.state ?? .unknown) {
        case .poweredOn:
            if availability != .poweredOn {
                availability = .poweredOn
                onAvailabilityChanged?(.poweredOn)
            }
            startPendingConnectIfPossible()
        case .unknown:
            // Wait for centralManagerDidUpdateState.
            break
        case let other:
            availability = other
            onAvailabilityChanged?(other)
            failPendingConnect(BLEProvisioningError.bluetoothUnavailable(other))
        }
    }

    private func startPendingConnectIfPossible() {
        guard let pending = pendingConnect, !pendingConnectStarted, availability == .poweredOn else { return }
        pendingConnectStarted = true
        logger.log(.info, .transport, "BLE connecting", "identifier=\(pending.identifier)")
        if let peripheral = retrievePeripheral(identifier: pending.identifier) {
            beginGATTConnect(peripheral)
        } else {
            startScanInternal()
        }
    }

    private func retrievePeripheral(identifier: String) -> CBPeripheral? {
        if let cached = peripherals[identifier] {
            return cached
        }
        guard let uuid = UUID(uuidString: identifier), let central else { return nil }
        if let known = central.retrievePeripherals(withIdentifiers: [uuid]).first {
            peripherals[identifier] = known
            return known
        }
        return nil
    }

    private func beginGATTConnect(_ peripheral: CBPeripheral) {
        guard let pending = pendingConnect,
              pending.identifier == peripheral.identifier.uuidString,
              pendingConnectStarted,
              connectingPeripheral == nil else { return }
        connectingPeripheral = peripheral
        peripheral.delegate = self
        logger.log(.info, .transport, "BLE GATT connect", "identifier=\(pending.identifier)")
        central?.connect(peripheral, options: nil)
    }

    private func finishPendingConnect(_ result: Result<UInt16, Error>) {
        guard let pending = pendingConnect else { return }
        pendingConnect = nil
        pendingConnectStarted = false
        pending.timeout.cancel()
        pending.continuation.resume(with: result)
    }

    private func failPendingConnect(_ error: Error, cancelPeripheral: Bool = true) {
        guard let pending = pendingConnect else { return }
        let identifier = pending.identifier
        let connecting = connectingPeripheral
        connectingPeripheral = nil
        finishPendingConnect(.failure(error))
        if cancelPeripheral, let connecting, connecting.identifier.uuidString == identifier, connecting.state != .disconnected {
            intentionalDisconnects.insert(identifier)
            central?.cancelPeripheralConnection(connecting)
        }
        if isReady {
            resetGATTState()
        }
        if pendingConnect == nil {
            if isScanRequested && availability == .poweredOn {
                startScanInternal()
            } else if !isScanRequested && connecting == nil && isScanning {
                stopScanInternal()
            }
        }
    }

    private func finishReady(for peripheral: CBPeripheral) {
        guard let pending = pendingConnect, pending.identifier == peripheral.identifier.uuidString else {
            return
        }
        let attMTU = computeAttMTU(for: peripheral)
        activePeripheral = peripheral
        activeIdentifier = pending.identifier
        activeName = peripheral.name ?? devices[pending.identifier]?.name
        isReady = true
        reportedAttMTU = attMTU
        connectingPeripheral = nil
        outboundQueue.removeAll()
        awaitingWriteResponse = false
        let mss = GBStackConstants.bleMSS(forAttMTU: attMTU)
        logger.log(
            .info,
            .transport,
            "BLE ready",
            "identifier=\(pending.identifier) attMTU=\(attMTU) mss=\(mss) write=\(writeCharacteristic?.properties.contains(.writeWithoutResponse) == true ? "withoutResponse" : "withResponse")"
        )
        finishPendingConnect(.success(attMTU))
    }

    private func resetGATTState() {
        notifyCharacteristic = nil
        writeCharacteristic = nil
        isReady = false
        outboundQueue.removeAll()
        awaitingWriteResponse = false
        reportedAttMTU = nil
        activePeripheral = nil
        activeIdentifier = nil
        activeName = nil
        connectingPeripheral = nil
    }

    private func disconnectOnMain() {
        if pendingConnect != nil {
            logger.log(
                .info,
                .transport,
                "BLE connect cancelled",
                "identifier=\(pendingConnect?.identifier ?? "-")"
            )
            failPendingConnect(BLEProvisioningError.cancelled)
        }
        if let peripheral = activePeripheral, let identifier = activeIdentifier {
            logger.log(.info, .transport, "BLE disconnecting", "identifier=\(identifier)")
            intentionalDisconnects.insert(identifier)
            resetGATTState()
            central?.cancelPeripheralConnection(peripheral)
            if isScanRequested && availability == .poweredOn {
                startScanInternal()
            }
        } else if let connecting = connectingPeripheral {
            let identifier = connecting.identifier.uuidString
            intentionalDisconnects.insert(identifier)
            connectingPeripheral = nil
            central?.cancelPeripheralConnection(connecting)
        }
    }

    // MARK: - ATT MTU and writes

    private func computeAttMTU(for peripheral: CBPeripheral) -> UInt16 {
        let writeType: CBCharacteristicWriteType = preferredWriteType(for: peripheral)
        let maxWrite = peripheral.maximumWriteValueLength(for: writeType)
        // ATT payload = ATT_MTU - 3. CoreBluetooth reports the maximum value
        // length for a characteristic write.
        let mtu = maxWrite > 0 ? maxWrite + 3 : Int(GBStackConstants.bleMinimumAttMTU)
        let clamped = min(max(mtu, Int(GBStackConstants.bleMinimumAttMTU)), 517)
        return UInt16(clamping: clamped)
    }

    private func preferredWriteType(for peripheral: CBPeripheral) -> CBCharacteristicWriteType {
        if let characteristic = writeCharacteristic ?? peripheral.services?
            .first(where: { $0.uuid == Self.serviceUUID })?
            .characteristics?
            .first(where: { $0.uuid == Self.writeUUID }) {
            return characteristic.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        }
        return .withoutResponse
    }

    private func maybeReportUpdatedMTU(for peripheral: CBPeripheral) {
        let mtu = computeAttMTU(for: peripheral)
        guard mtu != reportedAttMTU else { return }
        reportedAttMTU = mtu
        guard let identifier = activeIdentifier else { return }
        logger.log(
            .info,
            .transport,
            "BLE ATT MTU updated",
            "identifier=\(identifier) attMTU=\(mtu) mss=\(GBStackConstants.bleMSS(forAttMTU: mtu))"
        )
        onATTMutated?(mtu, identifier)
    }

    private func sendFrameOnMain(_ data: Data) {
        guard isReady, let peripheral = activePeripheral, let characteristic = writeCharacteristic else {
            logger.log(
                .warning,
                .transport,
                "Drop BLE TX frame",
                "bytes=\(data.count) identifier=\(activeIdentifier ?? "-") ready=\(isReady)"
            )
            return
        }
        maybeReportUpdatedMTU(for: peripheral)
        let writeType: CBCharacteristicWriteType = characteristic.properties.contains(.writeWithoutResponse)
            ? .withoutResponse
            : .withResponse
        let maxLength = peripheral.maximumWriteValueLength(for: writeType)
        if maxLength > 0 && data.count > maxLength {
            logger.log(
                .error,
                .transport,
                "Drop oversized BLE TX frame",
                "bytes=\(data.count) max=\(maxLength) identifier=\(activeIdentifier ?? "-")"
            )
            return
        }
        outboundQueue.append(data)
        drainWrites()
    }

    private func drainWrites() {
        guard isReady, let peripheral = activePeripheral, let characteristic = writeCharacteristic else { return }
        if characteristic.properties.contains(.writeWithoutResponse) {
            while !outboundQueue.isEmpty && peripheral.canSendWriteWithoutResponse {
                let frame = outboundQueue.removeFirst()
                peripheral.writeValue(frame, for: characteristic, type: .withoutResponse)
            }
        } else {
            guard !awaitingWriteResponse, !outboundQueue.isEmpty else { return }
            let frame = outboundQueue.removeFirst()
            awaitingWriteResponse = true
            peripheral.writeValue(frame, for: characteristic, type: .withResponse)
        }
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let newAvailability = mapState(central.state)
        let changed = newAvailability != availability
        availability = newAvailability
        if changed {
            logger.log(
                newAvailability == .poweredOn ? .info : .warning,
                .system,
                "BLE state changed",
                "state=\(newAvailability.logLabel)"
            )
            onAvailabilityChanged?(newAvailability)
        }
        switch newAvailability {
        case .poweredOn:
            if pendingConnect != nil && !pendingConnectStarted {
                startPendingConnectIfPossible()
            } else if isScanRequested && pendingConnect == nil {
                startScanInternal()
            }
        default:
            if isScanning {
                central.stopScan()
                isScanning = false
            }
            devices.removeAll()
            peripherals.removeAll()
            notifyDevices()
            if pendingConnect != nil {
                failPendingConnect(BLEProvisioningError.bluetoothUnavailable(newAvailability))
            }
            if let peripheral = activePeripheral, let identifier = activeIdentifier {
                resetGATTState()
                intentionalDisconnects.insert(identifier)
                central.cancelPeripheralConnection(peripheral)
                onDisconnected?(identifier, newAvailability.localizedTitle)
            }
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let identifier = peripheral.identifier.uuidString
        peripherals[identifier] = peripheral
        let advertisedName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let advertisement = Self.parseAdvertisement(from: advertisementData) {
            let didHex = advertisement.deviceID.hexString.uppercased()
            let fallbackName = SavedDevice.defaultName(forDIDHex: didHex)
            let name: String
            if let advertisedName, !advertisedName.isEmpty {
                name = advertisedName
            } else if let peripheralName = peripheral.name, !peripheralName.isEmpty {
                name = peripheralName
            } else {
                name = fallbackName
            }
            let rssi = RSSI.intValue
            let updated = BLEDiscoveredDevice(
                id: identifier,
                name: name,
                advertisement: advertisement,
                rssi: rssi,
                lastSeen: Date()
            )
            let previous = devices[identifier]
            devices[identifier] = updated
            if previous == nil {
                logger.log(
                    .info,
                    .transport,
                    "BLE device discovered",
                    "name=\(name) did=\(didHex) identifier=\(identifier) rssi=\(rssi) capability=0x\(String(format: "%04X", advertisement.capability))"
                )
                notifyDevices()
            } else if let previous,
                      previous.advertisement != advertisement
                        || previous.name != name
                        || abs(previous.rssi - rssi) >= 5 {
                notifyDevices()
            }
        }

        // If this advertisement is the target of a pending connect, connect
        // immediately as soon as it is seen.
        if let pending = pendingConnect,
           pending.identifier == identifier,
           pendingConnectStarted,
           connectingPeripheral == nil {
            if isScanning {
                stopScanInternal()
            }
            beginGATTConnect(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let identifier = peripheral.identifier.uuidString
        guard let pending = pendingConnect, pending.identifier == identifier else {
            intentionalDisconnects.insert(identifier)
            central.cancelPeripheralConnection(peripheral)
            return
        }
        logger.log(.info, .transport, "BLE peripheral connected", "identifier=\(identifier)")
        peripheral.delegate = self
        peripheral.discoverServices([Self.serviceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let identifier = peripheral.identifier.uuidString
        logger.log(
            .warning,
            .transport,
            "BLE connect failed",
            "identifier=\(identifier) error=\(error?.localizedDescription ?? "-")"
        )
        if pendingConnect?.identifier == identifier {
            failPendingConnect(
                BLEProvisioningError.connectFailed(error?.localizedDescription),
                cancelPeripheral: false
            )
        }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let identifier = peripheral.identifier.uuidString
        if intentionalDisconnects.remove(identifier) != nil {
            logger.log(.debug, .transport, "BLE disconnected", "identifier=\(identifier) intentional=true")
            if activeIdentifier == identifier {
                resetGATTState()
            }
            if isScanRequested && availability == .poweredOn && pendingConnect == nil {
                startScanInternal()
            }
            return
        }
        logger.log(
            .warning,
            .transport,
            "BLE connection lost",
            "identifier=\(identifier) error=\(error?.localizedDescription ?? "-")"
        )
        if pendingConnect?.identifier == identifier {
            failPendingConnect(
                BLEProvisioningError.disconnected(error?.localizedDescription),
                cancelPeripheral: false
            )
            return
        }
        if activeIdentifier == identifier {
            resetGATTState()
            onDisconnected?(identifier, error?.localizedDescription)
            if isScanRequested && availability == .poweredOn {
                startScanInternal()
            }
        }
    }

    // MARK: - CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral == connectingPeripheral, let pending = pendingConnect else { return }
        if let error {
            failPendingConnect(BLEProvisioningError.connectFailed(error.localizedDescription))
            return
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.serviceUUID }) else {
            logger.log(
                .error,
                .transport,
                "BLE service not found",
                "identifier=\(pending.identifier) expected=0xFFF0 services=\((peripheral.services ?? []).map { $0.uuid.uuidString }.joined(separator: ","))"
            )
            failPendingConnect(BLEProvisioningError.serviceNotFound)
            return
        }
        peripheral.discoverCharacteristics([Self.notifyUUID, Self.writeUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral == connectingPeripheral, let pending = pendingConnect else { return }
        if let error {
            failPendingConnect(BLEProvisioningError.connectFailed(error.localizedDescription))
            return
        }
        guard let characteristics = service.characteristics,
              let notify = characteristics.first(where: { $0.uuid == Self.notifyUUID }),
              let write = characteristics.first(where: { $0.uuid == Self.writeUUID }) else {
            logger.log(
                .error,
                .transport,
                "BLE characteristics not found",
                "identifier=\(pending.identifier) expected=0xFFF1,0xFFF2 found=\((service.characteristics ?? []).map { $0.uuid.uuidString }.joined(separator: ","))"
            )
            failPendingConnect(BLEProvisioningError.characteristicNotFound)
            return
        }
        notifyCharacteristic = notify
        writeCharacteristic = write
        guard notify.properties.contains(.notify) || notify.properties.contains(.indicate) else {
            failPendingConnect(BLEProvisioningError.notifyUnsupported)
            return
        }
        if notify.properties.contains(.read) {
            peripheral.readValue(for: notify)
        }
        peripheral.setNotifyValue(true, for: notify)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral == connectingPeripheral, characteristic == notifyCharacteristic else { return }
        if let error {
            failPendingConnect(BLEProvisioningError.notifyFailed(error.localizedDescription))
            return
        }
        guard characteristic.isNotifying else {
            failPendingConnect(BLEProvisioningError.notifyFailed(nil))
            return
        }
        finishReady(for: peripheral)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard characteristic == notifyCharacteristic else { return }
        if let error {
            logger.log(
                .warning,
                .transport,
                "BLE notification error",
                "identifier=\(activeIdentifier ?? peripheral.identifier.uuidString) error=\(error.localizedDescription)"
            )
            return
        }
        guard let value = characteristic.value, !value.isEmpty else { return }
        onFrame?(value)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard characteristic == writeCharacteristic else { return }
        if let error {
            logger.log(
                .warning,
                .transport,
                "BLE write error",
                "identifier=\(activeIdentifier ?? peripheral.identifier.uuidString) error=\(error.localizedDescription)"
            )
        }
        awaitingWriteResponse = false
        drainWrites()
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard peripheral == activePeripheral else { return }
        drainWrites()
    }

    // MARK: - Helpers

    private func mapState(_ state: CBManagerState) -> Availability {
        switch state {
        case .poweredOn: return .poweredOn
        case .poweredOff: return .poweredOff
        case .unauthorized: return .unauthorized
        case .unsupported: return .unsupported
        case .resetting: return .resetting
        case .unknown: return .unknown
        @unknown default: return .unknown
        }
    }

    private static func parseAdvertisement(from advertisementData: [String: Any]) -> GBBLEAdvertisement? {
        guard let serviceDataMap = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] else {
            return nil
        }
        let serviceData: Data?
        if let value = serviceDataMap[serviceUUID] {
            serviceData = value
        } else {
            serviceData = serviceDataMap.first(where: { $0.key == serviceUUID || $0.key.uuidString.caseInsensitiveCompare("FFF0") == .orderedSame })?.value
        }
        guard let data = serviceData else { return nil }
        // CoreBluetooth strips the 16-bit UUID from the service data value;
        // also accept a value that still includes the UUID for robustness.
        if let advertisement = try? GBBLEAdvertisement.parseServiceDataPayload(data) {
            return advertisement
        }
        return try? GBBLEAdvertisement.parseServiceDataIncludingUUID(data)
    }
}
