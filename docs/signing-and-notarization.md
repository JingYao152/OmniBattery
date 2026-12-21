# OmniBattery Developer ID 签名、Apple 公证与 Homebrew Tap 联动指南

本文档说明如何为 **OmniBattery**（真 Universal `arm64` + `x86_64` 双目标 Bundle：`OmniBattery.app` + 嵌套 `OmniBatteryWidgetExtension.appex`）配置本地 Developer ID 签名/公证以及 GitHub Actions Secrets。

未配置证书或 Secrets 时，本地 `scripts/release.sh --unsigned` 与 `.github/workflows/release.yml` 会自动平滑降级至 `--unsigned` Hardened Runtime 模式，并在 macOS 15 上主动剥离无 Provisioning Profile 的受限 `com.apple.security.application-groups` entitlement，确保双击或 `open` 启动零 `amfid` `SIGKILL`。

---

## 1. 本地公证配置与发布（维护者推荐）

### 1.1 准备 Developer ID Application 证书
1. 在 [Apple Developer Certificates](https://developer.apple.com/account/resources/certificates/list) 创建并下载 **Developer ID Application** 证书，导入本机 `login` 钥匙串（确认存在对应私钥）。
2. 查看本机可用签名身份全名：
   ```bash
   security find-identity -v -p codesigning
   ```

### 1.2 将公证凭据安全存入 macOS 钥匙串 Profile（推荐 API Key）
使用 `xcrun notarytool store-credentials` 创建本地钥匙串 Profile，**严禁在本地终端将明文密码写入环境变量或提交 `.p12`/`.p8` 到 Git 仓库**：

```bash
# 方式 A：使用 App Store Connect API Key（推荐）
xcrun notarytool store-credentials "omnibattery-notary" \
  --key ~/AuthKey_<KEY_ID>.p8 \
  --key-id "<KEY_ID>" \
  --issuer "<ISSUER_UUID>"

# 方式 B：使用 Apple ID + App-Specific Password（交互式提示输入密码，不落 Shell 历史）
xcrun notarytool store-credentials "omnibattery-notary" \
  --apple-id "<APPLE_ID_EMAIL>" \
  --team-id "<10_CHAR_TEAM_ID>"
```

### 1.3 本地一键真 Universal 签名、公证、钉合与预检
```bash
DEVELOPER_ID_APP="Developer ID Application: Your Name (<TEAM_ID>)" \
APPLE_TEAM_ID="<TEAM_ID>" \
./scripts/release.sh --notary-profile "omnibattery-notary" --require-notarization

# 执行全量双架构/签名/Hardened Runtime/AppIcon/零外网符号/SHA-256 产物审计
./scripts/preflight-release.sh
```

本地脚本会按由内向外顺序依次签名 `OmniBatteryWidgetExtension.appex` 与 `OmniBattery.app`（携带 `--timestamp --options runtime` 与对应 entitlements），对 `.zip` 与 `.dmg` 分别提交 Apple 公证并完成 `xcrun stapler staple`，最终在 `dist/` 产出：
- `dist/OmniBattery-<VERSION>-macos.zip` + `.zip.sha256`
- `dist/OmniBattery-<VERSION>-macos.dmg` + `.dmg.sha256`
- `dist/release-metadata.json`

---

## 2. GitHub Actions Secrets 配置清单

在仓库 **Settings → Secrets and variables → Actions** 中为 [`.github/workflows/release.yml`](../.github/workflows/release.yml) 配置以下 Secrets：

| Secret 名称 | 用途 | 说明 |
| :--- | :--- | :--- |
| `APPLE_DEVELOPER_ID_P12_BASE64` | Developer ID 签名 | 导出的 `.p12` 证书+私钥单行 Base64（`base64 -i DevID.p12 \| tr -d '\n'`） |
| `APPLE_DEVELOPER_ID_P12_PASSWORD` | Developer ID 签名 | `.p12` 文件导出密码 |
| `APPLE_TEAM_ID` | Developer ID 签名 | 10 位 Apple Developer Team ID |
| `DEVELOPER_ID_APP` | 可选 | 显式指定签名身份全名；留空时自动从临时钥匙串解析首个 `Developer ID Application:` 身份 |
| `APPLE_API_KEY_ID` | Apple 公证（CI 首选） | App Store Connect API Key ID |
| `APPLE_API_ISSUER_ID` | Apple 公证（CI 首选） | App Store Connect Issuer UUID |
| `APPLE_API_KEY_P8_BASE64` | Apple 公证（CI 首选） | `AuthKey_<KEY_ID>.p8` 单行 Base64（运行时以 `0600` 解码至临时目录并在退出时销毁） |
| `APPLE_ID` | 公证兜底（仅隔离 CI） | Apple ID 邮箱（仅在未配置 API Key 时生效） |
| `APPLE_APP_SPECIFIC_PASSWORD` | 公证兜底（仅隔离 CI） | Apple ID 专用密码（仅限隔离 CI） |
| `HOMEBREW_TAP_TOKEN` | Homebrew Tap 联动 | 仅对 `JingYao152/homebrew-tap` 授予 `Contents: Read and write` 的 Fine-grained PAT |

---

## 3. 安全守卫与故障防线

1. **临时钥匙串隔离与 `always()` 回收**：`release.yml` 在 `$RUNNER_TEMP` 中创建随机强口令临时钥匙串并在所有步骤结束后（`if: always()`）恢复用户默认钥匙串列表、删除临时钥匙串及所有临时 `.p12`/`.p8` 文件。
2. **`--unsigned` 防 `--clobber` 覆盖守卫**：在无证书 `--unsigned` 模式下上传至既有 GitHub Release 前，流水线会通过 `gh release view` 检查目标 Release 是否已存在同名 `.zip` 或 `.dmg` 资产；一旦发现已存在，**立即拒绝 `--clobber` 并以非零退出码终止**，防止未签名重跑覆盖维护者已签名/公证的发布包。
3. **macOS 15 `amfid` 防护**：在 `--unsigned`（ad-hoc `--sign -`）模式下，`OmniBattery.app` 与 `OmniBatteryWidgetExtension.appex` 均不附加受限 `com.apple.security.application-groups` entitlement，保证在 macOS 15 上可零崩溃直接运行，并由 `AppGroupStore.containerURL()` 自动回退至可写容器目录。

---

## 4. Homebrew Cask 同步与正式公证切换

- 当 `HOMEBREW_TAP_TOKEN` 已配置且 `sync_homebrew_tap=true` 时，`release.yml` 会在发布成功后向 `JingYao152/homebrew-tap` 发送 `repository_dispatch`：
  - `event_type`: `omnibattery-release`
  - `client_payload`: `{"version": "<VERSION>", "sha256": "<ZIP_SHA256>", "unsigned": true|false}`
- 本机或 Tap 仓库均可直接调用 [`scripts/update-cask.sh`](../scripts/update-cask.sh) 确定性更新 Cask：
  ```bash
  # 未公证阶段（保留 xattr -cr caveats）
  ./scripts/update-cask.sh --version 0.1.0 --sha256 <64-hex-zip-sha256>

  # 正式公证阶段（同步移除未公证 caveats）
  ./scripts/update-cask.sh --version 0.2.0 --sha256 <64-hex-zip-sha256> --signed
  ```
