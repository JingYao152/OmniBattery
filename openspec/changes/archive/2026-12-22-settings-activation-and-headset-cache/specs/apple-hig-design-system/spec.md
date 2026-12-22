## ADDED Requirements

### Requirement: `LSUIElement` 菜单栏应用偏好设置窗口确定性前台激活与全入口唤起
主程序在 `LSUIElement = true`（`.accessory` 激活策略）运行模式下 MUST 提供原生 `@MainActor` `SettingsWindowController` 复用单一 `NSWindow` 承载 `SettingsView`，以替代在非活跃 `MenuBarExtra(.window)` 面板内无法稳定置顶的 `SettingsLink`。当用户点击主面板底栏「偏好设置…」按钮、在主面板打开期间按下 `⌘,` 快捷键、或在主程序已运行时重新打开应用（`applicationShouldHandleReopen`）时，系统 SHALL 先安全收起浮动菜单栏面板（严格保留 `NSStatusBarWindow` 状态栏图标窗口不被隐藏），再强制激活应用并将偏好设置窗口移入当前活跃桌面/全屏辅助空间（`.moveToActiveSpace` 与 `.fullScreenAuxiliary`）置顶为 Key Window，同时实时同步 `OmniL10n` 中英双语窗口标题。

#### Scenario: 从菜单栏主面板点击或按 `⌘,` 打开偏好设置窗口时自动收起弹窗并置顶到当前空间
- **WHEN** `OmniBattery.app` 以 `LSUIElement = true` 运行且当前前台活跃应用为浏览器或全屏终端，用户在 `MenuBarPopoverView` 点击「偏好设置…」按钮或按下 `⌘,`
- **THEN** 浮动菜单栏面板自动收起（`NSStatusBarWindow` 顶栏状态项保持可见），`SettingsWindowController` 激活应用并将包含 `.moveToActiveSpace` 与 `.fullScreenAuxiliary` 行为的偏好设置窗口在当前空间置顶为 Key Window，绝不落于其他应用窗口下方

#### Scenario: 切换中英界面语言时偏好设置窗口标题同步更新
- **WHEN** `SettingsWindowController` 已创建偏好设置窗口且用户将 `OmniL10n` 语言在简体中文与英文间切换
- **THEN** 偏好设置窗口标题立即在 `\"OmniBattery 偏好设置\"` 与 `\"OmniBattery Settings\"` 之间免重启同步更新

### Requirement: 分体耳机离线与浅休眠缓存副标题诚实状态标识
当包含左右耳或充电盒分项读数（`parts != nil`）的分体耳机（如 AirPods Pro）处于离线缓存（`presence == .offline`）、浅休眠缓存（`presence == .asleep`）或数据过期（`isStale == true`）状态时，`AppleGlassDeviceCard` 副标题 MUST 在分项电量（如 `L 92% · R 89% · 盒 76%`）后追加对应的缓存状态或相对更新账龄标识，并与次级灰度主百分比读数保持一致，防止将历史断连缓存误认为当前实时连接电量。

#### Scenario: AirPods 入盒断连后主面板卡片同时保留分耳电量与离线缓存账龄提示
- **WHEN** `AppleGlassDeviceCard` 渲染 `presence == .offline`、`hasKnownReading == true` 且 `parts` 非空的分体耳机缓存快照
- **THEN** 卡片主读数置为 `.secondary` 次级灰度，且副标题在展示 `L` / `R` / `盒` 分项百分比的同时附带离线缓存状态与相对时间账龄
