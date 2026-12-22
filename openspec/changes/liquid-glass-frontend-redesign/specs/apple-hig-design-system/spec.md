## ADDED Requirements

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
