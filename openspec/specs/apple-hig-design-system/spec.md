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

### Requirement: 全栈免重启中英双语引擎与原生 Apple 术语适配
前端共享设计系统 MUST 提供 `@MainActor @Observable` 双语引擎 `OmniL10n` 与 `Sendable` 语言枚举 `AppLanguage`（`system` 跟随系统、`zh-Hans` 简体中文、`en` English），使用统一键名 `"appLanguage"` 同步持久化在 App Group `UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)` 与 `UserDefaults.standard` 中；菜单栏主面板、状态栏置顶控制器、设置页、未知 2.4G 扫描向导、共享组件及三尺寸 `WidgetKit` 小组件 MUST 实时响应语言切换而无需重启应用，其中浅休眠未知读数占位胶囊 MUST 对应渲染 `"已连接接收器 · 浅休眠待唤醒"`（简体中文）与 `"Receiver Connected · Asleep"`（English）。

#### Scenario: 用户在设置页切换界面语言后立即免重启生效
- **WHEN** 用户在 `SettingsView` 通用页将语言选择器从 `"简体中文"` 切换为 `"English"`
- **THEN** `OmniL10n` 同步写入 `"en"` 至 App Group 与 `.standard` `UserDefaults`、调用 `WidgetCenter.shared.reloadAllTimelines()`，且菜单栏弹窗、设置页、置顶状态栏菜单与浅休眠占位胶囊立即切换为英文（`"Receiver Connected · Asleep"`）而无需重启应用

#### Scenario: 语言设为跟随系统时按 macOS 首选语言自动解析
- **WHEN** `AppLanguage` 为 `.system` 且系统 `Locale.preferredLanguages` 首项为 `"en-US"`
- **THEN** `OmniL10nStore.resolvedLanguage` 解析为 `.en`，非中文系统自动展示原生英文界面

### Requirement: 设置页轮询同步、通知偏好与离线更新合规展示
`SettingsView` MUST 在后台轮询周期选择器（`pollIntervalSec`）的 `.onAppear` 与 `.onChange` 回调中实时调用 `store.updatePollInterval(seconds:)`；通用页 MUST 提供界面语言选择器、`@AppStorage("enableLowBatteryAlert")`（默认 `true`）低电量通知开关与 `@AppStorage("enableChargeCompleteAlert")`（默认 `false`）充满电提醒开关；隐私与合规页 MUST 展示许可证 `"MIT + NO CLAUDE (MITNC-1.0)"` 并提供仅通过 `NSWorkspace.shared.open` 跳转 `https://github.com/JingYao152/OmniBattery/releases` 的离线检查更新按钮，严禁引入 `URLSession` 或任何网络请求符号。

#### Scenario: 修改后台轮询周期立即同步至 Dashboard Store
- **WHEN** 用户打开设置页采集通道并将 `pollIntervalSec` 从 `60` 切换为 `120`
- **THEN** `SettingsView` 通过 `.onChange(of: pollIntervalSec)` 立即调用 `store.updatePollInterval(seconds: 120)` 刷新后台轮询调度

#### Scenario: 隐私与合规页展示正确许可证并保持零网络符号
- **WHEN** 编译 Release 版 `OmniBattery.app` 并执行 `scripts/verify-all.sh` 符号审计
- **THEN** 隐私与合规页许可证标签为 `"MIT + NO CLAUDE (MITNC-1.0)"`，检查更新按钮仅通过 `NSWorkspace.shared.open` 唤起浏览器，且主二进制与小组件二进制均保持 `NETWORK_SYMBOLS_COUNT == 0`

### Requirement: 未知 2.4G 扫描向导零伪造数据与可注入驱动契约
`UnknownDeviceScanSheet` MUST 彻底禁止在真实硬件扫描模式下伪造捕获帧数（禁止 `Int.random`）或自动回退插入硬编码样本字节；仅当 `isShowcasePreview == true` 时允许手动载入演示样本供视觉预览；真实模式下 30 秒窗口结束若未捕获到任何候选字节，MUST 诚实展示双语空状态说明；同时 MUST 暴露轻量可注入 `UnknownScanDriver` 接口（包含 `startScan`、`pollScan`、`stopScan`、`bindRule`、`removeRule` 及安全空回退实现）以便无冲突对接真实 Rust FFI 扫描器。

