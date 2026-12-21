# ADR-0002: 采用 Apple 原生 HIG 视觉语言（Control Center Material + SF Symbols 6）

- **状态**：Accepted
- **日期**：2026-12-21
- **关联规格**：`openspec/specs/apple-hig-design-system/spec.md`

## 1. 背景与问题
桌面菜单栏工具与桌面小组件长期驻留在 macOS 系统级视觉层。引入跨平台 Web UI（Electron / Tauri WebView）或第三方非原生组件库会导致字体渲染、毛玻璃通透度（Vibrancy）、深浅色切换过渡及桌面 WidgetKit 视觉语言与 macOS 系统脱节，同时显著增加内存开销（WebView 常驻 120–250 MB，而原生 SwiftUI 仅 20–35 MB）。

## 2. 决策内容
前端 100% 采用 **Apple 官方 Human Interface Guidelines (HIG) 原生设计体系**，在 `macos/Shared/DesignSystem/` 中封装主程序与 WidgetKit 共用的单一真相源设计组件库：
1. **材质与层次（Materials & Vibrancy）**：弹窗背景采用 `.ultraThinMaterial` 系统毛玻璃，设备卡片采用连续曲率圆角（`.continuous`, `14pt`）配 `0.5pt` 内高光描边（`Color.primary.opacity(0.10)`）；当系统开启「减少透明度（`accessibilityReduceTransparency`）」时自动无缝切换为不透明语义背景 `controlBackgroundColor`。
2. **语义色彩（Semantic System Colors）**：严格使用 Apple 动态系统色 `Color(.systemGreen)`（正常 `> 20%` 及充电态）、`Color(.systemOrange)`（低电量预警 `11%..20%`）、`Color(.systemRed)`（紧急低电 `<= 10%`）与 `Color.secondary`（2.4G 浅休眠 / 离线缓存态），自动适配浅色、深色与高对比度模式。
3. **字体与等宽数字（SF Pro Typography）**：百分比、毫伏电压（`mV`）与时间戳强制启用 `.monospacedDigit()` 与 `.system(..., design: .rounded)`，保证多设备纵向对齐且数值跳变零抖动。
4. **图标体系（SF Symbols 6）**：统一采用 `.symbolRenderingMode(.hierarchical)` 分层渲染与语义角标（`bolt.fill` 充电、`moon.zzz.fill` 2.4G 浅休眠、`wifi` / `antenna.radiowaves.left.and.right` 传输介质微胶囊），并在主面板顶部复刻 Apple 经典的 **4 圆环电量速览带（`AppleBatteryRingGauge`）**，与桌面 `systemSmall` / `systemMedium` / `systemLarge` 小组件保持 100% 视觉同构。
