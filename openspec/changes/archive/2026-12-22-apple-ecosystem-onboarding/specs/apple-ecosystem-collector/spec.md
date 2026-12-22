# Spec Delta

## ADDED Requirements

### Requirement: 零权限本机已配对 Apple 生态设备发现与四态接入对账
系统 SHALL 在零 TCC 弹窗与零外网符号前提下，通过 `AppleEcosystemDiscovery` 解析本机 `CoreDevice`（`devicectl` JSON，缺失时静默降级）与 `SPBluetoothDataType`（兼容不换行空格）发现已配对的 iPhone、iPad、Apple Watch、AirPods / Beats、妙控外设与 Apple Pencil，并与活跃 `UnifiedSnapshot` 对账生成实时在线、浅休眠缓存、已配对待首次 USB 激活 Wi-Fi 同步、蓝牙待机四类状态。

#### Scenario: 对账本机已配对但尚未开启 Wi-Fi 同步的 iPhone 与 iPad
- **WHEN** `devicectl` JSON 包含已配对的 `鏡妖的iPhone`（`iPhone14,3`）与 `鏡妖的iPad Air`（`iPad13,16`），而当前活跃 `UnifiedSnapshot` 尚无对应 `idevice:ios:` 记录
- **THEN** `AppleEcosystemDiscovery.reconcileAppleInventory` 输出这两台设备并将其状态标记为 `.needsFirstUSBWiFiActivation`

### Requirement: Apple Pencil 类别防误判与 L0/L1 Apple 音频同族互补折叠
`SystemBTCollector` MUST 在解析 `minorType = "Keyboard"` 之前优先将 `Apple Pencil` / `Stylus` 归类为 `.other`；`BatteryDashboardStore.mergeAndDeduplicate` MUST 同时支持 `.earbuds` 与 `.headset`（AirPods Max / Beats 头戴）的 L0 蓝牙与 L1 `ContinuityBLE` 同族单卡折叠，并在 L0 缺失充电盒电量时继承 L1 的 `parts.case`。

#### Scenario: Apple Pencil 携带 Keyboard 子类时不误判且 AirPods L0/L1 互补合并充电盒电量
- **WHEN** `SPBluetoothDataType` 上报 `Apple Pencil`（`device_minorType = "Keyboard"`）且同时存在 L0 `鏡妖的AirPods Pro`（`left = 93, right = 91, case = nil`）与 L1 `ContinuityBLE` `AirPods Pro (2nd Gen)`（`left = 90, right = 90, case = 70`）
- **THEN** `Apple Pencil` 被归类为 `.other`，且两路 AirPods Pro 折叠为单张保留 `鏡妖的AirPods Pro` 名称与 `L 93% / R 91% / Case 70%` 的卡片
