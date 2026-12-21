# 技术设计：`phase3-universal-release-pipeline`

## 1. 架构概览与并发/隔离边界
本变更围绕 **离线确定性图标生成 → 真 Universal 双切片构建 → 双模安全签名与双格式打包 → 自动化预检与 CI/Release 流水线 → Widget/冷启动 P2 收口** 五大环节展开，同时严格维持 `OmniBattery` 核心红线：
- **零 TCC 与零外网遥测**：主二进制双架构（`arm64` / `x86_64`）均保持 `URLSession|CFNetwork|nw_connection` 符号数为 `0`、第三方 `.dylib` 依赖为 `0`；
- **Swift 6 严格并发隔离**：`BatteryDashboardStore` 保持 `@MainActor` 隔离，`AppGroupStore` 保持纯无状态值类型函数（`Sendable` 安全），`executeRefreshPass` 仅调整现有 `async let` 汇聚顺序，不引入额外锁或跨 actor 数据竞争；
- **失败降级策略**：未配置 Developer ID Secrets 时 CI/Release 自动平滑降级至 `--unsigned` Hardened Runtime 模式；公证失败时输出诊断日志并立即非零退出；`--unsigned` 模式遇到远端 Release 同名 `.zip`/`.dmg` 资产时拒绝 `--clobber` 并报错退出，防止覆盖已签名/公证的发布包。

## 2. Apple HIG 原生 Squircle 图标生成（`scripts/generate-app-icon.swift`）
- **纯原生零依赖渲染**：仅导入 `CoreGraphics`、`Foundation`、`ImageIO`、`UniformTypeIdentifiers`（与 AppKit 生态兼容，无第三方包与网络调用），基于 `1024×1024` 逻辑画布绘制连续曲率超椭圆（$n = 4.8$，`824×824` 居中安全区）：
  1. 深空毛玻璃暗色渐变底板 + 顶部液态玻璃高光弧面 + 精密高光内描边；
  2. Apple 翡绿渐变发光电量圆环（`#34C759` / `#30D158` / `#5CE1E6` 语义光谱，带微弱环境光晕与柔和底轨）；
  3. 中心几何闪电与双侧无线电波徽标，并按光学尺寸分级（`micro` 16pt / `small` 32pt / `standard` 128pt+）调整线宽与细节密度，确保 Dock 与 Finder 小尺寸下清晰锐利；
- **确定性输出**：显式关闭 PNG 交错并剔除可变时间戳，使用 `.prettyPrinted` + `.sortedKeys` 生成 `Assets.xcassets/Contents.json` 与 `AppIcon.appiconset/Contents.json`，共输出 10 张标准 macOS 图标 PNG（`16x16`..`512x512@2x`）。
- **XcodeGen 与 Info.plist 接线**：在 `macos/project.yml` 的 `OmniBattery` 目标中设置 `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`（`OmniBatteryApp/Assets.xcassets` 自动随 `OmniBatteryApp` 源码目录编入资源），并在 `macos/OmniBatteryApp/Info.plist` 显式声明 `CFBundleIconFile`（`AppIcon`）与 `CFBundleIconName`（`AppIcon`），编译后自动产出 `OmniBattery.app/Contents/Resources/AppIcon.icns`。

## 3. 真 Universal (`arm64` + `x86_64`) 构建与双模打包

### 3.1 `scripts/build-rust-universal.sh`
- 支持 `--require-universal` 参数：
  - 当开启 `--require-universal` 时，必须检测到 `aarch64-apple-darwin` 与 `x86_64-apple-darwin` 均已安装，分别以 `--release --target` 编译并通过 `lipo -create` 合并为 `macos/build/rust-universal/libomnibattery_core.a`，再用 `lipo -archs` 校验同时存在 `arm64` 与 `x86_64`；任一缺失即非零退出。
  - 未开启该标志时保持本地开发向后兼容：若双目标均已安装则自动构建双架构胖库，否则退回宿主架构。

