# Proposal

## Why
当前 `crates/hub-core-fork` 已完成零 TCC `UsagePage >= 0xFF00` 过滤守卫与 Compx (`kysona`) / Keychron 帧解析基线，尚需接入真实 `hidapi` 单线程轮询会话、完整移植上游 MIT 许可的 40+ 厂商驱动表及 30 秒未知 2.4G 设备开关机扫描器，并在本机 `0x3554:0xF503` 与 `0x1A2C:0x7FFF` 接收器上闭环真机读数。

## What Changes
- **所属并行泳道**：`lane-a-hid-24g-drivers`（独占可写范围：`crates/hub-core-fork/**`、`scripts/probe-local-devices.rs`）。
- **Non-goals**：不修改 `crates/omnibattery-core` FFI 头文件，不触碰 `macos/` 下任何 Swift 文件，不引入任何 `UsagePage < 0xFF00` 打开逻辑。
- 在 `crates/hub-core-fork` 中实现长连接单线程 `HidSessionPool`、移植主流 2.4G 厂商驱动（罗技 HID++ 2.0、雷蛇 HyperSpeed、Compx 键盘 `0x13`、博通 Beken、中颖 Sinowealth、Telink/Akko、迈从、索尼 INZONE/Pulse）以及 `inspector` 30 秒未知设备特征扫描状态机。

## Capabilities

### New Capabilities

### Modified Capabilities
- `hid-24g-collector`: 新增 30 秒未知 2.4G 接收器开关机特征扫描与多厂商驱动调度能力要求。

## Impact
- 仅影响 `crates/hub-core-fork/**` 与 `scripts/probe-local-devices.rs`，对其他三条并行 Agent 泳道零文件冲突。
