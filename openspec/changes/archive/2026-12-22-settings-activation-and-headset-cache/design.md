# Technical Design: `settings-activation-and-headset-cache`

## 1. Concurrency Isolation & Thread-Safety Invariants (Swift 6 Strict Concurrency)

1. **`@MainActor` UI & Window Coordination (`SettingsWindowController`, `MenuBarPopoverView`, `AppDelegate`)**：
   - `SettingsWindowController` 显式标注 `@MainActor`，持有单一延迟初始化的 `NSWindow` 与 `NSHostingController<SettingsView>`（`window.isReleasedWhenClosed = false`），彻底规避 `LSUIElement = true` 下 SwiftUI `Settings` Scene 在非活跃状态栏面板（`NSApp.isActive == false`）中调用条件式 `orderFront` 导致窗口落于底层或跨 Space 丢失的问题。
   - **安全收起弹窗不误伤状态栏图标**：收起 `MenuBarExtra` 面板时，首先调用视图环境的 `dismiss()`，随后仅对非 `SettingsWindowController` 自身且类名不包含 `"NSStatusBarWindow"` 的浮动面板（如 `_NSPopoverWindow` / `MenuBarExtraWindow`）执行 `orderOut(nil)`，严禁隐藏承载菜单栏图标本身的 `NSStatusBarWindow`。
   - **跨 Space 前台置顶顺序**：先关闭浮动面板，在下一主线程 RunLoop tick（或同步执行链路中）依次调用 `NSRunningApplication.current.activate(options: [.activateAllWindows])`、`NSApp.activate()`、若 `window.isMiniaturized` 则 `window.deminiaturize(nil)`，最后执行 `window.makeKeyAndOrderFront(nil)` 与 `window.orderFrontRegardless()`。
   - **无焦点 `⌘,` 与重开应用兜底**：`PopoverKeyboardMonitor` 在 `.keyDown` 中匹配纯 `.command` 修饰键与 `charactersIgnoringModifiers == ","`（且跳过 IME `hasMarkedText()` 组字态），直接回调 `onOpenSettings`；`AppDelegate` 绑定同一个 `BatteryDashboardStore` 引用并在 `applicationShouldHandleReopen(_:hasVisibleWindows:)` 时唤起 `SettingsWindowController.shared.show(store:)`。

2. **`actor` Collector Enrichment & `powerd` 4-Channel Notifications (`MacPowerCollector`, `SystemBTCollector`, `HeadsetCLIBridge`)**：
   - **`MacPowerCollector`（`actor` + 串行 `DispatchQueue` `PowerNotificationSession`）**：在 `registerAccessoryPowerNotifications()` 中完整注册 macOS 15 `powerd` 配件电源四通道通知：`com.apple.system.accpowersources.attach`、`.source`、`.percent`、`.timeremaining`，所有 token 在 `NSLock` 保护下存取并在 `stop()` 中逐一 `notify_cancel`。
   - **`SystemBTCollector`（`actor`）**：
     - 新增 `Sendable` 值类型 `BluetoothInventorySnapshot`（包含 `byName: [String: ConnectedBluetoothMetadata]`、`byCanonicalID: [String: (name: String, metadata: ConnectedBluetoothMetadata)]`、`connectedCanonicalIDs: Set<String>`、`pairedCanonicalIDs: Set<String>`、`didParseControllerList: Bool`）与 `L0BluetoothCollectionResult`（包含 `devices: [UnifiedDeviceSnapshot]` 与 `inventory: BluetoothInventorySnapshot`）。
     - `actor` 内部维护 `lastKnownInventory: BluetoothInventorySnapshot?`：当 `/usr/sbin/system_profiler SPBluetoothDataType -json`（超时放宽至 `4.5s`）偶发超时或非零退出时，复用上次已验证的 MAC/名称/类别字典用于 `IOPowerSources` 配件类别纠偏与主键归一化（但将 `didParseControllerList` 置 `false` 以禁止误删未配对缓存），杜绝超时瞬间 `bt:<mac>` 突变为 `bt:acc:<uuid>` 或键盘退化为鼠标。
     - 当 `IOPSCopyPowerSourcesByType(4)` 某条配件记录的 `Name` 为空（如部分含中文名称的蓝牙耳机在重连窗口期）但 `Accessory Identifier` 含有合法 12 位十六进制蓝牙 MAC 时，通过 `inventory.byCanonicalID` 自动回填蓝牙显示名称与 `minorType`（`Headset` / `Headphones` -> `.headset`），不再因 `rawName.isEmpty` 直接丢弃。
   - **`HeadsetCLIBridge`（`actor`）**：
     - 保留原 `collect(enabled:)` 签名兼容，新增 `collectWithPresence(enabled:) -> HeadsetCLICollectionResult`：当 `headsetcontrol -o json` 中某台已知 USB 2.4G 耳机接收器返回 `BATTERY_UNAVAILABLE` 或负电量时，不伪造 `0%` 读数，而是将其规范化 ID 记入 `standbyReceiverIDs: Set<String>`，供缓存层识别“接收器在线、耳机待机休眠”。

