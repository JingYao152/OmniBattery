# Tasks

## 1. Apple HIG 交互深化与上下文菜单

- [x] 1.1 在 `macos/Shared/DesignSystem/AppleBatteryComponents.swift` 与 `MenuBarPopoverView.swift` 为 `AppleGlassDeviceCard` 增加原生 `.contextMenu`（固定到菜单栏、自定义重命名、隐藏设备），补齐完整 Apple DocC 注释。
- [x] 1.2 在 `UnknownDeviceScanSheet.swift` 接入真实 30 秒圆环倒计时动画与候选电量字节绑定交互。

## 2. WidgetKit `AppIntent` 自选设备与双语润色

- [x] 2.1 在 `macos/OmniBatteryWidget/OmniBatteryWidget.swift` 接入 `AppIntentConfiguration` 支持自动排序或手动勾选展示设备。
- [x] 2.2 运行 `./scripts/verify-all.sh` 确保全部 6 道 Google Presubmit 门禁退出码为 `0`。
