# Spec Delta

## ADDED Requirements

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
