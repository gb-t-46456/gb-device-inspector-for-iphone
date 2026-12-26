import GBDeviceCoreKit
import GBInspectorKit
import SwiftUI

enum InspectorDetailTab: String, CaseIterable, Identifiable {
    case overview
    case business
    case acl
    case logs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return L("Overview", "概览", "概覽")
        case .business: return L("Model", "模型", "模型")
        case .acl: return "ACL"
        case .logs: return L("Logs", "日志", "日誌")
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.bottom.50percent"
        case .business: return "slider.horizontal.3"
        case .acl: return "person.badge.key"
        case .logs: return "terminal"
        }
    }
}

/// Connecting / connected workspace: target header plus overview, model,
/// ACL and debug-log tabs.
struct InspectorConnectedView: View {
    @EnvironmentObject private var store: InspectorStore
    let target: InspectorTarget
    @State private var tab: InspectorDetailTab = .overview

    var body: some View {
        VStack(spacing: 0) {
            ActiveTargetHeader(target: target)
            Divider()
            Picker("", selection: $tab) {
                ForEach(InspectorDetailTab.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            Divider()
            Group {
                switch tab {
                case .overview:
                    ConnectionOverviewView()
                case .business:
                    ModelBusinessView()
                case .acl:
                    ACLView()
                case .logs:
                    InspectorLogView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.canvas.ignoresSafeArea())
    }
}

private struct ActiveTargetHeader: View {
    @EnvironmentObject private var store: InspectorStore
    let target: InspectorTarget

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(target.title)
                        .font(.system(size: 18, weight: .bold))
                        .lineLimit(1)
                    Text(endpointText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let did = store.snapshot.deviceDIDHex ?? target.deviceDIDHex {
                        Text("DID \(did)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
                if store.isConnected {
                    Menu {
                        Button {
                            store.sendHeartbeat()
                        } label: {
                            Label(L("Heartbeat", "心跳", "心跳"), systemImage: "waveform.path.ecg")
                        }
                        .disabled(store.isBusy || store.sessionInfo == nil)
                        Button {
                            store.closeSession()
                        } label: {
                            Label(L("Close Session", "关闭会话", "關閉會話"), systemImage: "xmark.shield")
                        }
                        .disabled(store.isBusy || store.sessionInfo == nil)
                        Divider()
                        Button(role: .destructive) {
                            store.disconnect()
                        } label: {
                            Label(L("Disconnect", "断开连接", "中斷連線"), systemImage: "xmark.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 22))
                    }
                    .accessibilityLabel(L("Connection Actions", "连接操作", "連線操作"))
                } else if !store.isBusy {
                    Button(L("Connect", "连接", "連線")) {
                        store.connectTarget(target)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            FlowLayout(spacing: 6) {
                Pill(text: store.snapshot.state.localizedTitle, color: store.snapshot.state.color)
                if store.snapshot.transportKind == .ble || target.isBLE {
                    Pill(text: "BLE", color: Palette.info)
                    if let attMTU = store.snapshot.attMTU {
                        Pill(text: "MTU \(attMTU)", color: .secondary)
                    }
                    if let mss = store.snapshot.mss {
                        Pill(text: "MSS \(mss)", color: .secondary)
                    }
                }
                if store.snapshot.transportStats?.isSynced == true {
                    Pill(text: L("Transport synced", "传输已同步", "傳輸已同步"), color: Palette.info)
                }
                if let session = store.sessionInfo {
                    Pill(
                        text: String(
                            format: L("Session %04X ⇄ %04X", "会话 %04X ⇄ %04X", "會話 %04X ⇄ %04X"),
                            session.controllerSessionID,
                            session.deviceSessionID
                        ),
                        color: Palette.success
                    )
                }
                if store.isBusy {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text(store.busyLabel ?? L("Working…", "处理中…", "處理中…"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Palette.card)
    }

    private var endpointText: String {
        if target.isBLE || store.snapshot.transportKind == .ble {
            let identifier = store.snapshot.bleIdentifier ?? target.bleIdentifier ?? "—"
            return "BLE · \(identifier)"
        }
        return "\(target.host):\(target.port) · \(target.isAssociatedService ? "_ISo._udp" : "_ISp._udp")"
    }
}

// MARK: - Shared localized extensions

extension InspectorConnectionState {
    var localizedTitle: String {
        switch self {
        case .idle: return L("Idle", "空闲", "閒置")
        case .connecting: return L("Connecting", "连接中", "連線中")
        case .synced: return L("Synced", "传输已同步", "傳輸已同步")
        case .associated: return L("Associated", "已配置关联", "已設定關聯")
        case .sessionActive: return L("Session Active", "会话已建立", "會話已建立")
        }
    }

    var color: Color {
        switch self {
        case .idle: return .secondary
        case .connecting: return Palette.warning
        case .synced: return Palette.info
        case .associated: return Palette.accent
        case .sessionActive: return Palette.success
        }
    }
}

extension GBPasscodeSource {
    var localizedTitle: String {
        switch self {
        case .staticPasscode: return L("Static Passcode (0x00)", "静态配对码（0x00）", "靜態配對碼（0x00）")
        case .productDynamicPIN: return L("Product Dynamic PIN (0x01)", "产品动态 PIN（0x01）", "產品動態 PIN（0x01）")
        case .configDynamicPIN: return L("Config Dynamic PIN (0x02)", "配置动态 PIN（0x02）", "設定動態 PIN（0x02）")
        case .scanProductQR: return L("Scan Product QR (0x03)", "扫描产品二维码（0x03）", "掃描產品 QR Code（0x03）")
        case .scanConfigQR: return L("Scan Config QR (0x04)", "扫描配置二维码（0x04）", "掃描設定 QR Code（0x04）")
        case .nfc: return L("NFC (0x05)", "NFC（0x05）", "NFC（0x05）")
        case .noOOB: return L("No-OOB (0xFF)", "No-OOB（0xFF）", "No-OOB（0xFF）")
        }
    }
}
