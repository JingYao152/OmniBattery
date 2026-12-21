# apple-hig-design-system Specification

## Purpose
定义基于 Apple 官方 Human Interface Guidelines (HIG) 的原生前端视觉系统规范，统一 `MenuBarExtra` 控制中心毛玻璃面板与 `WidgetKit` 三尺寸桌面小组件的材质、动态语义色彩、等宽圆体数字、SF Symbols 6 分层图标与无障碍降级体验。

## Requirements

### Requirement: 原生控制中心毛玻璃材质与无障碍透明度自适应
菜单栏主面板与分组卡片容器 MUST 采用 macOS 原生 `Material`（`.ultraThinMaterial` / `.regularMaterial`）配合连续曲率圆角（`.continuous`, `14pt`）与 `0.5pt` 内高光描边；当系统开启「减少透明度（`accessibilityReduceTransparency`）」时，组件 MUST 自动降级为不透明系统语义背景色（`controlBackgroundColor` / `windowBackgroundColor`），禁止使用低对比度半透明叠加。

#### Scenario: 系统开启减少透明度时自动切换不透明卡片表面
- **WHEN** 用户在 macOS 辅助功能中启用 `Reduce Transparency` 且打开 `OmniBattery` 菜单栏面板
- **THEN** `AppleGlassSurface` 使用不透明系统控件背景色渲染卡片并保持文字对比度符合 WCAG AA 标准

### Requirement: Apple 动态系统语义电量色彩与等宽数字排版
电量圆环（`AppleBatteryRingGauge`）与胶囊进度条（`AppleBatteryCapsuleBar`）MUST 严格按 Apple 原生电量语义映射动态系统色：离线或过期态使用 `.secondary`；充电态或电量 `> 20%` 使用 `Color(.systemGreen)`；电量处于 `11%..=20%` 使用 `Color(.systemOrange)`；电量 `<= 10%` 使用 `Color(.systemRed)`；所有百分比、毫伏电压（`mV`）与分耳读数 MUST 启用 `.monospacedDigit()` 与 `.rounded` 数字字重以消除数值刷新时的水平抖动。

#### Scenario: 低电量与紧急低电量状态精确映射 Apple 语义色
- **WHEN** 在线放电态设备电量分别为 `85%`、`18%` 与 `9%`
- **THEN** `AppleDesignTokens.batteryTint` 依次返回 `systemGreen`、`systemOrange` 与 `systemRed`

#### Scenario: 2.4G 外设处于浅休眠时展示月亮微角标而不误报离线红色警告
- **WHEN** `0x3554:0xF503` 无线鼠标 `presence == .asleep` 且缓存电量为 `85%`
- **THEN** `AppleBatteryRingGauge` 保持电量弧度展示并在右下角渲染 `moon.zzz.fill` 浅休眠语义角标

### Requirement: 菜单栏控制中心速览带与三尺寸 WidgetKit 视觉同构
菜单栏弹窗顶部 MUST 提供最多 4 台核心设备的 `AppleBatteryRingGauge` 横向圆环速览带，下方展示包含传输介质微胶囊（`2.4G` / `Wi-Fi` / `BLE`）、可选分耳电量条（`L · R · Case`）与可选毫伏电压标签的交互卡片；桌面 `WidgetKit` 扩展 MUST 使用同一套 `AppleBatteryRingGauge` 与 `AppleBatteryCapsuleBar` 组件支持 `systemSmall`（2×2 四圆环）、`systemMedium`（四圆环带数值详情）与 `systemLarge`（最多 8 台设备完整仪表盘）。

#### Scenario: AirPods 或分体耳机在卡片内渲染左右耳与充电盒三维子胶囊
- **WHEN** 设备快照包含非空 `parts`（例如 `left = 92`、`right = 89`、`case = 76`）
- **THEN** `AppleGlassDeviceCard` 在设备标题下方渲染 `L 92%`、`R 89%`、`盒 76%` 三枚等宽数字微胶囊

### Requirement: 外设固定菜单栏读数与右键上下文管理交互
`AppleGlassDeviceCard` MUST 提供原生 macOS 上下文菜单（`.contextMenu`），支持将任意单台或最多两台关键外设固定到 macOS 菜单栏状态项旁实时展示等宽百分比，并支持自定义设备别名与隐藏不常用设备。

