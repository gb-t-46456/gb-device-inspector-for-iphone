# AGENTS.md

面向后续 AI / 开发者的项目速览。开始工作前请先读本文件与 `doc/INSPECTOR.md`。

## 项目是什么

本仓库是独立的 GB 设备调试器/控制器 iPhone App 工程（`GBDeviceInspector.xcodeproj`）：

- **GB Device Inspector**：局域网国标（GB）控制端 / 调试端，用 SwiftUI 提供扫码添加设备、BLE 发现与 Wi-Fi 配网、已保存设备、mDNS 发现、关联、会话、模型、业务、ACL 操作界面与详细分层调试日志。
- 协议栈、物模型、设备端服务、二维码格式与控制器协议引擎来自外部公共库仓库 `gb-core-swift`（最低 `0.6.0`）：
  - `GBDeviceCoreKit` 聚合导出 `GBCodec`（含 `GBManualPasscode`）/ `GBCrypto` / `GBModel` / `GBTransport` / `GBStack` / `GBPairing`（含附录 E.1 `GBDeviceQRCode`、BLE 广播 `GBBLEAdvertisement`、NetConfig 编解码类型）。
  - `GBInspectorKit` 提供 `GBInspectorClient` 状态机（含 BLE 传输 / NetConfig）、`GBMDNSBrowser`、`GBRemoteModelParser`、`InspectorModels`、`InspectorLog`。
- 设备模拟器位于独立仓库 `gb-device-simulator-for-mac`，设备启动后在详情页生成并显示与本 App 共享的 `GBDeviceQRCode` 添加设备二维码。

## 硬性约束

1. **协议栈必须是纯 Swift**，且由 `gb-core-swift` 提供。不要在本仓库复制一套编码/加密/传输/二维码解析/BLE 广播解析/NetConfig 编码实现，也不要引入 Java 子进程、xiot-core 运行时或第三方 Swift 依赖。允许使用系统框架：Foundation / SwiftUI / UIKit / AVFoundation / CoreBluetooth / CryptoKit / CommonCrypto / dnssd / Network / UniformTypeIdentifiers。
2. **协议/控制器引擎与二维码格式修改属于核心库仓库**。`GBInspectorClient`、`GBMDNSBrowser`、`GBRemoteModelParser`、`InspectorModels`、`InspectorLog`、`GBDeviceQRCode` 在 `gb-core-swift` 中维护，修改后发布新版本，再升级本仓库 `project.yml` 的依赖版本。本仓库只保留 UI、表单状态、已保存设备与展示逻辑；保存/展示二维码字段时使用核心类型，不要手写另一套解析规则。
3. **不要为每个产品手写设备类**。设备模板/产品来自核心库资源 `templates/*.json` 与 `products/*.json`。
4. **规格以 Part 1 Markdown 为准**：`/Users/ouyang/works/gb-t-46456/gb-docs/gb-iot/智能家居互联互通_第1部分_局域网接入要求_12221500_清稿.md`。**不要读取 `gb-iot/doc/` 里的 docx（用户明确要求）；只有用户明确核对原件时才动它**。
5. 语言模式：Swift 5（`swiftLanguageModes` 未设置时为默认，Xcode 工程 `SWIFT_VERSION = 5.0`），iOS 17+；仅支持 iOS（无 `Package.swift`，因为依赖 UIKit / AVFoundation，macOS 上不能 `swift build`）。
6. **Xcode 工程由 `project.yml` 生成，不要手改 `GBDeviceInspector.xcodeproj` / `Info.plist`**；改工程配置后运行 `xcodegen generate`（`make project`）。
7. **核心库代码不得依赖 SwiftUI / UIKit / AppKit**；本仓库也不得出现 AppKit / NSPasteboard / NSSavePanel，复制与导出使用 `UIPasteboard` / `ShareLink` / `Pasteboard` 帮助类型。
8. 界面字符串必须同时提供 English / 简体中文 / 繁體中文 三语（`L("en", "zh-CN", "zh-TW")`）；新增界面文本不要只写英文。
9. 改动实现必须同步文档：`doc/INSPECTOR.md`、本文件、`README.md`（如涉及）。
10. **所有 shell 命令使用绝对路径或先 `cd` 到本仓库目录**，避免 cwd 漂移写错文件。
11. 相机扫码使用 `AVCaptureSession` + `AVCaptureMetadataOutput`（`.qr`）；BLE 使用系统 `CoreBluetooth`（`CBCentralManager` / `CBPeripheral`），不引入第三方蓝牙库。`Info.plist` 由 `project.yml` 生成并包含 `NSCameraUsageDescription`、`NSLocalNetworkUsageDescription`、`NSBluetoothAlwaysUsageDescription` 与 `NSBonjourServices`（`_ISp._udp` / `_ISo._udp`）。扫码流程的确认 / 无效状态留在同一个全屏 Cover 内，避免关闭相机与再次弹 Sheet 的竞态。
12. **BLE 协议细节只在核心库实现**：广播解析/构建用 `GBBLEAdvertisement`，GATT 帧收发与状态机用 `GBInspectorClient` 的 BLE 模式（`connectBLE` / `handleBLEFrame` / `requestNetConfig` / `waitForNetConfigResult`），NetConfig TLV/响应/结果用 `GBNetConfigRequest` / `GBNetConfigResponse` / `GBNetConfigResult`；本仓库 `BLEProvisioningManager` 只负责 CoreBluetooth 扫描、GATT 连接、ATT MTU 读取、写队列与通知转发。BLE 上关联/会话建立后使用 4 字节 non-IP MIC（`GBSessionCodec.nonIPMICLength`），UDP/IP 保持 8 字节。首次扫描才懒创建 `CBCentralManager`，避免 App 启动即弹蓝牙授权。

