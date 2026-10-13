# 余量 / RexQuota

原生 macOS 菜单栏额度工具。v0.3 在用户确认的视觉方向上增加原生额度读取、自动刷新、失败退避、旧值保留和连接设置。当前真实通路为 Codex、Antigravity、DeepSeek；Claude 登录与 Grok Bot 自动来源仍有缺口，不宣称五家全部实时可用。

视觉沿用 0.2：88 pt 窄竖条、图标外围圆环、按需详情与短动效。用户已确认方向；Antigravity 使用全称及官方彩色标识，Grok Bot 使用其原应用机器人头像。来源见 `docs/ASSETS.md`；阶段证据见 `docs/STAGE-03-RUNTIME.md`。

## 查看与运行

1. 打开 `artifacts/previews-v3/rail-board.png` 查看双主题与详情（明确使用演示数据），`ring-motion.gif` 查看圆环动效示意。
2. 打开 `artifacts/余量-v0.3.app` 查看窄竖条，也可从菜单栏打开。先退出旧预览，再打开新版；旧文件保留。
3. 点击服务图标查看周期、重置时间与来源。主条宽度保持 88 pt；空白区域可拖动。
4. 底部 `…` 可切换演示／真实数据、主题、显示、连接设置和退出；主题在系统、浅色、深色间循环。
5. 启动自动读取，额度正常每 60 秒刷新，DeepSeek 余额每 120 秒；也可手动刷新。采集时间超过两分钟标记过期，失败立即将保留值标旧，重置到期不自动填满。

首次启动先显示本机缓存，再自动读取。演示模式不查询；睡眠取消读取、唤醒恢复；缺少认证或输入时退避十分钟，普通错误指数退避。不会发送大模型任务、自动充值、修改套餐或自动授予项目信任。Claude 不实现 OAuth 令牌刷新；Codex / Antigravity 沿用原生 CLI 的现有认证行为。

运行 `.app` 不依赖 Node 或源代码目录。Codex / Antigravity 仍需本机已有 CLI；默认仅在 `~/.local/bin`、Homebrew 和系统路径查找。缓存与非敏感偏好写入 `~/Library/Application Support/RexQuota`；密钥仅由用户在连接设置里主动保存到本机钥匙串。开发检查用 `--state-directory` 指定项目内缓存。开发者 `--render-previews` 模式仍写仓库 artifacts，不是正常运行依赖。

## 已验证的接入边界

| 服务 | 实际状态 | 限制 |
|---|---|---|
| Claude | 当前 CLI `auth status` 返回 `loggedIn=false`；原生读取显示需登录 | 不据此判断网页或其他配置的全部账号；未代登录、刷新令牌 |
| Codex | 官方 `account/rateLimits/read` 成功 | 当前响应只有周额度，没有 300 分钟窗口 |
| Antigravity | 原生只读 `/usage` 成功，`num_turns=0` | 区分 Gemini / Claude-GPT 分组、5h / weekly；停用桶不作可用额度；未确认信任、未改配置 |
| Grok Bot | 阶段 01 人工快照曾确认试用用完；本版自动来源未验证 | 本版不冒用旧快照为实时值；未读取聊天或浏览器凭据 |
| DeepSeek | 原生 `GET /user/balance` 成功 | 余额不是五小时额度；Finder 首次使用需用户保存已有密钥，测试时可读取当前环境 |

Claude OAuth usage 属于客户端兼容接口，不承诺稳定。Claude / Antigravity 状态栏 relay 可选，缓存目录里的 `claude-relay.json`、`agy-relay.json` 使用 `{observedAt,payload}`，保留来源时间，不自动安装配置。Grok relay 仅接受显式规范化快照，始终标为快照。

## 本地构建与检查

本机 macOS 27 SDK 缺少 SwiftUI 宏插件，使用已安装的 26.5 SDK，并选择 SwiftPM native backend；不改变 `xcode-select` 或 SDK 软链接。该 backend 当前有弃用提示。

```sh
swift build --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk --build-system native
.build/debug/QuotaCoreChecks
node --test Tests/providers.test.mjs
node scripts/probe.mjs
.build/debug/QuotaNativeProbe --state-directory "$PWD/evidence/native-v3"
zsh scripts/build-app.sh
.build/debug/RexQuota --render-previews
```

本机没有 XCTest，Swift 检查使用无测试框架依赖的独立可执行程序。Node 使用内建测试运行器。检查覆盖真实解析行为和负向输入，不以源码字符串代替行为验证。

Swift 检查包含八组：额度领域、三家原生解析、失败保留/退避/旧 relay、真实子进程分片协议、超时与取消。原生进程 171 秒运行与多次采集已观测；实际设置窗口与详情点击通过，钥匙串真实保存仍 `NOT_VERIFIED`。实际证据与边界以阶段 03 文档为准；ImageRenderer 不支持原生输入控件，其输出不能代替设置窗口截图。

`probe.mjs` 可以用 `--providers codex,deepseek` 限定来源，`--output evidence/other.json` 指定项目内输出。每家单独报告失败，密钥与原始 stderr 不输出。辅助进程有超时，Codex 仅发送初始化和额度读取 RPC。

## 源码与数据

| 路径 | 用途 |
|---|---|
| `Sources/QuotaCore` | 额度语义、严格解析、刷新账本、受控子进程 |
| `Sources/QuotaRuntime` | 原生 HTTPS、钥匙串读取、CLI 与显式 relay |
| `Sources/QuotaNativeProbe` | 与应用共用适配器的独立只读核验 |
| `Sources/RexQuota` | 原生 SwiftUI 窄竖条、旁侧详情、双主题、PNG 和 GIF 视觉示意 |
| `scripts/providers.mjs` | 独立只读适配器与字段校验 |
| `Tests` | 合成数据与协议行为检查 |
| `artifacts` / `evidence` | 本机构建、预览及真实采集；敏感快照不进入 Git |

本地 Git 已初始化；未设置远程、push、安装、自启动或通知。真实快照、日志、构建文件和所有 evidence 子目录排除在 Git 外。

DeepSeek 密钥优先使用本机钥匙串，开发启动时可回退到已有 `DEEPSEEK_API_KEY`。未自动迁移环境里的密钥，也未代用户保存任何认证信息。网络默认使用系统设置，可选 HTTP 代理；不跟随 HTTPS 重定向，避免把认证头带到其他地址。

## 官方依据

- [Codex App Server](https://learn.chatgpt.com/docs/app-server)：额度读接口、窗口长度和重置时间。
- [Claude Code status line](https://code.claude.com/docs/en/statusline)：订阅额度字段、缺失条件和事件更新。
- [Antigravity status line](https://antigravity.google/docs/cli/statusline/) 与 [/usage](https://antigravity.google/docs/cli/commands/usage/)：模型／池额度及原生刷新入口。
- [Antigravity CLI 官方变更记录](https://www.agy.dev/docs/changelog?tab=cli)：只读 slash command 的非交互支持；本机 1.3.4 实际响应另行核验，不靠文档证明当前账户可用。
- [Grok Bot Settings](https://docs.x.ai/grok-bot/settings-and-notifications)：账户用量入口，实际套餐以当前原生界面为准。
- [DeepSeek Balance](https://api-docs.deepseek.com/api/get-user-balance/)：余额类型及币种。
