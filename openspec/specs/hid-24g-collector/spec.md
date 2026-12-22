# hid-24g-collector Specification

## Purpose
定义 2.4GHz 无线 USB 接收器电量采集引擎的 macOS 零 TCC 权限集合过滤规则、单线程 HID 句柄所有权模型、外设浅休眠缓存退避策略及 30 秒未知设备特征扫描机制。

## Requirements

### Requirement: 厂商自定义 HID 页硬性白名单过滤与零输入监控弹窗
HID 枚举与打开层 MUST 严格过滤 `usage_page >= 0xFF00` 的厂商自定义集合，严禁打开通用桌面页（`0x0001`，如鼠标 `0x0002`、键盘 `0x0006`）或消费控制页（`0x000C`），确保在 macOS 上运行期间零“输入监控（Input Monitoring）”TCC 授权弹窗且不触发 `kIOReturnExclusiveAccess` 抢占错误。

#### Scenario: 复合 2.4G 键鼠接收器仅保留厂商自定义集合
- **WHEN** 系统检测到同时暴露 `0x0001:0x0002`（鼠标接口）与 `0xFF02:0x0002`（厂商命令接口，如 `0x3554:0xF503` Compx VGN 接收器）的复合 USB HID 设备
- **THEN** `group_vendor_only` 过滤掉 `0x0001:0x0002` 接口，仅将 `0xFF02:0x0002` 等 `>= 0xFF00` 厂商集合归组供驱动打开查询

#### Scenario: 仅暴露标准键鼠集合的无厂商页接收器不触发打开操作
- **WHEN** 某 USB 接收器仅暴露 `0x0001:0x0006` 标准键盘集合而无任何 `>= 0xFF00` 集合
- **THEN** 采集器将其排除在主动 HID 打开列表之外，不调用 `open_path`

### Requirement: 单线程 HID 句柄隔离与有线超时保护
所有长连接 `HidDevice` 句柄 MUST 由单一专属 `hid-poller` 线程独占创建、读写与销毁，严禁跨线程传递或关闭存在挂起读操作的句柄；独立 Control Pipe Output/Input Report 调用 MUST 运行在带超时上限（`<= 2000ms`）的受控边界内。

#### Scenario: 接收器 Control Output Report 无响应时超时返回而不阻塞主轮询
- **WHEN** 驱动向电池供电键盘接收器发送 `send_control_output_report` 且固件在 `2000ms` 内未完成传输
- **THEN** 调用在超时阈值到达后立即返回超时错误，主轮询线程继续处理其余已连接外设

### Requirement: 外设浅休眠最后有效电量保持与有线充电合并
当 2.4G 无线鼠标或键盘进入浅休眠（如 Compx `CMD_STATUS` `0x08 0x03` 返回在线位 `0`）时，采集器 MUST 保留上一次有效电量与电压读数并将 `presence` 标记为 `asleep`，严禁高频发送唤醒帧干扰系统显示器休眠；当检测到配对的有线充电 USB PID 同时在线时，MUST 将其合并至同一逻辑设备卡片并更新为充电态。

#### Scenario: VGN 无线鼠标静置进入浅休眠时保持最后有效电量
- **WHEN** `0x3554:0xF503` 鼠标前一次在线读数为 `84%`（`4030 mV`），随后静置超过 10 秒使状态查询返回浅休眠
- **THEN** 设备快照保持 `capacityPct = 84`、`voltageMv = 4030`，同时将 `presence` 更新为 `asleep`

### Requirement: 未知 2.4G 接收器 30 秒开关机特征差分扫描
`hub-core-fork` MUST 提供 `UnknownDeviceInspector` 状态机，在 30 秒窗口内仅监听目标接收器 `>= 0xFF00` 厂商集合的上电输入帧与非零 Feature Report，提取落在 `1..=100`（或可配置比例尺）范围内的候选电量字节偏移并持久化为本地读取规则。

#### Scenario: 扫描窗口内捕获设备上电电量字节并生成候选列表
- **WHEN** 用户对未知接收器（如 `0x1A2C:0x7FFF` 的 `0xFF01:0x0001` 集合）启动 30 秒扫描并拨动设备电源开关触发上电帧 `[0x04, 0x01, 0x4B, 0x00]`
- **THEN** `UnknownDeviceInspector` 识别出偏移 `2` 处的候选值 `75%` 并返回供用户确认绑定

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

### Requirement: 未知 2.4G 接收器真实非阻塞帧捕获与候选字节提取
在不改动 `omnibattery_core.h` 函数签名的前提下，`ob_engine_unknown_scan_step_json` SHALL 在收到 `"start"` / `"poll"` / `"stop"` / `"reset"` 时通知单线程 `hid-poller` 在 `UsagePage >= 0xFF00` 的未识别接收器上运行非阻塞短时间片帧捕获，并通过 `UnknownDeviceInspector` 提取候选电量字节，响应 JSON SHALL 返回真实 `capturedFrames` 与 `byteCandidates`。

#### Scenario: 非阻塞帧捕获输出包含完整字节元数据的候选列表
- **WHEN** 扫描会话在 `UsagePage >= 0xFF00` 未识别接收器（如 `0x1A2C:0x7FFF`）上捕获到上电帧 `[0x04, 0x01, 0x4B, 0x00]` 并轮询状态
- **THEN** 响应 JSON 返回递增的 `capturedFrames` 计数及包含 `vendorId`、`productId`、`vendorHex`、`productHex`、`productName`、`usagePage`、`usage`、`reportKind`、`reportId`、`readLength`、`byteOffset`、`rawValue`、`percent`、`sampleHex`、`changedFromBaseline` 的 `byteCandidates`，且不阻塞 `ob_engine_read_snapshot_json`