#### Scenario: 真实硬件模式下 30 秒扫描未捕获候选帧时展示诚实空状态
- **WHEN** `UnknownDeviceScanSheet` 以 `isShowcasePreview == false` 运行并使用默认空回退 `UnknownScanDriver` 完成 30 秒扫描
- **THEN** `capturedFrameCount` 始终保持驱动返回的真实计数 `0`，绝不自动填充 `0x1A2C:0x7FFF` 样本卡片，并展示双语空状态提示说明外设未上报电量特征帧或接收器固件不支持 HID 电量上报

#### Scenario: 仅在 Showcase 预览模式下开放演示样本载入入口
- **WHEN** `MenuBarPopoverView` 在 `store.useShowcasePreview == true` 状态下打开 `UnknownDeviceScanSheet`
- **THEN** 向导底部提供手动载入演示样本按钮供 UI 交互预览，而在 `store.useShowcasePreview == false` 时该按钮隐藏

### Requirement: 自适应面板信息密度与渐进式卡片详情抽屉
`MenuBarPopoverView` 与 `AppleGlassDeviceCard` SHALL 根据可见设备数量自适应调整布局密度，并通过悬停行内按钮与左键点击（或按住 `⌥` 键）渐进式披露技术遥测：当可见设备 `<= 3` 台且未激活非“全部”筛选时自动折叠顶部 4 圆环摘要条与分类胶囊条；收起态卡片仅保留单圆环与紧凑状态副标题，点击卡片或按住 `⌥` 键展开内嵌详情抽屉（展示 Mac 电池健康度/循环次数/容量/适配器功率、AirPods 分项电量条、毫伏电压、驱动来源与快捷操作按钮），悬停卡片时显示一键置顶与 `⋯` 更多操作菜单。

#### Scenario: 1 至 3 台设备时消除圆环与列表重复渲染
- **WHEN** 当前可见设备数量为 `1` 至 `3` 台且筛选器处于 `.all`
- **THEN** 面板隐藏顶部 4 圆环 Bento 条与分类筛选条，仅渲染紧凑设备卡片且每台设备只出现一次

#### Scenario: 悬停快捷操作与点击展开技术遥测抽屉
- **WHEN** 用户将鼠标悬停在设备卡片或左键点击该卡片（或按住 `⌥` 键）
- **THEN** 悬停态浮现一键固定与 `⋯` 操作菜单，点击或按住 `⌥` 展开毫伏电压、驱动标识及（针对 Mac 本机卡的）电池健康度与循环次数详情抽屉

### Requirement: 纯本地定长环形放电历史缓冲与保守续航斜率估算
系统 SHALL 提供纯本地离线持久化的设备电量环形历史存储（`BatteryHistoryStore`）与原生轻量折线图组件（`AppleBatterySparkline`）：每台设备最多保留 `96` 个有效采样点（自动忽略 `!hasKnownReading` 与 `.offline` 状态），采用原子写入避免残留 `.tmp` 文件，并在检测到充电回升时自动切分放电区间；仅当单次连续放电跨度 `>= 30 分钟` 且累计掉电 `>= 3%` 时才输出保守放电速率与预计剩余续航文本。

#### Scenario: 微小波动或刚拔电源时不输出虚假续航预测
- **WHEN** 设备连续放电采样时长不足 `30 分钟` 或累计电量下降小于 `3%`（或刚经历充电回升重置）
- **THEN** 续航估算器返回 `nil` 以拒绝虚假精度，仅在积累足够放电斜率后输出结构化速率与预计剩余时间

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

