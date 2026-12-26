import GBDeviceCoreKit
import GBInspectorKit
import SwiftUI

struct ConnectionOverviewView: View {
    @EnvironmentObject private var store: InspectorStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                StatusCard()
                ProductInfoCard()
                AssociationCard()
                SessionCard()
                if store.snapshot.transportKind == .ble {
                    NetConfigCard()
                }
            }
            .padding(16)
        }
    }
}

// MARK: - Status

private struct StatusCard: View {
    @EnvironmentObject private var store: InspectorStore

    var body: some View {
        let snap = store.snapshot
        let stats = snap.transportStats
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Connection & Transport", "连接与传输", "連線與傳輸"))
                .font(.system(size: 13, weight: .semibold))
            LabeledRow(title: L("State", "状态", "狀態"), value: snap.state.localizedTitle)
            LabeledRow(title: L("Peer", "对端", "對端"), value: snap.peer ?? "—", mono: true)
            LabeledRow(
                title: L("Transport", "传输方式", "傳輸方式"),
                value: snap.transportKind == .ble ? "BLE" : "UDP",
                mono: true
            )
            if snap.transportKind == .ble {
                LabeledRow(title: L("BLE identifier", "BLE 标识", "BLE 識別"), value: snap.bleIdentifier ?? store.activeTarget?.bleIdentifier ?? "—", mono: true)
                LabeledRow(title: "ATT MTU", value: snap.attMTU.map(String.init) ?? "—", mono: true)
                LabeledRow(title: "MSS", value: snap.mss.map(String.init) ?? "—", mono: true)
            } else {
                LabeledRow(title: L("Local UDP port", "本地 UDP 端口", "本機 UDP 連接埠"), value: snap.localPort.map(String.init) ?? "—", mono: true)
            }
            LabeledRow(title: L("Controller DID", "控制端 DID", "控制端 DID"), value: snap.controllerDIDHex, mono: true)
            LabeledRow(title: L("Device DID", "设备 DID", "裝置 DID"), value: snap.deviceDIDHex ?? "—", mono: true)
            Divider()
            LabeledRow(
                title: L("Transport synced", "传输同步", "傳輸同步"),
                value: stats?.isSynced == true ? L("Yes", "是", "是") : L("No", "否", "否")
            )
            LabeledRow(
                title: L("Sequence window", "序列窗口", "序列視窗"),
                value: stats.map { "txNext=\($0.txNext) rxNext=\($0.rxNext) unacked=\($0.unackedCount) unsent=\($0.unsentCount)" } ?? "—",
                mono: true
            )
            LabeledRow(
                title: L("Peer / retries", "对端 / 重传", "對端 / 重傳"),
                value: stats.map { "peerWindow=\($0.peerWindow) maxRxBuf=\($0.peerMaxRxBuf) retry=\($0.retryCount)" } ?? "—",
                mono: true
            )
            if let ltkID = snap.ltkIDHex ?? store.association?.ltkID.hexString {
                LabeledRow(title: "LTK ID", value: ltkID, mono: true)
            }
        }
        .card()
    }
}

// MARK: - Product info

private struct ProductInfoCard: View {
    @EnvironmentObject private var store: InspectorStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Product Information", "产品信息", "產品資訊"))
                .font(.system(size: 13, weight: .semibold))
            HStack(spacing: 8) {
                Button(L("Read Plain", "明文读取", "明文讀取")) {
                    store.readProductInfo(encrypted: false)
                }
                .frame(maxWidth: .infinity)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.isBusy || !store.isConnected)
                Button(L("Read Encrypted", "加密读取", "加密讀取")) {
                    store.readProductInfo(encrypted: true)
                }
                .frame(maxWidth: .infinity)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.isBusy || store.sessionInfo == nil)
            }
            if let info = store.productInfo {
                LabeledRow(title: "ModelID", value: info.modelIDHex, mono: true)
                LabeledRow(title: "CategoryCode", value: info.categoryCode.hexString, mono: true)
                LabeledRow(title: L("Heartbeat period", "心跳周期", "心跳週期"), value: "\(info.heartbeatPeriod) s")
                LabeledRow(
                    title: L("Model storage", "模型存储形式", "模型儲存形式"),
                    value: GBProtocolNames.storageType(info.modelStorageType)
                )
                LabeledRow(title: "Feature", value: String(format: "0x%02X", info.feature), mono: true)
                LabeledRow(title: "ProductInfoQueryID", value: info.productInfoQueryID, mono: true)
            } else {
                Text(L(
                    "No product information yet. Plaintext product info is available right after transport sync; encrypted reads require an active session.",
                    "尚未读取产品信息。传输同步后即可明文读取；加密读取需要已建立的安全会话。",
                    "尚未讀取產品資訊。傳輸同步後即可明文讀取；加密讀取需要已建立的安全會話。"
                ))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card()
    }
}

// MARK: - Association

