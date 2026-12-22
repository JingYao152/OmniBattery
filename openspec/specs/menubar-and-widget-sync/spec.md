# menubar-and-widget-sync Specification

## Purpose
定义无沙盒 `MenuBarExtra` 主程序与沙盒 `WidgetKit` 桌面小组件扩展之间的 App Group 原子快照同步协议、升级残留扩展自愈机制及 `chronod` 刷新节流规则。

## Requirements

### Requirement: App Group 版本化快照原子替换与 `chronod` 功耗节流
主程序向 `group.com.jingyao.omnibattery/snapshot.v1.json` 同步快照时 MUST 采用原子写入，并 MUST 仅在满足以下任一条件时调用 `WidgetCenter.shared.reloadAllTimelines()`：距上次通知刷新已满 `900` 秒（15 分钟）、设备列表数量变化、任一设备充放电或在线状态发生跳变、或任一设备电量变化绝对值 `>= 2%`。

#### Scenario: 微小 1% 电量波动且未满 15 分钟时不唤醒 `chronod`
- **WHEN** 距离上一次小组件刷新仅过去 `120` 秒，设备列表与状态未变，且仅某只鼠标电量从 `85%` 变为 `84%`
- **THEN** `AppGroupStore.shouldReloadWidget` 返回 `false`，快照文件完成原子落盘但不触发 `WidgetCenter` 时间线重载

#### Scenario: 设备充电状态切换时立即触发桌面小组件刷新
- **WHEN** 任一已跟踪设备的 `chargingState` 由 `discharging` 变为 `charging`
- **THEN** `AppGroupStore.shouldReloadWidget` 返回 `true` 并立即通知 `WidgetCenter` 刷新小组件

### Requirement: 启动自动清理残留旧版 Widget 扩展进程（防 `CHSErrorDomain 1050`）
主程序启动完成（`applicationDidFinishLaunching`）时 MUST 检查当前用户会话中是否存在 Bundle Identifier 为 `com.jingyao.omnibattery.widget` 的常驻进程，若存在则主动终止并触发一次时间线刷新，防止应用覆盖更新后 `chronod` 因磁盘 Bundle 版本不匹配拒绝刷新。

#### Scenario: 覆盖安装新版本后启动主程序自动回收旧 Widget 进程
- **WHEN** 应用升级后首次启动且系统中仍驻留旧版 `com.jingyao.omnibattery.widget` 扩展进程
- **THEN** 主程序终止该旧扩展进程并调用 `WidgetCenter.shared.reloadAllTimelines()`，小组件由系统按磁盘新版本重新拉起

### Requirement: 未知读数唤醒跳变触发小组件立即重载与冷启动首帧吸收
`AppGroupStore.shouldReloadWidget` MUST 将 `old.hasKnownReading != dev.hasKnownReading` 纳入立即重载条件，确保浅休眠未知读数占位设备（`hasKnownReading == false`）首次唤醒获得真实电量时即刻刷新桌面 `WidgetKit` 时间线；同时 `BatteryDashboardStore.executeRefreshPass` MUST 在触发 `rustBridge.triggerRefresh(...)` 并等待 `await` 异步采集任务（Mac 电池、蓝牙、BLE、外部耳机）全部完成后再调用 `rustBridge.readSnapshot()`，使冷启动首轮刷新直接吸收 `hid-poller` 首帧结果。

#### Scenario: 浅休眠占位设备唤醒获得真实读数时立即触发 Widget 重载
- **WHEN** 同一设备在两次相邻快照间 `generatedAtUnix` 仅相差 `10` 秒、`chargingState` 与 `presence` 相同、且 `capacityPct` 变化小于 `2%`，但 `hasKnownReading` 从 `false` 变为 `true`
- **THEN** `AppGroupStore.shouldReloadWidget` 返回 `true`，立即触发 `WidgetCenter` 时间线刷新

#### Scenario: 冷启动首轮刷新在异步采集任务完成后读取 Rust 快照以吸收首帧
- **WHEN** `BatteryDashboardStore.executeRefreshPass` 触发 `rustBridge.triggerRefresh` 并并发执行异步采集任务期间，`hid-poller` 完成了首帧设备快照写入
- **THEN** `rustBridge.readSnapshot()` 在异步采集 `await` 之后执行，首轮刷新产出的 `UnifiedSnapshot` 直接包含该 `hid-poller` 首帧设备