### Requirement: 菜单栏主面板零模态 Sheet 与极简顶栏
`MenuBarPopoverView` MUST 彻底消除所有 `.sheet` 模态弹窗与低频顶栏扫描入口：顶栏右侧仅保留 `arrow.clockwise`（`⌘R`）刷新按钮，严禁在 `MenuBarPopoverView` 内挂载 `.sheet(isPresented:)`、`.sheet(item:)`、`DeviceAliasEditorSheet` 或私有未知 2.4G 扫描桥接辅助方法，确保主面板始终维持 `340pt` Control Center 原生毛玻璃比例且零暗化撕裂。

#### Scenario: 顶栏右侧仅保留刷新按钮且保持零模态 Sheet
- **WHEN** 用户打开 `MenuBarPopoverView`
- **THEN** `headerBar` 右侧仅渲染 `arrow.clockwise`（`⌘R`）刷新按钮，不渲染未知 2.4G 扫描图标按钮，且主视图不包含任何 `.sheet` 修饰器或未知设备扫描桥接代码

### Requirement: 卡片内原位内联设备改名与全键盘闭环
`AppleGlassDeviceCard` MUST 通过向后兼容的可选参数（`isRenaming`、`currentAlias`、`onCommitRename`、`onCancelRename`）提供原位内联设备改名：触发改名时在当前 `340pt` 卡片内切换为自动 `@FocusState` 聚焦、预填当前别名并以原始硬件名占位的圆角输入框，右侧附紧凑保存（`Return`）、恢复原名（仅已有别名时显示）与取消按钮；`MenuBarPopoverView` 的 `Esc` 监听 MUST 按「退出内联改名 → 收起已展开抽屉与隐藏区 → 关闭主弹窗」顺序响应，并全程支持 `OmniL10n` 双语实时切换。

#### Scenario: 从任意入口触发改名时原位自动聚焦且零弹窗
- **WHEN** 用户从卡片悬停 `⋯` 菜单、右键 `.contextMenu` 或展开抽屉点击「改名 / Rename」
- **THEN** 主面板不弹出任何外部 Sheet，目标 `AppleGlassDeviceCard` 在原位切换出预填当前别名、占位显示原始硬件名并自动聚焦的输入框，右侧提供保存、取消及（已有别名时的）恢复原名操作

#### Scenario: Esc 键优先退出原位改名而不直接关闭主弹窗
- **WHEN** 某张 `AppleGlassDeviceCard` 处于 `isRenaming == true` 状态且用户按下 `Esc` 键
- **THEN** `MenuBarPopoverView` 仅退出当前卡片的内联改名态并保留展开抽屉与主弹窗；再次按下 `Esc` 收起已展开抽屉；无展开项时再次按下 `Esc` 才关闭主弹窗

### Requirement: `LSUIElement` 菜单栏应用偏好设置窗口确定性前台激活与全入口唤起
主程序在 `LSUIElement = true`（`.accessory` 激活策略）运行模式下 MUST 提供原生 `@MainActor` `SettingsWindowController` 复用单一 `NSWindow` 承载 `SettingsView`，以替代在非活跃 `MenuBarExtra(.window)` 面板内无法稳定置顶的 `SettingsLink`。当用户点击主面板底栏「偏好设置…」按钮、在主面板打开期间按下 `⌘,` 快捷键、或在主程序已运行时重新打开应用（`applicationShouldHandleReopen`）时，系统 SHALL 先安全收起浮动菜单栏面板（严格保留 `NSStatusBarWindow` 状态栏图标窗口不被隐藏），再强制激活应用并将偏好设置窗口移入当前活跃桌面/全屏辅助空间（`.moveToActiveSpace` 与 `.fullScreenAuxiliary`）置顶为 Key Window，同时实时同步 `OmniL10n` 中英双语窗口标题。

