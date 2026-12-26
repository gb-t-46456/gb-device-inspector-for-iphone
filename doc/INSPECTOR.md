# GB Device Inspector (iPhone) 设计说明

本文说明 `gb-device-inspector-for-iphone` 中 GB Device Inspector 的整体架构、扫码添加设备流程、一键配对、协议流程与调试日志实现。协议规范以 Part 1 Markdown 为准，二维码格式规范见核心库 `gb-core-swift` 的 `doc/PAIRING_QR.md`；本文不重复完整报文定义，只记录 iPhone 端实现与容易出错的细节。

## 1. 分层与依赖

```
App (SwiftUI / UIKit / AVFoundation / CoreBluetooth)
  └─ InspectorStore (@MainActor)
       ├─ SavedDevice 数组 (UserDefaults JSON 持久化；UDP / BLE 传输类型)
       ├─ GBMDNSBrowser            DNS-SD 发现（_ISp._udp / _ISo._udp）
       ├─ BLEProvisioningManager   CoreBluetooth：扫描 / GATT / ATT MTU / 写队列 / 通知转发
       └─ GBInspectorClient        控制器协议状态机（串行队列；UDP 或 BLE 承载）
            ├─ GBUDPTransport / GBReliableTransport   传输层（来自 GBDeviceCoreKit）
            ├─ GBBLEAdvertisement                      BLE 广播解析/构建（来自 GBDeviceCoreKit）
            ├─ GBNetConfigRequest/Response/Result      NetConfig TLV 编解码（来自 GBDeviceCoreKit）
            ├─ GBSessionCodec                         会话帧加解密（IP 8 字节 / BLE 4 字节 MIC）
            ├─ GBCrypto / GBPAKE                      关联与密钥派生
            ├─ GBCodec / GBTLV / GBValueCodec         业务编解码
            └─ InspectorLogger                        分层调试日志

二维码契约（来自 GBDeviceCoreKit.GBPairing）
  GBDeviceQRCode ── 生成（Mac 模拟器设备详情页 QR，附录 E.1）
                 └─ 解析/校验（本 App 扫码添加、确认页、SavedDevice）
```

- 核心库仓库 `gb-core-swift` 提供 `GBDeviceCoreKit`（含 `GBPairing` 与 `GBManualPasscode`）与 `GBInspectorKit`；本仓库仅依赖这两个 product（`project.yml` 中从 `0.6.0` 起），不复制协议栈、二维码或控制器引擎实现。
- 本仓库是纯 iOS App 工程，没有 `Package.swift`（依赖 UIKit / AVFoundation / CoreBluetooth，无法在 macOS 上 `swift build`）；Xcode 工程由 `project.yml` 经 XcodeGen 生成。`Info.plist` 包含 `NSCameraUsageDescription`、`NSLocalNetworkUsageDescription`、`NSBluetoothAlwaysUsageDescription` 与 `NSBonjourServices`（`_ISp._udp` / `_ISo._udp`）。
- 设备模拟器仓库 `gb-device-simulator-for-mac` 也依赖 `GBDeviceCoreKit`，设备启动后使用同一个 `GBDeviceQRCode` 生成二维码，保证二维码字段、校验规则与默认能力位一致。
- 控制器没有设备端 mDNS 广播、ACL 存储、默认属性值等设备侧逻辑，只保留控制端视角的状态与本地保存的设备信息。

## 2. 二维码格式与解析（契约）

`GBDeviceQRCode` 按 GB/T 46456 附录 E.1 定义二维码文本格式（完整规范与实现假设见核心库 `doc/PAIRING_QR.md`）：

```
gb=<base64url(表 E.1 载荷)>&m=<v1. 厂商扩展>
```

也接受 HTTPS fragment 形式 `https://<host>/<path>#gb=...&m=...`；总长 ≤128 ASCII，参数顺序 `gb` 在前、`m` 可选在后，`gb` 为严格 base64url 无 `=` 填充且必须为规范编码。

