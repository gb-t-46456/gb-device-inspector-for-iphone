import AVFoundation
import GBDeviceCoreKit
import SwiftUI
import UIKit

/// Full-screen QR add flow: live camera scanning -> parsed payload confirmation.
/// The confirmation is kept inside the same full-screen cover so dismissing the
/// camera never races with presenting another sheet.
struct QRScanFlowView: View {
    let onCancel: () -> Void
    let onAdd: (GBDeviceQRCode) -> Void

    @State private var phase: Phase = .scanning

    private enum Phase {
        case scanning
        case confirm(GBDeviceQRCode)
        case invalid(String)
    }

    var body: some View {
        ZStack {
            switch phase {
            case .scanning:
                QRScannerSheet(onCancel: onCancel, onCode: handlePayload)
            case .confirm(let qr):
                QRImportConfirmView(
                    qr: qr,
                    onScanAgain: { phase = .scanning },
                    onCancel: onCancel,
                    onAdd: { onAdd(qr) }
                )
            case .invalid(let message):
                invalidView(message)
            }
        }
        .background(Color.black.ignoresSafeArea())
    }

    private func handlePayload(_ payload: String) {
        guard case .scanning = phase else { return }
        do {
            let qr = try GBDeviceQRCode.parse(payload)
            phase = .confirm(qr)
        } catch {
            phase = .invalid(error.localizedDescription)
        }
    }

    private func invalidView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(Palette.warning)
            Text(L("Not a GB Pairing QR Code", "不是国标添加设备二维码", "不是國標新增裝置 QR Code"))
                .font(.headline)
                .foregroundStyle(.white)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .padding(.horizontal, 28)
            VStack(spacing: 10) {
                Button {
                    phase = .scanning
                } label: {
                    Label(L("Scan Again", "重新扫描", "重新掃描"), systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Button(L("Cancel", "取消", "取消"), role: .cancel) {
                    onCancel()
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 28)
            .padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Camera scanner screen

private struct QRScannerSheet: View {
    let onCancel: () -> Void
    let onCode: (String) -> Void

    @State private var state: CameraState = .checking
    @State private var pasteError: String?

    private enum CameraState {
        case checking
        case authorized
        case denied
        case unavailable
        case failed(String)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch state {
            case .checking:
                ProgressView()
                    .tint(.white)
            case .authorized:
                scanner
            case .denied:
                fallbackView(
                    icon: "camera.fill",
                    title: L("Camera Access Required", "需要相机权限", "需要相機權限"),
                    message: L(
                        "Allow camera access in Settings to scan a device pairing QR code, or paste a copied payload.",
                        "请在系统设置中允许访问相机以扫描设备二维码，也可以粘贴已复制的二维码内容。",
                        "請在系統設定中允許存取相機以掃描裝置 QR Code，也可以貼上已複製的 QR Code 內容。"
                    ),
                    showSettings: true
                )
            case .unavailable:
                fallbackView(
                    icon: "camera.metering.unknown",
                    title: L("Camera Unavailable", "相机不可用", "相機無法使用"),
                    message: L(
                        "This device has no camera. Copy a QR payload from the simulator and paste it below, or run the inspector on a real iPhone.",
                        "当前设备没有相机。可以从模拟器复制二维码内容后在下方粘贴，或在真机 iPhone 上运行调试端。",
                        "目前裝置沒有相機。可以從模擬器複製 QR Code 內容後在下方貼上，或在實機 iPhone 上執行偵錯端。"
                    ),
                    showSettings: false
                )
            case .failed(let message):
                fallbackView(
                    icon: "exclamationmark.triangle",
                    title: L("Camera Error", "相机错误", "相機錯誤"),
                    message: message,
                    showSettings: false
                )
            }
        }
        .onAppear(perform: checkAuthorization)
    }

    private var scanner: some View {
        ZStack {
            QRScannerPreview(
                onCode: onCode,
                onFailure: { message in
                    state = .failed(message)
                }
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    Button(action: onCancel) {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(.black.opacity(0.45)))
                    }
                    .accessibilityLabel(L("Close", "关闭", "關閉"))
                    Spacer()
                    Text(L("Scan QR Code", "扫描二维码", "掃描 QR Code"))
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(.black.opacity(0.45)))
                    Spacer()
                    Color.clear.frame(width: 40, height: 40)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Spacer()

                VStack(spacing: 16) {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(.white, lineWidth: 3)
                        .frame(width: 250, height: 250)
                        .background(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(.white.opacity(0.04))
                        )
                    Text(L(
                        "Align the device's pairing QR code inside the frame",
                        "将设备上显示的添加设备二维码放入框内",
                        "將裝置上顯示的新增裝置 QR Code 放入框內"
                    ))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 26)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(.black.opacity(0.45)))
                }

                Spacer()
            }
            .padding(.bottom, 28)
        }
    }

    private func fallbackView(icon: String, title: String, message: String, showSettings: Bool) -> some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.white.opacity(0.9))
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let pasteError {
                Text(pasteError)
                    .font(.caption)
                    .foregroundStyle(Palette.warning)
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: 10) {
                if showSettings {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label(L("Open Settings", "打开系统设置", "開啟系統設定"), systemImage: "gear")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                if showSettings {
                    Button {
                        pasteFromClipboard()
                    } label: {
                        Label(L("Paste QR Payload", "粘贴二维码内容", "貼上 QR Code 內容"), systemImage: "doc.on.clipboard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                } else {
                    Button {
                        pasteFromClipboard()
                    } label: {
                        Label(L("Paste QR Payload", "粘贴二维码内容", "貼上 QR Code 內容"), systemImage: "doc.on.clipboard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                Button(L("Cancel", "取消", "取消"), role: .cancel) {
                    onCancel()
                }
                .foregroundStyle(.white)
                .padding(.top, 4)
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func pasteFromClipboard() {
        guard let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            pasteError = L(
                "Clipboard is empty. Copy the QR payload text from the simulator first.",
                "剪贴板为空，请先从模拟器复制二维码文本。",
                "剪貼簿為空，請先從模擬器複製 QR Code 文字。"
            )
            return
        }
        pasteError = nil
        onCode(text)
    }

    private func checkAuthorization() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            state = AVCaptureDevice.default(for: .video) == nil ? .unavailable : .authorized
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    if !granted {
                        state = .denied
                    } else {
                        state = AVCaptureDevice.default(for: .video) == nil ? .unavailable : .authorized
                    }
                }
            }
        case .denied, .restricted:
            state = .denied
        @unknown default:
            state = .denied
        }
    }
}

