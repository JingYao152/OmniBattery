# Tasks

## 1. 单线程会话池与本机真机探针

- [x] 1.1 在 `crates/hub-core-fork/src/hid.rs` 补齐单线程 `HidDevice` 句柄缓存、`read_timeout` 与 `get_feature_report` 封装，确保完整 `#![deny(missing_docs)]` Rustdoc。
- [x] 1.2 更新 `scripts/probe-local-devices.rs`（或 `crates/hub-core-fork/examples/probe.rs`）实测读取本机 `0x3554:0xF503` VGN 鼠标电量与毫伏电压。

## 2. 多厂商 2.4G 驱动表与 30 秒扫描器

- [x] 2.1 在 `crates/hub-core-fork/src/drivers/` 下模块化补齐 `compx_kbd.rs`、`hidpp.rs`、`razer.rs`、`table.rs` 及报文回放单元测试。
- [x] 2.2 在 `crates/hub-core-fork/src/drivers/inspector.rs` 实现 `UnknownDeviceInspector` 30 秒差分扫描状态机及单元测试。
- [x] 2.3 运行 `./scripts/verify-all.sh` 确认全部 6 道 Google Presubmit 门禁退出码为 `0`。
