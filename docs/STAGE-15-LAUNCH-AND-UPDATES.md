# v0.5.0 · 登录启动与自动更新设置

日期：2026-10-27。版本：0.5.0 / build 14。范围：设置窗口、登录项、更新检查/下载/校验、退出时安装、下载页与清单。

## 功能

- 「余量 · 设置」新增：
  - 登录时自动启动：应用管理 `~/Library/LaunchAgents/local.rex.quota.login.plist`；已有登录项保持开启，不重复安装。
  - 自动更新：启动后延迟检查、每日检查；发现新版本自动下载并校验，退出余量时安装；不强制重启。
  - 手动「检查更新」、当前版本/build、状态与「退出并安装」入口。
- 更新清单：`https://www.huanghao.ink/downloads/ai-quota-monitor/latest.json`。
- 更新包只接受：HTTPS/清单 SHA-256 与大小匹配、bundle ID/版本/build 匹配、代码签名有效且 TeamIdentifier 与当前 App 相同（`MS5XU6JBSM`）。
- 安装复用 `scripts/install.sh` 的内部 `--archive/--sha256/--expected-version/--wait-pid` 模式；保留旧名迁移和失败回滚。

## 关键实现

- 新增 `Sources/RexQuota/LoginItemManager.swift`：LaunchAgent 原子写入、`.bak-YYYYMMDD` 快照、launchctl bootstrap/bootout；仅在 `/Applications` 或 `~/Applications` 下管理登录项，避免测试副本改写真实登录项。
- 新增 `Sources/QuotaCore/UpdateManifest.swift`：清单结构、版本比较、minOS 校验（可测试）。
- 新增 `Sources/RexQuota/UpdateController.swift`：清单请求、下载、SHA-256、解压、签名/TeamIdentifier 校验、暂存、退出时 helper。
- `Sources/RexQuota/App.swift`：`automaticUpdates` 偏好（旧 JSON 兼容）、启动更新控制器、设置窗口自检、退出时准备安装；终止改为同步 `terminateNow`，避免 AppKit 嵌套事件循环阻塞。
- `Sources/RexQuota/Settings.swift`：统一设置窗口。
- `scripts/install.sh`：archive 模式/等待 PID/版本覆盖；构建脚本把 installer 放入 App Resources。
- 网站：`public/downloads/ai-quota-monitor/latest.json`、0.5.0 zip、installer、下载页常量与说明。

## 验证

- `swift build`、`swift run QuotaCoreChecks`（14 组）、`swift run QuotaRuntimeChecks` 通过。
- `--verify-settings-window`：PASS，460×760。
- `--verify-login-plist`：PASS。
- 安装到 `/Applications/余量 AI Quota Monitor.app` 后实测：
  - 登录项初始 `enabled=true canManage=true`；
  - 关闭后 plist 删除；重新开启后 plist 恢复并指向当前 App；
  - `launchctl` kickstart 后 last exit code 0。
- `node --test Tests/installer.test.mjs`：17 通过、1 跳过（公网网络测试），包含 archive、wait-pid、旧名迁移与回滚。
- 隔离更新链路：0.5.0 临时 App → 本地 feed 提供 0.5.1 → 下载/SHA/TeamIdentifier/退出安装 → 临时 App 版本变为 0.5.1，签名校验通过。
- 公开包：`AI-Quota-Monitor-v0.5.0-macos-universal.zip`，3,126,552 bytes，SHA-256 `c0c5da55c6b53439b7b7f6f4ddb4dadcc9e2e749f54e5d9f6dde902ffc31d221`。

## 线上验证（2026-10-27）

- 网站提交 `b0482df` 部署后，`/tools/` 显示 v0.5.0、新 zip 名、哈希与登录/自动更新说明。
- `https://www.huanghao.ink/downloads/ai-quota-monitor/latest.json` 返回 200，version/build/url/sha256/size 与本地一致。
- `GET /downloads/AI-Quota-Monitor-v0.5.0-macos-universal.zip`：HTTP 200、3,126,552 bytes、SHA-256 `c0c5da55c6b53439b7b7f6f4ddb4dadcc9e2e749f54e5d9f6dde902ffc31d221`。
- 线上 `/install-rexquota.sh` 与源脚本逐字节一致；`REXQUOTA_TEST_NETWORK=1 node --test Tests/installer.test.mjs`：18/18 通过。
- GitHub Release `v0.5.0` 的 zip 资产 digest 与本地一致。

## 边界

- 0.4.9 没有更新器，必须手动安装 0.5.0 一次；0.5.1+ 才能由应用内更新。
- 未做 Apple 公证；只信任同 TeamIdentifier 签名，不把 `spctl` 拒绝当失败。
- 登录项使用 LaunchAgent，在系统「允许在后台」显示，不是「登录时打开」列表；这是为兼容 `/Applications` 与 `~/Applications` 安装位置。
- 自动更新只在用户退出时安装；系统关机不安装，pending 保留到下次启动。
- 自动更新从 0.5.0 起才可用；0.4.9 不能自动升级，需手动安装一次。
