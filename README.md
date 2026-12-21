# OmniBattery

[![OmniBattery CI](https://github.com/JingYao152/OmniBattery/actions/workflows/ci.yml/badge.svg)](https://github.com/JingYao152/OmniBattery/actions/workflows/ci.yml)
[![OmniBattery Release](https://github.com/JingYao152/OmniBattery/actions/workflows/release.yml/badge.svg)](https://github.com/JingYao152/OmniBattery/releases)
![macOS 14+](https://img.shields.io/badge/macOS-14%20Sonoma%2B-000000?logo=apple)
![Arch: Universal](https://img.shields.io/badge/arch-arm64%20%7C%20x86__64-success)
[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0%20(MIT%20%2B%20No%20Claude)-red.svg)](LICENSE)

面向 **macOS 14 Sonoma+** 的原生全生态设备电量监控中心，统一覆盖 **Apple 全家桶**（MacBook / UPS、iPhone、iPad、Apple Watch、AirPods / Beats、Magic 外设）、**双层蓝牙外设**（IORegistry / Classic BT + 按需 Continuity `0x004C` & BLE GATT `0x180F`）以及 **40+ 品牌 2.4GHz 无线接收器键鼠与头戴耳机**（内置 37 套厂商自定义页驱动 + 188 项声明式设备表 + 30 秒差分扫描向导）。

前端 100% 采用 **Apple Human Interface Guidelines (HIG)** 原生设计系统（Control Center `.ultraThinMaterial` 毛玻璃材质、`SF Symbols 6` 分层渲染、圆体等宽数字、菜单栏多外设固定与三尺寸 `AppIntents` `WidgetKit` 桌面小组件），全程遵守 **零 Input Monitoring TCC 弹窗、主二进制零外网遥测符号（`NETWORK_SYMBOLS_COUNT=0`）、100% 宽松 SPDX 静态依赖** 三大隐私与合规红线。

## 快速安装（Homebrew Cask）

```bash
# 1. 添加 Tap（首次使用第三方 Cask 需在 Homebrew 6.0 / 7.0+ 执行一次 trust）
brew tap JingYao152/tap
brew trust --tap JingYao152/tap

# 2. 安装 OmniBattery（Universal arm64 + x86_64）
brew install --cask JingYao152/tap/omnibattery
```

也可以前往 [GitHub Releases](https://github.com/JingYao152/OmniBattery/releases) 直接下载 `OmniBattery-<version>-macos.dmg` 或 `OmniBattery-<version>-macos.zip`。

> **未公证构建首次启动说明**：当前 `0.x` 预发布包采用 Ad-hoc + Hardened Runtime 签名（尚未启用付费 Apple Developer ID 公证）。若首次打开被 macOS Gatekeeper 拦截，在终端执行一次以下命令即可解除隔离属性：
> ```bash
> xattr -cr /Applications/OmniBattery.app
> ```

## 核心特性

- **零 TCC 弹窗 2.4GHz 无线外设直读（`crates/hub-core-fork`）**：严格限定 `UsagePage >= 0xFF00` 与 `macos-shared-device` 共享句柄，永不触碰 `0x0001` / `0x000C` 标准键鼠页；原生支持 Logitech HID++ 2.0 / Lightspeed、Razer、Compx / VGN / VXE / Kysona、MCHOSE、Keychron Link、ATK / Beken、Sinowealth / Glorious、Akko / Telink、ROG Omni、Corsair、Sony INZONE / Pulse 等 37 个驱动家族，内置 `hid-cache.v1.json` 原子电量缓存、冷启动浅休眠待唤醒占位卡及只读官方驱动进程冲突检测（G HUB / Synapse / iCUE / SteelSeries GG 通道争抢提示）。
- **Apple 生态无线轮询（`crates/omnibattery-core`）**：基于纯 Rust `idevice`（`usbmuxd` / Wi-Fi `companion_proxy` + `diagnostics_relay`）非阻塞采集局域网信任 iPhone / iPad 与配对 Apple Watch 电量，内置 Watch 180 秒充电缓存过期状态机。
- **macOS 原生电源与双层蓝牙（`macos/OmniBatteryApp`）**：读取 `AppleSmartBattery` 真实健康度、循环次数与毫伏电压；L0 零权限采集妙控与已连接蓝牙外设，L1 按需开启 Continuity `0x004C` 广播捕获 AirPods 左右耳与充电盒分项电量；可选对接用户自装 `headsetcontrol -o json` 外部子进程（`<= 3s` 看门狗隔离）。
- **Apple HIG 自适应控制中心与统一菜单栏（`macos/OmniBatteryApp` + `macos/OmniBatteryWidget`）**：单一统一 `MenuBarExtra` 状态栏入口（彻底消除双状态栏图标分裂与刘海屏挤压）支持 4 种显示模式（智能紧凑、极简仅图标、最低电量设备、置顶外设内联）与离线置顶自动隐藏；弹窗在 `1–3` 台设备时自动折叠重复的 4 圆环摘要条，收起态卡片保持清爽双行单圆环布局，悬停浮现一键置顶与 `⋯` 菜单，左键点击或按住 `⌥`（Option）键即刻展开 Mac 电池健康度/循环次数/容量/适配器功率、AirPods 分项电量条、纯本地 `24–72h` 放电迷你折线图与保守剩余续航估算、毫伏电压及驱动冲突抽屉；原生支持中英双语免重启切换、`⌘R`/`⌘,`/`⌘Q`/`Esc` 快捷键、防抖低电系统通知以及同步诚实降噪与高对比无障碍适配的 Small / Medium / Large 桌面 `WidgetKit` 小组件。

## 源码构建与工程门禁（Google SWE × OpenSpec）

```bash
# 本地一键编译 Universal Release 并安装启动至 ~/Applications/OmniBattery.app
./scripts/install-local.sh

# 运行全套 7 道 Google Presubmit 门禁（OpenSpec 6/6 主规格、676 项 Rust 测试、Rustdoc -D warnings、
# 宽松 SPDX 与零 HTTP 依赖审计、Swift 6 双目标构建、13/13 Swift 6 行为单测、Mach-O 零外网符号审计）
./scripts/verify-all.sh

# 打包真 Universal (arm64 + x86_64) .zip + .dmg 分发产物并执行全量发布预检
./scripts/release.sh --unsigned
./scripts/preflight-release.sh
```

## 文档与工程治理目录

- 系统立项与开源裁剪规格：[`docs/OmniBattery_Architecture_and_Pruning_Spec.md`](docs/OmniBattery_Architecture_and_Pruning_Spec.md)
- 签名、Apple 公证与 GitHub Secrets 配置指南：[`docs/signing-and-notarization.md`](docs/signing-and-notarization.md)
- 架构决策记录（ADR）：[`docs/adr/`](docs/adr/)
- OpenSpec 6 域主规格与已归档变更集：[`openspec/specs/`](openspec/specs/)、[`openspec/changes/archive/`](openspec/changes/archive/)
- 多 Agent 并行手册与目录所有权：[`AGENTS.md`](AGENTS.md)、[`OWNERS.md`](OWNERS.md)、[`CONTRIBUTING.md`](CONTRIBUTING.md)

## 许可证（License）

本项目自研代码、架构设计与文档采用 **[MIT + NO CLAUDE License (`MITNC-1.0`, `SPDX-License-Identifier: LicenseRef-MITNC-1.0`)](LICENSE)** 授权（向除 Anthropic, PBC 及其关联方、爬虫、训练/评测管线与旗下模型/产品以外的所有个人与组织授予 MIT 同等自由权限）；裁剪与引用的第三方宽松开源组件保留其原始上游许可证，详见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)。
