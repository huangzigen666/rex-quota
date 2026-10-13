# 余量 / RexQuota

原生 macOS 菜单栏额度工具的阶段预览。当前交付范围：浅色／深色界面、可运行 `.app`、五家最小接入验证。完整后台实时监测尚未完成。

当前视觉版本为 0.2：88 pt 窄竖条、图标外围圆环、按需详情与短动效。见 `docs/STAGE-02-VISUAL.md`。

## 查看与运行

1. 打开 `artifacts/previews-v2/rail-board.png` 查看双主题与详情（明确使用演示数据），`ring-motion.gif` 查看圆环动效示意。
2. 打开 `artifacts/余量.app` 查看窄竖条，也可从菜单栏打开。若旧预览仍在运行，请先退出旧预览，再打开新版。
3. 点击服务图标查看周期、重置时间与来源。主条宽度保持 88 pt；空白区域可拖动。
4. 底部 `…` 可切换演示／真实数据、主题、固定显示、隐藏和退出；主题在系统、浅色、深色间循环。
5. 点击底部刷新图标执行一次只读探测。采集时间超过两分钟标记过期；重置时间到达后等待来源确认。

首次启动只读取项目内已有快照。刷新过程中不会发送大模型任务、自动充值、修改套餐或自动授予项目信任。探测器不实现登录令牌刷新；Codex 认证沿用其原生 CLI 行为。

本阶段 `.app` 依赖同一项目的 Node 探测器及本机已有 CLI，并非可分发的独立安装包。Node 路径和编译源目录当前面向这台机器；正式版须改为原生适配器或打包可管理的辅助程序。

## 已验证的接入边界

| 服务 | 实际状态 | 限制 |
|---|---|---|
| Claude | 指定 Keychain 来源存在，但 `accessToken` 为空 | 不能据此判断全部 Claude 登录状态；未自动更换账户或刷新令牌 |
| Codex | 官方 `account/rateLimits/read` 成功 | 当前响应只有周额度，没有 300 分钟窗口 |
| agy | `agy models` 成功；原生额度面板被项目信任门禁阻止 | 模型列表不证明额度；未确认信任、未改 `statusLine` |
| Grok Bot | 官方原生设置确认试用用量已用完 | 仅保存带原始采集时间的界面快照；未实现自动同步，试用结束不是额度重置 |
| DeepSeek | 官方 `GET /user/balance` 成功 | 余额以原始十进制字符串保存；API 密钥来自当前环境，不保存到项目 |

Claude OAuth usage 属于客户端兼容接口，不承诺稳定。Claude 与 agy 的官方状态栏快照解析器已实现，但尚未安装任何配置；relay 要求显式 `observedAt`，重新读取文件不会延长新鲜度。

## 本地构建与检查

本机 macOS 27 SDK 缺少 SwiftUI 宏插件，使用已安装的 26.5 SDK，并选择 SwiftPM native backend；不改变 `xcode-select` 或 SDK 软链接。该 backend 当前有弃用提示。

```sh
swift build --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk --build-system native
.build/debug/QuotaCoreChecks
node --test Tests/providers.test.mjs
node scripts/probe.mjs
zsh scripts/build-app.sh
.build/debug/RexQuota --render-previews
```

本机没有 XCTest，Swift 检查使用无测试框架依赖的独立可执行程序。Node 使用内建测试运行器。检查覆盖真实解析行为和负向输入，不以源码字符串代替行为验证。

自动化工具三次选择新应用超时，实机点击验证保留为 `NOT_VERIFIED`。PNG 已通过打包程序实际原生渲染并查看，预览进程运行状态另由短时采样确认；两者不能替代完整交互验收。

`probe.mjs` 可以用 `--providers codex,deepseek` 限定来源，`--output evidence/other.json` 指定项目内输出。每家单独报告失败，密钥与原始 stderr 不输出。辅助进程有超时，Codex 仅发送初始化和额度读取 RPC。

## 源码与数据

| 路径 | 用途 |
|---|---|
| `Sources/QuotaCore` | 额度窗口、余额、过期与重置待确认状态 |
| `Sources/RexQuota` | 原生 SwiftUI 窄竖条、旁侧详情、双主题、PNG 和 GIF 视觉示意 |
| `scripts/providers.mjs` | 独立只读适配器与字段校验 |
| `Tests` | 合成数据与协议行为检查 |
| `artifacts` / `evidence` | 本机构建、预览及真实采集；敏感快照不进入 Git |

本地 Git 已初始化。远程仓库、push、安装、自启动、持续后台轮询与通知均未启用；后续执行由阶段结果和用户决定。

DeepSeek 当前真实读取依赖启动探测器的环境内已有 `DEEPSEEK_API_KEY`。Finder 启动不会自动继承终端环境，因此本阶段不能承诺 Finder 中刷新 DeepSeek 成功；独立凭据管理尚未接入。现有采集快照可查看，缺失凭据会明确标记。

## 官方依据

- [Codex App Server](https://learn.chatgpt.com/docs/app-server)：额度读接口、窗口长度和重置时间。
- [Claude Code status line](https://code.claude.com/docs/en/statusline)：订阅额度字段、缺失条件和事件更新。
- [Antigravity status line](https://antigravity.google/docs/cli/statusline/) 与 [/usage](https://antigravity.google/docs/cli/commands/usage/)：模型／池额度及原生刷新入口。
- [Grok Bot Settings](https://docs.x.ai/grok-bot/settings-and-notifications)：账户用量入口，实际套餐以当前原生界面为准。
- [DeepSeek Balance](https://api-docs.deepseek.com/api/get-user-balance/)：余额类型及币种。
