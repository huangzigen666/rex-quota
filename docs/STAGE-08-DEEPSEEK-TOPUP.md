# v0.4.4 · DeepSeek 充值入口与公开展示素材

日期：2026-10-18。范围：DeepSeek 充值按钮、公开页视觉素材、公证准备、跨平台任务立项；本机操作。

## DeepSeek 充值按钮

- 位置：点开 DeepSeek 服务后的详情卡；大号余额下方新增「去开放平台充值 ↗」按钮。
- 目标地址：`https://platform.deepseek.com/top_up`。该地址来自 DeepSeek 官方 FAQ（「在线充值：…在「充值」页面使用支付宝/微信进行在线充值」），不是猜测的路径。
- 行为：用 `NSWorkspace.shared.open` 在默认浏览器打开；浏览器已有平台登录态时直接进入自己的账号，登录后扫码支付。
- 失败处理：如果系统拒绝打开（极端环境），详情卡原位显示可复制的手动地址，不静默失败。
- 只给有官方充值页的服务显示按钮：`ProviderLinks.topUpURL(for:)` 目前仅对 `deepseek` 返回地址，其他服务返回 `nil`，避免猜 URL。
- 回归：`QuotaCoreChecks` 新增 provider links 一组；URL 用浏览器 UA 实测返回 200（平台 SPA 入口）。

## 公开展示素材（全部合成数据）

ImageRenderer 不能渲染真实的 behind-window 毛玻璃，也不能渲染 `NSViewRepresentable`（拖动层）。本次为页面新增合成预览：

| 素材 | 内容 |
|---|---|
| `dock-collapsed-light/dark` | 左右贴边收起：两端 14×44 小箭头 |
| `dock-revealed-light/dark` | 点箭头拉出：竖条展开在屏幕右缘 |
| `menubar-light/dark` | 顶部菜单栏图标组 + 点击 DeepSeek 图标后的详情弹层（含充值按钮） |
| `deepseek-detail-light/dark` | DeepSeek 余额 + 充值按钮 |
| `rail-light/dark`、`detail-light/dark` | 两种主题的主竖条与 Antigravity 详情 |

实现：`Sources/RexQuota/Previews.swift` 用真实组件（`QuotaRail(previewSolid:)`、`RailDetails`、`AgentGlyph`）拼合成 mock 桌面 / 菜单栏；`QuotaRail` 增加 `previewSolid` 参数（仅预览用，实机仍走 `DesktopGlass`），并在预览时跳过 `RailDragSurface`。所有数值来自 `QuotaSnapshot.demo`，不含真实账户值。

## 公证：被账号材料阻塞

- 本机只有 `Apple Development` 证书，没有 `Developer ID Application`；无 notarytool 凭据。`scripts/notarize.sh --check` 输出 `NOT_READY`。
- 已交付：`scripts/notarize.sh`（Developer ID + hardened runtime + timestamp 签名 → notarytool submit --wait → staple → spctl 验收 → 重新打包并输出 SHA-256）与 `docs/NOTARIZATION.md`（需要用户提供的证书/凭据与命令）。
- 现状下页面仍保留「未公证、首次右键打开」说明；没有伪造或绕过公证的替代方案。

## 跨平台任务

- 已建 GitHub Issue #1：`跨平台版本：CLI 兼容层 + Windows 托盘（两阶段）`。
- 计划文档：`docs/CROSS-PLATFORM-PLAN.md`。
  - 阶段一：跨平台 CLI 兼容层（`quota read/doctor --json`）、凭据抽象、Windows PATH/子进程适配、CI 双平台矩阵。
  - 阶段二：Windows 托盘 UI（Tauri 2 优先，WinUI 3 备选）、Mica、MSIX/NSIS、Authenticode 签名与真机验收。
- 未开始实现；不在 v0.4.x 内硬移植 `.app`。

## 版本与包

- 0.4.4 / build 8。
- 通用包：`artifacts/RexQuota-v0.4.4-macos-universal.zip`，`lipo` 为 `x86_64 arm64`，`sizeof` 1022223 字节，SHA-256 `e962254c7bc3bb11aa7c6c567563666b81d184e6ff0ffbccded190d099355640`。
- 下载包为 `余量.app`；`minos 14.0`；ad-hoc 签名，`spctl --assess` 为 rejected（Gatekeeper 说明保留）。

## 已运行的检查

- `QuotaCoreChecks`：13 组通过（新增 provider links）。
- `QuotaRuntimeChecks`：通过。
- `node --test Tests/providers.test.mjs`：7 项通过。
- `scripts/build-release.sh`：arm64 原生 + Rosetta x86_64 各自通过 11 项原生窗口检查后再打包。
- 下载 zip 解压后：双架构各跑一遍 11 项检查；写入 quarantine 后 `spctl` 拒绝，移除后正常。
- 站点 `npm run build` 全量封版检查通过（设计 token、书库、在线阅读、站点审计等全部 PASS）。
- 线上读回（2026-10-18，站点 commit `f404979`）：
  - `https://www.huanghao.ink/tools/` → HTTP 200，标题「工具 · 余量 RexQuota · 黄昊」，canonical 为 `https://www.huanghao.ink/tools/`；
  - 首页/作品页导航含「工具」，`sitemap.xml` 与 `llms.txt` 含工具页；
  - 页面同时展示浅色/深色两套主界面、贴边收起/拉出、顶部菜单栏与点击弹层、DeepSeek 充值详情；
  - 12 张工具图全部返回 `image/webp` 200；390 px / 1440 px 下 `scrollWidth == innerWidth`（无横向溢出）；
  - 下载 `RexQuota-v0.4.4-macos-universal.zip` → HTTP 200，SHA-256 `e962254c…355640` 与本地一致，zip 完整性通过；解压后 `余量.app` 双架构分别通过 11 项检查，quarantine 下 `spctl` 拒绝、移除后正常。

## 边界

- 未在真实浏览器里自动点击按钮（GUI 点击无法在本机脚本里断言）；已核验 URL、打开代码路径与失败回退，真实扫码支付需要用户账号。
- 未公证；未做 Windows 实机（无 Windows 环境）。
- 页面截图使用演示数据；真实浅色/深色与玻璃观感仍以本机屏幕为准。
