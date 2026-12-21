# Spec Delta

## ADDED Requirements

### Requirement: 系统睡眠暂停轮询与唤醒即时重采
`BatteryDashboardStore` MUST 监听 `NSWorkspace` 睡眠与唤醒通知：在 Mac 进入系统睡眠期间暂停周期性采集定时器以保持零无效唤醒开销，并在系统唤醒后自动触发一次全通道刷新。

#### Scenario: Mac 从睡眠唤醒后自动刷新全部在线设备快照
- **WHEN** 系统广播 `NSWorkspace.didWakeNotification`
- **THEN** `BatteryDashboardStore` 在唤醒后自动执行一次 `refreshNow(userInitiated: false)` 并更新共享快照
