import GBDeviceCoreKit
import GBInspectorKit
import SwiftUI

// MARK: - Saved QR device

struct SavedDeviceDetailView: View {
    @EnvironmentObject private var store: InspectorStore
    @Environment(\.dismiss) private var dismiss
    let deviceID: UUID

    @State private var confirmDelete = false

    var body: some View {
        Group {
            if let device = store.savedDevice(id: deviceID) {
                if store.activeSavedDeviceID == device.id, let target = store.activeTarget {
                    InspectorConnectedView(target: target)
                        .navigationTitle(device.name)
                        .navigationBarTitleDisplayMode(.inline)
                } else {
                    savedOverview(device)
                        .navigationTitle(device.name)
                        .navigationBarTitleDisplayMode(.inline)
                }
            } else {
                ContentUnavailableView(
                    L("Device Removed", "设备已删除", "裝置已刪除"),
                    systemImage: "trash",
                    description: Text(L(
                        "This device is no longer in the saved list. Scan its QR code again to add it.",
                        "该设备已不在已保存列表中。请重新扫描二维码添加。",
                        "該裝置已不在已儲存清單中。請重新掃描 QR Code 新增。"
                    ))
                )
                .navigationTitle(L("Device", "设备", "裝置"))
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .alert(L("Remove device?", "删除设备？", "刪除裝置？"), isPresented: $confirmDelete) {
            Button(L("Remove", "删除", "刪除"), role: .destructive) {
                store.deleteSavedDevice(id: deviceID)
                dismiss()
            }
            Button(L("Cancel", "取消", "取消"), role: .cancel) {}
        } message: {
            if let device = store.savedDevice(id: deviceID) {
                Text(L(
                    "\(device.name) and its saved LTK will be removed from this iPhone.",
                    "将从本机 iPhone 移除 \(device.name) 及其已保存的 LTK。",
                    "將從本機 iPhone 移除 \(device.name) 及其已儲存的 LTK。"
                ))
            }
        }
    }

    private func savedOverview(_ device: SavedDevice) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerCard(device)
                qrInfoCard(device)
                if store.hasProvisioningOutcome(matching: device.didHex) {
                    ProvisioningOutcomeCard(didHex: device.didHex)
                }
            }
            .padding(16)
        }
        .background(Palette.canvas.ignoresSafeArea())
    }

    private func headerCard(_ device: SavedDevice) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill((device.isBLE ? Palette.info : Palette.accent).opacity(0.14))
                    Image(systemName: device.hasSavedLTK
                        ? "lock.shield"
                        : (device.isBLE ? "dot.radiowaves.left.and.right" : "qrcode"))
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(device.isBLE ? Palette.info : Palette.accent)
                }
                .frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text(device.name)
                        .font(.system(size: 19, weight: .bold))
                    Text(device.endpointText)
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
                Pill(text: device.isBLE ? "BLE" : "UDP", color: device.isBLE ? Palette.info : Palette.accent)
                if let categoryID = device.categoryID {
                    Pill(text: categoryID, color: Palette.info)
                }
                Pill(text: device.passcodeSource.localizedTitle, color: .secondary)
                if let capability = device.capability {
                    Pill(text: String(format: "Cap 0x%04X", capability), color: Palette.info)
                }
                if device.hasSavedLTK {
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

            Button {
                store.pairSavedDevice(id: device.id)
            } label: {
                Label(
                    device.hasSavedLTK
                        ? L("Connect with Saved LTK", "使用已保存的 LTK 连接", "使用已儲存 LTK 連線")
                        : (device.isBLE
                            ? L("Connect over BLE & Pair", "通过 BLE 连接并配对", "透過 BLE 連線並配對")
                            : L("Connect & Pair", "连接并配对", "連線並配對")),
                    systemImage: "link.circle.fill"
                )
                .font(.headline)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(store.isBusy)

            Text(connectDescription(device))
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Label(L("Remove Device", "删除设备", "刪除裝置"), systemImage: "trash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(store.isBusy)
        }
        .card()
    }

    private func connectDescription(_ device: SavedDevice) -> String {
        if device.isBLE {
            if device.hasSavedLTK {
                return L(
                    "Connects over BLE by peripheral identifier, reads product info, and opens a secure session with the saved LTK. If iOS no longer knows the peripheral, the inspector briefly scans to find it; if the device rejects the LTK, it retries with the saved passcode.",
                    "根据外设标识通过 BLE 连接设备并明文读取产品信息，然后使用已保存的 LTK 建立安全会话。如果 iOS 已不认识该外设，会短暂扫描查找；如果设备拒绝该 LTK，则使用已保存的配对码重新关联。",
                    "根據周邊識別透過 BLE 連線裝置並明文讀取產品資訊，然後使用已儲存的 LTK 建立安全會話。如果 iOS 已不認識該周邊，會短暫掃描尋找；如果裝置拒絕該 LTK，則使用已儲存的配對碼重新關聯。"
                )
            }
            return L(
                "Connects over BLE by peripheral identifier, reads product info, associates using the saved passcode, and establishes a secure session. The derived LTK is saved on this iPhone for next time.",
                "根据外设标识通过 BLE 连接设备、明文读取产品信息，使用已保存的配对码完成配置关联并建立安全会话。派生的 LTK 将保存在本机 iPhone 供下次使用。",
                "根據周邊識別透過 BLE 連線裝置、明文讀取產品資訊，使用已儲存的配對碼完成設定關聯並建立安全會話。衍生的 LTK 將儲存在本機 iPhone 供下次使用。"
            )
        }
        if device.hasSavedLTK {
            return L(
                "Connects to the device, reads product info, and opens a secure session with the saved LTK. If the device no longer recognizes the LTK, the inspector retries with the QR passcode.",
                "连接设备并明文读取产品信息，然后使用已保存的 LTK 建立安全会话。如果设备不再识别该 LTK（例如已恢复出厂设置），将自动改用二维码中的配对码重新关联。",
                "連線裝置並明文讀取產品資訊，然後使用已儲存的 LTK 建立安全會話。如果裝置不再識別該 LTK（例如已恢復出廠設定），將自動改用 QR Code 中的配對碼重新關聯。"
            )
        }
        return L(
            "Connects to the device, reads product info, associates using the QR passcode, and establishes a secure session. The derived LTK is saved on this iPhone for next time.",
            "连接设备、明文读取产品信息，使用二维码中的配对码完成配置关联并建立安全会话。派生的 LTK 将保存在本机 iPhone 供下次使用。",
            "連線裝置、明文讀取產品資訊，使用 QR Code 中的配對碼完成設定關聯並建立安全會話。衍生的 LTK 將儲存在本機 iPhone 供下次使用。"
        )
    }

    private func qrInfoCard(_ device: SavedDevice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(device.isBLE
                ? L("BLE Device Information", "BLE 设备信息", "BLE 裝置資訊")
                : L("QR Device Information", "二维码设备信息", "QR Code 裝置資訊"))
                .font(.system(size: 13, weight: .semibold))
            LabeledRow(
                title: L("Transport", "传输方式", "傳輸方式"),
                value: device.isBLE ? "BLE" : "UDP",
                mono: true
            )
            if let bleIdentifier = device.bleIdentifier, !bleIdentifier.isEmpty {
                LabeledRow(title: L("BLE identifier", "BLE 标识", "BLE 識別"), value: bleIdentifier, mono: true)
            }
            if let bleName = device.bleName, !bleName.isEmpty {
                LabeledRow(title: L("BLE name", "BLE 名称", "BLE 名稱"), value: bleName, mono: true)
            }
            if !device.host.isEmpty {
                LabeledRow(title: L("Host", "主机", "主機"), value: device.host, mono: true)
            }
            if device.port > 0 {
                LabeledRow(title: L("UDP port", "UDP 端口", "UDP 連接埠"), value: "\(device.port)", mono: true)
            }
            LabeledRow(title: L("Device DID", "设备 DID", "裝置 DID"), value: device.didHex, mono: true)
            if let formatVersion = device.formatVersion {
                LabeledRow(
                    title: L("QR format", "二维码格式", "QR Code 格式"),
                    value: "GB/T 46456 Appendix E.1 (v\(formatVersion))",
                    mono: true
                )
            }
            if let vendorIDHex = device.vendorIDHex {
                LabeledRow(title: "VendorID", value: vendorIDHex, mono: true)
            }
            if let brandID = device.brandID {
                LabeledRow(title: "BrandID", value: brandID, mono: true)
            }
            if let descriptionCodeHex = device.descriptionCodeHex {
                LabeledRow(title: "DescriptionCode", value: descriptionCodeHex, mono: true)
            }
            if let categoryID = device.categoryID {
                LabeledRow(title: "CategoryID", value: categoryID, mono: true)
            }
            if let categoryCodeHex = device.categoryCodeHex {
                LabeledRow(title: "CategoryCode", value: categoryCodeHex, mono: true)
            }
            if let modelIDHex = device.modelIDHex {
                LabeledRow(title: "ModelID", value: modelIDHex, mono: true)
            }
            if let capability = device.capability {
                LabeledRow(
                    title: L("Capability", "能力位掩码", "能力位元遮罩"),
                    value: String(format: "0x%04X", capability),
                    mono: true
                )
            }
            if let productInfoQueryID = device.productInfoQueryID {
                LabeledRow(title: "ProductInfoQueryID", value: productInfoQueryID, mono: true)
            }
            if let typeURN = device.typeURN, !typeURN.isEmpty {
                LabeledRow(title: L("Type URN", "类型 URN", "類型 URN"), value: typeURN, mono: true)
            }
            Divider()
            LabeledRow(
                title: L("Passcode source", "配对码来源", "配對碼來源"),
                value: device.passcodeSource.localizedTitle
            )
            LabeledRow(
                title: L("Passcode", "配对码", "配對碼"),
                value: device.passcodeSource == .noOOB
                    ? L("Not used (No-OOB)", "不使用（No-OOB）", "不使用（No-OOB）")
                    : device.passcode,
                mono: true
            )
            if let ltk = device.savedLTKHex, !ltk.isEmpty {
                LabeledRow(title: "LTK", value: ltk, mono: true)
                LabeledRow(title: "LTK ID", value: device.savedLTKIDHex ?? "—", mono: true)
            }
            Divider()
            LabeledRow(title: L("Added", "添加时间", "新增時間"), value: InspectorFormatters.dateTime(device.addedAt), mono: true)
            LabeledRow(title: L("Last seen", "最近更新", "最近更新"), value: InspectorFormatters.dateTime(device.lastSeenAt), mono: true)
        }
        .card()
    }
}

