# Design

## Context
基于 `ADR-0001` 与冻结的 `hub_core_fork::Reading` 模型，在单一 `hid-poller` 线程内串行完成所有 `>= 0xFF00` 厂商 HID 集合的帧收发。

## Goals / Non-Goals

**Goals:**
- 实现 `DriverRegistry` 统一分发特征匹配与轮询回包解析。
- 实现 `UnknownDeviceInspector` 30 秒上电广播帧差分捕获与线性比例尺换算。

**Non-Goals:**
- 不跨线程共享 `hidapi::HidDevice`；不实现 Windows `cfgmgr32` 或串口驱动。

## Decisions
- **句柄代数与挂起驻留**：借鉴上游 `session.js`，每次 `open_path` 递增 `generation` 计数器；若 `read_timeout` 超时返回 `0` 字节则标记句柄仍存在内核读挂起，拔出前复用而不强行跨线程销毁。
- **Compx 双路回退**：对 `0x3554` 键盘优先尝试普通 Interrupt `write`，无响应时自动切换 `platform::report::send_control_output_report`（`2000ms` 超时保护）。

## Risks / Trade-offs
- 与官方驱动（G HUB / Synapse）同时打开同一厂商集合可能出现响应争抢 → 通过注入冲突进程名单暂停对应品牌主动写入并标记提示。
