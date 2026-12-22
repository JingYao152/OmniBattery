# Spec Delta

## ADDED Requirements

### Requirement: 系统设置内联原生 Apple 生态设备接入诊断与无线同步引导
应用 MUST 在 `SettingsView` 采集通道页（`channelsTab`）嵌入面向 `Form(.grouped)` 的 `AppleEcosystemSettingsSection(store:l10n:)`，提供「USB 插线时自动开启 iPhone / iPad Wi-Fi 无线同步」持久化开关（默认 `true`，联动 `BatteryDashboardStore.setAutoEnableIOSWiFiSync`）、一键重新检测按钮以及本机已发现 Apple 生态设备的原生分组状态行（区分实时在线、浅休眠缓存、已配对待首次 USB 插线激活 Wi-Fi 同步、蓝牙待机四类状态），支持 `OmniL10n` 中英双语、`useShowcasePreview` 预览清单及 `Reduce Transparency` / `Increase Contrast` 无障碍适配。

#### Scenario: 在设置页切换 iOS Wi-Fi 自动同步开关并展示已配对设备接入状态
- **WHEN** 用户打开 `SettingsView` 采集通道页查看 `AppleEcosystemSettingsSection` 并切换 `autoEnableIosWifiSync` 开关
- **THEN** 组件实时持久化新开关值并调用 `store.setAutoEnableIOSWiFiSync`，同时以当前选定语言清晰渲染已配对 iPhone / iPad / Watch / AirPods 的接入状态与单行操作指引
