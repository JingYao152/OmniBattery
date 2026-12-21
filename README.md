# OmniBattery

基于 **Google 软件工程研发规范 × OpenSpec 规格驱动 × 多 Agent 四泳道零冲突并行架构** 构建的 macOS 14+ 全生态设备电量监控工具（Apple 全家桶 + 蓝牙外设 + 40+ 品牌 2.4G 无线接收器键鼠耳机）。前端 100% 采用 **Apple 官方 Human Interface Guidelines (HIG)** 原生设计系统（Control Center 毛玻璃材质、`SF Symbols 6` 分层渲染、圆体等宽数字与三尺寸 `WidgetKit` 同构圆环组件）。

## 1. 工程治理与文档体系（Google SWE Practices）

- **系统立项与开源裁剪总设计**：`docs/OmniBattery_Architecture_and_Pruning_Spec.md`
- **架构决策记录（ADR）**：
  - `docs/adr/ADR-0001-dual-process-sandbox-split.md`（无沙盒主程序静态链接 Rust FFI + 沙盒 WidgetKit 双进程隔离）
  - `docs/adr/ADR-0002-apple-hig-native-design-system.md`（采用 Apple 原生 HIG 视觉体系）
- **多 Agent 并行手册与目录所有权**：`AGENTS.md`（`CLAUDE.md` 软链同步）、`OWNERS.md`、`CONTRIBUTING.md`
- **OpenSpec 主规格与四泳道并行变更集**：
  - 主规格（5 域）：`openspec/specs/{hid-24g-collector,apple-ecosystem-collector,menubar-and-widget-sync,license-and-privacy-guardrails,apple-hig-design-system}/spec.md`
  - 并行变更提案（4 泳道）：`openspec/changes/{lane-a-hid-24g-drivers,lane-b-idevice-live-poller,lane-c-macos-power-bt-store,lane-d-apple-hig-experience}/`

## 2. 多 Agent 并行开发快速启动

四条并行泳道拥有物理互斥的可写目录边界，可同时交由 Claude Code、Codex、Gemini / GemBridge 或 Antigravity 在独立 `git worktree` 中并发推进：

```bash
# 查看当前 Worktree 拓扑与 4 条 OpenSpec 并行变更状态
./scripts/agent-lane.sh list

# 为不同 Agent 派生隔离 Worktree（自动创建于 ../OmniBattery-worktrees/<lane-slug>）
./scripts/agent-lane.sh spawn claude lane-a-hid-24g-drivers
./scripts/agent-lane.sh spawn codex  lane-b-idevice-live-poller
./scripts/agent-lane.sh spawn gemini lane-c-macos-power-bt-store
./scripts/agent-lane.sh spawn claude lane-d-apple-hig-experience
```

## 3. 一键确定性预提交门禁（Google Presubmit Gate）

每次提交与独立只读审查前，运行单一命令完成全套 6 项确定性校验：

```bash
./scripts/verify-all.sh
```

1. **OpenSpec 严格验证**：校验全部 5 份主规格与所有活跃并行 `openspec/changes/*` 提案；
2. **Rust 单元与集成测试**：`cargo test --workspace --all-features`；
3. **Rustdoc 100% 注释覆盖门禁**：`#!(deny(missing_docs))` + `RUSTDOCFLAGS="-D warnings" cargo doc`；
4. **SPDX 宽松许可证与零 HTTP 依赖审计**：拒绝任何 `GPL / AGPL` 或外网 HTTP 客户端 crate；
5. **Swift 6 双 Target Release 构建**：自动执行 `xcodegen generate` 并编译 `OmniBattery.app` 与沙盒 `OmniBatteryWidgetExtension.appex`；
6. **Mach-O 二进制安全审计**：校验主二进制 `NETWORK_SYMBOLS_COUNT=0` 且 `0` 外部第三方 `.dylib`。