### 3.2 `scripts/release.sh`
- **命令行参数**：支持 `--unsigned`、`--skip-tests`、`--version <X.Y.Z>`、`--notary-profile <profile>`、`--require-notarization`、`--check-config`、`--self-test`、`-h/--help`。
- **双架构编译**：先执行 `./scripts/build-rust-universal.sh --require-universal` 与 `xcodegen generate`，随后调用 `xcodebuild -configuration Release ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO`（当指定 `--version` 时透传 `MARKETING_VERSION=<ver>`）产出同时包含 `OmniBattery.app` 与嵌入式 `OmniBatteryWidgetExtension.appex` 的真 Universal Bundle。
- **由内向外签名与 macOS 15 `amfid` 防护**：
  - 严格先签 `OmniBattery.app/Contents/PlugIns/OmniBatteryWidgetExtension.appex`，再签外层 `OmniBattery.app`，两者均启用 `--options runtime`（Hardened Runtime）。
  - **`--unsigned` 模式（`codesign --force --sign - --timestamp=none --options runtime`）**：严禁注入无 Provisioning Profile 的受限 `com.apple.security.application-groups` entitlement（`.appex` 仅保留最小合法沙盒 entitlement `com.apple.security.app-sandbox=true`，`.app` 不附带受限 entitlements），避免 macOS 15 `amfid` 触发 `SIGKILL`；运行期 `AppGroupStore.containerURL()` 自动优雅回退至 `~/Library/Application Support/OmniBattery`。
  - **Developer ID 正式签名模式**：使用 `DEVELOPER_ID_APP` 证书、`--timestamp`、`--options runtime` 与仓库内正式 `OmniBatteryWidget.entitlements` / `OmniBatteryApp.entitlements` 完成由内向外签名；当配置了公证凭据（优先级：App Store Connect API Key > `--notary-profile`/`NOTARY_PROFILE` > Apple ID）时，分别提交并等待 `xcrun notarytool submit --wait`，公证通过后对 `.app` 与 `.dmg` 执行 `xcrun stapler staple` + `xcrun stapler validate` 并重新封包 `.zip`。
- **双格式分发产物（`dist/`，加入 `.gitignore`）**：
  - `dist/OmniBattery-<VERSION>-macos.zip`（`ditto -c -k --sequesterRsrc --keepParent`）与 `dist/OmniBattery-<VERSION>-macos.zip.sha256`；
  - `dist/OmniBattery-<VERSION>-macos.dmg`（暂存目录包含 `OmniBattery.app` 与 `/Applications` 软链接，`hdiutil create -volname "OmniBattery" -srcfolder ... -ov -format UDZO`）与 `dist/OmniBattery-<VERSION>-macos.dmg.sha256`；
  - `dist/release-metadata.json`（记录 `version`、`tag`、`zip_name`、`zip_path`、`zip_sha256`、`dmg_name`、`dmg_path`、`dmg_sha256`、`signing_mode`、`notarized`）。

### 3.3 `scripts/preflight-release.sh` 与 `scripts/install-local.sh`
- **`scripts/preflight-release.sh`**：
  - `--quick` 模式：校验四处版本号一致（根 `Cargo.toml`、`macos/project.yml`、`macos/OmniBatteryApp/Info.plist` 占位符、`packaging/homebrew/omnibattery.rb`）、工作流 YAML 语法、Cask Ruby 语法、`scripts/release.sh --check-config --self-test`、`scripts/update-cask.sh --self-test`、`docs/signing-and-notarization.md` 存在及静态零 TCC/零外网红线；
  - 全量产物审计模式（默认）：除 `--quick` 全部检查外，审计 `dist/OmniBattery.app`、`libomnibattery_core.a` 与嵌套 `.appex` 双架构 `arm64` + `x86_64` 切片、`codesign --verify --deep --strict`、Hardened Runtime `runtime` 标志、`AppIcon.icns` 存在与 `plutil` 校验、`nm -u -arch arm64` 与 `nm -u -arch x86_64` 双架构零外网符号、`otool -L` 双架构零第三方 `.dylib`、以及 `.zip.sha256` 与 `.dmg.sha256` 校验。
