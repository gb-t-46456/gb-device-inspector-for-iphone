import Foundation
import SwiftUI
import GBDeviceCoreKit
import GBInspectorKit

/// UI-facing store that wraps `GBInspectorClient`, the DNS-SD browser and the
/// list of devices added from pairing QR codes. All published state is
/// main-actor isolated; callbacks from the protocol engine's serial queue are
/// forwarded to the main queue.
@MainActor
final class InspectorStore: ObservableObject {
    let client: GBInspectorClient
    let browser: GBMDNSBrowser
    let ble: BLEProvisioningManager

    // MARK: Saved devices (added from QR / BLE)

    @Published private(set) var savedDevices: [SavedDevice] = []
    @Published var activeSavedDeviceID: UUID?

    // MARK: Discovery / targets

    @Published private(set) var snapshot: GBInspectorSnapshot
    @Published var services: [GBDiscoveredService] = []
    @Published var browserRunning = false
    @Published var selectedServiceID: String?
    @Published var selectedTarget: InspectorTarget?
    @Published var activeTarget: InspectorTarget?
    @Published var isManualSheetPresented = false
    @Published var isLogsPresented = false
    @Published var manualHost = "127.0.0.1"
    @Published var manualPort = "41000"
    @Published var manualDID = ""

    // MARK: BLE state

    @Published private(set) var bleDevices: [BLEDiscoveredDevice] = []
    @Published private(set) var bleAvailability: BLEProvisioningManager.Availability = .unknown
    @Published private(set) var bleScanning = false
    @Published private(set) var activeBLEDeviceID: String?
    @Published var netConfigSSID = ""
    @Published var netConfigPassword = ""
    @Published var netConfigCountry = ""
    @Published var netConfigBSSIDHex = ""
    @Published var netConfigChannelText = ""
    @Published var netConfigVendorDataHex = ""
    @Published private(set) var isProvisioning = false
    @Published private(set) var netConfigResponse: GBNetConfigResponse?
    @Published private(set) var netConfigResult: GBNetConfigResult?
    @Published private(set) var netConfigLANService: GBDiscoveredService?
    @Published private(set) var provisioningDID: String?
    @Published private(set) var lastProvisioningMessage: String?

    // MARK: Operation state

    @Published var isBusy = false
    @Published var busyLabel: String?
    @Published var lastError: String?
    @Published var logEntries: [InspectorLogEntry] = []

    // MARK: Protocol data

    @Published var productInfo: GBProductInfo?
    @Published var association: GBAssociationResult?
    @Published var sessionInfo: GBSessionInfo?
    @Published var modelResult: GBModelQueryResult?
    @Published var model: GBRemoteModel?
    @Published var propertyValues: [UInt16: Data] = [:]
    @Published var propertyFailures: [UInt16: UInt16] = [:]
    @Published var propertyReports: [GBPropertyReport] = []
    @Published var eventReports: [GBEventReport] = []
    @Published var aclDeleteNotifications: [GBACLDeleteNotification] = []
    @Published var aclRecords: [GBACLRecordInfo] = []
    @Published var aclMode: UInt8 = 2
    @Published var aclDeleteResults: [GBACLDeleteResult] = []
    @Published var lastBusinessMessage: String?
    @Published var actionResult: GBActionInvokeResult?
    @Published var actionResultText: String?

    // MARK: Association / session form fields

    @Published var passcode = ""
    @Published var passcodeSource: GBPasscodeSource = .staticPasscode
    @Published var unitName = "GB Inspector"
    @Published var unitIDHex = ""
    @Published var requestCertChain = true
    @Published var manualLTKHex = ""
    @Published var manualLTKIDHex = ""

    private var refreshTimer: Timer?
    private var operationGeneration = 0
    private let maxLogEntries = 20_000
    private let savedDevicesKey = "io.openxiot.gb.iphone.devices.v1"
    private var connectedBLEIdentifier: String?
    private var preparedBLEDID: String?

    // MARK: Init

