# v0.4.1：定时读取不弹出钥匙串密码框

日期：2026-10-14。范围：`/Users/huanghao/Developer/rex-quota`，本机修复与运行验证。没有修改钥匙串 ACL、解锁密码、Agent 配置或自启动配置；没有 push 或对外发布。项目原有 v0.4 未提交改动保留，v0.4 应用包保留作回退。

## 已验证事实

旧实现只有 `LAContext.interactionNotAllowed = true`。在调用 Security 的边界运行负向检查时，传统钥匙串交互仍被允许，检查稳定失败，输出：`RED: scheduled read still permits legacy keychain password dialogs`。该检查使用合成数据，不读取真实密码。

补上传统保护后，认证上下文检查仍失败。诊断确认查询中的对象确为 `LAContext`，但 `interactionNotAllowed` 在本机读回 `false`。因此保留现代上下文设置，同时为查询显式设置 `kSecUseAuthenticationUIFail`。这是本机兼容性观察，不推断所有 macOS 版本都有相同行为，也没有重放用户此前的实际密码弹窗。

最终实现的传统交互开关由互斥锁保护，读取前关闭、结束后恢复，无法关闭时不执行读取。用户主动保存密钥与读取使用同一锁，防止并发期间交互开关互相覆盖。所有定时直接钥匙串读取共用此实现，包含 Claude 与 DeepSeek。

## 实际结果

`QuotaRuntimeChecks` 通过：传统及查询认证 UI 禁止、已授权合成数据仍可读、权限拒绝/认证失败/条目缺失返回空、成功失败后恢复原开关、原先禁用交互时不将其启用，以及 12 次并发读取串行化。旧实现缺少传统保护时该检查为红。

既有 9 组 Swift 检查、7 个 Node 检查通过。最终 debug 检查程序与 release 应用构建通过，签名校验、plist 解析与 `git diff --check` 通过。兼容接口有弃用警告，未隐藏。

真实原生查询：Claude 返回 `NEEDS_AUTH`；DeepSeek 返回 `LIVE`，没有授予额外权限。新版本从 Finder 等价的原生启动路径启动，进程路径确认为 `artifacts/余量-v0.4.1.app/Contents/MacOS/RexQuota`，旧进程已退出。界面中的 Claude 详情显示“现有登录或钥匙串权限不可用；已跳过读取，不弹出密码框”。运行采样已看到 Codex、Antigravity 和 DeepSeek 各取得至少两次不同的来源时间，详情查看完成后没有手动点击刷新。

本机运行采样记录：`evidence/keychain-silent-app.json`。真实快照与 evidence 排除在 Git 外；该记录只包含来源、状态、时间和刷新错误，不包含密钥、账号或额度数值。

最终 135 秒观察完成：Codex 有 3 个、Antigravity 有 2 个、DeepSeek 有 2 个不同来源时间，采样中均为 `LIVE` 且没有刷新错误。原生界面启动、Claude 详情查看及观察结束时均未观察到密码框；结束截图显示自动刷新状态。该有限观察不构成长期不弹窗的全部场景证明。已另交付 `artifacts/余量-v0.4.1.zip`。

## 限制与停止条件

无人值守时，现有权限可用就刷新；不可用就跳过，保留已有值并标旧，缺少认证退避十分钟。消除弹窗不会自动授予读取权限；Claude 的实际订阅额度仍未接通。原生 CLI 子进程使用各自认证机制，此修复不改变其权限。开发用 Node 脚本中的 `security` 查询是手动诊断入口，正常应用与定时器不调用这些脚本。

没有锁定用户真实登录钥匙串来做破坏性复现；真实锁屏、睡眠唤醒、长期运行及 CLI 未来版本弹窗行为仍 `NOT_VERIFIED`。测试中的拒绝与锁定错误覆盖不能替代这些真实场景。若后续出现密码框，应按弹窗的请求进程、钥匙串条目和新版进程路径定位；不得通过存储登录密码、扩大 ACL 或关闭系统保护来自动放行。

回退：退出 v0.4.1，打开保留的 `artifacts/余量-v0.4.app`。这会恢复旧版行为与可能的弹窗，不变更凭据。

本次维护具体支撑制作工具无人值守采集（REX-PRODUCER-001 P4），以用户报告和真实额度刷新作为修正标准（P5）；不宣称教育或学习效果已获验证。

## 文件变更

修改：

- `Sources/QuotaRuntime/Providers.swift`：非交互保护、串行化与失败说明。
- `Package.swift`：新增原生认证边界检查目标。
- `packaging/Info.plist`：版本 0.4.1 / build 5。
- `scripts/build-app.sh`：只构建应用目标，产出新版本包。
- `README.md`：修复说明、新版本路径与检查命令。

新增：

- `Tests/QuotaRuntimeChecks/Checks.swift`：合成边界与并发检查。
- `docs/KEYCHAIN-SILENT-READ.md`：本报告。

## 官方接口依据

- [Apple：macOS 两种钥匙串实现与访问控制](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains)。传统文件钥匙串与数据保护钥匙串采用不同访问控制机制。
- [Apple：kSecUseAuthenticationUIFail](https://developer.apple.com/documentation/security/ksecuseauthenticationuifail)。需要认证交互时返回 `errSecInteractionNotAllowed`。
- [Apple：SecKeychainSetUserInteractionAllowed](https://developer.apple.com/documentation/security/seckeychainsetuserinteractionallowed(_:))。本机 SDK `SecKeychain.h` 也包含关闭用户交互的明确契约。