- 表 E.1 载荷（二进制）：`[Version(3)|Capability(16)|RFU(5)] + VendorID(3B) + BrandID(1B) + ProductInfoQueryIDLen(1B) + ProductInfoQueryID(0..32B) + DescriptionCode(3B) + OOBPasscode(11 ASCII 数字) + 可选 [ManuLen(1B)+Manu] + CRC16/IH(2B)`。当前实现 Version=1、RFU=0；`Capability` 需含 bit 2（扫描产品二维码）与 bit 5（静态口令）；`OOBPasscode` 为符合 E.1.7 校验位的 11 位静态口令；CRC16/IH（多项式 0xD823、初值 0xFFFF、xorout 0x4948）小端存放。解码校验长度、版本、RFU、能力位、E.1.7 口令与 CRC。
- 厂商扩展 `m=v1.<base64url>`：二进制为 `vendorDID(8B，完整 DID 后 8 字节) + addressType(1B：1=IPv4，2=hostname/IPv6 UTF-8 文本) + addressLength(1B) + address(NB) + port(2B 大端)`；完整 DID 由载荷 `vendorID(3B) + m.vendorDID(8B)` 拼接。格式未识别或缺失 `m` 时 `parse(_:)` 抛出 `missingField("m")`。
- E.1 二维码口令来源固定为 `0x03 scanProductQR`（`GBPasscodeSource` 原始值），口令即表 E.1 中的静态口令；No-OOB 设备不允许携带 E.1 二维码，解析时报错。
- 二维码不携带设备名称；本地默认显示 `GB Device <DID 后 4 位>`。ModelID、CategoryID 等仍可在连接后通过明文 `ProductInfoRequest` 读取并更新。
- 核心库仍兼容解析旧版 `gb://?...` / `gb-t-46456://add?v=1|2`（保留旧 v1 元数据到可选属性），但 `encodedString()` 始终输出 E.1。解析错误以 `GBDeviceQRCodeError` 抛出。
- 模拟器在模拟设备启动、UDP 端口绑定后，按附录 E.1 生成二维码（能力位含 bit 2+5、E.1.7 静态口令、`m` 中写入局域网地址与端口）；回环地址、关联窗口关闭或 No-OOB 设备会显示提示。

本 App 只调用 `GBDeviceQRCode.parse(_:)` 获取解析结果，确认页展示默认名称、主机、UDP 端口、DID、配对凭据以及 E.1 元数据（QR format / VendorID / BrandID / DescriptionCode / ProductInfoQueryID / 能力位等）；`SavedDevice.init(qr:)` / `update(from:)` 将字段写入本地设备记录，不另写一套解析规则。

## 3. 扫码添加设备流程

### 3.1 入口

- 首页底部固定扫码栏“扫码添加设备”、空列表卡片“扫描二维码”、首页标题栏与各详情页无额外扫码入口；点击后弹出一个全屏 `fullScreenCover`（`QRScanFlowView`）。
- `QRScanFlowView` 内部用 `Phase` 状态机管理：`scanning` → `confirm(GBDeviceQRCode)` / `invalid(String)`。相机页、确认页、无效提示页都在同一个全屏 Cover 中切换，避免“关闭相机 Sheet 后立刻再弹确认 Sheet”的时序竞态。

### 3.2 相机扫描

- `QRScannerSheet` 检查 `AVCaptureDevice.authorizationStatus(for: .video)`：
  - `.notDetermined`：请求相机权限；
  - `.authorized` 且存在视频设备：显示 `QRScannerPreview`（`UIViewControllerRepresentable` 包装 `QRScannerViewController`）；
  - `.denied` / `.restricted`：提示前往系统设置；
  - 无相机（iOS 模拟器）或相机配置失败：显示回退页。
- `QRScannerViewController` 在私有串行队列 `io.openxiot.gb.inspector.qr.session` 上配置 `AVCaptureSession`：`AVCaptureDeviceInput` + `AVCaptureMetadataOutput`（仅 `.qr`），预览使用 `AVCaptureVideoPreviewLayer`；元数据回调在主队列，`Coordinator` 用 `handled` 标记确保只转发首个二维码文本，视图销毁时调用 `stop()` 停止会话。
- 回退页与未授权页始终提供“粘贴二维码内容”：读取 `UIPasteboard.general.string` 并交给与相机相同的解析流程，方便在 iOS 模拟器配合 Mac 模拟器的“复制二维码内容”按钮完成端到端验证。

### 3.3 解析确认

