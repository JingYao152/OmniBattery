# OWNERS.md — OmniBattery Module Ownership & Frozen Contracts

Machine-verifiable ownership authority for `OmniBattery` (`project_id: omnibattery`, `collab_scope: project:omnibattery`, `default_base_branch: main`). All worktree `check-scope` checks and parallel lane assignments defer to this file and `AGENTS.md`.

## 1. Parallel Module Seams (Mutually Exclusive Lanes)

| Lane | Allowed Path Prefixes | Scope Notes |
| :--- | :--- | :--- |
| `lane-a-hid-24g-drivers` | `crates/hub-core-fork/**`, `scripts/probe-local-devices.rs` | 2.4GHz USB HID vendor protocols, `UsagePage >= 0xFF00` zero-TCC guard, 30s power-cycle scanner |
| `lane-b-idevice-live-poller` | `crates/omnibattery-core/src/**` | `idevice` USB/Wi-Fi `TcpProvider` + IPv6 `scope_id` + `CachedIp` backoff, Watch `companion_lockdown` proxy, C-FFI aggregation worker |
| `lane-c-macos-power-bt-store` | `macos/OmniBatteryApp/Collectors/**`, `macos/OmniBatteryApp/Bridge/**`, `macos/OmniBatteryApp/Notifications/**`, `macos/OmniBatteryApp/Store/**`, `macos/Tests/**` | `AppleSmartBattery`/SMC, L0 zero-TCC Bluetooth, paired-gated Continuity BLE, external `headsetcontrol` JSON CLI bridge, `@MainActor` dashboard store & Swift 6 behavioral tests |
| `lane-d-apple-hig-experience` | `macos/Shared/DesignSystem/**`, `macos/Shared/History/**`, `macos/OmniBatteryApp/Views/**`, `macos/OmniBatteryWidget/**` | Apple HIG native design tokens, Control Center translucent cards, sparklines, Settings, and Sonoma/Sequoia WidgetKit families (excluding frozen `Info.plist`/`*.entitlements`) |
| `lane-docs-packaging` | `openspec/changes/**`, `openspec/specs/**`, `docs/**`, `packaging/**`, `site/**` | OpenSpec changes/specs, ADRs, Homebrew Cask template, and GitHub Pages bilingual documentation |

Governance root files (`AGENTS.md`, `OWNERS.md`, `CONTRIBUTING.md`, `.github/workflows/**`, `brain/**`, `.agents/skills/**`, `scripts/{verify-all,preflight-release,release,update-cask,install-local,build-rust-universal,check-brain-integrity,agent-lane}.sh`) are owned by the Matcha Coordinator or dedicated governance tasks.

## 2. Frozen Shared Contracts (GembridgeCF Lease Required)

The following paths are **read-only during parallel lane execution**. Any edit requires a single-owner task and an active `collab_board(action="claim_lease", scope="project:omnibattery", paths=[...], ttl_sec=...)` lease:

- `crates/omnibattery-core/include/omnibattery_core.h`
- `crates/omnibattery-core/include/module.modulemap`
- `macos/Shared/UnifiedBatteryModels.swift`
- `macos/Shared/AppGroupStore.swift`
- `Cargo.toml`
- `Cargo.lock`
- `deny.toml`
- `macos/project.yml`
- `macos/OmniBatteryApp/Info.plist`
- `macos/OmniBatteryApp/OmniBatteryApp.entitlements`
- `macos/OmniBatteryWidget/Info.plist`
- `macos/OmniBatteryWidget/OmniBatteryWidget.entitlements`
- `openspec/config.yaml`

## 3. Human-Approval-Gated Surfaces

Changes touching these areas require explicit human approval before execution and before merge (see `AGENTS.md` Section 6):

- HID `UsagePage >= 0xFF00` zero-TCC filter, OS entitlements (`*.entitlements`), `Info.plist` privacy/network usage keys, and outbound network/telemetry symbol zero-count invariant
- Experimental HID Feature/Output write or control reports to physical USB/2.4GHz hardware receivers
- Permissive SPDX dependency policy (`Cargo.toml`, `deny.toml`) and GPL process isolation (`headsetcontrol` external CLI only)
- Developer ID code signing, Apple notarization, GitHub Releases, GitHub Pages, and `homebrew-tap` publication
- Remote `git push`, branch deletion, and destructive data/git operations