## 模块速查

```
project.yml                         XcodeGen：target / scheme GBDeviceInspector，iOS 17，依赖远端 GBDeviceCoreKit 与 GBInspectorKit
Sources/
  GBDeviceInspectorApp.swift        @main SwiftUI App，注入 InspectorStore / AppSettings
  Model/SavedDevice.swift           Codable 已保存设备（DID、UDP 地址/端口或 BLE identifier、配对凭据、E.1 格式元数据、能力位、品类、LTK 等）
  Model/InspectorStore.swift        @MainActor ObservableObject：客户端与浏览器回调、串行操作驱动、
                                    保存设备 UserDefaults 持久化、扫码添加、BLE 发现/配对/NetConfig 配网、
                                    一键配对/会话、表单状态
  Support/AppLocalization.swift     三语本地化与语言持久化（io.openxiot.gb.iphone.inspector.language）
  Support/BLEProvisioningManager.swift  CoreBluetooth 封装：懒创建 CBCentralManager、FFF0 服务数据扫描、
                                    GATT 连接 / ATT MTU / 0xFFF1 通知 / 0xFFF2 写队列与超时
  Support/InspectorFormatting.swift 格式化与 GBValue 输入转换、DID/hex 解析
  Support/Theme.swift               UIKit 适配 Palette / 卡片 / LabeledRow / FormRow / FlowLayout / Pasteboard
  Views/QRScanFlowView.swift        全屏扫码：相机权限、二维码扫描、确认页、无效二维码页、粘贴回退
  Views/BLEDeviceViews.swift        BLE 设备行/详情（广播信息、配对表单）、NetConfig 卡片与配网结果卡片
  Views/InspectorRootView.swift     NavigationStack 根列表（已保存设备 + BLE 配网 + 发现设备）、底部扫码栏、手动连接 Sheet、日志 Sheet
  Views/SavedDeviceDetailView.swift 已保存设备详情（UDP/BLE 一键连接/删除）、发现设备摘要、手动连接详情
  Views/InspectorDetailView.swift   连接后目标头与 概览 / 模型 / ACL / 日志 标签页（BLE 传输 / MTU / MSS 标识）
  Views/ConnectionOverviewView.swift  状态、BLE NetConfig 配网、产品信息、配置关联、会话卡片（单列移动布局）
  Views/ModelBusinessView.swift       模型工具栏、服务属性/方法/事件、上报记录
  Views/ACLView.swift                 ACL 模式查询、记录删除、删除结果与通知
  Views/InspectorLogView.swift        日志筛选/搜索/复制/分享/清空与日志 Sheet
doc/INSPECTOR.md                    控制器架构、扫码添加与一键配对流程、UI 与调试日志设计
ci_scripts/ci_post_xcodebuild.sh    Xcode Cloud 钩子（本仓库无 Package.swift，直接退出）
Makefile                             project / check-project / build
```

