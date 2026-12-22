# apple-ecosystem-collector Specification

## Purpose
定义 Mac 本机电源、iPhone / iPad（USB 与局域网 Wi-Fi Sync）、配对 Apple Watch 及 AirPods / 蓝牙外设的分层采集机制与固件缓存纠偏规则。

## Requirements

### Requirement: Apple Watch 间接采集与 180 秒充电缓存自动过期
系统 MUST 通过 `idevice` 的 `usbmuxd` 与 `companion_proxy` 在配对 iPhone 处于 USB 或局域网 Wi-Fi 在线时采集 Apple Watch 电量，并 MUST 对 `companion_proxy` 返回的充电标志实施 `180` 秒实时续期校验，防止手表取下充电器后充电图标常驻假死。

#### Scenario: Apple Watch 拔掉充电器后缓存充电位超时回落为放电态
- **WHEN** `companion_proxy` 持续返回 `raw_companion_charging = true`，但连续超过 `180` 秒未观察到实时电源充电事件且电量百分比未发生增长
- **THEN** `WatchChargingTracker` 将输出的 `chargingState` 自动降级为 `discharging`

#### Scenario: 充电期间电量增长自动续期充电确认时间戳
- **WHEN** `companion_proxy` 返回 `raw_companion_charging = true` 且手表电量由 `65%` 增长至 `66%`
- **THEN** `WatchChargingTracker` 刷新 `chargingConfirmedAtUnix` 为当前时间戳并保持 `chargingState = charging`

### Requirement: Mac 本机电源兼容性与无内置电池台式机自适应
本机电源采集器 MUST 兼容无内置电池的台式 Mac（如 Mac mini M4）与内置电池的 MacBook：无内置电池且无外接 UPS 时自动折叠本机电源条目；存在内置电池时 MUST 使用 `NominalChargeCapacity / DesignCapacity` 计算真实健康度，不依赖已移除顶层暴露的 `AppleRawMaxCapacity`。

#### Scenario: Mac mini M4 未接 UPS 时不渲染空置内置电池卡片
- **WHEN** 应用运行于无 `AppleSmartBattery` 服务的 Mac mini M4 且 `IOPSCopyPowerSourcesList` 为空
- **THEN** `MacPowerCollector` 返回空数组，菜单栏与小组件仅展示已连接外设与移动设备

### Requirement: 默认零权限蓝牙基线（L0）与按需增强 BLE（L1）分级隔离
应用首次启动 MUST 默认仅启用零 TCC 权限的 L0 蓝牙采集（`IOPowerSources` 与 `system_profiler SPBluetoothDataType -json`），且在 `IsSecureEventInputEnabled()` 激活期间禁止向蓝牙直连 HID++ 接口写入报文；仅当用户在设置中显式开启 L1 增强蓝牙开关后，系统 SHALL 初始化 `CBCentralManager` 订阅 Continuity `0x004C` 广播与 GATT `0x180F` 通知。

#### Scenario: 首次安装启动全流程不弹出系统蓝牙隐私授权框
- **WHEN** 用户首次安装并启动 `OmniBattery`（`enableL1ContinuityBLE == false`）
- **THEN** 应用通过 L0 通道读取已连接的 AirPods 与蓝牙键鼠电量，且不初始化 `CBCentralManager`、不触发 macOS 蓝牙 TCC 弹窗

### Requirement: `usbmuxd` 单设备查询硬超时与防抖触发隔离
`idevice_worker` 在通过 `/var/run/usbmuxd` 枚举并连接每台 iOS / iPadOS 设备时 MUST 施加单设备 `<= 4` 秒异步超时与 `5` 秒手动刷新防抖窗口；当某台无线配对设备已离开当前局域网或尚未完成首次有线信任时，MUST 在超时后静默跳过并保留其余在线设备快照。

#### Scenario: 局域网离线 Wi-Fi iPhone 不阻塞其他在线 Apple 设备电量刷新
- **WHEN** `usbmuxd` 列表中同时存在一台已离开局域网的旧配对 iPhone 与一台当前在线的 iPad
- **THEN** 离线 iPhone 在 `4` 秒超时内静默降级跳过，在线 iPad 的最新电量仍正常写入 `UnifiedSnapshot`

### Requirement: 系统睡眠暂停轮询与唤醒即时重采
`BatteryDashboardStore` MUST 监听 `NSWorkspace` 睡眠与唤醒通知：在 Mac 进入系统睡眠期间暂停周期性采集定时器以保持零无效唤醒开销，并在系统唤醒后自动触发一次全通道刷新。

#### Scenario: Mac 从睡眠唤醒后自动刷新全部在线设备快照
- **WHEN** 系统广播 `NSWorkspace.didWakeNotification`
- **THEN** `BatteryDashboardStore` 在唤醒后自动执行一次 `refreshNow(userInitiated: false)` 并更新共享快照

### Requirement: L0 零权限蓝牙配件电源通道采集与复合键鼠类别纠偏
`SystemBTCollector` 在默认零 TCC 权限的 L0 模式下 SHALL 读取 macOS 配件电源通道（`IOPSCopyPowerSourcesByType` 配件源及 `pmset -g accps` 降级解析）以覆盖不在 `SPBluetoothDataType` 暴露电量字段的第三方 BLE HID-over-GATT 键鼠、手柄与手写笔，并结合 `SPBluetoothDataType` 已连接设备的 `device_address` 与 `device_minorType` 归一化稳定 `bt:` 主键、修正复合 HID 键盘被系统标为 `Mouse` 的类别偏差，同时保留 AirPods 分项电量且监听配件电源变更事件即时刷新。

#### Scenario: 第三方三模键盘切至蓝牙 BLE 连接时零权限读取电量并修正为键盘类别
- **WHEN** `AULA-S99-5.2-1` 通过 BLE 连接至 Mac，`SPBluetoothDataType` 仅列出 `device_address = "DE:8B:59:5B:70:CF"` 与 `device_minorType = "Keyboard"`（无电量字段），而配件电源通道上报 `Current Capacity = 86`、`Transport Type = "Bluetooth LE"`、`Accessory Category = "Mouse"`
- **THEN** `SystemBTCollector` 在不初始化 `CBCentralManager` 的前提下输出 `id = "bt:de:8b:59:5b:70:cf"`、`displayName = "AULA-S99-5.2-1"`、`category = .keyboard`、`transport = .bluetoothLe`、`capacityPct = 86`、`chargingState = .discharging` 的在线快照