#### Scenario: 从菜单栏主面板点击或按 `⌘,` 打开偏好设置窗口时自动收起弹窗并置顶到当前空间
- **WHEN** `OmniBattery.app` 以 `LSUIElement = true` 运行且当前前台活跃应用为浏览器或全屏终端，用户在 `MenuBarPopoverView` 点击「偏好设置…」按钮或按下 `⌘,`
- **THEN** 浮动菜单栏面板自动收起（`NSStatusBarWindow` 顶栏状态项保持可见），`SettingsWindowController` 激活应用并将包含 `.moveToActiveSpace` 与 `.fullScreenAuxiliary` 行为的偏好设置窗口在当前空间置顶为 Key Window，绝不落于其他应用窗口下方

#### Scenario: 切换中英界面语言时偏好设置窗口标题同步更新
- **WHEN** `SettingsWindowController` 已创建偏好设置窗口且用户将 `OmniL10n` 语言在简体中文与英文间切换
- **THEN** 偏好设置窗口标题立即在 `\"OmniBattery 偏好设置\"` 与 `\"OmniBattery Settings\"` 之间免重启同步更新

### Requirement: 分体耳机离线与浅休眠缓存副标题诚实状态标识
当包含左右耳或充电盒分项读数（`parts != nil`）的分体耳机（如 AirPods Pro）处于离线缓存（`presence == .offline`）、浅休眠缓存（`presence == .asleep`）或数据过期（`isStale == true`）状态时，`AppleGlassDeviceCard` 副标题 MUST 在分项电量（如 `L 92% · R 89% · 盒 76%`）后追加对应的缓存状态或相对更新账龄标识，并与次级灰度主百分比读数保持一致，防止将历史断连缓存误认为当前实时连接电量。

#### Scenario: AirPods 入盒断连后主面板卡片同时保留分耳电量与离线缓存账龄提示
- **WHEN** `AppleGlassDeviceCard` 渲染 `presence == .offline`、`hasKnownReading == true` 且 `parts` 非空的分体耳机缓存快照
- **THEN** 卡片主读数置为 `.secondary` 次级灰度，且副标题在展示 `L` / `R` / `盒` 分项百分比的同时附带离线缓存状态与相对时间账龄

### Requirement: 跨通道设备型号名称自动识别、内联改名预填与未知接收器绑定自动填写
前端设计系统与偏好存储 MUST 提供纯本地离线、零网络符号的 `Sendable` 设备型号识别引擎（`DeviceNameRecognizer`）及默认开启且向后兼容解码的 `autoRecognizeDeviceNames` 开关与 `recognizedHardwareNames` 持久化字典。未设置手动别名且开关开启时，主面板、菜单栏、通知与小组件 MUST 自动消解蓝牙协议槽位后缀、芯片前缀及冗余接收器尾缀，并利用 `SPBluetoothDataType` 无歧义 `0xVID:0xPID` 补全双/三模接收器型号。进入 `AppleGlassDeviceCard` 原位改名或渲染 `ReceiverCandidateRow` 时，输入框 MUST 自动预填识别型号并提供一键回填按钮，绑定时同步写入自定义规则。

#### Scenario: 蓝牙协议后缀清理、跨通道 VID:PID 型号关联与个性化名称保护
- **WHEN** `autoRecognizeDeviceNames == true` 且未配置手动别名，系统采集到蓝牙名称为 `AULA-S99-5.2-1`（`SPBluetoothDataType` 携带 `0x1A2C:0x7FFF`）与 `EDIFIER W820NB 双金标版` 的设备，同时未知 2.4G 扫描器发现原始 USB 描述符为 `2.4G Wireless Device` 的 `0x1A2C:0x7FFF` 接收器
- **THEN** 蓝牙键盘与 `0x1A2C:0x7FFF` 候选接收器均被自动识别为 `AULA S99`，而 `EDIFIER W820NB 双金标版` 保持原名不被截断或篡改；当用户设置手动自定义别名后，手动别名始终优先于自动识别名称

