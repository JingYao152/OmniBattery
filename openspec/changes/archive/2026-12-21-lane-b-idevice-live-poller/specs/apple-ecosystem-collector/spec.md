# Spec Delta

## ADDED Requirements

### Requirement: `usbmuxd` 单设备查询硬超时与防抖触发隔离
`idevice_worker` 在通过 `/var/run/usbmuxd` 枚举并连接每台 iOS / iPadOS 设备时 MUST 施加单设备 `<= 4` 秒异步超时与 `5` 秒手动刷新防抖窗口；当某台无线配对设备已离开当前局域网或尚未完成首次有线信任时，MUST 在超时后静默跳过并保留其余在线设备快照。

#### Scenario: 局域网离线 Wi-Fi iPhone 不阻塞其他在线 Apple 设备电量刷新
- **WHEN** `usbmuxd` 列表中同时存在一台已离开局域网的旧配对 iPhone 与一台当前在线的 iPad
- **THEN** 离线 iPhone 在 `4` 秒超时内静默降级跳过，在线 iPad 的最新电量仍正常写入 `UnifiedSnapshot`
