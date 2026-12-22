# OmniBattery 全生态设备电量监控系统架构与开源模块裁剪立项设计文档

- **文档版本**：v1.0（立项基线版）
- **立项日期**：2026-12-21
- **项目代号**：`OmniBattery`
- **核心技术栈**：Rust（`hub-core` 裁剪版 + `idevice` 静态核心库） + C-FFI + Swift 6 / SwiftUI（macOS 14+ `MenuBarExtra` + `WidgetKit`）
- **目标分发渠道**：macOS Developer ID 公证 DMG + Homebrew Cask（与 `JingYao152/homebrew-tap` 现有跨平台发布管线对齐）
- **核心许可证策略**：主仓库采用 **MIT**，通过 `cargo deny` 强制拦截任何 `GPL / AGPL` 代码进入主二进制依赖树

## 1. 立项背景、产品边界与核心架构红线

### 1.1 解决的核心痛点

macOS 原生电量组件仅支持 Apple 第一方蓝牙外设与符合标准 BLE GATT Battery Service（`0x180F`）的部分蓝牙键鼠，存在三大盲区：

1. **第三方 2.4G USB 接收器完全失明**：macOS 内核 `IOHIDEventDriver.cpp` 未实现通用 HID 电量解析，且 `IOHIDPowerSource.kext` 硬编码仅匹配 Apple 自有 `VendorID 0x05AC`，导致罗技、雷蛇以及国产公版方案（Compx、博通 Beken、中颖 Sinowealth、Telink、BY Tech 等）2.4G 无线键鼠耳机在 macOS 下无法直接查看电量。
2. **跨 Apple 设备缺少低开销本地聚合**：iPhone、iPad 与配对 Apple Watch 虽然支持局域网 Wi-Fi Sync 诊断查询，但现有热门开源工具（如 `AirBattery`）受限于 AGPL-3.0 强传染协议且长期未跟进新版 iOS 17/18+ `CoreDeviceProxy` / RemoteXPC 体系。
3. **双机办公场景外设割裂**：桌面同时运行 Mac mini M4 主力机与 Windows 台式机时，插在 Windows 侧的 2.4G 游戏键鼠与无线耳机无法在 macOS 菜单栏及桌面小组件统一监控。

### 1.2 硬性工程与隐私红线

延续本地原生工具链基线，`OmniBattery` 立项即锁定以下四条架构不变量：

- **零“输入监控”TCC 权限弹窗**：HID 采集层在枚举阶段严格过滤厂商自定义页（`UsagePage >= 0xFF00`），严禁打开通用桌面鼠标（`0x01:0x02`）与键盘（`0x01:0x06`）集合，从根源上规避 `kIOReturnExclusiveAccess` 抢占报错与系统“输入监控（Input Monitoring）”隐私授权弹窗。
- **默认零外网连接与零遥测**：主采集守护端完全离线运行（仅通过本地 `/var/run/usbmuxd` Unix Socket、局域网 mDNS/Lockdown 及本地 USB/Bluetooth 总线通信），剔除上游仓库一切云端中继与匿名统计模块；构建产物通过 `otool -L` 与符号表审计确认无外网遥测调用。
- **无沙盒主程序 + 沙盒小组件双进程隔离**：主应用保持 Unsandboxed 以合法访问 `usbmuxd`、厂商 HID 页及 `system_profiler`，桌面 `WidgetKit` 扩展运行在严格 App Sandbox 内，双方仅通过 App Group 容器内的版本化 JSON 快照文件单向同步。
- **100% 宽松开源许可证洁净度**：静态链接进主程序的所有第三方代码必须为 `MIT`、`Apache-2.0`、`BSD-3-Clause` 或 `ISC`；对 `GPL-3.0` 的 `HeadsetControl` 仅保留“用户自行安装并通过 JSON 标准输出通信”的可选外部进程桥接器，绝不打包或链接其库文件。

### 1.3 设备覆盖矩阵与分发边界