// MARK: - AVFoundation preview

private struct QRScannerPreview: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onFailure: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode)
    }

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let controller = QRScannerViewController()
        let coordinator = context.coordinator
        controller.onCode = { code in coordinator.deliver(code) }
        controller.onFailure = onFailure
        return controller
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: QRScannerViewController, coordinator: Coordinator) {
        uiViewController.stop()
    }

    final class Coordinator {
        private let onCode: (String) -> Void
        private var handled = false

        init(onCode: @escaping (String) -> Void) {
            self.onCode = onCode
        }

        func deliver(_ code: String) {
            guard !handled else { return }
            handled = true
            let callback = onCode
            DispatchQueue.main.async {
                callback(code)
            }
        }
    }
}

private final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "io.openxiot.gb.inspector.qr.session")
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var configured = false

    var onCode: ((String) -> Void)?
    var onFailure: ((String) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(layer)
        previewLayer = layer
        configureAndStart()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    private func configureAndStart() {
        sessionQueue.async { [weak self] in
            guard let self, !self.configured else { return }
            self.configured = true
            guard let device = AVCaptureDevice.default(for: .video) else {
                self.reportFailure("Camera unavailable")
                return
            }
            do {
                let input = try AVCaptureDeviceInput(device: device)
                let output = AVCaptureMetadataOutput()
                self.session.beginConfiguration()
                if self.session.canAddInput(input) {
                    self.session.addInput(input)
                } else {
                    self.session.commitConfiguration()
                    self.reportFailure("Unable to add camera input")
                    return
                }
                if self.session.canAddOutput(output) {
                    self.session.addOutput(output)
                    output.setMetadataObjectsDelegate(self, queue: .main)
                    if output.availableMetadataObjectTypes.contains(.qr) {
                        output.metadataObjectTypes = [.qr]
                    } else {
                        self.session.commitConfiguration()
                        self.reportFailure("QR code scanning is not supported by this camera")
                        return
                    }
                } else {
                    self.session.commitConfiguration()
                    self.reportFailure("Unable to add metadata output")
                    return
                }
                self.session.commitConfiguration()
                self.session.startRunning()
            } catch {
                self.reportFailure(error.localizedDescription)
            }
        }
    }

    private func reportFailure(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onFailure?(message)
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              object.type == .qr,
              let value = object.stringValue else { return }
        onCode?(value)
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }
}

// MARK: - Confirmation screen