3. **`@unchecked Sendable` Dual-Lock Atomic Cache (`PeripheralBatteryCacheStore`)**：
   - 采用与 `BatteryHistoryStore` 一致的无死锁双锁顺序（外层 `ioLock` 串行化磁盘原子写入 `Data.write(..., options: .atomic)`，内层 `lock` 保护内存字典 `[String: CachedPeripheralEntry]`），文件存放于 `AppGroupStore.containerURL()/peripheral-cache.v1.json`（Schema Version `1`）。
   - **缓存准入范围**：仅缓存具备真实已知读数（`hasKnownReading == true`）的无线外设（`transport` 为 `.bluetoothClassic`、`.bluetoothLe` 或 `sourceDriver == "external::headsetcontrol"`），排除内置电池/UPS（`mac:*`）、Rust 已有独立缓存的通道（`hub_core::*`、`idevice::*`）以及 Showcase 演示数据。
   - **三段式断连保留与防幽灵淘汰状态机（纯确定性函数，支持离线单测）**：
     - 在线命中时：刷新缓存条目（电量、`voltageMv`、`parts`、名称、类别、时间戳），若内容变化或距上次落盘 `>= 60s` 则原子写盘。
     - 当本轮实时采集中缺席某缓存设备 `entry`（年龄 `age = nowUnix - entry.lastUpdatedUnix`）：
       1. **超期或明确取消配对淘汰**：若 `age > 259_200`（72 小时），或 `inventory.didParseControllerList == true` 且该设备为标准蓝牙 MAC 主键（`bt:xx:xx:xx:xx:xx:xx`）但既不在 `connectedCanonicalIDs` 也不在 `pairedCanonicalIDs`（用户已在系统蓝牙设置中忽略/移除该设备），则立即从缓存剔除，绝不残留幽灵卡片。
       2. **蓝牙 ACL 仍在线（如双设备多点通话短暂剥离 HFP 电量服务）**：若 `inventory.connectedCanonicalIDs.contains(entry.id)`，保留最后已知电量与 `parts`，强制将历史充电态重置为 `.discharging`（防止假充电闪电常驻），`age <= 300s` 时维持 `presence = .online`，`age > 300s` 转为 `presence = .asleep`，`isStale = (age > 3600)`。
       3. **2.4G 外部耳机接收器在位待机**：若 `standbyHeadsetIDs.contains(entry.id)`，保留最后已知电量并输出 `presence = .asleep`、`chargingState = .discharging`、`isStale = (age > 3600)`。
       4. **无线断连离线保留（耳机待机休眠 / AirPods 入盒关盖 / 超出距离）**：输出 `presence = .offline`、`chargingState = .discharging`、`hasKnownReading = true`、`isStale = (age > 3600)`，保留最后已知 `capacityPct` 与分耳 `parts`。
   - **面板排序与通知安全**：`BatteryDashboardStore` 排序时确保在线/浅休眠设备始终优先于 `.offline` 离线缓存设备（置顶规则仍由视图层控制，菜单栏自动遵循 `hideOfflinePinnedInMenuBar`）；`BatteryAlertNotifier` 与 `BatteryHistoryStore` 原生豁免 `.offline` 与 `isStale`，零误告警、零斜率污染。

## 2. Failure Fallback Behavior
- `peripheral-cache.v1.json` 缺失、JSON 损坏或 `schemaVersion != 1` 时静默降级为空缓存并在下次有效读数到来时原子覆盖自愈。
- `system_profiler` 超时或 `headsetcontrol` 未安装时静默回退至 `IOPSCopyPowerSourcesByType(4)` 与内存/磁盘缓存，绝不阻塞主线程或抛出异常。
