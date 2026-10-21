# v0.4.5 · DeepSeek 余额不刷新：根因与修复

日期：2026-10-21。范围：`/Users/huanghao/Developer/rex-quota`，本机修复、构建与真实验证。未 push、未发布、未改自启动与网络设置。

## 报告的症状

用 Claude Code CLI 调 DeepSeek 干活之后，菜单栏「余量」里的 DeepSeek 余额一直不动；Codex、Antigravity 等其他来源仍在自动刷新。

## 现场证据（修复前）

| 检查 | 结果 |
|---|---|
| 应用缓存 `~/Library/Application Support/RexQuota/snapshot.json` | DeepSeek `status=LIVE`，`observedAt` 停在 2026-10-18 06:48，`refreshIssue` 为「密钥未保存或钥匙串暂不可读；已跳过读取，不弹出密码框」 |
| 同一次采样里的其他来源 | Codex、Antigravity 的 `observedAt` 是采样当时，只有 DeepSeek 冻在三天前 |
| 钥匙串（未沙箱 App 内执行与 App 完全相同的 `SecItemCopyMatching` 查询） | `local.rex.quota.deepseek` / `api-key` 返回 `errSecItemNotFound (-25300)` |
| 全量钥匙串条目扫描 | 292 个通用密码条目中没有任何 `local.rex.quota.*` 条目 |
| 官方接口 `GET /user/balance` | 用本机既有 `DEEPSEEK_API_KEY` 实测可读，余额与 App 显示的旧值不同，说明期间确有消费、接口本身正常 |

结论：App 一直保留 2026-10-18 那次成功读取的旧值并标记为旧，但此后从未真正读到新余额。

## 根因

1. DeepSeek 余额读取需要官方 API 密钥；App 的取值顺序是「本机钥匙串 → 进程环境变量 `DEEPSEEK_API_KEY`」。
2. 菜单栏 App 由 Finder / LaunchServices 启动时不继承终端 shell 环境，拿不到 `.zshrc` 里导出的 `DEEPSEEK_API_KEY`；而本机钥匙串里没有保存过该密钥。
3. 于是每次刷新都返回 `BLOCKED_INPUT`。刷新账本按设计保留上次有效值并标旧，但旧余额数字仍按大字号显示，竖条只在 7.5 pt 小字与琥珀点上提示——看起来就是「余额不动」。
4. 连接设置窗口原先依赖 SwiftUI 场景级 `openWindow`，而桌面竖条是自建 `NSHostingView`、不在 SwiftUI 场景树里，该入口在桌面模式下不可靠；用户即使想补保存密钥，也未必能打开设置。

这解释了三件事：为什么 Claude Code CLI 的消费没有出现在余量里、为什么只有 DeepSeek 不刷新、以及为什么界面看起来一切「正常」。

## 修复

- **连接设置窗口改由 AppKit 创建**：`PanelController.showConnections(store:)` 自己创建并持有 `NSWindow`（`NSHostingController` + `ConnectionSettings`），桌面竖条与菜单栏弹层走同一入口；新增 `--verify-connections-window` 原生自检。
- **旧值可见、可操作**：详情面板在 `refreshIssue != nil` 时显示「保存 DeepSeek 密钥 / 打开连接设置」按钮；竖条底部状态从灰色「自动 · 有旧值」改为琥珀色「有旧值 · 刷新失败」，旧余额数字降为次要色。
- **本地密钥显式导入**：
  - `RexQuota --import-deepseek-key-from-file <env 文件>`：支持 dotenv 风格 `DEEPSEEK_API_KEY=...`（含 `export` 前缀、引号）或裸 `sk-...` 文件；
  - `RexQuota --import-deepseek-key-from-env`：从进程环境读取。
  两者都走与连接设置相同的钥匙串保存路径（`Credentials.saveDeepSeek`），只输出成功/失败，不打印密钥；解析、保存 seam 与失败分支有原生检查覆盖。
- 版本 0.4.5 / build 9；`scripts/build-app.sh` 改为从 `packaging/Info.plist` 读取版本，不再写死旧路径。

