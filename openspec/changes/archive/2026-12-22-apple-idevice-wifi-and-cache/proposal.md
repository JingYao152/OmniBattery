# Proposal: iOS / iPadOS USB-to-Wi-Fi Sync Auto-Enablement & Persistent Sleep-Grace Cache

## Why
在本机 Mac mini M4（`鏡妖的Mac mini`）真机排查中发现两大 Apple 移动设备接入断层：
1. **Xcode / CoreDevice 配对不自动开启 `usbmuxd` Wi-Fi Sync**：本机已配对 `鏡妖的iPhone`（`iPhone14,3`, iOS `18.7.8`）与 `鏡妖的iPad Air`（`iPad13,16`, iPadOS `26.4.2`），但因从未显式置位 Lockdown `com.apple.mobile.wireless_lockdown` 的 `EnableWifiConnections = true`，`/var/run/usbmuxd` `ListDevices` 在拔线后返回 `0` 台设备，导致无线 iPhone / iPad 与配对 Apple Watch 无法自动上线。
2. **iOS 锁屏 Wi-Fi 休眠瞬断引发卡片闪烁消失**：当前 `idevice_worker.rs` 无本地缓存（对比 2.4G `hid-cache.v1.json`），一旦无线 iPhone 锁屏进入 mDNS 浅休眠错过单次 4 秒轮询，`poll_usbmuxd_once` 返回空列表便立刻从主面板与桌面小组件抹除 iPhone、iPad 与 Apple Watch。

## What Changes
- **归属并行泳道（OWNERS.md）**：**Lane B (`lane-b-idevice-live-poller`)** — 严格独占可写范围：`crates/omnibattery-core/src/**` 与 `openspec/changes/apple-idevice-wifi-and-cache/**`。
- 在 `crates/omnibattery-core/src/idevice_cache.rs` 新增版本化原子持久化缓存 `idevice-cache.v1.json`（`.tmp` + `fsync` + `rename`），实现 iOS / iPadOS / watchOS 无线锁屏休眠防闪烁状态机（`<= 1200s` 转为 `PresenceState::Asleep` 且超过 `180s` 自动清除未续期充电位；`1201s..=21600s` 转为 `PresenceState::Offline` + `is_stale: true`；`> 21600s` 自动淘汰）。
- 在 `crates/omnibattery-core/src/idevice_worker.rs` 为通过 USB（`Connection::Usb`）连接且已完成主机信任配对的 iOS / iPadOS 设备读取并在 `autoEnableIosWifiSync` 开启（默认 `true`）时自动置位 `com.apple.mobile.wireless_lockdown` -> `EnableWifiConnections = true`，实现“首次插线 3 秒即永久打通局域网 Wi-Fi 与 Apple Watch 免线电量同步”。
- 复用既有 `ob_engine_unknown_scan_step_json` JSON 动作多路复用通道新增 `"idevice_status"` 与 `"set_idevice_wifi_auto_enable"` 诊断与开关动作，保持 `omnibattery_core.h` 冻结头文件零改动。

## Non-goals
- **严禁越界修改**：不修改 `crates/omnibattery-core/include/omnibattery_core.h`、`Cargo.toml`、`crates/hub-core-fork/**` 或任何 `macos/**` Swift 文件。
- 不发起任何交互式设备信任弹窗（仅对本机已存在 `get_pairing_file()` 配对记录的设备操作），不引入任何外网连接或新增第三方 crate。
