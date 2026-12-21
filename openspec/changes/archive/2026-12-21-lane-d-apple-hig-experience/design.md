# Design

## Context
严格遵循 `ADR-0002` Apple 官方 HIG 原生视觉系统，保持主程序菜单栏弹窗与 `WidgetKit` 100% 组件复用。

## Goals / Non-Goals

**Goals:**
- 支持将指定外设（例如最常掉电的 2.4G 游戏鼠标）置顶显示在 macOS 顶部状态栏图标旁（如 `🖱 85%`）。
- 使用 Apple 第一方 `AppIntents` 框架支持桌面右键「编辑小组件」挑选指定设备或自动按最低电量排序。

**Non-Goals:**
- 不使用自定义 `NSWindow` 破坏 macOS 原生 `MenuBarExtra(.window)` 的系统毛玻璃圆角与焦点管理。

## Decisions
- 状态栏图标与数值采用 SF Symbols 分层图标配 `.monospacedDigit()`，确保鼠标电量变化时菜单栏宽度稳定不跳动。

## Risks / Trade-offs
- `AppIntents` 在主程序与 Widget 扩展共享时需确保类型标记 `Sendable` 且无主程序专属依赖 → 放置于共享 UI / Intent 层并保持零 IOKit 引用。
