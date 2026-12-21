# Spec Delta

## ADDED Requirements

### Requirement: App Group 语言偏好跨进程同步与桌面小组件即时重载
当用户在主程序内更改 `"appLanguage"` 偏好设置时，`OmniL10nStore` MUST 将新值同步写入共享 App Group `UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)` 与 `UserDefaults.standard`，并立即调用 `WidgetCenter.shared.reloadAllTimelines()` 通知 `chronod` 刷新桌面小组件；沙盒 `OmniBatteryWidgetExtension` 在构建时间线条目时 MUST 读取共享 `"appLanguage"`，使 Small / Medium / Large 三尺寸小组件文案、筛选徽章、空状态与浅休眠占位标签与主程序保持一致。

#### Scenario: 主程序切换语言触发桌面小组件同步刷新为目标语言
- **WHEN** 用户将 `OmniL10n.shared.language` 切换为 `.en`
- **THEN** `UserDefaults(suiteName: AppGroupStore.appGroupIdentifier)` 与 `UserDefaults.standard` 均持久保存 `"appLanguage" = "en"`，`WidgetCenter.shared.reloadAllTimelines()` 被调用，且 `OmniBatteryTimelineProvider` 生成的新时间线条目以英文渲染小组件标题、空槽位与 `"Receiver Connected · Asleep"` 标签
