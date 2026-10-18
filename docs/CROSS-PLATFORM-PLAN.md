# 跨平台版本计划：CLI 兼容层 + Windows 托盘

状态：**phase 1 第一片已实现，PR 审核/CI 中**（2026-10-18）。当前 v0.4.x App 只支持 macOS 14+；Windows 无法运行，原因是原生 AppKit/SwiftUI、钥匙串与菜单栏依赖，而不是打包问题。

已落地（分支 `feature/cross-platform-cli`，PR #2）：
- `scripts/quota-cli.mjs` + `quota-cli-lib.mjs` + `quota-portable.mjs`：`quota read/doctor`，JSON 与 App 快照同构；
- 纯 Node 读取器（无 `/bin/sh`、无 macOS `security`）：Codex app-server、Antigravity `/usage`、DeepSeek API、Claude env/文件凭据；Grok 仍 `UNSUPPORTED`；
- `scripts/build-cli.sh`：Bun cross-compile 出 macOS arm64/x64、Linux x64、Windows x64 独立可执行文件；
- CI：ubuntu/macos/windows 矩阵测试 + `windows-latest` 编译并执行 Windows exe；
- 记录：`docs/STAGE-09-CROSS-PLATFORM-CLI.md`。

## 目标

让 Windows 用户也能读取并看到同样的额度与余额，分两个阶段交付，避免直接移植 `.app`：

1. **阶段一：CLI 兼容层（跨平台、先跑通数据）**
2. **阶段二：Windows 托盘 UI（体验层）**

## 阶段一：CLI 兼容层

交付一个可在 macOS / Windows 运行的命令行程序（先不做 UI）：

- 命令（草案）：
  - `quota read --all --json`：输出与当前 `QuotaSnapshot` 同构的稳定 JSON；
  - `quota read --provider codex|agy|deepseek|claude|grok --json`；
  - `quota doctor --json`：报告每个来源的可用性（CLI 是否存在、凭据是否可读、网络/超时）。
- 结构要求：
  - 把解析、刷新账本、失败退避等纯逻辑拆成**无 Apple-only 依赖**的核心模块；`CGRect` 等几何代码移出核心，菜单栏/停靠保留在 macOS 目标。
  - 定义 `CredentialStore` 协议：macOS 用 Keychain，Windows 用 Credential Manager（DPAPI）或显式环境变量/文件（用户主动选择，不静默落盘）。
  - CLI 子进程适配层按平台解析 PATH（`:` vs `;`）、`.cmd/.exe`、无 `/bin/sh` 的守卫方案；Antigravity 的浏览器守卫在 Windows 用等价实现。
  - 输出绝不包含 token/原始 stderr；日志脱敏；退出码区分未连接/未登录/超时/格式错误。
- Windows 数据源可行性先行验证：
  - Codex CLI Windows 版 `/account/rateLimits` 通路；
  - Antigravity CLI Windows 版是否存在 `/usage`；若没有，阶段一先标 `UNSUPPORTED`，不伪造数据；
  - DeepSeek 官方 HTTPS 余额接口（跨平台无阻碍）；
  - Claude Code 在 Windows 的凭据位置（若有明文凭据文件才读取；否则 `NEEDS_AUTH`）；
  - Grok Bot 自动来源仍未验证，保持 `UNSUPPORTED`。
- 测试：
  - 单元测试与固定 JSON fixture 跨平台跑；
  - GitHub Actions 增加 `windows-latest` + `macos-14` 矩阵，至少 `swift build` 与核心测试绿；
  - 明确无 Apple-only import 的 CI 断言。

**阶段一完成标准**：Windows CI 能构建并读取 DeepSeek 余额；Codex/Antigravity 至少给出可信的可用/不可用状态；JSON schema 与 macOS App 现有缓存兼容；没有秘密泄漏。

## 阶段二：Windows 托盘 UI

- 技术选型：优先 **Tauri 2**（复用阶段一的 CLI/库，Rust 侧调用；或独立进程 + JSON），备选 WinUI 3（纯 Windows 原生但双实现成本更高）。
- 功能：
  - 通知区域图标（每服务一枚，或一个聚合图标 + 弹出卡）；开机启动可选；
  - 轻量弹出卡：额度环、余额、低额度提醒、重置时间；
  - 点击 DeepSeek 余额打开官方充值页（与 macOS 行为一致）；
  - 网络失败退避、旧值标记、来源状态说明与 macOS 对齐；
  - Acrylic/Mica 作为毛玻璃等价，尊重「减少透明」；
  - 安装包：MSIX 或 NSIS；生产分发需要 Authenticode 代码签名证书。
- 验收：
  - Windows 10/11 至少各一台真机或 VM 上完成下载、安装、启动、读取、充值跳转、卸载；
  - 与 macOS 功能矩阵对照，明确差异；
  - 安全：凭据存 Windows 凭据管理器，日志不含秘密；
  - 双平台版本更新与故障反馈路径。

## 不做什么

- 不把现有 `.app` 通过 Wine/CrossOver 包装当 Windows 版；不承诺五个服务在 Windows 全部实时可用。
- 不在阶段一改 macOS 现有 UI/行为；共享核心的重构要用现有测试守住。
- 不伪造 Windows 数据；不可用的来源明确标 `UNSUPPORTED`。

## 风险与依赖

- Antigravity / Codex CLI 的 Windows 分发与凭据机制需实测确认。
- 凭据存储差异会带来一次性抽象成本。
- Tauri 托盘 + Acrylic 的观感需要设计验收，不能只用代码检查。
- Windows 代码签名证书与 Apple 公证一样，需要真实账号材料。

## 下一步

1. 建一个独立分支 `feature/cross-platform-cli`，先做数据源可行性探针（Windows 真机/VM）。
2. 拆核心模块并加 CI 矩阵。
3. 阶段一验收后再启动托盘 UI，不在同一 PR 混合。
