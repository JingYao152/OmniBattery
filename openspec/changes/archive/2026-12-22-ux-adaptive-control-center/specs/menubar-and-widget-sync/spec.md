## ADDED Requirements

### Requirement: 单一统一菜单栏状态项与四种可配置显示样式
`OmniBattery.app` SHALL 使用单一统一的 `MenuBarExtra` 状态栏入口渲染菜单栏读数（不再派生第二个分裂的 `NSStatusItem`），并支持 `MenuBarDisplayStyle` 四种持久化显示样式（`smartCompact` 智能紧凑、`iconOnly` 仅图标、`lowestDevice` 最低电量外设、`pinnedInline` 置顶外设常驻）以及离线置顶自动隐藏开关，确保左键点击任意菜单栏电量读数均直接呼出主面板。

#### Scenario: 智能紧凑模式内联展示置顶外设或低电量预警
- **WHEN** `menuBarStyle` 为 `.smartCompact` 且用户固定了 1 至 2 台在线/浅休眠外设
- **THEN** 主 `MenuBarExtra` 状态栏标签直接内联渲染所固定外设的类别图标与等宽圆体百分比（未知浅休眠读数显示 `"—"`），不额外创建第二个状态栏图标