| 设备类别 | 具体覆盖范围 | 底层采集通道 | TCC 权限需求 | Mac App Store 兼容性 |
| :--- | :--- | :--- | :--- | :--- |
| **Mac 本机电源** | MacBook 内置电池健康度/循环/充放电功率；Mac mini 自动隐藏或显示 UPS | `IOKit` (`AppleSmartBattery` + SMC `PPBR`/`PDTR`) | 零弹窗 | SMC 直读受限，需 Developer ID |
| **iOS / watchOS** | iPhone、iPad（USB 与局域网 Wi-Fi Sync）及配对 Apple Watch | Rust `idevice` (`usbmuxd` + `diagnostics_relay` + `companion_proxy`) | 零弹窗（需首次有线信任） | 沙盒禁止连 `/var/run/usbmuxd`，需 Developer ID |
| **AirPods / 妙控** | AirPods / Beats（左耳/右耳/充电盒）、Magic Mouse / Keyboard / Trackpad | 默认 L0：`IOPowerSources` + `ioreg` + `system_profiler`；可选 L1：Continuity BLE `0x004C` | L0 零弹窗；L1 需蓝牙权限 | L0 中 `system_profiler` 受限；L1 兼容 |
| **通用蓝牙外设** | 标准 BLE 键鼠手柄（GATT `0x180F`）及经典蓝牙 HFP 耳机 | 默认 L0：`system_profiler` 缓存；可选 L1：`CoreBluetooth` `0x180F`/`0x2A19` | L0 零弹窗；L1 需蓝牙权限 | 兼容 |
| **2.4G 无线键鼠手柄** | Compx/VGN/VXE/ATK、罗技 HID++、雷蛇、Keychron、迈从、狼蛛、雷柏等 40+ 品牌 + 30秒未知设备扫描 | Rust `hub-core` (`hidapi 2.6`，严格限定 `UsagePage 0xFF00..0xFFFF`) | 零弹窗 | 部分私有 HID 集合受限，需 Developer ID |
| **2.4G 无线游戏耳机** | `hub-core` 内置（索尼 INZONE/Pulse、海盗船、ROG、雷蛇）+ 可选外部 `headsetcontrol` CLI 桥接 | 内置走 `hub-core`；扩展走外部 `headsetcontrol -o json` 子进程 | 零弹窗 | 外部 CLI 需 Developer ID |
| **跨主机外设（二期）** | Windows 台式机挂载的 2.4G 外设与蓝牙耳机 | Windows 侧运行同一 Rust 核心守护端，经虚拟局域网（EasyTier）/ LAN HTTP 只读拉取 | 仅局域网端口访问 | 适用 Developer ID |

## 2. 总体系统架构与 Monorepo 目录拓扑

### 2.1 进程与线程并发模型

为彻底规避 `hidapi` 跨线程关闭句柄引发的内核缓冲区释放崩溃（上游 `hub-core` 在 `src/lib.rs` 与 `src/hid.rs` 明确记录的硬约束），系统采用**物理线程隔离 + 快照无锁发布**模型：

1. **HID 专属单线程（Rust `hid-poller` Thread）**：独占持有 `hub_core::Hid` 实例与全部长连接 `HidDevice` 句柄，按设备活跃态（活跃期 30–60 秒、浅休眠期退避缓存）串行调度 2.4G 报文收发与 30 秒未知设备扫描任务，绝不将任何 `HidDevice` 指针暴露给其他线程或 Swift 层。
2. **iDevice 异步运行时线程（Rust `tokio` Single-Threaded Runtime）**：运行 `idevice` 的 `usbmuxd` 监听、`heartbeat` 保活、`diagnostics_relay` 与 `companion_proxy` 轮询（默认 120 秒一次，菜单展开时可触发防抖立即刷新），与 HID 阻塞 I/O 完全解耦。
3. **macOS 原生采集器（Swift Actor `MacNativeCollector`）**：在 Swift 侧负责零成本的 `AppleSmartBattery` IOKit 通知监听、`IOPSCopyPowerSourcesInfo`、`system_profiler SPBluetoothDataType -json` 解析，以及用户显式开启后的 `CoreBluetooth` Continuity / GATT 监听。
4. **状态归并器与小组件发布器（Swift `BatteryStore`）**：将 Rust C-FFI 返回的 JSON 快照与 `MacNativeCollector` 快照按统一主键归并、去重（例如同一只双模鼠标同时存在有线充电 PID 与 2.4G 接收器 PID 时自动合并充电状态），原子写入 App Group 共享目录并按阈值节流刷新 `WidgetKit`。

### 2.2 仓库目录结构规划

