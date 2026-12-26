# gb-device-inspector-for-iphone

GB 智能家居互联互通（第 1 部分：局域网接入要求）iPhone 控制端 / 设备调试器。通过扫描设备显示的添加设备二维码（或 BLE 发现、mDNS 发现、手动输入地址）添加并连接国标设备，支持 BLE 关联/建会话并通过 NetConfig 为设备配置 Wi-Fi，覆盖传输同步、产品信息、配置关联、安全会话、本地模型查询、业务交互、ACL 管理与详细分层调试日志。

本仓库只包含 iPhone App 与工程配置；协议栈、物模型、二维码格式与控制器协议引擎来自独立的公共库仓库 [gb-core-swift](https://github.com/gb-t-46456/gb-core-swift) 的 `GBDeviceCoreKit` 与 `GBInspectorKit` 两个 product（最低版本 `0.6.0`）。

## 功能概览

- **扫码添加设备**：点击“扫码添加设备”，使用相机扫描 [gb-device-simulator-for-mac](https://github.com/gb-t-46456/gb-device-simulator-for-mac) 设备启动后显示的添加设备二维码。二维码按 GB/T 46456 附录 E.1 编码：`gb=<base64url(表 E.1 载荷)>&m=<v1. 厂商扩展>`，调试端解析并校验表 E.1（版本、能力位、VendorID、BrandID、DescriptionCode、ProductInfoQueryID、E.1.7 静态口令、CRC16/IH）与 `m` 扩展（完整 DID、局域网地址、UDP 端口），确认后保存到本机并默认命名为 `GB Device <DID 后 4 位>`；ModelID、CategoryID、CategoryCode 等元数据在连接后通过明文产品信息自动补全。
  - 二维码格式由核心库 `GBDeviceQRCode` 统一定义与校验（见核心库 `doc/PAIRING_QR.md`），App 端不重复实现解析逻辑。
  - 模拟器环境或相机不可用 / 未授权时，可从模拟器复制二维码内容，再在扫码页使用“粘贴二维码内容”完成添加。
- **BLE 发现与配对**：首页“BLE 配网”区块通过 CoreBluetooth 扫描广播 `0xFFF0` service data 的设备（懒创建 `CBCentralManager`，点击开始扫描时才可能弹蓝牙授权），解析 GB BLE 广播字段（版本、DID、BrandID、CategoryID、DescriptionCode、能力位、ProductInfoQueryID / ExtendData、关联/不可配网状态）。点击设备查看完整广播信息并填写口令来源、配对码、UnitName、UnitID 与证书链选项；通过 GATT 服务 `0xFFF0`（`0xFFF1` 通知、`0xFFF2` 写）完成关联与安全会话（BLE non-IP 帧使用 4 字节 MIC），ATT MTU 自动协商并计算 MSS。
- **BLE Wi-Fi 配网（NetConfig）**：BLE 会话建立后在连接概览页显示配网卡片，填写 SSID、密码及可选 Country / BSSID / Channel / VendorData；发送 `NetConfigReq 0x4F` TLV8 并处理 `NetConfigResp 0x50` 与 `NetConfigResult 0x51`。`StatusReport=1` 时等待设备异步结果（最长 5 分钟）；`StatusReport=0` 时断开 BLE 并通过定向 mDNS（按 DID 匹配）确认设备上线，成功后把已保存设备切换到局域网 UDP 地址；失败/超时按规范删除本机保存的 LTK / LTK_ID。
- **已保存设备**：扫码添加的 UDP 设备与 BLE 设备持久化保存在本机（按 DID 去重；重复扫码或重扫 BLE 广播会刷新地址/元数据与配对码，同时保留已派生的 LTK、本地设备 ID 与已读取的产品元数据）。列表展示设备名称、地址或 BLE 标识、DID 以及当前连接 / BLE / 已保存 LTK 标记，支持一键连接、左滑连接 / 删除与详情页删除确认。
- **一键连接与配对**：连接已保存设备时自动执行：建立 UDP 连接与传输同步 → 明文读取产品信息 → 若已保存有效 LTK（16 字节）则直接建立安全会话；否则（或设备不再识别旧 LTK 时）使用二维码中的配对码执行配置关联并建立安全会话 → 将 LTK / LTK ID 保存回该设备。
- **设备发现**：DNS-SD 浏览 `_ISp._udp`（未关联）与 `_ISo._udp`（已关联），解析主机名、IPv4/IPv6 地址、端口与 TXT（DeviceID / ModelID / Capability / ProductInfoQueryID / HeartbeatPeriod / Version）；支持手动输入 IP、UDP 端口与设备 DID 连接。
- **连接与状态**：传输层同步握手（UDP 或 BLE）、UDP 本地端口或 BLE identifier / ATT MTU / MSS、可靠传输窗口、设备 / 控制端 DID 实时展示；支持心跳、关闭会话、断开连接。
- **产品信息**：明文或加密读取 `ProductInfoRequest (0x0D)`，展示模型 ID、品类编码、心跳周期、存储形式、Feature 与 ProductInfoQueryID。
- **配置关联**：支持 `Static Passcode`、`Product Dynamic PIN`、`Config Dynamic PIN`、`Scan Product QR`、`Scan Config QR`、`NFC`、`No-OOB` 全部口令来源；展示 LTK、LTK ID、UnitID、UTC、salt、迭代次数、PAKE transcript、签名与证书链。
- **安全会话**：用 LTK / LTK ID 建立会话（SessionReq / Rsp / Finish），展示会话 ID、MsgID 计数、MIC 长度（UDP 8 字节 / BLE 4 字节）、UTC 与建立时间，支持手动关闭与心跳。
- **本地模型与业务交互**：加密下载并解析设备本地物模型（CBOR，支持分片），按服务展示属性 / 方法 / 事件；属性读取（支持全部可读属性一键读取）、写入 / 定时写入、方法调用 / 定时调用（嵌套 TLV 输入）、失败项 feedback 解码。
- **异步上报**：实时展示 `PropertyReport (0x60)`、`EventReport (0x61)` 与 `AssocDeleteNotify (0x25)`。
- **ACL 管理**：模式 1（LTK ID 列表）/ 模式 2（完整记录）查询，逐条删除并确认，删除结果与设备通知展示。
- **详细调试日志**：按 `system / mdns / transport / session / association / crypto / productInfo / model / business / acl / ui` 分类，记录 TX/RX 方向、操作码、对端、详情与各层原始十六进制；日志视图支持分类 / 级别筛选、文本搜索、最新/最旧排序、复制、通过系统分享面板导出与清空。
- **界面与语言**：SwiftUI 移动端列表 + 连接后四标签页（概览 / 模型 / ACL / 日志）工作台；支持 English / 简体中文 / 繁體中文实时切换。

## 依赖

- iOS 17+
- Xcode 27+ / Swift 5 语言模式
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)（仅修改 `project.yml` 后重新生成工程时需要）
- 系统框架：Foundation / SwiftUI / UIKit / AVFoundation / CoreBluetooth / CryptoKit / CommonCrypto / dnssd / Network / UniformTypeIdentifiers
- 远程 Swift Package `https://github.com/gb-t-46456/gb-core-swift.git`，最低版本见 `project.yml`（当前 `0.6.0`；BLE 配网需升级到包含 `GBBLEAdvertisement`、NetConfig 与 `GBInspectorClient` BLE API 的核心库版本）：
  - `GBDeviceCoreKit`：协议栈、物模型、设备端服务（含 `GBPairing` / 附录 E.1 `GBDeviceQRCode` / BLE 广播解析与 NetConfig 编解码、`GBCodec` / `GBManualPasscode`）
  - `GBInspectorKit`：控制器协议引擎（状态机、BLE/UDP 传输、DNS-SD 浏览、远端模型解析、日志）

## 目录结构

```
project.yml                          XcodeGen 工程定义（生成 GBDeviceInspector.xcodeproj）
Info.plist                           由 project.yml 生成，勿手改
Sources/                             SwiftUI iOS App：Model/ Views/ Support/
  Model/SavedDevice.swift            UDP / BLE 已保存设备模型与持久化编码
  Model/InspectorStore.swift         主线程状态存储、扫码添加 / BLE 扫描配对与 NetConfig / 一键配对 / 会话与业务操作
  Support/BLEProvisioningManager.swift CoreBluetooth 扫描、GATT 连接、ATT MTU、通知与写队列封装
  Views/QRScanFlowView.swift         相机扫码、解析确认、无效二维码与粘贴回退
  Views/BLEDeviceViews.swift         BLE 设备行/详情、NetConfig 卡片与配网结果卡片
  Views/InspectorRootView.swift      设备列表、BLE 配网区块、发现列表、手动连接 Sheet、日志 Sheet
  Views/SavedDeviceDetailView.swift  已保存设备详情 / 发现设备摘要 / 手动连接详情
  Views/InspectorDetailView.swift    连接后目标头与 概览 / 模型 / ACL / 日志 标签页
  Views/ConnectionOverviewView.swift 状态、BLE NetConfig 配网、产品信息、配置关联、会话卡片
  Views/ModelBusinessView.swift      模型工具栏、服务属性/方法/事件、上报记录
  Views/ACLView.swift                ACL 模式查询、记录删除、删除结果与通知
  Views/InspectorLogView.swift       日志筛选/搜索/复制/分享/清空与日志 Sheet
doc/INSPECTOR.md                     控制器架构、扫码配对流程与调试日志设计
ci_scripts/                          Xcode Cloud 钩子
Makefile                             常用命令
```

## 构建与运行

Xcode 工程（由 `project.yml` 生成）：

```bash
make project             # 修改 project.yml 后重新生成 GBDeviceInspector.xcodeproj
make build               # xcodebuild Debug（generic iOS Simulator）
open GBDeviceInspector.xcodeproj
```

指定模拟器构建：

```bash
xcodebuild -project GBDeviceInspector.xcodeproj -scheme GBDeviceInspector \
  -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
```

真机运行时在 Xcode 中选择开发团队与 iPhone，并允许“相机”“本地网络”权限；使用 BLE 配网时还需允许“蓝牙”权限（首次点击开始 BLE 扫描时系统才请求）。首次运行会自动开始 mDNS 浏览，系统可能弹出本地网络权限确认。

典型调试流程：

1. 在 Mac 上运行 `gb-device-simulator-for-mac`，启动一个模拟设备，设备详情页会显示添加设备二维码（二维码包含当前绑定的 UDP 端口与局域网地址）。
2. 在 iPhone 上打开 GB Device Inspector，点击“扫码添加设备”，扫描模拟器显示的二维码；确认解析出的设备信息与配对凭据后点击“添加并连接”。
3. 调试端自动完成连接、明文读取产品信息、配置关联与安全会话，并在详情页“概览”展示状态与 LTK；可在“模型”页查询模型、读写属性与调用方法，在“ACL”页管理关联记录，在“日志”页查看协议分层日志。
4. 没有相机（例如 iOS 模拟器）时，在 Mac 模拟器点击“复制二维码内容”，再在 iPhone 扫码页点击“粘贴二维码内容”。
5. BLE 配网流程：在首页“BLE 配网”区块点击开始扫描，选择广播 `0xFFF0` service data 的设备；核对广播信息并填写口令来源/配对码（或使用已保存 LTK）后点击连接，完成 BLE 关联与会话建立；在“概览”页的 Wi-Fi 配网卡片填写 SSID、密码（及可选 Country / BSSID / Channel / VendorData）并提交，查看 NetConfigResp / StatusReport / NetConfigResult 与最终结果；`StatusReport=0` 时 App 会断开 BLE 并通过 mDNS 确认设备上线后自动切换为局域网 UDP 连接。
6. 其他方式：在首页“发现的设备”中选择 mDNS 广播的设备连接，或点击右上角键盘图标手动输入主机、UDP 端口与可选 DID。

设计文档见 `doc/INSPECTOR.md`，开发约定见 `AGENTS.md`。
