# Change Proposal: `lane1-scan-ffi-and-notifications`

## Why
当前 `OmniBattery` 在 2.4GHz 未知接收器扫描、后台轮询周期热同步与原生系统告警通知链路存在三处真实功能缺口：
1. `ob_engine_unknown_scan_step_json` 仅实现了纯时间倒计时与接收器枚举过滤，尚未在单线程 `hid-poller` 内对 `UsagePage >= 0xFF00` 未识别接收器执行真实的非阻塞帧捕获与 `UnknownDeviceInspector` 候选电量字节提取，也缺少将用户绑定规则原子落盘至 `custom-profiles.v1.json` 并由 `Generic` 驱动常规轮询回灌的闭环。
2. `BatteryDashboardStore.updatePollInterval(seconds:)` 仅更新了 Swift 侧轮询协程周期，未下发至 Rust `hid-poller` 与 `idevice-worker` 后台线程，导致设置页调整轮询周期无法联动底层采集节奏。
3. 缺少基于 `UNUserNotificationCenter` 的原生 macOS 迟滞防抖低电量与充满通知引擎，且 `macos/Tests/OmniBatteryBehaviorTests.swift` 尚未自动接入 `scripts/verify-all.sh` 预提交门禁。

## What Changes
1. **真 30s 未知接收器帧捕获与 `Generic` 自定义规则持久化回灌（`crates/omnibattery-core/src/`）**：
   - 在 `EngineConfigPayload` 新增向后兼容可选字段 `customProfilesPath`（`Option<String>`）。
   - 新增 `custom_profiles.rs` 管理 `custom-profiles.v1.json`（`.tmp` + `fsync` + `rename` 原子落盘，损坏或版本不匹配静默降级，强制校验 `UsagePage >= 0xFF00`）。
   - 在不改动 `include/omnibattery_core.h` 函数签名的前提下，扩展 `ob_engine_unknown_scan_step_json` JSON 协议：
     - `"start"` / `"poll"` / `"stop"` / `"reset"`：驱动 `hid-poller` 以非阻塞短时间片捕获未知接收器 `>= 0xFF00` 帧并通过 `UnknownDeviceInspector` 提取 `byteCandidates` 与真实 `capturedFrames`。
     - `"bind_rule"` / `"remove_rule"` / `"list_rules"`：原子持久化与管理 `(vendor_id, product_id, device_label, Profile)`，在 `hid-poller` 常规轮询未命中 37 个内置驱动时自动走 `hub_core_fork::drivers::generic::Generic` 读取电量（`source_driver = "hub_core::generic"`）并共享 `hid-cache.v1.json` 缓存。
     - `"set_poll_interval"`（携带 `intervalSec`）：动态调整 `hid-poller` 与 `idevice-worker` 轮询周期并立即唤醒一次。
2. **Swift 6 桥接与 Store 接口封装（`macos/OmniBatteryApp/{Bridge,Store}/`）**：
   - 在 `RustCoreBridge.swift` 默认注入 `AppGroupStore.containerURL()/custom-profiles.v1.json`，暴露类型安全的扫描步进、规则绑定/删除/列举及轮询周期更新方法。
   - 在 `BatteryDashboardStore.swift` 暴露 `@MainActor` 扫描与规则接口，并在 `updatePollInterval(seconds:)` 中同步下发至 `RustCoreBridge`，同时在 `commit(next:)` 自动触发通知评估。
3. **原生 macOS 迟滞防抖通知引擎（`macos/OmniBatteryApp/Notifications/BatteryAlertNotifier.swift`）**：
   - 抽离 `NotificationPosting` 协议供离线单元测试注入；生产实现严格校验有效 `.app` Bundle（`Bundle.main.bundleIdentifier != nil`）再调用 `UNUserNotificationCenter.current()`，防止无 Bundle CLI 环境下崩溃。
   - 实现低电量迟滞状态机（跨入 `<= threshold` 提示 1 次、跌至 `<= 10%` 紧急档再提示 1 次，仅在进入 `.charging`/`.full` 或电量回升至 `>= min(100, threshold + 5)` 时重置）、可选充满提醒（`enableChargeCompleteAlert`，默认关闭）、严格豁免规则（`!hasKnownReading` / `.offline` / `isStale` / 已隐藏设备）及共享 `UserDefaults` `"appLanguage"`（`system`/`zh-Hans`/`en`）中英双语文案自适配。
4. **Swift 6 自动化单测接入预提交门禁（`macos/Tests/`、`scripts/verify-all.sh`）**：
   - 扩充 `OmniBatteryBehaviorTests.swift` 覆盖通知迟滞防抖、浅休眠/离线/过期/隐藏豁免、中英双语切换、轮询周期动态同步以及自定义 HID 规则 FFI 绑定/删除往返。
   - 在 `scripts/verify-all.sh` 新增 Swift 6 行为测试编译与执行门禁步骤。

## Non-goals & Parallel Lane Assignment
- **Assigned Parallel Lane**: 并发泳道 1 (`lane1-scan-ffi-and-notifications`)，独占可写目录严格限定为 `crates/omnibattery-core/src/**`、`macos/OmniBatteryApp/{Bridge,Collectors,Store,Notifications}/**`、`macos/Tests/**`、`scripts/verify-all.sh` 与 `openspec/changes/lane1-scan-ffi-and-notifications/**`。
- **Non-goals**: 不修改任何冻结共享契约文件（`Cargo.toml`、`deny.toml`、`include/omnibattery_core.h`、`UnifiedBatteryModels.swift`、`AppGroupStore.swift`、`project.yml`）；不触碰 `crates/hub-core-fork/**` 及 Lane 2 独占的 UI/DesignSystem/Widget 文件（`Views/**`、`OmniBatteryApp.swift`、`Shared/DesignSystem/**`、`OmniBatteryWidget/**`）。

## Impact
- **零 TCC / 零遥测 / 零新外部依赖**：持续强制 `UsagePage >= 0xFF00` 边界、零外网网络符号（`NETWORK_SYMBOLS_COUNT=0`）、零第三方 `.dylib`。
- **向后兼容**：`EngineConfigPayload`、`UnknownScanResponse` 与 `RustCoreBridge.init` 均保持向后兼容默认值，不破坏现有调用方与持久化 JSON。
