# Technical Design: `lane2-bilingual-ui-and-settings`

## 1. 全栈免重启双语架构 (`OmniL10n.swift`)

### 数据模型与线程安全 / Swift 6 并发隔离
- **`AppLanguage`** (`public enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable`)：
  - 取值 `system` (`"system"`)、`zhHans` (`"zh-Hans"`)、`en` (`"en"`)，与 Lane 1 通知模块约定的共享键名 `"appLanguage"` 完全一致。
  - 纯值类型 `Sendable`，可在任意并发域安全传递。
- **`ResolvedLanguage`** (`public enum ResolvedLanguage: String, Equatable, Codable, Sendable`)：
  - 取值 `zhHans` (`"zh-Hans"`)、`en` (`"en"`)。
  - 当 `AppLanguage == .system` 时，检查 `Locale.preferredLanguages.first` 是否以 `"zh"` 开头（大小写不敏感）；列表为空时回退至 `Locale.current.language.languageCode?.identifier == "zh"`；匹配则解析为 `.zhHans`，否则为 `.en`。
- **`OmniL10nStore`** (`public enum OmniL10nStore: Sendable`)：
  - 无状态跨进程持久化桥，供主程序与沙盒 `OmniBatteryWidgetExtension`（非隔离 `AppIntentTimelineProvider`）同步读写。
  - **读取优先级**：`UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)?.string(forKey: "appLanguage")` → `UserDefaults.standard.string(forKey: "appLanguage")` → `.system`。
  - **写入策略**：同时写入 `UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)` 与 `UserDefaults.standard`；当 `reloadWidgets == true` 且非 Xcode Preview 环境时立即调用 `WidgetCenter.shared.reloadAllTimelines()`。
  - **失败降级**：若无签名开发运行中 App Group suite 不可用，自动降级为 `UserDefaults.standard` 且不抛错不崩溃。
- **`OmniL10n`** (`@MainActor @Observable public final class OmniL10n`)：
  - 单例 `OmniL10n.shared` 驱动全部 SwiftUI 视图免重启即时重绘。
  - 任何视图在 `body` 内读取 `l10n.resolved` 或调用 `l10n.text(zh:en:)` 时，Observation 框架自动建立属性依赖；用户在设置页切换 `l10n.language` 后，菜单栏弹窗、设置页、扫描页在当前运行会话内即时完成双语刷新，并通知 `PinnedMenuBarStatusController.shared.refreshForLanguageChange()` 同步更新 AppKit `NSStatusItem` 的 tooltip、无障碍标签与 `NSMenu`。
- **静态 API 源兼容**：
  - `AppleDesignTokens` 与 `DeviceFilterCategory` 保留全部既有静态属性/方法签名（默认解析 `OmniL10nStore.currentResolvedLanguage()`），并新增带 `language: ResolvedLanguage` 参数的重载，确保 SwiftUI 视图显式传入 `l10n.resolved`（建立响应式依赖）且 `OmniBatteryWidget` 显式传入 `entry.language`（确保时间线确定性渲染）。

## 2. 设置页修复与离线合规设计 (`SettingsView.swift`)

- **轮询周期同步**：
  - `pollIntervalSec` (`@AppStorage("pollIntervalSec") = 60`) 选择器同时挂载 `.onAppear` 与 `.onChange(of: pollIntervalSec)`，直接调用 `store.updatePollInterval(seconds:)`，消除初次加载或切换选项时与后台轮询器的状态脱节。
- **通知偏好键契约**：
  - `@AppStorage("enableLowBatteryAlert") private var enableLowBatteryAlert = true`
  - `@AppStorage("enableChargeCompleteAlert") private var enableChargeCompleteAlert = false`
  - 键名与默认值严格对齐 Lane 1 `BatteryAlertNotifier` 读取约定。
- **零遥测离线更新检查**：
  - 仅调用 `NSWorkspace.shared.open(releasesURL)` 唤起系统默认浏览器访问 `https://github.com/JingYao152/OmniBattery/releases`。
  - 不导入网络框架，不引用 `URLSession`、`CFNetwork` 或 `nw_connection`，确保主程序与小组件 Mach-O 审计数 `NETWORK_SYMBOLS_COUNT == 0`。

## 3. 未知 2.4G 扫描向导去伪与跨泳道注入边界 (`UnknownDeviceScanSheet.swift`)

- **零伪造数据不变量**：
  - 彻底删除 `Int.random(in: 1...3)` 假帧自增、`discoverLiveSnapshotCandidates()` 假帧拼装以及扫描超时/无结果自动注入 `0x1A2C:0x7FFF` 样本的逻辑。
  - 新增 `isShowcasePreview: Bool` 入参（`MenuBarPopoverView` 传入 `store.useShowcasePreview`）：
    - `isShowcasePreview == false`（默认真实硬件模式）：隐藏演示样本按钮；30 秒扫描期间仅展示驱动返回的真实帧数与真实候选字节；若 30 秒结束仍无候选字节，渲染清晰的双语诚实空状态卡片，说明未捕获到电量特征帧或固件不支持 HID 电量上报。
    - `isShowcasePreview == true`（设计预览模式）：允许用户手动点击按钮载入演示样本以检验候选字节卡片与十六进制帧高亮交互，并明确标注为演示样本。
- **跨泳道零冲突协议 (`UnknownScanDriver`)**：
  - `@MainActor struct UnknownScanDriver` 封装五个异步闭包：`startScan`、`pollScan`、`stopScan`、`bindRule`、`removeRule`，以及纯值类型 `UnknownScanPollResult: Equatable, Sendable`。
  - `CandidateBatteryByte` 保留可选 `reportKind`、`readLength`、`usageHex` 字段以完整承载 Lane 1 Rust FFI `BatteryCandidate` 数据。
  - 默认提供 `UnknownScanDriver.unavailableFallback`（安全空回退实现：`capturedFrameCount = 0`、`candidates = []`，不伪造帧、不阻塞主线程），保证 Lane 2 独立编译与运行 100% 通过；合流阶段协调端只需在 `MenuBarPopoverView` 构造 `UnknownScanDriver` 并转发至 `store` 的真 Rust FFI 方法即可完成零冲突对接。
