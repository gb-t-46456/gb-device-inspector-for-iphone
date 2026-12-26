import GBInspectorKit
import SwiftUI

enum InspectorRoute: Hashable {
    case saved(UUID)
    case ble(String)
    case service(String)
    case manual
}

struct InspectorRootView: View {
    @EnvironmentObject private var store: InspectorStore
    @EnvironmentObject private var settings: AppSettings

    @State private var path: [InspectorRoute] = []
    @State private var isScannerPresented = false

    var body: some View {
        NavigationStack(path: $path) {
            rootList
                .navigationTitle(L("GB Device Inspector", "国标设备调试端", "國標裝置偵錯端"))
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: InspectorRoute.self) { route in
                    destination(for: route)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            ForEach(AppLanguage.allCases) { language in
                                Button {
                                    settings.language = language
                                } label: {
                                    if language == settings.language {
                                        Label(language.nativeName, systemImage: "checkmark")
                                    } else {
                                        Text(language.nativeName)
                                    }
                                }
                            }
                        } label: {
                            Label(settings.language.nativeName, systemImage: "globe")
                        }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            store.isManualSheetPresented = true
                        } label: {
                            Label(L("Connect Manually", "手动连接", "手動連線"), systemImage: "keyboard")
                        }
                        Button {
                            store.isLogsPresented = true
                        } label: {
                            Label(L("Debug Log", "调试日志", "偵錯日誌"), systemImage: "terminal")
                        }
                    }
                }
        }
        .sheet(isPresented: $store.isManualSheetPresented) {
            ManualConnectSheet {
                store.isManualSheetPresented = false
                path.append(.manual)
            }
            .environmentObject(store)
        }
        .sheet(isPresented: $store.isLogsPresented) {
            LogSheetView()
                .environmentObject(store)
        }
        .fullScreenCover(isPresented: $isScannerPresented) {
            QRScanFlowView(
                onCancel: { isScannerPresented = false },
                onAdd: { qr in
                    let saved = store.add(qr: qr)
                    isScannerPresented = false
                    path.append(.saved(saved.id))
                    store.pairSavedDevice(id: saved.id)
                }
            )
        }
        .alert(L("Operation failed", "操作失败", "操作失敗"), isPresented: errorPresented) {
            Button(L("OK", "好", "好"), role: .cancel) {}
        } message: {
            Text(store.lastError ?? "")
        }
    }

    @ViewBuilder
    private func destination(for route: InspectorRoute) -> some View {
        switch route {
        case .saved(let id):
            SavedDeviceDetailView(deviceID: id)
        case .ble(let id):
            BLEDeviceDetailView(deviceID: id)
        case .service(let id):
            DiscoveredDeviceDetailView(serviceID: id)
        case .manual:
            ManualConnectionDetailView()
        }
    }

    private var errorPresented: Binding<Bool> {
        Binding(
            get: { store.lastError != nil },
            set: { if !$0 { store.lastError = nil } }
        )
    }

    private var rootList: some View {
        List {
            Section {
                if store.savedDevices.isEmpty {
                    emptySavedRow
                } else {
                    ForEach(store.savedDevices) { device in
                        NavigationLink(value: InspectorRoute.saved(device.id)) {
                            SavedDeviceRow(
                                device: device,
                                isActive: store.activeSavedDeviceID == device.id && store.activeTarget != nil
                            )
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                store.deleteSavedDevice(id: device.id)
                            } label: {
                                Label(L("Delete", "删除", "刪除"), systemImage: "trash")
                            }
                            Button {
                                path.append(.saved(device.id))
                                store.pairSavedDevice(id: device.id)
                            } label: {
                                Label(L("Connect", "连接", "連線"), systemImage: "link")
                            }
                            .tint(Palette.accent)
                        }
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("GB / IISH")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text(L("LAN & BLE Device Inspector", "局域网与 BLE 设备调试端", "區域網路與 BLE 裝置偵錯端"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .textCase(nil)
                .padding(.bottom, 4)
            }

            bleSection

            Section {
                discoveryContent
            } header: {
                HStack {
                    Text(L("DISCOVERED DEVICES", "发现的设备", "發現的裝置"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(store.services.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Button {
                        store.toggleBrowser()
                    } label: {
                        Image(systemName: store.browserRunning ? "stop.circle" : "play.circle")
                            .font(.body)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(store.browserRunning
                        ? L("Stop DNS-SD browsing", "停止 DNS-SD 浏览", "停止 DNS-SD 瀏覽")
                        : L("Start DNS-SD browsing", "开始 DNS-SD 浏览", "開始 DNS-SD 瀏覽"))
                }
                .textCase(nil)
            } footer: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Controller DID", "控制端 DID", "控制端 DID"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text(store.snapshot.controllerDIDHex)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Palette.canvas)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            scanBar
        }
    }

    private var emptySavedRow: some View {
        VStack(spacing: 10) {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Palette.accent)
            Text(L("No Saved Devices", "尚未添加设备", "尚未新增裝置"))
                .font(.headline)
            Text(L(
                "Start a simulated device, then scan the pairing QR code it displays to add the device here.",
                "启动模拟器中的设备，然后扫描设备显示的添加设备二维码，即可将设备添加到此处。",
                "啟動模擬器中的裝置，然後掃描裝置顯示的新增裝置 QR Code，即可將裝置新增至此。"
            ))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            Button {
                isScannerPresented = true
            } label: {
                Label(L("Scan QR Code", "扫描二维码", "掃描 QR Code"), systemImage: "qrcode.viewfinder")
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    @ViewBuilder
    private var discoveryContent: some View {
        if !store.browserRunning {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("DNS-SD browsing is stopped", "DNS-SD 浏览已停止", "DNS-SD 瀏覽已停止"))
                    .font(.subheadline.weight(.semibold))
                Text(L(
                    "Start browsing to discover devices advertising _ISp._udp or _ISo._udp on the local network.",
                    "开始浏览后，将发现局域网中广播 _ISp._udp 或 _ISo._udp 的设备。",
                    "開始瀏覽後，將發現區域網路中廣播 _ISp._udp 或 _ISo._udp 的裝置。"
                ))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Button(L("Start Browsing", "开始浏览", "開始瀏覽")) {
                    store.startBrowser()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.vertical, 4)
        } else if store.services.isEmpty {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Searching for devices…", "正在搜索设备…", "正在搜尋裝置…"))
                        .font(.subheadline.weight(.medium))
                    Text("_ISp._udp · _ISo._udp")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        } else {
            ForEach(store.services) { service in
                NavigationLink(value: InspectorRoute.service(service.id)) {
                    DiscoveredServiceRow(service: service)
                }
            }
        }
    }

    private var bleSection: some View {
        let scanRequested = store.bleScanning || store.ble.isScanRequested
        return Section {
            bleDiscoveryContent
        } header: {
            HStack {
                Text(L("BLE PROVISIONING", "BLE 配网", "BLE 配網"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(store.bleDevices.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                Button {
                    store.toggleBLEScan()
                } label: {
                    Image(systemName: scanRequested ? "stop.circle" : "play.circle")
                        .font(.body)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(scanRequested
                    ? L("Stop BLE scan", "停止 BLE 扫描", "停止 BLE 掃描")
                    : L("Start BLE scan", "开始 BLE 扫描", "開始 BLE 掃描"))
            }
            .textCase(nil)
        } footer: {
            Text(L(
                "BLE devices advertise service data for 0xFFF0. Select a device to pair over BLE (GATT 0xFFF0, notify 0xFFF1, write 0xFFF2) and configure Wi-Fi in the connected overview.",
                "BLE 设备广播 0xFFF0 服务数据。选择设备后可通过 BLE（GATT 0xFFF0，通知 0xFFF1，写 0xFFF2）配对，并在连接后的概览页配置 Wi-Fi。",
                "BLE 裝置廣播 0xFFF0 服務資料。選擇裝置後可透過 BLE（GATT 0xFFF0，通知 0xFFF1，寫 0xFFF2）配對，並在連線後的概覽頁設定 Wi-Fi。"
            ))
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .textCase(nil)
        }
    }

    @ViewBuilder
    private var bleDiscoveryContent: some View {
        if store.bleAvailability != .poweredOn {
            VStack(alignment: .leading, spacing: 8) {
                Text(store.bleAvailability.localizedTitle)
                    .font(.subheadline.weight(.semibold))
                Text(bleAvailabilityHint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("Retry BLE Scan", "重试 BLE 扫描", "重試 BLE 掃描")) {
                    store.startBLEScan()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.vertical, 4)
        } else if store.bleDevices.isEmpty {
            if store.bleScanning || store.ble.isScanRequested {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Scanning for BLE devices…", "正在扫描 BLE 设备…", "正在掃描 BLE 裝置…"))
                            .font(.subheadline.weight(.medium))
                        Text("0xFFF0 · GATT 0xFFF0 / 0xFFF1 / 0xFFF2")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("BLE scan is stopped", "BLE 扫描已停止", "BLE 掃描已停止"))
                        .font(.subheadline.weight(.semibold))
                    Text(L(
                        "Start scanning to discover GB devices advertising the 0xFFF0 BLE provisioning service data.",
                        "开始扫描以发现广播 0xFFF0 BLE 配网服务数据的国标设备。",
                        "開始掃描以發現廣播 0xFFF0 BLE 配網服務資料的國標裝置。"
                    ))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    Button(L("Start BLE Scan", "开始 BLE 扫描", "開始 BLE 掃描")) {
                        store.startBLEScan()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.vertical, 4)
            }
        } else {
            ForEach(store.bleDevices) { device in
                NavigationLink(value: InspectorRoute.ble(device.id)) {
                    BLEDeviceRow(
                        device: device,
                        isActive: store.activeBLEDeviceID == device.id
                            && store.activeTarget?.isBLE == true
                    )
                }
            }
        }
    }

    private var bleAvailabilityHint: String {
        switch store.bleAvailability {
        case .unknown:
            return L(
                "Waiting for Bluetooth state. The system may ask for Bluetooth permission the first time you scan.",
                "正在等待蓝牙状态。首次扫描时系统可能会请求蓝牙权限。",
                "正在等待藍牙狀態。首次掃描時系統可能會請求藍牙權限。"
            )
        case .poweredOff:
            return L(
                "Turn on Bluetooth in Settings or Control Center, then retry the BLE scan.",
                "请在“设置”或控制中心中开启蓝牙，然后重试 BLE 扫描。",
                "請在「設定」或控制中心中開啟藍牙，然後重試 BLE 掃描。"
            )
        case .unauthorized:
            return L(
                "Allow Bluetooth access for GB Device Inspector in Settings → Privacy & Security → Bluetooth, then retry.",
                "请在“设置 → 隐私与安全性 → 蓝牙”中允许“GB Device Inspector”访问蓝牙，然后重试。",
                "請在「設定 → 隱私權與安全性 → 藍牙」中允許「GB Device Inspector」存取藍牙，然後重試。"
            )
        case .unsupported:
            return L(
                "This device does not support Bluetooth Low Energy.",
                "此设备不支持低功耗蓝牙（BLE）。",
                "此裝置不支援低功耗藍牙（BLE）。"
            )
        case .resetting:
            return L(
                "Bluetooth is resetting. Wait a moment and retry the BLE scan.",
                "蓝牙正在重置，请稍后重试 BLE 扫描。",
                "藍牙正在重置，請稍後重試 BLE 掃描。"
            )
        case .poweredOn:
            return ""
        }
    }

    private var scanBar: some View {
        VStack(spacing: 0) {
            Divider()
            Button {
                isScannerPresented = true
            } label: {
                Label(L("Scan QR Code to Add Device", "扫码添加设备", "掃碼新增裝置"), systemImage: "qrcode.viewfinder")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(.bar)
    }
}

// MARK: - Rows

private struct SavedDeviceRow: View {
    let device: SavedDevice
    let isActive: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill((device.hasSavedLTK ? Palette.success : (device.isBLE ? Palette.info : Palette.accent)).opacity(0.15))
                Image(systemName: device.hasSavedLTK
                    ? "lock.shield"
                    : (device.isBLE ? "dot.radiowaves.left.and.right" : "qrcode"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(device.hasSavedLTK ? Palette.success : (device.isBLE ? Palette.info : Palette.accent))
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(device.name)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    if isActive {
                        Pill(
                            text: L("Active", "当前", "目前"),
                            color: Palette.success
                        )
                    }
                    if device.isBLE {
                        Pill(text: "BLE", color: Palette.info)
                    }
                    if device.hasSavedLTK {
                        Pill(
                            text: L("LTK saved", "已存 LTK", "已存 LTK"),
                            color: Palette.success
                        )
                    }
                }
                Text(device.endpointText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("DID \(device.didHex)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct DiscoveredServiceRow: View {
    let service: GBDiscoveredService

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill((service.isAssociated ? Palette.success : Palette.info).opacity(0.15))
                Image(systemName: service.isAssociated ? "lock.shield" : "dot.radiowaves.left.and.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(service.isAssociated ? Palette.success : Palette.info)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(service.name)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Pill(
                        text: service.isAssociated ? "_ISo" : "_ISp",
                        color: service.isAssociated ? Palette.success : Palette.info
                    )
                }
                Text(service.addressText + (service.port.map { ":\($0)" } ?? ""))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if service.resolved {
                    Text(service.modelIDHex.map { "ModelID \($0)" } ?? L("Resolved", "已解析", "已解析"))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                } else {
                    Text(service.resolveError ?? L("Resolving…", "解析中…", "解析中…"))
                        .font(.system(size: 10))
                        .foregroundStyle(service.resolveError == nil ? Color.secondary : Palette.warning)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Manual connect sheet

struct ManualConnectSheet: View {
    @EnvironmentObject private var store: InspectorStore
    @Environment(\.dismiss) private var dismiss
    let onConnected: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L("Host", "主机", "主機"), text: $store.manualHost)
                        .font(.system(size: 14, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField(L("UDP Port", "UDP 端口", "UDP 連接埠"), text: $store.manualPort)
                        .font(.system(size: 14, design: .monospaced))
                        .keyboardType(.numberPad)
                    TextField(L("Device DID (optional)", "设备 DID（可选）", "裝置 DID（可選）"), text: $store.manualDID)
                        .font(.system(size: 14, design: .monospaced))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                } footer: {
                    Text(L(
                        "Connect directly to a device's UDP address without mDNS. Device DID is required for association and session establishment; discovered devices fill it from the mDNS TXT record.",
                        "无需 mDNS，直接连接设备的 UDP 地址。配置关联与建立会话时必须提供设备 DID；通过 mDNS 发现的设备会从 TXT 记录自动填入。",
                        "無需 mDNS，直接連線裝置的 UDP 位址。設定關聯與建立會話時必須提供裝置 DID；透過 mDNS 發現的裝置會從 TXT 記錄自動填入。"
                    ))
                }
            }
            .navigationTitle(L("Connect Manually", "手动连接", "手動連線"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel", "取消", "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Connect", "连接", "連線")) {
                        if store.connectManual(
                            host: store.manualHost,
                            portText: store.manualPort,
                            didText: store.manualDID
                        ) {
                            onConnected()
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
