import GBInspectorKit
import SwiftUI

struct LogSheetView: View {
    @EnvironmentObject private var store: InspectorStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            InspectorLogView()
                .navigationTitle(L("Debug Log", "调试日志", "偵錯日誌"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("Close", "关闭", "關閉")) {
                            dismiss()
                        }
                        .fontWeight(.semibold)
                    }
                }
        }
    }
}

struct InspectorLogView: View {
    @EnvironmentObject private var store: InspectorStore
    @State private var categoryFilter: InspectorLogCategory?
    @State private var levelFilter: InspectorLogLevel?
    @State private var searchText = ""
    @State private var newestFirst = true
    @State private var confirmClear = false
    @State private var copied = false

    private var filteredEntries: [InspectorLogEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.logEntries.filter { entry in
            if let categoryFilter, entry.category != categoryFilter { return false }
            if let levelFilter, entry.level != levelFilter { return false }
            if query.isEmpty { return true }
            if entry.title.lowercased().contains(query) { return true }
            if entry.detail.lowercased().contains(query) { return true }
            if entry.hex?.lowercased().contains(query) == true { return true }
            if entry.category.rawValue.lowercased().contains(query) { return true }
            if entry.direction.rawValue.lowercased().contains(query) { return true }
            if let opcode = entry.opcode, GBProtocolNames.opcode(opcode).lowercased().contains(query) { return true }
            return false
        }
    }

    private var displayedEntries: [InspectorLogEntry] {
        let entries = filteredEntries
        return newestFirst ? Array(entries.reversed()) : entries
    }

    var body: some View {
        VStack(spacing: 0) {
            controls
            Divider()
            if displayedEntries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                    Text(store.logEntries.isEmpty
                        ? L("No log entries yet.", "暂无日志。", "暫無日誌。")
                        : L("No entries match the current filters.", "没有符合当前筛选条件的日志。", "沒有符合目前篩選條件的日誌。"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(displayedEntries) { entry in
                            LogEntryRow(entry: entry)
                        }
                    }
                    .padding(12)
                }
            }
        }
        .background(Palette.canvas)
        .alert(L("Clear all logs?", "清除全部日志？", "清除全部日誌？"), isPresented: $confirmClear) {
            Button(L("Clear", "清除", "清除"), role: .destructive) {
                store.clearLogs()
            }
            Button(L("Cancel", "取消", "取消"), role: .cancel) {}
        } message: {
            Text(L(
                "All buffered debug log entries will be removed from the inspector and the engine buffer.",
                "将同时清除界面与协议引擎缓冲区中的全部调试日志。",
                "將同時清除介面與協定引擎緩衝區中的全部偵錯日誌。"
            ))
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L(
                "\(store.logEntries.count) buffered entries · every layer (UDP, transport, session, association, crypto, business)",
                "已缓冲 \(store.logEntries.count) 条日志 · 覆盖各协议层（UDP、传输、会话、关联、加密、业务）",
                "已緩衝 \(store.logEntries.count) 筆日誌 · 涵蓋各協定層（UDP、傳輸、會話、關聯、加密、業務）"
            ))
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    TextField(
                        L("Search title, detail, hex…", "搜索标题、详情、十六进制…", "搜尋標題、詳情、十六進制…"),
                        text: $searchText
                    )
                    .font(.system(size: 12.5))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.inset))

                Button {
                    newestFirst.toggle()
                } label: {
                    Image(systemName: newestFirst ? "arrow.down" : "arrow.up")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.inset))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(newestFirst
                    ? L("Newest first", "最新在上", "最新在上")
                    : L("Oldest first", "最舊在上", "最舊在上"))
            }

            HStack(spacing: 8) {
                filterMenu(
                    title: categoryFilter?.localizedTitle ?? L("All categories", "全部分类", "全部分類")
                ) {
                    Button(L("All categories", "全部分类", "全部分類")) { categoryFilter = nil }
                    Divider()
                    ForEach(InspectorLogCategory.allCases, id: \.self) { category in
                        Button(category.localizedTitle) { categoryFilter = category }
                    }
                }
                filterMenu(
                    title: levelFilter?.localizedTitle ?? L("All levels", "全部级别", "全部級別")
                ) {
                    Button(L("All levels", "全部级别", "全部級別")) { levelFilter = nil }
                    Divider()
                    ForEach(InspectorLogLevel.allCases, id: \.self) { level in
                        Button(level.localizedTitle) { levelFilter = level }
                    }
                }
                Text("\(filteredEntries.count) / \(store.logEntries.count)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }

            HStack(spacing: 8) {
                Button {
                    copyFiltered()
                } label: {
                    Label(copied ? L("Copied", "已复制", "已複製") : L("Copy", "复制", "複製"), systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(filteredEntries.isEmpty)

                ShareLink(item: store.exportLogText(filteredEntries)) {
                    Label(L("Export", "导出", "匯出"), systemImage: "square.and.arrow.up")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(filteredEntries.isEmpty)

                Spacer(minLength: 0)

                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Label(L("Clear", "清除", "清除"), systemImage: "trash")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.logEntries.isEmpty)
            }
            .labelStyle(.titleAndIcon)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Palette.card)
    }

    private func filterMenu<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 11.5, weight: .medium))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.inset))
        }
        .buttonStyle(.plain)
    }

    private func copyFiltered() {
        let text = store.exportLogText(filteredEntries)
        Pasteboard.copy(text)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            copied = false
        }
    }
}

