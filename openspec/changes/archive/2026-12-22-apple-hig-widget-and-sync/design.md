# Design: `apple-hig-widget-and-sync`

## 1. 严格写边界与冻结契约零侵入
- **独占写范围**：
  - `macos/OmniBatteryWidget/OmniBatteryWidget.swift`
  - `macos/Shared/DesignSystem/OmniL10n.swift`
  - `macos/Shared/DesignSystem/AppleDesignTokens.swift`
  - `macos/Shared/DesignSystem/DevicePresentationPreferences.swift`
  - `scripts/install-local.sh`
  - `scripts/release.sh`
  - `scripts/preflight-release.sh`
  - `openspec/changes/apple-hig-widget-and-sync/**`
- **零冲突保证**：完全不触碰 `AppGroupStore.swift`、`UnifiedBatteryModels.swift`、`AppleBatteryComponents.swift`、`macos/OmniBatteryApp/**`、`macos/Tests/**`、`scripts/verify-all.sh` 或 `crates/**`，与并发的 `apple-idevice-wifi-and-cache` 和 `apple-ecosystem-onboarding` 零文件交集。

## 2. 无证书沙盒 Widget 只读穿透与语言文件镜像
- **macOS 15 `amfid` 安全的沙盒只读异常授权**：
  - 在 `scripts/install-local.sh` 与 `scripts/release.sh`（`--unsigned` 分支）生成的 `OmniBatteryWidget.unsigned.entitlements` 中写入：
    - `com.apple.security.app-sandbox = true`
    - `com.apple.security.temporary-exception.files.home-relative-path.read-only = ["/Library/Group Containers/group.com.jingyao.omnibattery/", "/Library/Application Support/OmniBattery/"]`
  - 继续严格禁止在 `--unsigned` 模式注入 `com.apple.security.application-groups`（保留 `release.sh` 的防泄漏断言，并在 `preflight-release.sh` 校验 `.appex` 签名合法与 Hardened Runtime）。Developer ID 签名模式保持原 `OmniBatteryWidget.entitlements` 不变。
- **跨沙盒免 `cfprefsd` 语言镜像 (`OmniL10n.swift`)**：
  - `OmniL10nStore.saveLanguage(_:reloadWidgets:)` 除写入 `UserDefaults(suiteName:)` 与 `.standard` 外，同步向 `AppGroupStore.containerURL().appendingPathComponent("ui-language.v1.json")` 原子写入 `{"schemaVersion": 1, "appLanguage": "<rawValue>"}`（写盘失败静默忽略，不影响单测或预览）。
  - `OmniL10nStore.loadLanguage()` 按顺序读取：(1) `UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)` -> (2) `AppGroupStore.containerURL()/ui-language.v1.json` -> (3) `UserDefaults.standard` -> `.system`。

## 3. 全生态 Apple 设备判定与 SF Symbols 精细化 (`AppleDesignTokens.swift`)
- 新增纯 `Sendable` 函数 `AppleDesignTokens.isAppleEcosystemDevice(_ device: UnifiedDeviceSnapshot) -> Bool`：
  - 当 `device.category` 为 `.mac` / `.phone` / `.tablet` / `.watch` 时返回 `true`；
  - 当 `device.sourceDriver == "macos::ContinuityBLE"` 或 `device.sourceDriver.hasPrefix("idevice::")` 时返回 `true`；
  - 当 `device.displayName`（不区分大小写，兼容 `\u{00A0}`）匹配 `airpods`、`beats`、`powerbeats`、`magic mouse`、`magic keyboard`、`magic trackpad`、`妙控`、`apple pencil`、`homepod` 时返回 `true`。
- 新增 `AppleDesignTokens.symbolName(for device: UnifiedDeviceSnapshot) -> String`（保留既有 `symbolName(for category: DeviceCategory)` 100% 向后兼容）：若名称含 `"pencil"` / `"stylus"` 返回 `"pencil.and.outline"`，若 `.mac` 且名称含 `"mac mini"` 返回 `"macmini.fill"`（Mac Studio 返回 `"macstudio.fill"`），其余委托 `symbolName(for: device.category)`。