// MARK: - Discovered mDNS device

struct DiscoveredDeviceDetailView: View {
    @EnvironmentObject private var store: InspectorStore
    let serviceID: String

    var body: some View {
        Group {
            if let service = store.services.first(where: { $0.id == serviceID }) {
                if let target = store.makeTarget(from: service),
                   store.activeTarget?.id == target.id {
                    InspectorConnectedView(target: target)
                        .navigationTitle(service.name)
                        .navigationBarTitleDisplayMode(.inline)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            ServiceSummaryCard(service: service)
                        }
                        .padding(16)
                    }
                    .background(Palette.canvas.ignoresSafeArea())
                    .navigationTitle(service.name)
                    .navigationBarTitleDisplayMode(.inline)
                }
            } else {
                ContentUnavailableView(
                    L("Device Unavailable", "设备不可用", "裝置無法使用"),
                    systemImage: "wifi.exclamationmark",
                    description: Text(L(
                        "This mDNS service is no longer advertised on the local network.",
                        "该 mDNS 服务已不在局域网中广播。",
                        "該 mDNS 服務已不在區域網路中廣播。"
                    ))
                )
                .navigationTitle(L("Device", "设备", "裝置"))
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}

private struct ServiceSummaryCard: View {
    @EnvironmentObject private var store: InspectorStore
    let service: GBDiscoveredService

