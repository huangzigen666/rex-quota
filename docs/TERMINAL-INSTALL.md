# 余量终端安装

当前安装器针对 macOS 14+ 的余量 App，兼容 Apple Silicon 和 Intel；不安装实验性的额度查询 CLI。

## 单条命令

```bash
curl -fsSL https://www.huanghao.ink/install-rexquota.sh | bash
```

默认写入 `~/Applications/余量 AI Quota Monitor.app`，无需 sudo。安装后：

```bash
open "$HOME/Applications/余量 AI Quota Monitor.app"
```

此 URL 是正式安装入口。也可在源码仓库中审阅和运行：

```bash
bash scripts/install.sh --help
bash scripts/install.sh
```

可用 `--dir /绝对路径` 指定有写入权限的安装目录。用户已在 `/Applications` 安装时，可下载脚本后运行 `bash install-rexquota.sh --dir /Applications`；先退出余量。

## 行为

- 当前公网安装器固定下载 v0.5.8 / build 22 的正式通用包；执行 SHA-256、应用标识、版本与严格签名校验后再写入安装目录。
- v0.5.8 的 `Resources/install.sh` 是构建时的脚本快照，仅供应用内更新调用。它要求 `--archive`、`--sha256` 和 `--expected-version`，并验证签名团队；缺少参数时不会下载或安装，默认下载 pin 在此模式下不生效。手动使用 ZIP 时，将 App 拖到应用程序目录。从 v0.5.7 升级时仍由旧版包内助手执行退出安装，请先退出其他正在运行的余量副本。见 [v0.5.8 发布记录](STAGE-22-QUOTA-RING-RELEASE.md)。
- 默认不需要管理员权限、不自动打开应用、不改登录项；应用仍未做 Apple 公证，不自动移除 quarantine 或修改系统安全设置。
- 拒绝覆盖软链接或其他应用；同目录安装使用锁避免并发替换。只有当余量从待替换的安装目录运行时才会拒绝安装——从其他目录运行的副本不影响本目录的安装。
- 同一安装目录下的旧名「余量.app」会在安装成功后迁移到「余量 AI Quota Monitor.app」；安装失败时恢复旧名。
- 将新 App 暂存到目标目录所在文件系统，已有 App 在替换失败时恢复；用户缓存、偏好和钥匙串不在安装器写入范围。

## 验证与发布

```bash
bash -n scripts/install.sh
node --test Tests/installer.test.mjs
```

真实包测试需要 macOS 和本地 `artifacts/AI-Quota-Monitor-v0.5.5-macos-universal.zip`，可通过 `REXQUOTA_TEST_ARCHIVE` 指向同一已验证发布包。测试仅安装到随机临时目录。测试中的网络故障、坏哈希、签名失败、旧名迁移、archive 模式、wait-pid 和最终 rename 失败用于检验旧版保留与回滚，实际下载和生产执行另行记录。

安装器真源为 `rex-quota/scripts/install.sh`，发布时逐字节复制到网站的 `public/install-rexquota.sh`。以后发新版本必须同步安装器中的版本与 SHA-256，并核对下载页、实际发布包和脚本 pin 一致。未发布前不将上述公网命令标为已可用。

### v0.5.8 / build 22 正式渠道（2026-11-23）

网站生产提交 `bba32f1`。三个渠道均指向 v0.5.8 / build 22 的通用包 `AI-Quota-Monitor-v0.5.8-macos-universal.zip`（2,743,935 字节，SHA-256 `d7d7d7518d947071f2330d151a33f854ebd41d6d49bd0fe9683e3e94f16e8301`）：