### Requirement: 原生 macOS 低电量迟滞防抖与可选充满通知引擎
主程序 SHALL 提供基于 `UNUserNotificationCenter` 的 `BatteryAlertNotifier`，抽离 `NotificationPosting` 协议供离线单元测试注入；无有效 `.app` Bundle 时默认投递实现 SHALL 安全跳过 `UNUserNotificationCenter.current()`。在 `BatteryDashboardStore.commit(next:)` 评估时，每台设备跨入 `<= threshold` 仅提醒 1 次、跌至 `<= 10%` 紧急档再提醒 1 次，仅在充电/充满或回升至 `>= min(100, threshold + 5)` 时重置；开启 `enableChargeCompleteAlert` 时已知充电设备首次满电提醒 1 次。

#### Scenario: 低电量临界反复波动受迟滞防抖保护且跌破 10% 仅追加一次紧急告警
- **WHEN** `enableLowBatteryAlert = true`、`lowBatteryThresholdPct = 20`，某在线放电设备依次上报 `20% -> 21% -> 19% -> 24% -> 19% -> 10% -> 11% -> 9% -> 25% -> 19%`
- **THEN** 通知引擎依次仅发出 3 条通知：首次 `20%` 低电量告警、首次 `10%` 紧急低电量告警、以及回升至 `25%` 解锁后再次降至 `19%` 时的低电量告警

#### Scenario: 开启充满提醒后充电中设备首次满电触发一次通知
- **WHEN** `enableChargeCompleteAlert = true`，某设备从 `.charging (95%)` 变为 `.full (100%)` 后保持满电多次上报
- **THEN** 通知引擎仅在首次达到满电时发出 1 条充满通知

### Requirement: 通知严格豁免规则与中英双语文案自适配
`BatteryAlertNotifier` SHALL 严格豁免 `!device.hasKnownReading`（冷启动浅休眠占位卡）、`device.presence == .offline`、`device.isStale` 以及已隐藏设备，绝不触发任何通知；同时 SHALL 读取共享 `UserDefaults` 中的 `"appLanguage"`（`"system"` / `"zh-Hans"` / `"en"`）自动生成简体中文或英文通知标题与正文。

#### Scenario: 浅休眠占位卡、离线、过期与已隐藏设备严格免打扰
- **WHEN** `hasKnownReading = false` 的 `0%` 浅休眠占位卡、`.offline` 的 `8%` 设备、`isStale = true` 的 `12%` 设备以及已隐藏的 `10%` 设备进入评估
- **THEN** 通知引擎发出的通知总数为 `0`

#### Scenario: 切换 appLanguage 在中英双语通知文案间实时生效
- **WHEN** 将共享偏好 `"appLanguage"` 设为 `"en"` 与 `"zh-Hans"` 并分别触发低电量与充满通知
- **THEN** `"en"` 模式下输出英文标题与正文，`"zh-Hans"` 模式下输出简体中文标题与正文

### Requirement: 轮询周期动态同步与 Swift 6 自动化单测预提交门禁
`BatteryDashboardStore.updatePollInterval(seconds:)` SHALL 同步下发至 `RustCoreBridge.setPollInterval(seconds:)`；`scripts/verify-all.sh` SHALL 自动编译并执行 `macos/Tests/OmniBatteryBehaviorTests.swift`。

#### Scenario: 更新轮询周期同步下发 Rust 引擎并由预提交单测门禁验证
- **WHEN** 调用 `store.updatePollInterval(seconds: 30)` 并执行 `./scripts/verify-all.sh`
- **THEN** Swift 与 Rust 侧轮询间隔均同步为 `30` 秒，且 `scripts/verify-all.sh` 自动编译运行 `OmniBatteryBehaviorTests.swift` 并以退出码 `0` 通过

### Requirement: App Group 语言偏好跨进程同步与桌面小组件即时重载
当用户在主程序内更改 `"appLanguage"` 偏好设置时，`OmniL10nStore` MUST 将新值同步写入共享 App Group `UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)` 与 `UserDefaults.standard`，并立即调用 `WidgetCenter.shared.reloadAllTimelines()` 通知 `chronod` 刷新桌面小组件；沙盒 `OmniBatteryWidgetExtension` 在构建时间线条目时 MUST 读取共享 `"appLanguage"`，使 Small / Medium / Large 三尺寸小组件文案、筛选徽章、空状态与浅休眠占位标签与主程序保持一致。

