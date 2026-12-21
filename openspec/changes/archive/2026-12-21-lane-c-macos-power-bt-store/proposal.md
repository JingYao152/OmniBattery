# Proposal

## Why
Swift 宿主层的 `MacPowerCollector`、`SystemBTCollector`、`ContinuityBLECollector`、`HeadsetCLIBridge` 与 `BatteryDashboardStore` 已完成 Swift 6 并发骨架，需进一步补齐定时后台自动轮询调度、`IORegistry` 妙控外设快读、用户显式开启后的 Apple Continuity `0x004C` 开盖广播解析、外部 `headsetcontrol -o json` 解析及 macOS 系统低电量原生通知（`UNUserNotificationCenter` 按需推送）。

## What Changes
- **所属并行泳道**：`lane-c-macos-power-bt-store`（独占可写范围：`macos/OmniBatteryApp/Collectors/**`、`macos/OmniBatteryApp/Bridge/**`、`macos/OmniBatteryApp/Store/**`）。
- **Non-goals**：不修改 `macos/Shared/**` 冻结数据模型或设计系统组件，不修改 `macos/OmniBatteryApp/Views/**` 及 `crates/**`。
- 完善 `Collectors/` 四大采集器与 `BatteryDashboardStore` 的后台 `Task` 周期调度、系统休眠/唤醒（`NSWorkspace.didWakeNotification`）即时重采与重复设备合并策略。

## Capabilities

### New Capabilities

### Modified Capabilities
- `apple-ecosystem-collector`: 补充系统睡眠唤醒后的自动重采与外部 `headsetcontrol -o json` 标准输出解码场景。

## Impact
- 仅影响 `macos/OmniBatteryApp/{Bridge,Collectors,Store}/**`，与前端视图泳道（Lane D）通过 `@MainActor BatteryDashboardStore` 已有属性无缝衔接。
