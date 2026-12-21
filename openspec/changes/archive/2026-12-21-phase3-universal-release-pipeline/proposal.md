# 变更提案：`phase3-universal-release-pipeline`

## Why
`OmniBattery` 已在 `main`（`7409909`）完成核心 2.4G HID 驱动、Apple 生态采集、Apple HIG 界面与冷启动浅休眠持久化缓存闭环，但仍缺少面向公开发布的最后一公里工程基础设施：
1. 应用缺少符合 Apple HIG 规范的原生 Squircle 图标（`AppIcon.appiconset` / `AppIcon.icns`）；
2. 当前静态库与 Xcode 构建仅产出单架构 `arm64`，无法在 Apple Silicon 与 Intel Mac 上通过单一安装包通用运行；
3. 缺少支持双模（`--unsigned` Ad-hoc Hardened Runtime 与 Developer ID + Apple Notarization）的 `.zip`/`.dmg` 确定性打包与预检门禁，且 macOS 15 `amfid` 会直接 `SIGKILL` 携带受限 `com.apple.security.application-groups` entitlement 的无 Profile ad-hoc 签名应用；
4. 缺少 GitHub Actions CI/Release 自动化流水线、Homebrew Cask 确定性更新器与安全防误覆盖（反 `--clobber`）守卫；
5. 两项遗留 P2 体验细节待收口：浅休眠占位设备首次唤醒获得真实电量时 `AppGroupStore.shouldReloadWidget` 未显式检测 `hasKnownReading` 跳变；`BatteryDashboardStore.executeRefreshPass` 在异步采集完成前即读取 Rust 快照，冷启动首轮刷新可能错失 `hid-poller` 首帧。

## What Changes
1. **Apple HIG 原生 Squircle 图标生成（`scripts/generate-app-icon.swift` + `macos/`）**：
   - 新增零依赖原生 CoreGraphics/AppKit 脚本确定性生成 `macos/OmniBatteryApp/Assets.xcassets/AppIcon.appiconset` 全套 10 张标准 macOS 图标（`16x16`..`512x512@2x` `1024×1024`）及 `Contents.json`，并在 `macos/project.yml` 与 `macos/OmniBatteryApp/Info.plist` 接入 `AppIcon`。
2. **真 Universal (`arm64` + `x86_64`) 构建、双格式打包与预检门禁**：
   - 升级 `scripts/build-rust-universal.sh` 支持 `--require-universal` 强制双切片静态库校验；
   - 新增 `scripts/release.sh`（支持 `--unsigned`、`--skip-tests`、`--version`、`--notary-profile`、`--require-notarization`、`--check-config`、`--self-test`），按由内向外顺序（`.appex` -> `.app`）执行 Hardened Runtime 签名与 macOS 15 `amfid` 防护，并在 `dist/` 产出 `OmniBattery-<VERSION>-macos.zip`、`OmniBattery-<VERSION>-macos.dmg`（含 `/Applications` 软链接）及 `.sha256` 与 `release-metadata.json`；
   - 新增 `scripts/preflight-release.sh`（`--quick` 静态预检 + 全量产物审计）；
   - 升级 `scripts/install-local.sh` 以安装真 Universal、带新图标且符合 macOS 15 `amfid` 防护的 `~/Applications/OmniBattery.app`，并在 `.gitignore` 忽略 `dist/`。
3. **Homebrew Cask 更新器与 GitHub Actions CI / 双模 Release 流水线**：
   - 完善 `packaging/homebrew/omnibattery.rb`（`livecheck`、未公证阶段 `xattr -cr` `caveats` 与完整 `zap trash`），新增 `scripts/update-cask.sh`（含 `--self-test`）；
   - 新增 `.github/workflows/ci.yml`、`.github/workflows/release.yml`（含 `--unsigned` 防 `--clobber` 覆盖守卫、临时钥匙串 `always()` 回收与 `JingYao152/homebrew-tap` `repository_dispatch` 联动）与 `docs/signing-and-notarization.md`。
4. **P2 体验收口与 Swift 6 单测**：
   - `macos/Shared/AppGroupStore.swift` 的 `shouldReloadWidget` 增加 `old.hasKnownReading != dev.hasKnownReading` 条件；
   - `macos/OmniBatteryApp/Store/BatteryDashboardStore.swift` 的 `executeRefreshPass` 将 `rustBridge.readSnapshot()` 移至 `await` 异步采集任务完成之后。

## Non-goals
- 不在本变更中申请或提交任何 Apple Developer ID 私钥、`.p12`、`.p8` 或明文口令至仓库；
- 不在本变更中修改 `/Volumes/数据/10-projects/AuraCursor` 任何文件；
- 不改变既有 Rust C-FFI ABI（`crates/omnibattery-core/include/omnibattery_core.h`）与零 TCC、零外网遥测、100% 宽松 SPDX 架构红线。

## Impact
- **所属泳道 / 冻结契约治理**：独立发布工程泳道 `phase3-universal-release-pipeline`（`../OmniBattery-worktrees/phase3-universal-release-pipeline`）；修改冻结文件 `macos/Shared/AppGroupStore.swift` 与 `macos/project.yml` 前通过 GemBridge `collab_board` 申请路径租约并在合流后按单条 `lease_id` 精确释放。
- **兼容性与安全**：`--unsigned` 模式剥离无 Provisioning Profile 的受限 `com.apple.security.application-groups` entitlement，保证 macOS 15 本地双击与 `open` 零 `SIGKILL`；Developer ID 正式签名模式保持完整双目标 entitlements 与公证钉合能力。