private struct QRImportConfirmView: View {
    let qr: GBDeviceQRCode
    let onScanAgain: () -> Void
    let onCancel: () -> Void
    let onAdd: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    detailsCard
                    pairingCard
                    actionCard
                }
                .padding(16)
            }
            .background(Palette.canvas.ignoresSafeArea())
            .navigationTitle(L("Add Device", "添加设备", "新增裝置"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel", "取消", "取消"), action: onCancel)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Scan Again", "重新扫描", "重新掃描"), action: onScanAgain)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Palette.accent.opacity(0.14))
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Palette.accent)
            }
            .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(qr.displayName)
                    .font(.system(size: 18, weight: .bold))
                    .lineLimit(2)
                Text(L("Pairing QR code recognized", "已识别添加设备二维码", "已識別新增裝置 QR Code"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Device Information", "设备信息", "裝置資訊"))
                .font(.system(size: 13, weight: .semibold))
            LabeledRow(title: L("Name", "名称", "名稱"), value: qr.displayName)
            LabeledRow(title: L("Host", "主机", "主機"), value: qr.host, mono: true)
            LabeledRow(title: L("UDP port", "UDP 端口", "UDP 連接埠"), value: "\(qr.port)", mono: true)
            LabeledRow(title: L("Device DID", "设备 DID", "裝置 DID"), value: qr.did.hexString, mono: true)
            if let formatVersion = qr.formatVersion {
                LabeledRow(
                    title: L("QR format", "二维码格式", "QR Code 格式"),
                    value: "GB/T 46456 Appendix E.1 (v\(formatVersion))",
                    mono: true
                )
            }
            if let vendorID = qr.vendorID {
                LabeledRow(title: "VendorID", value: vendorID.hexString, mono: true)
            }
            if let brandID = qr.brandID {
                LabeledRow(title: "BrandID", value: brandID, mono: true)
            }
            if let descriptionCode = qr.descriptionCode {
                LabeledRow(title: "DescriptionCode", value: descriptionCode.hexString, mono: true)
            }
            if let categoryID = qr.categoryID {
                LabeledRow(title: "CategoryID", value: categoryID, mono: true)
            }
            if let categoryCode = qr.categoryCode {
                LabeledRow(title: "CategoryCode", value: categoryCode.hexString, mono: true)
            }
            if let modelID = qr.modelID {
                LabeledRow(title: "ModelID", value: modelID.hexString, mono: true)
            }
            if let capability = qr.capability {
                LabeledRow(
                    title: L("Capability", "能力位掩码", "能力位元遮罩"),
                    value: String(format: "0x%04X", capability),
                    mono: true
                )
            }
            if let productInfoQueryID = qr.productInfoQueryID {
                LabeledRow(title: "ProductInfoQueryID", value: productInfoQueryID, mono: true)
            } else if let queryIDData = qr.productInfoQueryIDData, !queryIDData.isEmpty {
                LabeledRow(title: "ProductInfoQueryID", value: queryIDData.hexString, mono: true)
            }
            if let typeURN = qr.typeURN, !typeURN.isEmpty {
                LabeledRow(title: L("Type URN", "类型 URN", "類型 URN"), value: typeURN, mono: true)
            }
        }
        .card()
    }

    private var pairingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Pairing Credentials", "配对凭据", "配對憑證"))
                .font(.system(size: 13, weight: .semibold))
            LabeledRow(
                title: L("Passcode source", "配对码来源", "配對碼來源"),
                value: qr.passcodeSource.localizedTitle
            )
            LabeledRow(
                title: L("Passcode", "配对码", "配對碼"),
                value: qr.passcodeSource == .noOOB
                    ? L("Not used (No-OOB)", "不使用（No-OOB）", "不使用（No-OOB）")
                    : qr.passcode,
                mono: true
            )
            Text(L(
                "After adding, the inspector connects to this LAN address, reads product info in plaintext, associates using the passcode above and establishes a secure session. The derived LTK is stored only on this iPhone.",
                "添加后，调试端将连接该局域网地址、明文读取产品信息、使用上述配对码完成配置关联并建立安全会话。派生的 LTK 仅保存在本机 iPhone。",
                "新增後，偵錯端將連線該區域網路位址、明文讀取產品資訊、使用上述配對碼完成設定關聯並建立安全會話。衍生的 LTK 僅儲存在本機 iPhone。"
            ))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }

    private var actionCard: some View {
        VStack(spacing: 10) {
            Button(action: onAdd) {
                Label(L("Add & Connect", "添加并连接", "新增並連線"), systemImage: "plus.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Button(action: onScanAgain) {
                Label(L("Scan a Different QR Code", "扫描其他二维码", "掃描其他 QR Code"), systemImage: "qrcode.viewfinder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .padding(.top, 2)
    }
}

extension GBDeviceQRCode {
    var displayName: String {
        "GB Device \(did.hexString.suffix(4).uppercased())"
    }
}