#### Scenario: 将 2.4G 无线鼠标固定到菜单栏状态项
- **WHEN** 用户在 `VGN 蜻蜓无线鼠标` 卡片上打开右键菜单并点击「固定到菜单栏」
- **THEN** 顶部状态栏图标旁立即以等宽圆体数字展示该鼠标的当前电量百分比（如 `85%`），再次点击可取消固定

### Requirement: 冷启动浅休眠未知读数占位卡展示与低电量误报豁免
当 `UnifiedDeviceSnapshot.hasKnownReading == false`（如首次冷启动接入尚无历史缓存的浅休眠 2.4G 接收器）时，Apple HIG 前端、菜单栏状态项与 `WidgetKit` 小组件 SHALL 严格豁免该设备的所有低电量告警、紧急排序与红/橙警告着色（绝不因占位 `capacityPct == 0` 触发 `lowBatteryCount`、`lowestAlertDevice`、`DeviceFilterCategory.lowBattery` 或 `systemRed` 警示）；电量圆环与水平胶囊进度条 SHALL 渲染零填充的中性 `.secondary.opacity(0.25)` 轨道并配 `moon.zzz.fill` 角标，主读数位置 SHALL 显示 `"—"` 且启用 `.contentTransition(.numericText())` 以在唤醒获得真实百分比时平滑过渡，卡片与大尺寸小组件 SHALL 展示 `"已连接接收器 · 浅休眠待唤醒"` 状态胶囊。

#### Scenario: 浅休眠占位设备不触发低电量红标或菜单栏告警
- **WHEN** 设备列表包含一台 `hasKnownReading = false`、`capacityPct = 0`、`presence = .asleep` 的 2.4G 接收器占位设备且无其他低电量设备
- **THEN** `MenuBarPopoverView.lowBatteryCount` 返回 `0`，菜单栏 `lowestAlertDevice` 为 `nil`，`DeviceFilterCategory.lowBattery` 不匹配该设备，且 `AppleDesignTokens.batteryTint` 返回 `.secondary` 而非 `systemRed`

#### Scenario: 浅休眠占位卡展示中性零填充轨道、短横线读数与待唤醒胶囊
- **WHEN** `AppleGlassDeviceCard`、`AppleBatteryRingGauge` 或 `OmniBatteryWidget` 渲染 `hasKnownReading = false` 且 `presence = .asleep` 的设备快照
- **THEN** 电量圆环与进度条以 `.secondary.opacity(0.25)` 中性轨道零填充渲染并附带 `moon.zzz.fill` 图标，右侧主读数显示 `"—"`，状态微胶囊显示 `"已连接接收器 · 浅休眠待唤醒"`

### Requirement: 确定性 Apple HIG 原生 Squircle 应用图标资产（`AppIcon`）
仓库 MUST 提供零第三方依赖的纯原生 CoreGraphics/AppKit 脚本 `scripts/generate-app-icon.swift`，确定性生成 `macos/OmniBatteryApp/Assets.xcassets/AppIcon.appiconset` 全套 10 张标准 macOS 图标 PNG（`16x16` 至 `512x512@2x` `1024×1024`，深空毛玻璃连续曲率 Squircle 底板 + Apple 翡绿渐变发光电量圆环 + 中心闪电/无线电波几何徽标）及排序规范的 `Contents.json`；`macos/project.yml` 与 `macos/OmniBatteryApp/Info.plist` MUST 正确接入 `AppIcon`，确保 Release 构建自动产出 `OmniBattery.app/Contents/Resources/AppIcon.icns` 且 `plutil -lint` 校验合法。

#### Scenario: 图标生成脚本确定性产出 10 张 PNG 并随 Release 构建编入 `AppIcon.icns`
- **WHEN** 运行 `swift scripts/generate-app-icon.swift` 并通过 XcodeGen 构建 Release 版 `OmniBattery.app`
- **THEN** `macos/OmniBatteryApp/Assets.xcassets/AppIcon.appiconset` 包含全部 10 张对应像素尺寸的 sRGB PNG 与合法 `Contents.json`，且编译产物包含 `OmniBattery.app/Contents/Resources/AppIcon.icns` 且 `Info.plist` 通过 `plutil -lint` 校验
