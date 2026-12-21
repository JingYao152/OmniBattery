# release-and-distribution Specification

## Purpose
定义 `OmniBattery` 的真 Universal (`arm64` + `x86_64`) 构建、双模代码签名与 Apple 公证（含 macOS 15 `amfid` 防护与 `--unsigned` 防 `--clobber` 守卫）、`.zip`/`.dmg` + `.sha256` 分发产物契约及 Homebrew Cask 自动化同步规范。

## ADDED Requirements

### Requirement: 真 Universal (`arm64` + `x86_64`) 胖二进制构建与双架构安全审计
发布构建链路 MUST 同时编译 `aarch64-apple-darwin` 与 `x86_64-apple-darwin` 目标并合并双架构 `libomnibattery_core.a`（`--require-universal` 在缺失任一目标时 MUST 非零退出）；`OmniBattery.app` 与 `OmniBatteryWidgetExtension.appex` 主二进制 MUST 同时包含 `arm64` 与 `x86_64` 切片，且双架构均保持 `0` 外网符号（`URLSession|CFNetwork|nw_connection`）与 `0` 第三方 `.dylib` 依赖。

#### Scenario: 严格 Universal 模式产出双架构静态库与双目标应用
- **WHEN** 执行 `./scripts/build-rust-universal.sh --require-universal` 并通过 `./scripts/release.sh --unsigned --skip-tests` 完成打包，再运行 `./scripts/preflight-release.sh`
- **THEN** `lipo -archs` 对 `libomnibattery_core.a`、`OmniBattery` 与 `OmniBatteryWidgetExtension` 均报告同时包含 `x86_64` 与 `arm64`，且双架构外网符号数与第三方 `.dylib` 数均为 `0`

### Requirement: 双模由内向外签名、macOS 15 `amfid` 防护与公证流水线
`scripts/release.sh` MUST 先签 `OmniBatteryWidgetExtension.appex` 再签 `OmniBattery.app` 并启用 `--options runtime`：`--unsigned`（ad-hoc `--sign -`）模式 MUST NOT 注入无 Provisioning Profile 的受限 `com.apple.security.application-groups` entitlement 以防 macOS 15 `amfid` `SIGKILL`；Developer ID 模式 MUST 使用证书、`--timestamp` 与正式 entitlements，并在配置公证凭据时执行 `notarytool` 与 `stapler`。

#### Scenario: 无证书 `--unsigned` 模式通过严格签名校验并启用 Hardened Runtime
- **WHEN** 在未配置 Developer ID 证书的环境执行 `./scripts/release.sh --unsigned --skip-tests`
- **THEN** `codesign --verify --deep --strict dist/OmniBattery.app` 退出码为 `0`，`codesign -dvv` 含 `runtime` 标志，且未注入受限 `com.apple.security.application-groups` entitlement

#### Scenario: 凭据路由自检覆盖所有签名与公证分支且零密钥回显
- **WHEN** 执行 `./scripts/release.sh --check-config --self-test`
- **THEN** 所有正反向凭据路由测试用例全部通过，且输出中不包含任何测试口令或 Base64 私钥明文

### Requirement: `.zip`/`.dmg` 双格式产物与 `--unsigned` 防 `--clobber` 覆盖守卫
每次发布 MUST 在 `.gitignore` 忽略的 `dist/` 内产出 `OmniBattery-<VERSION>-macos.zip`、`OmniBattery-<VERSION>-macos.dmg`（含 `OmniBattery.app` 与 `/Applications` 软链）及对应 `.sha256`；`.github/workflows/release.yml` 在 `--unsigned` 模式上传前 MUST 检查远端 Release 是否已存在同名 `.zip` 或 `.dmg`，若已存在则 MUST 拒绝 `--clobber` 并报错退出，且临时钥匙串 MUST 在 `always()` 步骤清理还原。

#### Scenario: 双格式发布包与 SHA-256 校验文件完整一致
- **WHEN** 执行 `./scripts/release.sh --unsigned --skip-tests` 后运行 `./scripts/preflight-release.sh`
- **THEN** `dist/OmniBattery-<VERSION>-macos.zip`、`dist/OmniBattery-<VERSION>-macos.dmg` 及其 `.sha256` 均存在且 `shasum -a 256 -c` 校验通过，`.dmg` 包含 `OmniBattery.app` 与 `/Applications` 软链接

#### Scenario: `--unsigned` 模式遇到远端 Release 已存在同名资产时拒绝覆盖
- **WHEN** GitHub Actions `release.yml` 以 `signing_mode == "unsigned"` 发布至已包含同名 `.zip` 或 `.dmg` 资产的目标 Release
- **THEN** 流水线拒绝执行 `gh release upload --clobber` 并输出保护原因后以非零状态退出

### Requirement: 四处版本号一致性校验与 Homebrew Cask 自动化同步
`scripts/preflight-release.sh` MUST 校验根 `Cargo.toml`、`macos/project.yml`、`Info.plist` 与 `packaging/homebrew/omnibattery.rb` 四处版本号一致；Cask MUST 包含 `livecheck`（`strategy :github_latest`）、未公证 `xattr -cr` `caveats` 与完整 `zap trash`；`scripts/update-cask.sh` MUST 支持确定性回写及 `--self-test`，且 `release.yml` 在配置 `HOMEBREW_TAP_TOKEN` 与 `sync_homebrew_tap=true` 时 MUST 向 `JingYao152/homebrew-tap` 派发 `omnibattery-release` 事件。

#### Scenario: `update-cask.sh --self-test` 离线验证版本号与 SHA-256 确定性更新
- **WHEN** 执行 `./scripts/update-cask.sh --self-test`
- **THEN** 脚本在临时副本上完成版本号与 64 位 SHA-256 确定性替换并通过 `ruby -c` 语法校验，同时拒绝非法 SHA-256 格式且不修改仓库工作树文件
