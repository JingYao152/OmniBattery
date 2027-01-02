# AGENTS.md — OmniBattery Engineering & Multi-Agent Handbook

This repository uses a self-contained Poteto + Google SWE + OpenSpec engineering workflow for **Gemini App**, **GembridgeCF**, **Hindsight**, and **Mira Terminal / Codex**. All contributors and agents MUST follow this file, `OWNERS.md`, `CONTRIBUTING.md`, `openspec/config.yaml`, and `.agents/skills/poteto-mode/SKILL.md`.

## 0. Fixed Project Identity (Never Derive from Worktree Basename)
```yaml
project_id: omnibattery
hindsight_bank: project:omnibattery
collab_scope: project:omnibattery
default_base_branch: main
```
All skills and scripts MUST read `project_id`, `hindsight_bank`, and `collab_scope` from this block rather than inferring them from a worktree directory name.

## 1. Authority & Memory Split (Conflict Precedence)
Conflict resolution strictly follows this hierarchy (highest to lowest):
1. Explicit user instructions & Human-Approval Gates
2. `AGENTS.md` & `OWNERS.md` & `CONTRIBUTING.md` (engineering rules, module ownership, frozen contracts, Apple HIG & Rust/C-FFI/Swift 6 guardrails)
3. `openspec/config.yaml`, `openspec/specs/`, `openspec/changes/<id>/tasks.md`, and `docs/adr/` (functional specs, execution tasks, architecture decisions)
4. `brain/` (Git-tracked project knowledge inherited by every worktree; verified by `./scripts/check-brain-integrity.sh --mode project`)
5. Hindsight (`project:omnibattery` for cross-session project recall & mental models; `global` for cross-project stable rules only — never duplicate full repo docs or store secrets/PII/private repo data in `global`)

GembridgeCF `collab_board` coordinates ephemeral DAG execution, handoffs, and frozen-file leases strictly within the permissions above; it never expands upper-layer permissions or stores permanent architecture truth.

## 2. Blast-Radius Tiering, Documentation-as-Code & Lifecycle
Classification priority: **Human-Approval Gates / Frozen Contracts / Architecture Boundaries > Explicit User Request > File & Line Count**. Any change not clearly matching Trivial or Spike defaults to **Rigorous Mode**.

1. **Trivial / Read-Only**: Read-only investigation, doc tweaks, or single-file `<= 15` line local fix that touches ZERO approval gates, frozen contracts, or public interfaces. Execute directly and run targeted verification.
2. **Spike Mode**: Time-boxed `spike/*` isolated worktree for hardware report probing with explicit stop criteria and archived findings; cannot merge into `main` without graduating to Rigorous Mode.
3. **Rigorous Mode** (default for 2+ files, >15 lines, cross-module work, OpenSpec features, FFI/shared contracts, UI/WidgetKit/collector changes, or any approval-gated area):
   - **Spec first**: Architectural decisions land in `docs/adr/ADR-XXXX-*.md`; feature work binds to `openspec/changes/<change-id>/tasks.md` as the sole authoritative task list (`brain/plans/` holds only design trade-offs and links) and must pass `openspec validate <change-id> --strict` before coding.
   - **Documentation-as-Code**:
     - **Rust**: All crates enforce `#![deny(missing_docs)]` and `RUSTDOCFLAGS="-D warnings" cargo doc --workspace --no-deps --all-features` (`//!` module invariants + `///` items with `# Safety` / `# Errors`).
     - **C-FFI (`omnibattery_core.h`)**: All exported symbols require complete Doxygen / HeaderDoc (`@brief`, `@param`, `@return`, `@note` ownership & threading).
     - **Swift 6 (`macos/`)**: All public and cross-module types/methods/components require Apple DocC (`///`) comments and explicit `@MainActor`, `actor`, or `Sendable` isolation.
   - **Isolated worktree execution**: Spawn via `./scripts/agent-lane.sh spawn <gemini|codex|human> <lane-slug> --change <change-id>` and verify write scope via `./scripts/agent-lane.sh check-scope <lane-slug> --base <base_commit> -- <allowed-prefixes...>`.
   - **Verification**: Run `./scripts/verify-all.sh` and relevant journeys in `brain/verification.md` (and `.agents/skills/verify-omnibattery/SKILL.md`), binding concrete success evidence to the verified commit SHA.
   - **Independent read-only review** (`.agents/skills/review/SKILL.md`): **zero open `P0` + zero open unwaived `P1` + `./scripts/verify-all.sh` exit `0`** = LGTM (cap 2 review rounds; any code edit after approval invalidates prior approval/evidence).

## 3. Matcha Orchestration, Parallel Lanes & Frozen Contracts
- **Coordinator (Matcha)**: Decomposes work, enforces write-scope isolation, reviews diffs, and gates merges.
- **Skills in `.agents/skills/`**:
  - Core Poteto skills: `poteto-mode`, `how`, `plan`, `review`, `reflect`, `meditate`, `brain`
  - Project-specific skills: `verify-omnibattery`
