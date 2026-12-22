# Implementation Tasks: `apple-idevice-wifi-and-cache`

- [ ] **T1 — 校验 OpenSpec 变更包与写边界确认** (`openspec/changes/apple-idevice-wifi-and-cache/**`)
  - 在独立 Worktree `../OmniBattery-worktrees/apple-idevice-wifi-and-cache` 执行 `openspec status --change apple-idevice-wifi-and-cache` 与 `openspec validate --all --strict` 确认零错误。
- [ ] **T2 — 实现 `idevice-cache.v1.json` 原子持久化与三段式无线休眠防闪烁状态机** (`crates/omnibattery-core/src/idevice_cache.rs`)
  - 实现 `IdeviceCacheStore`（版本 `1`、同目录临时文件 + `fsync` + `rename`、60s/状态变更写盘节流、损坏 JSON 静默降级、启动预热）。
  - 实现 `0..=1200s -> Asleep`（含 `>180s` 未续期充电位自动回落 `Discharging`）、`1201..=21600s -> Offline + is_stale: true`、`>21600s -> 淘汰` 纯确定性状态演进函数与完整 `#![deny(missing_docs)]` Rustdoc 注释。
- [ ] **T3 — 接入 USB -> Wi-Fi Sync (`com.apple.mobile.wireless_lockdown`) 自动激活与 JSON 诊断动作** (`crates/omnibattery-core/src/idevice_worker.rs`, `crates/omnibattery-core/src/lib.rs`, `crates/omnibattery-core/src/unknown_scan.rs`)
  - 在 `EngineConfigPayload` 新增可选 `ideviceCachePath` 与 `autoEnableIosWifiSync`（默认 `true`）。
  - 在 `poll_single_usbmuxd_device` 的 USB 已配对会话中读取并按开关自动置位 `com.apple.mobile.wireless_lockdown` -> `EnableWifiConnections = true`（抽取纯逻辑辅助函数以便离线单测覆盖成功、已开启与锁屏拒绝分支），同步维护每台 iOS 设备的 `IdeviceOnboardingRecord`。
  - 在 `ob_engine_unknown_scan_step_json` 新增 `"idevice_status"` 与 `"set_idevice_wifi_auto_enable"` 路由分支，保持 `omnibattery_core.h` 零修改。
- [ ] **T4 — 补齐确定性单元测试、7/7 门禁验证与独立只读审查** (`crates/omnibattery-core/src/**`, `./scripts/verify-all.sh`)
  - 新增覆盖无线休眠三段式宽限期、180s 充电降级、重启原子缓存恢复、损坏 JSON 自愈、Wi-Fi Sync 自动置位状态流转与 FFI JSON 动作往返的单元测试。
  - 执行 `./scripts/verify-all.sh` 确保 7/7 EXIT 0（清理临时 `macos/build` 与 `macos/OmniBattery.xcodeproj`），确认 `git diff --name-only main...HEAD` 100% 落于 `crates/omnibattery-core/src/**` 与本 OpenSpec 目录。
  - 完成独立只读审查（0 P0 / 0 P1），提交至 `antigravity/feat/apple-idevice-wifi-and-cache`（**切勿自行 merge `main`**）并在 GemBridge `collab_board(scope="project:omnibattery", kind="done")` 登记交付。
