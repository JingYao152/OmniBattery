# Implementation Tasks: `native-settings-receiver-scanner`

- [x] **T1 — 建立并严格校验 OpenSpec 变更包** (`openspec/changes/native-settings-receiver-scanner/**`)
  - 编写 `proposal.md`、`design.md`、`tasks.md` 与 `specs/apple-hig-design-system/spec.md`。
  - 在 Worktree 内执行 `openspec validate --all --strict` 确认零错误通过。
- [x] **T2 — 重构 `UnknownDeviceScanSheet.swift` 并实现 `ReceiverScannerSettingsSection`** (`macos/OmniBatteryApp/Views/UnknownDeviceScanSheet.swift`)
  - 保留 `CandidateBatteryByte`、`UnknownScanPollResult`、`UnknownScanDriver` 与 `UnknownDeviceScanSheet` 原有结构体与初始化签名以保障跨泳道 100% 编译兼容。
  - 彻底移除 92pt 蓝色大圆环、亮绿“零 TCC”胶囊、40pt 蓝底徽章与 1/2/3 步骤说明大框。
  - 实现面向 `Form(.grouped)` 的 `ReceiverScannerSettingsSection(store:preferences:l10n:)`（顶部 `LabeledContent` 扫描控制行、原生候选百分比行 + 默认折叠 `DisclosureGroup` 原始十六进制报文、合并去重的已绑定规则移除行、真机零伪造与 Showcase 演示入口、完整双语、`Reduce Transparency` / 高对比适配与 100% `///` DocC 注释）。
  - 将 `UnknownDeviceScanSheet` 同步精简为原生 `Form(.grouped)` 薄封装。
- [x] **T3 — 将 `ReceiverScannerSettingsSection` 嵌入设置页采集通道** (`macos/OmniBatteryApp/Views/SettingsView.swift`)
  - 在 `channelsTab` 底部嵌入 `ReceiverScannerSettingsSection(store: store, preferences: preferences, l10n: l10n)`。
  - 微调 `SettingsView` 窗口高度至 `510pt`（`490–520pt` 区间）并补齐 `///` DocC 注释。
- [x] **T4 — 确定性 7/7 门禁验证、独立只读审查与分支提交** (`./scripts/verify-all.sh`)
  - 运行 `./scripts/verify-all.sh` 确认 7/7 EXIT 0，并清理临时 `macos/build` 与 `macos/OmniBattery.xcodeproj`。
  - 核查 `git status` / `git diff --stat` 确保严格零越界修改（仅允许目标 2 个 Swift 文件与本 OpenSpec 变更包）。
  - 启动新上下文独立只读评审子代理验证 0 P0 / 0 P1 后，提交到 `antigravity/feat/native-settings-receiver-scanner` 并在 GemBridge `collab_board(scope="project:omnibattery")` 登记 `done`。