核心库关键类型（通过 `import GBDeviceCoreKit` / `import GBInspectorKit` 使用）：`GBDeviceQRCode`、`GBPasscodeSource`、`GBDeviceCapability`、`GBBLEAdvertisement`、`GBNetConfigRequest` / `GBNetConfigResponse` / `GBNetConfigResult`、`GBInspectorClient`、`GBInspectorSnapshot`、`GBMDNSBrowser`、`GBRemoteModelParser`、`GBRemoteModel`、`InspectorLogger`、`InspectorLogEntry`、`GBDeviceCoreKit` 导出的协议/物模型类型。

## 二维码格式速查

`GBDeviceQRCode`（核心库 `Sources/GBPairing/GBDeviceQRCode.swift` 与 `GBAppendixE1QRCode.swift`，规范见核心库 `doc/PAIRING_QR.md`）：

```
gb=<base64url(表 E.1 载荷)>&m=<v1. 厂商扩展>
```

- 独立二维码文本或 HTTPS fragment `https://<host>/<path>#gb=...&m=...`，总长 ≤128 ASCII；`gb` 严格 base64url 无 `=` 填充且必须为规范编码。
- 表 E.1 载荷：`[Version(3)|Capability(16)|RFU(5)] + VendorID(3B) + BrandID(1B) + ProductInfoQueryIDLen(1B) + ProductInfoQueryID + DescriptionCode(3B) + OOBPasscode(11 ASCII 数字，满足 E.1.7 校验位) + 可选 [ManuLen(1B)+Manu] + CRC16/IH(2B)`；Version=1、RFU=0、CRC 小端。
- E.1 二维码固定口令来源 `0x03 scanProductQR`，能力位需含 bit 2（扫描产品二维码）与 bit 5（静态口令）；No-OOB 禁止携带 E.1 二维码。
- 厂商扩展 `m=v1.<base64url>`：`vendorDID(8B，DID 后 8 字节) + addressType(1B：1=IPv4 4B，2=hostname/IPv6 UTF-8) + addressLength(1B) + address + port(2B 大端)`；完整 DID = 载荷 `vendorID` + `m` 中 `vendorDID`。格式未识别或缺失 `m` 时 `parse(_:)` 抛出 `missingField("m")`（不提供连接提示）。
- `SavedDevice` 保存解析结果：连接字段 + `formatVersion` / `vendorIDHex` / `brandID` / `descriptionCodeHex` 等 E.1 元数据；`QRScanFlowView` 确认页与详情页展示 QR format / VendorID / BrandID / DescriptionCode。核心库仍兼容解析旧版 `gb://?...` / `gb-t-46456://add?v=1|2`，但 `encodedString()` 始终输出 E.1。
- App 只调用 `GBDeviceQRCode.parse(_:)` / 使用已解析属性，`SavedDevice.init(qr:)` / `update(from:)` 保存解析结果；模拟器通过 `GBDeviceQRCode(configuration:host:port:)` 生成展示，两端共享同一契约。设备名称不编码在二维码中，默认显示 `GB Device <DID 后 4 位>`。

## 协议要点速查（控制器侧）

- 连接流程：`GBUDPTransport` + `GBReliableTransport` 同步握手；`connect(host:port:deviceDIDHex:)` 需要设备 DID（扫码添加时来自二维码，mDNS 来自 TXT，手动连接可选填）。
- 配置关联：`PBKDFParamReq 0x11` → `Resp 0x12` → `Pake1/2/3/Result 0x13-0x16` → `AttestReq/Resp 0x17/0x18`（可请求证书链）→ `ProvisionConfig 0x19` → `ProvisionResult 0x1A`。口令来源必须与设备能力匹配（设备拒绝不支持来源并返回 `0x02 PARAM_INVALID`）。
  - 静态：`GBPasscodeSource.staticPasscode (0x00)`；动态 PIN：`productDynamicPIN (0x01)` / `configDynamicPIN (0x02)`；No-OOB：`0xFF`、空口令、设备能力低 6 位全 0。
  - ProvisionConfig TLV8：`0x00 DID(11)`、`0x01 UTC(4 LE)`、`0x02 UnitID(11)`、`0x03 UnitName(≤16 UTF-8)`；`LTK_ID = SHA256(LTK)` 前 4 字节。
