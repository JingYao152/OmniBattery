# Tasks

## 1. 后台双工作线程调度与防抖生命周期

- [x] 1.1 在 `crates/omnibattery-core/src/lib.rs` 实现 `hid-poller` 线程与启停通道，确保 `ob_engine_destroy` 干净通知退出且零内存泄漏。
- [x] 1.2 实现 `ob_engine_trigger_refresh` 的 `5` 秒防抖时间戳门控与单元测试。

## 2. `idevice` 实时采集工作器集成

- [x] 2.1 在 `crates/omnibattery-core/src/idevice_worker.rs`（`idevice-backend` feature 下）接入 `usbmuxd`、`diagnostics_relay` 与 `companion_proxy`，单设备查询包裹 `4` 秒超时并串联 `WatchChargingTracker`。
- [x] 2.2 补齐全部公开与内部模块 Rustdoc 注释，运行 `./scripts/verify-all.sh` 确保 6 道门禁全绿退出码 `0`。
