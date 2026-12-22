# Implementation Tasks: `apple-hig-widget-and-sync`

- [ ] **T1 — 校验 OpenSpec 变更包与写边界确认** (`openspec/changes/apple-hig-widget-and-sync/**`)
  - 在独立 Worktree `../OmniBattery-worktrees/apple-hig-widget-and-sync` 执行 `openspec status --change apple-hig-widget-and-sync` 与 `openspec validate --all --strict` 确认零错误。
- [ ] **T2 — 打通无证书沙盒小组件只读授权与 `OmniL10nStore` 语言文件镜像** (`scripts/install-local.sh`, `scripts/release.sh`, `scripts/preflight-release.sh`, `macos/Shared/DesignSystem/OmniL10n.swift`)
  - 在 `scripts/install-local.sh` 与 `scripts/release.sh` 的 `UNSIGNED_WIDGET_ENT` 中加入 `com.apple.security.temporary-exception.files.home-relative-path.read-only`（放行 `/Library/Group Containers/group.com.jingyao.omnibattery/` 与 `/Library/Application Support/OmniBattery/`），保持零 `com.apple.security.application-groups` 防 `amfid` 守卫，并在 `preflight-release.sh` 验证无证书 `.appex` 签名与只读异常键。
  - 在 `OmniL10nStore` 增加 `AppGroupStore.containerURL()/ui-language.v1.json` 原子写入与读取回退。
- [ ] **T3 — 升级全生态 Apple 设备筛选断言与硬件图标映射** (`macos/Shared/DesignSystem/AppleDesignTokens.swift`, `macos/Shared/DesignSystem/DevicePresentationPreferences.swift`)
  - 新增 `AppleDesignTokens.isAppleEcosystemDevice(_:)` 与 `AppleDesignTokens.symbolName(for device: UnifiedDeviceSnapshot)`（保持原 `symbolName(for category:)` 签名不变），并接入 `DeviceFilterCategory.appleEcosystem`。
- [ ] **T4 — 重构 Sonoma / Sequoia 三尺寸 `OmniBatteryWidget` 视觉、折线图与 Vibrant 模式** (`macos/OmniBatteryWidget/OmniBatteryWidget.swift`)
  - 在 `OmniBatteryWidgetConfigurationIntent` 新增 `WidgetLayoutStyle`（`adaptiveBento` / `classicRings` / `telemetrySparklines`，提供向后兼容默认初始化参数），并在 `OmniBatteryTimelineProvider` 中通过只读 `BatteryHistoryStore(autoPersist: false)` 预加载放电历史点与 `DischargeSlopeEstimator` 续航估算。
  - 实现 `systemSmall` 单设备聚光灯 Hero 卡 + 多设备带短名 2×2 圆环、`systemMedium` 2×2 双列四卡 Bento / 1×4 横向四圆环带 / 3 行折线续航列表（严格校准 `PingFangSC` `<= 138pt` 垂直高度）、`systemLarge` 分体耳机 `L/R/盒` 语义着色微胶囊 + 72h 迷你放电折线，以及 `@Environment(\.widgetRenderingMode)`（`.vibrant` / `.accented` + `.widgetAccentable()`）、`Reduce Transparency`、`Increase Contrast` 与 100% `///` DocC 注释。
- [ ] **T5 — 跑通 7/7 Presubmit、无证书打包预检与独立只读审查** (`./scripts/verify-all.sh`, `./scripts/preflight-release.sh --quick`)
  - 执行 `./scripts/verify-all.sh`（7/7 EXIT 0）与 `./scripts/preflight-release.sh --quick`（含 `release.sh --check-config --self-test`），清理临时 `macos/build`、`macos/OmniBattery.xcodeproj` 与 `dist/`。
  - 核验 `git diff --name-only main...HEAD` 100% 严格位于本泳道独占写范围内且零冻结契约改动。
  - 完成独立只读审查（0 P0 / 0 P1），提交至 `antigravity/feat/apple-hig-widget-and-sync`（**切勿自行 merge `main`**）并在 GemBridge `collab_board(scope="project:omnibattery", kind="done")` 登记交付。
