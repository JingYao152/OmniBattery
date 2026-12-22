# Spec Delta

## ADDED Requirements

### Requirement: 无证书沙盒小组件只读容器穿透与免 `cfprefsd` 语言文件镜像
本地与 `--unsigned` 发布构建脚本 MUST 为沙盒 `OmniBatteryWidgetExtension.appex` 注入非受限的 `com.apple.security.temporary-exception.files.home-relative-path.read-only`（只读放行共享容器与 Application Support 目录），同时 MUST 继续禁止注入受限的 `com.apple.security.application-groups` 以确保 macOS 15 `amfid` 零 `SIGKILL`；`OmniL10nStore` SHALL 在共享容器内原子镜像并回退读取 `ui-language.v1.json`。

#### Scenario: 无证书 Hardened Runtime 构建下沙盒小组件具备共享快照只读权限且零受限 App Group 泄漏
- **WHEN** 执行 `./scripts/release.sh --unsigned --skip-tests` 或 `./scripts/install-local.sh` 对 `OmniBatteryWidgetExtension.appex` 完成由内向外签名
- **THEN** `codesign -d --entitlements :-` 显示 `.appex` 包含 `com.apple.security.app-sandbox` 与 `com.apple.security.temporary-exception.files.home-relative-path.read-only`（含 `/Library/Group Containers/group.com.jingyao.omnibattery/`），不包含 `com.apple.security.application-groups`，且 `codesign --verify --deep --strict` 通过

#### Scenario: `OmniL10nStore` 通过共享容器 JSON 镜像在无 App Group `UserDefaults` 时恢复界面语言
- **WHEN** `OmniL10nStore.saveLanguage(.en, reloadWidgets: false)` 执行后，在无法访问 `UserDefaults(suiteName:)` 的沙盒上下文中读取 `ui-language.v1.json`
- **THEN** `AppGroupStore.containerURL()/ui-language.v1.json` 存在且 `OmniL10nStore.loadLanguage()` 解析返回 `.en`
