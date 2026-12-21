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