- `handlePayload(_:)` 调用 `GBDeviceQRCode.parse`：成功进入确认页 `QRImportConfirmView`；失败进入无效页显示 `error.localizedDescription`，可“重新扫描”或取消。
- 确认页展示：默认设备名称（`"GB Device <DID 后 4 位>"`）、主机、UDP 端口、DID、E.1 格式信息（`QR format`、`VendorID`、`BrandID`、`DescriptionCode`）、能力位与 ProductInfoQueryID（若有；旧版 v1 二维码还会展示 CategoryID / CategoryCode / ModelID / Type URN）；配对凭据区展示口令来源与配对码（No-OOB 显示不使用），并说明后续自动配对流程。
- 操作：“添加并连接”触发 `store.add(qr:)`，关闭扫码 Cover，向 `NavigationStack` 追加 `.saved(saved.id)` 路由，并立即调用 `store.pairSavedDevice(id:)`；“扫描其他二维码”回到相机扫描；“取消”关闭整个流程。

## 4. 已保存设备与一键连接配对

### 4.1 持久化模型

`SavedDevice: Codable, Identifiable, Hashable` 字段：本地 `id: UUID`、显示名称、host、port、DID hex、配对码与来源原始值、可选产品元数据（能力位、CategoryID / CategoryCode / ModelID / ProductInfoQueryID、Type URN）、可选 E.1 元数据（`formatVersion`、`vendorIDHex`、`brandID`、`descriptionCodeHex`）、BLE 传输字段（`transportKindRaw`、`bleIdentifier`、`bleName`）、可选已保存 LTK / LTK ID、添加时间与最近更新时间。E.1 二维码填充主机、端口、DID、口令来源（`0x03`）、E.1.7 静态口令、能力位、ProductInfoQueryID 与 E.1 元数据；BLE 广播通过 `init(bleAdvertisement:identifier:name:...)` / `update(fromBLEAdvertisement:...)` 填充 DID、品牌/品类/描述码、能力位、ProductInfoQueryID、VendorID（DID 前 3 字节）、`transportKindRaw = "ble"` 与 `bleIdentifier`/`bleName`（host 为空、port 为 0）；ModelID、CategoryCode 等仍在读取明文产品信息后由 `update(fromProductInfo:)` 补全并持久化。旧版本地记录缺少新增可选字段时按 `nil` 解码，`transportKind` 缺省按 `.udp` 处理。`endpointText` 对 BLE 显示 `BLE · <identifier>`，对 UDP 显示 `host:port`。

- 持久化方式：`InspectorStore` 将排序后的数组 JSON 编码写入 `UserDefaults`，key 为 `io.openxiot.gb.iphone.devices.v1`；启动时解码并按 `lastSeenAt` 倒序加载。
- `add(qr:)` 按 DID（大小写不敏感）查找：已存在则调用 `update(from:)` 刷新地址、端口、DID、配对码与来源、能力位、ProductInfoQueryID、E.1 元数据与最近更新时间，保留本地名称；QR 中可选的旧版元数据非空时覆盖，当前格式二维码不会清空已读取的元数据；若 DID 变化则清除旧 LTK；保留原 UUID、已保存 LTK 与已读取的产品元数据。不存在则新建记录。
- `SavedDevice.hasSavedLTK` 要求保存的 LTK 能解析为 16 字节；`passcodeSource` 回退 `.staticPasscode`。
- 删除设备：`deleteSavedDevice(id:)` 若为当前活动已保存设备则先断开连接，再移除记录并持久化。详情页删除前有确认弹窗；列表支持左滑删除。
- 敏感材料说明：已保存 LTK / LTK ID 仅保存在本机 App 沙盒的 `UserDefaults` 中用于后续免配对建会话；删除设备会一并移除本地保存的 LTK。调试日志与详情页都会展示 LTK / PAKE transcript 等材料，注意不要分享给不可信方。

### 4.2 一键连接 / 配对（`pairSavedDevice(id:)`）

`SavedDeviceDetailView` 的“连接并配对”/“使用已保存的 LTK 连接”按钮、列表左滑“连接”均调用同一流程。`InspectorStore.pairSavedDevice(id:)` 按 `SavedDevice.isBLE` 分支为 `beginBLEPair` 或 `beginUDPPair`（`InspectorTarget` 带 `transportKind`、`bleIdentifier`、`savedDeviceID`）：

