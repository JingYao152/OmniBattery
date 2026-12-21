# AGENTS.md — OmniBattery Google SWE, OpenSpec & Multi-Agent Parallel Handbook

本手册适用于参与 `OmniBattery` 开发的全部 AI 智能体（**Claude Code**、**Codex**、**Gemini / GemBridge**、**Antigravity**、**Kiro**）与人类协作者。所有变更 MUST 同时遵守本仓工程契约与全局 `~/.claude/rules/git-multi-agent.md` 规范。

## 1. Google SWE × OpenSpec 研发闭环

本项目采用 Google 软件工程（Design Doc → ADR → Small CL → Automated Presubmit → Readability & LGTM Gate）与 **OpenSpec 规格驱动开发**深度融合的五步流程：

1. **规格先行（Design & OpenSpec Proposal）**：
   - 架构级决策先落盘 `docs/adr/ADR-XXXX-*.md`；功能开发绑定 `openspec/changes/<change-id>/`（含 `proposal.md`、`design.md`、`specs/<capability>/spec.md`、`tasks.md`）。
   - 执行前运行 `openspec status --change <change-id>` 与 `openspec validate <change-id> --strict`，未通过校验禁止写业务代码。
2. **爆炸半径三级分流（Blast-Radius Tiering）**：
   - **Trivial / Read-Only**（只读排查、文档微调、单文件 `<= 15` 行局部修复）：直执直验，免开子代理评审。
   - **Spike Mode**（`spike/*` 独立 worktree 硬件报文探路）：仅要求明确止损线、Fail-Fast 与结论归档，证伪即止。
   - **Rigorous Mode**（多文件模块、OpenSpec 变更、FFI 契约、UI 组件）：强制独立 `git worktree` + 完整 `scripts/verify-all.sh` 预提交门禁 + 独立只读审查。
3. **代码与文档注释同步落地（Documentation-as-Code）**：
   - **Rust**：所有 crate 开启 `#![deny(missing_docs)]`；模块头部 MUST 写 `//!` 职责与线程安全不变量，公开函数/类型 MUST 写 `///`（含 `# Safety`、`# Errors` 或边界条件），并通过 `RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps`。
   - **C-FFI（`omnibattery_core.h`）**：所有导出符号 MUST 具备完整 Doxygen / HeaderDoc（`@brief`、`@param`、`@return`、`@note` 内存所有权与线程模型）。
   - **Swift 6（`macos/`）**：所有公开与跨模块类型、方法、设计系统组件 MUST 具备 Apple DocC（`///`）注释，明确标注 `@MainActor`、`actor` 或 `Sendable` 并发隔离域。
4. **一键确定性预提交门禁（Automated Presubmit）**：
   - 提交与提审前 MUST 运行 `./scripts/verify-all.sh` 且退出码为 `0`（依次校验 OpenSpec、Rust 单测、Rustdoc 零警告、SPDX 许可证与零 HTTP 依赖、XcodeGen + Swift 6 Release 构建、Mach-O 二进制零外网符号与零第三方 `.dylib`）。
5. **独立只读代码评审（Independent Read-Only LGTM Gate）**：
   - 向新上下文只读评审者仅提供文件路径、`git diff main...HEAD`、`./scripts/verify-all.sh` 原始输出与 OpenSpec 验收场景。
   - **放行标准**：**零 `P0` / `P1` 阻塞缺陷 + `./scripts/verify-all.sh` 退出码 `0` = 即刻放行**（评审轮次上限 2 轮，禁止在主观 `P2` 风格上空转；同一报错连续重复 2 次无新线索立即熔断上报）。

## 2. 多 Agent 并行开发分道拓扑（Zero-Collision 4-Lane Matrix）

为支持 2–4 个 Agent 同时在独立 worktree（`../OmniBattery-worktrees/<lane-slug>`）并行推进且合并零冲突，代码树按目录物理切分为 **4 条互斥泳道** 与 **1 个冻结共享契约区**：

| 并行泳道 ID (`<lane-slug>`) | 绑定 OpenSpec Change | 独占可写路径（Write Scope） | 严禁越界修改路径 |
| :--- | :--- | :--- | :--- |
| `lane-a-hid-24g-drivers` | `lane-a-hid-24g-drivers` | `crates/hub-core-fork/**`、`scripts/probe-local-devices.rs` | `crates/omnibattery-core/**`、`macos/**` |
| `lane-b-idevice-live-poller` | `lane-b-idevice-live-poller` | `crates/omnibattery-core/src/**` | `crates/omnibattery-core/include/**`、`crates/hub-core-fork/**`、`macos/**` |
| `lane-c-macos-power-bt-store` | `lane-c-macos-power-bt-store` | `macos/OmniBatteryApp/Collectors/**`、`macos/OmniBatteryApp/Bridge/**`、`macos/OmniBatteryApp/Store/**` | `macos/Shared/**`、`macos/OmniBatteryApp/Views/**`、`macos/OmniBatteryWidget/**` |
| `lane-d-apple-hig-experience` | `lane-d-apple-hig-experience` | `macos/Shared/DesignSystem/**`、`macos/OmniBatteryApp/Views/**`、`macos/OmniBatteryWidget/**` | `crates/**`、`macos/OmniBatteryApp/Collectors/**` |

### 冻结共享契约区（Frozen Shared Contracts）
以下文件为跨泳道 ABI / Schema / 构建锚点，并行开发期间默认**只读冻结**：
- `crates/omnibattery-core/include/omnibattery_core.h` & `module.modulemap`
- `macos/Shared/UnifiedBatteryModels.swift` & `macos/Shared/AppGroupStore.swift`
- `Cargo.toml`、`deny.toml`、`macos/project.yml`

若任一 Agent 确需变更上述冻结文件，MUST 先通过 GemBridge `collab_board` 申请路径租约：
1. `collab_board(action="resume", scope="project:omnibattery")` 检查活跃租约与阻塞项；
2. `collab_board(action="claim_lease", scope="project:omnibattery", paths=[...], ttl_sec=900)` 锁定精确文件；
3. 合入主分支后按**单个 `lease_id` 精确释放**（**严禁传入 `all_mine=true`**）。

## 3. Worktree 与 GemBridge 记忆操作速查

```bash
# 为指定 Agent 创建隔离并行泳道 Worktree（位于 ../OmniBattery-worktrees/<lane-slug>）
./scripts/agent-lane.sh spawn claude lane-a-hid-24g-drivers
./scripts/agent-lane.sh spawn codex  lane-d-apple-hig-experience

# 查看当前所有活跃泳道与 OpenSpec 变更进度
./scripts/agent-lane.sh list

# 在任意 Worktree 内执行 Google Presubmit 全量确定性门禁
./scripts/verify-all.sh

# 合入 main 并确认 git status 干净后回收泳道 Worktree
./scripts/agent-lane.sh teardown lane-a-hid-24g-drivers
```

- **双轨记忆更新红线**：在 GemBridge `memory_manage(scope="project:omnibattery")` 中，永久架构与硬件踩坑写入 `omnibattery-architecture`（无 TTL），阶段冲刺进度仅允许 `supersede` 旧的 `omnibattery-status`（21 天 TTL）。