### Requirement: 自定义 Generic 规则原子持久化与常规轮询回灌
`EngineConfigPayload` SHALL 新增向后兼容可选字段 `customProfilesPath`（如 `custom-profiles.v1.json`）。`ob_engine_unknown_scan_step_json` SHALL 支持 `"bind_rule"`、`"remove_rule"` 与 `"list_rules"`，强制校验 `usagePage >= 0xFF00` 后原子落盘（`.tmp` + `fsync` + `rename`，损坏静默降级）。当 37 个内置驱动未命中设备但存在匹配自定义规则时，`hid-poller` SHALL 自动通过 `Generic` 读取电量并共享 `hid-cache.v1.json` 缓存。

#### Scenario: 绑定自定义 Generic 规则原子落盘并在重启后列举与删除往返
- **WHEN** 调用方通过 `"bind_rule"` 将 `0x1A2C:0x7FFF`（`usagePage = 0xFF01`, `byteOffset = 2`）写入 `custom-profiles.v1.json`，销毁重建引擎后执行 `"list_rules"` 与 `"remove_rule"`
- **THEN** 重建引擎通过 `"list_rules"` 完整恢复该规则且无残留 `.tmp` 文件，随后 `"remove_rule"` 原子删除规则并使 `"list_rules"` 返回空列表

#### Scenario: 拒绝非厂商页规则绑定以维护零 TCC 边界
- **WHEN** 调用方通过 `"bind_rule"` 提交 `profile.usagePage = 0x0001` 的规则
- **THEN** 引擎返回 `status = "error"` 且不写入磁盘

### Requirement: 后台 HID 与 iDevice 轮询周期动态同步
`ob_engine_unknown_scan_step_json` SHALL 支持 `"set_poll_interval"`（携带 `intervalSec`），钳位并动态更新后台 `hid-poller` 与 `idevice-worker` 的轮询间隔并立即唤醒一次。

#### Scenario: 动态更新轮询周期并同步至后台工作线程
- **WHEN** 调用方发送 `{"action":"set_poll_interval","intervalSec":30}`
- **THEN** 引擎应用并回显 `pollIntervalSec = 30`，同时更新并唤醒后台 `hid-poller` 与 `idevice-worker`

### Requirement: 厂商驱动进程争抢只读诊断与全驱动畸形报文零崩溃保障
Rust 采集引擎（`hub-core-fork` 与 `omnibattery-core`）SHALL 在 2.4GHz 厂商自定义页轮询超时或被拒绝时执行纯只读的已知官方驱动进程名匹配（严禁终止外部进程或申请额外系统权限），通过向后兼容的可选 JSON 字段 `conflict_process` 暴露潜在冲突进程名称，且全部内置驱动与声明式协议表在面对空帧、随机截断帧、越界电量值（`> 100`）与错误校验和回包时 MUST 返回结构化错误而绝不触发 `panic!`。

#### Scenario: 畸形截断 HID 回包与厂商进程冲突零崩溃处理
- **WHEN** 任意内置 2.4G 驱动接收到 `0..65` 字节截断/越界回包，或轮询超时且注入进程列表中存在对应品牌驱动守护进程
- **THEN** 驱动安全返回结构化非致命状态（零 `panic!`），并在快照条目中附带可选 `conflict_process` 诊断信息且保持现有 C-FFI ABI 兼容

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

### Requirement: 2.4GHz 接收器 OEM 芯片前缀剔除、协议表型号消解与有线伴生型号跨会话继承
Rust 采集核心（`omnibattery-core`）解析 2.4GHz HID 接收器与未知扫描候选名称时，SHALL 自动剔除 OEM 射频/主控芯片厂商前缀，并在保留有效品牌型号词根的前提下剥离通用接收器尾缀；当 USB 产品描述符为空或为通用占位字符串时，SHALL 优先从 `hub-core-fork` 声明式协议表、产品族或 Razer PID 目录解析精确外设型号；当配对的有线充电端点（实时在线或已持久化于 `hid-cache.v1.json`）携带比接收器更具体的外设型号名时，SHALL 自动将该具体型号同步继承至配对接收器快照与持久化缓存。

#### Scenario: 有线伴生型号实时与跨会话缓存继承至 2.4GHz 接收器并剔除 OEM 前缀
- **WHEN** `0x3554:0xF503` 接收器上报厂商 `Compx`、产品描述符 `VGN Mouse 2.4G Receiver`，而其显式配对的有线端点 `0x3554:0xF506`（实时在线或先前已记录在 `hid-cache.v1.json` 中为 `compx VGN F1 PRO MAX`）提供了具体型号
- **THEN** 引擎自动剔除 `Compx` / `compx` 芯片前缀并将 `hid:3554:f503` 快照与持久化缓存名称解析为 `VGN F1 PRO MAX`；即使未出现过有线端点记录，单独接入该接收器时亦消解为干净的 `VGN Mouse` 而非 `Compx VGN Mouse 2.4G Receiver`

#### Scenario: 通用接收器 USB 描述符通过内置声明式设备表自动识别具体型号
- **WHEN** 某 2.4GHz 接收器（如 `0x05AC:0x024F`）的 USB 产品字符串仅为通用 `2.4G Wireless Receiver`，且命中 `hub-core-fork` 声明式设备表中的 `Lofree Flow Lite84` 条目
- **THEN** 引擎自动输出具体外设型号 `Lofree Flow Lite84` 作为设备显示名称