1. 防重入（`guard !isBusy`），读取 `SavedDevice` 并构造 `InspectorTarget`（id 为 `"saved|<UUID>"`，DID 经校验规范化）。
2. 递增 `operationGeneration`，设置 `isBusy` / busyLabel，清空连接数据并断开旧的 BLE/UDP 连接；设置 `activeSavedDeviceID`、`selectedTarget`、`activeTarget`，将配对码、来源、已保存 LTK / LTK ID 填入表单（`applySavedCredentials`）。
3. 异步顺序执行（BLE 分支先 `ble.connect(identifier:timeout: 15)` 获取 ATT MTU 并开启 0xFFF1 通知，随后调用 `client.connectBLE(identifier:attMTU:deviceDIDHex:send:)` 把控制器编码帧交给 0xFFF2 写队列）：
   - UDP 分支：`client.connect(host:port:deviceDIDHex:)` 建立 UDP 与传输同步；
   - 明文读取产品信息（失败忽略，不中断流程），写入 `productInfo` 并调用 `persistProductInfo` 将 ModelID、CategoryCode、ProductInfoQueryID（及可由 CategoryCode 推导的 CategoryID）保存到该设备记录；
   - 若 `savedLTKHex` 解析出 16 字节 LTK：LTK ID 优先用保存的 4 字节 `savedLTKIDHex`，否则取 `SHA256(LTK)` 前 4 字节；调用 `establishSession(ltk:ltkID:)` 成功则保存会话并标记使用已保存会话。若设备已恢复出厂或 ACL 被移除导致会话失败：记录 warning 日志并回退到下一步的重新关联；
   - 否则 / 回退：`associateAndEstablishSession` —— 使用二维码中的配对码与来源、当前 UnitName（空则回退 `"GB Inspector"`）、可选 11 字节 UnitID、`requestCertChain` 执行 `client.associate(...)`；成功后记录 `association`，更新 LTK 表单并 `persistCredentials`；随后 `establishSession(ltk:ltkID:)`。
4. 每一步间检查 `operationGeneration`，用户断开或发起新连接后旧任务结果被丢弃；`defer` 在当前代结束 busy 状态并刷新快照。BLE 分支的已保存 LTK / 关联会话逻辑与 UDP 共用 `establishSavedSessionOrAssociate`，关联/会话在 BLE 上建立后 `GBSessionCodec` 使用 4 字节 non-IP MIC，所有帧以 GATT 写入完成/通知回调推进。
5. 失败：设置 `lastError`（由根视图弹出“操作失败”提示），清空 `activeTarget` 与 `activeSavedDeviceID`（详情页回到保存设备概览），BLE 分支同时断开 CoreBluetooth 连接并清理活动设备标识，记录错误日志。

`persistCredentials(ltk:ltkID:)` 同步更新 LTK 表单字段，并按 `activeSavedDeviceID` 定位保存设备（无则按 `activeTarget` / 快照 DID 匹配），写入 LTK、LTK ID 与 `lastSeenAt` 后持久化；手动“执行关联”/“建立会话”成功后也会走此逻辑。

### 4.3 断开与重连

- `disconnect()` 递增 `operationGeneration`，断开 BLE 与客户端，清空 `activeTarget`、`activeSavedDeviceID`、`activeBLEDeviceID`、`connectedBLEIdentifier`、会话、忙碌与错误状态，若正在配网则清除配网结果并刷新快照；详情页随之回到设备概览（已保存设备保留二维码/BLE 信息与已保存 LTK，可再次一键连接）。
- 连接后左上角返回列表时连接保持；再次进入该保存设备详情会因 `activeSavedDeviceID == device.id && activeTarget != nil` 直接显示连接工作台；BLE 设备详情（`.ble(identifier)` 路由）在 `activeTarget` 为 BLE 且 `bleIdentifier` 匹配时显示 `InspectorConnectedView`，否则显示 BLE 设备概览与配对表单。

## 5. BLE 发现、配对与 Wi-Fi 配网

### 5.1 CoreBluetooth 管理（`BLEProvisioningManager`）

