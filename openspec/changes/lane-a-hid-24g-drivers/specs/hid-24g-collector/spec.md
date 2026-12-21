# Spec Delta

## ADDED Requirements

### Requirement: 未知 2.4G 接收器 30 秒开关机特征差分扫描
`hub-core-fork` MUST 提供 `UnknownDeviceInspector` 状态机，在 30 秒窗口内仅监听目标接收器 `>= 0xFF00` 厂商集合的上电输入帧与非零 Feature Report，提取落在 `1..=100`（或可配置比例尺）范围内的候选电量字节偏移并持久化为本地读取规则。

#### Scenario: 扫描窗口内捕获设备上电电量字节并生成候选列表
- **WHEN** 用户对未知接收器（如 `0x1A2C:0x7FFF` 的 `0xFF01:0x0001` 集合）启动 30 秒扫描并拨动设备电源开关触发上电帧 `[0x04, 0x01, 0x4B, 0x00]`
- **THEN** `UnknownDeviceInspector` 识别出偏移 `2` 处的候选值 `75%` 并返回供用户确认绑定
