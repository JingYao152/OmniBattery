# Design: `apple-ecosystem-onboarding`

## 1. 严格写边界与 Swift 6 并发隔离
- **独占写范围**：
  - `macos/OmniBatteryApp/Bridge/RustCoreBridge.swift`
  - `macos/OmniBatteryApp/Collectors/AppleEcosystemDiscovery.swift`（新增）
  - `macos/OmniBatteryApp/Collectors/SystemBTCollector.swift`
  - `macos/OmniBatteryApp/Collectors/ContinuityBLECollector.swift`
  - `macos/OmniBatteryApp/Store/BatteryDashboardStore.swift`
  - `macos/OmniBatteryApp/Views/AppleEcosystemSettingsSection.swift`（新增）
  - `macos/OmniBatteryApp/Views/SettingsView.swift`
  - `macos/Tests/OmniBatteryBehaviorTests.swift`
  - `scripts/verify-all.sh`
  - `openspec/changes/apple-ecosystem-onboarding/**`
- **零冲突保证**：与 `apple-idevice-wifi-and-cache`（仅 `crates/omnibattery-core/src/**`）及 `apple-hig-widget-and-sync`（仅 `macos/OmniBatteryWidget/**`、`macos/Shared/DesignSystem/**`、`scripts/{install-local,release,preflight-release}.sh`）文件交集为 `0`。
- **Swift 6 并发模型**：
  - `AppleEcosystemDiscovery` 设计为无共享可变状态的 `public actor`（或纯 `Sendable` 值类型解析器 + `SubprocessRunner` 异步采集方法），全部公开模型（`DiscoveredAppleDevice`、`AppleOnboardingState`、`IDeviceBridgeStatus`）均实现 `Sendable, Equatable, Identifiable`。
  - `BatteryDashboardStore` 保持 `@MainActor @Observable`，向 `AppleEcosystemSettingsSection`（`@MainActor` `View`）暴露 `discoveredAppleDevices`、`isDiscoveringAppleDevices`、`autoEnableIOSWiFiSync` 与 `refreshAppleEcosystemDiscovery()`。

## 2. 零权限本机 Apple 生态配对设备发现 (`AppleEcosystemDiscovery.swift`)
- **双源本地只读探测（总耗时 `<= 2.5s`，零 TCC 弹窗）**：
  1. **`CoreDevice` 配对清单（可选探测）**：当 `/usr/bin/xcrun` 可执行时，通过 `SubprocessRunner.run`（`timeoutSeconds: 2.5`）调用 `/usr/bin/xcrun devicectl list devices --json-output <UUID临时路径>`（`defer` 清理临时文件）；解析 `result.devices[]` 中的 `deviceProperties.name`、`deviceProperties.osVersionNumber`、`hardwareProperties.{udid, productType}` 与 `connectionProperties.pairingState == "paired"`，将 `iPhone14,3` / `iPad13,16` 等型号映射为人类可读机型（如 `iPhone 13 Pro Max`、`iPad Air`）及 `.phone` / `.tablet` 类别。当机器未安装 Xcode Command Line Tools 或命令非零退出时静默返回 `[]`。
  2. **`SPBluetoothDataType` Apple 生态设备提取**：纯函数解析 `SPBluetoothDataType -json` 中的 `device_connected` 与 `device_not_connected`，筛选满足 `device_vendorID == 0x004C` 或名称/子类匹配 Apple 第一方设备（`iPhone`、`iPad`、`Apple Watch`、`AirPods`、`Beats`、`Magic Mouse/Keyboard/Trackpad`、`Apple Pencil`）的条目（注意处理 `Apple\u{00A0}Watch` 中的不换行空格 `\u{00A0}`！）。
