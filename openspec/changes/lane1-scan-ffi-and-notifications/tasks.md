# Implementation Tasks: `lane1-scan-ffi-and-notifications`

## 1. OpenSpec 规格与校验
- [x] 创建 `openspec/changes/lane1-scan-ffi-and-notifications/` 下的 `proposal.md`、`design.md`、`tasks.md` 及 `hid-24g-collector` / `menubar-and-widget-sync` delta specs
- [x] 运行 `openspec validate --all --strict` 确认规格零错误

## 2. Rust 核心：真 30s 未知接收器扫描、Generic 规则持久化与动态轮询
- [x] 新增 `crates/omnibattery-core/src/custom_profiles.rs`：实现 `custom-profiles.v1.json` 原子持久化（`.tmp` + `fsync` + `rename`）、`UsagePage >= 0xFF00` 校验、损坏静默降级及单元测试
- [x] 更新 `crates/omnibattery-core/src/unknown_scan.rs`：扩展 `UnknownScanCommand` 与 `UnknownScanResponse`（新增 `capturedFrames`、`byteCandidates`、`customRules`、`pollIntervalSec` 及 `bind_rule` / `remove_rule` / `list_rules` / `set_poll_interval` 动作解析）
- [x] 更新 `crates/omnibattery-core/src/idevice_worker.rs`：支持无锁动态更新 `idevice-worker` 轮询间隔并立即唤醒
- [x] 更新 `crates/omnibattery-core/src/lib.rs`：在 `EngineConfigPayload` 新增 `customProfilesPath`，在单线程 `hid-poller` 实现非阻塞短时间片帧捕获与 `UnknownDeviceInspector` 候选提取、常规轮询 `Generic` 自定义规则回灌与缓存联动、以及 `ob_engine_unknown_scan_step_json` 新动作路由与单元测试

## 3. Swift 6 桥接、Store 与原生通知引擎
- [x] 更新 `macos/OmniBatteryApp/Bridge/RustCoreBridge.swift`：默认注入 `custom-profiles.v1.json`，封装扫描步进、规则绑定/删除/列举及 `setPollInterval(seconds:)` 类型安全接口
- [x] 新增 `macos/OmniBatteryApp/Notifications/BatteryAlertNotifier.swift`：实现 `NotificationPosting` 协议、无 `.app` Bundle 安全防护、低电量迟滞防抖、可选充满提醒、四类豁免条件及中英双语文案自适配
- [x] 更新 `macos/OmniBatteryApp/Store/BatteryDashboardStore.swift`：暴露 `@MainActor` 扫描与自定义规则方法，`updatePollInterval(seconds:)` 同步下发至 `RustCoreBridge`，`commit(next:)` 接入 `BatteryAlertNotifier`

## 4. Swift 6 自动化单测与预提交门禁
- [x] 扩充 `macos/Tests/OmniBatteryBehaviorTests.swift`：覆盖通知迟滞防抖、浅休眠/离线/过期/隐藏豁免、中英双语切换、轮询周期动态同步及自定义 HID 规则 FFI 绑定/删除往返
- [x] 更新 `scripts/verify-all.sh`：集成 Swift 6 行为测试套件编译与执行门禁

## 5. 全量验证与独立只读自审
- [x] 在 Worktree 内执行 `./scripts/verify-all.sh` 观察全绿退出码 `0`
- [x] 执行独立只读自审，确认写范围零越界、`0 P0/P1`、Rustdoc & Apple DocC 100% 覆盖后提交分支并回帖 `collab_board(kind="done")`
