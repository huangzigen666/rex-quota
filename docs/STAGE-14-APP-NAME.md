# v0.4.9 · 公开包应用名迁移

日期：2026-10-27。范围：公开 zip、安装器、下载页与命名；应用功能代码未改。

## 变更

- 版本：`0.4.9` / build `13`。
- App 包内名称：`余量 AI Quota Monitor.app`；`CFBundleName` 与 `CFBundleDisplayName` 改为 `余量 AI Quota Monitor`。
- Bundle ID 保持 `local.rex.quota.preview`，可执行文件保持 `RexQuota`，签名身份不变。
- 公开包：`artifacts/AI-Quota-Monitor-v0.4.9-macos-universal.zip`，2,938,501 bytes，SHA-256 `d915827867ee42b023a425dbbaa30c287ac7c26e7d3d60c6df11c9df7ab12f5f`。
- 安装器默认安装到 `~/Applications/余量 AI Quota Monitor.app`；同一安装目录下的旧 `余量.app` 在安装成功后迁移到新名称，安装失败时恢复旧名。
- 安装器 SHA-256：`37c834cfc5858282ef59130cfe4821b439cc7020b0c26705df88023eb2f0a010`；网站 `public/install-rexquota.sh` 与源脚本逐字节一致。

## 验证

- `zsh scripts/build-release.sh` 成功；通用二进制 `x86_64 arm64`，Apple Development 稳定签名。
- arm64 原生与 Rosetta x86_64 的 widget 检查均通过；构建日志中的 spurious termination 警告由守卫拦截，未导致失败。
- zip 解包后为 `余量 AI Quota Monitor.app`；`CFBundleShortVersionString=0.4.9`、`CFBundleVersion=13`。
- `bash -n scripts/install.sh` 通过。
- `node --test Tests/installer.test.mjs`：13 项通过、1 项跳过（`REXQUOTA_TEST_NETWORK=1` 的公网测试）；包含旧名迁移与迁移失败回滚。
- `codesign --verify --deep --strict` 对构建 App 与 zip 内 App 通过。

## 线上验证（2026-10-27）

- 网站提交 `1d49ce6` 部署后，`/tools/` 已显示 v0.4.9、新 zip 名与 SHA-256；旧 zip 保留可回退。
- `GET /downloads/AI-Quota-Monitor-v0.4.9-macos-universal.zip`：HTTP 200、2,938,501 bytes、SHA-256 `d915827867ee42b023a425dbbaa30c287ac7c26e7d3d60c6df11c9df7ab12f5f`，与本地一致。
- `GET /install-rexquota.sh`：与源脚本逐字节一致，SHA-256 `37c834cfc5858282ef59130cfe4821b439cc7020b0c26705df88023eb2f0a010`。
- `REXQUOTA_TEST_NETWORK=1 node --test Tests/installer.test.mjs`：14/14 通过，含真实 HTTPS 下载与隔离安装。

## 边界

- 未做 Apple 公证；首次打开仍按右键「打开」。
- 旧名迁移只检查同一安装目录；若旧 App 在 `/Applications` 而安装器使用默认 `~/Applications`，需用 `--dir /Applications` 才会迁移该目录内的旧名。
