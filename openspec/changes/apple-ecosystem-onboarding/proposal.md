# Proposal: Zero-TCC Apple Ecosystem Device Discovery, Accessory Taxonomy Fix & Native Settings Onboarding

## Why
在本机 Mac mini M4（`鏡妖的Mac mini`）真机环境实测发现，用户真实的 Apple 生态设备（`鏡妖的iPhone` `iPhone14,3`、`鏡妖的iPad Air` `iPad13,16`、`鏡妖的Apple Watch`、`鏡妖的AirPods Pro` `0x004C:0x200E`、`Apple Pencil` `0x004C:0x014C`）虽然均已同本机完成系统级蓝牙或 `CoreDevice` 配对，但在当前客户端体验中存在三处断层：
1. **缺少可见的配对设备引导与状态诊断**：用户打开「偏好设置 → 采集通道」时看不到本机已配对的 iPhone / iPad / Watch / AirPods 清单，也无从知晓某台已配对 iPhone 为何尚未通过 Wi-Fi Sync 上报电量（仅差首次 USB 插线自动置位 `EnableWifiConnections`）。
2. **`Apple Pencil` 类别误判**：macOS `SPBluetoothDataType` 将 `Apple Pencil`（`0x004C:0x014C`）上报为 `device_minorType = "Keyboard"`，导致 `SystemBTCollector` 将手写笔误判为 `.keyboard`（渲染成键盘图标）。
3. **头戴式 AirPods Max / Beats 在 L0 + L1 双通道开启时产生重复卡片**：`BatteryDashboardStore.findMatchingIndex` 仅对 `.earbuds` 做了 `macos::ContinuityBLE` 同族折叠，未覆盖 `.headset`（如 `AirPods Max`、`Beats Studio Pro`、`Beats Solo 4`），且合并时未利用 L1 广播补齐 L0 缺失的充电盒电量或充电状态。

## What Changes
- **归属并行泳道（OWNERS.md）**：**Lane C (`lane-c-macos-power-bt-store`) + Settings Onboarding UI Slice** — 严格独占可写范围：`macos/OmniBatteryApp/{Bridge,Collectors,Store}/**`、`macos/OmniBatteryApp/Views/{SettingsView.swift,AppleEcosystemSettingsSection.swift}`、`macos/Tests/OmniBatteryBehaviorTests.swift`、`scripts/verify-all.sh` 与 `openspec/changes/apple-ecosystem-onboarding/**`。
- 新增 `macos/OmniBatteryApp/Collectors/AppleEcosystemDiscovery.swift`：在零 TCC 弹窗、零外网符号前提下，通过 `<= 2.5s` 超时守卫整合 `xcrun devicectl list devices --json-output`（无 Xcode 环境静默降级）与 `SPBluetoothDataType` 已配对/未连接 Apple 第一方设备（`0x004C` 及 iPhone / iPad / Apple Watch / AirPods / Beats / Magic 外设 / Apple Pencil），并与活跃 `UnifiedSnapshot` + Rust `idevice_status` 对账生成清晰的接入状态（`liveOnline` / `sleepingCached` / `needsFirstUsbWifiSync` / `bluetoothStandby`）。
- 修复 `SystemBTCollector.swift` 中 `Apple Pencil` 被 `minorType = "Keyboard"` 误归类为 `.keyboard` 的缺陷（显式优先识别 `pencil` / `stylus` 为 `.other`），并升级 `BatteryDashboardStore.mergeAndDeduplicate` 使 `ContinuityBLE` 同时支持 `.earbuds` 与 `.headset`（AirPods Max / Beats）跨通道单卡折叠与 `parts.case` 互补补全。
- 在 `RustCoreBridge.swift` 与 `BatteryDashboardStore.swift` 接入 `ideviceCachePath`、`autoEnableIosWifiSync`、`queryIDeviceStatus()` 与 `setAutoEnableIOSWiFiSync(_:)`（当并发泳道尚未合入时对未知 JSON action 优雅降级）。
- 新增面向 `Form(.grouped)` 的 `macos/OmniBatteryApp/Views/AppleEcosystemSettingsSection.swift` 并嵌入 `SettingsView.channelsTab`，提供原生系统设置风格的 Apple 生态设备清单、接入就绪角标、USB 自动开启 Wi-Fi 同步开关与一键重新检测。

## Non-goals
- **严禁越界修改**：严禁触碰 `crates/**`、`macos/Shared/**`、`macos/OmniBatteryWidget/**`、`macos/OmniBatteryApp/Views/MenuBarPopoverView.swift`、`macos/OmniBatteryApp/Views/UnknownDeviceScanSheet.swift`、`scripts/{install-local,release,preflight-release}.sh` 或任何冻结契约文件。
- 不触发任何蓝牙/本地网络 TCC 弹窗，不引入任何 `URLSession` / `CFNetwork` / `nw_connection` 符号。
