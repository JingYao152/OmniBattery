# menubar-and-widget-sync Specification

## Purpose
定义无沙盒 `MenuBarExtra` 主程序与沙盒 `WidgetKit` 桌面小组件扩展之间的 App Group 原子快照同步协议、升级残留扩展自愈机制及 `chronod` 刷新节流规则。

## Requirements

### Requirement: App Group 版本化快照原子替换与 `chronod` 功耗节流
主程序向 `group.com.jingyao.omnibattery/snapshot.v1.json` 同步快照时 MUST 采用原子写入，并 MUST 仅在满足以下任一条件时调用 `WidgetCenter.shared.reloadAllTimelines()`：距上次通知刷新已满 `900` 秒（15 分钟）、设备列表数量变化、任一设备充放电或在线状态发生跳变、或任一设备电量变化绝对值 `>= 2%`。

#### Scenario: 微小 1% 电量波动且未满 15 分钟时不唤醒 `chronod`
- **WHEN** 距离上一次小组件刷新仅过去 `120` 秒，设备列表与状态未变，且仅某只鼠标电量从 `85%` 变为 `84%`
- **THEN** `AppGroupStore.shouldReloadWidget` 返回 `false`，快照文件完成原子落盘但不触发 `WidgetCenter` 时间线重载

#### Scenario: 设备充电状态切换时立即触发桌面小组件刷新
- **WHEN** 任一已跟踪设备的 `chargingState` 由 `discharging` 变为 `charging`
- **THEN** `AppGroupStore.shouldReloadWidget` 返回 `true` 并立即通知 `WidgetCenter` 刷新小组件

### Requirement: 启动自动清理残留旧版 Widget 扩展进程（防 `CHSErrorDomain 1050`）
主程序启动完成（`applicationDidFinishLaunching`）时 MUST 检查当前用户会话中是否存在 Bundle Identifier 为 `com.jingyao.omnibattery.widget` 的常驻进程，若存在则主动终止并触发一次时间线刷新，防止应用覆盖更新后 `chronod` 因磁盘 Bundle 版本不匹配拒绝刷新。

#### Scenario: 覆盖安装新版本后启动主程序自动回收旧 Widget 进程
- **WHEN** 应用升级后首次启动且系统中仍驻留旧版 `com.jingyao.omnibattery.widget` 扩展进程
- **THEN** 主程序终止该旧扩展进程并调用 `WidgetCenter.shared.reloadAllTimelines()`，小组件由系统按磁盘新版本重新拉起

### Requirement: 未知读数唤醒跳变触发小组件立即重载与冷启动首帧吸收
`AppGroupStore.shouldReloadWidget` MUST 将 `old.hasKnownReading != dev.hasKnownReading` 纳入立即重载条件，确保浅休眠未知读数占位设备（`hasKnownReading == false`）首次唤醒获得真实电量时即刻刷新桌面 `WidgetKit` 时间线；同时 `BatteryDashboardStore.executeRefreshPass` MUST 在触发 `rustBridge.triggerRefresh(...)` 并等待 `await` 异步采集任务（Mac 电池、蓝牙、BLE、外部耳机）全部完成后再调用 `rustBridge.readSnapshot()`，使冷启动首轮刷新直接吸收 `hid-poller` 首帧结果。

#### Scenario: 浅休眠占位设备唤醒获得真实读数时立即触发 Widget 重载
- **WHEN** 同一设备在两次相邻快照间 `generatedAtUnix` 仅相差 `10` 秒、`chargingState` 与 `presence` 相同、且 `capacityPct` 变化小于 `2%`，但 `hasKnownReading` 从 `false` 变为 `true`
- **THEN** `AppGroupStore.shouldReloadWidget` 返回 `true`，立即触发 `WidgetCenter` 时间线刷新

#### Scenario: 冷启动首轮刷新在异步采集任务完成后读取 Rust 快照以吸收首帧
- **WHEN** `BatteryDashboardStore.executeRefreshPass` 触发 `rustBridge.triggerRefresh` 并并发执行异步采集任务期间，`hid-poller` 完成了首帧设备快照写入
- **THEN** `rustBridge.readSnapshot()` 在异步采集 `await` 之后执行，首轮刷新产出的 `UnifiedSnapshot` 直接包含该 `hid-poller` 首帧设备