    private var target: InspectorTarget? {
        store.makeTarget(from: service)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(service.name)
                    .font(.system(size: 19, weight: .bold))
                FlowLayout(spacing: 6) {
                    Pill(
                        text: service.isAssociated ? "_ISo._udp (associated)" : "_ISp._udp (unassociated)",
                        color: service.isAssociated ? Palette.success : Palette.info
                    )
                    if service.resolved {
                        Pill(text: L("Resolved", "已解析", "已解析"), color: Palette.success)
                    } else {
                        Pill(
                            text: service.resolveError ?? L("Resolving…", "解析中…", "解析中…"),
                            color: service.resolveError == nil ? Palette.warning : Palette.danger
                        )
                    }
                }
            }

            if target != nil {
                Button {
                    store.connectService(service)
                } label: {
                    Label(L("Connect", "连接", "連線"), systemImage: "arrow.right.circle.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(store.isBusy)
            } else {
                Text(L(
                    "Address resolution has not completed yet. Reconnecting will be available once the host target resolves to an IP address.",
                    "地址解析尚未完成。待主机名解析为 IP 地址后即可连接。",
                    "位址解析尚未完成。待主機名稱解析為 IP 位址後即可連線。"
                ))
                .font(.system(size: 11.5))
                .foregroundStyle(Palette.warning)
                .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 9) {
                LabeledRow(title: L("Service", "服务类型", "服務類型"), value: service.serviceType, mono: true)
                LabeledRow(title: L("Host target", "主机名", "主機名稱"), value: service.hostName ?? "—", mono: true)
                LabeledRow(title: L("Addresses", "地址", "位址"), value: service.addressText, mono: true)
                LabeledRow(title: L("UDP port", "UDP 端口", "UDP 連接埠"), value: service.port.map(String.init) ?? "—", mono: true)
                LabeledRow(title: "DeviceID", value: service.txt["DeviceID"] ?? "—", mono: true)
                LabeledRow(title: "ModelID", value: service.modelIDHex ?? "—", mono: true)
                LabeledRow(
                    title: L("Capability", "能力位掩码", "能力位元遮罩"),
                    value: service.capabilityValue.map { String(format: "0x%04X", $0) } ?? "—",
                    mono: true
                )
                LabeledRow(title: "ProductInfoQueryID", value: service.productInfoQueryID ?? "—", mono: true)
                LabeledRow(
                    title: L("Heartbeat period", "心跳周期", "心跳週期"),
                    value: service.heartbeatPeriod.map { "\($0) s" } ?? "—"
                )
                LabeledRow(title: "Version", value: service.versionText ?? "—", mono: true)
                LabeledRow(
                    title: L("Last seen", "最近发现", "最近發現"),
                    value: InspectorFormatters.dateTime(service.lastSeen),
                    mono: true
                )
            }
            if !service.txtText.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("TXT")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    HexBlock(text: service.txtText)
                }
            }
        }
        .card()
    }
}

// MARK: - Manual connection

struct ManualConnectionDetailView: View {
    @EnvironmentObject private var store: InspectorStore

    var body: some View {
        Group {
            if let target = store.activeTarget, store.activeSavedDeviceID == nil {
                InspectorConnectedView(target: target)
                    .navigationTitle(target.title)
                    .navigationBarTitleDisplayMode(.inline)
            } else {
                ContentUnavailableView {
                    Label(L("No Active Connection", "当前没有连接", "目前沒有連線"), systemImage: "keyboard")
                } description: {
                    Text(L(
                        "Open manual connect and enter a device's host, UDP port and optional DID.",
                        "点击手动连接，输入设备主机、UDP 端口以及可选的设备 DID。",
                        "點擊手動連線，輸入裝置主機、UDP 連接埠以及可選的裝置 DID。"
                    ))
                } actions: {
                    Button(L("Connect Manually", "手动连接", "手動連線")) {
                        store.isManualSheetPresented = true
                    }
                    .buttonStyle(.borderedProminent)
                }
                .navigationTitle(L("Manual Connection", "手动连接", "手動連線"))
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}
