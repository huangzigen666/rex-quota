# 阶段 03：原生读取与自动同步

本机核验日期：2026-10-14；账户状态均为该轮观察，不保证随后不变。

用户确认沿用阶段 02 的窄竖条、图标外围圆环和双主题。新增约束：展示名统一 `Antigravity`，内部 ID / CLI 仍为 `agy`；使用其官方全彩图标；Grok Bot 使用原应用机器人头像，不使用 X 符号。界面宽度仍为 88 pt，完整名称已在原生渲染图与实际窗口中目视检查。标识来源见 ASSETS.md。

## 实现范围

- 运行时去除 Node / 源码目录依赖；QuotaCore、QuotaRuntime 与 SwiftUI UI 分层，独立核验程序共用实际适配器。
- 启动、手动与定时读取；单飞防重入、分家完成即更新、失败退避、保留上次有效值且不改变来源采集时间。旧 relay 不倒灌新值。
- 演示取消读取；睡眠取消、唤醒恢复；退出等待自有读取任务结束。子进程限制输出、超时、取消、SIGPIPE 防护；只终止自己创建的子进程。
- 连接设置提供用户主动保存已有 DeepSeek key 到钥匙串的入口、可选代理。未代保存实际密钥。缓存原子替换、0700 目录和 0600 文件；不保存令牌或原始 stderr。
- 每个窗口保持来源周期，未知不填 0/100，到期不自动认定重置；金额无分母。Antigravity 的停用桶不显示为可用额度。

## 本机事实与边界

原生 `QuotaNativeProbe` 在项目内独立缓存执行，没有模型任务。Antigravity 1.3.4 `/usage` 返回 `SUCCESS`、`num_turns=0`，提供分组 weekly / 5h，停用第三方 5h 桶。Codex 实际只有周窗口；DeepSeek 返回真实余额。这是通路核验，不是跨设备或跨重置验收。真实值不写入 Git 文档。

Claude 当前 `auth status --json` 的脱敏结果为 `loggedIn=false`、`authMethod=none`、firstParty；原生指定 Keychain 来源显示 NEEDS_AUTH。不扩大为网页/其他 profile 的全部登录结论。停止条件为用户完成原客户端登录或提供已授权 relay。

Grok Bot 未取得稳定自动来源。对已安装程序的公开打包代码进行只读定位，尚未形成可用的额度/认证接口；未读取聊天、浏览器凭据、用户数据库或自动控制用量页。不能宣称已实时监测，保持 UNSUPPORTED。

## 检查与缺口

Swift 八组行为检查与 Node 七项旧探测器回归通过；包含周期识别、双视图桶去重、非法百分比/布尔/字符串、Claude 两类字段、停用桶、模型目录拒绝、余额精度、失败保留与退避、旧值/未来时间、分片 RPC、超时、取消和全称展示。release 构建、plist 与 ad-hoc 签名检查通过；不是 Apple 公证/公开发行。

原生图已查看，全称不截断。设置原生 TextField / SecureField 不受 ImageRenderer 支持，其生成图不作为实际设置窗口视觉证明。启动循环修复后，Computer Use 已能识别实际应用：确认全称、真实值/周期、后台刷新状态；点击连接设置、查看实际输入控件与截图、关闭设置、展开 Antigravity 多周期详情通过。未输入/保存实际密钥，钥匙串保存读取保持 NOT_VERIFIED。

自动运行首次复现启动更新循环：没有首个快照，RSS 连续增长至 13 GB 以上，测试进程已停止；旧预览未动。外部 `sample` 显示主线程在 SwiftUI MenuBarExtraHost / NSStatusBarButton 约束与更新动作中循环。判别修复：仅将菜单栏 TimelineView 标签替换为静态图标，额度仍在竖条里更新；重测加入 250 MB 自动停止阈值。

同范围重测 171.27 秒：主进程持续存活，RSS 峰值 144.14 MB，采样辅助进程合计峰值 268.5 MB；主进程 CPU 时间差约单核 1.8%，含启动、同步及 UI 检查，不能称纯空闲功耗或十分钟达标。记录到 DeepSeek 3、Codex 4、Antigravity 3 个不同来源采集时间。期间存在用户/自动化 UI 交互，不将次数全部归因于自动轮询。实际详情与快照显示更新，独立适配器再次取得真实值；到期/断网保留与取消行为有合成测试。原始 receipt 与真实数值不进 Git。

显示层注明“自动 / 同步中 / 自动·有旧值”，约每 60 秒读额度、120 秒读余额；数字/圆环仅根据真实新值平滑过渡。轮询意味着近实时而不是逐 token 流；不做假消耗、假进度或为动效发送模型任务。

仍需：完整十分钟/长期性能、真实睡眠唤醒、模型消耗后的同步对照、实际跨重置、退出中辅助进程清理、Finder 钥匙串保存读取、Grok 自动来源。按当前通路实际表现推进，不以通过编译升级为五家 READY。

## 权限与留存

只修改本仓库，测试缓存全部在 evidence；旧 app 和旧预览图保留。未改 Agent 配置、未确认项目信任、未登录账户、未创建密钥/充值/改变套餐，未安装或启用自启动、未 push / 发布。遵循根本宪法 v1.0：工具支持用户以真实资源和反馈管理学习/制作流程，不宣称学习或效率效果已验证。

最终 `余量-v0.3.zip` 完整性检查通过；压缩包内 executable、plist、两张品牌 PNG 与被校验 app 字节一致。最终打包程序原生渲染双主题与详情，已目视确认两张官方标识、全称与固定宽度。不是五家全部接通或发行 READY。

## 本轮文件清单

A = 11，M = 10，D = 0；artifacts / evidence 不计入源码 Git 清单。

| 新增分组 | 文件 |
|---|---|
| 领域与受控进程 | `Sources/QuotaCore/ChildCommand.swift`、`Sources/QuotaCore/Parsing.swift` |
| 原生通路与核验 | `Sources/QuotaRuntime/Providers.swift`、`Sources/QuotaNativeProbe/Probe.swift` |
| UI 与标识 | `Sources/RexQuota/Settings.swift`、`Sources/RexQuota/Resources/antigravity-logo.png`、`Sources/RexQuota/Resources/grok-bot-icon.png` |
| 文档 | `docs/ASSETS.md`、`docs/STAGE-03-RUNTIME.md` |
| 检查脚本 | `scripts/check-agy-usage.mjs`、`scripts/verify-sync.mjs` |

修改：`.gitignore`、`Package.swift`、`README.md`、`Sources/QuotaCore/Quota.swift`、`Sources/RexQuota/App.swift`、`Sources/RexQuota/Rail.swift`、`Tests/QuotaCoreTests/QuotaTests.swift`、`packaging/Info.plist`、`scripts/build-app.sh`、`scripts/providers.mjs`。