- 会话建立：`SessionReq 0x46` → `SessionRsp 0x47` → `SessionFinish 0x48`（含 UTC）。会话建立后安全帧加密，MsgID 双向计数；设备可在关闭时发送 `SessionClose 0x49`。
- 本地模型：`LocalModelRequest 0x0F`（`JobID u32 LE | Offset u32 LE`），响应 `0x10` 首段带 RetCode / 存储形式 / SHA256 / Segment；分段 `JobID4 | TotalSize4 | Offset4 | SegLen2 | Data`，控制器按 offset 循环拉取至收齐并校验。
- 业务返回码（`retCode`）：`0 SUCCESS`、`1 FAILURE`、`11 PARTIAL_SUCCESS`、`12 VALID_TIME_EXPIRED`、`13 TIMED_VALIDATION_UNSUPPORTED`、`14 TIME_NOT_SYNCHRONIZED`。
- 删除最后一条 ACL 记录：设备在回复/通知后恢复出厂设置（清会话、ACL、默认值、时间同步并重开配置关联窗口），控制器会收到会话关闭 / ACL 删除通知。
- 线程模型：`GBInspectorClient` 为 `@unchecked Sendable`，内部串行队列 `io.openxiot.gb.inspector.client`；UI 层 `InspectorStore` 在 `@MainActor`，所有回调经 `DispatchQueue.main.async` 回到主线程，操作通过 `isBusy` 串行化，`operationGeneration` 丢弃过期结果。
- 已保存设备持久化：`SavedDevice` 数组以 JSON 存入 `UserDefaults`，key 为 `io.openxiot.gb.iphone.devices.v1`；按 DID（大小写不敏感）upsert，保留原有本地 UUID、已保存 LTK 与已读取的产品元数据，DID 变化时清除 LTK。`formatVersion/vendorIDHex/brandID/descriptionCodeHex` 为可选 E.1 元数据字段；`capability/categoryID/categoryCodeHex/modelIDHex/productInfoQueryID` 为可选字段，其中能力位/ProductInfoQueryID 可由 E.1 载荷或 BLE 广播填充，ModelID/CategoryCode 等连接后读取明文产品信息时自动补全。BLE 设备额外保存 `transportKindRaw`（`udp` / `ble`，旧记录缺省按 `udp`）、`bleIdentifier`（CoreBluetooth peripheral UUID）与 `bleName`（本地名）。旧记录缺少新字段时按 `nil` 解码。LTK 属于本机调试用敏感材料，仅保存在 App 沙盒，删除设备会同时移除本地 LTK。
- 一键配对：`pairSavedDevice(id:)` 按 `SavedDevice.isBLE` 分支：
  - UDP/扫码记录：单个操作代内顺序执行连接 → 明文产品信息（并持久化 ModelID/CategoryCode/PIQ 元数据）→ 已保存 LTK 直接建会话（失败回退关联）或使用二维码配对码关联 → 建会话 → 持久化 LTK/LTK ID；UnitName 为空时回退 `GB Inspector`。
  - BLE 记录 / BLE 设备详情：先 `BLEProvisioningManager.connect(identifier:)` 连接 GATT（15s 超时）→ `GBInspectorClient.connectBLE(identifier:attMTU:deviceDIDHex:send:)`（编码帧经 0xFFF2 写队列发出）→ 明文产品信息与持久化 → 同样的已保存 LTK / 关联会话逻辑；关联与会话建立后 BLE 使用 4 字节 MIC。
- 日志：`InspectorLogger` 默认缓冲 20,000 条；每条日志包含 level/category/title/detail/direction/opcode/peer/hex；界面与引擎缓冲同时维护。
- BLE 配网：GATT 服务 `0xFFF0`，`0xFFF1`（Read + Notify，通知返回设备帧），`0xFFF2`（Write Without Response + Write，每次写入一帧完整编码传输帧，Group_Flag=0）。广播为 AD0 Flags `02 01 06` + AD1 Service Data `0x16` UUID `FFF0` LE + Version / DID(11) / BrandID(1) / CategoryID(2) / DescriptionCode(3) / Capability u16 LE / ProductInfoQueryID(4) 或 ExtendData(0..4)；解析与构建使用 `GBBLEAdvertisement`。有效 ATT MTU 取协商值与 23 的最大/最小值，MSS = `max(23, ATT_MTU) - 7`；写帧长不超过 `ATT_MTU - 3`。
- BLE 配网流程：关联（0x11–0x1A）与会话（0x46–0x48）复用同一协议与 8 字节 MIC（SessionFinish 前）；会话建立后 non-IP 帧改用 4 字节 MIC。`NetConfigReq 0x4F` TLV8：`0x01` SSID(1..32 UTF-8 必填)、`0x02` Password(8..64 UTF-8 必填)、`0x03` Country(2 大写 ASCII 可选)、`0x04` BSSID(6B 可选)、`0x05` Channel(u16 LE 可选)、`0x0F` VendorData(可选)；`NetConfigResp 0x50` 固定 2 字节 `[retCode, statusReport]`；`NetConfigResult 0x51` 1 字节 statusCode。
- NetConfig 结果：RetCode 0 成功；11 频段/承载/权限不支持（含 IP 承载）；12 扫描未找到 SSID；13 扫描未知；14 关联不可达；15 关联认证失败；16 关联未知；17 DHCP 超时；18 DHCP 未知。`statusReport=1`：Resp 成功后等待设备经最新活动 non-IP 会话加密上报 `0x51`（最多 300s，响应超时 5s）；失败/结果码非 0/超时 → 配网失败并删除本机保存的 LTK / LTK_ID。`statusReport=0`：控制器断开 BLE、切换局域网，并在 5 分钟内通过定向 mDNS 发现（按 DID 匹配 `_ISo._udp` 优先）确认上线；超时 → 失败并删除 LTK / LTK_ID。NetConfigResp 本身返回非 0 时保留当前 BLE 连接与 LTK，仅提示失败。用户取消配网会递增操作代并断开 BLE、清空结果。
- 更多协议细节与物模型设计以核心库仓库 `gb-core-swift` 的 `AGENTS.md` / `doc/DESIGN.md` / `doc/PAIRING_QR.md` 为准。

