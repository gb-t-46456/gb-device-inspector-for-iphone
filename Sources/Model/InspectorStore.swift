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

    // MARK: Saved devices (added from QR)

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

    // MARK: Init

    init() {
        let logger = InspectorLogger(maxBuffered: 20_000)
        self.client = GBInspectorClient(logger: logger)
        self.browser = GBMDNSBrowser()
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

    func makeTarget(for device: SavedDevice) -> InspectorTarget {
        InspectorTarget(
            id: "saved|\(device.id.uuidString)",
            title: device.name,
            host: device.host,
            port: device.port,
            deviceDIDHex: InspectorFormatters.validDIDHex(device.didHex) ?? device.didHex,
            isAssociatedService: device.hasSavedLTK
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
        operationGeneration += 1
        client.disconnect()
        activeTarget = nil
        activeSavedDeviceID = nil
        isBusy = false
        busyLabel = nil
        lastError = nil
        sessionInfo = nil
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
    /// association with the QR passcode before establishing the session.
    func pairSavedDevice(id: UUID) {
        guard !isBusy, let device = savedDevice(id: id) else { return }
        let target = makeTarget(for: device)
        operationGeneration += 1
        let generation = operationGeneration
        isBusy = true
        busyLabel = L("Connecting…", "正在连接…", "正在連線…")
        lastError = nil
        resetConnectionState()
        client.disconnect()
        activeSavedDeviceID = id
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

                var usedSavedSession = false
                self.busyLabel = L("Reading product info…", "正在读取产品信息…", "正在讀取產品資訊…")
                if let info = try? await self.client.readProductInfo(encrypted: false) {
                    self.productInfo = info
                    self.persistProductInfo(info)
                }
                guard generation == self.operationGeneration else { return }

                if let ltk = InspectorFormatters.parseHex(device.savedLTKHex ?? ""), ltk.count == 16 {
                    let ltkID: Data
                    if let savedID = InspectorFormatters.parseHex(device.savedLTKIDHex ?? ""), savedID.count == 4 {
                        ltkID = savedID
                    } else {
                        ltkID = Data(GBCrypto.sha256(ltk).prefix(4))
                    }
                    self.busyLabel = L("Establishing session…", "正在建立安全会话…", "正在建立安全會話…")
                    do {
                        let info = try await self.client.establishSession(ltk: ltk, ltkID: ltkID)
                        guard generation == self.operationGeneration else { return }
                        self.sessionInfo = info
                        self.persistCredentials(ltk: ltk, ltkID: ltkID)
                        self.lastBusinessMessage = L(
                            "Secure session established with the saved LTK.",
                            "已使用已保存的 LTK 建立安全会话。",
                            "已使用已儲存的 LTK 建立安全會話。"
                        )
                        usedSavedSession = true
                    } catch {
                        // The device may have been factory reset or removed this
                        // controller from its ACL; fall back to a fresh association
                        // using the QR passcode.
                        guard generation == self.operationGeneration else { return }
                        self.client.logger.log(
                            .warning,
                            .ui,
                            "Saved LTK session failed, trying association",
                            error.localizedDescription
                        )
                        try await self.associateAndEstablishSession(for: device, generation: generation)
                    }
                } else {
                    try await self.associateAndEstablishSession(for: device, generation: generation)
                }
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
