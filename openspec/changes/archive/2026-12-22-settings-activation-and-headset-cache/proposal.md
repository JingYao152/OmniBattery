# Proposal: LSUIElement Settings Window Frontmost Activation & Wireless Headset Disconnect Battery Retention

## Why
在本机 Mac mini M4（`macOS 15.8.1 Sequoia`）真机运行与系统统一日志（`log show`）取证中，确认影响核心可用性的两项缺陷：
1. **偏好设置窗口无法打开并置顶（AppKit `LSUIElement` 焦点隔离缺陷）**：`OmniBattery.app` 作为 `LSUIElement = true`（`.accessory` 激活策略、无主菜单栏与 Dock 图标）的菜单栏应用，其 `MenuBarExtra(.window)` 运行于非激活面板（`NSApp.isActive == false`）。点击底栏 `SettingsLink` 时，AppKit 实测抛出 `Window <SwiftUI.AppKitWindow> ordered front from a non-active application and may order beneath the active application's windows`，导致偏好设置窗口被压在前台应用窗口下方不可见、无法跨全屏 Space 唤起，且菜单栏弹窗未自动收起、`⌘,` 快捷键在无输入框聚焦时亦无法稳定触发。
2. **无线蓝牙与 2.4G 耳机掉线/待机/多点切换时电量卡片消失（零缓存蒸发与 `powerd` 通知缺口）**：
   - 真机逆向 `/System/Library/CoreServices/powerd.bundle/powerd` 与 `NotificationCenter` 日志确证：macOS 15 蓝牙耳机（如 `EDIFIER W820NB 双金标版` `CC:14:BC:D0:62:47`）电量刷新与重连时，`powerd` 实际广播 `com.apple.system.accpowersources.timeremaining` 与 `com.apple.system.accpowersources.attach`，而 `MacPowerCollector` 此前仅监听 `.source` 与 `.percent`；同时 `pmset -g accps` 及部分重连瞬间会出现中文设备名被置空（仅余 `Accessory Identifier = CC:14:BC:D0:62:47`）或 `system_profiler` 瞬时超时的情况。
   - 更关键的是，不同于 2.4G HID 键鼠拥有 `hid-cache.v1.json`，Swift 侧蓝牙耳机/分体耳机（`SystemBTCollector` / `ContinuityBLECollector`）与 2.4G 外部耳机桥（`HeadsetCLIBridge` 返回 `BATTERY_UNAVAILABLE`）在 `BatteryDashboardStore` 中完全无状态：一旦耳机因蓝牙双设备多点抢占 HFP、静置自动休眠、放回充电盒或短暂断连而缺席单次采样，耳机卡片与最后已知电量即被瞬间抹除，导致用户“掉线看不到电量”。

## What Changes
- **归属并行泳道（OWNERS.md）**：**Lane C (`lane-c-macos-power-bt-store`) + Lane D (`lane-d-apple-hig-experience`)** — 独占可写范围：`macos/OmniBatteryApp/OmniBatteryApp.swift`、`macos/OmniBatteryApp/Views/{SettingsWindowController,MenuBarPopoverView}.swift`、`macos/OmniBatteryApp/Collectors/{MacPowerCollector,SystemBTCollector,HeadsetCLIBridge}.swift`、`macos/OmniBatteryApp/Store/{PeripheralBatteryCacheStore,BatteryDashboardStore}.swift`、`macos/Shared/DesignSystem/AppleBatteryComponents.swift`、`macos/Tests/OmniBatteryBehaviorTests.swift`、`scripts/verify-all.sh` 与 `openspec/changes/settings-activation-and-headset-cache/**`。
- **确定性 AppKit 偏好设置窗口控制器（`SettingsWindowController.swift`）与全入口打通**：
  - 新增 `@MainActor final class SettingsWindowController`，使用原生 `NSWindow` + `NSHostingController(rootView: SettingsView(store:))` 单例复用管理偏好设置窗口（支持跨 Space `moveToActiveSpace` + `fullScreenAuxiliary`、中英双语动态窗口标题、最小化自动还原）。
  - 打开偏好设置时先收起 `MenuBarExtra` 浮动弹窗（严格保留 `NSStatusBarWindow` 顶栏状态项图标），再执行 `NSRunningApplication.current.activate` + `NSApp.activate()` + `makeKeyAndOrderFront(nil)` + `orderFrontRegardless()` 确保 100% 置顶可见；替换 `MenuBarPopoverView` 底栏失效的 `SettingsLink`，并在 `PopoverKeyboardMonitor` 补齐 `⌘,` 快捷键响应、在 `AppDelegate` 补齐双击应用重开（`applicationShouldHandleReopen`）唤起偏好设置。
- **补齐 `powerd` 四通道配件通知与蓝牙 MAC 双索引元数据容错（`MacPowerCollector.swift`、`SystemBTCollector.swift`、`HeadsetCLIBridge.swift`）**：
  - 在 `MacPowerCollector` 订阅完整 4 条配件电源 Darwin 通知：`com.apple.system.accpowersources.{attach,source,percent,timeremaining}`。
  - 在 `SystemBTCollector` 建立按规范化 MAC（`bt:xx:xx:xx:xx:xx:xx`）与无歧义名称的双索引蓝牙元数据字典（同时提取当前 `device_connected` 在线连接集合与 `device_not_connected` 已配对集合），缓存最近一次成功解析的元数据抵御 `system_profiler` 瞬时超时；当 `IOPowerSources` 条目 `Name` 为空时自动通过 `Accessory Identifier` MAC 回填真实蓝牙设备名与耳机/键盘类别。
  - 在 `HeadsetCLIBridge` 新增 `collectWithPresence(enabled:)`，识别 2.4G USB 耳机接收器在线但耳机待机（`BATTERY_UNAVAILABLE`）的浅休眠存在信号。
- **新增无线耳机与蓝牙外设持久化电量缓存（`PeripheralBatteryCacheStore.swift` & `BatteryDashboardStore.swift`）**：
  - 在 `AppGroupStore.containerURL()/peripheral-cache.v1.json` 原子持久化无线音频与蓝牙外设的最后已知电量与分耳 `EarbudParts`（72h TTL 淘汰、60s 无变化写盘节流、损坏 JSON 优雅自愈）。
  - 实现三态断连保留状态机：(1) 蓝牙 ACL 仍处于 `device_connected`（如多点切换短暂丢失 HFP 电量帧）时，`<= 300s` 维持 `.online`、`> 300s` 转为 `.asleep` 浅休眠缓存；(2) 2.4G `headsetcontrol` 接收器在位但耳机待机时转为 `.asleep`；(3) 蓝牙真正断连（且未被系统取消配对）时保留卡片并转为 `.offline` 离线缓存（`> 3600s` 置 `isStale = true`、自动清除历史充电态防假闪电、排在在线设备下方），并在 `AppleGlassDeviceCard` 为分体耳机离线/浅休眠副标题补齐缓存状态与相对账龄展示。

## Non-goals
- **严禁越界修改冻结契约**：不修改 `crates/**`、`macos/Shared/UnifiedBatteryModels.swift`、`macos/Shared/AppGroupStore.swift`、`macos/project.yml`、`Cargo.toml`、`deny.toml` 或 `macos/OmniBatteryWidget/**`。
- 不在默认 L0 模式下初始化 `CBCentralManager`（保持零蓝牙/输入监控 TCC 弹窗），不引入任何外网网络符号或第三方动态库。
