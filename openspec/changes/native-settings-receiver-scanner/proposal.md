# Change Proposal: `native-settings-receiver-scanner`

## Assigned Parallel Lane
- **Lane**: `native-settings-receiver-scanner`（隶属 `OWNERS.md` **Lane D (`lane-d-apple-hig-experience`)** 视图子泳道，与其他并行泳道保持物理零冲突隔离）。
- **Exclusive Write Scope**:
  - `macos/OmniBatteryApp/Views/UnknownDeviceScanSheet.swift`
  - `macos/OmniBatteryApp/Views/SettingsView.swift`
  - `openspec/changes/native-settings-receiver-scanner/**`
- **Forbidden / Frozen Paths**:
  - 严禁修改 `macos/OmniBatteryApp/Views/MenuBarPopoverView.swift`、`macos/Shared/DesignSystem/AppleBatteryComponents.swift`、`crates/**` 及任何冻结共享契约文件（`omnibattery_core.h`、`UnifiedBatteryModels.swift`、`AppGroupStore.swift`、`Cargo.toml`、`deny.toml`、`macos/project.yml`）。

## Why
1. **旧版扫描弹窗视觉偏离 macOS 原生系统设置语言**：现有 `UnknownDeviceScanSheet` 使用 92pt 蓝色大倒计时圆环、亮绿色“零 TCC”胶囊、40pt 蓝底大图标徽章以及 1/2/3 步骤说明大框，信息密度与视觉风格偏重“独立引导弹窗”，与 macOS 系统设置（如蓝牙“附近设备”）克制、直观的原生分组表单体验不协调。
2. **采集通道设置页缺少内联接收器扫描与规则管理入口**：用户在 `SettingsView` 的「采集通道（Collectors）」页配置 2.4GHz 厂商 HID 轮询时，无法直接在同一 `Form(.grouped)` 表单中就地启动 30 秒扫描、查看真实候选百分比并绑定或移除自定义规则。
3. **原始报文与业务决策层级倒置**：旧版将完整十六进制帧条直接平铺在每张候选卡片上，抢占普通用户“核对百分比 → 一键绑定”的视觉焦点；需要借鉴以人为本的百分比选择体验，将十六进制原始报文默认折叠在按需展开的 `DisclosureGroup` 内。

## What Changes
1. **新增原生分组扫描组件 `ReceiverScannerSettingsSection` (`macos/OmniBatteryApp/Views/UnknownDeviceScanSheet.swift`)**：
   - 面向 macOS `Form(.grouped)` 设计，风格对标系统设置蓝牙“附近设备”，彻底摒弃 92pt 大圆环、亮绿胶囊、40pt 蓝底徽章与 1/2/3 步骤大框。
   - 接受 `(store: BatteryDashboardStore, preferences: DevicePresentationPreferences, l10n: OmniL10n)`，直接复用 `store.startUnknownScan`、`pollUnknownScan`、`stopUnknownScan`、`bindCustomHIDCandidate` 与 `removeCustomHIDRule`，并同步维护 `preferences.boundHIDRules`。
   - **顶部控制行**：标准 `LabeledContent`，左侧简洁标题与副标题提示 30 秒拨动未识别 2.4G 外设电源开关；右侧待机态为 `.controlSize(.small)` `扫描接收器…` / `Scan Receivers…` 按钮，扫描态切换为内联 `ProgressView().controlSize(.small)` + 等宽圆体剩余秒数与帧数（如 `24s · 12 帧`）+ `停止` / `Stop` 按钮；仅在 `store.useShowcasePreview == true` 时提供轻量演示候选入口，真机模式严禁伪造数据。
   - **候选结果行**：原生设置行布局——左侧类别 SF Symbol + 设备名 + 次级等宽小字（`0xVID:0xPID · Report 0x.. · Offset #N`），原始十六进制帧默认折叠于极简 `DisclosureGroup`（`查看原始报文` / `Raw Hex`）；右侧醒目展示等宽圆体候选百分比（如 `75%`）与原生 `绑定` / `Bind` 按钮。
   - **已绑定规则管理**：当 `store.customHIDRules` 或 `preferences.boundHIDRules` 非空时，在同一 Section 下方以去重后的原生行展示已绑定接收器与右侧 `移除` / `Remove` 按钮。
2. **保持跨泳道向后兼容 (`macos/OmniBatteryApp/Views/UnknownDeviceScanSheet.swift`)**：
   - 完整保留 `CandidateBatteryByte`、`UnknownScanPollResult`、`UnknownScanDriver` 与薄封装 `UnknownDeviceScanSheet` 的类型与初始化签名，确保未修改的 `MenuBarPopoverView.swift` 及另一并行泳道在合流前 100% 编译通过，同时将 `UnknownDeviceScanSheet` 同步精简为同样克制的原生 `Form(.grouped)` 薄封装。
3. **嵌入系统设置「采集通道」页 (`macos/OmniBatteryApp/Views/SettingsView.swift`)**：
   - 在 `channelsTab` 底部嵌入 `ReceiverScannerSettingsSection(store: store, preferences: preferences, l10n: l10n)`，并将 `SettingsView` 高度微调至 `510pt`（位于 `490–520pt` 舒适区间），全程支持 `OmniL10n` 中英双语、`Reduce Transparency` / 高对比无障碍与 100% `///` DocC 注释。

## Non-goals
- 不修改 `MenuBarPopoverView.swift`、`AppleBatteryComponents.swift`、`BatteryDashboardStore.swift`、`RustCoreBridge.swift` 或 `crates/**`。
- 不修改 C-FFI 头文件、共享模型 Schema、XcodeGen 工程配置或 `macos/Tests/**`。
- 不引入任何外网网络调用或破坏零输入监控 TCC（`UsagePage >= 0xFF00`）硬边界。
