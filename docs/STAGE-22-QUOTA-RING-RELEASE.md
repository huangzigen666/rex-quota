# v0.5.8 / build 22 · A「余量环」发布记录

状态：签名通用候选包已冻结，已于 2026-11-23 通过官网三渠道发布并完成隔离回验。

## 来源与分发

- 构建源提交：`0383cfdaaf3f230d5b9f59b70d495f2a861b526d`；图标与来源见 [ASSETS.md](ASSETS.md)。包含 A「余量环」缎金稿，应用标识与菜单栏服务图标不变。
- 冻结产物：`AI-Quota-Monitor-v0.5.8-macos-universal.zip`（`v058-icon-rc1`），2,743,935 字节，SHA-256 `d7d7d7518d947071f2330d151a33f854ebd41d6d49bd0fe9683e3e94f16e8301`。
- 此文档所在的分发同步提交在构建完成后更新 `scripts/install.sh` 的版本与 ZIP 哈希。同步后脚本 SHA-256：`e3aae4ef2a6682d2152752b7664ae80dd4492784f55934129142b1325364bf4b`。冻结 ZIP 不重打；其包内助手是构建时的脚本快照，使用显式本地归档、目标版本与 SHA-256，不下载默认包。

## 已验收及待验

- `scripts/build-release.sh --candidate v058-icon-rc1`：arm64 原生和 Rosetta x86_64 隔离界面检查通过。独立解包得到 `余量 AI Quota Monitor.app`，版本 `0.5.8 / 22`，标识 `local.rex.quota.preview`，双架构严格验签与签名团队 `MS5XU6JBSM` 核对通过。解码的 10 个图标表示均含透明通道（16–1024 px），macOS 从实际解包路径读取到缎金 Q。
- `bash -n scripts/install.sh` 通过；`Tests/installer.test.mjs` 使用同一冻结 ZIP：23 通过、1 跳过（公网 HTTPS）。包括坏哈希和签名拒绝、同目录运行保护、临时目录安装和替换失败回滚。
- 官网切换前需验证正式签名 build 21 使用原助手，在隔离环境拒绝坏哈希并正确退出安装 build 22；核对旧包或新包的磁盘结果和测试偏好，不以退出码代替磁盘检查。上线后需从正式域名回验下载 ZIP、终端脚本、默认 `latest.json`，并补做正式 HTTPS 退出升级。未验证 Intel 真机、真实账户、定时调度或 Apple 公证。上述官网切换前与上线后回验已于 2026-11-23 完成，见下节。
- 保留 v0.5.7 的版本化 ZIP。回退工具页、脚本和清单不等于让已安装或已暂存 build 22 的客户端自动降级。

## 官网发布与隔离生产实测（2026-11-23）

网站生产提交 `bba32f1`（前序 `fb6501f` 为 v0.5.7）。Vercel Production 部署状态 Ready，GitHub 部署记录 SHA 与生产提交一致。三渠道状态：

| 渠道 | 正式状态 |
|---|---|
| 官网下载 | [工具页](https://www.huanghao.ink/tools/) 提供 `AI-Quota-Monitor-v0.5.8-macos-universal.zip`，2,743,935 字节，SHA-256 `d7d7d7518d947071f2330d151a33f854ebd41d6d49bd0fe9683e3e94f16e8301`。 |
| 终端安装 | [`install-rexquota.sh`](https://www.huanghao.ink/install-rexquota.sh) 固定下载该 ZIP。正式脚本 SHA-256 `e3aae4ef2a6682d2152752b7664ae80dd4492784f55934129142b1325364bf4b`；本地源码与该正式脚本逐字节一致，本次未执行公网安装器。 |
| 应用内升级 | 默认 [HTTPS 清单](https://www.huanghao.ink/downloads/ai-quota-monitor/latest.json) 指向该 ZIP；清单为 schema 1、version 0.5.8、build 22、minOS 14.0，未写 `publishedAt`。 |

2026-11-23，在隔离 Seatbelt 沙箱（macOS 26.6.2 / arm64；宿主 Home 与 `/Applications` 读取隔离，写入限定测试目录与系统临时路径）中，原签名 v0.5.7 / build 21 通过 `--verify-update-flow` 使用默认 `www.huanghao.ink` HTTPS 清单。沙箱内 DNS 不可用，出网仅经本机代理 `127.0.0.1:7892`。原包内助手完成退出安装，磁盘上的 App 为 v0.5.8 / build 22，与独立解包的冻结 ZIP 树逐文件一致（13 个条目）；arm64/x86_64 严格验签通过，团队 `MS5XU6JBSM`。测试偏好不变，无 `RexQuota` 测试进程残留，新版未启动；宿主上运行中的余量未被退出或替换。

此次实测不覆盖定时调度、真实账户、Intel 真机或 Apple 公证。v0.5.7 的版本化 ZIP 仍可下载。回退工具页、脚本和清单不等于让已安装或已暂存 build 22 的客户端自动降级；需另备可验证的签名修复包或手动回退路径。