- **四态对账归并（`reconcileAppleInventory`）**：将活跃 `UnifiedSnapshot.devices`、Rust `IDeviceBridgeStatus`、`CoreDevice` 配对条目与 `SPBluetoothDataType` 条目按 UDID / 规范化名称去重归并为四类诚实状态：
  - `.activeLive`：已在当前 `UnifiedSnapshot` 在线采集电量（展示实时 `%` 与传输通道如 `USB-C` / `Wi-Fi` / `BLE`）；
  - `.sleepingCached`：在 `UnifiedSnapshot` 处于 `.asleep` 或缓存态（展示缓存 `%` 与最近更新时间）；
  - `.needsFirstUSBWiFiActivation`：本机已配对的 iPhone / iPad / Apple Watch，但当前未出现在 `usbmuxd` 快照中（提示：插一次 USB 数据线并解锁信任即可自动开启局域网 Wi-Fi 与 Watch 免线同步）；
  - `.bluetoothStandby`：本机已配对但当前未连接的 AirPods / Magic 键鼠板 / Apple Pencil（提示：连接蓝牙后自动通过 L0 零权限显示；AirPods 亦可开启 L1 开盖广播）。

## 3. Apple 配件分类纠偏与 L0+L1 同族折叠
- **`Apple Pencil` 防误判**：在 `SystemBTCollector.inferCategory` 中，在检查 `keyboard` / `minorType` 之前优先匹配 `pencil` 或 `stylus`（以及 `vendorID == 0x004C && productID == 0x014C`），固定返回 `.other`，彻底消除 `SPBluetoothDataType` 上报 `device_minorType = "Keyboard"` 引发的键盘图标误判。
- **AirPods Max / Beats 头戴与分体耳机统一折叠**：在 `BatteryDashboardStore.findMatchingIndex` 与 `mergePair` 中，放宽 `macos::ContinuityBLE` 同族匹配至 `.earbuds` 与 `.headset`（覆盖 `airpodspro`、`airpodsmax`、`airpods`、`powerbeats`、`beatsstudio`、`beatssolo`、`beatsfit`、`beats`），当仅存在唯一同族已连接 L0 蓝牙设备时折叠为单张卡片：优先保留 L0 的 `1%` 精确主读数与用户自定义设备名（如 `鏡妖的AirPods Pro`），同时当 L0 `parts?.case == nil` 而 L1 `ContinuityBLE` 携带充电盒电量时自动补齐 `parts.case`！

## 4. `RustCoreBridge` 前向兼容与 `AppleEcosystemSettingsSection` 原生设置 UI
- **`RustCoreBridge`**：在 `EngineInitConfig` 注入 `ideviceCachePath`（`AppGroupStore.containerURL().appendingPathComponent("idevice-cache.v1.json").path`）与 `autoEnableIosWifiSync`（读取 `UserDefaults` `"autoEnableIosWifiSync"`，未设置时默认 `true`）；新增 `queryIDeviceStatus()` 与 `setAutoEnableIOSWiFiSync(_:)` 发送 JSON 动作，若底层 Rust 返回 `"unsupported"` 或错误（如单泳道独立测试阶段）则安全返回默认回退结构，绝不崩溃。
- **`AppleEcosystemSettingsSection`**：嵌入 `SettingsView.channelsTab`（位于轮询周期下方），采用原生 `Form(.grouped)` + `LabeledContent` 结构：
  - 开关行：`USB 插线时自动开启 iPhone / iPad Wi-Fi 无线同步`（默认开启，同步调用 `store.setAutoEnableIOSWiFiSync`）；
  - 控制与配对清单行：右侧提供 `.controlSize(.small)` `重新检测` 按钮（检测态展示内联 `ProgressView().controlSize(.small)`），下方列出已发现的本机 Apple 设备行（SF Symbol + 名称 + 机型/系统版本副标题 + 状态胶囊/实时电量；`store.useShowcasePreview == true` 时展示确定性 Apple 全家桶演示清单），全程支持 `OmniL10n` 双语、`Reduce Transparency` 与 `Increase Contrast`。