- **Parallel Module Seams** (defer to `OWNERS.md` as machine-verifiable authority):
  - `lane-a-hid-24g-drivers`: `crates/hub-core-fork/**`, `scripts/probe-local-devices.rs` (2.4GHz USB HID vendor protocols, strict `UsagePage >= 0xFF00` zero-TCC filter)
  - `lane-b-idevice-live-poller`: `crates/omnibattery-core/src/**` (`idevice` USB/Wi-Fi `TcpProvider` + `scope_id` + `CachedIp` backoff, Watch `companion_lockdown` proxy, C-FFI worker)
  - `lane-c-macos-power-bt-store`: `macos/OmniBatteryApp/Collectors/**`, `macos/OmniBatteryApp/Bridge/**`, `macos/OmniBatteryApp/Notifications/**`, `macos/OmniBatteryApp/Store/**`, `macos/Tests/**`
  - `lane-d-apple-hig-experience`: `macos/Shared/DesignSystem/**`, `macos/Shared/History/**`, `macos/OmniBatteryApp/Views/**`, `macos/OmniBatteryWidget/**`
  - `lane-docs-packaging`: `openspec/changes/**`, `openspec/specs/**`, `docs/**`, `packaging/**`, `site/**`
- **Frozen Shared Contracts** (read-only during parallel execution):
  - `crates/omnibattery-core/include/omnibattery_core.h` & `crates/omnibattery-core/include/module.modulemap`
  - `macos/Shared/UnifiedBatteryModels.swift` & `macos/Shared/AppGroupStore.swift`
  - `Cargo.toml`, `Cargo.lock`, `deny.toml`
  - `macos/project.yml`, `macos/OmniBatteryApp/Info.plist`, `macos/OmniBatteryApp/OmniBatteryApp.entitlements`, `macos/OmniBatteryWidget/Info.plist`, `macos/OmniBatteryWidget/OmniBatteryWidget.entitlements`
  - `openspec/config.yaml`
- Modifying any frozen contract requires a single-owner task and an active GembridgeCF lease (`ttl_sec` between `60` and `3600`):
  1. `collab_board(action="resume", scope="project:omnibattery")`
  2. `collab_board(action="claim_lease", scope="project:omnibattery", paths=[...], ttl_sec=1800)`
  3. Record `lease_id`, exact `paths`, `owner`, and expiry; re-verify lease validity before sustained writes, after pauses, and before merge (stop immediately if expired).
  4. Release by exact `lease_id` after merge (never pass `all_mine=true`).

## 4. Three-Tier Proof-of-Work Verification
Every task must satisfy `brain/verification.md`, respecting the strict 3-tier command separation:
1. **Static Zero-Write Review Checks**: Read-only checks safe for independent reviewers (`./scripts/check-brain-integrity.sh --mode project`, `openspec validate --all --strict`, SPDX & zero-HTTP `cargo metadata` audit, `./scripts/update-cask.sh --self-test`).
2. **Isolated Execution Verification**: Commands that produce build caches or test artifacts inside the worker's isolated worktree (`./scripts/verify-all.sh`, `cargo test --workspace --all-features`, `RUSTDOCFLAGS="-D warnings" cargo doc`, Universal Rust + Swift 6 Release build, `OmniBatteryBehaviorTests`, Mach-O `nm -u` / `otool -L` zero-telemetry audit). Reviewers inspect the worker's raw outputs and artifacts rather than mutating the tree.
3. **Implementation / Release Mutation Operations**: `cargo fmt`, `(cd macos && xcodegen generate)`, `./scripts/install-local.sh` (hot-install to `~/Applications/OmniBattery.app`), `./scripts/release.sh`, and `./scripts/preflight-release.sh` — strictly limited to implementation or human-approved local install/release phases.

## 5. Three-Step Anti-Regression Closure
After every non-trivial bug fix or protocol discovery, record concrete closure evidence before merge:
1. **Remove flawed examples**: Delete or refactor flawed patterns across the repo and confirm via repo-wide search.
2. **Encode automated guardrails**: Add a Rust unit test, `OmniBatteryBehaviorTests` case, SPDX/Mach-O audit rule, or `./scripts/verify-all.sh` / `./scripts/preflight-release.sh` check and verify exit `0`.
3. **Persist durable knowledge**: Repo-specific non-automatable hardware/OS quirks MUST go into Git-tracked `brain/` (with valid `brain/index.md` reachability; Hindsight cannot substitute for Git-inherited repo knowledge), unless explicitly covered by an automated check. Cross-session lessons may additionally be retained in Hindsight (`project:omnibattery`).

## 6. Human-Approval Gates (Overrides `never-block-on-the-human`)
Pause for explicit human approval **before executing and before merging** any change involving:
- **HID / TCC / Sandbox / Network invariants**: Altering the `UsagePage >= 0xFF00` zero-Input-Monitoring filter, modifying `OmniBatteryApp.entitlements` / `OmniBatteryWidget.entitlements` / `Info.plist` privacy keys, changing the unsandboxed-host + sandboxed-widget App Group architecture, or introducing any outbound internet/HTTP dependency
- **Physical hardware write / control reports**: Sending experimental HID Feature/Output control reports to physical 2.4GHz receivers or peripheral firmware
- **License & dependency policy**: Adding non-permissive SPDX dependencies to `Cargo.toml` / `deny.toml` or bundling GPL binaries inside `OmniBattery.app` (`headsetcontrol` must remain an optional external user-installed CLI bridge; `OmniBattery-motion-showcase` stays strictly isolated)
- **Local host install, signing & public releases**: Running `./scripts/install-local.sh` against `~/Applications/OmniBattery.app` when replacing an active user session without request, Developer ID signing, Apple notarization, GitHub Releases, GitHub Pages deployment, or `JingYao152/homebrew-tap` updates
- **Remote push & destructive operations**: Normal or forced remote `git push`, branch deletion, or destructive data/git operations
