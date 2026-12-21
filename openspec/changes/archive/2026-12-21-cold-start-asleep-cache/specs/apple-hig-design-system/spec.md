# Spec Delta

## ADDED Requirements

### Requirement: 冷启动浅休眠未知读数占位卡展示与低电量误报豁免
当 `UnifiedDeviceSnapshot.hasKnownReading == false`（如首次冷启动接入尚无历史缓存的浅休眠 2.4G 接收器）时，Apple HIG 前端、菜单栏状态项与 `WidgetKit` 小组件 SHALL 严格豁免该设备的所有低电量告警、紧急排序与红/橙警告着色（绝不因占位 `capacityPct == 0` 触发 `lowBatteryCount`、`lowestAlertDevice`、`DeviceFilterCategory.lowBattery` 或 `systemRed` 警示）；电量圆环与水平胶囊进度条 SHALL 渲染零填充的中性 `.secondary.opacity(0.25)` 轨道并配 `moon.zzz.fill` 角标，主读数位置 SHALL 显示 `"—"` 且启用 `.contentTransition(.numericText())` 以在唤醒获得真实百分比时平滑过渡，卡片与大尺寸小组件 SHALL 展示 `"已连接接收器 · 浅休眠待唤醒"` 状态胶囊。

#### Scenario: 浅休眠占位设备不触发低电量红标或菜单栏告警
- **WHEN** 设备列表包含一台 `hasKnownReading = false`、`capacityPct = 0`、`presence = .asleep` 的 2.4G 接收器占位设备且无其他低电量设备
- **THEN** `MenuBarPopoverView.lowBatteryCount` 返回 `0`，菜单栏 `lowestAlertDevice` 为 `nil`，`DeviceFilterCategory.lowBattery` 不匹配该设备，且 `AppleDesignTokens.batteryTint` 返回 `.secondary` 而非 `systemRed`

#### Scenario: 浅休眠占位卡展示中性零填充轨道、短横线读数与待唤醒胶囊
- **WHEN** `AppleGlassDeviceCard`、`AppleBatteryRingGauge` 或 `OmniBatteryWidget` 渲染 `hasKnownReading = false` 且 `presence = .asleep` 的设备快照
- **THEN** 电量圆环与进度条以 `.secondary.opacity(0.25)` 中性轨道零填充渲染并附带 `moon.zzz.fill` 图标，右侧主读数显示 `"—"`，状态微胶囊显示 `"已连接接收器 · 浅休眠待唤醒"`
