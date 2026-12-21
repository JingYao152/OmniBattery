# license-and-privacy-guardrails Specification

## Purpose
定义仓库自研代码的 `MIT + NO CLAUDE License (MITNC-1.0 / LicenseRef-MITNC-1.0)` 授权基线、第三方依赖树 100% 宽松开源许可证门禁（`MIT / Apache-2.0 / BSD / ISC`）、外部 GPL 工具进程级隔离规则与主采集二进制零外网遥测约束。

## Requirements

### Requirement: 主二进制第三方依赖树 100% 宽松 SPDX 许可证门禁
主仓库自研代码使用 `LicenseRef-MITNC-1.0`（上游裁剪层 `hub-core-fork` 保留上游 `MIT` 并叠加 `LicenseRef-MITNC-1.0`），同时所有静态或动态链接进 `OmniBattery` 与 `libomnibattery_core.a` 的第三方 Rust crate MUST 仅使用 `deny.toml` 白名单内的宽松许可证（`MIT`、`Apache-2.0`、`Apache-2.0 WITH LLVM-exception`、`BSD-2-Clause`、`BSD-3-Clause`、`ISC`、`Unicode-3.0`、`Zlib`），严禁引入任何 `GPL`、`LGPL` 或 `AGPL` 依赖。

#### Scenario: 依赖树许可证合规检查通过
- **WHEN** 在仓库根目录执行许可证合规审计（`cargo deny check licenses` 或等价依赖许可证扫描）
- **THEN** 所有工作区成员及其传递依赖均命中宽松许可证白名单，零 `GPL` / `AGPL` / `LGPL` 违规项

### Requirement: 可选 GPL 外部工具严格保持分发与进程双隔离
针对 `Sapd/HeadsetControl`（GPL-3.0）等外部无线耳机命令行工具，仓库与安装包内 MUST NOT 包含其源码、头文件或预编译二进制；`HeadsetCLIBridge` MUST 仅在用户于设置中主动开启且本机已由用户自行安装可执行文件（如 `/opt/homebrew/bin/headsetcontrol`）时，通过独立子进程标准输出读取 `-o json` 结果。

#### Scenario: 未安装外部 `headsetcontrol` 时静默降级不报错
- **WHEN** 用户环境中不存在 `/opt/homebrew/bin/headsetcontrol` 与 `/usr/local/bin/headsetcontrol`
- **THEN** `HeadsetCLIBridge.detectInstalledBinary()` 返回 `nil`，主程序仅使用内置 `hub-core-fork` 驱动采集，不弹出错误提示

### Requirement: 核心采集守护层默认零外网请求
核心采集库 `hub-core-fork` 与 `omnibattery-core` MUST 剔除一切上游云端诊断中继与遥测上报模块（如 `relay.rs`、`http.rs`），默认运行期间不发起任何公网 HTTP/HTTPS 连接。

#### Scenario: 构建产物不包含公网 HTTP 客户端依赖
- **WHEN** 检查 `Cargo.toml` 与 `Cargo.lock` 依赖图
- **THEN** 依赖树中不包含 `reqwest`、`ureq`、`hyper` 或 `curl` 等 HTTP 客户端库
