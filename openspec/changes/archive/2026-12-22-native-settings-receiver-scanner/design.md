# Technical Design: `native-settings-receiver-scanner`

## 1. 架构分层与零冲突写边界

本变更严格限定在 `UnknownDeviceScanSheet.swift` 与 `SettingsView.swift` 两个视图文件内完成：
- **`UnknownDeviceScanSheet.swift`**：
  - 保留既有对外兼容类型与初始化签名：`CandidateBatteryByte`、`UnknownScanPollResult`、`UnknownScanDriver`、`UnknownDeviceScanSheet(preferences:l10n:isShowcasePreview:driver:)`。
  - 新增面向 `Form(.grouped)` 的原生设置分组视图 `ReceiverScannerSettingsSection(store:preferences:l10n:)`。
  - 抽取内部共享的行级渲染组件（控制行、候选结果行与折叠十六进制报文视图、已绑定规则行、诚实空状态行），供 `ReceiverScannerSettingsSection` 与薄封装 `UnknownDeviceScanSheet` 复用，彻底移除旧版 92pt 大圆环、亮绿“零 TCC”胶囊、40pt 蓝底大徽章与 1/2/3 步骤框。
- **`SettingsView.swift`**：
  - 仅在 `channelsTab` 的 `Form` 底部追加 `ReceiverScannerSettingsSection(store: store, preferences: preferences, l10n: l10n)`，并将窗口 `frame` 高度从 `470pt` 微调至 `510pt`。

## 2. Swift 6 并发隔离与扫描生命周期状态机

- **并发域隔离**：
  - `ReceiverScannerSettingsSection`、`UnknownDeviceScanSheet` 及其私有行子视图均遵循 SwiftUI `View`，静态绑定至 `@MainActor`。
  - 十六进制帧解析、类别推断与候选合并去重均为纯值类型 `Sendable` / 无状态函数，无跨线程共享可变状态。
- **实时扫描轮询与防重入**：
  - `startScan()` 取消任何在途 `scanLoopTask`，重置 `capturedFrameCount = 0`、`candidates = []`、`rawCandidatesByID = [:]`、`hasCompletedRealScan = false`、`statusBannerText = nil`，记录 `scanStartDate = Date()` 并调用 `store.startUnknownScan(durationSec: 30)`。
  - 若 `startUnknownScan` 返回 `nil` 或 `status != .scanning`，立即退出扫描态并标记 `hasCompletedRealScan = true`（若包含 `error` 则展示结构化错误提示）。
  - 扫描进行中每 `500ms` 在 `@MainActor` `Task` 内轮询一次 `store.pollUnknownScan()`，刷新真实帧数与候选字节列表；30 秒到期、服务端提前返回非 `.scanning`、用户点击「停止」或触发 `.onDisappear` 时，立即取消轮询任务并调用 `store.stopUnknownScan()`。
  - 顶部倒计时与帧数读数通过轻量 `TimelineView(.periodic(from: .now, by: 0.5))`（仅在 `isScanning == true` 时启用）以 `.monospacedDigit()` + `.rounded` 渲染，避免数值跳动并保持极低空闲 CPU。

## 3. 零伪造数据不变量与 Showcase 预览边界

- 真机模式（`store.useShowcasePreview == false`）：
  - 严格隐藏演示候选加载按钮，永不调用随机数或注入硬编码 `0x1A2C:0x7FFF` 样本；
  - 若 30 秒扫描完成（或手动停止）后 `candidates.isEmpty`，诚实展示双语内联空状态提示，说明已采真实帧数及接收器可能未广播或固件不支持厂商 HID 电量上报。
- 预览模式（`store.useShowcasePreview == true`）：
  - 顶部控制行待机态提供轻量 `加载演示候选` / `Load Demo` 按钮供视觉检查；
  - 当 `store.useShowcasePreview` 由 `true` 切回 `false` 时，`.onChange(of: store.useShowcasePreview)` 自动清除任何 `!isLiveTelemetry` 的演示候选；
  - 绑定演示候选仅写入 `preferences`（不向 Rust `custom-profiles.v1.json` 写入伪造硬件规则），确保真机规则文件保持纯净。

## 4. 候选绑定与双源规则同步及降级策略

- **原始候选直通绑定**：
  - `ReceiverScannerSettingsSection` 维护 `rawCandidatesByID: [String: UnknownScanByteCandidate]` 字典。当用户点击真实候选行的 `绑定` / `Bind` 按钮时，直接调用 `store.bindCustomHIDCandidate(rawCandidate)`（无二次 hex 解析损耗）。
  - 若 Rust 返回 `nil` 或 `status == .error`，展示内联橙色告警并保持 `preferences.boundHIDRules` 不变；成功时同步写入 `preferences.saveBoundHIDRule(candidate.toBoundRule())`，停止当前扫描并触发 `await store.refreshNow(userInitiated: false)`。
- **双源规则去重与移除**：
  - `.onAppear` 主动调用 `store.reloadCustomHIDRules()` 保持 Rust 持久化规则与界面同步。
  - 将 `store.customHIDRules` 与 `preferences.boundHIDRules` 按规范化 `vidPidHex`（大小写不敏感）合并去重展示，优先保留 Rust 规则作为真机权威源并合并 `preferences` 中的确认百分比。
  - 点击 `移除` / `Remove` 时：若存在 Rust 规则则调用 `store.removeCustomHIDRule(ruleID:vendorID:productID:)`，仅当 Rust 移除未报错时同步清理 `preferences` 中匹配的规则条目并刷新快照；若仅为本地 `preferences` 规则（如演示绑定），直接从 `preferences` 移除，避免僵死条目。

## 5. 无障碍与视觉退化（HIG / Reduce Transparency / Increase Contrast）

- 遵循 macOS 原生 `Form(.grouped)` 系统材质与行分割线，零自定义半透明浮夸大卡片。
- 读取 `@Environment(\.accessibilityReduceTransparency)` 与 `@Environment(\.colorSchemeContrast)`：
  - 折叠展开后的原始十六进制报文底板在开启「减少透明度」时自动切换为不透明 `Color(nsColor: .controlBackgroundColor)`；
  - 开启「增加对比度」时为报文底板增加 `1pt` `Color.primary.opacity(0.32)` 边框并提升次级文案与符号对比度。
- 所有控制行、候选行与已绑定规则行提供完整中英双语 `OmniL10n` 文案及 VoiceOver 无障碍描述，公开与内部视图/方法 100% 覆盖 `///` DocC 注释。
