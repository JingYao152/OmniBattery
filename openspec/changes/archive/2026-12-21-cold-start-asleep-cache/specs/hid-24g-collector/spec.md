# Spec Delta

## ADDED Requirements

### Requirement: 2.4G HID 唤醒电量原子落盘与引擎冷启动预热恢复
当 `EngineConfigPayload` 配置了非空 `cachePath`（如 App Group 容器内的 `hid-cache.v1.json`）时，采集引擎 SHALL 在收到有效唤醒电量读数（`PollOutcome::Online(reading)`）后，通过同目录临时文件写入并执行 `std::fs::rename` 原子持久化最近一次读数（含 `version: 1`、稳定设备键、`vendor_id`、`product_id`、`product_name`、`driver_id`、`updated_at_ms`）；为避免高频无效磁盘 I/O，写盘操作 SHALL 仅在读数内容发生变化或超过节流间隔时触发。引擎冷启动初始化时 SHALL 自动加载该缓存文件预热内存缓存；若缓存文件不存在、版本不匹配或 JSON 损坏，引擎 SHALL 静默降级为空缓存且不得 panic 或阻塞轮询。

#### Scenario: 唤醒读数原子落盘后重启引擎恢复历史电量
- **WHEN** `0x3554:0xF503` 无线鼠标在唤醒态产生 `84%`（`4030 mV`）读数并原子写入 `hid-cache.v1.json`，随后引擎销毁并冷启动重启且鼠标已进入浅休眠（`PollOutcome::Asleep`）
- **THEN** 新引擎从 `hid-cache.v1.json` 预热恢复 `84%`（`4030 mV`）历史读数，输出 `presence = "asleep"` 且 `hasKnownReading = true` 的设备快照

#### Scenario: 缓存文件损坏或缺失时静默降级启动
- **WHEN** `cachePath` 指向不存在的文件或内容为截断非法 JSON 的损坏文件
- **THEN** 引擎冷启动初始化正常完成，静默降级为空缓存且不发生 panic，后续新读数仍可正常原子覆盖写回有效 JSON

### Requirement: 已知 2.4G 接收器冷启动浅休眠占位快照输出
当已知 2.4G USB 接收器在线且无线外设处于浅休眠（`is_online == true && is_asleep == true`），同时内存与本地持久化缓存中均无历史有效读数（`last_reading == None`）时，采集器 SHALL 不再静默丢弃该设备，而 SHALL 输出一张带有 `hasKnownReading = false` 的冷启动浅休眠占位 `UnifiedDeviceSnapshot`（`capacityPct = 0`、`voltageMv = null`、`chargingState = "unknown"`、`presence = "asleep"`、`isStale = false`），名称优先使用 USB 产品名或驱动标识以确保接收器立即可见。

#### Scenario: 首次冷启动检测到休眠中的 VGN 2.4G 接收器立即输出占位快照
- **WHEN** 全新启动的引擎无历史缓存文件，轮询到已插入的 `0x3554:0xF503` VGN 2.4G 接收器返回 `PollOutcome::Asleep`
- **THEN** `build_hid_snapshots_from_cache` 输出该设备的占位 `UnifiedDeviceSnapshot`，包含 `presence = "asleep"`、`hasKnownReading = false`、`capacityPct = 0`、`chargingState = "unknown"` 与非空接收器产品名称
