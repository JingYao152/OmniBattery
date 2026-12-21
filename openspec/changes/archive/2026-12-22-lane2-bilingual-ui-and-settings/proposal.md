# Change Proposal: `lane2-bilingual-ui-and-settings`

## Assigned Parallel Lane
- **Lane**: Concurrent Lane 2 (`lane2-bilingual-ui-and-settings`), aligned with `OWNERS.md` **Lane D (`lane-d-apple-hig-experience`)** UI & DesignSystem boundary.
- **Exclusive Write Scope**:
  - `macos/Shared/DesignSystem/**`
  - `macos/OmniBatteryApp/Views/**`
  - `macos/OmniBatteryApp/OmniBatteryApp.swift`
  - `macos/OmniBatteryWidget/**`
  - `openspec/changes/lane2-bilingual-ui-and-settings/**`
- **Frozen Contracts**: Zero modifications to `Cargo.toml`, `deny.toml`, `crates/omnibattery-core/include/**`, `macos/Shared/UnifiedBatteryModels.swift`, `macos/Shared/AppGroupStore.swift`, or `macos/project.yml`.

## Why
1. **单语硬编码与缺乏实时语言切换**：当前 `OmniBattery` 菜单栏面板、状态栏置顶菜单、设置页、未知设备扫描向导及 `WidgetKit` 小组件全部硬编码简体中文文案，英文 macOS 用户与跨语言场景无法在免重启下切换符合 Apple 原生 macOS Batteries / Control Center 习惯的英文界面。
2. **设置页两处断路与合规文案滞后**：
   - `SettingsView` 中 `pollIntervalSec` 选择器未主动在 `.onAppear` / `.onChange` 调用 `store.updatePollInterval(seconds:)`，导致用户调整轮询周期时存在响应断路；
   - 设置页缺少语言偏好、低电量通知开关（`enableLowBatteryAlert`）、充满电提醒开关（`enableChargeCompleteAlert`）与离线检查 GitHub Releases 更新入口；
   - 隐私与合规页许可证仍显示旧版 `"MIT License"`，与仓内已切换的 `"MIT + NO CLAUDE (MITNC-1.0)"` 不一致。
3. **未知 2.4G 扫描向导存在伪造数据行为**：`UnknownDeviceScanSheet` 在真实硬件扫描循环中通过 `Int.random(in: 1...3)` 伪造已采帧数，并在未捕获到候选字节或超时后自动回退塞入硬编码 `0x1A2C:0x7FFF` 假样本，误导用户认为接收器上报了真实电量；同时缺乏与 Lane 1 真 Rust FFI 扫描器的零冲突注入边界。

## What Changes
1. **全栈免重启中英双语引擎 (`macos/Shared/DesignSystem/OmniL10n.swift`)**：
   - 新增 `AppLanguage`（`system` / `zh-Hans` / `en`）、`ResolvedLanguage`、`OmniL10nStore` 与 `@MainActor @Observable` `OmniL10n`，以键名 `"appLanguage"` 同步持久化到 App Group `UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)` 与 `UserDefaults.standard`，切换语言时即刻调用 `WidgetCenter.shared.reloadAllTimelines()`。
   - 全面接入 `AppleDesignTokens`、`AppleBatteryComponents`、`DevicePresentationPreferences`、`MenuBarPopoverView`、`PinnedMenuBarStatusController`、`OmniBatteryApp`、`SettingsView`、`UnknownDeviceScanSheet` 及 `OmniBatteryWidget`（Small / Medium / Large 全尺寸，含浅休眠占位胶囊 `"已连接接收器 · 浅休眠待唤醒"` / `"Receiver Connected · Asleep"` 及双语友好 `AppIntents` 元数据）。
2. **设置页修复与增强 (`macos/OmniBatteryApp/Views/SettingsView.swift`)**：
   - 在 `pollIntervalSec` 选择器补齐 `.onAppear` 与 `.onChange(of: pollIntervalSec)` 实时调用 `store.updatePollInterval(seconds:)`；
   - 通用页新增界面语言选择器、低电量系统通知（`@AppStorage("enableLowBatteryAlert") = true`）与设备充满电提醒（`@AppStorage("enableChargeCompleteAlert") = false`）开关；
   - 隐私与合规页修正许可证文案为 `"MIT + NO CLAUDE (MITNC-1.0)"`，并新增纯 `NSWorkspace.shared.open` 打开 GitHub Releases 页面的离线检查更新按钮（零网络符号）。
3. **未知 2.4G 扫描向导去伪存真与跨泳道驱动解耦 (`macos/OmniBatteryApp/Views/UnknownDeviceScanSheet.swift`)**：
   - 彻底移除真实扫描模式下的 `Int.random` 假帧计数、伪造实时快照帧合成与硬编码 `0x1A2C:0x7FFF` 自动回退逻辑；
   - 仅在 `isShowcasePreview == true`（由 `MenuBarPopoverView` 传入 `store.useShowcasePreview`）时允许一键载入演示样本；真实硬件模式 30 秒零候选时诚实展示双语空状态说明；
   - 定义轻量 `UnknownScanDriver` 闭包/结构体注入协议（含 `startScan` / `pollScan` / `stopScan` / `bindRule` / `removeRule` 及安全空回退实现），支持合流时直接对接 Lane 1 `BatteryDashboardStore` 真 Rust FFI 扫描器。

## Non-goals
- 不修改 Rust 内核 (`crates/**`)、C-FFI 头文件、Swift 采集器与 `BatteryDashboardStore.swift`（均由并发 Lane 1 独立负责）。
- 不引入任何外网 HTTP 请求库或 `URLSession` 自动检查更新逻辑；检查更新严格通过系统默认浏览器外链打开 GitHub Releases。
- 不修改冻结契约文件与 `macos/Tests/**`。
