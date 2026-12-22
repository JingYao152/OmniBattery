# Proposal: Sandboxed Unsigned Widget Sync Bridge, Full Apple Ecosystem Filter & Sonoma/Sequoia WidgetKit Redesign

## Why
在本机 Mac mini M4（`macOS 15 Sequoia`）真机排查与视觉走查中发现两项核心问题：
1. **无证书（`--unsigned` / `install-local.sh` / Homebrew Cask）沙盒小组件无法读取实时快照（P0 断路）**：为规避 macOS 15 `amfid` 对无 Provisioning Profile 的 `com.apple.security.application-groups` 触发 `SIGKILL`，此前 `install-local.sh` 与 `release.sh --unsigned` 为 `OmniBatteryWidgetExtension.appex` 仅保留了裸 `com.apple.security.app-sandbox`。真机实测表明：沙盒扩展中 `containerURL(forSecurityApplicationGroupIdentifier:)` 仍返回 `~/Library/Group Containers/group.com.jingyao.omnibattery`，但 `Data(contentsOf:)` 因 App Sandbox 权限拦截返回 `nil`（且 `cfprefsd` 拒绝未授权 `UserDefaults(suiteName:)`），导致桌面小组件长期停留在空白引导态。同时本机实测确证：在 ad-hoc Hardened Runtime 下为 `.appex` 补充非受限的 `com.apple.security.temporary-exception.files.home-relative-path.read-only`（只读放行 `/Library/Group Containers/group.com.jingyao.omnibattery/` 与 `/Library/Application Support/OmniBattery/`）零 `amfid` 报错且能 100% 读取实时 `snapshot.v1.json`、`device-preferences.v1.json` 与 `battery-history.v1.json`。
2. **Apple 生态筛选遗漏第一方配件，且三尺寸桌面小组件缺少 Apple 原生圆环带、2×2 Bento 四卡与 72h 放电折线图联动**：当前 `.appleEcosystem` / `.appleEcosystemOnly` 仅包含 `Mac/iPhone/iPad/Watch` 而排除了 `AirPods`、`Beats`、`妙控键鼠板` 与 `Apple Pencil`；`systemSmall` 仅 1 台设备时浪费 3 个空圈且多设备无短名称区分；`systemMedium` 仅能显示 3 行列表，缺少 Apple 标志性的 **1×4 横向四圆环带** 与 **2×2 双列四设备 Bento 卡片**；且已落盘的 `BatteryHistoryStore` + `AppleBatterySparkline` 尚未接入桌面小组件，亦未适配 macOS 桌面背景失焦时的 `widgetRenderingMode`（`.vibrant` / `.accented`）单色融合模式。

## What Changes
- **归属并行泳道（OWNERS.md）**：**Lane D (`lane-d-apple-hig-experience`) + Unsigned Widget Signing Bridge** — 严格独占可写范围：`macos/OmniBatteryWidget/OmniBatteryWidget.swift`、`macos/Shared/DesignSystem/{OmniL10n,AppleDesignTokens,DevicePresentationPreferences}.swift`、`scripts/{install-local,release,preflight-release}.sh` 与 `openspec/changes/apple-hig-widget-and-sync/**`。
- **修复无证书沙盒小组件只读快照与双语同步**：在 `scripts/install-local.sh` 与 `scripts/release.sh` 的 `UNSIGNED_WIDGET_ENT` 中加入 `com.apple.security.temporary-exception.files.home-relative-path.read-only`（严格维持零 `com.apple.security.application-groups` 以防 `amfid`），并在 `scripts/preflight-release.sh` 校验；在 `OmniL10nStore`（`OmniL10n.swift`）同步向 `AppGroupStore.containerURL()/ui-language.v1.json` 原子镜像/回退读取语言设置，使无证书沙盒小组件同样免重启实时响应中英切换。
- **补全全品类 Apple 生态识别与手写笔图标**：在 `AppleDesignTokens.swift` 新增 `isAppleEcosystemDevice(_:)`（覆盖 Mac、iPhone、iPad、Apple Watch、AirPods、Beats、妙控鼠标/键盘/触控板、Apple Pencil、`ContinuityBLE` 与 `idevice::*`）以及设备级 `symbolName(for device:)`（对 `Apple Pencil` 返回 `"pencil.and.outline"`），统一接入 `DeviceFilterCategory.appleEcosystem` 与 `WidgetDeviceFocusMode.appleEcosystemOnly`。
- **重构 Sonoma / Sequoia 原生三尺寸 `OmniBatteryWidget`**：
  - 在 `OmniBatteryWidgetConfigurationIntent` 新增 `WidgetLayoutStyle`（`adaptiveBento` 自适应控制中心 [默认]、`classicRings` 经典圆环矩阵、`telemetrySparklines` 放电趋势与续航）；
  - **`systemSmall`**：1 台设备时自动切换 **Hero 单设备聚光灯布局**（`54pt` 大圆环 + 设备名 + 百分比 + 状态/分耳微胶囊 + 可选迷你折线）；2–4 台设备（或 `classicRings`）采用带单行精简短名称的 **2×2 圆环矩阵**；
  - **`systemMedium`**：`adaptiveBento` 采用 **2×2 双列四卡 Bento 网格**（4 台设备同屏零溢出，`<= 2` 台时自动伸展为宽卡片），`classicRings` 提供 **Apple 标志性 1×4 横向四圆环带**，`telemetrySparklines` 提供 **3 行内联 72h `AppleBatterySparkline` + 保守剩余续航**；
  - **`systemLarge`**：集成 AirPods/Beats 分项语义着色微胶囊（`L` / `R` / `盒` 低电橙红高亮）、只读 `BatteryHistoryStore` 72h 迷你放电折线与续航预测，并完整适配 `@Environment(\.widgetRenderingMode)`（桌面壁纸失焦 `.vibrant` / `.accented` 模式自动退去不透明色块）、`Reduce Transparency` 与 `Increase Contrast`。

## Non-goals
- **严禁越界修改**：严禁修改 `crates/**`、`macos/OmniBatteryApp/**`、`macos/Tests/**`、`scripts/verify-all.sh` 或任何冻结契约文件（`AppGroupStore.swift`、`UnifiedBatteryModels.swift`、`macos/project.yml`、`omnibattery_core.h`、`Cargo.toml`）。