## 4. Sonoma / Sequoia 三尺寸 `WidgetKit` 视觉与排版系统 (`OmniBatteryWidget.swift`)
- **Swift 6 严格并发隔离**：
  - `WidgetLayoutStyle`、`WidgetDeviceFocusMode`、`WidgetDeviceEntity`、`OmniBatteryTimelineProvider`、`WidgetHonestyFormatter` 均为无可变全局状态的 `Sendable` 值类型；`OmniBatteryTimelineEntry` 携带预计算好的每台设备只读历史采样字典 `historyByDeviceID: [String: [BatteryHistorySample]]` 与保守续航预测 `estimatesByDeviceID: [String: DischargeEstimate]`（在 `timeline`/`snapshot` 中通过 `BatteryHistoryStore(autoPersist: false)` 只读加载，避免在 `@MainActor` `View.body` 内做磁盘 I/O！）。
- **三种可选布局风格 (`WidgetLayoutStyle`, 默认 `.adaptiveBento`)**：
  1. **`systemSmall`（预算约 `155×155pt`）**：
     - 当 `layoutStyle != .classicRings` 且可见设备仅 `1` 台时：渲染 **Hero 单设备聚光灯卡**（顶部 `52pt` 圆环 + 右侧大号圆体等宽百分比，中部完整设备名，底部 AirPods `L/R/盒` 微胶囊或总线+状态胶囊；若有 `>= 2` 个历史采样点则在底部嵌 `14pt` 高 `AppleBatterySparkline`）。
     - 当可见设备 `>= 2` 台（或强制 `.classicRings`）时：渲染 **2×2 圆环矩阵**（每格 `38pt` 圆环 + `10.5pt` 等宽百分比 + `8.5pt` 单行截断短设备名如 `VGN Mouse` / `S99` / `iPhone`，彻底解决多把键鼠同图标无法区分的痛点；空槽采用极低对比虚线圈占位）。
  2. **`systemMedium`（内容预算高度 `<= 138pt`，兼顾 `PingFangSC` `1.40x` 行高）**：
     - `.adaptiveBento`（默认）：`<= 2` 台设备时使用舒展单列行（可附迷你折线图）；`>= 3` 台设备时切换 **2×2 双列 Bento 紧凑卡片网格**（同屏容纳 **4 台设备**，每张卡片高 `~50pt`，左侧 `28pt` 圆环、中部设备短名与状态/分耳摘要、右侧等宽百分比，总垂直占用 `header 18pt + 2×50pt + spacing 10pt = 128pt <= 138pt`）。
     - `.classicRings`：**Apple 原生 1×4 横向四圆环带**（顶部精简标题栏 + 横向 4 列等宽圆环柱，每列 `42pt` 圆环 + 单行设备名 + 等宽百分比 + 状态微标）。
     - `.telemetrySparklines`：**3 行放电趋势列表**（每行右侧在百分比旁内联渲染 `42×14pt` `AppleBatterySparkline` 及保守剩余时间如 `~14h`）。
  3. **`systemLarge`（内容预算高度 `<= 344pt`）**：
     - 顶部 Control Center 状态摘要栏（左侧标题与筛选胶囊，右侧在线/充电中/低电摘要微胶囊）；
     - 最多 `6–7` 行高信息密度卡片：对分体耳机（`parts != nil`）直接渲染语义着色的 `L` / `R` / `盒` 微胶囊（低电 `<= 20%` 自动橙/红高亮），对有放电历史点的设备在右侧展示紧凑 `46×15pt` `AppleBatterySparkline` + 预计剩余续航标签。
- **macOS 桌面失焦 Vibrant 模式与无障碍全兼容**：
  - 读取 `@Environment(\.widgetRenderingMode)`：当 macOS 桌面将非活跃小组件切至 `.vibrant` 或 `.accented` 壁纸融合模式时，自动关闭自定义深浅底色填充与彩色阴影，改用透明层次描边与 `.widgetAccentable()` 标记核心电量环弧度，杜绝桌面小组件退后台时变成灰白死块；`.fullColor` 模式下继续完整支持 `accessibilityReduceTransparency` 与 `colorSchemeContrast == .increased`。
