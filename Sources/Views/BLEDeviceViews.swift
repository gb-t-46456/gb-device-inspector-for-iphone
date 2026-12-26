import Foundation
import GBDeviceCoreKit
import GBInspectorKit
import SwiftUI

// MARK: - BLE device row

struct BLEDeviceRow: View {
    let device: BLEDiscoveredDevice
    let isActive: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Palette.info.opacity(0.15))
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.info)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(device.displayName)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Pill(text: "BLE", color: Palette.info)
                    if isActive {
                        Pill(text: L("Active", "当前", "目前"), color: Palette.success)
                    }
                    if device.isNotConfigurable {
                        Pill(text: L("Associated", "已关联", "已關聯"), color: Palette.success)
                    }
                }
                Text("DID \(device.didHex) · \(String(format: "%02X", device.advertisement.version))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("RSSI \(device.rssi) dBm · \(device.id)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - BLE device detail

struct BLEDeviceDetailView: View {
    @EnvironmentObject private var store: InspectorStore
    let deviceID: String

    var body: some View {
        Group {
            if let target = store.activeTarget,
               target.isBLE,
               target.bleIdentifier == deviceID {
                InspectorConnectedView(target: target)
                    .navigationTitle(store.activeSavedDeviceID.flatMap { store.savedDevice(id: $0)?.name }
                        ?? store.bleDevice(id: deviceID)?.displayName
                        ?? "BLE Device")
                    .navigationBarTitleDisplayMode(.inline)
            } else if let device = store.bleDevice(id: deviceID) {
                overview(device)
                    .navigationTitle(device.displayName)
                    .navigationBarTitleDisplayMode(.inline)
                    .onAppear {
                        store.prepareForBLEDevice(device)
                    }
            } else {
                ContentUnavailableView(
                    L("BLE Device Unavailable", "BLE 设备不可用", "BLE 裝置無法使用"),
                    systemImage: "dot.radiowaves.left.and.right",
                    description: Text(L(
                        "This BLE device is no longer in the scan list. Start a BLE scan and select it again.",
                        "该 BLE 设备已不在扫描列表中。请重新开始 BLE 扫描后再选择。",
                        "該 BLE 裝置已不在掃描清單中。請重新開始 BLE 掃描後再選擇。"
                    ))
                )
                .navigationTitle(L("BLE Device", "BLE 设备", "BLE 裝置"))
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private func overview(_ device: BLEDiscoveredDevice) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerCard(device)
                advertisementCard(device)
                pairingCard(device)
                if store.hasProvisioningOutcome(matching: device.didHex) {
                    ProvisioningOutcomeCard(didHex: device.didHex)
                }
            }
            .padding(16)
        }
        .background(Palette.canvas.ignoresSafeArea())
    }

    private func headerCard(_ device: BLEDiscoveredDevice) -> some View {
        let saved = store.savedDevice(matchingDID: device.didHex)
        let hasSavedLTK = saved?.hasSavedLTK == true
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Palette.info.opacity(0.14))
                    Image(systemName: hasSavedLTK ? "lock.shield" : "dot.radiowaves.left.and.right")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(hasSavedLTK ? Palette.success : Palette.info)
                }
                .frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text(device.displayName)
                        .font(.system(size: 19, weight: .bold))
                    Text("BLE · \(device.id)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("DID \(device.didHex)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }

            FlowLayout(spacing: 6) {
                Pill(text: "BLE", color: Palette.info)
                Pill(
                    text: device.isNotConfigurable
                        ? L("Not configurable (associated)", "不可配置（已关联）", "不可設定（已關聯）")
                        : L("Configurable", "可配置", "可設定"),
                    color: device.isNotConfigurable ? Palette.success : Palette.info
                )
                Pill(text: "\(device.advertisement.provisioningTransportVersion)", color: .secondary)
                if let capability = saved?.capability {
                    Pill(text: String(format: "Cap 0x%04X", capability), color: Palette.info)
                }
                if hasSavedLTK {
                    Pill(text: L("LTK saved", "已保存 LTK", "已儲存 LTK"), color: Palette.success)
                }
            }

            if store.isBusy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(store.busyLabel ?? L("Working…", "处理中…", "處理中…"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Text(L(
                "Connects to the BLE peripheral, enables notifications on 0xFFF1, then reads product info and either opens a session with the saved LTK or associates with the passcode below.",
                "连接 BLE 外设，启用 0xFFF1 通知，读取明文产品信息后优先使用已保存的 LTK 建立会话，否则使用下方配对码完成配置关联。",
                "連線 BLE 周邊，啟用 0xFFF1 通知，讀取明文產品資訊後優先使用已儲存的 LTK 建立會話，否則使用下方配對碼完成設定關聯。"
            ))
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    private func advertisementCard(_ device: BLEDiscoveredDevice) -> some View {
        let adv = device.advertisement
        return VStack(alignment: .leading, spacing: 10) {
            Text(L("BLE Advertisement", "BLE 广播信息", "BLE 廣播資訊"))
                .font(.system(size: 13, weight: .semibold))
            LabeledRow(title: L("Identifier", "蓝牙标识", "藍牙識別"), value: device.id, mono: true)
            LabeledRow(title: L("Local name", "广播名称", "廣播名稱"), value: device.name.isEmpty ? "—" : device.name, mono: true)
            LabeledRow(title: "RSSI", value: "\(device.rssi) dBm", mono: true)
            LabeledRow(
                title: L("Advertisement version", "广播版本", "廣播版本"),
                value: String(format: "0x%02X (low nibble 0x%X)", adv.version, adv.advertisementVersion),
                mono: true
            )
            LabeledRow(
                title: L("Provisioning transport version", "配网传输版本", "配網傳輸版本"),
                value: String(format: "0x%X", adv.provisioningTransportVersion),
                mono: true
            )
            LabeledRow(title: "Device DID", value: device.didHex, mono: true)
            LabeledRow(title: "BrandID", value: adv.brandID, mono: true)
            LabeledRow(title: "CategoryID", value: adv.categoryID, mono: true)
            LabeledRow(title: "DescriptionCode", value: adv.descriptionCode, mono: true)
            LabeledRow(
                title: L("Capability", "能力位掩码", "能力位元遮罩"),
                value: String(format: "0x%04X", adv.capability),
                mono: true
            )
            if let queryID = adv.productInfoQueryID {
                LabeledRow(title: "ProductInfoQueryID", value: queryID, mono: true)
            } else if let extendData = adv.extendData {
                LabeledRow(title: "ExtendData", value: extendData, mono: true)
            }
            LabeledRow(
                title: L("Flags AD", "Flags AD", "Flags AD"),
                value: String(format: "0x%02X", adv.flags),
                mono: true
            )
            LabeledRow(
                title: L("Last seen", "最近发现", "最近發現"),
                value: InspectorFormatters.dateTime(device.lastSeen),
                mono: true
            )
            Text(L(
                "Advertisement: flags 0x06 + service data for 0xFFF0 (version, DID, brand/category/description IDs, capability, ProductInfoQueryID or ExtendData). GATT service 0xFFF0 with notify 0xFFF1 and write 0xFFF2.",
                "广播格式：flags 0x06 + 0xFFF0 服务数据（版本、DID、品牌/品类/描述 ID、能力位、ProductInfoQueryID 或扩展数据）。GATT 服务 0xFFF0，通知特征 0xFFF1，写特征 0xFFF2。",
                "廣播格式：flags 0x06 + 0xFFF0 服務資料（版本、DID、品牌/品類/描述 ID、能力位、ProductInfoQueryID 或擴充資料）。GATT 服務 0xFFF0，通知特徵 0xFFF1，寫特徵 0xFFF2。"
            ))
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    private func pairingCard(_ device: BLEDiscoveredDevice) -> some View {
        let saved = store.savedDevice(matchingDID: device.didHex)
        let hasSavedLTK = saved?.hasSavedLTK == true
        return VStack(alignment: .leading, spacing: 12) {
            Text(L("BLE Pairing & Connection", "BLE 配对与连接", "BLE 配對與連線"))
                .font(.system(size: 13, weight: .semibold))

            if let saved, saved.hasSavedLTK {
                Text(L(
                    "A saved LTK for this device was found. Connect with the saved LTK first; if the device rejects it, the inspector retries with the passcode below.",
                    "已找到该设备的已保存 LTK。将优先使用已保存 LTK 建立会话；若设备拒绝，则使用下方配对码重新关联。",
                    "已找到該裝置的已儲存 LTK。將優先使用已儲存 LTK 建立會話；若裝置拒絕，則使用下方配對碼重新關聯。"
                ))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            FormRow(L("Passcode source", "配对码来源", "配對碼來源")) {
                Picker("", selection: $store.passcodeSource) {
                    ForEach(GBPasscodeSource.allCases, id: \.rawValue) { source in
                        Text(source.localizedTitle).tag(source)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            FormRow(L("Passcode", "配对码", "配對碼")) {
                TextField(
                    store.passcodeSource == .noOOB
                        ? L("Not used for No-OOB", "No-OOB 不使用配对码", "No-OOB 不使用配對碼")
                        : L("11-digit passcode", "配对码", "配對碼"),
                    text: $store.passcode
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5, design: .monospaced))
                .keyboardType(.numberPad)
                .disabled(store.passcodeSource == .noOOB)
            }
            FormRow(L("Unit name", "控制端名称", "控制端名稱")) {
                TextField("GB Inspector", text: $store.unitName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5))
            }
            FormRow(L("Unit ID (hex)", "Unit ID（十六进制）", "Unit ID（十六進制）")) {
                TextField(L("optional, 11 bytes → random", "可选，11 字节，留空随机", "可選，11 位元組，留空隨機"), text: $store.unitIDHex)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            FormRow(L("Attestation", "设备证明", "裝置證明")) {
                Toggle(L("Request certificate chain", "请求证书链", "請求憑證鏈"), isOn: $store.requestCertChain)
                    .font(.system(size: 12.5))
            }

            Button {
                store.connectBLEDevice(identifier: device.id)
            } label: {
                Label(
                    hasSavedLTK
                        ? L("Connect over BLE with Saved LTK", "通过 BLE 使用已保存 LTK 连接", "透過 BLE 使用已儲存 LTK 連線")
                        : L("Connect over BLE & Pair", "通过 BLE 连接并配对", "透過 BLE 連線並配對"),
                    systemImage: "link.circle.fill"
                )
                .font(.headline)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(store.isBusy || store.bleAvailability != .poweredOn)

            if store.bleAvailability != .poweredOn {
                Text(L(
                    "Bluetooth must be powered on before connecting over BLE.",
                    "必须开启蓝牙后才能通过 BLE 连接。",
                    "必須開啟藍牙後才能透過 BLE 連線。"
                ))
                .font(.system(size: 11))
                .foregroundStyle(Palette.warning)
            }

            Text(L(
                "After the secure session is established, BLE non-IP frames use the 4-byte MIC. Wi-Fi provisioning is available in the Overview tab once the session is active.",
                "安全会话建立后，BLE 非 IP 帧使用 4 字节 MIC。会话建立后可在“概览”页签中配置 Wi-Fi。",
                "安全會話建立後，BLE 非 IP 幀使用 4 位元組 MIC。會話建立後可在「概覽」頁籤中設定 Wi-Fi。"
            ))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }
}

// MARK: - Provisioning outcome

/// Content-only NetConfig outcome block, shared by the BLE overview, saved
/// device overview and the NetConfig card inside the connected workspace.
struct ProvisioningOutcomeContent: View {
    @EnvironmentObject private var store: InspectorStore
    let didHex: String?

    var body: some View {
        let succeeded = store.lastProvisioningMessage != nil
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Wi-Fi Provisioning Result", "Wi-Fi 配网结果", "Wi-Fi 配網結果"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Pill(
                    text: succeeded
                        ? L("Success", "成功", "成功")
                        : L("Failed", "失败", "失敗"),
                    color: succeeded ? Palette.success : Palette.danger
                )
            }
            if let message = store.lastProvisioningMessage {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let response = store.netConfigResponse {
                LabeledRow(
                    title: "NetConfigResp RetCode",
                    value: "\(response.retCode) · \(GBProtocolNames.netConfigRetCode(response.retCode))",
                    mono: true
                )
                LabeledRow(
                    title: "StatusReport",
                    value: response.statusReport
                        ? L("1 (wait for NetConfigResult 0x51)", "1（等待 NetConfigResult 0x51）", "1（等待 NetConfigResult 0x51）")
                        : L("0 (disconnect BLE, confirm via LAN mDNS)", "0（断开 BLE，通过局域网 mDNS 确认）", "0（中斷 BLE，透過區域網路 mDNS 確認）"),
                    mono: true
                )
            }
            if let result = store.netConfigResult {
                LabeledRow(
                    title: "NetConfigResult StatusCode",
                    value: "\(result.statusCode) · \(GBProtocolNames.netConfigRetCode(result.statusCode))",
                    mono: true
                )
            }
            if let service = store.netConfigLANService {
                LabeledRow(title: "LAN Service", value: service.serviceType, mono: true)
                LabeledRow(
                    title: "LAN Address",
                    value: "\(service.preferredHost ?? "—"):\(service.port.map(String.init) ?? "—")",
                    mono: true
                )
                LabeledRow(title: "LAN DeviceID", value: service.deviceIDHex, mono: true)
            }
        }
    }
}

struct ProvisioningOutcomeCard: View {
    @EnvironmentObject private var store: InspectorStore
    var didHex: String? = nil

    var body: some View {
        if store.hasProvisioningOutcome(matching: didHex) {
            ProvisioningOutcomeContent(didHex: didHex)
                .card()
        }
    }
}

// MARK: - NetConfig form (BLE connected workspace)

struct NetConfigCard: View {
    @EnvironmentObject private var store: InspectorStore
    @State private var showOptional = false

    var body: some View {
        let canConfigure = store.snapshot.transportKind == .ble
            && store.snapshot.state == .sessionActive
            && store.sessionInfo != nil
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Wi-Fi Provisioning (NetConfig)", "Wi-Fi 配网（NetConfig）", "Wi-Fi 配網（NetConfig）"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if store.isProvisioning {
                    Pill(text: L("Provisioning", "配网中", "配網中"), color: Palette.warning)
                }
            }

            Text(L(
                "Sends NetConfigReq (0x4F) over the encrypted BLE session and waits for NetConfigResp (0x50) + NetConfigResult (0x51) when StatusReport=1. When StatusReport=0 the inspector disconnects BLE and confirms the device on LAN via mDNS.",
                "通过加密 BLE 会话发送 NetConfigReq（0x4F），当 StatusReport=1 时等待 NetConfigResp（0x50）与 NetConfigResult（0x51）。当 StatusReport=0 时断开 BLE，并通过局域网 mDNS 确认设备上线。",
                "透過加密 BLE 會話傳送 NetConfigReq（0x4F），當 StatusReport=1 時等待 NetConfigResp（0x50）與 NetConfigResult（0x51）。當 StatusReport=0 時中斷 BLE，並透過區域網路 mDNS 確認裝置上線。"
            ))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            FormRow("SSID") {
                TextField(L("1–32 bytes", "1–32 字节", "1–32 位元組"), text: $store.netConfigSSID)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            FormRow(L("Password", "密码", "密碼")) {
                SecureField(L("8–64 bytes", "8–64 字节", "8–64 位元組"), text: $store.netConfigPassword)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            DisclosureGroup(isExpanded: $showOptional) {
                VStack(alignment: .leading, spacing: 10) {
                    FormRow(L("Country", "国家码", "國碼")) {
                        TextField(L("optional, 2 uppercase letters (CN/US)", "可选，2 位大写字母（CN/US）", "可選，2 位大寫字母（CN/US）"), text: $store.netConfigCountry)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    }
                    FormRow("BSSID") {
                        TextField(L("optional, 6 bytes hex", "可选，6 字节十六进制", "可選，6 位元組十六進制"), text: $store.netConfigBSSIDHex)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    FormRow(L("Channel", "信道", "通道")) {
                        TextField(L("optional, u16", "可选，u16", "可選，u16"), text: $store.netConfigChannelText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                            .keyboardType(.numberPad)
                    }
                    FormRow(L("Vendor data", "厂商数据", "廠商資料")) {
                        TextField(L("optional, hex ≤ 255 bytes", "可选，十六进制 ≤ 255 字节", "可選，十六進制 ≤ 255 位元組"), text: $store.netConfigVendorDataHex)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                .padding(.top, 8)
            } label: {
                Text(L("Optional parameters (TLV 0x03–0x05, 0x0F)", "可选参数（TLV 0x03–0x05、0x0F）", "可選參數（TLV 0x03–0x05、0x0F）"))
                    .font(.system(size: 12, weight: .medium))
            }

            if store.isProvisioning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(store.busyLabel ?? L("Provisioning…", "配网中…", "配網中…"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L("Cancel", "取消", "取消"), role: .destructive) {
                        store.cancelProvisioning()
                    }
                    .controlSize(.small)
                }
            }

            Button {
                store.configureNetwork()
            } label: {
                Label(L("Configure Wi-Fi", "配置 Wi-Fi", "設定 Wi-Fi"), systemImage: "wifi")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canConfigure || store.isBusy)

            if !canConfigure {
                Text(L(
                    "Establish an active secure session over BLE before sending Wi-Fi configuration.",
                    "请先在 BLE 连接上建立活动的安全会话，再发送 Wi-Fi 配置。",
                    "請先在 BLE 連線上建立活動的安全會話，再傳送 Wi-Fi 設定。"
                ))
                .font(.system(size: 11))
                .foregroundStyle(Palette.warning)
                .fixedSize(horizontal: false, vertical: true)
            }

            Text(L(
                "Timeouts: NetConfigResp 5 s; NetConfigResult or LAN mDNS confirmation up to 5 minutes (300 s). A failed NetConfigResult, LAN confirmation timeout, or lost BLE link deletes the local LTK and LTK ID so the device can be paired again.",
                "超时：NetConfigResp 5 秒；NetConfigResult 或局域网 mDNS 确认最长 5 分钟（300 秒）。NetConfigResult 失败、局域网确认超时或 BLE 连接断开时，会删除本地 LTK 与 LTK ID，以便重新配对。",
                "逾時：NetConfigResp 5 秒；NetConfigResult 或區域網路 mDNS 確認最長 5 分鐘（300 秒）。NetConfigResult 失敗、區域網路確認逾時或 BLE 連線中斷時，會刪除本機 LTK 與 LTK ID，以便重新配對。"
            ))
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if store.hasProvisioningOutcome() {
                Divider()
                ProvisioningOutcomeContent(didHex: nil)
            }
        }
        .card()
    }
}
