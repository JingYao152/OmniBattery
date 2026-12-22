## ADDED Requirements

### Requirement: L0 零权限蓝牙配件电源通道采集与复合键鼠类别纠偏
`SystemBTCollector` 在默认零 TCC 权限的 L0 模式下 SHALL 读取 macOS 配件电源通道（`IOPSCopyPowerSourcesByType` 配件源及 `pmset -g accps` 降级解析）以覆盖不在 `SPBluetoothDataType` 暴露电量字段的第三方 BLE HID-over-GATT 键鼠、手柄与手写笔，并结合 `SPBluetoothDataType` 已连接设备的 `device_address` 与 `device_minorType` 归一化稳定 `bt:` 主键、修正复合 HID 键盘被系统标为 `Mouse` 的类别偏差，同时保留 AirPods 分项电量且监听配件电源变更事件即时刷新。

#### Scenario: 第三方三模键盘切至蓝牙 BLE 连接时零权限读取电量并修正为键盘类别
- **WHEN** `AULA-S99-5.2-1` 通过 BLE 连接至 Mac，`SPBluetoothDataType` 仅列出 `device_address = "DE:8B:59:5B:70:CF"` 与 `device_minorType = "Keyboard"`（无电量字段），而配件电源通道上报 `Current Capacity = 86`、`Transport Type = "Bluetooth LE"`、`Accessory Category = "Mouse"`
- **THEN** `SystemBTCollector` 在不初始化 `CBCentralManager` 的前提下输出 `id = "bt:de:8b:59:5b:70:cf"`、`displayName = "AULA-S99-5.2-1"`、`category = .keyboard`、`transport = .bluetoothLe`、`capacityPct = 86`、`chargingState = .discharging` 的在线快照
