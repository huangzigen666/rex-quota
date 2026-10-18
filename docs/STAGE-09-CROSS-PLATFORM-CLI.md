# v0.5-dev · 跨平台 CLI（phase 1 第一片）

日期：2026-10-18。分支：`feature/cross-platform-cli`。目标：先让 Windows 有可运行的只读数据层，再谈托盘 UI。

## 本期交付

- `scripts/quota-cli.mjs`（入口）+ `scripts/quota-cli-lib.mjs`（可测试逻辑）+ `scripts/quota-portable.mjs`（跨平台读取器）。
- 命令：
  - `quota read [--all | --provider <id> ...] [--json]`
  - `quota doctor [--json]`
  - `quota version` / `quota help`
- JSON schema 与 macOS App 的 `QuotaSnapshot` 同构：`{ generatedAt, providers: [{ id, name, status, source, observedAt?, note, windows[], balance?, currency? }] }`，`windows` 字段与 App 一致，便于后续托盘直接消费。
- 跨平台读取器（纯 Node API，无 `/bin/sh`、无 `/usr/bin/security`、无 Apple 框架）：
  - Codex：本机 `codex app-server` JSON-RPC（复用现有适配器；Windows 需 `codex.exe`）。
  - Antigravity：本机 `agy --print /usage` 只读命令 + 原生 JSON 解析（新增 `parseAgyUsage`，支持 Gemini 4 Argon 独立桶、跳过 disabled 桶）。
  - DeepSeek：`DEEPSEEK_API_KEY` / `REXQUOTA_DEEPSEEK_API_KEY` → 官方余额 API。
  - Claude：`CLAUDE_CODE_CREDENTIALS_JSON` / `CLAUDE_CODE_CREDENTIALS_FILE` / 默认 `~/.claude/.credentials.json`；不做 macOS Keychain 读取。
  - Grok：`UNSUPPORTED`，不伪造数据。
- 凭据只从环境变量或用户指定文件读取；JSON/日志不回显密钥；子进程 stderr 不输出。
- 独立二进制：`scripts/build-cli.sh` 使用 Bun cross-compile 产出 macOS arm64/x64、Linux x64、Windows x64 可执行文件；入口不需要目标机安装 Node。`dist/` 不进入 Git。
- CI：`.github/workflows/cross-platform-cli.yml`
  - `ubuntu/macos/windows` 矩阵跑 Node 测试 + `quota doctor` + `quota read --all --json`；
  - `windows-latest` 用 Bun 编译 `quota-windows-x64.exe` 并实际执行 `version` / `doctor` / `read`；
  - `macos-14` 跑现有 Swift App 检查，确保 CLI 改动没有影响 App。

## CI 与 Windows 实机（runner）验证

- GitHub Actions `cross-platform-cli` run `39107123687` 全绿：
  - `portable (ubuntu-latest)` / `(macos-latest)` / `(windows-latest)`：Node 测试 + `doctor` + `read --all --json` 全部通过；
  - `windows compiled CLI`：在 `windows-latest` 用 Bun 编译 `quota-windows-x64.exe`，实际执行 `version` → `quota 0.1.0 (win32/x64) · bun 1.3.14`、`doctor --json` → `win32/x64`、`read --all --json` → 5 个 provider：claude `NEEDS_AUTH`、codex/agy/grok `UNSUPPORTED`、deepseek `BLOCKED_INPUT`；
  - `macOS app checks`（macos-15）：`swift build`、`QuotaCoreChecks`、`QuotaRuntimeChecks` 通过。
- 预览下载：[cli-v0.1.0-phase1](https://github.com/huangzigen666/rex-quota/releases/tag/cli-v0.1.0-phase1)（Windows x64 exe、macOS arm64、SHA256SUMS）。
- PR：#2（已 ready for review，未合并）。

## 本机验证（macOS）

- `node --test Tests/providers.test.mjs Tests/cli.test.mjs`：17 项通过（新增 CLI 参数、Agy 三分组解析、错误与秘密不回显等）。
- 真实读取：`quota read --all` 得到 Codex `LIVE`（周额度）、Antigravity `LIVE`（4 个窗口，含 Gemini 4 Argon）、Claude `NEEDS_AUTH`（本机凭据已过期）、DeepSeek `BLOCKED_INPUT`（未设环境变量）、Grok `UNSUPPORTED`；退出码 0。
- 编译产物：`quota-bun-darwin-arm64` 实跑 `version/doctor/read` 正常；`quota-bun-windows-x64.exe` 为 `PE32+ executable (console) x86-64`（本轮只能验证格式，运行由 Windows CI 完成）；另产出 darwin-x64 / linux-x64。

## 边界与下一步

- Windows 数据能力：DeepSeek 可独立工作；Codex/Antigravity 依赖各自 CLI 的 Windows 发行版与登录（尚未实测）；Claude 需用户提供凭据文件；Grok 仍不支持。CLI 会明确标 `UNSUPPORTED`/`NEEDS_AUTH`，不伪造。
- 凭据存储首版只支持环境变量/文件；Windows Credential Manager 与 macOS Keychain 的记忆化读取在 phase 1.1。
- Bun 独立包体积约 63–98 MB（Bun runtime 内置），作为早期验证可接受；正式分发前再评估 SEA/更小 runtime 与签名。
- 尚未做 Windows 托盘 UI（phase 2）；先等 CI 与真实 Windows 数据可用性反馈。
- 未合并到 `main`；以 PR 形式等待用户确认与 CI 结果。
