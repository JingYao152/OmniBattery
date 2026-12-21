# Spec Delta

## ADDED Requirements

### Requirement: 系统设置内联原生 2.4GHz 接收器扫描控制与诚实空状态
应用 MUST 在 `SettingsView` 采集通道页（`channelsTab`）底部嵌入面向 `Form(.grouped)` 的 `ReceiverScannerSettingsSection(store:preferences:l10n:)`，彻底移除旧版 92pt 大圆环、亮绿“零 TCC”胶囊、40pt 蓝底徽章与 1/2/3 步骤大框。顶部控制行 MUST 采用标准 `LabeledContent`，左侧展示标题与 30 秒拨动外设电源开关提示，右侧待机态提供 `.controlSize(.small)` 按钮，扫描态切换为内联 `ProgressView().controlSize(.small)`、等宽圆体倒计时与真实帧数及 `停止` 按钮；仅 `store.useShowcasePreview == true` 时开放演示入口，真机模式严禁伪造数据。

#### Scenario: 真实硬件模式下启动与停止 30 秒内联扫描
- **WHEN** 用户在 `SettingsView` 采集通道页且 `store.useShowcasePreview == false` 时点击 `扫描接收器…`
- **THEN** 组件调用 `store.startUnknownScan(durationSec: 30)` 并切换为内联 `ProgressView`、等宽圆体倒计时与真实帧数以及 `停止` 按钮，隐藏演示候选入口；若扫描结束仍无候选字节则诚实展示双语空状态说明

#### Scenario: 仅在 Showcase 预览模式提供轻量演示候选加载入口
- **WHEN** `store.useShowcasePreview == true` 且扫描处于待机态
- **THEN** 顶部控制行提供轻量演示候选加载按钮，当用户关闭 `useShowcasePreview` 时立即清除非实时演示候选

### Requirement: 候选百分比原生行、折叠原始报文与双源规则同步
`ReceiverScannerSettingsSection` MUST 将候选渲染为原生分组行：左侧类别 SF Symbol、设备名与次级等宽元信息（`0xVID:0xPID · Report 0x.. · Offset #N`），原始十六进制帧默认折叠于 `DisclosureGroup`；右侧展示候选百分比与 `绑定` 按钮并调用 `store.bindCustomHIDCandidate` 同步 `preferences.boundHIDRules`。当 `store.customHIDRules` 或 `preferences.boundHIDRules` 非空时，MUST 在同 Section 下方去重展示已绑定接收器行与 `移除` 按钮，同时完整保留既有 `UnknownDeviceScanSheet` 兼容契约并支持双语、`Reduce Transparency` 与高对比无障碍。

#### Scenario: 候选行默认折叠原始报文并一键绑定与移除同步双源规则
- **WHEN** 扫描捕获到候选字节（如 `0x1A2C:0x7FFF`、`Report 0x06`、`Offset #4`、`75%`），用户点击右侧 `绑定` 后再点击已绑定规则行右侧 `移除`
- **THEN** 原始十六进制帧默认折叠于 `DisclosureGroup` 内，绑定成功写入 Rust 规则与 `preferences.boundHIDRules` 并在同 Section 下方去重展示，点击 `移除` 调用 `store.removeCustomHIDRule` 并同步清理 `preferences.boundHIDRules`

#### Scenario: 保留兼容契约并适配减少透明度与高对比无障碍
- **WHEN** `MenuBarPopoverView` 通过既有 `UnknownDeviceScanSheet(preferences:l10n:isShowcasePreview:driver:)` 签名编译并在开启 `Reduce Transparency` / `Increase Contrast` 下展开原始报文
- **THEN** 跨泳道编译零错误，且展开的原始十六进制容器自动降级为不透明系统控件背景色与高对比描边