#### Scenario: 原位内联改名与未知 2.4G 接收器扫描行自动预填设备名并支持一键回填
- **WHEN** 用户在未设置手动别名的设备卡片上触发原位内联改名，或在 `ReceiverScannerSettingsSection` 中扫描到候选接收器字节条目
- **THEN** `AppleGlassDeviceCard` 的内联输入框与 `ReceiverCandidateRow` 的设备名输入框均自动预填识别出的干净型号名，在用户修改输入内容后仍可通过一键自动识别按钮（`sparkles`）重新填入识别型号，且点击 `绑定` 时将该填写的设备名称持久化至自定义 HID 规则

### Requirement: Liquid Glass 光学表面、液态胶囊电量条与紧凑卡片层级
共享设计系统（`AppleDesignTokens`、`AppleGlassSurface`、`AppleBatteryCapsuleBar`、`AppleGlassDeviceCard`）MUST 提供多层 Liquid Glass 光学质感（对角折射光泽渐变、受光棱镜内描边与液态渐变胶囊填充），并将收起态设备卡片控制在紧凑单圆环高密度布局；展开抽屉 MUST 采用内嵌凹槽托盘展示液态主电量条、毫伏电压、Mac 健康循环或 AirPods 分项条及 24–72h 放电折线；在开启 `Reduce Transparency` 或 `Increase Contrast` 时 MUST 自动降级为不透明语义表面与加粗高对比描边。

#### Scenario: 开启减少透明度与高对比度时自动退去半透明折射光泽
- **WHEN** 系统启用 `Reduce Transparency` 或 `Increase Contrast` 并渲染 `AppleGlassSurface` 与 `AppleBatteryCapsuleBar`
- **THEN** 容器关闭半透明对角折射叠加，切换为不透明系统控件背景色与 `1.0pt` 高对比描边且维持 WCAG AA 对比度

#### Scenario: 全品类 Apple 生态设备识别与精细化硬件图标映射
- **WHEN** 调用 `AppleDesignTokens.isAppleEcosystemDevice(_:)` 与 `AppleDesignTokens.symbolName(for:)` 评估 `AirPods Pro`、`Apple Pencil`、`妙控板` 与 `Mac mini`
- **THEN** `isAppleEcosystemDevice` 对上述全系 Apple 设备均返回 `true`（第三方 `VGN` 2.4G 鼠标返回 `false`），且 `symbolName(for:)` 对 `Apple Pencil` 返回 `\"pencil.and.outline\"`、对 `Mac mini` 返回 `\"macmini.fill\"`

### Requirement: 主面板一体化聚光速览舱与分段筛选整合
当可见设备数量 `>= 4` 时，`MenuBarPopoverView` MUST 将顶部 4 圆环速览带与分类筛选整合进单一 Liquid Glass 聚光速览舱（`overviewDeck`），避免顶栏、圆环框与独立筛选条三层分离堆叠；当可见设备为 `1–3` 台且处于 `.all` 筛选时 MUST 自动收起该速览舱以消除圆环与列表重复，同时顶栏右侧保持单一 `arrow.clockwise`（`⌘R`）刷新按钮与零 `.sheet` 模态架构。

#### Scenario: 多设备模式下聚光速览舱整合 4 圆环与内嵌分段筛选轨
- **WHEN** 可见设备数量 `>= 4` 且用户打开 `MenuBarPopoverView`
- **THEN** 主面板渲染一体化 `overviewDeck`（上层 4 枚联动圆环、下层凹槽分段筛选轨），点击任一圆环立即展开或收起对应设备详情抽屉

### Requirement: 现代 macOS 毛玻璃侧边栏偏好设置与实时菜单栏样式预览
`SettingsView` MUST 采用左侧毛玻璃导航侧边栏（包含通用与外观、菜单栏与通知、采集与 2.4G 扫描、隐私与关于四项带彩色图标徽章的导航页）配合右侧 Liquid Glass 精致分组卡片的现代布局，在菜单栏设置组内提供实时响应当前偏好的菜单栏微缩预览条，并在采集页完整承载零伪造数据的 `ReceiverScannerSettingsSection`。

