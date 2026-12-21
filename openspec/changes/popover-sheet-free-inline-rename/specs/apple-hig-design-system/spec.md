## ADDED Requirements

### Requirement: 菜单栏主面板零模态 Sheet 与极简顶栏
`MenuBarPopoverView` MUST 彻底消除所有 `.sheet` 模态弹窗与低频顶栏扫描入口：顶栏右侧仅保留 `arrow.clockwise`（`⌘R`）刷新按钮，严禁在 `MenuBarPopoverView` 内挂载 `.sheet(isPresented:)`、`.sheet(item:)`、`DeviceAliasEditorSheet` 或私有未知 2.4G 扫描桥接辅助方法，确保主面板始终维持 `340pt` Control Center 原生毛玻璃比例且零暗化撕裂。

#### Scenario: 顶栏右侧仅保留刷新按钮且保持零模态 Sheet
- **WHEN** 用户打开 `MenuBarPopoverView`
- **THEN** `headerBar` 右侧仅渲染 `arrow.clockwise`（`⌘R`）刷新按钮，不渲染未知 2.4G 扫描图标按钮，且主视图不包含任何 `.sheet` 修饰器或未知设备扫描桥接代码

### Requirement: 卡片内原位内联设备改名与全键盘闭环
`AppleGlassDeviceCard` MUST 通过向后兼容的可选参数（`isRenaming`、`currentAlias`、`onCommitRename`、`onCancelRename`）提供原位内联设备改名：触发改名时在当前 `340pt` 卡片内切换为自动 `@FocusState` 聚焦、预填当前别名并以原始硬件名占位的圆角输入框，右侧附紧凑保存（`Return`）、恢复原名（仅已有别名时显示）与取消按钮；`MenuBarPopoverView` 的 `Esc` 监听 MUST 按「退出内联改名 → 收起已展开抽屉与隐藏区 → 关闭主弹窗」顺序响应，并全程支持 `OmniL10n` 双语实时切换。

#### Scenario: 从任意入口触发改名时原位自动聚焦且零弹窗
- **WHEN** 用户从卡片悬停 `⋯` 菜单、右键 `.contextMenu` 或展开抽屉点击「改名 / Rename」
- **THEN** 主面板不弹出任何外部 Sheet，目标 `AppleGlassDeviceCard` 在原位切换出预填当前别名、占位显示原始硬件名并自动聚焦的输入框，右侧提供保存、取消及（已有别名时的）恢复原名操作

#### Scenario: Esc 键优先退出原位改名而不直接关闭主弹窗
- **WHEN** 某张 `AppleGlassDeviceCard` 处于 `isRenaming == true` 状态且用户按下 `Esc` 键
- **THEN** `MenuBarPopoverView` 仅退出当前卡片的内联改名态并保留展开抽屉与主弹窗；再次按下 `Esc` 收起已展开抽屉；无展开项时再次按下 `Esc` 才关闭主弹窗