## 签名与钥匙串：一并修掉的第二个问题

补上密钥后立即出现第二个问题：本机 `artifacts/余量-v0.4.5.app` 用 `codesign --sign -`（ad-hoc）构建，重新签名后 App 的代码身份（cdhash）变了，刚保存的钥匙串条目立刻再次读不到。检查条目 ACL 可以确认：ad-hoc 版本的 partition 是 `cdhash:<hash>`，换一次构建就换一次身份，因此「保存过密钥」并不能跨版本存活。

修复方式是把**本机构建**改用稳定的代码签名身份：

- 新增 `scripts/signing-identity.sh`：优先 `Developer ID Application`，其次本机 `Apple Development`，都没有则回退 ad-hoc；`REXQUOTA_FORCE_ADHOC=1` 可强制回退。
- `scripts/build-app.sh`、`scripts/build-release.sh` 的本地应用包改用该身份签名；公开 zip 内的 `余量.app` 仍按原说明做 ad-hoc 签名（分发语义不变）。
- 修复后条目 partition 为 `teamid:MS5XU6JBSM`，与证书有效期、具体构建无关；实测同一 bundle identifier + 同一 Apple Development 证书签出的**不同二进制**可以静默读取该条目（模拟下一次重建，DeepSeek 仍 `LIVE`）。
- 独立 App 对同一条目的读取仍返回 `errSecAuthFailed (-25293)`，说明没有为了可读性放宽 ACL。

## 验证

- `swift build --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk --build-system native`：通过。
- `QuotaCoreChecks`：13 组通过；`QuotaRuntimeChecks`：通过（新增 DeepSeek 密钥导入解析与保存 seam）。
- `node --test Tests/providers.test.mjs`：7 项通过。
- `--verify-widget`：11 项原生窗口检查通过（合成数据）。
- `--verify-connections-window`：`PASS: connection window opens from the desktop rail (440x592)`。
- 真实导入：用本机 600 权限 env 文件里已有的密钥执行 `--import-deepseek-key-from-file`，钥匙串出现 `local.rex.quota.deepseek` / `api-key`。
- 重启 v0.4.5 后采样：DeepSeek 首次读取即 `LIVE`、无 `refreshIssue`；随后在 120 秒周期内 `observedAt` 继续推进，其他来源不受影响。真实余额与耗时采样只留在本机 evidence，不写入 Git。
- 重建稳定性：用同一包标识与同一 Apple Development 证书重新编译出一个**不同二进制**的模拟重建版本，读取同一钥匙串条目后 DeepSeek 仍 `LIVE`；条目 partition 记录为 `teamid:MS5XU6JBSM`。
- 安全边界：独立签名 App 对 DeepSeek 条目的静默读取仍失败（`errSecAuthFailed`），未放宽 ACL。
- `git diff --check`：通过。

## 边界与回退

- 未验证长期运行、睡眠唤醒、钥匙串锁定、Apple 公证等场景；未 push、未发布。
- 修复不改变凭据来源与权限：密钥只经显式命令或连接设置保存到本机钥匙串；不自动迁移环境变量、不写文件、不打印密钥。
- 回退：退出 v0.4.5，打开保留的 `artifacts/余量-v0.4.4.app`；旧版按 ad-hoc 身份读不到新条目，DeepSeek 会重新显示旧值，但密钥仍保留在钥匙串，不丢数据。

## 文件变更

修改：`Sources/QuotaRuntime/Providers.swift`、`Sources/RexQuota/App.swift`、`Sources/RexQuota/Docking.swift`、`Sources/RexQuota/Rail.swift`、`Tests/QuotaRuntimeChecks/Checks.swift`、`packaging/Info.plist`、`scripts/build-app.sh`、`scripts/build-release.sh`、`README.md`。新增：`scripts/signing-identity.sh`、`docs/STAGE-10-DEEPSEEK-KEY-RECOVERY.md`。

## 官方依据

- [DeepSeek Balance](https://api-docs.deepseek.com/api/get-user-balance/)
- [Claude Code 集成（DeepSeek）](https://api-docs.deepseek.com/guides/coding_agents/)
