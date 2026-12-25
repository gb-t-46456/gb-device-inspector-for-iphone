import GBInspectorKit
import SwiftUI

struct ACLView: View {
    @EnvironmentObject private var store: InspectorStore
    @State private var pendingDelete: GBACLRecordInfo?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                queryCard
                recordsCard
                if !store.aclDeleteResults.isEmpty {
                    deleteResultsCard
                }
                notificationsCard
            }
            .padding(16)
        }
        .alert(
            L("Delete ACL record?", "删除 ACL 记录？", "刪除 ACL 記錄？"),
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            presenting: pendingDelete
        ) { record in
            Button(L("Delete", "删除", "刪除"), role: .destructive) {
                pendingDelete = nil
                store.deleteACL(ltkID: record.ltkID)
            }
            Button(L("Cancel", "取消", "取消"), role: .cancel) {
                pendingDelete = nil
            }
        } message: { record in
            Text(L(
                "LTK \(record.ltkID.hexString) will be removed from the device. Deleting the last ACL record resets the device and clears its sessions.",
                "将从设备删除 LTK \(record.ltkID.hexString)。删除最后一条 ACL 记录会使设备恢复出厂设置并清除会话。",
                "將從裝置刪除 LTK \(record.ltkID.hexString)。刪除最後一條 ACL 記錄會使裝置恢復出廠設定並清除會話。"
            ))
        }
    }

    private var queryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Access Control Lists", "访问控制列表（ACL）", "存取控制清單（ACL）"))
                .font(.system(size: 15, weight: .semibold))
            Text(L(
                "AssocQueryRequest (0x21) and AssocDeleteRequest (0x23) require an ALL-permission session. Mode 1 returns LTK IDs; mode 2 returns full records.",
                "AssocQueryRequest（0x21）与 AssocDeleteRequest（0x23）需要 ALL 权限会话。模式 1 返回 LTK ID 列表；模式 2 返回完整记录。",
                "AssocQueryRequest（0x21）與 AssocDeleteRequest（0x23）需要 ALL 權限會話。模式 1 傳回 LTK ID 清單；模式 2 傳回完整記錄。"
            ))
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            Picker("", selection: $store.aclMode) {
                Text(L("Mode 1 · LTK IDs", "模式 1 · LTK ID", "模式 1 · LTK ID")).tag(UInt8(1))
                Text(L("Mode 2 · Full records", "模式 2 · 完整记录", "模式 2 · 完整記錄")).tag(UInt8(2))
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            HStack(spacing: 10) {
                Button {
                    store.queryACL(mode: store.aclMode)
                } label: {
                    Label(L("Query ACL", "查询 ACL", "查詢 ACL"), systemImage: "list.bullet")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isBusy || store.sessionInfo == nil)
                Text(L("\(store.aclRecords.count) record(s)", "\(store.aclRecords.count) 条记录", "\(store.aclRecords.count) 筆記錄"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if let message = store.lastBusinessMessage {
                Text(message)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card()
    }

    private var recordsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("ACL Records", "ACL 记录", "ACL 記錄"))
                .font(.system(size: 13, weight: .semibold))
            if store.aclRecords.isEmpty {
                Text(L(
                    "No ACL records loaded. Query the device after establishing a session with ALL permission.",
                    "尚未加载 ACL 记录。请在建立具有 ALL 权限的会话后查询设备。",
                    "尚未載入 ACL 記錄。請在建立具有 ALL 權限的會話後查詢裝置。"
                ))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(store.aclRecords) { record in
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledRow(title: "LTK ID", value: record.ltkID.hexString, mono: true)
                        LabeledRow(title: "cfgLTKID", value: record.cfgLTKID.hexString, mono: true)
                        LabeledRow(
                            title: L("Permission", "权限", "權限"),
                            value: GBProtocolNames.permission(record.permission),
                            mono: true
                        )
                        LabeledRow(title: "ctrID", value: record.ctrID.hexString, mono: true)
                        LabeledRow(title: "Unit ID", value: record.unitID.hexString, mono: true)
                        LabeledRow(title: L("Unit name", "控制端名称", "控制端名稱"), value: record.unitName)
                        Button(role: .destructive) {
                            pendingDelete = record
                        } label: {
                            Label(L("Delete", "删除", "刪除"), systemImage: "trash")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(store.isBusy || store.sessionInfo == nil)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.inset))
                }
            }
        }
        .card()
    }

    private var deleteResultsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Delete Results", "删除结果", "刪除結果"))
                .font(.system(size: 13, weight: .semibold))
            ForEach(Array(store.aclDeleteResults.enumerated()), id: \.offset) { _, result in
                HStack(spacing: 8) {
                    Pill(
                        text: result.success ? L("Success", "成功", "成功") : L("Failed", "失败", "失敗"),
                        color: result.success ? Palette.success : Palette.danger
                    )
                    Text(result.ltkID.hexString)
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .card()
    }

    private var notificationsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("ACL Delete Notifications (0x25)", "ACL 删除通知（0x25）", "ACL 刪除通知（0x25）"))
                .font(.system(size: 13, weight: .semibold))
            if store.aclDeleteNotifications.isEmpty {
                Text(L("No notifications received.", "尚未收到通知。", "尚未收到通知。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(store.aclDeleteNotifications.enumerated()), id: \.offset) { _, notification in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(InspectorFormatters.dateTime(notification.receivedAt))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.tertiary)
                        LabeledRow(title: "Unit ID", value: notification.unitID.hexString, mono: true)
                        LabeledRow(title: L("Unit name", "控制端名称", "控制端名稱"), value: notification.unitName)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.inset))
                }
            }
        }
        .card()
    }
}
