# v0.5.3 · ChatGPT 官方图标更新与 Antigravity 模型额度切换联动

日期：2026-11-02。版本：0.5.3 / build 16。
公开包：`AI-Quota-Monitor-v0.5.3-macos-universal.zip`，3,199,267 bytes，SHA-256 `0767eb9fba46c97bef2aa28f9871ba99186b34c5b03c833670f802911ebcc0da`。

## 背景与问题

1. **ChatGPT 图标非官方**：此前在 v0.5.2 将显示名由「Codex」改为「ChatGPT」后，界面各处（悬浮竖条 `AgentGlyph`、菜单栏 `menuGlyph`、详情面板头像、离屏预览）仍硬编码使用了 `Image(systemName: "terminal")`（终端命令行图标），与官方 ChatGPT 品牌的旋涡花结标志不一致。
2. **Antigravity 额度显示固定**：Antigravity（AGY）在 `/usage` 返回中包含多个相互独立的分组额度池（Gemini Models、Claude and GPT models、Gemini 4 Argon）。此前主环死锁在第一个检测到的 5h 桶（固定为 Gemini 5h），当用户在 Antigravity 中切换使用 Claude、GPT 或 Argon 模型时，主环不会跟随当前使用的模型切换，容易导致用户以为额度充裕实则模型受限的误解。

## 解决措施

### 1. ChatGPT 官方标识全面替换
- **官方资产引入**：从系统正版 ChatGPT.app 及官方矢量几何规范中提取了精确的 6 瓣旋涡花结，生成 512×512 高清品牌绿（#10A37F）透明底 PNG（`chatgpt-logo.png`），并提取 macOS 菜单栏专用单色模板图（`chatgpt-template.png`）。
- **统一视觉**：
  - `Sources/RexQuota/Rail.swift`: `OfficialAssets` 增加 `chatgpt` 与 `chatgptTemplate`，`AgentGlyph` 在 `case "codex"` 时直接渲染官方 Logo。
  - `Sources/RexQuota/Docking.swift`: 菜单栏图标从硬编码 `terminal` 移除，统一接入官方单色模板图，完美自适应 macOS 系统深浅色与高亮态。
  - `Sources/RexQuota/App.swift`: 详情行方块中替换掉 `terminal`，与 Antigravity / Grok 一致展示官方 Logo。
  - `Sources/RexQuota/Previews.swift`: 预览模式同步去除 `terminal`。
  - `scripts/build-app.sh` 与 `scripts/build-release.sh`: 统一将 `Sources/RexQuota/Resources/*.png` 复制至打包目标，确保发布包完整包含品牌资源。

### 2. Antigravity 当前模型探测与额度池联动切换
- **当前模型检测**（`Sources/QuotaRuntime/Providers.swift`）：
  - 新增 `AntigravityEnvironment.detectCurrentModel(environment:)`。
  - 优先读取环境变量 `ANTIGRAVITY_MODEL` / `AGY_MODEL` / `GEMINI_MODEL`，若无则读取用户全局配置 `~/.gemini/antigravity-cli/settings.json`（及 `~/.gemini/settings.json`）中的顶级 `"model"` 字段。
- **分组智能匹配**（`Sources/QuotaCore/Parsing.swift`）：
  - 新增 `QuotaParsing.matchAntigravityGroup(groupName:groupDescription:currentModel:)`：
    - `argon` 系列匹配 `Gemini 4 Argon` 组；
    - `claude` / `sonnet` / `opus` / `gpt` / `3p` 系列匹配 `Claude and GPT models` 组；
    - `gemini` / `flash` / `pro`（非 argon）系列匹配 `Gemini Models` 组；
    - 支持关键词兜底。
  - `QuotaParsing.agyCommand` 增加 `currentModel` 可选入参，识别当前模型所属分组后，将该组主桶（优先未 disabled 的 5h 桶，次选未 disabled 的 weekly 桶）赋给 `primaryWindowID`，并将匹配当前模型的额度窗口排序在首位；
  - `note` 动态说明更新为 `"当前模型：<模型名称> · 组内共享，组间独立"`。
- **内存快照秒级原地切换**（`Sources/QuotaCore/Quota.swift` & `Sources/RexQuota/App.swift`）：
  - 为 `ProviderSnapshot` 与 `RefreshLedger` 增加 `updateAntigravityModel(_:)` 方法；
  - `Store` 在主调度循环（每 5 秒唤醒）中比对当前 Antigravity 模型。一旦检测到用户在 Antigravity 切换了模型，立即在内存中原地切换 `agy` 的 `primaryWindowID` 与说明，并调用 `markDue("agy", at: now)` 触发最新一轮后台刷新。用户切换模型无需等待 60 秒轮询，界面毫秒级即时响应。
- **跨平台与单测同步**（`scripts/quota-portable.mjs` & `Tests/QuotaCoreTests/QuotaTests.swift`）：
  - 跨平台脚本同步支持当前模型识别与分组额度匹配；
  - 补充对 Gemini Flash、Claude Sonnet、Gemini 4 Argon 及内存动态切换的单测用例。

## 验证结论

1. 14 组 Swift Core Checks 全部 PASS（包含当前模型识别与动态切换断言）。
2. Runtime Checks（钥匙串静默读写、并发检查）全部 PASS。
3. Node 跨平台测试全部 PASS。
4. Universal（arm64 + x86_64）构建与 11 项原生控件测试全部 PASS。
5. 部署到 `/Applications/余量 AI Quota Monitor.app` 后实测启动正常，`snapshot.json` 正确反映当前选中的 `Gemini 3.8 Flash (High)` 与对应的 `gemini-5h` 主池。

## 线上读回（2026-11-02）

- 网站提交 `b820040` 推送后 Vercel 自动部署完成（Ready）；`https://www.huanghao.ink/tools/` 显示 v0.5.3、SHA-256 `0767eb9fba46c97bef2aa28f9871ba99186b34c5b03c833670f802911ebcc0da` 与最新特性文案。
- `https://www.huanghao.ink/downloads/ai-quota-monitor/latest.json`：version `0.5.3`、build `16`、size `3199267`、sha256 与本地一致。
- `https://www.huanghao.ink/install-rexquota.sh` 与仓库 `scripts/install.sh` 字节一致，pin 为 `0.5.3` / `0767eb9f…`。
- `REXQUOTA_TEST_NETWORK=1 node --test Tests/installer.test.mjs`：18/18 全部通过，真实公网 HTTPS 下载与隔离安装校验通过。
