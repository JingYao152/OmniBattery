# Spec Delta

## ADDED Requirements

### Requirement: 外设固定菜单栏读数与右键上下文管理交互
`AppleGlassDeviceCard` MUST 提供原生 macOS 上下文菜单（`.contextMenu`），支持将任意单台或最多两台关键外设固定到 macOS 菜单栏状态项旁实时展示等宽百分比，并支持自定义设备别名与隐藏不常用设备。

#### Scenario: 将 2.4G 无线鼠标固定到菜单栏状态项
- **WHEN** 用户在 `VGN 蜻蜓无线鼠标` 卡片上打开右键菜单并点击「固定到菜单栏」
- **THEN** 顶部状态栏图标旁立即以等宽圆体数字展示该鼠标的当前电量百分比（如 `85%`），再次点击可取消固定
