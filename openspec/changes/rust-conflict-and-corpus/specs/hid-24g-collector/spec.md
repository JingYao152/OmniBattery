## ADDED Requirements

### Requirement: 厂商驱动进程争抢只读诊断与全驱动畸形报文零崩溃保障
Rust 采集引擎（`hub-core-fork` 与 `omnibattery-core`）SHALL 在 2.4GHz 厂商自定义页轮询超时或被拒绝时执行纯只读的已知官方驱动进程名匹配（严禁终止外部进程或申请额外系统权限），通过向后兼容的可选 JSON 字段 `conflict_process` 暴露潜在冲突进程名称，且全部内置驱动与声明式协议表在面对空帧、随机截断帧、越界电量值（`> 100`）与错误校验和回包时 MUST 返回结构化错误而绝不触发 `panic!`。

#### Scenario: 畸形截断 HID 回包与厂商进程冲突零崩溃处理
- **WHEN** 任意内置 2.4G 驱动接收到 `0..65` 字节截断/越界回包，或轮询超时且注入进程列表中存在对应品牌驱动守护进程
- **THEN** 驱动安全返回结构化非致命状态（零 `panic!`），并在快照条目中附带可选 `conflict_process` 诊断信息且保持现有 C-FFI ABI 兼容
