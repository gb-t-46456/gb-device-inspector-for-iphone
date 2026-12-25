import GBDeviceCoreKit
import GBInspectorKit
import SwiftUI

struct ModelBusinessView: View {
    @EnvironmentObject private var store: InspectorStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ModelToolbarCard()
                if let model = store.model {
                    ForEach(model.services) { service in
                        ServiceSection(service: service)
                    }
                } else {
                    EmptyModelCard()
                }
                ReportsCard()
            }
            .padding(16)
        }
    }
}

// MARK: - Toolbar

private struct ModelToolbarCard: View {
    @EnvironmentObject private var store: InspectorStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Local Model & Business", "本地模型与业务交互", "本機模型與業務互動"))
                .font(.system(size: 15, weight: .semibold))
            Text(L(
                "Download the device's CBOR local model, then read/write properties and invoke actions over the encrypted session.",
                "下载设备 CBOR 本地模型，然后在加密会话中读写属性、调用方法。",
                "下載裝置 CBOR 本機模型，然後在加密會話中讀寫屬性、呼叫方法。"
            ))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                Button {
                    store.queryModel()
                } label: {
                    Label(L("Query Model", "查询模型", "查詢模型"), systemImage: "arrow.down.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isBusy || store.sessionInfo == nil)
                Button {
                    store.readAllReadableProperties()
                } label: {
                    Label(L("Read All Properties", "读取全部属性", "讀取全部屬性"), systemImage: "list.bullet.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(store.isBusy || store.model == nil || store.sessionInfo == nil)
            }
            if let result = store.modelResult {
                Divider()
                LabeledRow(title: "JobID", value: "\(result.jobID)", mono: true)
                LabeledRow(title: L("Storage type", "存储形式", "儲存形式"), value: GBProtocolNames.storageType(result.storageType))
                LabeledRow(title: "SHA-256", value: result.sha256.hexString, mono: true)
                LabeledRow(title: L("Size / elapsed", "大小 / 耗时", "大小 / 耗時"), value: "\(InspectorFormatters.bytes(result.data.count)) · \(InspectorFormatters.milliseconds(result.elapsed))")
                if let model = result.model {
                    LabeledRow(title: "ModelID", value: model.modelIDHex, mono: true)
                    LabeledRow(title: L("Model description", "模型描述", "模型描述"), value: model.description)
                }
                if let parseError = result.parseError {
                    Text("CBOR parse error: \(parseError)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Palette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
}

private struct EmptyModelCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("No local model loaded", "尚未加载本地模型", "尚未載入本機模型"))
                .font(.system(size: 13, weight: .semibold))
            Text(L(
                "Establish a secure session and press “Query Model” to request the device's CBOR model via LocalModelRequest (0x0F/0x10). Property editors and action controls are generated from the downloaded model.",
                "请先建立安全会话，然后点击“查询模型”，通过 LocalModelRequest（0x0F/0x10）获取设备的 CBOR 物模型。属性编辑器与方法控件将根据下载的模型自动生成。",
                "請先建立安全會話，然後點擊「查詢模型」，透過 LocalModelRequest（0x0F/0x10）取得裝置的 CBOR 物模型。屬性編輯器與方法控制項將根據下載的模型自動產生。"
            ))
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }
}

// MARK: - Service

private struct ServiceSection: View {
    let service: GBRemoteService

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(service.name.isEmpty ? "Service \(service.iid)" : service.name)
                    .font(.system(size: 15, weight: .semibold))
                FlowLayout(spacing: 6) {
                    Pill(text: "IID \(service.iid) · 0x\(String(format: "%02X", service.iid))", color: Palette.info)
                    Pill(text: L("type \(service.typeCode)", "类型 \(service.typeCode)", "類型 \(service.typeCode)"), color: .secondary)
                }
                if !service.description.isEmpty {
                    Text(service.description)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !service.properties.isEmpty {
                Text(L("PROPERTIES", "属性", "屬性"))
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.7)
                    .foregroundStyle(.secondary)
                ForEach(service.properties) { property in
                    PropertyControlRow(property: property)
                }
            }
            if !service.actions.isEmpty {
                Text(L("ACTIONS", "方法", "方法"))
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.7)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                ForEach(service.actions) { action in
                    ActionControlRow(action: action)
                }
            }
            if !service.events.isEmpty {
                Text(L("EVENTS", "事件", "事件"))
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.7)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                ForEach(service.events) { event in
                    EventSummaryRow(event: event)
                }
            }
        }
        .card()
    }
}

// MARK: - Property row

private struct PropertyControlRow: View {
    @EnvironmentObject private var store: InspectorStore
    let property: GBRemoteProperty

