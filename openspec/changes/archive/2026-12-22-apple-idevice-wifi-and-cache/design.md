# Design: `apple-idevice-wifi-and-cache`

## 1. 严格写边界与线程隔离模型
- **独占写范围**：`crates/omnibattery-core/src/**` 与 `openspec/changes/apple-idevice-wifi-and-cache/**`。零触碰 `omnibattery_core.h`、`Cargo.toml`、`crates/hub-core-fork/**` 及 `macos/**`。
- **单线程 Tokio 运行时隔离**：`idevice-worker` 继续运行于独立 OS 线程内的 `tokio::runtime::Builder::new_current_thread()`。所有 `/var/run/usbmuxd` 连接、Lockdown `com.apple.mobile.wireless_lockdown` 读写、`diagnostics_relay` 与 `companion_proxy` 查询均包裹在单设备 `4` 秒硬超时（`IDEVICE_PER_DEVICE_TIMEOUT_SECS`）内，且全部 `extern "C"` 入口维持 `std::panic::catch_unwind` 保护。
- **Swift 6 并发契约兼容**：Rust 通过既有不透明 `const OmniBatteryEngine*`（编译期 `Send + Sync` 断言）与 UTF-8 JSON 值传递同 Swift 6 `@MainActor` / `Sendable` 桥接层交互，零共享可变裸指针。

## 2. `idevice-cache.v1.json` 原子缓存与无线休眠状态机 (`src/idevice_cache.rs`)
- **向后兼容配置**：在 `EngineConfigPayload`（`src/lib.rs`）新增可选字段：
  - `#[serde(default, rename = "ideviceCachePath")] pub idevice_cache_path: Option<String>`（缺省或为空时仅内存运行，单测零落盘污染）；
  - `#[serde(default, rename = "autoEnableIosWifiSync")] pub auto_enable_ios_wifi_sync: Option<bool>`（缺省默认 `true`）。
- **原子持久化与损坏自愈**：采用同目录唯一临时文件写入 + `sync_all()` + `std::fs::rename` 原子替换；仅在设备读数/状态变化或距上次落盘 `>= 60s` 时写盘；文件缺失、JSON 损坏或 `version != 1` 时静默降级为空缓存。
- **三段式无线锁屏防闪烁分级**（`resolve_cached_idevice_snapshots(live_devices, now_unix)`）：
  1. **本轮在线命中（`0s`）**：输出实时 `PresenceState::Online`、`is_stale: false`，刷新缓存读数与 `last_updated_unix`。
  2. **短时锁屏浅休眠窗口（`1s ..= 1_200s`，20 分钟）**：当已缓存设备在本轮 `usbmuxd` 扫描未出现或连接超时，输出缓存电量并将 `presence` 置为 `PresenceState::Asleep`、`is_stale: false`；若缓存的 `charging_state` 为 `Charging` / `Full` 且距 `charging_confirmed_at_unix`（或 `last_updated_unix`）已超过 `WATCH_CHARGING_EXPIRY_SEC`（`180s`），自动将 `charging_state` 降级为 `Discharging` 防止断联期间充电图标假死。
  3. **长时离线过期窗口（`1_201s ..= 21_600s`，20 分钟至 6 小时）**：输出缓存电量并将 `presence` 置为 `PresenceState::Offline`、`is_stale: true`、`charging_state: Discharging`（若原为充电态）。
  4. **超期自动淘汰（`> 21_600s`，超过 6 小时）**：不再输出到活跃 `UnifiedSnapshot`（直至设备下次通过 USB 或 Wi-Fi 重新上线），避免长期离家设备永久占满面板。

## 3. USB 接入自动激活 Wi-Fi Sync 与 JSON 状态诊断
- **USB 会话内检测与自动置位**：在 `poll_single_usbmuxd_device` 中，当 `matches!(device.connection_type, Connection::Usb)` 且 `lockdown.start_session(&pairing_file)` 成功后：
  1. 调用 `lockdown.get_value(Some("EnableWifiConnections"), Some("com.apple.mobile.wireless_lockdown"))` 读取当前无线同步标志；
  2. 若 `wifi_enabled != Some(true)` 且 `auto_enable_wifi_sync == true`，执行 `lockdown.set_value("EnableWifiConnections", true.into(), Some("com.apple.mobile.wireless_lockdown"))`（失败如设备锁屏密码保护 `PasswordProtected` 时静默记录 `wifi_sync_enable_attempted: true`、`wifi_sync_enabled: false`，绝不影响当前 USB 电量读取）。
- **零头文件变更的 JSON 诊断协议**：在 `src/unknown_scan.rs` / `src/lib.rs` 的 `ob_engine_unknown_scan_step_json` 路由中新增两条动作（未知动作仍安全返回错误 JSON）：
  - `{"action": "idevice_status"}`：返回 `{"status": "ok", "autoEnableIosWifiSync": true, "devices": [{"udid": "...", "displayName": "...", "productType": "iPhone14,3", "category": "phone", "lastTransport": "usb_wired", "wifiSyncEnabled": true, "pairedWatchCount": 1, "lastSeenUnix": 1797930000, "presence": "online"}]}`；
  - `{"action": "set_idevice_wifi_auto_enable", "enabled": false}`：原子更新 `AtomicBool` 开关并立即 `wake_notify.notify_one()` 唤醒 `idevice-worker`，返回最新 `idevice_status` JSON。
