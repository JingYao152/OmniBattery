## ADDED Requirements

### Requirement: 有线充电伴生 PID 单卡折叠与实时遥测优先
当同一无线外设的 2.4GHz USB 接收器与其有线充电 USB PID（显式配对表、模型协议族或同驱动休眠接收器唯一配对）同时在线时，引擎 MUST 将两者折叠为沿用接收器稳定 `id` 的单一 `UnifiedDeviceSnapshot`（`transport = "usb_wired"` 且标记为充电/满电态），优先采用有线端点的实时在线百分比与电压；若同族接收器正处于唤醒放电活跃态，启发式同族配对 MUST 拒绝合并以避免误合并两台独立活跃外设。单独插入的已知有线端点 SHALL 标记为 `transport = "usb_wired"`。

#### Scenario: VGN F1 PRO MAX 插线充电与 2.4G 接收器并存时折叠为单张实时充电卡片
- **WHEN** `0x3554:0xF503` 接收器因鼠标切至有线而处于 `PollOutcome::Asleep`（旧缓存 `20%`、`3603 mV`），同时 `0x3554:0xF506` 有线端点在线上报 `50%`（`charging = true`, `3867 mV`）
- **THEN** 快照仅输出单张 `id = "hid:3554:f503"` 的卡片，其 `capacityPct = 50`、`voltageMv = 3867`、`presence = "online"`、`transport = "usb_wired"`、`chargingState = "charging"`

#### Scenario: 双台独立同品牌鼠标同时活跃在线时拒绝误合并
- **WHEN** `0x3554:0xF503` 接收器正处于唤醒活跃放电态（`Online`, `82%`, `charging = false`），同时另一台未建立显式 1:1 绑定的同驱动有线鼠标在线充电（`Online`, `45%`, `charging = true`）
- **THEN** 引擎保留两张独立设备卡片而不发生跨设备误合并

### Requirement: 有线充电回写接收器缓存与拔线电量连续性
当已配对的有线充电端点返回有效在线读数（`PollOutcome::Online`）且配对 2.4GHz 接收器同时在线时，轮询周期 SHALL 将最新电量百分比与电压同步更新至配对接收器的内存与 `hid-cache.v1.json` 持久化缓存（落盘充电标志归一化为非充电态），确保拔除充电线后在无线外设尚未唤醒前仍连续展示最新电量而不回跳至插线前旧读数。

#### Scenario: 拔除有线充电线后浅休眠接收器延续最新充入电量
- **WHEN** `0x3554:0xF506` 有线充电至 `50%`（`3867 mV`）后被拔除，且 `0x3554:0xF503` 接收器上的无线鼠标尚未移动仍处于 `PollOutcome::Asleep`
- **THEN** 快照输出 `id = "hid:3554:f503"`、`capacityPct = 50`、`voltageMv = 3867`、`transport = "usb_2_4g"`、`chargingState = "discharging"`、`presence = "asleep"`，不回退到插线前的 `20%`
