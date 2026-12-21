# 任务清单：`phase3-universal-release-pipeline`

## 1. 隔离环境、租约治理与 OpenSpec 立项
- [x] 读取 GemBridge `collab_board` 交接单（`seq=122`）、`AGENTS.md`、`OWNERS.md` 与只读参考 `AuraCursor` 流水线脚本。
- [x] 派生独立 Worktree `../OmniBattery-worktrees/phase3-universal-release-pipeline`（`antigravity/feat/phase3-universal-release-pipeline`）并申请冻结文件租约（`macos/Shared/AppGroupStore.swift`、`macos/project.yml`）。
- [x] 本机安装 `x86_64-apple-darwin` Rust 交叉编译目标。
- [x] 完成 `openspec/changes/phase3-universal-release-pipeline/` 全部规格文件并通过 `openspec validate phase3-universal-release-pipeline --strict`。

## 2. Apple HIG Squircle 图标生成与接线
- [x] 编写原生确定性渲染脚本 `scripts/generate-app-icon.swift` 并生成 `macos/OmniBatteryApp/Assets.xcassets/AppIcon.appiconset` 全套 10 张标准 PNG 与 `Contents.json`。
- [x] 更新 `macos/project.yml`（`ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`）与 `macos/OmniBatteryApp/Info.plist`（图标键），验证编译产物自动生成 `AppIcon.icns` 且 `plutil` 校验合法。

## 3. 真 Universal 构建、双格式打包与预检门禁
- [x] 升级 `scripts/build-rust-universal.sh` 支持 `--require-universal` 强制双切片静态库构建、`MACOSX_DEPLOYMENT_TARGET=14.0` 与 `lipo` 校验。
- [x] 更新 `.gitignore` 忽略 `dist/`；新增 `scripts/release.sh`（支持 `--unsigned`、`--skip-tests`、`--version`、`--notary-profile`、`--require-notarization`、`--check-config`、`--self-test`、由内向外 Hardened Runtime 签名、macOS 15 `amfid` 防护、`.zip`/`.dmg` + `.sha256` 产物）。
- [x] 新增 `scripts/preflight-release.sh`（`--quick` 静态预检与全量双架构/签名/图标/零外网符号/SHA-256 产物审计）。
- [x] 升级 `scripts/install-local.sh` 以构建并安装真 Universal、带新图标且兼容 macOS 15 `amfid` 的 `~/Applications/OmniBattery.app`。

## 4. Homebrew Cask 更新器与 GitHub Actions 流水线
- [x] 完善 `packaging/homebrew/omnibattery.rb`（`livecheck`、未公证 `xattr -cr` `caveats`、完整 `zap trash`）并新增 `scripts/update-cask.sh`（含 `--self-test`）。
- [x] 新增 `.github/workflows/ci.yml`、`.github/workflows/release.yml`（含 `--unsigned` 防 `--clobber` 守卫、临时钥匙串 `always()` 清理与 `JingYao152/homebrew-tap` 联动）与 `docs/signing-and-notarization.md`。

## 5. P2 体验细节收口与 Swift 6 单测
- [x] 更新 `macos/Shared/AppGroupStore.swift`：`shouldReloadWidget` 增加 `old.hasKnownReading != dev.hasKnownReading`。
- [x] 更新 `macos/OmniBatteryApp/Store/BatteryDashboardStore.swift`：在 `executeRefreshPass` 中将 `rustBridge.readSnapshot()` 移至 `await` 异步采集任务完成之后。
- [x] 补充并运行针对 `shouldReloadWidget` `hasKnownReading` 唤醒重载与冷启动首帧吸收顺序的 Swift 6 单元测试（`macos/Tests/OmniBatteryBehaviorTests.swift`）。

## 6. 门禁验收、独立评审、合流归档与实机闭环
- [x] 在 Worktree 内跑通 `./scripts/verify-all.sh`（6/6 EXIT 0）、`./scripts/release.sh --unsigned --skip-tests`、`./scripts/preflight-release.sh`、`./scripts/update-cask.sh --self-test` 与 `openspec validate --all --strict`。
- [ ] 启动独立只读审查子代理审查 `git diff main...HEAD`，确认 `0 P0/P1` 且 `dist/` 未污染 Git 跟踪。
- [ ] 合入 `main`（`--no-ff`），运行 `openspec archive -y phase3-universal-release-pipeline` 并提交归档 commit，清理 Worktree/分支，按单条 `lease_id` 释放全部租约，在 `main` 复跑 `./scripts/verify-all.sh`。
- [ ] 执行 `./scripts/install-local.sh` 重装 `~/Applications/OmniBattery.app`，验证 `lipo -archs`、`codesign -dvv`、`pgrep -fl OmniBattery` 与 `snapshot.v1.json` 刷新 `0x3554:0xF503`，回帖 GemBridge `collab_board(kind="done")`。
