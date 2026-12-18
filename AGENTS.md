# rex-quota · L1 项目地图

- **定位**：余量 AI Quota Monitor —— 原生 macOS 菜单栏与桌面贴边竖条应用（SwiftUI + AppKit），实时展示 ChatGPT (Codex)、Antigravity、Claude、Grok Bot、DeepSeek 额度/余额，并配套纯 Node 跨平台 CLI（实验期）。
- **技术栈**：SwiftPM（`swift-tools-version: 6.0`，目标 `macOS 14+`，无 XCTest / 无第三方 Swift 依赖）+ Node.js 24（内建 `node --test`，可选 Bun 交叉编译 CLI）。
- **版本与身份真源**：`packaging/Info.plist`（应用名、Bundle ID、版本号与 build 号）与 `scripts/install.sh`（公网安装器版本 pin 与 SHA-256）。

## 源码与目录拓扑

| 路径 | 职责边界 | 核心入口 / 文件 |
|---|---|---|
| `Sources/QuotaCore/` | 纯业务逻辑层（无 UI/网络副作用）：数据模型、解析、格式化、停靠状态机、低额度触发锁存、余额消耗历史、本地用量 SQLite 与跨 CLI 增量解析、Burn Rate 与爆量归因、更新清单与子进程封装 | `Quota.swift`、`AntigravityQuota.swift`、`Parsing.swift`、`Docking.swift`、`BalanceHistory.swift`、`LocalUsageStore.swift`、`LocalLogAdapters.swift`、`BurnRateEngine.swift`、`UpdateManifest.swift`、`ChildCommand.swift`、`Formatting.swift`、`Links.swift` |
| `Sources/QuotaRuntime/` | 运行时读取与凭据层：Keychain 静默读写、各 Provider 网络/CLI 拉取、本机 CLI 日志只读定时扫描、AGY 环境与共享状态接入 | `Providers.swift`、`LocalUsageScanner.swift` |
| `Sources/RexQuota/` | macOS 桌面与菜单栏 App：状态存储、88 pt 毛玻璃贴边竖条、详情弹层、设置页、登录启动、应用内自更新、预览与 UI 验收入口 | `App.swift`（`@main`）、`Rail.swift`、`Docking.swift`、`Glass.swift`、`Settings.swift`、`UpdateController.swift`、`LoginItemManager.swift`、`Previews.swift`、`AgyUIAcceptance.swift`、`Resources/` |
| `Sources/QuotaNativeProbe/` | 独立原生探测可执行文件，绕开 GUI 直接验证 `QuotaRuntime` 抓取输出 | `Probe.swift` |
| `Tests/` | 双栈无框架依赖测试：`QuotaCoreTests/` 与 `QuotaRuntimeChecks/`（Swift 可执行校验目标）；`*.test.mjs`（Node 内建测试）；`fixtures/` 合成样本 | `QuotaCoreTests/QuotaTests.swift`、`QuotaCoreTests/LocalUsageTests.swift`、`QuotaRuntimeChecks/Checks.swift`、`providers.test.mjs`、`cli.test.mjs`、`installer.test.mjs` |
| `scripts/` | 本地/发布打包、签名公证、安装器、跨平台 CLI 与原生/同步验证脚本 | 构建发布：`build-app.sh`、`build-release.sh`、`build-icons.sh`、`bundle-installer.sh`、`signing-identity.sh`、`notarize.sh`、`install.sh`<br>跨平台 CLI：`quota-cli.mjs`、`quota-cli-lib.mjs`、`quota-portable.mjs`、`quota-usage-portable.mjs`、`build-cli.sh`<br>探测验收：`probe.mjs`、`providers.mjs`、`check-agy-usage.mjs`、`inspect-runtime.mjs`、`verify-native.mjs`、`verify-sync.mjs`、`verify-app-icon.swift` |
| `packaging/` | 应用包元数据与母版图标素材 | `Info.plist`、`AppIcon.png`、`icon-reference-04B2.png` |
| `docs/` | 阶段设计/验收记录（`STAGE-*.md`）与专题边界说明（`KEYCHAIN-SILENT-READ.md`、`NOTARIZATION.md`、`CROSS-PLATFORM-PLAN.md`、`TERMINAL-INSTALL.md`、`ASSETS.md`） | 按需查阅，不作为运行时依赖 |
| `.github/workflows/` | GitHub Actions 跨平台 CLI 测试、Windows 二进制构建与 macOS Swift 校验 | `cross-platform-cli.yml` |

> **构建与私有产物区（均在 `.gitignore` 中）**：`.build/`、`.build-universal/`、`artifacts/`、`dist/`、`evidence/`、`output/`、`docs/agy-recovery-20261114/`、`Tests/fixtures/agy/site-snapshot-20261114.json`。不提交、不作为源码依赖。

## 常用构建与验收命令

本机安装有 MacOSX27 SDK（缺少 SwiftUI 宏插件），本地 SwiftPM 构建须显式指定 `MacOSX26.5.sdk` 与 `native` backend：

```sh
# 1. Swift 构建与原生行为检查（无 XCTest）
swift build --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk --build-system native
.build/debug/QuotaCoreChecks
.build/debug/QuotaRuntimeChecks

# 2. Node 跨平台 CLI / Provider 测试（无外部副作用，CI 与沙箱可直跑）
node --test Tests/providers.test.mjs Tests/cli.test.mjs
# 安装器与 codesign 验签测试（仅 macOS 且需访问系统信任链，隔离沙箱会报 CSSMERR_TP_NOT_TRUSTED）
node --test Tests/installer.test.mjs

# 3. 本地打包与通用发布包（arm64 + x86_64，要求稳定签名身份）
zsh scripts/build-app.sh [--install] [--clean]
zsh scripts/build-release.sh --candidate <candidate-dir-name>

# 4. Faber 静态 HIG 棘轮审计（改 UI 后默认只审改动文件；全量体检加 --all）
./scripts/faber-audit.sh
./scripts/faber-audit.sh --all
```

## 关键边界

- **本地数据存储**：App 运行期缓存与非敏感偏好位于 `~/Library/Application Support/RexQuota`，开发/验收时使用 `--state-directory` 隔离；DeepSeek 密钥仅存登录钥匙串，不落明文。
- **跨平台边界**：macOS `.app` 强依赖 AppKit / Keychain / `NSVisualEffectView`，仅支持 macOS 14+；跨平台兼容层在 `scripts/quota-portable.mjs` 与 `scripts/quota-cli*.mjs` 中保持纯 Node 实现。
- **地图维护**：增删顶层目录、`Package.swift` target、`scripts/` 或 `Sources/` 核心入口时同步更新本文件；`CLAUDE.md` 保持指向 `AGENTS.md` 的软链，不另建副本。
