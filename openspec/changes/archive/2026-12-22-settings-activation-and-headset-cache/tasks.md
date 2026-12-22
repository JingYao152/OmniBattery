# Implementation Tasks: `settings-activation-and-headset-cache`

- [x] **1. OpenSpec 规格校验** (`openspec/changes/settings-activation-and-headset-cache/**`)
  - 在隔离 Worktree `../OmniBattery-worktrees/settings-activation-and-headset-cache` 运行 `openspec status --change settings-activation-and-headset-cache` 与 `openspec validate settings-activation-and-headset-cache --strict`，确认零错误后再编写业务代码。
- [x] **2. 实现 `LSUIElement` 原生偏好设置窗口置顶控制器与全入口打通** (`macos/OmniBatteryApp/Views/SettingsWindowController.swift`, `macos/OmniBatteryApp/Views/MenuBarPopoverView.swift`, `macos/OmniBatteryApp/OmniBatteryApp.swift`)
  - 新建 `@MainActor final class SettingsWindowController`：封装单例复用 `NSWindow` + `NSHostingController<SettingsView>`（支持跨全屏 Space、双语标题实时同步、安全收起非 `NSStatusBarWindow` 浮动弹窗并强制激活应用置顶窗口），提供可测试的窗口配置与状态栏窗口过滤纯函数。
  - 更新 `MenuBarPopoverView` 底栏偏好设置按钮与 `PopoverKeyboardMonitor`（支持无输入框焦点时的 `⌘,` 快捷键，兼容 IME 组字态），并在 `AppDelegate` 接入 `applicationShouldHandleReopen` 唤起偏好设置。
- [x] **3. 补齐 `powerd` 四通道配件通知、蓝牙 MAC 双索引容错与 2.4G 耳机待机识别** (`macos/OmniBatteryApp/Collectors/MacPowerCollector.swift`, `macos/OmniBatteryApp/Collectors/SystemBTCollector.swift`, `macos/OmniBatteryApp/Collectors/HeadsetCLIBridge.swift`)
  - 在 `MacPowerCollector` 订阅 `com.apple.system.accpowersources.{attach,source,percent,timeremaining}` 四通道通知。
  - 在 `SystemBTCollector` 新增 `BluetoothInventorySnapshot` 与 `L0BluetoothCollectionResult`：支持按 MAC + 名称双索引匹配、回填空 `Name` 的 `IOPowerSources` 蓝牙耳机记录、缓存上次有效蓝牙元数据防 `system_profiler` 超时抖动，并输出当前已连接与已配对蓝牙设备集合。
  - 在 `HeadsetCLIBridge` 新增 `collectWithPresence(enabled:)` 识别 2.4G 耳机接收器在位但耳机待机（`BATTERY_UNAVAILABLE`）状态。
- [x] **4. 实现 `PeripheralBatteryCacheStore` 三态断连电量保留与分体耳机离线副标题对齐** (`macos/OmniBatteryApp/Store/PeripheralBatteryCacheStore.swift`, `macos/OmniBatteryApp/Store/BatteryDashboardStore.swift`, `macos/Shared/DesignSystem/AppleBatteryComponents.swift`)
  - 新建双锁线程安全的 `PeripheralBatteryCacheStore`（持久化 `peripheral-cache.v1.json`，含 72h TTL、未配对 MAC 自动清理、蓝牙在连缺帧宽限/浅休眠、2.4G 接收器待机浅休眠、蓝牙断连 `.offline` 保留及历史充电态安全清零）。
  - 在 `BatteryDashboardStore` 接入 `PeripheralBatteryCacheStore` 并优化排序使在线/浅休眠外设排在 `.offline` 离线缓存设备之前；在 `AppleGlassDeviceCard` 为 `.offline` / `.asleep` / `isStale` 的分体耳机副标题补齐缓存状态或相对账龄标识。
- [x] **5. 注册单测门禁、跑通 `./scripts/verify-all.sh` 7/7 全绿与独立只读审查** (`scripts/verify-all.sh`, `macos/Tests/OmniBatteryBehaviorTests.swift`)
  - 将 `PeripheralBatteryCacheStore.swift` 与 `SettingsWindowController.swift` 注册至 `scripts/verify-all.sh` 步骤 `[6/7]` 编译列表，并在 `OmniBatteryBehaviorTests.swift` 新增覆盖偏好设置窗口配置/状态栏保护、空名称蓝牙耳机 MAC 回填与超时容错、蓝牙多点在连缺帧/断连离线/取消配对淘汰/2.4G 耳机待机及 `peripheral-cache.v1.json` 原子持久化的行为单测。
  - 在 Worktree 内执行 `./scripts/verify-all.sh` 确保 7/7 全部 `EXIT 0`，通过独立只读审查（0 P0 / 0 P1），合入 `main`、归档 OpenSpec 变更并执行 `./scripts/install-local.sh` 真机热装验收。