- **官网下载**：[工具页](https://www.huanghao.ink/tools/) 显示 v0.5.8 / build 22、文件大小与 SHA-256。
- **终端安装**：[公网脚本](https://www.huanghao.ink/install-rexquota.sh) 的 SHA-256 为 `e3aae4ef2a6682d2152752b7664ae80dd4492784f55934129142b1325364bf4b`，与本地 `scripts/install.sh` 逐字节一致。本轮只读取并比对脚本，未执行公网终端安装。
- **应用内升级**：2026-11-23，在隔离 Seatbelt 沙箱（macOS 26.6.2 / arm64）中，原签名 v0.5.7 / build 21 通过 `--verify-update-flow` 使用默认 `www.huanghao.ink` HTTPS 清单（沙箱内 DNS 不可用，出网经本机代理），调用原 v0.5.7 包内助手退出安装。磁盘上的 v0.5.8 / build 22 与独立下载的冻结 ZIP 解包树逐文件一致；arm64/x86_64 严格验签均通过（团队 `MS5XU6JBSM`），测试偏好不变，无残留进程。新版未启动；未测试定时调度、真实账户、Intel 真机或 Apple 公证。宿主上运行中的余量未被替换或退出。
- **清单**：`latest.json` 为 schema 1、version 0.5.8、build 22、minOS 14.0，未写 `publishedAt`。

状态：`DEPLOYED_VERIFIED`（生产域名页面、脚本字节、清单与 ZIP 哈希；应用内 HTTPS 退出升级）。v0.5.7 的版本化 ZIP 仍保留并可下载。

### v0.5.7 / build 21 正式渠道（2026-11-22）

网站生产提交 `fb6501f`。三个渠道均指向 v0.5.7 / build 21 的通用包 `AI-Quota-Monitor-v0.5.7-macos-universal.zip`（rc3，3,139,920 字节，SHA-256 `3864bfaa325097edc1871c2451271d5d06f8750680dfe996da569492034ad87f`）：

- **官网下载**：[工具页](https://www.huanghao.ink/tools/) 提供 ZIP 下载和正式终端安装入口。
- **终端安装**：[公网脚本](https://www.huanghao.ink/install-rexquota.sh) 的 SHA-256 为 `763b637f310df481f878f0f7b6511a522c4265a7a32eb92deb4ea5bd4b70ea77`，与本地同步后的 `scripts/install.sh` 逐字节一致。本轮只读取并比对脚本，未执行公网终端安装。
- **应用内升级**：2026-11-22T18:20:17Z，在隔离 Tart 虚拟机（macOS Sonoma 14.8.7 / arm64，Gatekeeper 与 SIP 开启，无宿主目录挂载）中，原签名 v0.5.6 / build 20 通过 `--verify-update-flow` 使用默认 `www.huanghao.ink` HTTPS 清单，调用旧助手退出安装。磁盘上的 v0.5.7 / build 21 与独立下载的 rc3 解包树逐文件一致；arm64/x86_64 严格验签均通过（团队 `MS5XU6JBSM`），测试偏好值不变，无残留进程。新版未启动；未测试定时调度、真实账户、Intel 真机或 Apple 公证。见[阶段验收及首次本地失败记录](STAGE-21-LOCAL-CANDIDATE.md)。

### 历史测试结果（2026-10-21）

`REXQUOTA_TEST_NETWORK=1 node --test Tests/installer.test.mjs`：12/12 通过，含真实 HTTPS 下载及隔离安装；签名检查在可访问系统信任链的正常权限环境执行。失败注入覆盖网络、哈希、签名与最终替换；真实 App 和缓存未被测试修改。安装成功分支曾暴露 EXIT trap 在 main 返回后读取已失效局部变量的问题，已用 main 内显式成功退出修复，并由首次安装和升级测试验证。

安装目标是测试临时目录；测试对“正在运行的 App”的探测做隔离替身，未退出或替换用户真实运行的余量。用户随后明确授权“现在发布到现有下载页”；线上脚本、页面和隔离执行的回验结果另记于下方。

### 公网发布回验

- 源码提交 `8ff674bfe9fe8463ba45487a08af2ac2ae0d3e91`；网站提交 `980b4d7f1225d357d009403fd3b403323b77a083`。原自动部署没有生成任务，使用 Vercel 已有项目 `prj_Inbk9wy7hA95Lgadpx7XUOg1f6QM` 的已有部署发起 `withLatestCommit` 重建，未改项目设置或创建新项目。
- 新部署 `dpl_S6fKv8Ua66PzxYGoUVVSryhcMCTo` 为 production / READY，Git SHA 与上述网站提交一致，aliases 含 `www.huanghao.ink`。正式 `/tools/` 已包含可见的一行安装命令和默认安装路径。
- 正式 `/install-rexquota.sh` 下载后与源脚本逐字节相同，SHA-256：`bffa745dc4f437ee6d256b05c50b0e8d8eda32e017a24a0e1cbb2f3f2e8cc5eb`。
- 2026-10-21T14:59:52Z 实际执行完整公网 `curl … | bash`，HOME 与运行进程探测隔离到临时测试环境；真实网络下载、SHA、签名、版本、图标及临时文件清理检查通过，退出码 0，安装版本 0.4.7。收据为本地 `evidence/terminal-install-release/receipt.json`。未启动 App，未替换用户实际安装。

状态：`DEPLOYED_VERIFIED`（部署身份、HTTP 正文、脚本字节和公网隔离安装）。页面新增区块未另做生产截图验收，不据此声称视觉已验收。

### v0.4.9 命名迁移（2026-10-27）

- 版本 0.4.9/build13；公开包 `AI-Quota-Monitor-v0.4.9-macos-universal.zip`，2,938,501 bytes，SHA-256 `d915827867ee42b023a425dbbaa30c287ac7c26e7d3d60c6df11c9df7ab12f5f`。
- zip 内 App 为 `余量 AI Quota Monitor.app`；Bundle ID `local.rex.quota.preview` 与可执行文件 `RexQuota` 未变。
- 安装器默认 `~/Applications/余量 AI Quota Monitor.app`，同目录旧 `余量.app` 在成功后迁移、失败时恢复；安装器 SHA-256 `37c834cfc5858282ef59130cfe4821b439cc7020b0c26705df88023eb2f0a010`。
- `bash -n scripts/install.sh` 通过；`node --test Tests/installer.test.mjs`：13 通过、1 跳过（需 `REXQUOTA_TEST_NETWORK=1` 的公网测试），含旧名迁移与迁移失败回滚用例。
- 线上验证：页面已显示 v0.4.9；zip HTTP 200、2,938,501 bytes、哈希与本地一致；安装器与源脚本逐字节一致；`REXQUOTA_TEST_NETWORK=1` 公网隔离安装 14/14 通过。未做 Apple 公证。

### v0.5.0 登录启动与自动更新（2026-10-27）

- 版本 0.5.0/build14；公开包 `AI-Quota-Monitor-v0.5.0-macos-universal.zip`，3,126,552 bytes，SHA-256 `c0c5da55c6b53439b7b7f6f4ddb4dadcc9e2e749f54e5d9f6dde902ffc31d221`。
- 设置窗口「余量 · 设置」新增「登录时自动启动」和「自动更新」；自动更新检查/下载后，在退出余量时安装，不强制重启。
- 自动更新清单：`https://www.huanghao.ink/downloads/ai-quota-monitor/latest.json`；只接受同一 TeamIdentifier 的签名包，0.4.9 需手动安装 0.5.0 一次后才能自动更新。
- 安装器新增内部 `--archive/--sha256/--expected-version/--wait-pid`；公开默认行为不变。安装器 SHA-256 `ffa24a3851cb70806ff8117afb124c5f542fe9a90b4c53a26bb7be572dd79472`。
- `node --test Tests/installer.test.mjs`：17 通过、1 跳过（公网网络测试）；含 archive、wait-pid、旧名迁移和回滚。
- 隔离的 0.5.0 → 0.5.1 本地更新测试：下载、SHA、TeamIdentifier、退出安装均通过，安装后版本为 0.5.1。
- 线上验证：页面已显示 v0.5.0；`latest.json`、zip（3,126,552 bytes、哈希一致）与安装器均 200/字节一致；`REXQUOTA_TEST_NETWORK=1 node --test Tests/installer.test.mjs` 18/18 通过。GitHub Release `v0.5.0` 资产 digest 一致。