private struct LogEntryRow: View {
    let entry: InspectorLogEntry
    @State private var expanded = false

    private var levelColor: Color {
        switch entry.level {
        case .debug: return .secondary
        case .info: return Palette.accent
        case .warning: return Palette.warning
        case .error: return Palette.danger
        }
    }

    private var directionColor: Color {
        switch entry.direction {
        case .tx: return Palette.info
        case .rx: return Palette.success
        case .local: return .secondary
        }
    }

    private var directionText: String {
        switch entry.direction {
        case .tx: return "TX"
        case .rx: return "RX"
        case .local: return "LOCAL"
        }
    }

    private let collapsedHexLength = 160
    private let expandedHexLimit = 8_000

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(InspectorFormatters.time(entry.timestamp))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text(directionText)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(directionColor)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1.5)
                    .background(RoundedRectangle(cornerRadius: 4).fill(directionColor.opacity(0.14)))
                Circle()
                    .fill(levelColor)
                    .frame(width: 6, height: 6)
                Text(entry.category.rawValue)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                if let opcode = entry.opcode {
                    Text(GBProtocolNames.shortOpcode(opcode))
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Palette.accent)
                }
                Spacer(minLength: 0)
            }
            Text(entry.title)
                .font(.system(size: 12, weight: .medium))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let peer = entry.peer {
                Text(peer)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !entry.detail.isEmpty {
                Text(entry.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let hex = entry.hex, !hex.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("HEX")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    Text(hexText(hex))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if hex.count > collapsedHexLength {
                        Button(expanded
                            ? L("Collapse hex", "收起十六进制", "收起十六進制")
                            : L("Show full hex (\(hex.count) chars)", "展开完整十六进制（\(hex.count) 字符）", "展開完整十六進制（\(hex.count) 字元）")) {
                            expanded.toggle()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Palette.accent)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(entry.level == .error ? Palette.danger.opacity(0.07) : Palette.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Palette.stroke, lineWidth: 1)
        )
        .contextMenu {
            Button {
                Pasteboard.copy(entry.plainText)
            } label: {
                Label(L("Copy entry", "复制此条日志", "複製此筆日誌"), systemImage: "doc.on.doc")
            }
        }
    }

    private func hexText(_ hex: String) -> String {
        if expanded {
            if hex.count > expandedHexLimit {
                return String(hex.prefix(expandedHexLimit)) + " … (+\(hex.count - expandedHexLimit) chars)"
            }
            return hex
        }
        if hex.count > collapsedHexLength {
            return String(hex.prefix(collapsedHexLength)) + " …"
        }
        return hex
    }
}

extension InspectorLogCategory {
    var localizedTitle: String {
        switch self {
        case .system: return L("System", "系统", "系統")
        case .mdns: return "mDNS"
        case .transport: return L("Transport", "传输", "傳輸")
        case .session: return L("Session", "会话", "會話")
        case .association: return L("Association", "关联", "關聯")
        case .crypto: return L("Crypto", "加密", "加密")
        case .productInfo: return L("Product Info", "产品信息", "產品資訊")
        case .model: return L("Model", "模型", "模型")
        case .business: return L("Business", "业务", "業務")
        case .acl: return "ACL"
        case .ui: return L("UI", "界面", "介面")
        }
    }
}

extension InspectorLogLevel {
    var localizedTitle: String {
        switch self {
        case .debug: return L("Debug", "调试", "偵錯")
        case .info: return L("Info", "信息", "資訊")
        case .warning: return L("Warning", "警告", "警告")
        case .error: return L("Error", "错误", "錯誤")
        }
    }
}
