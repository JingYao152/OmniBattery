# Spec Delta

## ADDED Requirements

### Requirement: 未知读数唤醒跳变触发小组件立即重载与冷启动首帧吸收
`AppGroupStore.shouldReloadWidget` MUST 将 `old.hasKnownReading != dev.hasKnownReading` 纳入立即重载条件，确保浅休眠未知读数占位设备（`hasKnownReading == false`）首次唤醒获得真实电量时即刻刷新桌面 `WidgetKit` 时间线；同时 `BatteryDashboardStore.executeRefreshPass` MUST 在触发 `rustBridge.triggerRefresh(...)` 并等待 `await` 异步采集任务（Mac 电池、蓝牙、BLE、外部耳机）全部完成后再调用 `rustBridge.readSnapshot()`，使冷启动首轮刷新直接吸收 `hid-poller` 首帧结果。

#### Scenario: 浅休眠占位设备唤醒获得真实读数时立即触发 Widget 重载
- **WHEN** 同一设备在两次相邻快照间 `generatedAtUnix` 仅相差 `10` 秒、`chargingState` 与 `presence` 相同、且 `capacityPct` 变化小于 `2%`，但 `hasKnownReading` 从 `false` 变为 `true`
- **THEN** `AppGroupStore.shouldReloadWidget` 返回 `true`，立即触发 `WidgetCenter` 时间线刷新

#### Scenario: 冷启动首轮刷新在异步采集任务完成后读取 Rust 快照以吸收首帧
- **WHEN** `BatteryDashboardStore.executeRefreshPass` 触发 `rustBridge.triggerRefresh` 并并发执行异步采集任务期间，`hid-poller` 完成了首帧设备快照写入
- **THEN** `rustBridge.readSnapshot()` 在异步采集 `await` 之后执行，首轮刷新产出的 `UnifiedSnapshot` 直接包含该 `hid-poller` 首帧设备