private struct AssociationCard: View {
    @EnvironmentObject private var store: InspectorStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Association (Config Provisioning)", "配置关联（配网）", "設定關聯（配網）"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if store.association != nil {
                    Pill(text: L("Associated", "已关联", "已關聯"), color: Palette.success)
                }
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
                store.associate()
            } label: {
                Label(L("Associate", "执行关联", "執行關聯"), systemImage: "link.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.isBusy || store.snapshot.state == .idle)
            if let result = store.association {
                Divider()
                LabeledRow(title: "LTK", value: result.ltk.hexString, mono: true)
                LabeledRow(title: "LTK ID", value: result.ltkID.hexString, mono: true)
                LabeledRow(title: L("Unit name", "控制端名称", "控制端名稱"), value: result.unitName)
                LabeledRow(title: "Unit ID", value: result.unitID.hexString, mono: true)
                LabeledRow(title: "UTC", value: InspectorFormatters.utc(result.utc), mono: true)
                LabeledRow(title: "Salt", value: result.salt.hexString, mono: true)
                LabeledRow(title: "Iterations", value: "\(result.iterations)", mono: true)
                LabeledRow(
                    title: L("Passcode source", "配对码来源", "配對碼來源"),
                    value: result.passcodeSource.localizedTitle
                )
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledRow(
                            title: L("Class method", "安全等级", "安全等級"),
                            value: result.attestation.requestedChain
                                ? L("Certificate chain requested", "已请求证书链", "已請求憑證鏈")
                                : L("Signature only", "仅签名", "僅簽章")
                        )
                        LabeledRow(title: "Nonce", value: result.attestation.nonce.hexString, mono: true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Signature (\(result.attestation.signature.count) B)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            HexBlock(text: result.attestation.signature.hexString)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L(
                                "Certificate chain (\(result.attestation.certChain.count) B)",
                                "证书链（\(result.attestation.certChain.count) 字节）",
                                "憑證鏈（\(result.attestation.certChain.count) 位元組）"
                            ))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            if result.attestation.certChain.isEmpty {
                                Text(L("No chain returned.", "未返回证书链。", "未傳回憑證鏈。"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                            } else {
                                HexBlock(text: InspectorHex.dump(result.attestation.certChain, limit: 256))
                            }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("PAKE transcript (\(result.pakeTranscript.count) B)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            HexBlock(text: result.pakeTranscript.hexString)
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Text(L("PAKE transcript & attestation details", "PAKE 上下文与设备证明详情", "PAKE 上下文與裝置證明詳情"))
                        .font(.system(size: 11.5, weight: .medium))
                }
            }
        }
        .card()
    }
}

// MARK: - Session

private struct SessionCard: View {
    @EnvironmentObject private var store: InspectorStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Secure Session", "安全会话", "安全會話"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if store.sessionInfo != nil {
                    Pill(text: L("Active", "已建立", "已建立"), color: Palette.success)
                }
            }
            FormRow("LTK") {
                TextField("32 hex characters", text: $store.manualLTKHex)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            FormRow("LTK ID") {
                TextField(L("optional, derived from LTK", "可选，留空由 LTK 推导", "可選，留空由 LTK 推導"), text: $store.manualLTKIDHex)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Text(L(
                "After association the derived LTK is filled in automatically. A previously issued LTK can also be pasted here to reopen a session.",
                "关联成功后会自动填入派生的 LTK。也可以粘贴已有的 LTK 重新建立会话。",
                "關聯成功後會自動填入衍生的 LTK。也可以貼上既有的 LTK 重新建立會話。"
            ))
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                Button {
                    store.establishSession()
                } label: {
                    Label(L("Establish Session", "建立会话", "建立會話"), systemImage: "lock.open")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isBusy || store.snapshot.state == .idle)
                HStack(spacing: 8) {
                    Button {
                        store.closeSession()
                    } label: {
                        Label(L("Close Session", "关闭会话", "關閉會話"), systemImage: "xmark.shield")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isBusy || store.sessionInfo == nil)
                    Button {
                        store.sendHeartbeat()
                    } label: {
                        Label(L("Heartbeat", "发送心跳", "傳送心跳"), systemImage: "waveform.path.ecg")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isBusy || store.sessionInfo == nil)
                }
                .controlSize(.small)
            }
            if let session = store.sessionInfo {
                Divider()
                LabeledRow(
                    title: L("Controller session ID", "控制端会话 ID", "控制端會話 ID"),
                    value: String(format: "0x%04X (%d)", session.controllerSessionID, session.controllerSessionID),
                    mono: true
                )
                LabeledRow(
                    title: L("Device session ID", "设备会话 ID", "裝置會話 ID"),
                    value: String(format: "0x%04X (%d)", session.deviceSessionID, session.deviceSessionID),
                    mono: true
                )
                LabeledRow(title: "LTK ID", value: session.ltkID.hexString, mono: true)
                LabeledRow(
                    title: L("MIC length", "MIC 长度", "MIC 長度"),
                    value: session.micLength == GBSessionCodec.nonIPMICLength
                        ? L("4 bytes (non-IP / BLE)", "4 字节（非 IP / BLE）", "4 位元組（非 IP / BLE）")
                        : L("8 bytes (IP)", "8 字节（IP）", "8 位元組（IP）"),
                    mono: true
                )
                LabeledRow(title: "UTC", value: InspectorFormatters.utc(session.utc), mono: true)
                LabeledRow(
                    title: L("Established at", "建立时间", "建立時間"),
                    value: InspectorFormatters.dateTime(session.establishedAt),
                    mono: true
                )
                LabeledRow(title: "MsgID (TX / RX)", value: "\(session.txMsgID) / \(session.rxMsgID)", mono: true)
            } else {
                Divider()
                Text(L(
                    "No active session. Business operations (encrypted product info, local model, properties, actions, ACL) require an established session.",
                    "当前没有活动会话。业务操作（加密产品信息、本地模型、属性、方法、ACL）都需要先建立安全会话。",
                    "目前沒有活動會話。業務操作（加密產品資訊、本機模型、屬性、方法、ACL）都需要先建立安全會話。"
                ))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card()
    }
}
