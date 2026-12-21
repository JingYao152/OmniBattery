# Spec Delta

## ADDED Requirements

### Requirement: 全栈免重启中英双语引擎与原生 Apple 术语适配
前端共享设计系统 MUST 提供 `@MainActor @Observable` 双语引擎 `OmniL10n` 与 `Sendable` 语言枚举 `AppLanguage`（`system` 跟随系统、`zh-Hans` 简体中文、`en` English），使用统一键名 `"appLanguage"` 同步持久化在 App Group `UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)` 与 `UserDefaults.standard` 中；菜单栏主面板、状态栏置顶控制器、设置页、未知 2.4G 扫描向导、共享组件及三尺寸 `WidgetKit` 小组件 MUST 实时响应语言切换而无需重启应用，其中浅休眠未知读数占位胶囊 MUST 对应渲染 `"已连接接收器 · 浅休眠待唤醒"`（简体中文）与 `"Receiver Connected · Asleep"`（English）。

#### Scenario: 用户在设置页切换界面语言后立即免重启生效
- **WHEN** 用户在 `SettingsView` 通用页将语言选择器从 `"简体中文"` 切换为 `"English"`
- **THEN** `OmniL10n` 同步写入 `"en"` 至 App Group 与 `.standard` `UserDefaults`、调用 `WidgetCenter.shared.reloadAllTimelines()`，且菜单栏弹窗、设置页、置顶状态栏菜单与浅休眠占位胶囊立即切换为英文（`"Receiver Connected · Asleep"`）而无需重启应用

#### Scenario: 语言设为跟随系统时按 macOS 首选语言自动解析
- **WHEN** `AppLanguage` 为 `.system` 且系统 `Locale.preferredLanguages` 首项为 `"en-US"`
- **THEN** `OmniL10nStore.resolvedLanguage` 解析为 `.en`，非中文系统自动展示原生英文界面

### Requirement: 设置页轮询同步、通知偏好与离线更新合规展示
`SettingsView` MUST 在后台轮询周期选择器（`pollIntervalSec`）的 `.onAppear` 与 `.onChange` 回调中实时调用 `store.updatePollInterval(seconds:)`；通用页 MUST 提供界面语言选择器、`@AppStorage("enableLowBatteryAlert")`（默认 `true`）低电量通知开关与 `@AppStorage("enableChargeCompleteAlert")`（默认 `false`）充满电提醒开关；隐私与合规页 MUST 展示许可证 `"MIT + NO CLAUDE (MITNC-1.0)"` 并提供仅通过 `NSWorkspace.shared.open` 跳转 `https://github.com/JingYao152/OmniBattery/releases` 的离线检查更新按钮，严禁引入 `URLSession` 或任何网络请求符号。

#### Scenario: 修改后台轮询周期立即同步至 Dashboard Store
- **WHEN** 用户打开设置页采集通道并将 `pollIntervalSec` 从 `60` 切换为 `120`
- **THEN** `SettingsView` 通过 `.onChange(of: pollIntervalSec)` 立即调用 `store.updatePollInterval(seconds: 120)` 刷新后台轮询调度

#### Scenario: 隐私与合规页展示正确许可证并保持零网络符号
- **WHEN** 编译 Release 版 `OmniBattery.app` 并执行 `scripts/verify-all.sh` 符号审计
- **THEN** 隐私与合规页许可证标签为 `"MIT + NO CLAUDE (MITNC-1.0)"`，检查更新按钮仅通过 `NSWorkspace.shared.open` 唤起浏览器，且主二进制与小组件二进制均保持 `NETWORK_SYMBOLS_COUNT == 0`

### Requirement: 未知 2.4G 扫描向导零伪造数据与可注入驱动契约
`UnknownDeviceScanSheet` MUST 彻底禁止在真实硬件扫描模式下伪造捕获帧数（禁止 `Int.random`）或自动回退插入硬编码样本字节；仅当 `isShowcasePreview == true` 时允许手动载入演示样本供视觉预览；真实模式下 30 秒窗口结束若未捕获到任何候选字节，MUST 诚实展示双语空状态说明；同时 MUST 暴露轻量可注入 `UnknownScanDriver` 接口（包含 `startScan`、`pollScan`、`stopScan`、`bindRule`、`removeRule` 及安全空回退实现）以便无冲突对接真实 Rust FFI 扫描器。

#### Scenario: 真实硬件模式下 30 秒扫描未捕获候选帧时展示诚实空状态
- **WHEN** `UnknownDeviceScanSheet` 以 `isShowcasePreview == false` 运行并使用默认空回退 `UnknownScanDriver` 完成 30 秒扫描
- **THEN** `capturedFrameCount` 始终保持驱动返回的真实计数 `0`，绝不自动填充 `0x1A2C:0x7FFF` 样本卡片，并展示双语空状态提示说明外设未上报电量特征帧或接收器固件不支持 HID 电量上报

#### Scenario: 仅在 Showcase 预览模式下开放演示样本载入入口
- **WHEN** `MenuBarPopoverView` 在 `store.useShowcasePreview == true` 状态下打开 `UnknownDeviceScanSheet`
- **THEN** 向导底部提供手动载入演示样本按钮供 UI 交互预览，而在 `store.useShowcasePreview == false` 时该按钮隐藏