- **`scripts/install-local.sh`**：调用 `./scripts/build-rust-universal.sh --require-universal` 与双架构 `ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO` 编译，并采用与 `--unsigned` 一致的由内向外无受限 AppGroup entitlement Hardened Runtime 签名安装至 `~/Applications/OmniBattery.app`，避免 macOS 15 `amfid` `SIGKILL`。

## 4. Homebrew Cask 更新器与 GitHub Actions 双模流水线
- **`packaging/homebrew/omnibattery.rb` & `scripts/update-cask.sh`**：
  - Cask 补齐 `livecheck`（`url :url` + `strategy :github_latest`）、`uninstall quit: "com.jingyao.omnibattery"`、完整 `zap trash` 与未公证阶段 `xattr -cr` `caveats`；
  - `scripts/update-cask.sh` 支持 `--version <ver> --sha256 <hex> [--cask <path>] [--signed]` 确定性更新并校验 Ruby 语法，支持 `--self-test` 在临时目录验证更新、幂等性与非法参数拒绝，零污染工作树。
- **`.github/workflows/ci.yml`（`macos-15`）**：
  - 在 `push`/`pull_request` (`main`) 与 `workflow_dispatch` 上安装 Rust stable + `aarch64-apple-darwin` + `x86_64-apple-darwin`、`xcodegen`、`@fission-ai/openspec`，依次执行 `./scripts/verify-all.sh`、`./scripts/release.sh --unsigned --skip-tests`、`./scripts/preflight-release.sh`、`./scripts/update-cask.sh --self-test`。
- **`.github/workflows/release.yml`（`macos-15`）**：
  - 支持 `v*` tag 与 `workflow_dispatch`（`publish_release`、`target_tag`、`require_notarization`、`sync_homebrew_tap`）；
  - 自动检测 `APPLE_DEVELOPER_ID_P12_BASE64` / `APPLE_DEVELOPER_ID_P12_PASSWORD` / `APPLE_TEAM_ID` Secrets，全缺省时自动降级 `--unsigned`，半缺省时快速报错；临时钥匙串与解码文件在 `if: always()` 步骤强制还原与销毁；
  - **反 `--clobber` 安全守卫**：在 `--unsigned` 模式下发布资产前，检查目标 GitHub Release 是否已存在同名 `.zip` 或 `.dmg`，若存在则拒绝 `--clobber` 并以非零退出码报错退出；
  - 配置 `HOMEBREW_TAP_TOKEN` 且 `sync_homebrew_tap=true` 时，向 `JingYao152/homebrew-tap` 发送 `repository_dispatch`（`event_type: omnibattery-release`，payload 含 `version`、`sha256`、`unsigned`）。

## 5. P2 体验收口与 Swift 6 测试验证
- **`AppGroupStore.shouldReloadWidget`**：在逐设备对比中新增 `old.hasKnownReading != dev.hasKnownReading` 条件，确保浅休眠占位卡（`hasKnownReading == false`, `capacityPct == 0`）在首次唤醒获得真实读数（甚至真实读数为 `0%`/`1%` 时）能立即唤醒 `chronod` 刷新桌面小组件。
- **`BatteryDashboardStore.executeRefreshPass`**：保持 `rustBridge.triggerRefresh(includeIDevice: userInitiated)` 提前触发后台采集，将 `let rustDevices = rustBridge.readSnapshot()?.devices ?? []` 移至 `macDevicesTask`/`btDevicesTask`/`bleDevicesTask`/`headsetDevicesTask` 全部 `await` 完成之后，使冷启动首轮刷新直接吸收 `hid-poller` 已完成的首帧结果，并提供可注入读取闭包/顺序辅助测试验证冷启动首帧吸收行为。
