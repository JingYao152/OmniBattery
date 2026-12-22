# Spec Delta

## ADDED Requirements

### Requirement: iOS / iPadOS / watchOS 本地原子缓存与无线锁屏防闪烁状态机
`omnibattery-core` MUST 支持通过 `EngineConfigPayload.ideviceCachePath` 将已验证的 iPhone、iPad 与配对 Apple Watch 电量读数原子持久化至本地 `idevice-cache.v1.json`（临时文件 + `fsync` + `rename`，缺失或损坏时静默降级为空缓存）。当已缓存的 Apple 移动设备因 iOS 锁屏 Wi-Fi 休眠暂时未响应单轮 `usbmuxd` 轮询时，引擎 MUST 在 `<= 1200` 秒宽限期内保留其快照并标记 `presence = asleep`、`isStale = false`（若距上次充电确认超过 `180` 秒则自动将 `chargingState` 降级为 `discharging`），在 `1201..=21600` 秒区间标记 `presence = offline`、`isStale = true`，并在超过 `21600` 秒后自动从活跃快照中淘汰。

#### Scenario: iPhone 无线锁屏休眠错过单次轮询时平滑转为浅休眠而不闪烁消失
- **WHEN** `idevice:ios:00008110-test` 在 `t = 1000` 在线上报 `88%`（`chargingState = discharging`），随后在 `t = 1300` 因锁屏 Wi-Fi 休眠未出现在 `usbmuxd` 返回列表中
- **THEN** 引擎继续输出 `idevice:ios:00008110-test`（`capacityPct = 88`、`lastUpdatedUnix = 1000`、`presence = asleep`、`isStale = false`），且重启引擎加载 `idevice-cache.v1.json` 后保持一致状态；在 `t = 2500`（超过 `1200` 秒）转为 `presence = offline`、`isStale = true`，在 `t = 23000`（超过 `21600` 秒）自动淘汰

### Requirement: USB 有线连接自动激活 `usbmuxd` Wi-Fi 无线同步与零头文件状态查询
当已完成主机信任配对的 iPhone 或 iPad 通过 USB（`Connection::Usb`）接入且 `autoEnableIosWifiSync` 为 `true`（默认开启）时，`idevice_worker` SHALL 在 Lockdown 会话内检查 `com.apple.mobile.wireless_lockdown` 域的 `EnableWifiConnections`，若未开启则自动尝试置为 `true`（被系统锁屏拒绝时静默降级，绝不中断当前电量采集）；同时 `ob_engine_unknown_scan_step_json` SHALL 在零修改 `omnibattery_core.h` 的前提下支持 `"idevice_status"` 与 `"set_idevice_wifi_auto_enable"` JSON 动作以供前端展示配对设备无线同步就绪状态并动态切换自动激活开关。

#### Scenario: 查询与动态切换 iOS Wi-Fi 自动激活开关及诊断清单
- **WHEN** 调用方通过 `ob_engine_unknown_scan_step_json` 依次发送 `{"action":"set_idevice_wifi_auto_enable","enabled":false}` 与 `{"action":"idevice_status"}`
- **THEN** 引擎在不触发 panic 且不修改 C 头文件签名的前提下将 `autoEnableIosWifiSync` 更新为 `false`，并在 `"idevice_status"` JSON 响应中准确返回当前开关状态与已观测 Apple 移动设备的 `wifiSyncEnabled` 诊断列表
