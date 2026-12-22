# Implementation Tasks: `apple-ecosystem-onboarding`

- [ ] **T1 — 校验 OpenSpec 变更包与写边界确认** (`openspec/changes/apple-ecosystem-onboarding/**`)
  - 在独立 Worktree `../OmniBattery-worktrees/apple-ecosystem-onboarding` 执行 `openspec status --change apple-ecosystem-onboarding` 与 `openspec validate --all --strict` 确认零错误。
- [ ] **T2 — 实现零权限 `AppleEcosystemDiscovery` 及配件分类/折叠修复** (`macos/OmniBatteryApp/Collectors/AppleEcosystemDiscovery.swift`, `macos/OmniBatteryApp/Collectors/SystemBTCollector.swift`, `macos/OmniBatteryApp/Store/BatteryDashboardStore.swift`)
  - 新建 `AppleEcosystemDiscovery.swift`：实现 `devicectl --json-output`（`<= 2.5s` 超时、无 Xcode 环境静默降级、临时文件自动清理）与 `SPBluetoothDataType`（兼容 `\u{00A0}` 不换行空格与 `0x004C` Vendor ID）纯确定性解析器及 `reconcileAppleInventory` 四态对账函数。
  - 修复 `SystemBTCollector.swift` 中 `Apple Pencil`（`minorType = "Keyboard"`）被误归为 `.keyboard` 的问题。
  - 升级 `BatteryDashboardStore.mergeAndDeduplicate` 支持 `.earbuds` 与 `.headset`（AirPods Max / Beats）的 L0 + L1 `ContinuityBLE` 单卡折叠及 `parts.case` 充电盒电量互补继承。
- [ ] **T3 — 打通 `RustCoreBridge` 前向兼容接口与 `AppleEcosystemSettingsSection` 原生设置 UI** (`macos/OmniBatteryApp/Bridge/RustCoreBridge.swift`, `macos/OmniBatteryApp/Store/BatteryDashboardStore.swift`, `macos/OmniBatteryApp/Views/AppleEcosystemSettingsSection.swift`, `macos/OmniBatteryApp/Views/SettingsView.swift`)
  - 在 `RustCoreBridge` 注入 `ideviceCachePath` 与 `autoEnableIosWifiSync`（默认 `true`），封装 `queryIDeviceStatus()` 与 `setAutoEnableIOSWiFiSync(_:)`（未知 action 安全回退）。
  - 新建 `AppleEcosystemSettingsSection.swift` 并嵌入 `SettingsView.channelsTab`，完整支持中英双语、Showcase 预览、无障碍高对比与 100% `///` DocC 注释。
- [ ] **T4 — 注册单测门禁、跑通 7/7 Presubmit 与独立只读审查** (`macos/Tests/OmniBatteryBehaviorTests.swift`, `scripts/verify-all.sh`)
  - 将 `AppleEcosystemDiscovery.swift` 加入 `scripts/verify-all.sh` 步骤 `[6/7]` 编译列表，并在 `OmniBatteryBehaviorTests.swift` 新增覆盖 `devicectl` + `SPBluetoothDataType`（含 `Apple\u{00A0}Watch` 与 `Apple Pencil`）对账、AirPods L0/L1 `parts.case` 互补合并及 `autoEnableIosWifiSync` 状态同步的行为测试。
  - 执行 `./scripts/verify-all.sh` 确保 7/7 EXIT 0（清理临时 `macos/build` 与 `macos/OmniBattery.xcodeproj`），核验零越界修改。
  - 完成独立只读审查（0 P0 / 0 P1），提交至 `antigravity/feat/apple-ecosystem-onboarding`（**切勿自行 merge `main`**）并在 GemBridge `collab_board(scope="project:omnibattery", kind="done")` 登记交付。