```text
OmniBattery/
├── Cargo.toml                         # Rust Workspace 根配置
├── deny.toml                          # cargo-deny 许可证门禁（严禁 GPL/AGPL 混入）
├── THIRD_PARTY_NOTICES.md             # 上游 MIT/Apache/BSD 版权声明完整归档
├── docs/
│   └── OmniBattery_Architecture_and_Pruning_Spec.md
├── crates/
│   ├── hub-core-fork/                 # 裁剪自 battery-hub v3.0.0-beta.2 rust/hub-core (MIT)
│   │   ├── Cargo.toml
│   │   └── src/
│   │       ├── lib.rs                 # 保留 Reading, Parts, LogicalDevice, Monitor, Poller
│   │       ├── hid.rs                 # 注入 UsagePage >= 0xFF00 硬过滤守卫
│   │       ├── cable.rs               # 有线充电 PID 与 2.4G 接收器自动配对合并
│   │       ├── poller.rs              # 休眠退避与状态分类机
│   │       ├── platform/
│   │       │   └── report.rs          # macOS SendOutputReport / GetInputReport 独立超时句柄实现
│   │       └── drivers/               # 保留 40+ 厂商驱动 + Keychron 0x51/0x52 新增驱动 + inspector 扫描器
│   └── omnibattery-core/              # 聚合 hub-core-fork + jkcoxson/idevice 并暴露 C-FFI
│       ├── Cargo.toml
│       ├── include/
│       │   ├── module.modulemap       # Clang Module 映射供 Swift 直接 import
│       │   └── omnibattery_core.h     # C ABI 头文件
│       └── src/
│           ├── lib.rs                 # FFI 导出入口与错误边界（catch_unwind 保护）
│           ├── idevice_worker.rs      # iPhone / iPad / Apple Watch 采集与 Watch 3分钟充电过期机
│           └── snapshot.rs            # Rust 侧统一设备状态序列化模型
├── macos/
│   ├── project.yml                    # XcodeGen 工程定义（主程序 Unsandboxed + 小组件 Sandboxed）
│   ├── Shared/
│   │   ├── UnifiedBatteryModels.swift # 主程序与 Widget 共享的向后兼容 Codable 模型
│   │   └── AppGroupStore.swift        # 原子读写 group.com.jingyao.omnibattery/snapshot.v1.json
│   ├── OmniBatteryApp/
│   │   ├── Info.plist
│   │   ├── OmniBatteryApp.entitlements
│   │   ├── OmniBatteryApp.swift       # MenuBarExtra 入口、启动清理残留旧版 Widget 进程
│   │   ├── Bridge/
│   │   │   └── RustCoreBridge.swift   # 封装 C-FFI 调用与 JSON 解码
│   │   ├── Collectors/
│   │   │   ├── MacPowerCollector.swift       # AppleSmartBattery + SMC 功率读取（吸收 whatbattery）
│   │   │   ├── SystemBTCollector.swift       # 零权限 ioreg + system_profiler SPBluetoothDataType
│   │   │   ├── ContinuityBLECollector.swift  # 可选开启：0x004C 广播与 0x180F GATT（吸收 voltio）
│   │   │   └── HeadsetCLIBridge.swift        # 可选开启：外部 headsetcontrol -o json 进程管道
│   │   └── Views/
│   │       ├── MenuBarPopoverView.swift      # 紧凑卡片列表、分耳电量环、休眠/离线角标
│   │       ├── UnknownDeviceScanSheet.swift  # 30秒开关机未知 2.4G 设备引导式扫描向导
│   │       └── SettingsView.swift            # 轮询间隔、低电提醒、开机自启 (SMAppService)、跨机节点
│   └── OmniBatteryWidget/
│       ├── Info.plist
│       ├── OmniBatteryWidget.swift           # Small(单设备/2x2环)、Medium(4设备)、Large(8设备列表)
│       └── OmniBatteryWidget.entitlements    # com.apple.security.app-sandbox + application-groups
├── openspec/                          # OpenSpec 规格与变更提案目录
├── scripts/
│   ├── build-rust-universal.sh        # 编译 arm64 + x86_64 静态库并 lipo 合并为 libomnibattery_core.a
│   └── probe-local-devices.rs         # Phase 0 独立 CLI 真机联调脚本
└── packaging/
    └── homebrew/
        └── omnibattery.rb             # Homebrew Cask 模板
```

### 2.3 统一设备快照数据契约（Rust 与 Swift App Group 共享 Schema）

所有采集通道最终归一化为同一套向后兼容 JSON 结构（新增字段全部使用 `Option` / 默认值）：

```json
{
  "schemaVersion": 1,
  "generatedAtUnix": 1797833600,
  "hostName": "Mac-mini-M4",
  "devices": [
    {
      "id": "hid:3554:f503:vgn-mouse",
      "displayName": "VGN 蜻蜓无线鼠标",
      "category": "mouse",
      "transport": "usb_2_4g",
      "sourceDriver": "hub_core::kysona",
      "capacityPct": 85,
      "voltageMv": 4045,
      "parts": null,
      "chargingState": "discharging",
      "chargingConfirmedAtUnix": null,
      "presence": "asleep",
      "lastUpdatedUnix": 1797833420,
      "isStale": false
    },
    {
      "id": "idevice:watch:00008301-XXXX",
      "displayName": "Apple Watch",
      "category": "watch",
      "transport": "wifi_companion",
      "sourceDriver": "idevice::companion_proxy",
      "capacityPct": 72,
      "voltageMv": null,
      "parts": null,
      "chargingState": "discharging",
      "chargingConfirmedAtUnix": null,
      "presence": "online",
      "lastUpdatedUnix": 1797833580,
      "isStale": false
    }
  ]
}
```

## 3. 开源模块逐文件裁剪与 macOS 移植方案

### 3.1 `battery-hub` (`v3.0.0-beta.2` `rust/hub-core`) 精确裁剪表