- 懒创建：`CBCentralManager` 在首次调用 `startScan()` 时才创建（`CBCentralManagerOptionShowPowerAlertKey: false`），避免 App 启动即弹蓝牙授权；回调与 delegate 均派发到主队列。
- 扫描：`scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])`，按 `CBAdvertisementDataServiceDataKey` 中 16 位 UUID `0xFFF0` 过滤并解析广播：优先 `GBBLEAdvertisement.parseServiceDataPayload`（去掉 UUID 的 service data），失败再尝试 `parseServiceDataIncludingUUID`；同一 peripheral UUID 去重并刷新 RSSI/最近时间，转为主线程 `onDevicesChanged`。扫描不自动开始，由首页 `BLE PROVISIONING` 区块的播放/停止按钮 `store.toggleBLEScan()` 触发。
- 可用性：`centralManagerDidUpdateState` 映射为 `.unknown / .poweredOff / .unauthorized / .unsupported / .resetting / .poweredOn`；非 `.poweredOn` 时清空设备列表、失败挂起的连接并通知界面显示对应提示与重试按钮。
- GATT 连接：`connect(identifier:timeout: 15)` 先 `retrievePeripherals(withIdentifiers:)`，找不到时临时扫描等待目标 peripheral；连接后查找服务 `0xFFF0`、特征 `0xFFF1`（订阅通知并读取）与 `0xFFF2`。ATT MTU 由 `maximumWriteValueLength(for: .withoutResponse) + 3` 估算并夹取在 `23...517`；`onATTMutated` 通知 store 调用 `client.updateBLEAttMTU(_:)`，核心库据此计算 MSS = `max(23, ATT_MTU) - 7`（编码后传输帧不超过 `ATT_MTU - 3`）。
- 收发：`onFrame` 把 `0xFFF1` 通知值交给 `client.handleBLEFrame(_:)`；`sendFrame(_:)` 进入主线程写队列，优先无响应写并在 `canSendWriteWithoutResponse == false` 时等待 `peripheralIsReady(toSendWriteWithoutResponse:)` 续传；需要响应时等待 `didWriteValueFor`；所有异常/超时/主动断开通过 `BLEProvisioningError`（三语 `LocalizedError`）回报并抑制预期断开的重复错误。

### 5.2 BLE 设备详情与配对

- 首页新增 `BLE PROVISIONING` 区块（`BLEDeviceRow` 列表），行展示广播名称/DID、BLE 标识、RSSI、版本、能力位、关联/不可配网状态与已保存 LTK 标记；点击进入 `.ble(peripheralID)` 路由的 `BLEDeviceDetailView`。
- `BLEDeviceDetailView` 概览展示广播原文字段：Flags AD、Version（低 4 位为广播版本，高 4 位为配网传输版本）、DID、BrandID、CategoryID、DescriptionCode、Capability（十六进制与「是否不可配网」bit 11）、ProductInfoQueryID 或 ExtendData、RSSI、本地名与 peripheral identifier；下方配对表单提供口令来源（`GBPasscodeSource.allCases`）、配对码（No-OOB 禁用）、UnitName、UnitID（22 位 hex）、请求证书链开关与已保存 LTK 提示。
- `store.prepareForBLEDevice(_:)` 按 DID 匹配已保存设备，预填最新配对码/来源/LTK；`store.connectBLEDevice(identifier:)` 校验配对码（No-OOB 或已保存 LTK 可省略），按 DID upsert `SavedDevice`（`transportKind = ble`、更新广播元数据、保留本地名称与 LTK），再走 `beginBLEPair`。`connectTarget(_:)` 对 BLE 目标复用同一入口。
- BLE 连接建立后，`ConnectionOverviewView` 的 `NetConfigCard` 出现并可配置 Wi-Fi；`InspectorDetailView` 目标头用 BLE 图标、`BLE · identifier` 与 ATT MTU/MSS 徽标展示传输；会话卡片区分 4 字节（non-IP / BLE）与 8 字节（IP）MIC。

### 5.3 Wi-Fi NetConfig 配网

