# 余量 AI Quota Monitor

AI Quota Monitor is a native macOS menu bar app that shows AI usage quota and balance for ChatGPT (Codex), Antigravity, Claude, Grok Bot and DeepSeek in one narrow rail, with edge docking, low-quota alerts and a desktop rail.

**v0.5.8 / build 22（2026-11-23 正式发布）。** 应用图标更新为缎金「余量环」；应用标识、菜单栏服务图标与额度读取行为不变。该包由 v0.5.7 的构建加上新图标生成，ZIP 内安装助手是构建时的脚本快照；应用内升级由调用方显式提供本地归档、SHA-256 和目标版本。见 [v0.5.8 发布记录](docs/STAGE-22-QUOTA-RING-RELEASE.md)。

- **官网下载**：[工具页](https://www.huanghao.ink/tools/) 提供 v0.5.8 / build 22 的 macOS 通用 ZIP。
- **终端安装**：[正式安装器](https://www.huanghao.ink/install-rexquota.sh) 固定下载同一 ZIP；本地源码脚本与该正式脚本逐字节一致。本轮未执行公网终端安装。
- **应用内升级**：[正式 HTTPS 清单](https://www.huanghao.ink/downloads/ai-quota-monitor/latest.json) 指向同一 ZIP。2026-11-23 在隔离沙箱中实测，原签名 v0.5.7 / build 21 使用默认 HTTPS 清单，由原包内助手退出安装为 v0.5.8 / build 22；安装树与冻结 ZIP 解包结果一致，arm64/x86_64 严格验签通过（团队 `MS5XU6JBSM`），测试偏好不变。新版未启动；未测试定时调度、真实账户、Intel 真机或 Apple 公证。从 v0.5.7 升级前请先退出其他运行中的余量副本。

**v0.5.7 / build 21（2026-11-22 正式发布）。** AGY 优先展示与配置模型唯一匹配的分组。该组为 `0%` 时，只有两次可比的新鲜观察显示唯一备选分组在同一重置周期内下降，才暂时切换主值；实际会话模型与权限仍未确认。DeepSeek 恢复本机密钥录入，消耗速度只用同一凭据、同一币种的成功余额读数，跳过充值区间。ZIP 内安装助手需要显式提供本地归档、哈希和目标版本，不会自行下载旧版。见 [v0.5.7 候选验收与生产实测](docs/STAGE-21-LOCAL-CANDIDATE.md)。

**v0.5.6 / build 20：DeepSeek 消耗速度。** 详情新增一行消耗速度：用本机记录的真实余额读数之间的差额计算日均消耗，余额未动显示「未变动」，样本不足显示「观察中」。余额接口只返回金额、不返回 token，因此不把余额换算成 token 数——任何换算都必须假设模型价格、输入输出比例与无缓存命中，误差会让一个看起来很精确的数字失真。读数记录在独立的 `balance-history.json`，充值导致的余额上升不计为负消耗。同时修复安装包内嵌脚本：此前包内 `Resources/install.sh` 固化了旧版本 pin，运行后会装回上一版；现在改为本地包模式，执行后装的就是本版本。详见 [DeepSeek 消耗速度](docs/STAGE-20-DEEPSEEK-SPEND-RATE.md)。

**v0.5.5 / build 19：AGY 以周额度为显示基础。** AGY 主值取各分组本周周期里最低的一档，环内标注「本周」；5 小时与周额度之间、组与组之间没有官方换算，因此不相加、不平均，也不按 5 小时或跨周期“最紧”值改写。没有可用周额度时回退到主窗口，只有全程未读到额度的 agent 才显示 `—`。单一周期也让图标保持一圈弧线，不叠加第二块表盘。详情仍保留全部分组、原周期与取数规则。详见 [AGY 周额度显示基础](docs/STAGE-19-AGY-WEEKLY-BASIS.md)。

v0.5.4 的 AGY 安全概览仍成立：当前 `/usage`／relay 的额度记录没有经核实的精确模型绑定、权限或跨组共池身份，因此 AGY 主值显示 `—`，详情保留分组、原周期、百分比、停用和局部问题；不按模型关键词猜组，不把额度当权限，不发未经证实的 AGY 主动告警。配置模型不代表活跃会话模型。AGY 不从跨启动缓存恢复，失败不回填旧值；超过 120 秒的 relay 明确报错且不自动切换来源。其他 provider 缓存和告警规则不变。历史事故未还原，本次修复不等于真实账户权限或共享关系已验证。变更与限定验收见 [AGY 安全概览](docs/STAGE-18-AGY-SAFE-OVERVIEW.md)。

以下版本记录为历史行为，不代表当前版本仍保留 AGY 猜组规则。

v0.5.3 更新 ChatGPT 为官方正版旋涡标志（支持桌面彩色品牌标与菜单栏自适应单色模板图），并支持 Antigravity（AGY）按当前使用模型自动选择额度分组（Gemini / Claude & GPT / Argon）与模型切换时的秒级即时联动切换。详见[ChatGPT 图标更新与 Antigravity 模型额度联动](docs/STAGE-17-CHATGPT-ICON-AND-AGY-MODEL-QUOTA.md)。

v0.5.2 将「Codex」显示名改为「ChatGPT」（内部 id 仍为 `codex`），并在多额度池账户中按 `limitName`/`limitId` 列出全部窗口；主环固定取 `codex` 主池，模型专属桶不再抢占主数值。当前账户仍只有周额度，没有 300 分钟窗口。详见[ChatGPT 显示名与多额度池](docs/STAGE-16-CHATGPT-QUOTA-POOLS.md)。

v0.5.0 在「余量 · 设置」中加入「登录时自动启动」和「自动更新」。自动更新会从 huanghao.ink 清单检查、下载并校验同 TeamIdentifier 的签名包，在退出余量时安装，不在工作时强制重启。0.4.9 没有更新器，需手动安装 0.5.0 一次；之后由应用内更新器接管。详见[登录启动与自动更新](docs/STAGE-15-LAUNCH-AND-UPDATES.md)。

v0.4.9 将公开包与安装目标名称改为「余量 AI Quota Monitor.app」；终端安装器会把旧「余量.app」迁移到新名称，Bundle ID、签名与功能不变。公开包改名为 `AI-Quota-Monitor-v0.4.9-macos-universal.zip`。详见[公开包应用名迁移](docs/STAGE-14-APP-NAME.md)。

v0.4.8 修复 macOS 15 Sequoia 控制中心外置渲染（FrontBoard / FBSScene）在屏幕捕获、投屏、多屏插拔断开时触发 BlockSentinel 失败导致自动退出的缺陷。将 `applicationShouldTerminate:` 升级为显式意图守卫：仅允许用户显式点击「退出余量」或真正系统关机/注销，自动拦截私有框架抛出的非预期终止动作并自愈；横向菜单栏在断开与重连时补充自动场景恢复（`validateScreenState`）与子视图隔离（`autoresizingMask`）。详细分析见 `docs/STAGE-13-SEQUOIA-TERMINATION-GUARD.md`。

v0.4.7 加入 Rex 确认的 04B2 暖橙圆表盘应用图标：提供 16–1024 像素完整 macOS 图标集，`CFBundleIconFile` 与本地／通用构建脚本统一接入 `AppIcon.icns`。额度读取与菜单栏服务标识保持原行为；公开包沿用稳定签名，仍未做 Apple 公证。图标来源与验证见 `docs/STAGE-12-APP-ICON.md`。

v0.4.6 把公开下载包的签名也切到本机稳定身份（Apple Development，仍未做 Apple 公证，首次打开方式不变）：v0.4.5 只修了本机构建的钥匙串持久化，公开用户升级时仍会因 ad-hoc 换 cdhash 而读不到已保存的 DeepSeek 密钥、需要重存一次；现在公开包与本地包共用同一签名，后续升级不会丢密钥。生产下载页已更新并读回验证，见 `docs/STAGE-11-STABLE-SIGNED-PUBLIC-BUILD.md`。

v0.4.5 修复 DeepSeek 余额长时间不刷新：菜单栏 App 由 Finder 启动时不继承终端环境，本机又没有保存过官方 API 密钥，于是每次余额读取都失败、只保留上次有效值（旧版竖条只在小字里标旧，容易被看成「余额不动」）。现在连接设置窗口改由 AppKit 直接创建（桌面竖条可打开），刷新失败时详情里出现「保存 DeepSeek 密钥」入口、竖条底部旧值状态改为琥珀色，并新增 `--import-deepseek-key-from-file` / `--import-deepseek-key-from-env` 本机导入命令（只保存到本机钥匙串，不打印密钥）。根因与验证见 `docs/STAGE-10-DEEPSEEK-KEY-RECOVERY.md`。
此外，本机构建改为优先使用稳定的代码签名身份（`scripts/signing-identity.sh`：Developer ID → Apple Development → ad-hoc 回退）：DeepSeek 密钥存在登录钥匙串，条目的 partition 绑定团队身份，ad-hoc 每次重建都会换 cdhash，旧密钥在下次构建后就会读不到。公开 zip 在 v0.4.5 时仍是 ad-hoc 未公证包（v0.4.6 起统一为稳定签名身份）。

v0.4.4 在 DeepSeek 详情里增加「去开放平台充值」按钮：直接打开官方 `https://platform.deepseek.com/top_up` 充值页，登录后可用支付宝/微信扫码支付；打开失败会在原位给出可复制的手动地址。同时补齐公开页需要的视觉素材（贴边收起/拉出、顶部菜单栏图标组与弹层）、通用包发布脚本、公证脚本与跨平台版本计划。

v0.4.3 修复「点开服务详情时灰色小字 + 毛玻璃看不清」的问题：详情弹层不再直接透出任意桌面底色，改为原生毛玻璃上加一层接近暖白／石墨的固定衬底，正文与次要文字对比度按浅色/深色分别校准（次要灰约 8:1 / 9:1，琥珀低额度约 5:1 / 9.5:1）；字号整体上移一档，详情宽度 266→286 pt，主周期与重置拆成两行，独立额度池放进内嵌面板；选项弹层同步换面并放宽。浅色琥珀加深为琥珀棕、深色提亮为暖琥珀，低额度仍然醒目但不再刺眼。

v0.4.2 修复 Gemini 4 Argon 等独立模型分组额度在显示上被健康 5h 池掩盖的问题：Antigravity 的 `/usage` 新增第三个模型分组后，任一独立分组低于 10% 都会在服务图标上显示琥珀点，详情按「低额度优先」排列并用琥珀标出；超过一天的重置时间改为带月日的绝对时间，避免「周日 02:08」在同一星期几被读成今天。额度解析本来按分组通用，本次补齐的是显示与回归检查。

v0.4.1 修复定时读取时的钥匙串密码弹窗：同时禁止传统 macOS 钥匙串交互与查询认证 UI，读取/保存串行化，读取后恢复进程原有交互状态。权限不足或钥匙串锁定时直接跳过，保留旧值并标旧，其他来源继续刷新；不会自动解锁、扩大权限或将密码保存到文件。显式点击保存已有密钥仍属于用户操作。原生 CLI 子进程使用各自认证机制，此修复不改变其权限；验证边界见 `docs/KEYCHAIN-SILENT-READ.md`。

原生 macOS 菜单栏额度工具。v0.4 增加透明毛玻璃、左右贴边收起、低额度提醒及顶部菜单栏横排；浅色图标、圆环与文字加深，深色沿用原效果。保留 v0.3 的原生读取、自动刷新、失败退避、旧值保留和连接设置。当前真实通路为 ChatGPT（Codex）、Antigravity、DeepSeek；Claude 登录与 Grok Bot 自动来源仍有缺口，不宣称五家全部实时可用。

视觉沿用 0.2：88 pt 窄竖条、图标外围圆环、按需详情与短动效。用户已确认方向；Antigravity 使用全称及官方彩色标识，Grok Bot 使用其原应用机器人头像。来源见 `docs/ASSETS.md`；阶段证据见 `docs/STAGE-03-RUNTIME.md`。

公开下载页：https://www.huanghao.ink/tools/ 。公证准备见 `docs/NOTARIZATION.md`（当前被 Developer ID/notarytool 账号材料阻塞），跨平台版本见 `docs/CROSS-PLATFORM-PLAN.md` 与 Issue #1。

## 跨平台 CLI（phase 1，实验）

Windows 数据层的第一个可运行切片在 `feature/cross-platform-cli` 分支：

```sh
node scripts/quota-cli.mjs doctor
node scripts/quota-cli.mjs read --all --json
node scripts/quota-cli.mjs read --provider deepseek --json
```

- 纯 Node 实现，无 `/bin/sh`、无 macOS `security`；JSON 与 App 快照同构，供后续 Windows 托盘消费。
- 独立二进制：`zsh scripts/build-cli.sh`（Bun cross-compile）→ `dist/cli/quota-bun-windows-x64.exe` 等，目标机不需要 Node。
- Windows 当前能力：DeepSeek 余额（`DEEPSEEK_API_KEY`）、`doctor`；Codex/Antigravity 取决于本机是否有对应 CLI 的 Windows 版，Claude 用 `CLAUDE_CODE_CREDENTIALS_FILE`，Grok 仍 `UNSUPPORTED`。
- CI：`.github/workflows/cross-platform-cli.yml` 在 ubuntu/macos/windows 跑测试，并在 `windows-latest` 编译并执行 Windows exe。

## 平台与公开下载

只支持 macOS 14（Sonoma）及以上，提供 arm64 + x86_64 通用包；公开下载页见 https://www.huanghao.ink/tools/ 。**Windows 不受支持**：这是原生 AppKit / SwiftUI 应用，依赖 macOS 菜单栏、系统钥匙串、`NSVisualEffectView` 毛玻璃与 POSIX 子进程环境，没有 Windows 构建，`swift build --triple x86_64-unknown-windows-msvc` 在本机也因无 Windows SDK 直接失败。若要做 Windows 版，需要另起跨平台实现（例如 Tauri / WinUI）并替换凭据存储为 Windows Credential Manager/DPAPI，不能靠打包现有 `.app` 解决。详见 `docs/STAGE-07-PUBLIC-RELEASE.md`。

## 查看与运行

1. 打开 `artifacts/previews-v3/rail-board.png` 查看双主题与详情（明确使用演示数据），`rail-antigravity-low-detail.png` 与 `rail-antigravity-low-detail-light.png` 查看深浅两套详情（合成数据），`rail-options-light.png` / `rail-options-dark.png` 查看选项弹层，`ring-motion.gif` 查看圆环动效示意。
2. 打开 `artifacts/余量-v0.4.7.app` 查看毛玻璃竖条（release 脚本会将它更新为通用二进制），也可从菜单栏打开。先退出旧版再打开新版；旧文件保留。旧 `previews-v3` 是 v0.3 示意，不展示本版毛玻璃；原生背景模糊不能用 ImageRenderer 的离屏图片验收。
3. 点击服务图标查看周期、重置时间与来源。主条宽度保持 88 pt；拖动顶部「余量」标题，左右贴边收起为 14×44 pt 小箭头，点击展开、移开后收起；箭头也可拖离边缘。拖到屏幕顶部变为真正的 macOS 菜单栏图标组，系统管理高度与颜色；向下拖动其中任一图标回到桌面。
4. 底部 `…` 可切换演示／真实数据、主题、显示、连接设置和退出；主题在系统、浅色、深色间循环。
5. 启动自动读取，额度正常每 60 秒刷新，DeepSeek 余额每 120 秒；也可手动刷新。读取失败时保留上次有效值并立即标旧、退避重试（不弹钥匙串密码框），旧值只影响对应数字的显示，不再在刷新按钮下方显示琥珀色状态行；重置到期不自动填满。

首次启动先显示非 AGY 的本机缓存，再自动读取；AGY 等待本次新观察，不恢复跨启动额度。演示模式不查询；睡眠取消读取、唤醒恢复；缺少认证或输入时退避十分钟，普通错误指数退避。不会发送大模型任务、自动充值、修改套餐或自动授予项目信任。Claude 不实现 OAuth 令牌刷新；Codex / Antigravity 沿用原生 CLI 的现有认证行为。

左右停靠时，任一有效额度窗口低于 10% 或人民币余额低于 ¥5 才主动展开，默认约 12 秒后收起，鼠标停留或详情打开时继续展示。同一低值只提醒一次，有效值恢复后再次跌破阈值才重新提醒。恰好 10%／¥5 不触发；演示、旧值、刷新失败、已到重置时间的窗口和非人民币余额不触发。AGY 不纳入未经证实的主动低额度提醒或全局告警点；详情仍保留原始窗口，并对已观察到的低百分比作行内标记，不据此判断模型不可用。超过 24 小时的恢复时间显示具体月日。系统「减少透明度」开启时遵循系统设置。顶部图标采用单色菜单栏标识，桌面保留官方彩色原图。

公开发布包使用本机稳定代码签名身份（优先 Developer ID，其次 Apple Development；见 `scripts/signing-identity.sh`），未做 Apple 公证：用户首次打开仍需右键 App →「打开」，或在终端移除 quarantine 标记。`scripts/build-release.sh` 要求稳定签名，分别用 arm64 与 Rosetta x86_64 运行受限离线 UI 冒烟检查后再打包；不把 Rosetta 验证当作物理 Intel 或最低 macOS 实测。

DeepSeek 详情里的「去开放平台充值」按钮打开官方 `https://platform.deepseek.com/top_up`（地址取自 DeepSeek 官方 FAQ），浏览器已有平台登录态即可扫码支付；打开失败时原位显示可复制的手动地址。

运行 `.app` 不依赖 Node 或源代码目录。Codex / Antigravity 仍需本机已有 CLI；默认仅在 `~/.local/bin`、Homebrew 和系统路径查找。缓存与非敏感偏好写入 `~/Library/Application Support/RexQuota`；密钥仅由用户在连接设置里主动保存到本机钥匙串。开发检查用 `--state-directory` 指定项目内缓存。开发者 `--render-previews` 模式仍写仓库 artifacts，不是正常运行依赖。

## 已验证的接入边界

| 服务 | 实际状态 | 限制 |
|---|---|---|
| Claude | 当前 CLI `auth status` 返回 `loggedIn=false`；原生读取显示需登录 | 不据此判断网页或其他配置的全部账号；未代登录、刷新令牌 |
| ChatGPT（Codex） | 官方 `account/rateLimits/read` 成功 | 当前响应只有 `codex` 桶的周额度，没有 300 分钟窗口；多桶时详情按 `limitName`/`limitId` 全部列出，主环固定在 `codex` 主池 |
| Antigravity | 历史已验证原生 `/usage` 的 `num_turns=0`；当前 1.5.9 只取得应用输出，未安全重采原始响应 | 保留各组明细、停用和未知周期；未确认模型关系时主值 `—`、不主动告警；不推断权限或组间独立，不安装 hook／relay |
| Grok Bot | 阶段 01 人工快照曾确认试用用完；本版自动来源未验证 | 本版不冒用旧快照为实时值；未读取聊天或浏览器凭据 |
| DeepSeek | 原生 `GET /user/balance` 成功 | 余额不是五小时额度；Finder 启动需要本机钥匙串中已有密钥（连接设置或 `--import-deepseek-key-from-file` 显式导入），缺失时保留旧值并标旧 |

Claude OAuth usage 属于客户端兼容接口，不承诺稳定。Claude / Antigravity 状态栏 relay 可选，缓存目录里的 `claude-relay.json`、`agy-relay.json` 使用 `{observedAt,payload}`，保留来源时间，不自动安装配置。Grok relay 仅接受显式规范化快照，始终标为快照。

## 本地构建与检查

本机 macOS 27 SDK 缺少 SwiftUI 宏插件，使用已安装的 26.5 SDK，并选择 SwiftPM native backend；不改变 `xcode-select` 或 SDK 软链接。该 backend 当前有弃用提示。

```sh
swift build --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk --build-system native
.build/debug/QuotaCoreChecks
.build/debug/QuotaRuntimeChecks
node --test Tests/providers.test.mjs
node scripts/probe.mjs
.build/debug/QuotaNativeProbe --state-directory "$PWD/evidence/native-v3"
zsh scripts/build-app.sh
REXQUOTA_FORCE_ADHOC=1 zsh scripts/build-app.sh   # 强制 ad-hoc（会失去钥匙串条目的跨构建可读性）
zsh scripts/build-release.sh   # 通用 arm64+x86_64 .app、zip 和 SHA-256
.build/debug/RexQuota --render-previews
artifacts/余量-v0.4.7.app/Contents/MacOS/RexQuota --verify-widget --demo --state-directory "$PWD/evidence/widget-check"
```

本机没有 XCTest，Swift 检查使用无测试框架依赖的独立可执行程序。Node 使用内建测试运行器。检查覆盖真实解析行为和负向输入，不以源码字符串代替行为验证。

Swift 检查包含十四组：额度领域、三家原生解析、Antigravity 三分组（含 Gemini 4 Argon 独立周额度）解析、独立低额度桶、重置时间格式、更新清单版本比较、失败保留/退避/旧 relay、真实子进程分片协议、超时与取消、DeepSeek 密钥导入解析与保存 seam，以及贴边坐标与低额度提醒的边界。新增的显示规则证据见 `docs/STAGE-05-ARGON-QUOTA.md`；v0.4.3 的对比度与字号调整见 `docs/STAGE-06-READABILITY.md`（只改显示，不新增核心检查，全部检查重跑通过）。v0.4 原生窗口检查另覆盖 11 项行为，使用隔离合成额度；见 `docs/STAGE-04-GLASS-DOCKING.md`。原生进程 171 秒运行与多次采集是 v0.3 证据；实际设置窗口与详情点击通过；v0.4.5 起连接设置窗口有原生自动检查（`--verify-connections-window`），真实密钥保存与余额刷新已在本机验收，见 `docs/STAGE-10-DEEPSEEK-KEY-RECOVERY.md`。ImageRenderer 不支持原生输入控件，其输出不能代替设置窗口截图。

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

本地 Git 已初始化，并推送到私有远程 [huangzigen666/rex-quota](https://github.com/huangzigen666/rex-quota)；未安装、未设置自启动或通知。真实快照、日志、构建文件和所有 evidence 子目录排除在 Git 外。

DeepSeek 密钥优先使用本机钥匙串，开发启动时可回退到已有 `DEEPSEEK_API_KEY`。未自动迁移环境里的密钥，也未代用户保存任何认证信息；v0.4.5 起可用 `RexQuota --import-deepseek-key-from-file <env 文件>` 或 `--import-deepseek-key-from-env` 显式导入本机已有密钥，命令走与连接设置相同的钥匙串保存路径，不打印密钥。本机与公开发布构建优先使用稳定代码签名身份（可用 `REXQUOTA_FORCE_ADHOC=1` 强制回退 ad-hoc，但这样下次重建后需要重新导入密钥）。网络默认使用系统设置，可选 HTTP 代理；不跟随 HTTPS 重定向，避免把认证头带到其他地址。

## 官方依据

- [Codex App Server](https://learn.chatgpt.com/docs/app-server)：额度读接口、窗口长度和重置时间。
- [Claude Code status line](https://code.claude.com/docs/en/statusline)：订阅额度字段、缺失条件和事件更新。
- [Antigravity status line](https://antigravity.google/docs/cli/statusline/) 与 [/usage](https://antigravity.google/docs/cli/commands/usage/)：模型／池额度及原生刷新入口。
- [Antigravity CLI 官方变更记录](https://www.agy.dev/docs/changelog?tab=cli)：只读 slash command 的非交互支持；本机 1.3.4 与 1.4.1 实际响应另行核验，不靠文档证明当前账户可用。
- [Grok Bot Settings](https://docs.x.ai/grok-bot/settings-and-notifications)：账户用量入口，实际套餐以当前原生界面为准。
- [DeepSeek Balance](https://api-docs.deepseek.com/api/get-user-balance/)：余额类型及币种。
