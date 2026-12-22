## ADDED Requirements

### Requirement: 2.4GHz 接收器 OEM 芯片前缀剔除、协议表型号消解与有线伴生型号跨会话继承
Rust 采集核心（`omnibattery-core`）解析 2.4GHz HID 接收器与未知扫描候选名称时，SHALL 自动剔除 OEM 射频/主控芯片厂商前缀，并在保留有效品牌型号词根的前提下剥离通用接收器尾缀；当 USB 产品描述符为空或为通用占位字符串时，SHALL 优先从 `hub-core-fork` 声明式协议表、产品族或 Razer PID 目录解析精确外设型号；当配对的有线充电端点（实时在线或已持久化于 `hid-cache.v1.json`）携带比接收器更具体的外设型号名时，SHALL 自动将该具体型号同步继承至配对接收器快照与持久化缓存。

#### Scenario: 有线伴生型号实时与跨会话缓存继承至 2.4GHz 接收器并剔除 OEM 前缀
- **WHEN** `0x3554:0xF503` 接收器上报厂商 `Compx`、产品描述符 `VGN Mouse 2.4G Receiver`，而其显式配对的有线端点 `0x3554:0xF506`（实时在线或先前已记录在 `hid-cache.v1.json` 中为 `compx VGN F1 PRO MAX`）提供了具体型号
- **THEN** 引擎自动剔除 `Compx` / `compx` 芯片前缀并将 `hid:3554:f503` 快照与持久化缓存名称解析为 `VGN F1 PRO MAX`；即使未出现过有线端点记录，单独接入该接收器时亦消解为干净的 `VGN Mouse` 而非 `Compx VGN Mouse 2.4G Receiver`

#### Scenario: 通用接收器 USB 描述符通过内置声明式设备表自动识别具体型号
- **WHEN** 某 2.4GHz 接收器（如 `0x05AC:0x024F`）的 USB 产品字符串仅为通用 `2.4G Wireless Receiver`，且命中 `hub-core-fork` 声明式设备表中的 `Lofree Flow Lite84` 条目
- **THEN** 引擎自动输出具体外设型号 `Lofree Flow Lite84` 作为设备显示名称