- 表单校验：SSID 1–32 UTF-8 字节、Password 8–64 UTF-8 字节、Country 可选 2 位大写 ASCII、BSSID 可选 12 位十六进制（6 字节）、Channel 可选正整数、VendorData 可选十六进制（≤255 字节）。校验通过后构造 `GBNetConfigRequest` 并 `encode()`。
- 仅当当前快照 `transportKind == .ble` 且 `state == .sessionActive` 时有会话时允许提交；提交后设置 `isProvisioning` / `provisioningDID` / `busyLabel` 并清空上次结果。
- `client.requestNetConfig(_:)`（响应超时 `GBStackConstants.netConfigResponseTimeout = 5s`）返回 `GBNetConfigResponse`（`0x50`）：
  - RetCode 非 0：`handleProvisioningFailure(..., deleteSavedLTK: false)`，保留 BLE 连接与已保存 LTK，仅展示失败原因；用户可修改表单后重试。
  - `statusReport == true`：调用 `client.waitForNetConfigResult(...)` 等待设备经最新活动 non-IP 会话加密发送 `0x51`（`GBStackConstants.netConfigResultTimeout = 300s`）。返回非 0 或超时/断连 → `handleProvisioningFailure(..., deleteSavedLTK: true)`，删除本地 `SavedDevice.savedLTKHex/savedLTKIDHex` 并清空内存表单中的关联凭据；成功则更新结果、若已存在同 DID 的 mDNS 服务则保存 LAN 地址端口，并提示成功。
  - `statusReport == false`：记录日志后主动 `teardownBLEConnection(preserveOutcome: true)` 断开 BLE（保留配网结果），通过 `waitForLANService(didHex:timeout: 300, generation:)` 每 0.5s 定向匹配已解析的 mDNS 服务（优先 `_ISo._udp`，按 DID 匹配），必要时启动 `GBMDNSBrowser`；命中后将已保存设备切换到 UDP 传输（写入 host/port、清空 `bleIdentifier/bleName`、`transportKindRaw = udp`），超时则按失败处理并删除本地 LTK / LTK_ID。
- `cancelProvisioning()` 仅在配网中可用：递增 `operationGeneration`、断开 BLE 与客户端、清空活动目标/会话/忙碌状态与配网结果；操作代保护确保过期响应不会回写。
- 配网进行中若 BLE 意外断开，`handleBLEDisconnected` 只清理连接状态并保留 `isProvisioning` 让等待中的任务收到 `.cancelled`/错误后走失败分支并删除本地 LTK。

### 5.4 界面展示

- 首页保存设备行对 BLE 记录使用天线图标、`BLE` 徽标与 `endpointText`；BLE 设备行展示已关联（capability bit 11）等状态。重复扫描/重连同一 DID 时更新既有 `SavedDevice` 的 BLE 元数据，不创建重复记录。
- 配网结果 `ProvisioningOutcomeCard` / `ProvisioningOutcomeContent` 展示成功/失败、完整错误信息、NetConfigResp RetCode 与名称（`GBProtocolNames.netConfigRetCode`）、StatusReport 标记、NetConfigResult StatusCode 与名称，以及 LAN 服务地址/设备 ID；BLE 设备详情与已保存设备详情都会在存在匹配 DID 的结果时展示。

## 6. 发现、手动连接与连接工作台

- 首页 `NavigationStack` 列出：已保存设备（无则展示空状态卡片）、BLE 配网区块（见第 5 节）、mDNS 发现的设备（`_ISp._udp` / `_ISo._udp`，展示地址、端口、解析状态、ModelID；支持开关浏览）。底部展示控制端 DID。
- 发现设备详情 `DiscoveredDeviceDetailView`：解析完成前提示等待；点击连接调用 `store.connectService(service)`（清空已保存设备标记与表单凭据），连接后进入 `InspectorConnectedView`；服务消失时显示不可用占位。
- 手动连接 Sheet `ManualConnectSheet`：主机、UDP 端口、可选 DID（22 位十六进制），校验后调用 `store.connectManual(...)` 并跳转 `.manual` 路由；`ManualConnectionDetailView` 在连接工作台与“当前没有连接”占位间切换。
- 连接工作台 `InspectorConnectedView`：顶部目标头（名称、`endpointText` 地址或 `BLE · identifier`、传输徽标/BLE MTU/MSS、服务类型、DID、状态 / 传输同步 / 会话 ID / 忙碌标签，以及心跳、关闭会话、断开菜单或重连按钮）+ 分段选择器四个标签页：
  - **概览** `ConnectionOverviewView`：状态与传输（UDP 或 BLE identifier/ATT MTU/MSS）、BLE NetConfig 配网卡片、产品信息（明文/加密读取）、配置关联（口令来源/配对码/UnitName/UnitID/证书链开关/关联结果与 PAKE、Attest 详情）、安全会话（LTK/LTK ID/MIC 长度/建立/关闭/心跳与会话详情）。
  - **模型** `ModelBusinessView`：查询模型、读取全部可读属性、模型结果、按服务分组的属性读写 / 方法调用 / 事件摘要、最近调用结果与属性/事件上报。
  - **ACL** `ACLView`：模式 1/2 查询、记录删除确认弹窗、删除结果、ACL 删除通知。
  - **日志** `InspectorLogView`：内嵌日志视图。

