# v0.5.2 · ChatGPT 显示名与多额度池

日期：2026-10-28。版本：0.5.2 / build 15。范围：Codex 额度解析、菜单栏与详情、Node CLI、公开包、下载页与更新清单。

## 背景

用户询问「ChatGPT 有几个额度池」，并要求判断余量里的 `Codex` 是否应改名为 `ChatGPT`、像 Antigravity 一样在详情列出所有池。实测当前账户的 `account/rateLimits/read` 只返回 `rateLimitsByLimitId.codex` 一个桶，`primary` 为 10080 分钟周窗口，`secondary` 为 null；这是账户实际返回，不是 UI 漏读。

## 变更

- provider 显示名 `Codex` → `ChatGPT`，内部 id 保持 `codex`；缓存、relay、颜色与菜单栏标识不迁移。详情 note 改为 `Codex 额度 · <plan>`，避免误以为覆盖 ChatGPT 网页聊天额度。
- 多额度池按 `limitName ?? limitId` 标名；多桶时 label 形如 `GPT-5.3-Codex-Spark · 5 小时`，单桶保持 `本周` / `5 小时`，详情原有「其他额度池」列出所有非主窗口。
- `ProviderSnapshot` 新增可选 `primaryWindowID`：codex 主环固定取主桶（legacy `limitId` 或 `codex`）的 5h 优先窗口，模型专属桶不再抢占主数值；旧缓存无此字段仍可解码。
- Node CLI（`scripts/providers.mjs`、`scripts/quota-portable.mjs`）同步显示名与多桶 label；设置列表里 ChatGPT 使用 terminal 图标，避免与 Claude 同为 `C`。
- 版本 0.5.2 / build 15；`scripts/install.sh`、下载页、`latest.json` 与网站安装器同步。

## 验证

- 本机 live RPC：`rateLimitsByLimitId` 仅 `codex`；`primary` 10080 分钟、`secondary` null；planType `prolite`；credits 0；reset credits 0。
- `swift build --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk --build-system native` 通过；`QuotaCoreChecks` 14 组、`QuotaRuntimeChecks` 2 项通过。
- `node --test Tests/providers.test.mjs Tests/cli.test.mjs Tests/installer.test.mjs`：35 通过、1 跳过（需 `REXQUOTA_TEST_NETWORK=1` 的公网安装测试）。
- `scripts/build-release.sh`：arm64 原生与 Rosetta x86_64 的 `--verify-widget` 均通过；`lipo -info` 为 `x86_64 arm64`；`codesign --verify --deep --strict` 通过。
- 公开包：`AI-Quota-Monitor-v0.5.2-macos-universal.zip`，3,135,833 bytes，SHA-256 `f2f52d14afaaa48d0e0be8d8d8278625b7c6723b8ef8aaef83f72ef3c784f75f`。

## 线上读回

待部署后补充 `/tools/`、`latest.json`、zip 与安装器的读回结果。

## 边界

- 不读取 ChatGPT 网页聊天额度；`account/rateLimits/read` 只覆盖 Codex 额度。
- `limitId` 是 opaque、不保证稳定的后端标识，只用于显示，不硬编码模型映射。
- 当前账户仍只有 1 个周窗口，详情只会显示 1 行；多桶账户才有多行带桶名列表。
- App 内 `Contents/Resources/install.sh` 受内嵌循环限制，可能仍钉上一版；公开安装入口以网站 `/install-rexquota.sh` 为准。
