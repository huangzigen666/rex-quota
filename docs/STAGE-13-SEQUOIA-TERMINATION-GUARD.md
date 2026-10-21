# v0.4.8 · macOS 15 Sequoia 异常终止拦截与菜单栏场景自愈

日期：2026-10-22。范围：`/Users/huanghao/Developer/rex-quota` 与 `codex-workspace/website` 下载页。

## 背景

v0.4.7 发布后，在 macOS 15.0+ (Sequoia) 实际运行中发现现象：应用在后台连续运行近两小时后自动退出。

排查统一日志（Unified Logging System）与底层进程链确认：
1. 01:05:16 外部屏幕捕获（Computer Use / `ScreenCaptureKit` / `replayd`）扫描活动应用并注销捕获层；
2. macOS Sequoia 的状态栏（`NSStatusItem`）采用系统控制中心（`ControlCenter`）的进程外场景（`FrontBoardServices` / `FBSScene`）渲染；捕获关闭导致复本场景（`Replicant[1]-Aux[1]-NSStatusItemView`）断开；
3. FrontBoard 客户端抛出 identity 匹配异常，触发 `BSBlockSentinel:FBSWorkspaceScenesClient failed!`；
4. BaseBoard 的 Sentinel 失败处理程序直接向应用主线程注入 `terminate:`；
5. 原 `applicationShouldTerminate:` 无条件同意退出，导致进程被非预期干净关闭。

## 变更

- **显式终止意图守卫（`Sources/RexQuota/App.swift`）**：
  - `AppDelegate` 增加 `userRequestedTermination` 标记与 `willPowerOffNotification` 监听；
  - `applicationShouldTerminate:` 仅在人为点击「退出余量」或系统真正关机/注销时才放行退出；
  - 拦截私有框架层抛出的意外终止动作，返回 `.terminateCancel` 并触发 UI 拓扑自愈。
- **菜单栏场景与子视图隔离（`Sources/RexQuota/Docking.swift`）**：
  - 增加 `validateScreenState()`，在屏幕参数变动及睡眠唤醒时自动检测状态栏按钮窗口连通性，断开时安全重建；
  - 为菜单栏横向条容器视图应用 `autoresizingMask = [.width, .height]`，卸载时递归移除子视图，防止场景复制尺寸错位。
- **显式退出通路（`Sources/RexQuota/Rail.swift`）**：
  - 「退出余量」按钮调用 `AppDelegate.requestUserTermination()` 显式标记人为退出，保证受控退出行为完整。

## 验证

- `QuotaCoreChecks`：13 个 Swift 检查组全部通过。
- `QuotaRuntimeChecks`：钥匙串安全读取、并发访问与 DeepSeek 密钥导入全部通过。
- 原生 Widget 检查（`--verify-widget --demo`）：全量通过，真实拦截并记录了 AppKit 状态栏注销时抛出的虚假终止请求。
- 通用双架构包（`build-release.sh`）：arm64 与 x86_64（Rosetta）切片构建与签名通过。
