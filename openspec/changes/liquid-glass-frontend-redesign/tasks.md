# Tasks: `liquid-glass-frontend-redesign`

- [x] 1.1 在 `macos/Shared/DesignSystem/OmniL10n.swift`、`AppleDesignTokens.swift` 与 `DevicePresentationPreferences.swift` 中补齐跨沙盒 `ui-language.v1.json` 双语镜像、Liquid Glass 折射渐变与棱镜描边设计令牌、液态电池渐变、全品类 `isAppleEcosystemDevice(_:)` 识别与设备级 `symbolName(for device:)` 图标映射。
- [x] 1.2 重构 `macos/Shared/DesignSystem/AppleBatteryComponents.swift` 与 `AppleBatterySparkline.swift`：升级多层光学 `AppleGlassSurface`、液面弯月面高光 `AppleBatteryCapsuleBar`、紧凑高密度 `AppleGlassDeviceCard`（保留 100% 向后兼容初始化参数与原位内联改名）及凹槽式展开遥测抽屉。
- [x] 2.1 重构 `macos/OmniBatteryApp/Views/MenuBarPopoverView.swift`：精简模块与列表留白，将 `>= 4` 台设备的 4 圆环速览带与分段筛选条整合为一体化 Liquid Glass 聚光速览舱（`overviewDeck`），保留 `340pt` 零 `.sheet` 模态架构与三级 `Esc` 键盘优先级。
- [x] 2.2 重构 `macos/OmniBatteryApp/Views/SettingsView.swift` 与 `UnknownDeviceScanSheet.swift`：将传统顶部 `TabView` 升级为现代 macOS 毛玻璃侧边栏 + Liquid Glass 精致分组卡片架构（含实时菜单栏样式微缩预览与升级版内联 2.4GHz 接收器扫描器）。
- [x] 3.1 重构 `macos/OmniBatteryWidget/OmniBatteryWidget.swift` 并更新 `scripts/install-local.sh`、`scripts/release.sh` 与 `scripts/preflight-release.sh`：打通无证书沙盒只读快照穿透（零 `application-groups`），落地三尺寸 Liquid Glass 小组件（`WidgetLayoutStyle` 单设备聚光灯 / 2×2 双列四卡 Bento / 1×4 四圆环带 / 72h 折线续航 + `.vibrant` 壁纸融合模式）。
- [x] 4.1 新建零外链静态双语交互式产品官网前端落地页 `site/{index.html,styles.css,app.js,assets/app-icon.png}` 与 `.github/workflows/pages.yml` GitHub Pages 部署工作流。
- [x] 5.1 在 `macos/Tests/OmniBatteryBehaviorTests.swift` 新增双语文件镜像、全品类 Apple 生态识别与设备级 SF Symbols 映射行为单测，并在隔离 Worktree 内完整跑通 `./scripts/verify-all.sh`（7/7 EXIT 0）与 `./scripts/preflight-release.sh --quick`。
