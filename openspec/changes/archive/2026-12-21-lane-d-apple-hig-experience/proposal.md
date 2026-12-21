# Proposal

## Why
当前已落地 Apple 官方 HIG 设计语言基座（`AppleDesignTokens`、`AppleGlassSurface`、`AppleBatteryRingGauge`、`AppleGlassDeviceCard` 及三尺寸 `WidgetKit`），后续迭代需在不触碰底层采集器的前提下进一步扩展设备自定义命名/置顶菜单栏、历史电量趋势微折线（Sparkline）、双语字符串表（`Localizable.xcstrings`）及交互式 Widget 设备筛选（`AppIntent`）。

## What Changes
- **所属并行泳道**：`lane-d-apple-hig-experience`（独占可写范围：`macos/Shared/DesignSystem/**`、`macos/OmniBatteryApp/Views/**`、`macos/OmniBatteryWidget/**`）。
- **Non-goals**：不修改任何 Rust 源码或 `Collectors/` 硬件采集代码，不引入任何非 Apple 原生第三方 UI 框架。
- 在 Apple HIG 组件库与视图层深化设备置顶菜单栏、右键快捷操作菜单（重命名/隐藏/复制诊断）、24 小时电量微折线以及 `WidgetConfigurationIntent` 用户自选小组件展示设备。

## Capabilities

### New Capabilities

### Modified Capabilities
- `apple-hig-design-system`: 新增设备自定义置顶状态栏显示与桌面小组件 `AppIntent` 设备自选要求。

## Impact
- 仅影响 `macos/Shared/DesignSystem/**`、`macos/OmniBatteryApp/Views/**` 与 `macos/OmniBatteryWidget/**`，与其他三条并行泳道完全物理隔离。
