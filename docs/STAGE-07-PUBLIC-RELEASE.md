# v0.4.3 · 平台核验与公开发布

日期：2026-10-18。范围：平台兼容性核验、通用二进制打包、公开下载页；本机操作，未安装自启动。

## Windows 核验结论

**不能用。** 现有「余量」是原生 macOS 应用，不是可直接移植的脚本或网页；Windows 上既没有可运行的构建产物，也没有能承载它的运行时。

已执行的检查：

| 检查 | 结果 |
|---|---|
| 二进制格式（`file`） | Mach-O 64-bit executable（Apple 平台，不是 PE/COFF） |
| 链接框架（`otool -L`） | AppKit、SwiftUI、Security、LocalAuthentication、CFNetwork、ImageIO、CoreGraphics、CoreFoundation、Combine |
| `Package.swift` | 声明 `platforms: [.macOS(.v14)]`，无 Windows target |
| 源码导入扫描 | `AppKit` / `SwiftUI` / `Security` / `LocalAuthentication` / `CFNetwork` / `ImageIO` / `CoreGraphics` 均为 Apple 平台框架 |
| Windows 交叉构建 | `swift build --triple x86_64-unknown-windows-msvc` → `unable to resolve run destination platform: 'windows'` |
| Windows SDK | `swift sdk list` 无 Swift SDK；Xcode 仅安装 Apple 各平台 SDK |
| Windows 运行环境 | 本机未安装 Wine / CrossOver / Parallels / VMware / UTM / VirtualBox，无法现场跑 .exe 对照 |
| 应用打包 | 产物是 `.app` bundle + `Info.plist`，脚本用 `codesign`、`.app` 目录和 `zsh`，没有 `.exe` / MSIX |

即使补齐 Windows 工具链，下面这些平台依赖也必须重写：

1. **界面与系统集成**：`NSStatusBar` 菜单栏、`NSVisualEffectView` 毛玻璃、`NSPanel` / `NSPopover`、`NSWorkspace` 睡眠唤醒通知都是 AppKit API；Windows 对应的是通知区域图标、Acrylic/Mica、Win32 窗口与电源事件。
2. **凭据**：`SecItemCopyMatching`、`SecKeychain*`、`LAContext` 是 macOS 钥匙串与本地认证；Windows 需要 Credential Manager + DPAPI，或改用不落盘的会话内存方案。
3. **子进程与文件语义**：代码用 `#!/bin/sh` 守卫脚本、`chmod 0o700`、`:/opt/homebrew/bin:/usr/bin` 的 `:` 分隔 PATH、`/dev/null` 和 POSIX 权限；Windows 需要 `;` PATH、`PATHEXT`、`.cmd/.exe`、ACL，且没有 `/bin/sh`。
4. **核心模块也非纯跨平台**：`QuotaCore` 引入 `CoreGraphics`（`CGRect`）和 `CoreFoundation`（`CFGetTypeID`），`QuotaRuntime` 引入 Security/LocalAuthentication/CFNetwork，不能原样编译到 Windows。
5. **分发**：macOS 用 ad-hoc `codesign` + Gatekeeper；Windows 需要 Authenticode 签名与 `.exe/msix` 安装器。

可选路线（未实施，按需求另立任务）：

- **A. 跨平台托盘重写**（Tauri 或 WinUI 3）：复用 `Sources/QuotaCore` 的额度语义与解析测试（需先去掉 Apple-only 导入），Windows 端用 Credential Manager，macOS 端继续原生；UI 与毛玻璃需两套实现。
- **B. 仅 CLI 的跨平台伴随工具**：Node/Go 读取同样来源并输出 JSON，Windows 用户可自行接入；不含菜单栏 UI。
- 现有 `.app` 无法通过 Wine 稳定运行 SwiftUI + 钥匙串 + 菜单栏组合，不作为正式方案。

## Intel / Apple Silicon 与下载包

- `scripts/build-release.sh` 使用 `swift build --arch arm64 --arch x86_64` 构建通用二进制，产物 `lipo -info` 为 `x86_64 arm64`。
- arm64 原生与 Rosetta x86_64 分别跑 `--verify-widget --demo`，11 项 AppKit 检查各自通过；对应也可在 Intel Mac 上原生运行。
- 打包 `artifacts/RexQuota-v0.4.3-macos-universal.zip`，附 SHA-256；zip 解压后为 `余量.app`。
- 签名仅有 Apple Development 证书，无 Developer ID、未公证：`spctl --assess` 为 `rejected`，首次打开需右键 →「打开」，或在终端移除 quarantine。公开页据此给出说明。

## 公开下载页

- 页面：`https://www.huanghao.ink/tools/`（站点仓库 `codex-workspace/website/app/tools/page.tsx`）。
- 静态资源：`public/tools/*.webp`（演示数据截图，未使用真实账户值）、`public/downloads/RexQuota-v0.4.3-macos-universal.zip`。
- 页面明确写出：macOS 14+、通用包、未公证、Windows 暂不支持、数据来源与边界。
- 站点构建通过 `npm run build` 的封版检查后部署；线上已读回：
  - `https://www.huanghao.ink/tools/` → HTTP 200，标题「工具 · 余量 RexQuota · 黄昊」，canonical 为 `https://www.huanghao.ink/tools/`；
  - 首页与作品页导航出现「工具」链接，`sitemap.xml` 包含 `/tools/`，`llms.txt` 包含工具页索引；
  - `https://www.huanghao.ink/downloads/RexQuota-v0.4.3-macos-universal.zip` → HTTP 200，下载后 SHA-256 与本地 `f1d6c609…2211ec` 一致，zip 完整性检查通过（解压为 `余量.app`）；
  - 桌面 1440 px 与手机 390 px（CDP 设备模拟）截图已查看：无横向溢出，深浅主题分别显示对应截图。

## 边界

- 未在真实 Windows 机器或 VM 上做运行验证（本机无 Windows 环境）；结论来自产物格式、平台 API、工具链与构建失败证据，属于“不可运行”的强证据，但不是 Windows 实机测试。
- 未做 Apple 公证；未购买 Developer ID。正式大规模分发前建议补齐签名与公证。
- macOS 14 为声明的最低版本，本机只在当前系统验证；旧系统兼容性未实测。
