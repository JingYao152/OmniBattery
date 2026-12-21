# Spec Delta

## ADDED Requirements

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
