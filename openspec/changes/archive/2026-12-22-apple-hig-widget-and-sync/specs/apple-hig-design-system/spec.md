# Spec Delta

## ADDED Requirements

### Requirement: 全品类 Apple 生态设备筛选断言与精细化硬件图标映射
`AppleDesignTokens` SHALL 提供 `isAppleEcosystemDevice(_:)` 判定函数，将 Mac、iPhone、iPad、Apple Watch 以及 AirPods、Beats、Magic 键鼠板、Apple Pencil 与 HomePod 统一纳入 `DeviceFilterCategory.appleEcosystem` 与 `WidgetDeviceFocusMode.appleEcosystemOnly`；同时 `AppleDesignTokens.symbolName(for device:)` SHALL 对 `Pencil` 手写笔返回 `"pencil.and.outline"`、对 `Mac mini` 返回 `"macmini.fill"`。

#### Scenario: Apple 生态筛选模式同时覆盖移动设备与 AirPods / 妙控 / Apple Pencil 配件
- **WHEN** 设备列表包含 `MacBook Pro`、`iPhone`、`Apple Watch`、`鏡妖的AirPods Pro`、`妙控板`、`Apple Pencil` 与 `Compx VGN Mouse 2.4G Receiver`，用户启用 `.appleEcosystem`（或小组件 `.appleEcosystemOnly`）筛选
- **THEN** 前 6 台 Apple 生态设备与配件均匹配通过，而第三方 2.4G 鼠标 `Compx VGN Mouse 2.4G Receiver` 被过滤排除

### Requirement: Sonoma / Sequoia 多布局风格桌面小组件、72h 趋势接入与壁纸 Vibrant 适配
`OmniBatteryWidget` SHALL 在「编辑小组件」提供 `WidgetLayoutStyle`（`adaptiveBento`、`classicRings`、`telemetrySparklines`）：`systemSmall` 单设备切换聚光灯大圆环卡、多设备 2×2 圆环附精简短名；`systemMedium` 支持 2×2 四设备双列 Bento、1×4 横向四圆环带及 3 行 `AppleBatterySparkline` + 保守续航模式（总高度 `<= 138pt` 零裁切）；`systemLarge` 渲染分耳语义着色微胶囊与只读历史折线，且全尺寸适配 `@Environment(\.widgetRenderingMode)`（`.vibrant` / `.accented` 下移除色块并标记 `.widgetAccentable()`）。

#### Scenario: Small 单设备聚光灯切换与 Medium 四设备双列 Bento / 1×4 圆环带渲染
- **WHEN** `OmniBatteryWidgetEntryView` 在 `layoutStyle = .adaptiveBento` 下分别接收 `1` 台与 `4` 台可见设备快照
- **THEN** `systemSmall` 在 `1` 台设备时渲染单枚大尺寸聚光灯圆环与完整设备名、在 `4` 台设备时渲染带短名称的 2×2 四圆环，且 `systemMedium` 在 `4` 台设备时以 2×2 双列 Bento 卡片完整同屏展示全部 `4` 台设备而不溢出 `+1`