上游仓库：[battery-hub/battery-hub](https://github.com/battery-hub/battery-hub)（MIT 许可证）。其 `v3.0.0-beta.2` 分支已将设备驱动层重构为纯 Rust crate `rust/hub-core`，底层依赖跨平台 `hidapi = "2.6"`、`regex = "1"`、`serde = "1"`，且所有 Win32 专属调用均已集中隔离在 `#[cfg(windows)]` 条件编译块下，天然具备在 macOS 直接编译的基础。

| 上游路径（相对于 `rust/`） | 裁剪决策 | 具体改造动作与工程依据 |
| :--- | :--- | :--- |
| `app/*`（全部前端与 Tauri 壳） | **整目录剔除** | 含 Windows 任务栏、注册表 `winreg.rs`、NSIS 安装脚本，macOS 改用原生 SwiftUI `MenuBarExtra` + `WidgetKit`，体积更小且原生支持桌面小组件 |
| `hub-core/src/drivers/*`（全部 40+ 驱动与 `table/devices1..4.rs`） | **完整保留并扩展** | 直接获得 Compx/VGN (`kysona.rs`/`compx.rs`)、罗技 (`hidpp.rs`/`lightspeed.rs`)、雷蛇 (`razer.rs`)、博通 (`beken.rs`)、中颖 (`sinowealth.rs`)、Akko/Telink (`akko.rs`)、迈从 (`mchose*.rs`)、索尼 (`inzone.rs`/`pulse3d.rs`) 及 `inspector.rs` 未知设备扫描器；额外合入 [dolfbarr/keychron-battery](https://github.com/dolfbarr/keychron-battery)（MIT）的 Keychron `3434:d030` Feature Report `0x51 -> 0x52` 驱动 |
| `hub-core/src/{device.rs, cable.rs, poller.rs, monitor.rs, estimate.rs, history.rs}` | **完整保留** | `cable.rs` 自动把同一设备插线充电时的有线 USB PID 与 2.4G 接收器 PID 合并为单张卡片；`poller.rs` 已处理好鼠标浅休眠时的最后有效电量保持逻辑 |
| `hub-core/src/hid.rs` | **保留 + 注入 15 行 macOS 过滤守卫** | 在 `Hid::list()` 将 `self.api.device_list()` 转换为 `RawInfo` 时，在 macOS 下强制过滤 `i.usage_page() >= 0xFF00`（剔除 `0x01` 通用桌面键鼠集合与 `0x0C` 媒体键集合），确保绝不触发 macOS Input Monitoring TCC 弹窗或 `kIOReturnExclusiveAccess` |
| `hub-core/src/win/report.rs` | **替换为跨平台 `platform/report.rs`（约 35 行）** | 上游在非 Windows 下默认返回空失败；但在 `compx.rs` 等键盘驱动中，设备纯电池供电时不响应普通 Interrupt `write`，必须发 Control Pipe Output Report。在 `#[cfg(target_os = "macos")]` 下直接开启独立超时工作线程调用 `hidapi::HidDevice::send_output_report(&[u8])` 与 `get_input_report(&mut [u8])`（`hidapi` 在 macOS 底层直接映射到 `IOHIDDeviceSetReport(kIOHIDReportTypeOutput)`） |
| `hub-core/src/win/{serial.rs, processes.rs, listen.rs, overlapped.rs}` | **MVP 保持非 Windows 空桩，二期按需补齐** | `overlapped.rs` 为 Win32 专属直接删除；`processes.rs` 在 macOS 改为注入 Swift 传入的当前运行冲突驱动列表（如 `Logi Options+`、`Razer Synapse`、`iCUE`），避免并发争抢同一 HID 接口；`serial.rs` 仅影响极少数虚拟串口耳机/鼠标，二期用 `/dev/cu.usbmodem*` 补齐 |
| `hub-core/src/system/{devnode.rs, ble.rs, apple.rs, misiom.rs, usb_watch.rs, scan.rs}` | **整目录剔除（移除 `windows = "0.62"` 依赖）** | 均为 Windows 设备管理器 `cfgmgr32`、XInput 与 WinRT 蓝牙封装；macOS 侧的蓝牙、Apple Continuity 与 `IOHIDManager` 热插拔事件统一由 Swift 原生层提供 |
| `hub-core/src/support/{http.rs, relay.rs}` | **整文件剔除** | 上游用于向作者 Cloudflare Worker 提交未知设备诊断包；剔除后保证 Rust 核心库 0 HTTP 外发代码 |

#### 本机两颗已挂载 2.4G 接收器的直接对接验证路径

经本机 `ioreg -r -c IOHIDDevice` 实测确认：

1. **`Compx VGN Mouse 2.4G Receiver`（`VID=0x3554`, `PID=0xF503`，有线充电伴生 `VGN F1 PRO MAX` `PID=0xF506`）**：已暴露独立厂商集合 `UsagePage=0xFF02, Usage=0x0002` 与 `0xFF04/0x0002`，被 `hub-core/src/drivers/kysona.rs` 原生匹配（`KNOWN_VENDOR_IDS = [0x3554]` 且含 `0xFF02/0x0002`）。轮询时先发 17 字节在线检测帧 `[0x08, 0x03, 0..0, 0x4a]`（回包 Byte 6 为 `0` 代表鼠标闲置 10 秒进入浅休眠或已切至有线充电，直接复用缓存电量），在线时再发电量查询帧 `[0x08, 0x04, 0..0, 0x49]`，一步拿到精确百分比、充电标志与大端序毫伏电压（`mV`）；当 `0x3554:0xF506` 有线充电端点同时接入时自动折叠入 `hid:3554:f503` 单卡并同步回写最新充入电量缓存。
2. **`2.4G Wireless Device`（`VID=0x1A2C`, `PID=0x7FFF`，狼蛛 `AULA S99` 等中微爱芯 Semico 公版 2.4G 键盘接收器）**：已暴露免权限厂商集合 `UsagePage=0xFF01, Usage=0x0001`（Interface 2，64 字节无编号 Input/Output Report，`MaxFeatureReportSize = 0`）。**2026-12-22 实验室真机验证定论（归入硬件固件支持边界表）**：该公版接收器的 `0xFF01:0x0001` 为纯单向下发灯效/握手通道，固件层面不实现 2.4G HID 电量查询与回传（发送 Semico `AA 55 CC 33 0E` 查询及 `GetReport` 均零回包，官方驱动在 2.4G 模式下同样无百分比电量）；该系列键盘仅在切至蓝牙模式（如 `AULA-S99-5.2-1` / `AULA-F87Pro 5.0`）时通过标准蓝牙电量服务上报电量。

### 3.2 `jkcoxson/idevice` (`=0.1.68`) 最小化裁剪方案

上游仓库：[jkcoxson/idevice](https://github.com/jkcoxson/idevice)（MIT 许可证）。该库默认 `full` 特性包含 40 余个 iOS 调试、刷机、截图与自动化测试子模块，必须关闭默认特性做精准裁剪：

```toml
[dependencies]
# 严格锁死精确小版本，规避 0.1.x 阶段性 API 破坏性变更
idevice = { version = "=0.1.68", default-features = false, features = [
    "ring",               # 纯 Rust + 轻量汇编 TLS 后端，彻底摆脱 aws-lc CMake 与 OpenSSL 动态库依赖
    "usbmuxd",            # 连接 macOS /var/run/usbmuxd 枚举 USB 与局域网 Wi-Fi Sync 设备
    "tcp",                # Wi-Fi Lockdown 网络传输支持
    "diagnostics_relay",  # 读取 iPhone / iPad 的 GasGauge 与 IORegistry AppleSmartBattery 字典
    "companion_proxy",    # 透过配对 iPhone 读取 Apple Watch 设备列表与电量信息
    "heartbeat",          # 维持无线 Lockdown 长连接心跳防止超时断连
] }
```

- **剔除的 35+ 冗余模块**：`aws-lc`、`openssl`、`afc`、`house_arrest`、`installation_proxy`、`restore*`、`xctest`、`wda`、`dvt`、`display_stream`、`remote_pairing`、`mobilebackup2`、`wasm` 等全部不参与编译。
- **Apple Watch 充电状态“假死”修正状态机（吸收 `barttery` 经验）**：
  - **问题根因**：iOS `companion_proxy` 返回的配对 Apple Watch 充电标志在手表从充电器取下后经常无限期保留缓存值，且当 iPhone 仅通过蓝牙被发现（未走 Wi-Fi 或 USB）时无法访问 `companion_proxy`。
  - **工程对策**：仅在 iPhone 处于 USB 或 Wi-Fi `usbmuxd` 在线时查询 Watch；记录每次收到 Watch 电量实际增长或实时电源充电事件的时间戳 `charging_confirmed_at`，若连续 180 秒无实时电源事件续期且电量未上升，自动将 `chargingState` 降级回 `discharging`。

### 3.3 macOS 原生电源与蓝牙分层采集方案（吸收 `whatbattery`、`voltio`、`stats`）

该层直接在 Swift 6 中实现，零第三方外部依赖：

1. **Mac 本机电源模块（`MacPowerCollector.swift`，参考 MIT 仓库 [darrylmorley/whatbattery](https://github.com/darrylmorley/whatbattery) 与 [exelban/stats](https://github.com/exelban/stats)）**：
   - 通过 `IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))` 注册 `IOServiceAddInterestNotification` 被动接收系统充放电变更，零轮询开销。
   - **2026 新版 macOS 兼容红线**：绝不读取已在 2026 年新版 macOS 顶层移除的 `AppleRawMaxCapacity`，也不用被系统锁定百分比的 `MaxCapacity`；统一使用 `NominalChargeCapacity / DesignCapacity` 计算真实健康度，使用 SMC 电源轨键值 `PPBR`（电池轨实时功率）与 `PDTR`（适配器输入功率）替代在 Apple Silicon 上常驻旧值的 `BatteryPower` 字段。在 Mac mini M4 等无内置电池机型上，`IOServiceMatching("AppleSmartBattery")` 返回空时自动将本机电源卡折叠（若插有 USB HID UPS 则从 `IOPSCopyPowerSourcesInfo` 自动识别展示 UPS 电量）。
2. **L0 零权限蓝牙模块（`SystemBTCollector.swift`，默认开启）**：
   - 监听 `IOPSNotificationCreateRunLoopSource` 获取妙控键盘/鼠标/触控板电量事件，并辅以每 60 秒（或用户点击菜单栏展开瞬间）异步执行 `system_profiler SPBluetoothDataType -json`（实测耗时约 `80–110ms`，0 TCC 弹窗），提取 `device_connected` 下所有包含 `device_batteryLevelMain`、`device_batteryLevelLeft`、`device_batteryLevelRight`、`device_batteryLevelCase` 的设备。
   - 对罗技 BLE 直连设备，检查 `IsSecureEventInputEnabled()`：当浏览器密码框激活安全输入锁时，暂停任何主动 HID++ BLE (`0xFF43`) 请求，平滑回退至 L0 系统蓝牙缓存（规避 [AprilNEA/OpenLogi#1799](https://github.com/AprilNEA/OpenLogi/issues/1799) 记录的 `0xE00002E2` 写入拒绝）。
3. **L1 可选增强 BLE 模块（`ContinuityBLECollector.swift`，参考 MIT 仓库 [Mohit-Sharma-ML/voltio](https://github.com/Mohit-Sharma-ML/voltio) `PowerCore`）**：
   - 默认关闭（保持首次安装全流程 0 权限弹窗）；当用户在偏好设置中主动勾选「AirPods 开盖未连接广播检测与 BLE 1% 实时订阅」时，才初始化 `CBCentralManager` 触发系统蓝牙授权。
   - 解析 Apple 厂商自定义广播帧（Company ID `0x004C`，Type `0x07` Proximity Pairing）解码左右耳与充电盒电量及充电位掩码，并对已连接非 Apple 外设按 `retrieveConnectedPeripherals(withServices: [CBUUID(string: "180F")])` 订阅 `0x2A19` 电量通知（不做全频道盲扫以压低 `bluetoothd` CPU 占用）。

## 4. C-FFI 边界契约与菜单栏 / WidgetKit 协同机制

### 4.1 极简 C-FFI 接口头文件（`omnibattery_core.h`）

为避免跨语言复杂结构体对齐陷阱，Rust 与 Swift 之间采用**不透明引擎指针 + JSON 字符串快照值传递**，所有 FFI 入口均用 `std::panic::catch_unwind` 包裹，确保任何单个驱动解析异常绝不导致宿主菜单栏崩溃：

```c
#ifndef OMNIBATTERY_CORE_H
#define OMNIBATTERY_CORE_H

#include <stdint.h>
#include <stdbool.h>

typedef struct OmniBatteryEngine OmniBatteryEngine;

// 创建并启动内部单线程 HID 轮询器与 Tokio idevice 工作器
// config_json: 传入轮询周期、自定义未知设备规则路径、当前运行中的冲突驱动进程名列表
OmniBatteryEngine* ob_engine_create(const char* config_json);

// 非阻塞拉取最新聚合快照 JSON（涵盖 2.4G HID 设备与 USB/Wi-Fi iOS/Watch 设备）
// 返回堆分配 UTF-8 字符串，调用方必须调用 ob_string_free 释放
char* ob_engine_read_snapshot_json(const OmniBatteryEngine* engine);

// 手动触发一次即时刷新（例如用户点开菜单栏弹窗时调用，内部带 5 秒防抖）
void ob_engine_trigger_refresh(const OmniBatteryEngine* engine, bool include_idevice);

// 启动或轮询 30 秒未知 2.4G 设备开关机扫描器（供 UnknownDeviceScanSheet 向导调用）
char* ob_engine_unknown_scan_step_json(const OmniBatteryEngine* engine, const char* action_json);

// 释放 Rust 分配的 C 字符串
void ob_string_free(char* ptr);

// 优雅通知后台线程退出并回收资源（对存在挂起超时读的 HID 句柄安全驻留防堆损坏）
void ob_engine_destroy(OmniBatteryEngine* engine);

#endif
```

### 4.2 无沙盒主程序与沙盒 `WidgetKit` 扩展防坑设计

1. **XcodeGen 双 Target 签名矩阵**：
   - `OmniBattery.app`：`ENABLE_HARDENED_RUNTIME = YES`，`ENABLE_APP_SANDBOX = NO`，Entitlements 仅声明 `com.apple.security.application-groups`（`group.com.jingyao.omnibattery`）。由于采用 Rust 静态库 `libomnibattery_core.a` 直接链入主二进制，包内无第三方外部 `.dylib`，从根源上免除了 Hardened Runtime 忽略 `DYLD_LIBRARY_PATH` 的 `@loader_path` 改写负担。
   - `OmniBatteryWidgetExtension.appex`：`ENABLE_HARDENED_RUNTIME = YES`，`ENABLE_APP_SANDBOX = YES`，Entitlements 声明 `com.apple.security.app-sandbox` 与同一个 `com.apple.security.application-groups`。
2. **`chronod` 升级白屏自愈（根治 `CHSErrorDomain 1050`）**：
   - 应用覆盖升级后，macOS 后台常驻的旧版 Widget 扩展进程会导致 `chronod` 因磁盘 Bundle 版本号不匹配拒绝刷新时间线。主程序启动 `applicationDidFinishLaunching` 时，通过 `NSRunningApplication` 查找 Bundle ID 为 `com.jingyao.omnibattery.widget` 的旧扩展进程并发送 `terminate()`，随后刷新一次 Timeline。
3. **`chronod` 功耗节流阀（避免 `stats` 同款高 CPU 问题）**：
   - 主程序每次轮询更新内存状态后，对比上次写入磁盘的快照：仅当**任一设备电量变化 `>= 2%`、充放电或在线状态发生跳变、新增/移除设备、或距上次刷新已满 15 分钟**时，才执行临时文件原子替换（`write` -> `fsync` -> `rename` 到 `snapshot.v1.json`）并调用 `WidgetCenter.shared.reloadTimelines(ofKind:)`。
4. **macOS 26+ 菜单栏显隐引导**：
   - 针对新版 macOS 在「系统设置 → 菜单栏」新增的应用图标权限开关，首次启动若检测到状态栏按钮不可见或首次打开设置窗口时，提供一键跳转提示，防止用户误判程序未启动。

## 5. 开源许可证合规审计清单与隔离红线

主仓库定为 **MIT 许可证**，所有引入代码与协议参考严格执行以下分级合规表：

| 上游项目 | 许可证 | 集成方式 | 合规义务与隔离红线 |
| :--- | :--- | :--- | :--- |
| [battery-hub/battery-hub](https://github.com/battery-hub/battery-hub) (`rust/hub-core`) | **MIT** | 源码裁剪内嵌至 `crates/hub-core-fork` | **完全兼容**：保留上游原始 `Copyright` 与 `MIT LICENSE` 文本于目录及 `THIRD_PARTY_NOTICES.md` |
| [ruabmbua/hidapi-rs](https://github.com/ruabmbua/hidapi-rs) & C `hidapi` | **MIT / BSD-3-Clause** | Cargo 标准依赖静态链接 | **完全兼容**：在 `THIRD_PARTY_NOTICES.md` 附上 MIT / BSD 三句版版权声明 |
| [jkcoxson/idevice](https://github.com/jkcoxson/idevice) | **MIT** | Cargo 锁版本最小特性静态链接 | **完全兼容**：保留 MIT 版权声明 |
| [dolfbarr/keychron-battery](https://github.com/dolfbarr/keychron-battery) | **MIT** | 将 `0x51/0x52` 报文协议移植为 Rust 驱动模块 | **完全兼容**：源码注释与声明文件注明出处与 MIT 许可 |
| [darrylmorley/whatbattery](https://github.com/darrylmorley/whatbattery) | **MIT** | 借鉴 `AppleSmartBattery` / SMC 键值读取算法（不引入其 Pro 授权模块） | **完全兼容**：保留 MIT 版权归属说明 |
| [Mohit-Sharma-ML/voltio](https://github.com/Mohit-Sharma-ML/voltio) (`PowerCore`) | **MIT** | 借鉴 Continuity BLE `0x004C` 与 GATT 解析逻辑 | **完全兼容**：保留 MIT 版权归属说明 |
| [AprilNEA/OpenLogi](https://github.com/AprilNEA/OpenLogi) | **Apache-2.0 / MIT** | 双许可择 MIT 使用，参考 macOS HID++ 2.0 边界处理 | **完全兼容**：按 MIT 或 Apache-2.0 保留声明（若选 Apache-2.0 需同步保留 `NOTICE`） |
| [dkamioka/bluetooth-battery-tray](https://github.com/dkamioka/bluetooth-battery-tray) | **MIT** | 二期 Windows 节点借鉴 `SetupDiGetDeviceProperty` HFP 节点属性键 | **完全兼容**：保留 MIT 版权声明 |
| [Sapd/HeadsetControl](https://github.com/Sapd/HeadsetControl) | **GPL-3.0** | **严禁链接或随包捆绑**；仅提供外部路径探测（如 `/opt/homebrew/bin/headsetcontrol -o json`） | **进程与分发双隔离**：主仓库不包含其任何头文件或二进制；用户在设置页自行通过 Homebrew 安装后启用，不触发 GPL 传染 |
| `yurastegny/barttery` / `pwr-Solaar/Solaar` / `openrazer` | **GPL-2.0 / GPL-2.0+** | **黑名单：零代码复制**，仅阅读公开文档理解系统踩坑现象 | **严禁复制任何实现代码**：CI 配置 `cargo deny` 拒绝 `GPL-2.0` / `GPL-3.0` |
| `lihaoyun6/AirBattery` / `myfinder-device-battery` / `pymobiledevice3` | **AGPL-3.0 / GPL-3.0** | **黑名单：零代码复制** | **最高级别隔离**：绝不检出到工作区，杜绝任何代码片段混入 |

### `deny.toml` 自动化门禁基线

在 CI 与本地 `pre-commit` 中强制执行 `cargo deny check licenses`，仅放行以下 SPDX 标识符白名单：

```toml
[licenses]
allow = [
    "MIT",
    "Apache-2.0",
    "Apache-2.0 WITH LLVM-exception",
    "BSD-2-Clause",
    "BSD-3-Clause",
    "ISC",
    "Unicode-3.0",
    "Zlib",
]
confidence-threshold = 0.93
```

## 6. 分阶段立项实施路线图与确定性验收门禁

遵循「Spike 快速真机证伪 → Rigorous 规格化开发与独立只读审查」流程，拆分为四个阶段：

### Phase 0：本机硬件真机 Spike 证伪（预计 0.5 天）

- **开发内容**：在独立临时原型目录拉取 `hub-core` 核心代码与 `idevice = "=0.1.68"`，注入 `UsagePage >= 0xFF00` 过滤与 macOS `send_output_report` 补丁，编写无 UI 的 `probe-local-devices` CLI。
- **硬性止损与验收门禁**：
  1. 在 Mac mini M4 上**零系统权限弹窗**直接读出 `Compx VGN Mouse 2.4G Receiver (0x3554:0xF503)` 的实时电量百分比、充电标志、毫伏电压以及闲置 10 秒后的 `asleep` 状态；
  2. 对 `2.4G Wireless Device (0x1A2C:0x7FFF)` 的 `0xFF01:0x0001` 集合运行 30 秒开关机扫描器，确认该固件是否通过 HID 上报电量字节（若硬件固件本身不回传电量，如部分低端公版键鼠芯片，当场记录进硬件支持边界表，不空转死磕）；
  3. 验证本机已信任 iPhone（及配对 Apple Watch）通过 Wi-Fi / USB 的 `idevice` 读取延迟与电量准确性。

### Phase 1：Rust 核心静态库 + SwiftUI 菜单栏 MVP（预计 1.5–2 天）

- **开发内容**：初始化正式仓库与 `openspec/` 主规格，完成 `crates/hub-core-fork` 与 `crates/omnibattery-core` C-FFI 封装，编写 `scripts/build-rust-universal.sh` 产出 Universal 静态库 `libomnibattery_core.a`；基于 `xcodegen` 构建 SwiftUI `MenuBarExtra` 菜单栏面板（支持设备重命名、隐藏、低电量通知、固定指定外设电量到菜单栏图标旁、`SMAppService` 登录自启、中英双语本地化）。
- **确定性验收门禁**：
  1. `cargo test --workspace` 与 `cargo deny check licenses` 退出码 `0`；
  2. `nm -u` / `otool -L` 审计确认主二进制无 `URLSession` / `reqwest` / `curl` 外网请求符号；
  3. 后台静默运行 30 分钟平均 CPU 占用 `< 0.3%`，内存驻留 `< 35 MB`，显示器正常休眠不被 HID 轮询唤醒。

### Phase 2：沙盒桌面小组件（WidgetKit）与双机局域网汇总（预计 1.5 天）

- **开发内容**：实现 App Group 共享存储、4 种尺寸桌面小组件（单设备圆环、2×2 四宫格圆环、中等卡片、大尺寸 8 设备详情表）、升级启动残留扩展清理逻辑；同时提供一个极简跨平台 CLI 守护模式（`omnibattery-agent --serve 10.126.126.2:18788`），可在 Windows 台式机后台运行并将 Windows 侧 2.4G 外设快照经 EasyTier 内网只读汇总至 Mac mini M4 菜单栏与桌面小组件。
- **确定性验收门禁**：
  1. 模拟版本升级覆盖安装后，桌面小组件零 `CHSErrorDomain 1050` 报错且正常刷新；
  2. 1 小时静默期内 `chronod` 刷新触发次数 `<= 6` 次；
  3. Windows 节点离线或断网时，Mac 主面板在 1 次超时周期内优雅标记对应远端外设为 `stale`（离线灰显最后电量），绝不阻塞本地 UI 线程。

### Phase 3：签名公证与 Homebrew Tap 自动化发布（预计 0.5 天）

- **开发内容**：复用 `AuraCursor` 已跑通的 GitHub Actions Release 与 `JingYao152/homebrew-tap` 跨平台校验流水线（Universal Mach-O 双切片校验、SHA-256 校验、未配置付费证书前支持未签名归档守卫与 `xattr -cr` 提示，导入 Developer ID 证书与 `.p8` 密钥后一键切换 Apple Notarization 公证构建）。
- **确定性验收门禁**：
  1. `lipo -info` 确认 `x86_64 arm64` 双架构完整；
  2. `brew style`、`brew audit --cask --os=sequoia --arch=all` 与本机 `brew install --cask --dry-run` 全绿通过。