## 构建与测试

```bash
make project       # 修改 project.yml 后重新生成 GBDeviceInspector.xcodeproj
make build         # xcodebuild Debug，scheme GBDeviceInspector（generic iOS Simulator）
xcodebuild -project GBDeviceInspector.xcodeproj -scheme GBDeviceInspector \
  -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
```

- 二维码编解码测试位于核心库仓库 `gb-core-swift` 的 `Tests/GBPairingTests/GBDeviceQRCodeTests.swift`（17 个用例，覆盖附录 E.1 表 E.1 / CRC16/IH / base64url / E.1.7 口令 / HTTPS fragment / `m` 扩展 / No-OOB / 旧格式兼容）。
- 控制器回环集成测试位于核心库仓库 `gb-core-swift` 的 `Tests/GBInspectorKitTests/GBInspectorClientTests.swift`，修改控制器交互相关行为时需到核心库运行 `swift test`：
  - `testFullControllerFlowWithLoopbackServer`：完整流程（同步、产品信息、静态关联、会话、模型查询、属性读写、定时写、方法调用、心跳、ACL 查询/删除、日志断言）。
  - `testEventReportDeliveryAndDoorSensorRead`：门窗传感器模板、事件上报、加密产品信息、关闭会话。
  - `testNoOOBAndDynamicPasscodeAssociation`：动态 PIN / No-OOB 关联，以及设备拒绝不匹配口令来源。
  - `testManualDIDConnectValidationAndUnknownOpcodeHandling`：手动 DID 校验与未知操作码处理。
- BLE 广播/NetConfig/控制器 BLE 配网测试位于核心库仓库 `gb-core-swift`：
  - `Tests/GBPairingTests/GBBLEAdvertisementTests.swift`（广播编解码、nibble 版本、能力位、service data 辅助解析、非法输入）。
  - `Tests/GBStackTests/GBNetConfigTests.swift`（NetConfig TLV 编解码、响应/结果编解码、BLE MSS、RetCode）。
  - `Tests/GBInspectorKitTests/GBInspectorBLEProvisioningTests.swift`（BLE 传输关联/会话、4 字节 MIC、加密产品信息、NetConfig StatusReport=1/0、超时与失败、ATT MTU 更新、断开清理）。
- 本仓库通过 `xcodebuild -project GBDeviceInspector.xcodeproj -scheme GBDeviceInspector -configuration Debug -destination 'generic/platform=iOS Simulator' build` 验证 App 编译（BLE API 依赖的核心库改动若尚未发布到远端，本地联调可临时将 `project.yml` 的 `GBDeviceCore` 改为 `path: ../gb-core-swift` 后 `xcodegen generate`，验证后恢复远端 `url` + `from` 并重新生成）；也可在 iOS 模拟器安装启动验证首页布局，并用 Mac 模拟器展示的二维码内容测试“粘贴二维码内容”添加流程；BLE 扫描/配网需在真机授权蓝牙后用 BLE 设备或设备端模拟验证。
- Xcode Cloud workflow 使用 Build 动作；`ci_scripts/ci_post_xcodebuild.sh` 仅退出（本仓库无 `Package.swift`）。