#### Scenario: 主程序切换语言触发桌面小组件同步刷新为目标语言
- **WHEN** 用户将 `OmniL10n.shared.language` 切换为 `.en`
- **THEN** `UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)` 与 `UserDefaults.standard` 均持久保存 `"appLanguage" = "en"`，`WidgetCenter.shared.reloadAllTimelines()` 被调用，且 `OmniBatteryTimelineProvider` 生成的新时间线条目以英文渲染小组件标题、空槽位与 `"Receiver Connected · Asleep"` 标签

### Requirement: 单一统一菜单栏状态项与四种可配置显示样式
`OmniBattery.app` SHALL 使用单一统一的 `MenuBarExtra` 状态栏入口渲染菜单栏读数（不再派生第二个分裂的 `NSStatusItem`），并支持 `MenuBarDisplayStyle` 四种持久化显示样式（`smartCompact` 智能紧凑、`iconOnly` 仅图标、`lowestDevice` 最低电量外设、`pinnedInline` 置顶外设常驻）以及离线置顶自动隐藏开关，确保左键点击任意菜单栏电量读数均直接呼出主面板。

#### Scenario: 智能紧凑模式内联展示置顶外设或低电量预警
- **WHEN** `menuBarStyle` 为 `.smartCompact` 且用户固定了 1 至 2 台在线/浅休眠外设
- **THEN** 主 `MenuBarExtra` 状态栏标签直接内联渲染所固定外设的类别图标与等宽圆体百分比（未知浅休眠读数显示 `"—"`），不额外创建第二个状态栏图标

### Requirement: 桌面小组件诚实缓存状态降噪与高对比无障碍适配
`OmniBatteryWidgetExtension` 的 Small、Medium 与 Large 三尺寸桌面小组件 SHALL 与主面板保持一致的诚实状态视觉层级与无障碍对比度：对未唤醒占位读数（`!hasKnownReading`）统一显示中性灰色 `"—"`，对浅休眠（`.asleep`）、离线缓存（`.offline`）与过期读数（`isStale`）将百分比置为次级灰度并标注简洁状态或相对账龄，且在 macOS 开启“降低透明度”或“增加对比度”时自动回退高对比不透明语义底色与清晰描边。

#### Scenario: 桌面小组件对浅休眠与未唤醒外设保持诚实降噪
- **WHEN** 桌面小组件渲染处于 `.asleep` 缓存态或 `!hasKnownReading` 冷启动态的 2.4G 外设
- **THEN** 未唤醒占位设备显示中性 `"—"`（绝不触发红色低电告警），浅休眠缓存设备将百分比置为次级灰度并展示紧凑状态标签

### Requirement: 无证书沙盒小组件只读容器穿透与免 `cfprefsd` 语言文件镜像
本地与 `--unsigned` 发布构建脚本 MUST 为沙盒 `OmniBatteryWidgetExtension.appex` 注入非受限的 `com.apple.security.temporary-exception.files.home-relative-path.read-only`（只读放行共享容器与 Application Support 目录），同时 MUST 继续禁止注入受限的 `com.apple.security.application-groups` 以确保 macOS 15 `amfid` 零 `SIGKILL`；`OmniL10nStore` SHALL 在共享容器内原子镜像并回退读取 `ui-language.v1.json`。

#### Scenario: 无证书 Hardened Runtime 构建下沙盒小组件具备共享快照只读权限且零受限 App Group 泄漏
- **WHEN** 执行 `./scripts/release.sh --unsigned --skip-tests` 或 `./scripts/install-local.sh` 对 `OmniBatteryWidgetExtension.appex` 完成由内向外签名
- **THEN** `codesign -d --entitlements :-` 显示 `.appex` 包含 `com.apple.security.app-sandbox` 与 `com.apple.security.temporary-exception.files.home-relative-path.read-only`（含 `/Library/Group Containers/group.com.jingyao.omnibattery/`），不包含 `com.apple.security.application-groups`，且 `codesign --verify --deep --strict` 通过

#### Scenario: `OmniL10nStore` 通过共享容器 JSON 镜像在无 App Group `UserDefaults` 时恢复界面语言
- **WHEN** `OmniL10nStore.saveLanguage(.en, reloadWidgets: false)` 执行后，在无法访问 `UserDefaults(suiteName:)` 的沙盒上下文中读取 `ui-language.v1.json`
- **THEN** `AppGroupStore.containerURL()/ui-language.v1.json` 存在且 `OmniL10nStore.loadLanguage()` 解析返回 `.en`