    init() {
        let logger = InspectorLogger(maxBuffered: 20_000)
        self.client = GBInspectorClient(logger: logger)
        self.browser = GBMDNSBrowser()
        self.ble = BLEProvisioningManager(logger: logger)
        self.snapshot = client.snapshot()
        self.savedDevices = Self.loadSavedDevices(key: savedDevicesKey)

        client.onConnectionStateChange = { [weak self] _ in
            DispatchQueue.main.async {
                self?.refreshSnapshot()
            }
        }
        client.onPropertyReport = { [weak self] report in
            DispatchQueue.main.async {
                self?.handlePropertyReport(report)
            }
        }
        client.onEventReport = { [weak self] report in
            DispatchQueue.main.async {
                self?.eventReports.insert(report, at: 0)
            }
        }
        client.onACLDeleteNotification = { [weak self] notification in
            DispatchQueue.main.async {
                self?.aclDeleteNotifications.insert(notification, at: 0)
                self?.refreshSnapshot()
            }
        }
        client.onSessionClosed = { [weak self] reason in
            DispatchQueue.main.async {
                self?.sessionInfo = nil
                self?.refreshSnapshot()
                self?.client.logger.log(
                    .info,
                    .ui,
                    "Session closed by device",
                    "reason=\(reason) (\(GBProtocolNames.sessionError(reason)))"
                )
            }
        }
        client.onLog = { [weak self] entry in
            DispatchQueue.main.async {
                self?.appendLog(entry)
            }
        }
        browser.onUpdate = { [weak self] service in
            DispatchQueue.main.async {
                self?.upsertService(service)
            }
        }
        browser.onRemove = { [weak self] id in
            DispatchQueue.main.async {
                self?.services.removeAll { $0.id == id }
                if self?.selectedServiceID == id {
                    self?.selectedServiceID = nil
                    self?.selectedTarget = nil
                }
            }
        }
        browser.onLog = { [weak self] entry in
            DispatchQueue.main.async {
                self?.appendLog(entry)
            }
        }
        ble.onDevicesChanged = { [weak self] devices, scanning in
            DispatchQueue.main.async {
                self?.bleDevices = devices
                self?.bleScanning = scanning
            }
        }
        ble.onAvailabilityChanged = { [weak self] availability in
            DispatchQueue.main.async {
                self?.bleAvailability = availability
            }
        }
        ble.onFrame = { [weak self] data in
            self?.client.handleBLEFrame(data)
        }
        ble.onATTMutated = { [weak self] attMTU, identifier in
            DispatchQueue.main.async {
                guard let self, self.connectedBLEIdentifier == identifier else { return }
                self.client.updateBLEAttMTU(attMTU)
            }
        }
        ble.onDisconnected = { [weak self] identifier, error in
            DispatchQueue.main.async {
                self?.handleBLEDisconnected(identifier: identifier, error: error)
            }
        }

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshSnapshot()
            }
        }
        startBrowser()
    }

    deinit {
        refreshTimer?.invalidate()
    }

    // MARK: Saved device persistence

    private static func loadSavedDevices(key: String) -> [SavedDevice] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        guard let decoded = try? JSONDecoder().decode([SavedDevice].self, from: data) else { return [] }
        return decoded.sorted { $0.lastSeenAt > $1.lastSeenAt }
    }

    private func persistSavedDevices() {
        guard let data = try? JSONEncoder().encode(savedDevices) else { return }
        UserDefaults.standard.set(data, forKey: savedDevicesKey)
    }

    /// Adds a scanned QR device, or refreshes an existing entry with the same
    /// DID while keeping its local ID and saved LTK.
    @discardableResult
    func add(qr: GBDeviceQRCode) -> SavedDevice {
        let didHex = qr.did.hexString
        let device: SavedDevice
        if let index = savedDevices.firstIndex(where: {
            $0.didHex.caseInsensitiveCompare(didHex) == .orderedSame
        }) {
            savedDevices[index].update(from: qr)
            device = savedDevices[index]
        } else {
            device = SavedDevice(qr: qr)
            savedDevices.append(device)
        }
        savedDevices.sort { $0.lastSeenAt > $1.lastSeenAt }
        persistSavedDevices()
        client.logger.log(
            .info,
            .ui,
            "Device added from QR",
            "\(device.name) \(device.host):\(device.port) did=\(device.didHex) source=\(device.passcodeSource)"
        )
        return device
    }

    func deleteSavedDevice(id: UUID) {
        if activeSavedDeviceID == id {
            disconnect()
        }
        savedDevices.removeAll { $0.id == id }
        persistSavedDevices()
    }

    func savedDevice(id: UUID) -> SavedDevice? {
        savedDevices.first { $0.id == id }
    }

    func savedDevice(matchingDID didHex: String) -> SavedDevice? {
        let target = didHex.uppercased()
        guard !target.isEmpty else { return nil }
        return savedDevices.first { $0.didHex.caseInsensitiveCompare(target) == .orderedSame }
    }

    func makeTarget(for device: SavedDevice) -> InspectorTarget {
        InspectorTarget(
            id: "saved|\(device.id.uuidString)",
            title: device.name,
            host: device.host,
            port: device.port,
            deviceDIDHex: InspectorFormatters.validDIDHex(device.didHex) ?? device.didHex,
            isAssociatedService: device.hasSavedLTK,
            transportKind: device.isBLE ? .ble : .udp,
            bleIdentifier: device.bleIdentifier,
            savedDeviceID: device.id
        )
    }

    private func applySavedCredentials(_ device: SavedDevice) {
        passcode = device.passcode
        passcodeSource = device.passcodeSource
        manualLTKHex = device.savedLTKHex ?? ""
        manualLTKIDHex = device.savedLTKIDHex ?? ""
    }

    private func persistCredentials(ltk: Data, ltkID: Data) {
        manualLTKHex = ltk.hexString
        manualLTKIDHex = ltkID.hexString
        var index: Int?
        if let id = activeSavedDeviceID {
            index = savedDevices.firstIndex { $0.id == id }
        }
        if index == nil, let did = activeTarget?.deviceDIDHex ?? snapshot.deviceDIDHex {
            index = savedDevices.firstIndex {
                $0.didHex.caseInsensitiveCompare(did) == .orderedSame
            }
        }
        guard let index else { return }
        savedDevices[index].savedLTKHex = ltk.hexString
        savedDevices[index].savedLTKIDHex = ltkID.hexString
        savedDevices[index].lastSeenAt = Date()
        persistSavedDevices()
    }

    private func persistProductInfo(_ info: GBProductInfo) {
        var index: Int?
        if let id = activeSavedDeviceID {
            index = savedDevices.firstIndex { $0.id == id }
        }
        if index == nil, let did = activeTarget?.deviceDIDHex ?? snapshot.deviceDIDHex {
            index = savedDevices.firstIndex {
                $0.didHex.caseInsensitiveCompare(did) == .orderedSame
            }
        }
        guard let index else { return }
        savedDevices[index].update(fromProductInfo: info)
        savedDevices.sort { $0.lastSeenAt > $1.lastSeenAt }
        persistSavedDevices()
    }

    // MARK: Discovery

    private func upsertService(_ service: GBDiscoveredService) {
        if let index = services.firstIndex(where: { $0.id == service.id }) {
            services[index] = service
        } else {
            services.append(service)
        }
        services.sort {
            if $0.serviceType != $1.serviceType { return $0.serviceType < $1.serviceType }
            return $0.name < $1.name
        }
        if selectedServiceID == service.id {
            selectedTarget = makeTarget(from: service)
        }
    }

    func startBrowser() {
        browser.start()
        browserRunning = true
    }

    func stopBrowser() {
        browser.stop()
        browserRunning = false
        services = []
        selectedServiceID = nil
        selectedTarget = nil
    }

    func toggleBrowser() {
        if browserRunning {
            stopBrowser()
        } else {
            startBrowser()
        }
    }

    func selectService(_ service: GBDiscoveredService) {
        selectedServiceID = service.id
        selectedTarget = makeTarget(from: service)
    }

    func makeTarget(from service: GBDiscoveredService) -> InspectorTarget? {
        guard let host = service.preferredHost, let port = service.port, port > 0 else { return nil }
        let did = InspectorFormatters.validDIDHex(service.deviceIDHex)
        return InspectorTarget(
            id: "service|\(service.id)",
            title: service.name,
            host: host,
            port: port,
            deviceDIDHex: did,
            isAssociatedService: service.isAssociated
        )
    }

    func connect(_ target: InspectorTarget) {
        operationGeneration += 1
        let generation = operationGeneration
        isBusy = true
        busyLabel = L("Connecting…", "正在连接…", "正在連線…")
        lastError = nil
        resetConnectionState()
        ble.disconnect()
        connectedBLEIdentifier = nil
        activeBLEDeviceID = nil
        isProvisioning = false
        selectedTarget = target
        activeTarget = target
        client.logger.log(
            .info,
            .ui,
            "Connect requested",
            "\(target.title) \(target.host):\(target.port) did=\(target.deviceDIDHex ?? "-")"
        )
        client.disconnect()
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.client.connect(
                    host: target.host,
                    port: target.port,
                    deviceDIDHex: target.deviceDIDHex
                )
                guard generation == self.operationGeneration else { return }
                self.refreshSnapshot()
            } catch {
                guard generation == self.operationGeneration else { return }
                self.lastError = error.localizedDescription
                self.activeTarget = nil
                self.client.logger.log(.error, .ui, "Connect failed", error.localizedDescription)
                self.refreshSnapshot()
            }
            if generation == self.operationGeneration {
                self.isBusy = false
                self.busyLabel = nil
                self.refreshSnapshot()
            }
        }
    }

    /// Connects to a discovered mDNS service using a clean association form.
    func connectService(_ service: GBDiscoveredService) {
        guard let target = makeTarget(from: service) else {
            fail(L(
                "Address resolution has not completed yet.",
                "地址解析尚未完成。",
                "位址解析尚未完成。"
            ))
            return
        }
        activeSavedDeviceID = nil
        passcode = ""
        passcodeSource = .staticPasscode
        manualLTKHex = ""
        manualLTKIDHex = ""
        connect(target)
    }

    @discardableResult
    func connectManual(host: String, portText: String, didText: String) -> Bool {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            fail(L("Host must not be empty.", "主机不能为空。", "主機不能為空。"))
            return false
        }
        let trimmedPort = portText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = UInt16(trimmedPort), port > 0 else {
            fail(L("Port must be between 1 and 65535.", "端口必须在 1 到 65535 之间。", "連接埠必須在 1 到 65535 之間。"))
            return false
        }
        var did: String?
        let trimmedDID = didText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDID.isEmpty {
            guard let valid = InspectorFormatters.validDIDHex(trimmedDID) else {
                fail(L(
                    "Device DID must be 22 hex characters (11 bytes).",
                    "设备 DID 必须是 22 位十六进制字符（11 字节）。",
                    "裝置 DID 必須是 22 位十六進制字元（11 位元組）。"
                ))
                return false
            }
            did = valid
        }
        let target = InspectorTarget(
            id: "manual|\(trimmedHost):\(port)|\(did ?? "")",
            title: "\(trimmedHost):\(port)",
            host: trimmedHost,
            port: port,
            deviceDIDHex: did,
            isAssociatedService: false
        )
        activeSavedDeviceID = nil
        lastError = nil
        connect(target)
        return true
    }

    func disconnect() {
        let wasProvisioning = isProvisioning
        operationGeneration += 1
        ble.disconnect()
        connectedBLEIdentifier = nil
        activeBLEDeviceID = nil
        client.disconnect()
        activeTarget = nil
        activeSavedDeviceID = nil
        isBusy = false
        busyLabel = nil
        isProvisioning = false
        lastError = nil
        sessionInfo = nil
        if wasProvisioning {
            clearProvisioningOutcome()
        }
        client.logger.log(.info, .ui, "Disconnected by user")
        refreshSnapshot()
    }

    func refreshSnapshot() {
        let next = client.snapshot()
        if next != snapshot {
            snapshot = next
        }
        if let session = next.session {
            if sessionInfo != session {
                sessionInfo = session
            }
        } else if sessionInfo != nil {
            sessionInfo = nil
        }
    }

    var isConnected: Bool {
        snapshot.state != .idle
    }

    var selectedService: GBDiscoveredService? {
        guard let id = selectedServiceID else { return nil }
        return services.first { $0.id == id }
    }

    // MARK: One-tap connect / pair for saved QR devices

    /// Connects to a saved device, reads plaintext product info, then either
    /// establishes a session with the stored LTK or runs configuration
    /// association with the passcode before establishing the session.
    func pairSavedDevice(id: UUID) {
        guard !isBusy, let device = savedDevice(id: id) else { return }
        if device.isBLE {
            beginBLEPair(device: device)
        } else {
            beginUDPPair(device: device)
        }
    }

    private func beginUDPPair(device: SavedDevice) {
        let target = makeTarget(for: device)
        operationGeneration += 1
        let generation = operationGeneration
        isBusy = true
        busyLabel = L("Connecting…", "正在连接…", "正在連線…")
        lastError = nil
        resetConnectionState()
        ble.disconnect()
        connectedBLEIdentifier = nil
        activeBLEDeviceID = nil
        isProvisioning = false
        client.disconnect()
        activeSavedDeviceID = device.id
        selectedTarget = target
        activeTarget = target
        applySavedCredentials(device)
        client.logger.log(
            .info,
            .ui,
            device.hasSavedLTK ? "Connecting with saved LTK" : "Adding device from QR",
            "\(device.name) \(device.host):\(device.port) did=\(device.didHex) source=\(device.passcodeSource)"
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if generation == self.operationGeneration {
                    self.isBusy = false
                    self.busyLabel = nil
                    self.refreshSnapshot()
                }
            }
            do {
                try await self.client.connect(
                    host: target.host,
                    port: target.port,
                    deviceDIDHex: target.deviceDIDHex
                )
                guard generation == self.operationGeneration else { return }
                self.refreshSnapshot()

                self.busyLabel = L("Reading product info…", "正在读取产品信息…", "正在讀取產品資訊…")
                if let info = try? await self.client.readProductInfo(encrypted: false) {
                    self.productInfo = info
                    self.persistProductInfo(info)
                }
                guard generation == self.operationGeneration else { return }

                let usedSavedSession = try await self.establishSavedSessionOrAssociate(
                    for: device,
                    generation: generation
                )
                guard generation == self.operationGeneration else { return }
                self.refreshSnapshot()
                if !usedSavedSession {
                    self.lastBusinessMessage = L(
                        "Device connected, associated and secure session established.",
                        "设备已连接、完成配置关联并建立安全会话。",
                        "裝置已連線、完成設定關聯並建立安全會話。"
                    )
                }
            } catch {
                guard generation == self.operationGeneration else { return }
                self.lastError = error.localizedDescription
                self.activeTarget = nil
                self.activeSavedDeviceID = nil
                self.client.logger.log(.error, .ui, "Add/connect failed", error.localizedDescription)
                self.refreshSnapshot()
            }
        }
    }

    private func beginBLEPair(device: SavedDevice, identifier overrideIdentifier: String? = nil) {
        let identifier = overrideIdentifier ?? device.bleIdentifier ?? ""
        guard !identifier.isEmpty else {
            fail(L(
                "This saved device has no BLE identifier. Scan the device over BLE and connect again.",
                "该已保存设备缺少 BLE 标识，请在 BLE 扫描中重新连接。",
                "該已儲存裝置缺少 BLE 識別，請在 BLE 掃描中重新連線。"
            ))
            return
        }
        let target = makeTarget(for: device)
        operationGeneration += 1
        let generation = operationGeneration
        isBusy = true
        busyLabel = L("Connecting over BLE…", "正在通过 BLE 连接…", "正在透過 BLE 連線…")
        lastError = nil
        resetConnectionState()
        ble.disconnect()
        connectedBLEIdentifier = nil
        activeBLEDeviceID = identifier
        isProvisioning = false
        client.disconnect()
        activeSavedDeviceID = device.id
        selectedTarget = target
        activeTarget = target
        applySavedCredentials(device)
        client.logger.log(
            .info,
            .ui,
            device.hasSavedLTK ? "Connecting over BLE with saved LTK" : "Adding device over BLE",
            "\(device.name) ble=\(identifier) did=\(device.didHex) source=\(device.passcodeSource)"
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if generation == self.operationGeneration {
                    self.isBusy = false
                    self.busyLabel = nil
                    self.refreshSnapshot()
                }
            }
            do {
                let attMTU = try await self.ble.connect(identifier: identifier, timeout: 15)
                guard generation == self.operationGeneration else {
                    self.ble.disconnect()
                    return
                }
                self.connectedBLEIdentifier = identifier
                self.activeBLEDeviceID = identifier
                self.client.logger.log(
                    .info,
                    .transport,
                    "BLE GATT ready",
                    "identifier=\(identifier) attMTU=\(attMTU) mss=\(GBStackConstants.bleMSS(forAttMTU: attMTU))"
                )
                let manager = self.ble
                try await self.client.connectBLE(
                    identifier: identifier,
                    attMTU: attMTU,
                    deviceDIDHex: device.didHex,
                    send: { data in manager.sendFrame(data) }
                )
                guard generation == self.operationGeneration else { return }
                self.refreshSnapshot()

                self.busyLabel = L("Reading product info…", "正在读取产品信息…", "正在讀取產品資訊…")
                if let info = try? await self.client.readProductInfo(encrypted: false) {
                    guard generation == self.operationGeneration else { return }
                    self.productInfo = info
                    self.persistProductInfo(info)
                }
                guard generation == self.operationGeneration else { return }

                let usedSavedSession = try await self.establishSavedSessionOrAssociate(
                    for: device,
                    generation: generation
                )
                guard generation == self.operationGeneration else { return }
                self.refreshSnapshot()
                if !usedSavedSession {
                    self.lastBusinessMessage = L(
                        "Device connected over BLE, associated and secure session established.",
                        "已通过 BLE 连接设备、完成配置关联并建立安全会话。",
                        "已透過 BLE 連線裝置、完成設定關聯並建立安全會話。"
                    )
                }
            } catch {
                guard generation == self.operationGeneration else { return }
                self.lastError = error.localizedDescription
                self.ble.disconnect()
                self.client.disconnect()
                self.connectedBLEIdentifier = nil
                self.activeBLEDeviceID = nil
                self.activeTarget = nil
                self.activeSavedDeviceID = nil
                self.sessionInfo = nil
                self.client.logger.log(.error, .ui, "BLE add/connect failed", error.localizedDescription)
                self.refreshSnapshot()
            }
        }
    }

    /// Tries the stored LTK first; on failure falls back to a fresh
    /// association with the saved passcode. Returns true when the stored LTK
    /// was used successfully.
    private func establishSavedSessionOrAssociate(for device: SavedDevice, generation: Int) async throws -> Bool {
        guard let ltk = InspectorFormatters.parseHex(device.savedLTKHex ?? ""), ltk.count == 16 else {
            try await associateAndEstablishSession(for: device, generation: generation)
            return false
        }
        let ltkID: Data
        if let savedID = InspectorFormatters.parseHex(device.savedLTKIDHex ?? ""), savedID.count == 4 {
            ltkID = savedID
        } else {
            ltkID = Data(GBCrypto.sha256(ltk).prefix(4))
        }
        busyLabel = L("Establishing session…", "正在建立安全会话…", "正在建立安全會話…")
        do {
            let info = try await client.establishSession(ltk: ltk, ltkID: ltkID)
            if generation == operationGeneration {
                sessionInfo = info
                persistCredentials(ltk: ltk, ltkID: ltkID)
                lastBusinessMessage = L(
                    "Secure session established with the saved LTK.",
                    "已使用已保存的 LTK 建立安全会话。",
                    "已使用已儲存的 LTK 建立安全會話。"
                )
            }
            return true
        } catch {
            // The device may have been factory reset or removed this
            // controller from its ACL; fall back to a fresh association
            // using the saved passcode.
            guard generation == operationGeneration else { return false }
            client.logger.log(
                .warning,
                .ui,
                "Saved LTK session failed, trying association",
                error.localizedDescription
            )
            try await associateAndEstablishSession(for: device, generation: generation)
            return false
        }
    }

    private func associateAndEstablishSession(for device: SavedDevice, generation: Int) async throws {
        busyLabel = L("Associating…", "正在配置关联…", "正在設定關聯…")
        var unitID: Data?
        let trimmedUnitID = unitIDHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedUnitID.isEmpty, let parsed = InspectorFormatters.parseHex(trimmedUnitID), parsed.count == 11 {
            unitID = parsed
        }
        let trimmedUnitName = unitName.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = try await client.associate(
            passcode: device.passcode,
            source: device.passcodeSource,
            unitName: trimmedUnitName.isEmpty ? "GB Inspector" : trimmedUnitName,
            unitID: unitID,
            requestCertChain: requestCertChain
        )
        guard generation == operationGeneration else { return }
        association = result
        manualLTKHex = result.ltk.hexString
        manualLTKIDHex = result.ltkID.hexString
        persistCredentials(ltk: result.ltk, ltkID: result.ltkID)
        busyLabel = L("Establishing session…", "正在建立安全会话…", "正在建立安全會話…")
        let info = try await client.establishSession(ltk: result.ltk, ltkID: result.ltkID)
        guard generation == operationGeneration else { return }
        sessionInfo = info
        refreshSnapshot()
    }

    // MARK: BLE discovery / provisioning

    func startBLEScan() {
        ble.startScan()
    }

    func stopBLEScan() {
        ble.stopScan()
    }

    func toggleBLEScan() {
        if ble.isScanRequested || bleScanning {
            ble.stopScan()
        } else {
            ble.startScan()
        }
    }

    func bleDevice(id: String) -> BLEDiscoveredDevice? {
        bleDevices.first { $0.id == id }
    }

    /// Prefills the association form from a saved device with the same DID.
    /// Called when a BLE device detail screen appears; resets per-DID form
    /// state only when the selected DID changes.
    func prepareForBLEDevice(_ device: BLEDiscoveredDevice) {
        let did = device.didHex
        guard preparedBLEDID != did else { return }
        preparedBLEDID = did
        if let saved = savedDevice(matchingDID: did) {
            passcode = saved.passcode
            passcodeSource = saved.passcodeSource
            manualLTKHex = saved.savedLTKHex ?? ""
            manualLTKIDHex = saved.savedLTKIDHex ?? ""
        } else {
            passcode = ""
            passcodeSource = .staticPasscode
            manualLTKHex = ""
            manualLTKIDHex = ""
        }
        netConfigSSID = ""
        netConfigPassword = ""
        netConfigCountry = ""
        netConfigBSSIDHex = ""
        netConfigChannelText = ""
        netConfigVendorDataHex = ""
        if provisioningDID?.caseInsensitiveCompare(did) != .orderedSame {
            clearProvisioningOutcome()
        }
    }

    /// Validates the BLE pairing form, upserts the saved BLE record and runs
    /// the BLE connect/pair/session flow.
    func connectBLEDevice(identifier: String) {
        guard !isBusy else { return }
        guard let device = bleDevice(id: identifier) else {
            fail(L(
                "This BLE device is no longer in the scan list. Scan again and retry.",
                "该 BLE 设备已不在扫描列表中，请重新扫描后再试。",
                "該 BLE 裝置已不在掃描清單中，請重新掃描後再試。"
            ))
            return
        }
        let existing = savedDevice(matchingDID: device.didHex)
        let hasSavedLTK = existing?.hasSavedLTK == true
        let trimmedPasscode = passcode.trimmingCharacters(in: .whitespacesAndNewlines)
        if passcodeSource != .noOOB && trimmedPasscode.isEmpty && !hasSavedLTK {
            fail(L(
                "Enter the device passcode (or choose No OOB / use a saved LTK) before connecting over BLE.",
                "通过 BLE 连接前请输入设备口令（或选择 No OOB / 使用已保存的 LTK）。",
                "透過 BLE 連線前請輸入裝置通行碼（或選擇 No OOB / 使用已儲存的 LTK）。"
            ))
            return
        }
        let savedID = upsertBLESavedDevice(device: device, passcode: passcode, passcodeSource: passcodeSource)
        guard let saved = savedDevice(id: savedID) else { return }
        beginBLEPair(device: saved, identifier: device.id)
    }

    @discardableResult
    private func upsertBLESavedDevice(
        device: BLEDiscoveredDevice,
        passcode: String,
        passcodeSource: GBPasscodeSource
    ) -> UUID {
        let trimmedPasscode = passcode.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = savedDevices.firstIndex(where: {
            $0.didHex.caseInsensitiveCompare(device.didHex) == .orderedSame
        }) {
            savedDevices[index].update(
                fromBLEAdvertisement: device.advertisement,
                identifier: device.id,
                name: device.displayName
            )
            if !trimmedPasscode.isEmpty || passcodeSource == .noOOB {
                savedDevices[index].passcode = passcode
                savedDevices[index].passcodeSourceRaw = passcodeSource.rawValue
            }
            let id = savedDevices[index].id
            savedDevices.sort { $0.lastSeenAt > $1.lastSeenAt }
            persistSavedDevices()
            return id
        }
        let record = SavedDevice(
            bleAdvertisement: device.advertisement,
            identifier: device.id,
            name: device.displayName,
            passcode: passcode,
            passcodeSource: passcodeSource
        )
        savedDevices.append(record)
        savedDevices.sort { $0.lastSeenAt > $1.lastSeenAt }
        persistSavedDevices()
        return record.id
    }

    /// Reconnects from the connected-workspace header using the target's
    /// original transport (UDP or BLE).
    func connectTarget(_ target: InspectorTarget) {
        guard !isBusy else { return }
        if target.isBLE {
            if let savedID = target.savedDeviceID, savedDevice(id: savedID) != nil {
                pairSavedDevice(id: savedID)
                return
            }
            if let did = target.deviceDIDHex, let saved = savedDevice(matchingDID: did) {
                pairSavedDevice(id: saved.id)
                return
            }
            if let identifier = target.bleIdentifier, bleDevice(id: identifier) != nil {
                connectBLEDevice(identifier: identifier)
                return
            }
            fail(L(
                "No saved BLE device is available. Scan the device over BLE and connect again.",
                "没有可用的已保存 BLE 设备，请重新扫描 BLE 设备并连接。",
                "沒有可用的已儲存 BLE 裝置，請重新掃描 BLE 裝置並連線。"
            ))
            return
        }
        connect(target)
    }

    /// Sends NetConfigReq (0x4F) over the active BLE session. When the device
    /// answers with StatusReport=1 it waits for the encrypted NetConfigResult
    /// (0x51) for up to five minutes; when StatusReport=0 it disconnects BLE
    /// and confirms the device on LAN through mDNS within five minutes.
    func configureNetwork() {
        guard !isBusy else { return }
        guard snapshot.transportKind == .ble, ble.activeIdentifier != nil else {
            fail(L(
                "Wi-Fi NetConfig is only available on an active BLE connection.",
                "Wi-Fi 配网仅在 BLE 连接下可用。",
                "Wi-Fi 配網僅在 BLE 連線下可用。"
            ))
            return
        }
        guard snapshot.state == .sessionActive, sessionInfo != nil else {
            fail(L(
                "Establish a secure session before configuring Wi-Fi.",
                "请先建立安全会话，再配置 Wi-Fi。",
                "請先建立安全會話，再設定 Wi-Fi。"
            ))
            return
        }

        let ssidBytes = Data(netConfigSSID.utf8)
        guard (1...32).contains(ssidBytes.count) else {
            fail(L(
                "SSID must be 1–32 UTF-8 bytes.",
                "SSID 长度必须为 1–32 个 UTF-8 字节。",
                "SSID 長度必須為 1–32 個 UTF-8 位元組。"
            ))
            return
        }
        let passwordBytes = Data(netConfigPassword.utf8)
        guard (8...64).contains(passwordBytes.count) else {
            fail(L(
                "Wi-Fi password must be 8–64 UTF-8 bytes.",
                "Wi-Fi 密码长度必须为 8–64 个 UTF-8 字节。",
                "Wi-Fi 密碼長度必須為 8–64 個 UTF-8 位元組。"
            ))
            return
        }
        var country: String?
        let countryText = netConfigCountry.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !countryText.isEmpty {
            let isUppercaseASCII = countryText.count == 2 && countryText.unicodeScalars.allSatisfy {
                $0.value >= 0x41 && $0.value <= 0x5A
            }
            guard isUppercaseASCII else {
                fail(L(
                    "Country must be 2 uppercase ASCII letters (for example CN or US), or leave it empty.",
                    "Country 必须为 2 位大写 ASCII 字母（如 CN、US），或留空。",
                    "Country 必須為 2 位大寫 ASCII 字母（如 CN、US），或留空。"
                ))
                return
            }
            country = countryText
        }
        var bssid: Data?
        let bssidText = netConfigBSSIDHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if !bssidText.isEmpty {
            guard let parsed = InspectorFormatters.parseHex(bssidText), parsed.count == 6 else {
                fail(L(
                    "BSSID must be 12 hex characters (6 bytes), or leave it empty.",
                    "BSSID 必须为 12 位十六进制字符（6 字节），或留空。",
                    "BSSID 必須為 12 位十六進制字元（6 位元組），或留空。"
                ))
                return
            }
            bssid = parsed
        }
        var channel: UInt16?
        let channelText = netConfigChannelText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !channelText.isEmpty {
            guard let parsed = UInt16(channelText), parsed > 0 else {
                fail(L(
                    "Channel must be between 1 and 65535, or leave it empty.",
                    "信道必须为 1 到 65535 之间的整数，或留空。",
                    "通道必須為 1 到 65535 之間的整數，或留空。"
                ))
                return
            }
            channel = parsed
        }
        var vendorData: Data?
        let vendorText = netConfigVendorDataHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if !vendorText.isEmpty {
            guard let parsed = InspectorFormatters.parseHex(vendorText), parsed.count <= 255 else {
                fail(L(
                    "Vendor data must be valid hex of at most 255 bytes, or leave it empty.",
                    "厂商数据必须是有效十六进制且不超过 255 字节，或留空。",
                    "廠商資料必須是有效十六進制且不超過 255 位元組，或留空。"
                ))
                return
            }
            vendorData = parsed
        }

        let request = GBNetConfigRequest(
            ssid: ssidBytes,
            password: passwordBytes,
            country: country,
            bssid: bssid,
            channel: channel,
            vendorData: vendorData
        )
        do {
            _ = try request.encode()
        } catch {
            fail(L(
                "Invalid NetConfig request: \(error.localizedDescription)",
                "NetConfig 请求无效：\(error.localizedDescription)",
                "NetConfig 請求無效：\(error.localizedDescription)"
            ))
            return
        }

        let didHex = (snapshot.deviceDIDHex ?? activeTarget?.deviceDIDHex ?? "").uppercased()
        let generation = operationGeneration
        clearProvisioningOutcome()
        provisioningDID = didHex.isEmpty ? nil : didHex
        lastError = nil
        isBusy = true
        isProvisioning = true
        busyLabel = L("Sending Wi-Fi configuration…", "正在发送 Wi-Fi 配置…", "正在傳送 Wi-Fi 設定…")
        client.logger.log(
            .info,
            .business,
            "NetConfig provisioning started",
            "ssid=\(request.ssidString) did=\(didHex) transport=BLE statusReportMode=auto"
        )

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if generation == self.operationGeneration {
                    self.isBusy = false
                    self.busyLabel = nil
                    self.isProvisioning = false
                    self.refreshSnapshot()
                }
            }

            let response: GBNetConfigResponse
            do {
                response = try await self.client.requestNetConfig(request)
            } catch {
                guard generation == self.operationGeneration else { return }
                self.handleProvisioningFailure(error, didHex: didHex, deleteSavedLTK: false)
                return
            }
            guard generation == self.operationGeneration else { return }
            self.netConfigResponse = response
            guard response.isSuccess else {
                self.handleProvisioningFailure(
                    InspectorError.netConfig(code: response.retCode),
                    didHex: didHex,
                    deleteSavedLTK: false
                )
                return
            }

            if response.statusReport {
                self.busyLabel = L("Waiting for NetConfigResult…", "正在等待 NetConfigResult…", "正在等待 NetConfigResult…")
                let result: GBNetConfigResult
                do {
                    result = try await self.client.waitForNetConfigResult()
                } catch {
                    guard generation == self.operationGeneration else { return }
                    self.handleProvisioningFailure(error, didHex: didHex, deleteSavedLTK: true)
                    return
                }
                guard generation == self.operationGeneration else { return }
                self.netConfigResult = result
                guard result.isSuccess else {
                    self.handleProvisioningFailure(
                        InspectorError.netConfig(code: result.statusCode),
                        didHex: didHex,
                        deleteSavedLTK: true
                    )
                    return
                }
                if let lan = self.currentLANService(didHex: didHex, requireResolved: true) {
                    self.updateSavedDeviceLAN(lan, didHex: didHex, switchTransport: false)
                }
                let message = L(
                    "Wi-Fi provisioning succeeded: \(request.ssidString).",
                    "Wi-Fi 配网成功：\(request.ssidString)。",
                    "Wi-Fi 配網成功：\(request.ssidString)。"
                )
                self.lastProvisioningMessage = message
                self.lastBusinessMessage = message
                self.client.logger.log(
                    .info,
                    .business,
                    "NetConfig provisioning succeeded",
                    "ssid=\(request.ssidString) statusReport=1 result=SUCCESS did=\(didHex)"
                )
                self.refreshSnapshot()
                return
            }

            // StatusReport=0: the device joins Wi-Fi and stops BLE. Disconnect
            // BLE and confirm the device on the LAN via mDNS within 5 minutes.
            self.busyLabel = L(
                "Switching to LAN and waiting for the device…",
                "正在切换到局域网并等待设备上线…",
                "正在切換到區域網路並等待裝置上線…"
            )
            self.client.logger.log(
                .info,
                .business,
                "NetConfig StatusReport=0",
                "did=\(didHex) action=disconnectBLE+waitLAN timeout=\(Int(GBStackConstants.netConfigResultTimeout))s"
            )
            self.teardownBLEConnection(preserveOutcome: true)
            do {
                let service = try await self.waitForLANService(
                    didHex: didHex,
                    timeout: GBStackConstants.netConfigResultTimeout,
                    generation: generation
                )
                guard generation == self.operationGeneration else { return }
                self.netConfigLANService = service
                let host = service.preferredHost ?? "—"
                let port = service.port.map(String.init) ?? "—"
                self.updateSavedDeviceLAN(service, didHex: didHex, switchTransport: true)
                let message = L(
                    "Wi-Fi provisioning succeeded; device found on LAN at \(host):\(port).",
                    "Wi-Fi 配网成功，已在局域网发现设备：\(host):\(port)。",
                    "Wi-Fi 配網成功，已在區域網路發現裝置：\(host):\(port)。"
                )
                self.lastProvisioningMessage = message
                self.lastBusinessMessage = message
                self.client.logger.log(
                    .info,
                    .business,
                    "LAN confirmation succeeded",
                    "did=\(didHex) host=\(host) port=\(port) service=\(service.serviceType)"
                )
                self.refreshSnapshot()
            } catch {
                guard generation == self.operationGeneration else { return }
                self.handleProvisioningFailure(error, didHex: didHex, deleteSavedLTK: true)
            }
        }
    }

    /// Cancels an in-flight Wi-Fi provisioning flow and tears down its BLE
    /// connection. Also clears the last outcome.
    func cancelProvisioning() {
        guard isProvisioning else { return }
        operationGeneration += 1
        ble.disconnect()
        connectedBLEIdentifier = nil
        activeBLEDeviceID = nil
        client.disconnect()
        activeTarget = nil
        activeSavedDeviceID = nil
        sessionInfo = nil
        isBusy = false
        busyLabel = nil
        isProvisioning = false
        clearProvisioningOutcome()
        lastError = nil
        client.logger.log(.info, .ui, "Wi-Fi provisioning cancelled by user")
        refreshSnapshot()
    }

    private func handleBLEDisconnected(identifier: String, error: String?) {
        guard connectedBLEIdentifier == identifier else { return }
        connectedBLEIdentifier = nil
        activeBLEDeviceID = nil
        client.logger.log(
            .warning,
            .transport,
            "BLE peripheral disconnected",
            "identifier=\(identifier) error=\(error ?? "-")"
        )
        client.disconnect()
        sessionInfo = nil
        if isProvisioning {
            // Let the provisioning task observe the failed wait and clean up.
            refreshSnapshot()
            return
        }
        guard activeTarget?.isBLE == true else { return }
        operationGeneration += 1
        activeTarget = nil
        activeSavedDeviceID = nil
        isBusy = false
        busyLabel = nil
        lastError = L(
            "BLE connection was lost.",
            "BLE 连接已断开。",
            "BLE 連線已中斷。"
        )
        refreshSnapshot()
    }

    private func teardownBLEConnection(preserveOutcome: Bool) {
        ble.disconnect()
        connectedBLEIdentifier = nil
        activeBLEDeviceID = nil
        client.disconnect()
        activeTarget = nil
        activeSavedDeviceID = nil
        sessionInfo = nil
        if !preserveOutcome {
            clearProvisioningOutcome()
        }
        refreshSnapshot()
    }

    private func handleProvisioningFailure(_ error: Error, didHex: String, deleteSavedLTK: Bool) {
        if deleteSavedLTK {
            self.deleteSavedLTK(didHex: didHex)
        }
        let message: String
        if let inspectorError = error as? InspectorError, inspectorError == .cancelled {
            message = L(
                "BLE connection was lost during Wi-Fi provisioning.",
                "Wi-Fi 配网过程中 BLE 连接已断开。",
                "Wi-Fi 配網過程中 BLE 連線已中斷。"
            )
        } else {
            message = error.localizedDescription
        }
        lastProvisioningMessage = nil
        lastError = message
        if connectedBLEIdentifier == nil {
            activeTarget = nil
            activeSavedDeviceID = nil
            activeBLEDeviceID = nil
            sessionInfo = nil
        }
        client.logger.log(
            .error,
            .business,
            "NetConfig provisioning failed",
            "did=\(didHex) deletedSavedLTK=\(deleteSavedLTK) error=\(message)"
        )
        refreshSnapshot()
    }

    private func deleteSavedLTK(didHex: String) {
        let target = didHex.uppercased()
        guard !target.isEmpty else { return }
        if let index = savedDevices.firstIndex(where: {
            $0.didHex.caseInsensitiveCompare(target) == .orderedSame
        }) {
            savedDevices[index].savedLTKHex = nil
            savedDevices[index].savedLTKIDHex = nil
            persistSavedDevices()
        }
        manualLTKHex = ""
        manualLTKIDHex = ""
        association = nil
        client.logger.log(.warning, .business, "Deleted LTK and LTK ID", "did=\(target)")
    }

    private func currentLANService(didHex: String, requireResolved: Bool) -> GBDiscoveredService? {
        let target = didHex.uppercased()
        guard !target.isEmpty else { return nil }
        let matches = services.filter { service in
            guard service.deviceIDHex.caseInsensitiveCompare(target) == .orderedSame else { return false }
            if !requireResolved { return true }
            return service.resolved && service.preferredHost != nil && (service.port ?? 0) > 0
        }
        return matches.first(where: { $0.serviceType.hasPrefix("_ISo") }) ?? matches.first
    }

    private func waitForLANService(didHex: String, timeout: TimeInterval, generation: Int) async throws -> GBDiscoveredService {
        if !browserRunning {
            startBrowser()
        }
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if generation != operationGeneration {
                throw InspectorError.cancelled
            }
            if let service = currentLANService(didHex: didHex, requireResolved: true) {
                return service
            }
            if Date() >= deadline {
                throw InspectorError.timeout("LAN discovery for \(didHex)")
            }
            try await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    private func updateSavedDeviceLAN(_ service: GBDiscoveredService, didHex: String, switchTransport: Bool) {
        guard let host = service.preferredHost, let port = service.port, port > 0 else { return }
        let target = didHex.uppercased()
        guard let index = savedDevices.firstIndex(where: {
            $0.didHex.caseInsensitiveCompare(target) == .orderedSame
        }) else { return }
        savedDevices[index].host = host
        savedDevices[index].port = port
        if switchTransport {
            savedDevices[index].transportKindRaw = SavedDevice.TransportKind.udp.rawValue
            savedDevices[index].bleIdentifier = nil
            savedDevices[index].bleName = nil
        }
        savedDevices[index].lastSeenAt = Date()
        persistSavedDevices()
        client.logger.log(
            .info,
            .business,
            "Updated saved device LAN address",
            "did=\(target) host=\(host) port=\(port) transport=\(savedDevices[index].transportKind.rawValue)"
        )
    }

    // MARK: Logging

    private func appendLog(_ entry: InspectorLogEntry) {
        logEntries.append(entry)
        if logEntries.count > maxLogEntries {
            logEntries.removeFirst(logEntries.count - maxLogEntries)
        }
    }

    func clearLogs() {
        client.logger.clear()
        logEntries.removeAll()
    }

    func exportLogText(_ entries: [InspectorLogEntry]) -> String {
        entries.map(\.plainText).joined(separator: "\n")
    }

    /// Convenience writer for UI events into the same detailed log stream.
    func logUI(_ level: InspectorLogLevel, _ title: String, _ detail: String = "") {
        client.logger.log(level, .ui, title, detail)
    }

    // MARK: Async operation driver

    private func run(_ label: String, _ operation: @escaping @MainActor () async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        busyLabel = label
        lastError = nil
        let generation = operationGeneration
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if generation == self.operationGeneration {
                    self.isBusy = false
                    self.busyLabel = nil
                    self.refreshSnapshot()
                }
            }
            do {
                try await operation()
            } catch {
                if let inspectorError = error as? InspectorError, inspectorError == .cancelled {
                    return
                }
                if generation == self.operationGeneration {
                    self.lastError = error.localizedDescription
                    self.client.logger.log(.error, .ui, "Operation failed", "\(label): \(error.localizedDescription)")
                }
            }
        }
    }

    func reportValidationError(_ message: String) {
        fail(message)
    }

    private func fail(_ message: String) {
        lastError = message
        client.logger.log(.error, .ui, "Validation failed", message)
    }

    private func resetConnectionState() {
        productInfo = nil
        association = nil
        sessionInfo = nil
        modelResult = nil
        model = nil
        propertyValues = [:]
        propertyFailures = [:]
        propertyReports = []
        eventReports = []
        aclDeleteNotifications = []
        aclRecords = []
        aclDeleteResults = []
        lastBusinessMessage = nil
        actionResult = nil
        actionResultText = nil
        clearProvisioningOutcome()
    }

    private func clearProvisioningOutcome() {
        netConfigResponse = nil
        netConfigResult = nil
        netConfigLANService = nil
        provisioningDID = nil
        lastProvisioningMessage = nil
    }

    /// True when a NetConfig outcome exists, optionally restricted to a DID.
    func hasProvisioningOutcome(matching didHex: String? = nil) -> Bool {
        guard netConfigResponse != nil
            || netConfigResult != nil
            || netConfigLANService != nil
            || lastProvisioningMessage != nil else {
            return false
        }
        guard let didHex, !didHex.isEmpty,
              let provisioningDID, !provisioningDID.isEmpty else {
            return true
        }
        return provisioningDID.caseInsensitiveCompare(didHex) == .orderedSame
    }

    // MARK: Product info

    func readProductInfo(encrypted: Bool) {
        let label = encrypted
            ? L("Reading encrypted product info…", "正在读取加密产品信息…", "正在讀取加密產品資訊…")
            : L("Reading product info…", "正在读取产品信息…", "正在讀取產品資訊…")
        run(label) {
            let info = try await self.client.readProductInfo(encrypted: encrypted)
            self.productInfo = info
            self.persistProductInfo(info)
        }
    }

    // MARK: Association

    func associate() {
        let source = passcodeSource
        let passcode = self.passcode
        let trimmedName = unitName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmedName.isEmpty ? "GB Inspector" : trimmedName
        var unitID: Data?
        let trimmedUnitID = unitIDHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedUnitID.isEmpty {
            guard let parsed = InspectorFormatters.parseHex(trimmedUnitID), parsed.count == 11 else {
                fail(L(
                    "Unit ID must be 22 hex characters (11 bytes), or leave it empty for a random ID.",
                    "Unit ID 必须是 22 位十六进制字符（11 字节），留空则随机生成。",
                    "Unit ID 必須是 22 位十六進制字元（11 位元組），留空則隨機產生。"
                ))
                return
            }
            unitID = parsed
        }
        let requestChain = requestCertChain
        run(L("Associating…", "正在配置关联…", "正在設定關聯…")) {
            let result = try await self.client.associate(
                passcode: passcode,
                source: source,
                unitName: name,
                unitID: unitID,
                requestCertChain: requestChain
            )
            self.association = result
            self.manualLTKHex = result.ltk.hexString
            self.manualLTKIDHex = result.ltkID.hexString
            self.persistCredentials(ltk: result.ltk, ltkID: result.ltkID)
        }
    }

    // MARK: Session

    func establishSession() {
        guard let ltk = InspectorFormatters.parseHex(manualLTKHex), ltk.count == 16 else {
            fail(L(
                "LTK must be 32 hex characters (16 bytes).",
                "LTK 必须是 32 位十六进制字符（16 字节）。",
                "LTK 必須是 32 位十六進制字元（16 位元組）。"
            ))
            return
        }
        var ltkID: Data
        let trimmedID = manualLTKIDHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedID.isEmpty {
            ltkID = Data(GBCrypto.sha256(ltk).prefix(4))
            manualLTKIDHex = ltkID.hexString
        } else {
            guard let parsed = InspectorFormatters.parseHex(trimmedID), parsed.count == 4 else {
                fail(L(
                    "LTK ID must be 8 hex characters (4 bytes).",
                    "LTK ID 必须是 8 位十六进制字符（4 字节）。",
                    "LTK ID 必須是 8 位十六進制字元（4 位元組）。"
                ))
                return
            }
            ltkID = parsed
        }
        run(L("Establishing session…", "正在建立安全会话…", "正在建立安全會話…")) {
            let info = try await self.client.establishSession(ltk: ltk, ltkID: ltkID)
            self.sessionInfo = info
            self.persistCredentials(ltk: ltk, ltkID: ltkID)
            self.refreshSnapshot()
        }
    }

    func closeSession(reason: UInt8 = 0) {
        run(L("Closing session…", "正在关闭会话…", "正在關閉會話…")) {
            try await self.client.closeSession(reason: reason)
            self.sessionInfo = nil
            self.refreshSnapshot()
        }
    }

    func sendHeartbeat() {
        run(L("Sending heartbeat…", "正在发送心跳…", "正在傳送心跳…")) {
            try await self.client.sendHeartbeat()
            self.lastBusinessMessage = L("Heartbeat sent.", "心跳已发送。", "心跳已傳送。")
        }
    }

    // MARK: Model transfer

    func queryModel() {
        run(L("Querying local model…", "正在查询本地模型…", "正在查詢本機模型…")) {
            let result = try await self.client.queryModel()
            self.modelResult = result
            self.model = result.model
            self.propertyValues = [:]
            self.propertyFailures = [:]
            if let parseError = result.parseError {
                self.lastBusinessMessage = "Model downloaded but CBOR parse failed: \(parseError)"
            } else {
                let services = result.model?.services.count ?? 0
                let properties = result.model?.allProperties.count ?? 0
                self.lastBusinessMessage = "Model loaded: \(services) service(s), \(properties) propert(ies), \(result.data.count) B, \(InspectorFormatters.milliseconds(result.elapsed))"
            }
        }
    }

    // MARK: Property read / write

    func readProperties(tags: [UInt16]) {
        guard !tags.isEmpty else { return }
        run(L("Reading properties…", "正在读取属性…", "正在讀取屬性…")) {
            let result = try await self.client.readProperties(tags: tags)
            for entry in result.entries {
                switch entry.kind {
                case .value(let data):
                    self.propertyValues[entry.tag] = data
                    self.propertyFailures.removeValue(forKey: entry.tag)
                case .failure(let code):
                    self.propertyFailures[entry.tag] = code
                }
            }
            self.lastBusinessMessage = self.describeReadResult(result)
        }
    }

    func readAllReadableProperties() {
        guard let model else { return }
        let tags = model.allProperties.filter(\.isReadable).map(\.tag)
        guard !tags.isEmpty else {
            fail(L("The loaded model has no readable properties.", "已加载的模型没有可读属性。", "已載入的模型沒有可讀屬性。"))
            return
        }
        readProperties(tags: tags)
    }

    func writeProperty(tag: UInt16, value: Data, validTimeText: String) {
        let validTime: UInt32?
        let trimmed = validTimeText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            validTime = nil
        } else if let parsed = UInt32(trimmed) {
            validTime = parsed
        } else {
            fail(L(
                "Valid time must be a Unix timestamp in seconds.",
                "有效时间必须是 Unix 秒级时间戳。",
                "有效時間必須是 Unix 秒級時間戳。"
            ))
            return
        }
        let label = validTime == nil
            ? L("Writing property…", "正在写入属性…", "正在寫入屬性…")
            : L("Writing timed property…", "正在定时写入属性…", "正在定時寫入屬性…")
        run(label) {
            let result = try await self.client.writeProperties(
                [GBPropertyWriteItem(tag: tag, value: value)],
                validTime: validTime
            )
            if result.retCode == 0 && result.failures.isEmpty {
                self.propertyValues[tag] = value
                self.propertyFailures.removeValue(forKey: tag)
            } else if let failure = result.failures.first(where: { $0.tag == tag }) ?? result.failures.first,
                      let feedback = failure.feedback {
                self.propertyFailures[tag] = feedback
            }
            self.lastBusinessMessage = self.describeWriteResult(result, tag: tag)
        }
    }

    // MARK: Action invoke

    func invokeAction(cid: UInt8, aid: UInt8, inputsTLVHex: String, validTimeText: String) {
        let trimmedInputs = inputsTLVHex.trimmingCharacters(in: .whitespacesAndNewlines)
        var inputs: [UInt8: Data] = [:]
        if !trimmedInputs.isEmpty {
            guard let raw = InspectorFormatters.parseHex(trimmedInputs) else {
                fail(L(
                    "Action arguments must be hex TLV data (PID | length | value).",
                    "方法入参必须是十六进制 TLV 数据（PID | 长度 | 值）。",
                    "方法入參必須是十六進制 TLV 資料（PID | 長度 | 值）。"
                ))
                return
            }
            do {
                let items = try GBTLVItem.decodeNested(raw)
                for item in items {
                    inputs[item.tag] = item.value
                }
            } catch {
                fail("Invalid nested TLV: \(error.localizedDescription)")
                return
            }
        }
        let validTime: UInt32?
        let trimmedTime = validTimeText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedTime.isEmpty {
            validTime = nil
        } else if let parsed = UInt32(trimmedTime) {
            validTime = parsed
        } else {
            fail(L(
                "Valid time must be a Unix timestamp in seconds.",
                "有效时间必须是 Unix 秒级时间戳。",
                "有效時間必須是 Unix 秒級時間戳。"
            ))
            return
        }
        let label = validTime == nil
            ? L("Invoking action…", "正在调用方法…", "正在呼叫方法…")
            : L("Invoking timed action…", "正在定时调用方法…", "正在定時呼叫方法…")
        run(label) {
            let result = try await self.client.invokeAction(
                cid: cid,
                aid: aid,
                inputs: inputs,
                validTime: validTime
            )
            self.actionResult = result
            self.actionResultText = self.describeActionResult(result)
            self.lastBusinessMessage = self.actionResultText
        }
    }

    // MARK: ACL

    func queryACL(mode: UInt8) {
        aclMode = mode
        let label = L("Querying ACL…", "正在查询 ACL…", "正在查詢 ACL…")
        run(label) {
            let records = try await self.client.queryACL(mode: mode)
            self.aclRecords = records
            self.lastBusinessMessage = "ACL query mode \(mode): \(records.count) record(s)"
        }
    }

    func deleteACL(ltkID: Data) {
        run(L("Deleting ACL record…", "正在删除 ACL 记录…", "正在刪除 ACL 記錄…")) {
            let results = try await self.client.deleteACL(ltkIDs: [ltkID])
            self.aclDeleteResults = results
            let ok = results.allSatisfy(\.success)
            self.lastBusinessMessage = "ACL delete \(ltkID.hexString): \(ok ? "success" : "failed")"
            self.refreshSnapshot()
        }
    }

    // MARK: Notifications

    private func handlePropertyReport(_ report: GBPropertyReport) {
        propertyReports.insert(report, at: 0)
        for entry in report.entries {
            switch entry.kind {
            case .value(let data):
                propertyValues[entry.tag] = data
                propertyFailures.removeValue(forKey: entry.tag)
            case .failure(let code):
                propertyFailures[entry.tag] = code
            }
        }
    }

    // MARK: Result summaries

    private func describeReadResult(_ result: GBPropertyReadResult) -> String {
        let entries = result.entries.map(describeEntry(_:)).joined(separator: ", ")
        return "Read retCode=\(GBProtocolNames.businessRetCode(result.retCode)) (\(result.retCode)) [\(entries)]"
    }

    private func describeWriteResult(_ result: GBPropertyWriteResult, tag: UInt16) -> String {
        let failures = result.failures.map(describeEntry(_:)).joined(separator: ", ")
        var text = String(format: "Write 0x%04X retCode=%@ (%d)", tag, GBProtocolNames.businessRetCode(result.retCode), result.retCode)
        if !failures.isEmpty {
            text += " failures=[\(failures)]"
        }
        return text
    }

    private func describeActionResult(_ result: GBActionInvokeResult) -> String {
        var parts: [String] = ["retCode=\(GBProtocolNames.businessRetCode(result.retCode)) (\(result.retCode))"]
        if let cid = result.cid, let aid = result.aid {
            parts.insert(String(format: "CID %d AID %d", cid, aid), at: 0)
        }
        if let feedback = result.feedback {
            parts.append("feedback=\(GBProtocolNames.feedback(feedback)) (\(feedback))")
        }
        if !result.outputs.isEmpty {
            let outputs = result.outputs.keys.sorted().map { pid in
                "\(pid)=\(result.outputs[pid]?.hexString ?? "")"
            }.joined(separator: ", ")
            parts.append("outputs=[\(outputs)]")
        }
        return parts.joined(separator: " · ")
    }

    private func describeEntry(_ entry: GBBusinessEntry) -> String {
        let tag = String(format: "0x%04X", entry.tag)
        switch entry.kind {
        case .value(let data):
            return "\(tag)=\(data.hexString)"
        case .failure(let code):
            return "\(tag)=ERR(\(GBProtocolNames.feedback(code)) \(code))"
        }
    }

    // MARK: Model helpers

    func property(tag: UInt16) -> GBRemoteProperty? {
        model?.property(tag: tag)
    }

    func displayValue(for property: GBRemoteProperty) -> String {
        if let feedback = propertyFailures[property.tag] {
            return "ERROR \(GBProtocolNames.feedback(feedback)) (\(feedback))"
        }
        guard let data = propertyValues[property.tag] else { return "—" }
        do {
            let value = try property.decode(data)
            return property.displayText(for: value)
        } catch {
            return "raw \(data.hexString)"
        }
    }

    func rawValueHex(for property: GBRemoteProperty) -> String {
        guard let data = propertyValues[property.tag] else { return "—" }
        return data.hexString
    }

    func draftText(for property: GBRemoteProperty) -> String {
        guard let data = propertyValues[property.tag],
              let value = try? property.decode(data) else {
            return ""
        }
        return GBValueInput.rawString(format: property.parsedFormat, value: value)
    }

    func encodePropertyText(_ property: GBRemoteProperty, text: String) -> Data? {
        guard let value = GBValueInput.parse(format: property.parsedFormat, text: text) else { return nil }
        return try? property.encode(value)
    }
}
