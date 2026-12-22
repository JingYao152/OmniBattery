## ADDED Requirements

### Requirement: 跨通道设备型号名称自动识别、内联改名预填与未知接收器绑定自动填写
前端设计系统与偏好存储 MUST 提供纯本地离线、零网络符号的 `Sendable` 设备型号识别引擎（`DeviceNameRecognizer`）及默认开启且向后兼容解码的 `autoRecognizeDeviceNames` 开关与 `recognizedHardwareNames` 持久化字典。未设置手动别名且开关开启时，主面板、菜单栏、通知与小组件 MUST 自动消解蓝牙协议槽位后缀、芯片前缀及冗余接收器尾缀，并利用 `SPBluetoothDataType` 无歧义 `0xVID:0xPID` 补全双/三模接收器型号。进入 `AppleGlassDeviceCard` 原位改名或渲染 `ReceiverCandidateRow` 时，输入框 MUST 自动预填识别型号并提供一键回填按钮，绑定时同步写入自定义规则。

#### Scenario: 蓝牙协议后缀清理、跨通道 VID:PID 型号关联与个性化名称保护
- **WHEN** `autoRecognizeDeviceNames == true` 且未配置手动别名，系统采集到蓝牙名称为 `AULA-S99-5.2-1`（`SPBluetoothDataType` 携带 `0x1A2C:0x7FFF`）与 `EDIFIER W820NB 双金标版` 的设备，同时未知 2.4G 扫描器发现原始 USB 描述符为 `2.4G Wireless Device` 的 `0x1A2C:0x7FFF` 接收器
- **THEN** 蓝牙键盘与 `0x1A2C:0x7FFF` 候选接收器均被自动识别为 `AULA S99`，而 `EDIFIER W820NB 双金标版` 保持原名不被截断或篡改；当用户设置手动自定义别名后，手动别名始终优先于自动识别名称

#### Scenario: 原位内联改名与未知 2.4G 接收器扫描行自动预填设备名并支持一键回填
- **WHEN** 用户在未设置手动别名的设备卡片上触发原位内联改名，或在 `ReceiverScannerSettingsSection` 中扫描到候选接收器字节条目
- **THEN** `AppleGlassDeviceCard` 的内联输入框与 `ReceiverCandidateRow` 的设备名输入框均自动预填识别出的干净型号名，在用户修改输入内容后仍可通过一键自动识别按钮（`sparkles`）重新填入识别型号，且点击 `绑定` 时将该填写的设备名称持久化至自定义 HID 规则