    @State private var draft = ""
    @State private var validTime = ""
    @State private var syncedHex: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(property.name.isEmpty ? "PID \(property.iid)" : property.name)
                    .font(.system(size: 13, weight: .medium))
                FlowLayout(spacing: 5) {
                    Pill(text: String(format: "0x%04X", property.tag), color: .secondary)
                    Pill(text: property.accessText, color: Palette.info)
                    if property.parsedFormat == .scaled16 || property.parsedFormat == .scaled32 {
                        Pill(text: "× \(property.scaleCoefficient)", color: .secondary)
                    }
                }
                if !property.description.isEmpty {
                    Text(property.description)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(metaLine)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(store.displayValue(for: property))
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(store.propertyFailures[property.tag] == nil ? Color.primary : Palette.danger)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let data = store.propertyValues[property.tag] {
                    Text("raw \(data.hexString)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let feedback = store.propertyFailures[property.tag] {
                    Text("feedback \(GBProtocolNames.feedback(feedback)) (\(feedback))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Palette.danger)
                }
            }

            if property.isReadable || property.isWritable {
                VStack(alignment: .leading, spacing: 8) {
                    if property.isReadable {
                        Button {
                            store.readProperties(tags: [property.tag])
                        } label: {
                            Label(L("Read", "读取", "讀取"), systemImage: "arrow.down.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(store.isBusy || store.sessionInfo == nil)
                    }
                    if property.isWritable {
                        editControl
                        TextField(
                            L("validTime (optional)", "validTime（可选）", "validTime（可選）"),
                            text: $validTime
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                        .keyboardType(.numberPad)
                        Button {
                            applyWrite()
                        } label: {
                            Label(L("Write", "写入", "寫入"), systemImage: "arrow.up.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(store.isBusy || store.sessionInfo == nil)
                    }
                }
            }

            FlowLayout(spacing: 8) {
                if let range = property.valueRange {
                    Text("range [\(range.min)…\(range.max)] step \(range.step)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                if let maxLength = property.maxLength {
                    Text("maxLength \(maxLength)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                if let unit = property.unit, !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.inset))
        .onAppear { syncDraft() }
        .onChange(of: store.propertyValues[property.tag]) { _, _ in syncDraft() }
    }

    private var metaLine: String {
        var parts = [
            "CID \(property.cid) · PID \(property.iid)",
            property.formatText.isEmpty ? property.parsedFormat.rawValue : property.formatText,
            "access \(property.accessText)",
        ]
        if let range = property.valueRange {
            parts.append("range [\(range.min)…\(range.max)] step \(range.step)")
        }
        if let unit = property.unit, !unit.isEmpty { parts.append("unit \(unit)") }
        if !property.valueList.isEmpty { parts.append("values \(property.valueList.count)") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var editControl: some View {
        if property.parsedFormat == .bool {
            Toggle("", isOn: Binding(
                get: { draft.lowercased() == "true" || draft == "1" },
                set: { draft = $0 ? "true" : "false" }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
        } else if !selectableValueList.isEmpty {
            Picker("", selection: Binding(
                get: { draftForSelection() },
                set: { draft = $0 }
            )) {
                ForEach(selectableValueList, id: \.raw) { item in
                    Text(item.label).tag(item.raw)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            TextField(GBValueInput.placeholder(format: property.parsedFormat), text: $draft)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    private var selectableValueList: [(raw: String, label: String)] {
        property.valueList.compactMap { entry in
            guard let value = entry.value else { return nil }
            let raw = GBValueInput.rawString(format: property.parsedFormat, value: value)
            let label = entry.description.isEmpty
                ? entry.displayValue
                : "\(entry.displayValue) · \(entry.description)"
            return (raw, label)
        }
    }

    private func draftForSelection() -> String {
        if selectableValueList.contains(where: { $0.raw == draft }) { return draft }
        return selectableValueList.first?.raw ?? ""
    }

    private func syncDraft() {
        let currentHex = store.propertyValues[property.tag]?.hexString
        guard currentHex != syncedHex else { return }
        syncedHex = currentHex
        draft = store.draftText(for: property)
    }

    private func applyWrite() {
        guard let data = store.encodePropertyText(property, text: draft) else {
            store.reportValidationError(L(
                "Invalid value for format \(property.parsedFormat.rawValue).",
                "属性值格式非法（\(property.parsedFormat.rawValue)）。",
                "屬性值格式非法（\(property.parsedFormat.rawValue)）。"
            ))
            return
        }
        store.writeProperty(tag: property.tag, value: data, validTimeText: validTime)
    }
}

// MARK: - Action row

private struct ActionControlRow: View {
    @EnvironmentObject private var store: InspectorStore
    let action: GBRemoteAction

    @State private var inputsHex = ""
    @State private var validTime = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(action.name.isEmpty ? "Action \(action.iid)" : action.name)
                    .font(.system(size: 13, weight: .medium))
                FlowLayout(spacing: 5) {
                    Pill(text: String(format: "0x%04X", action.id), color: .secondary)
                    Pill(text: "CID \(action.cid) · AID \(action.iid)", color: Palette.info)
                    if !action.inputs.isEmpty {
                        Pill(text: L("\(action.inputs.count) input(s)", "\(action.inputs.count) 个入参", "\(action.inputs.count) 個入參"), color: Palette.warning)
                    }
                    if !action.outputs.isEmpty {
                        Pill(text: L("\(action.outputs.count) output(s)", "\(action.outputs.count) 个出参", "\(action.outputs.count) 個出參"), color: Palette.success)
                    }
                }
                if !action.description.isEmpty {
                    Text(action.description)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(actionMeta)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !action.inputPIDs.isEmpty {
                TextField(
                    L("nested TLV hex: PID len value", "嵌套 TLV 十六进制：PID 长度 值", "巢狀 TLV 十六進制：PID 長度 值"),
                    text: $inputsHex
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            }
            TextField(
                L("validTime (optional)", "validTime（可选）", "validTime（可選）"),
                text: $validTime
            )
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 11, design: .monospaced))
            .keyboardType(.numberPad)
            Button {
                store.invokeAction(
                    cid: UInt8(truncatingIfNeeded: action.cid),
                    aid: UInt8(truncatingIfNeeded: action.iid),
                    inputsTLVHex: inputsHex,
                    validTimeText: validTime
                )
            } label: {
                Label(L("Invoke", "调用", "呼叫"), systemImage: "bolt")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(store.isBusy || store.sessionInfo == nil)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.inset))
    }

    private var actionMeta: String {
        var parts: [String] = []
        parts.append("inputs PIDs \(action.inputs.isEmpty ? "—" : action.inputs.map(String.init).joined(separator: ","))")
        parts.append("outputs PIDs \(action.outputs.isEmpty ? "—" : action.outputs.map(String.init).joined(separator: ","))")
        if !action.inputPIDs.isEmpty {
            parts.append("input TLV: " + action.inputPIDs.map { String(format: "%02X", $0) }.joined(separator: " "))
        }
        if !action.outputPIDs.isEmpty {
            parts.append("output TLV: " + action.outputPIDs.map { String(format: "%02X", $0) }.joined(separator: " "))
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Event summary

private struct EventSummaryRow: View {
    let event: GBRemoteEvent

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(event.name.isEmpty ? "Event \(event.iid)" : event.name)
                .font(.system(size: 13, weight: .medium))
            FlowLayout(spacing: 5) {
                Pill(text: String(format: "0x%04X", event.id), color: .secondary)
                Pill(text: "CID \(event.cid) · EID \(event.iid)", color: Palette.info)
            }
            if !event.description.isEmpty {
                Text(event.description)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("arguments PIDs \(event.arguments.isEmpty ? "—" : event.arguments.map(String.init).joined(separator: ","))")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.inset))
    }
}

// MARK: - Notifications / action result

private struct ReportsCard: View {
    @EnvironmentObject private var store: InspectorStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Reports & Action Results", "上报与方法结果", "上報與方法結果"))
                .font(.system(size: 15, weight: .semibold))
            if let actionText = store.actionResultText, let result = store.actionResult {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Last Action Result", "最近方法调用结果", "最近方法呼叫結果"))
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(actionText)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if !result.outputs.isEmpty {
                        Text(result.outputs.keys.sorted().map { pid in
                            String(format: "PID %d = %@", pid, result.outputs[pid]?.hexString ?? "")
                        }.joined(separator: " · "))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.inset))
            }
            Text(L("PROPERTY REPORTS (0x60)", "属性上报（0x60）", "屬性上報（0x60）"))
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(.secondary)
            if store.propertyReports.isEmpty {
                Text(L("No property reports received yet.", "尚未收到属性上报。", "尚未收到屬性上報。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(store.propertyReports.prefix(20).enumerated()), id: \.offset) { _, report in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(InspectorFormatters.dateTime(report.receivedAt))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.tertiary)
                        ForEach(report.entries) { entry in
                            Text(reportEntryText(entry))
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.inset))
                }
            }
            Text(L("EVENT REPORTS (0x61)", "事件上报（0x61）", "事件上報（0x61）"))
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            if store.eventReports.isEmpty {
                Text(L("No event reports received yet.", "尚未收到事件上报。", "尚未收到事件上報。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(store.eventReports.prefix(20).enumerated()), id: \.offset) { _, report in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: "Event 0x%04X", report.tag))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        let meta = store.model?.event(cid: Int(report.tag >> 8), eid: Int(report.tag & 0xFF))
                        if let meta {
                            Text([meta.name, meta.description.nilIfEmpty].compactMap { $0 }.joined(separator: " · "))
                                .font(.system(size: 11))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(InspectorFormatters.dateTime(report.receivedAt))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.tertiary)
                        if !report.arguments.isEmpty {
                            Text(report.arguments.map { arg in
                                String(format: "arg %d = %@", arg.tag, arg.value?.hexString ?? "ERR(\(arg.feedback ?? 0))")
                            }.joined(separator: " · "))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.inset))
                }
            }
        }
        .card()
    }

    private func reportEntryText(_ entry: GBBusinessEntry) -> String {
        let tagText = String(format: "0x%04X", entry.tag)
        switch entry.kind {
        case .failure(let code):
            return "\(tagText) = ERROR \(GBProtocolNames.feedback(code)) (\(code))"
        case .value(let data):
            if let property = store.model?.property(tag: entry.tag),
               let value = try? property.decode(data) {
                return "\(tagText) \(property.name) = \(property.displayText(for: value))  [\(data.hexString)]"
            }
            return "\(tagText) = \(data.hexString)"
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
