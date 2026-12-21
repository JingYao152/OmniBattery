# Design

## Context
遵循 `ADR-0001` 物理线程隔离模型：`hid-poller` 使用独立 OS 线程，`idevice` 使用 `tokio::runtime::Builder::new_current_thread()` 独立线程，两者将归一化 `UnifiedDeviceSnapshot` 汇入 `OmniBatteryEngine` 内部的无锁/细粒度 `Mutex<UnifiedSnapshot>`。

## Goals / Non-Goals

**Goals:**
- 实现 `ob_engine_trigger_refresh` 的 5 秒防抖唤醒与优雅退出信号（`ob_engine_destroy`）。
- 实现 `usbmuxd` USB 与 Wi-Fi Lockdown 会话读取 iPhone/iPad `AppleSmartBattery` 及配对 Watch 电量。

**Non-Goals:**
- 不发起任何外网 TCP 连接；不在未配对设备上主动弹出系统配对请求。

## Decisions
- 每次 `idevice` 单设备连接与查询均包裹 `tokio::time::timeout(Duration::from_secs(4), ...)`，防止休眠或离开局域网的 Wi-Fi iPhone 阻塞整轮采集。

## Risks / Trade-offs
- iOS 版本升级可能调整 `diagnostics_relay` 字典键名 → 对容量与电压字段做严格范围校验（`0..=100%`），缺失时安全跳过而不产出伪造数值。
