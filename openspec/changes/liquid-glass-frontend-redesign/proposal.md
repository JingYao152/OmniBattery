# Proposal: Liquid Glass Frontend Redesign Across Menu Bar Popover, Sidebar Settings, WidgetKit & Web Showcase

## Why
当前 `OmniBattery` (`v0.1.2` / `main @ 483905f`) 前端体验存在四项核心提升空间：
1. **卡片边框厚重与留白松散**：`MenuBarPopoverView` 与 `AppleGlassDeviceCard` 的内外留白偏厚重，多设备同屏时单屏容纳密度偏低，且缺少现代 macOS Liquid Glass 的通透折射高光层次与液态胶囊进度质感。
2. **主面板顶部三层堆叠导致视觉冗余**：当可见设备 `>= 4` 台时，顶栏（`headerBar`）、独立 4 圆环大框（`featuredRingsStrip`）与独立带图标横向胶囊筛选条（`categoryFilterStrip`）三层纵向堆叠，既推高首屏高度又与下方设备卡片产生重复干扰。
3. **偏好设置仍停留在传统顶部 `TabView` 表单**：`SettingsView` 采用 `500×510pt` 传统三标签 `TabView`，缺乏现代 macOS 系统设置侧边栏导航、实时菜单栏样式微缩预览与通透分组卡片质感；同时无证书（`install-local.sh` / `--unsigned`）沙盒桌面小组件在 macOS 15 下需通过安全的只读容器异常授权读取实时快照与双语镜像。
4. **缺少产品官网 Web 前端落地页**：仓库尚无面向用户的产品官网 Web 落地页（Landing Page / GitHub Pages），无法在浏览器中直观交互预览 Liquid Glass 菜单栏面板、37+ 套 2.4GHz 厂商 HID 兼容矩阵与一键 Homebrew 安装指引。

## What Changes
- **归属并行泳道（OWNERS.md）**：**Lane D (`lane-d-apple-hig-experience`) + Web Showcase (`site/` + `.github/workflows/pages.yml`) + Unsigned Widget Sync Bridge** — 独占可写范围：
  - `macos/Shared/DesignSystem/{OmniL10n,AppleDesignTokens,AppleBatteryComponents,AppleBatterySparkline,DevicePresentationPreferences}.swift`
  - `macos/OmniBatteryApp/Views/{MenuBarPopoverView,SettingsView,UnknownDeviceScanSheet}.swift`
  - `macos/OmniBatteryWidget/OmniBatteryWidget.swift`
  - `macos/Tests/OmniBatteryBehaviorTests.swift`
  - `scripts/{install-local,release,preflight-release}.sh`
  - `site/**` 与 `.github/workflows/pages.yml`
  - `openspec/changes/liquid-glass-frontend-redesign/**`
- **Liquid Glass 共享光学设计系统**：在 `AppleDesignTokens` 与 `AppleBatteryComponents` 中建立多层折射微光渐变（`liquidGlassSheenGradient`）、棱镜高光内描边（`liquidGlassRimGradient`）、带液面高光弯月面的液态渐变胶囊电量条（`AppleBatteryCapsuleBar`）、紧凑高密度 `AppleGlassDeviceCard`（折叠态约 `44pt`、内嵌凹槽式 Liquid Glass 详情抽屉含液态主电量条/mV/Mac 健康循环/AirPods 分项/72h 放电折线），以及设备级精准 SF Symbols 映射（`symbolName(for device:)`）与全品类 Apple 生态识别（`isAppleEcosystemDevice(_:)`）。
- **重构菜单栏主面板层级关系 (`MenuBarPopoverView`)**：精简模块留白与卡片间距；将 `>= 4` 台设备时的 4 圆环速览带与筛选条整合为单一 **Liquid Glass 聚光速览舱（`overviewDeck`）**（上层 4 枚可点击联动的紧凑圆环 + 下层凹槽分段筛选轨 + 顶栏一键折叠速览开关），`1–3` 台设备保持零重复极简直列卡片，严格维持 `340pt` 零 `.sheet` 模态架构与三级 `Esc` 键盘闭环。
- **升级现代 macOS 侧边栏偏好设置与扫描器 (`SettingsView` + `UnknownDeviceScanSheet`)**：将传统顶部 `TabView` 升级为 `600×500pt` 现代 macOS 毛玻璃侧边栏 + Liquid Glass 精致分组卡片架构（通用与外观、菜单栏与通知含实时菜单栏样式微缩预览、采集与 2.4G 扫描、隐私与关于），同步升级内联接收器扫描器与折叠原始十六进制帧芯片视觉，100% 保持真机零伪造数据契约。
- **桌面三尺寸 Liquid Glass `WidgetKit` 与无证书沙盒只读同步**：新增 `WidgetLayoutStyle`（自适应 Bento / 经典圆环 / 放电趋势），`systemSmall` 支持单设备聚光灯与带短名 2×2 圆环矩阵，`systemMedium` 支持 2×2 双列四设备 Bento 网格、1×4 四圆环带与 3 行折线续航（严格 `<= 138pt` 零裁切），`systemLarge` 集成语义分耳胶囊与只读 72h 放电折线，完整适配 `.vibrant` 壁纸融合模式，并通过 `home-relative-path.read-only` + `ui-language.v1.json` 打通无证书沙盒实时同步。
- **新建零外链产品官网 Web 前端落地页 (`site/` + `.github/workflows/pages.yml`)**：构建纯静态、零外部追踪/零 CDN 依赖的双语交互式 Liquid Glass 产品官网，内嵌可点击展开抽屉的实时菜单栏模拟器、三尺寸 Widget 预览、37+ 驱动家族搜索矩阵与一键复制 Homebrew 安装命令，并附 GitHub Pages 自动部署工作流。

## Non-goals
- **严禁越界修改冻结契约与 Rust 核心**：不修改 `crates/**`、`omnibattery_core.h`、`UnifiedBatteryModels.swift`、`AppGroupStore.swift`、`Cargo.toml`、`deny.toml` 或 `macos/project.yml`。
- **严守隐私与合规红线**：主程序与小组件二进制严格保持 `NETWORK_SYMBOLS_COUNT == 0`、零第三方动态库、零 Input Monitoring TCC 弹窗。
