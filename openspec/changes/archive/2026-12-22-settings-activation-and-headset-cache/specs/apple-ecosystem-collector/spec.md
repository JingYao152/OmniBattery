## ADDED Requirements

### Requirement: 配件电源四通道 Darwin 通知、蓝牙 MAC 双索引回填与超时元数据缓存
`MacPowerCollector` MUST 订阅 `powerd` 配件电源四通道通知（`com.apple.system.accpowersources.attach`、`.source`、`.percent`、`.timeremaining`）以即时响应耳机重连与电量变更；`SystemBTCollector` SHALL 按规范化蓝牙 MAC 与无歧义名称建立双索引元数据表并缓存最近一次解析结果，在 `IOPSCopyPowerSourcesByType(4)` 条目名称为空时通过 `Accessory Identifier` MAC 回填真实设备名与类别，并在 `system_profiler` 超时期间复用上次有效蓝牙元数据防止主键或类别抖动。

#### Scenario: 含中文名称蓝牙耳机在 `IOPowerSources` 名称为空时通过 MAC 自动回填耳机卡片
- **WHEN** `EDIFIER W820NB 双金标版`（`CC:14:BC:D0:62:47`，`device_minorType = \"Headset\"`）在 `IOPSCopyPowerSourcesByType(4)` 中上报 `Name = \"\"`、`Accessory Identifier = \"CC:14:BC:D0:62:47\"`、`Current Capacity = 90`
- **THEN** `SystemBTCollector` 通过 MAC 双索引元数据将其还原为 `id = \"bt:cc:14:bc:d0:62:47\"`、`displayName = \"EDIFIER W820NB 双金标版\"`、`category = .headset`、`capacityPct = 90` 的有效快照而不丢弃该耳机

#### Scenario: `system_profiler` 瞬时超时不导致蓝牙外设主键或复合键盘类别回退抖动
- **WHEN** `SystemBTCollector` 前一轮已缓存 `AULA-S99-5.2-1`（`DE:8B:59:5B:70:CF`，`Keyboard`）与 `EDIFIER W820NB 双金标版`（`CC:14:BC:D0:62:47`，`Headset`）的蓝牙清单，而当前轮次 `system_profiler` 发生超时但 `IOPSCopyPowerSourcesByType(4)` 仍正常返回电量
- **THEN** `SystemBTCollector` 复用最近一次有效蓝牙元数据，继续输出稳定的 `bt:de:8b:59:5b:70:cf`（`.keyboard`）与 `bt:cc:14:bc:d0:62:47`（`.headset`）快照

### Requirement: 无线音频与蓝牙外设持久化电量缓存及三态断连保留状态机
系统 SHALL 通过线程安全的 `PeripheralBatteryCacheStore` 在 `AppGroupStore.containerURL()/peripheral-cache.v1.json` 原子持久化蓝牙与外部 2.4G 耳机（`external::headsetcontrol`）的最后已知电量与分耳 `EarbudParts`（最长保留 `72` 小时，超期或已取消系统蓝牙配对的 MAC 设备自动剔除）。当已缓存外设缺席单轮实时电量报文时，系统 MUST 清除历史充电标志并按链路状态分层保留卡片：蓝牙 ACL 仍在连时保持 `.online`（`<= 300` 秒）或转为 `.asleep`（`> 300` 秒）；2.4G 耳机接收器在位待机时转为 `.asleep`；蓝牙真正断连时转为 `.offline`（`> 3600` 秒置 `isStale = true`）并排在在线与浅休眠设备之后。

#### Scenario: 蓝牙双设备多点耳机在连接态短暂丢失 HFP 电量源时不误掉线且保留电量
- **WHEN** `EDIFIER W820NB 双金标版`（`bt:cc:14:bc:d0:62:47`）此前已采集到 `90%` 电量，随后因手机多点抢占 HFP 导致 `IOPowerSources` 暂时缺失该电源条目，但 `SPBluetoothDataType` 的 `device_connected` 仍包含 `CC:14:BC:D0:62:47`
- **THEN** `PeripheralBatteryCacheStore` 保留该耳机的 `90%` 电量卡片（`<= 300` 秒为 `.online`，`> 300` 秒为 `.asleep`），绝不从面板抹除或误判为 `.offline`

#### Scenario: 蓝牙耳机或 AirPods 断连休眠与 2.4G 耳机待机后仍保留最后已知电量缓存
- **WHEN** 已配对的蓝牙头戴耳机（`90%`）或分体 AirPods（`L 85% / R 88% / 盒 70%`）断开蓝牙连接移入 `device_not_connected`（或 2.4G 耳机接收器返回 `BATTERY_UNAVAILABLE`）且距上次采样未满 `72` 小时
- **THEN** 蓝牙断连耳机输出 `presence = .offline`、2.4G 接收器待机耳机输出 `presence = .asleep`，均保持 `hasKnownReading = true` 与 `chargingState = .discharging` 并原子持久化至 `peripheral-cache.v1.json`；若用户已在系统蓝牙中取消配对则自动剔除