## 7. 调试日志与移动端交互

- `InspectorLogView` 复用同一套日志模型：分类 / 级别筛选（移动端使用菜单）、搜索标题 / 详情 / hex / 分类 / 方向 / 操作码名称、最新/最旧排序、计数、复制当前筛选日志到 `UIPasteboard`、通过 `ShareLink` 调用系统分享面板导出文本、清空（带确认弹窗）、长按条目复制单条日志、超长 hex 折叠/展开。
- 日志视图可内嵌在“日志”标签页，也可由首页右上角终端按钮以 `LogSheetView`（NavigationStack + “关闭”）打开，未连接时同样可用。
- 移动端主题 `Theme.swift` 使用 UIKit 语义色（`systemGroupedBackground` / `secondarySystemGroupedBackground`）适配深色模式；`LabeledRow` 窄屏换行显示长 hex 标识；`FormRow` 为垂直标签 + 控件；`FlowLayout` 让状态 / 能力 / 会话徽标自动换行；`Pasteboard` 封装 `UIPasteboard`。
- 三语本地化：`AppLanguage`（enUS / zhCN / zhTW）持久化到 `UserDefaults`（`io.openxiot.gb.iphone.inspector.language`），`AppSettings.shared` 启动时按系统语言推断；根视图 `.id(settings.language)` 触发重建以刷新全部 `L(...)` 字符串。所有新增界面文本均提供三语；核心错误信息保持英文 `LocalizedError` 描述。

## 8. 测试与验证

- 二维码编解码单测在核心库 `Tests/GBPairingTests/GBDeviceQRCodeTests.swift`（17 个用例：附录 E.1 表 E.1 二进制布局与 CRC16/IH、base64url 规范编码、E.1.7 11 位口令校验、HTTPS fragment、`m` 厂商扩展、No-OOB 拒绝 E.1、旧版 v1/v2/gb:// 兼容与错误分支等）。
- 控制器回环集成测试在核心库 `Tests/GBInspectorKitTests/GBInspectorClientTests.swift`：不依赖真实网络，通过 `LoopbackLink` 把 `GBInspectorClient` 与真实 `GBDeviceServer` 对接，覆盖完整控制流程与分层日志、事件上报、动态 PIN / No-OOB、手动 DID 校验等。本仓库修改交互/配对逻辑时应在核心库运行 `swift test`。
- BLE 相关测试位于核心库：`Tests/GBPairingTests/GBBLEAdvertisementTests.swift`（广播编解码与错误输入）、`Tests/GBStackTests/GBNetConfigTests.swift`（NetConfig TLV/响应/结果与 MSS）、`Tests/GBInspectorKitTests/GBInspectorBLEProvisioningTests.swift`（BLE 连接关联、4 字节 MIC、NetConfig StatusReport=1/0、失败与超时、ATT MTU 更新、断开清理）。
- 本仓库验证命令：
  ```bash
  xcodegen generate
  xcodebuild -project GBDeviceInspector.xcodeproj -scheme GBDeviceInspector \
    -configuration Debug -destination 'generic/platform=iOS Simulator' build
  ```
  可在 iPhone 模拟器安装启动检查首页布局、BLE 区块（无蓝牙硬件时提示不支持）与三语显示；配合 Mac 模拟器启动设备并复制二维码内容，在 iOS 模拟器扫码页“粘贴二维码内容”验证添加与一键配对流程。真机需授权相机、本地网络与蓝牙权限（BLE 扫描只在点击开始后触发授权）；BLE 配网需配合支持 BLE 广播/GATT 0xFFF0 及 NetConfig 的设备或模拟实现验证。若核心库 BLE 改动尚未发布到远端，本地验证可临时把 `project.yml` 的 `GBDeviceCore` 改为 `path: ../gb-core-swift` 并重新 `xcodegen generate`，验证后恢复远端依赖再生成。