#### Scenario: 在侧边栏设置中切换菜单栏显示样式并实时联动微缩预览与语言
- **WHEN** 用户在 `SettingsView` 侧边栏切换至「菜单栏与通知」或修改 `OmniL10n` 语言偏好
- **THEN** 右侧分组卡片与菜单栏微缩预览条立即免重启刷新双语文案与布局样式，且 `OmniL10nStore` 同步镜像写入 `ui-language.v1.json`

### Requirement: 三尺寸 Liquid Glass 桌面小组件多布局与无证书沙盒只读同步
`OmniBatteryWidget` MUST 提供 `WidgetLayoutStyle`（`adaptiveBento`、`classicRings`、`telemetrySparklines`）多布局选择：`systemSmall` 支持单设备聚光灯与带单行短名称的 2×2 圆环矩阵，`systemMedium` 支持 2×2 双列四设备 Bento 网格、1×4 横向四圆环带与 3 行折线续航（垂直高度预算 `<= 138pt`），`systemLarge` 支持分耳语义着色微胶囊与只读 72h 放电折线，并在 `.vibrant` / `.accented` 壁纸融合模式下自动退去不透明底色；无证书构建脚本（`install-local.sh` / `release.sh --unsigned`）MUST 注入非受限只读路径异常授权（严禁注入 `com.apple.security.application-groups`）以保障 macOS 15 沙盒小组件实时读取快照。

#### Scenario: 无证书构建为小组件注入安全只读路径授权且保持零受限 App Group 键
- **WHEN** 执行 `./scripts/preflight-release.sh --quick` 或无证书签名构建脚本检查小组件授权配置
- **THEN** 无证书小组件授权包含 `com.apple.security.temporary-exception.files.home-relative-path.read-only` 共享容器只读路径且不包含 `com.apple.security.application-groups`

### Requirement: 零外链静态双语交互式产品官网前端落地页
仓库 MUST 在 `site/` 目录下提供零外部 CDN、零追踪请求的自包含双语（简体中文 / English）Liquid Glass 产品官网前端落地页（含交互式菜单栏弹窗与抽屉模拟器、三尺寸桌面小组件展示、可搜索 2.4GHz 驱动兼容矩阵与一键复制 Homebrew 安装指令），并配备通过 YAML 语法校验的 `.github/workflows/pages.yml` 静态部署工作流。

#### Scenario: 官网落地页离线零外链且工作流通过发布预检
- **WHEN** 审计 `site/` 静态资源外链引用并运行 `./scripts/preflight-release.sh --quick`
- **THEN** `site/index.html`、`site/styles.css` 与 `site/app.js` 不包含任何外部 CDN 脚本或字体请求，且 `.github/workflows/pages.yml` 通过 YAML 预检校验

### Requirement: 系统设置内联原生 Apple 生态设备接入诊断与无线同步引导
应用 MUST 在 `SettingsView` 采集通道页（`channelsTab`）嵌入面向 `Form(.grouped)` 的 `AppleEcosystemSettingsSection(store:l10n:)`，提供「USB 插线时自动开启 iPhone / iPad Wi-Fi 无线同步」持久化开关（默认 `true`，联动 `BatteryDashboardStore.setAutoEnableIOSWiFiSync`）、一键重新检测按钮以及本机已发现 Apple 生态设备的原生分组状态行（区分实时在线、浅休眠缓存、已配对待首次 USB 插线激活 Wi-Fi 同步、蓝牙待机四类状态），支持 `OmniL10n` 中英双语、`useShowcasePreview` 预览清单及 `Reduce Transparency` / `Increase Contrast` 无障碍适配。

#### Scenario: 在设置页切换 iOS Wi-Fi 自动同步开关并展示已配对设备接入状态
- **WHEN** 用户打开 `SettingsView` 采集通道页查看 `AppleEcosystemSettingsSection` 并切换 `autoEnableIosWifiSync` 开关
- **THEN** 组件实时持久化新开关值并调用 `store.setAutoEnableIOSWiFiSync`，同时以当前选定语言清晰渲染已配对 iPhone / iPad / Watch / AirPods 的接入状态与单行操作指引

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
