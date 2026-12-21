# Technical Design: `lane1-scan-ffi-and-notifications`

## 1. 线程安全与并发隔离模型

### Rust 侧（`crates/omnibattery-core/src/`）
- **单线程 HID 句柄封闭（ADR-0001）**：`hub_core_fork::hid::Hid` 与活动中的未知接收器扫描会话（`ActiveScanSession`，持有每个未知设备的 `UnknownDeviceInspector` 及通道轮询状态）完全封闭在专属 `hid-poller` OS 线程内，绝不跨线程传递句柄。
- **非阻塞锁粒度控制**：
  - `EngineSharedState` 中的 `accumulator`、`unknown_scan`、`observed_vendor_devices`、`custom_profiles` 均为短临界区 `Mutex`，仅在微秒级内存快照克隆/状态更新时持有。
  - `hid-poller` 在 30 秒扫描窗口内采用短时间片（每轮总计 `<= 100ms`）循环读取未知接收器 `UsagePage >= 0xFF00` 的 Input / Feature Report，每次切片结束后检查 `mpsc::Receiver::try_recv()`（保证 `stop`/`reset`/`shutdown` 在 `<= 100ms` 内响应），并将最新的 `capturedFrames` 与 `Vec<ScanByteCandidate>` 同步写入 `unknown_scan` 状态机；绝不在持有任何 `Mutex` 期间执行阻塞式 HID I/O，确保 `ob_engine_read_snapshot_json` 零阻塞。
- **动态轮询周期同步**：
  - `HidPollerHandle` 新增 `set_poll_interval(Duration)`，通过 `HidCommand::SetPollInterval(Duration)` 唤醒并更新 `hid-poller` 等待超时；
  - `IdeviceWorkerHandle` 使用无锁 `Arc<AtomicU64>` 保存当前轮询秒数（受 `15..=3600` 钳位）并通过 `tokio::sync::Notify::notify_one()` 立即唤醒 `idevice-worker` 生效；
  - `EngineSharedState` 额外维护 `poll_interval_sec: AtomicU64`，确保在 `startWorkers: false` 单元测试模式下亦能确定性校验状态更新。

### Swift 6 侧（`macos/OmniBatteryApp/`）
- `RustCoreBridge`: `@unchecked Sendable`，使用 `NSLock` 仅同步读取 `enginePtr` 并在锁外调用 C-FFI（Rust 端已通过编译期 `Send + Sync` 证明保证并发安全），所有跨边界模型均为值类型 `Sendable`。
- `BatteryDashboardStore`: `@MainActor @Observable`，对外提供同步 `@MainActor` 方法转发扫描/规则操作与动态轮询间隔，避免跨 Actor 数据竞争。
- `BatteryAlertNotifier`: `@MainActor`，通过 `NotificationPosting: Sendable` 协议隔离 `UNUserNotificationCenter` 副作用；在无 `.app` Bundle 进程（如命令行单测进程）中，默认 `UserNotificationPoster` 先检查 `Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"`，不满足时直接静默返回，彻底杜绝 `UNUserNotificationCenter.current()` 触发 ObjC 异常崩溃。

## 2. 原子持久化与失败降级策略

### `custom-profiles.v1.json`（`crates/omnibattery-core/src/custom_profiles.rs`）
- 版本化 JSON 文档（`version: 1`、`rules: [CustomProfileRule]`），每条规则绑定 `(vendorId, productId, deviceLabel, profile, savedAtUnix)` 并使用规范键 `hid:{vid:04x}:{pid:04x}` 去重。
- 写盘复用同目录唯一 `.tmp` 临时文件 + `File::sync_all()` + `std::fs::rename()` 原子替换，避免进程中断留下截断文件或残留 `.tmp`。
- **零 TCC 硬门禁**：无论加载磁盘文件还是处理 `"bind_rule"` 命令，均强制校验 `is_vendor_usage_page(profile.usage_page)`（`>= 0xFF00`），非法页规则在绑定时返回结构化 `status = "error"`、加载时自动过滤。
- **静默降级**：文件不存在、不可读、JSON 损坏或 `version != 1` 时静默降级为空规则表并保留 `path`，后续新绑定可原子覆盖修复。
- **常规轮询回灌**：`hid-poller` 每轮开始时克隆规则表快照；对于 `DriverRegistry::detect` 未命中的设备，若匹配到自定义规则，调用 `registry.poll_device(hid, dev, Some(&rule.profile), ever_read)` 走 `hub_core_fork::drivers::generic::Generic` 读取真实电量（`source_driver = "hub_core::generic"`），并自动复用 `HidCacheStore`（`hid-cache.v1.json`）持久化与冷启动浅休眠恢复能力。

## 3. 通知迟滞状态机与双语文案设计

- **豁免条件**：对任一设备快照，若 `!device.hasKnownReading || device.presence == .offline || device.isStale || isHidden(device.id)`，立即跳过且绝不发送通知；处于 `useShowcasePreview == true` 展示模式时亦跳过系统通知。
- **低电量迟滞状态机**：
  - 读取 `enableLowBatteryAlert`（默认 `true`）与 `lowBatteryThresholdPct`（钳位 `5...50`，默认 `20`），计算紧急档 `10%` 与解锁阈值 `resetThreshold = min(100, threshold + 5)`。
  - 当设备进入 `.charging` / `.full` 或电量 `>= resetThreshold` 时，重置 `notifiedLow = false`、`notifiedCritical = false`。
  - 当 `enableLowBatteryAlert == true` 且非充电/非充满态：
    - 若 `capacityPct <= 10` 且 `!notifiedCritical`：发送 1 次紧急低电量通知，并将 `notifiedCritical = true`、`notifiedLow = true`（防止回弹至 `11%` 再次触发普通低电量通知）。
    - 否则若 `capacityPct <= threshold` 且 `!notifiedLow`：发送 1 次低电量通知，并将 `notifiedLow = true`。
- **可选充满提醒**：
  - 读取 `enableChargeCompleteAlert`（默认 `false`）。仅当设备先前被观测到处于 `.charging` 且 `< 100%`（避免应用冷启动时对已插电满电设备误报），随后首次进入 `.full` 或 `.charging && capacityPct >= 100` 时发送 1 次充满通知；拔电或放电后重置。
- **双语语言解析**：优先读取 App Group 共享 `UserDefaults`（回退应用注入 `defaults`）的 `"appLanguage"`：`"zh-Hans"` 输出简体中文，`"en"` 输出英文，`"system"`（或未设置）根据首选语言列表前缀 `"zh"` 自动切换。

## 4. 预提交 Swift 6 自动化单测集成
- 在 `scripts/verify-all.sh` 构建完 `macos/build/rust-universal/libomnibattery_core.a` 与 Release App 后（删除 `macos/build` 前），使用 `swiftc -swift-version 6` 编译 `macos/Tests/OmniBatteryBehaviorTests.swift` 及所需源码文件并链接 `libomnibattery_core.a` 执行，确保每次预提交确定性验证通知引擎、动态轮询同步与自定义 HID 规则 FFI 往返。
