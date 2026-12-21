# ADR-0001: 无沙盒宿主主程序 + 沙盒 WidgetKit 扩展双进程架构与静态 FFI 链接

- **状态**：Accepted
- **日期**：2026-12-21
- **关联规格**：`openspec/specs/menubar-and-widget-sync/spec.md`、`openspec/specs/license-and-privacy-guardrails/spec.md`

## 1. 背景与问题
macOS 14+ 的桌面小组件（`WidgetKit`）由系统守护进程 `pkd` 与 `chronod` 托管，强制要求小组件扩展启用 `com.apple.security.app-sandbox`。然而，读取 iPhone / Apple Watch 无线电量必须连接 `/var/run/usbmuxd` Unix Domain Socket，读取第三方 2.4G 接收器电量必须访问厂商自定义 HID 页（`0xFF00..0xFFFF`），这两项能力在 App Sandbox 内均受系统拦截。此外，开启 Hardened Runtime 后，macOS 动态链接器会忽略 `DYLD_LIBRARY_PATH`，导致捆绑第三方 `.dylib` 极易在签名公证后崩溃。

## 2. 备选方案对比
1. **方案 A（全应用开启 App Sandbox 上架 Mac App Store）**：只能读取本机基础电量与标准 BLE `0x180F` 设备，彻底丧失 2.4G 接收器与 iPhone / Apple Watch Wi-Fi 采集能力，违背产品核心立项目的。
2. **方案 B（无沙盒主程序 + 动态库 `.dylib` 捆绑 C `libimobiledevice` + 沙盒小组件）**：需编写复杂构建脚本逐一改写 `@loader_path` 传递依赖，且 C `libimobiledevice` 配套工具链含 LGPL/GPL 传染风险。
3. **方案 C（采纳：无沙盒主程序静态链接 Rust `libomnibattery_core.a` + 沙盒 WidgetKit 扩展 + App Group JSON 原子快照）**：主程序保持 Unsandboxed + Hardened Runtime，将 MIT 许可的 `hub-core-fork` 与 `idevice` 编译为单一静态库直接链入主二进制（0 外部第三方 `.dylib`）；小组件保持严格沙盒，仅从 `group.com.jingyao.omnibattery/snapshot.v1.json` 只读解码快照。

## 3. 决策与已知风险对策
采纳**方案 C**，并强制配套两项工程防护：
- **防 `CHSErrorDomain 1050` 白屏**：主程序启动时自动检测并终止残留旧版 `com.jingyao.omnibattery.widget` 进程后再触发时间线重载。
- **防 `chronod` CPU 过载**：实施 `>= 2%` 电量差值、状态跳变或 15 分钟定时的三级刷新节流阀。
