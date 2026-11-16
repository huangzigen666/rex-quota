# v0.5.5 · AGY 以周额度为显示基础

版本：0.5.5 / build 19。本文是可公开的变更与限定验收摘要；原始账户输出、私有会话及本机安装回执不随源码发布。

## 行为变化

- AGY 主值改为周额度：取各分组本周周期里可用额度最低的一档，环内百分比与下方「本周」标签同源，菜单标题显示「剩余 · 本周」。
- 周期之间、组与组之间没有官方换算率，因此不相加、不平均，也不按 5 小时额度或跨周期“最紧”值覆盖周额度。
- 没有可用周额度时回退到主窗口，与其他 provider 同一规则；只有全程没有读到任何额度的 agent 才显示 `—`，AGY 在报告额度时不会被画成未接入。
- 图标保持单圈弧线 + 数字 + 「本周」：之前的双环电池方案在 48 pt 下会读成贴纸或断开缺口，已撤销；低额度琥珀点、重置待确认与详情分组列表不变。
- 详情新增固定「取数规则」说明：按本周周期取各分组最低一档，组与周期之间不换算；全部分组、原周期和停用状态仍逐条列出。

## 限定验证

| 检查 | 已执行结果与范围 |
|---|---|
| Core 回归 | `QuotaCoreChecks` 17 组通过；新增周额度基准用例覆盖 5h 更紧、Argon 周更低、无周额度回退三种边界 |
| 合成 UI 验收 | S01–S11 共 86 张窗口内容位图（明暗两套），S11 同时出现 5h 64%、Gemini 周 33%、Argon 周 48%，主轨显示 33% 且标签为「本周」 |
| Node / 读取侧 | 20 项 provider 与 CLI 测试通过；AGY parity 夹具通过 |
| 运行时与窗口 | `QuotaRuntimeChecks`、DeepSeek 离线余额、密钥窗口、连接与设置窗口验收均通过 |
| 发布包 | 通用签名包两架构离线复验；安装器字段在封包后同步 |

UI 证据为可见窗口内容位图，不是全桌面截图；单圈设计只在这套离线上验过，未覆盖真实账户的各套餐组合。

可复现的离线入口（macOS；在仓库根执行）：

```sh
swift build --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk --build-system native
.build/debug/QuotaCoreChecks
node --test Tests/providers.test.mjs Tests/cli.test.mjs
.build/debug/QuotaCoreChecks --agy-parity Tests/fixtures/agy/overview-synthetic.json
.build/debug/RexQuota --offline-agy --verify-agy-ui --state-directory "$PWD/artifacts/ui-check-unique"
```

UI 输出必须使用新的项目内普通目录，不支持软链；验收参数缺少 offline 时拒绝。

## 发布包

- 文件：`AI-Quota-Monitor-v0.5.5-macos-universal.zip`
- 大小：3,135,447 bytes
- SHA-256：`9e8643c535117a6c42626c57f9e51641943bc557253ee735f052d3ccb685e803`
- 版本/build：0.5.5 / 19；arm64 + x86_64；沿用稳定团队签名，未做 Apple 公证。

ZIP封定后更新对外安装脚本pin，不反复重包以追逐自引用哈希。公网安装与下载页同步在发布后另行记录。

## 线上读回（2026-11-16）

- 源码合入：`abca889`（PR #5，merge 到 main）；网站提交 `673cb8d` 推送后 Vercel 部署状态为 success。
- `https://www.huanghao.ink/tools/` 显示 v0.5.5、build 19、SHA-256 `9e8643c5…e803`、2.99 MiB（3,135,447 字节）与 v0.5.5 特性文案。
- `https://www.huanghao.ink/downloads/ai-quota-monitor/latest.json`：version `0.5.5`、build `19`、size `3135447`、sha256 与本地发布包一致。
- `https://www.huanghao.ink/install-rexquota.sh` 与仓库 `scripts/install.sh` 的 SHA-256 同为 `acedfd4729a33c75219e147d6dd284ac495e3f10ce094191a21e9e146951234c`，pin 为 `0.5.5` / `9e8643c5…e803`。
- 从公网实际下载 ZIP：3,135,447 字节、SHA-256 一致；解包后版本 0.5.5 / build 19，含 arm64 与 x86_64，严格签名校验通过。
- `REXQUOTA_TEST_NETWORK=1 node --test Tests/installer.test.mjs`：18/18 通过，真实公网 HTTPS 下载与隔离安装校验通过。

## 限制

“本周额度作为主值”是显示约定，不是额度换算：它不代表 5 小时额度可借用，也不代表组间共享。没有重新核验各套餐、试用或精确模型权限；配置模型仍然只表示配置内容。
