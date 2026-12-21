# Proposal

## Why
`crates/omnibattery-core` 当前已具备线程安全 C-FFI 骨架与 `WatchChargingTracker` 180 秒充电过期机，需进一步拉起后台 `hid-poller` 线程与单线程 Tokio `idevice` 工作器（连接 `/var/run/usbmuxd` 采集 USB/Wi-Fi iPhone、iPad 与配对 Apple Watch），将实时硬件快照填充至 `ob_engine_read_snapshot_json`。

## What Changes
- **所属并行泳道**：`lane-b-idevice-live-poller`（独占可写范围：`crates/omnibattery-core/src/**`）。
- **Non-goals**：不修改冻结头文件 `crates/omnibattery-core/include/omnibattery_core.h`，不触碰 `crates/hub-core-fork/**` 或 `macos/**`。
- 在 `crates/omnibattery-core/src/` 中实现后台定时/按需唤醒通道（`mpsc` / `Notify`）、`usbmuxd` 设备枚举、`diagnostics_relay` GasGauge 读取与 `companion_proxy` Apple Watch 电量聚合。

## Capabilities

### New Capabilities

### Modified Capabilities
- `apple-ecosystem-collector`: 明确 `usbmuxd` 离线或未信任 iOS 设备时的非阻塞静默跳过与防抖刷新契约。

## Impact
- 仅修改 `crates/omnibattery-core/src/**`，对外 C-FFI 签名保持 100% 冻结不变。
