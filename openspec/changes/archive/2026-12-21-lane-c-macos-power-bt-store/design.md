# Design

## Context
严格遵循 Swift 6 数据竞争安全（Strict Concurrency）：所有硬件 I/O 采集器均为独立 `actor`，状态汇总中心 `BatteryDashboardStore` 隔离于 `@MainActor`。

## Goals / Non-Goals

**Goals:**
- 在 `BatteryDashboardStore` 中监听 `NSWorkspace.screensDidWakeNotification` / `didWakeNotification` 与可配置定时周期，休眠期间暂停后台轮询以实现近零待机功耗。
- 在 `ContinuityBLECollector` 中仅当 `enableL1ContinuityBLE == true` 时解析 `0x004C` 邻近配对广播载荷；在 `HeadsetCLIBridge` 中实现带 `3` 秒进程超时的 `headsetcontrol -o json` 解码。

**Non-Goals:**
- 不在后台休眠期间维持高频 Timer；不引入任何第三方 Swift Package。

## Decisions
- 采集去重优先级：当同一物理设备同时出现在 `RustCoreBridge`（例如罗技 HID++ 2.4G 精确 1% 读数）与 `SystemBTCollector` 时，以 `id` 规范化主键保留高精度/含电压字段记录。

## Risks / Trade-offs
- 外部子进程 `system_profiler` 或 `headsetcontrol` 偶发挂起 → 统一使用异步任务配进程终止看门狗（`<= 3s`），绝不在 `@MainActor` 同步 `waitUntilExit()`。
