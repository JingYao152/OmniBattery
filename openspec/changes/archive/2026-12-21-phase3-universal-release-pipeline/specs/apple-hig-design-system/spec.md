# Spec Delta

## ADDED Requirements

### Requirement: 确定性 Apple HIG 原生 Squircle 应用图标资产（`AppIcon`）
仓库 MUST 提供零第三方依赖的纯原生 CoreGraphics/AppKit 脚本 `scripts/generate-app-icon.swift`，确定性生成 `macos/OmniBatteryApp/Assets.xcassets/AppIcon.appiconset` 全套 10 张标准 macOS 图标 PNG（`16x16` 至 `512x512@2x` `1024×1024`，深空毛玻璃连续曲率 Squircle 底板 + Apple 翡绿渐变发光电量圆环 + 中心闪电/无线电波几何徽标）及排序规范的 `Contents.json`；`macos/project.yml` 与 `macos/OmniBatteryApp/Info.plist` MUST 正确接入 `AppIcon`，确保 Release 构建自动产出 `OmniBattery.app/Contents/Resources/AppIcon.icns` 且 `plutil -lint` 校验合法。

#### Scenario: 图标生成脚本确定性产出 10 张 PNG 并随 Release 构建编入 `AppIcon.icns`
- **WHEN** 运行 `swift scripts/generate-app-icon.swift` 并通过 XcodeGen 构建 Release 版 `OmniBattery.app`
- **THEN** `macos/OmniBatteryApp/Assets.xcassets/AppIcon.appiconset` 包含全部 10 张对应像素尺寸的 sRGB PNG 与合法 `Contents.json`，且编译产物包含 `OmniBattery.app/Contents/Resources/AppIcon.icns` 且 `Info.plist` 通过 `plutil -lint` 校验
