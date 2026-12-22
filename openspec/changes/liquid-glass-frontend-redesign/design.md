# Design: `liquid-glass-frontend-redesign`

## 1. 并发隔离、线程安全与冻结契约边界
- **Swift 6 严格并发隔离**：
  - `AppleDesignTokens`、`PopoverDensityPlanner`、`MenuBarLayoutPlanner`、`OmniL10nStore`、`BatterySparklineGeometry`、`BatterySparklineFormatter`、`WidgetHonestyFormatter`、`WidgetLayoutStyle` 均保持无全局可变状态的纯 `Sendable` 类型，可从 `@MainActor` 视图与非隔离 `WidgetKit` `TimelineProvider` 安全调用。
  - `MenuBarPopoverView`、`SettingsView`、`ReceiverScannerSettingsSection`、`UnknownDeviceScanSheet`、`AppleGlassDeviceCard`、`OmniBatteryWidgetEntryView` 均遵循 SwiftUI `View` `@MainActor` 隔离；`OmniBatteryTimelineProvider` 在后台构建 `OmniBatteryTimelineEntry` 时通过 `BatteryHistoryStore(autoPersist: false)` 预加载只读历史轨迹与 `DischargeEstimate`，禁止在 `@MainActor` 渲染阶段执行同步磁盘 I/O。
- **冻结契约零侵入**：`UnifiedBatteryModels.swift`、`AppGroupStore.swift`、`omnibattery_core.h`、`Cargo.toml`、`deny.toml`、`macos/project.yml` 保持 100% 原样只读；XcodeGen `sources: [Shared, OmniBatteryApp]` 自动纳入所有 Swift 改动。

## 2. Liquid Glass 光学材质与紧凑信息密度体系
- **光学表面分层 (`AppleGlassSurfaceStyle`)**：
  - `.card`：底层 `.ultraThinMaterial` + 对角折射光泽 `liquidGlassSheenGradient`（左上微亮高光向右下柔和过渡）+ 顶部受光棱镜描边 `liquidGlassRimGradient`（悬停或展开时边缘亮度与阴影微升）。
  - `.recessed`：用于内嵌遥测抽屉、分段筛选槽、原始十六进制报文槽与隐藏设备托盘，采用 `.thinMaterial` 微沉暗化底色与内凹细描边，强化前景卡片与凹槽托盘的纵深对比。
  - `.pill` / `.elevated`：用于悬浮提示横幅、侧边栏激活项与微胶囊标签。
  - **无障碍降级不变量**：当 `accessibilityReduceTransparency == true` 时关闭全部半透明折射叠加，回退至不透明 `controlBackgroundColor` / `windowBackgroundColor`；当 `colorSchemeContrast == .increased` 时描边加粗至 `1.0pt` 并提升次级文本不透明度。
- **液态胶囊进度条 (`AppleBatteryCapsuleBar`)**：
  - 采用水平语义液态渐变 `AppleDesignTokens.liquidBatteryGradient(for: tint, colorScheme:)` 配合顶部 `32%` 高度弯月面高光带与末端柔和圆角，支持冷启动 `!hasKnownReading` 中性零填充轨道。
- **高密度 `AppleGlassDeviceCard`**：
  - 收起态内边距收紧至 `horizontal: 10pt, vertical: 6.5pt`（圆环直径 `33pt`，线宽 `3.2pt`），列表间距收紧至 `5.5pt`，外框边距收紧至 `12pt`，单屏轻松容纳 5–6 台设备且零局促感。
  - 展开抽屉采用内嵌凹槽 Liquid Glass 托盘：顶部展示液态胶囊主电量条 + 实时电压/功率摘要，中部按设备类型展示 Mac 健康度三联微卡或 AirPods 分项液态条及 72h `AppleBatterySparkline`，底部收纳快捷操作胶囊与驱动标识。

## 3. 主面板顶部层级重构 (`MenuBarPopoverView`)
- **消除三层分离堆叠**：
  - 顶栏 `headerBar` 右侧严格保留刷新按钮 `arrow.clockwise` (`⌘R`)（当 `visibleDevices.count >= 4` 时左侧标题区仅展示精简在线数与告警微标，不再堆叠冗余说明；且用户可通过状态偏好折叠/展开聚光速览舱）。
  - 当 `PopoverDensityPlanner.shouldShowFeaturedRings(visibleDeviceCount:)` 为 `true`（`>= 4` 台）时，将 4 圆环速览带与分类筛选整合进同一个 **Liquid Glass 聚光速览舱 (`overviewDeck`)**：上部为 4 枚紧凑联动圆环（点击即展开对应设备并高亮选中态底托），下部通过 `0.5pt` 光泽分割线无缝衔接凹槽式分段筛选轨（仅展示精简分类名与等宽计数，低电量筛选项高亮语义橙色）。
  - 当可见设备为 `1–3` 台且处于 `.all` 筛选时，自动收起整个 `overviewDeck`，直接呈现紧凑设备卡片列表，彻底消除圆环与列表的双重重复。

## 4. 现代 macOS 侧边栏设置与三尺寸 WidgetKit 同步
- **侧边栏 `SettingsView` (`600×500pt`)**：
  - 左侧 `172pt` 通透毛玻璃导航栏：顶部展示应用徽标、名称与版本号胶囊，中部提供 4 个带圆角彩色 SF Symbol 图标徽章的导航项（`通用与外观`、`菜单栏与通知`、`采集与 2.4G 扫描`、`隐私与关于`），底部展示当前活跃外设状态胶囊。
  - 右侧滚动详情区：采用 `LiquidSettingsCard` 精致圆角分组卡片替代生硬长表单，在「菜单栏与通知」页内嵌实时响应当前配置的 **菜单栏样式微缩预览条**，在「采集与 2.4G 扫描」页无缝承载升级后的 `ReceiverScannerSettingsSection`。
- **三尺寸 Liquid Glass `OmniBatteryWidget` 与沙盒只读桥**：
  - `scripts/install-local.sh` 与 `scripts/release.sh` 的无证书 Widget 授权文件注入 `com.apple.security.temporary-exception.files.home-relative-path.read-only`（仅放行 `/Library/Group Containers/group.com.jingyao.omnibattery/` 与 `/Library/Application Support/OmniBattery/`，零 `application-groups` 防 `amfid`），配合 `OmniL10nStore` `ui-language.v1.json` 镜像解决沙盒快照与双语实时同步。
  - 支持 `WidgetLayoutStyle`（`adaptiveBento` / `classicRings` / `telemetrySparklines`）、`systemSmall` 单设备聚光灯与带短名 2×2 圆环、`systemMedium` `<= 138pt` 2×2 四卡 Bento / 1×4 四圆环带 / 3 行折线续航、`systemLarge` 分耳语义胶囊与 72h 折线，以及 `@Environment(\.widgetRenderingMode)` 壁纸融合降级。

## 5. 零外链静态产品官网落地页 (`site/` + `.github/workflows/pages.yml`)
- 在 `site/` 下构建纯原生 HTML5 + CSS3 Liquid Glass + Vanilla ES Module 静态官网（`index.html`、`styles.css`、`app.js`、`assets/app-icon.png`），零外部字体/脚本请求、原生中英双语实时切换、可点击交互的菜单栏弹窗与抽屉模拟器、三尺寸桌面小组件展示、可搜索 37+ 厂商 2.4GHz 驱动矩阵与一键复制 Homebrew Cask 命令；配套 `.github/workflows/pages.yml` 支持推送到 `main` 时自动发布 GitHub Pages，且完全隔离于 macOS 编译产物之外。
