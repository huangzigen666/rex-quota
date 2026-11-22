# v0.5.8 / build 22 · A「余量环」发布候选

状态：签名通用候选包已冻结，官网切换前仍需独立的应用内退出升级实测。此记录不表示官网已发布。

## 来源与分发

- 构建源提交：`0383cfdaaf3f230d5b9f59b70d495f2a861b526d`；图标与来源见 [ASSETS.md](ASSETS.md)。包含 A「余量环」缎金稿，应用标识与菜单栏服务图标不变。
- 冻结产物：`AI-Quota-Monitor-v0.5.8-macos-universal.zip`（`v058-icon-rc1`），2,743,935 字节，SHA-256 `d7d7d7518d947071f2330d151a33f854ebd41d6d49bd0fe9683e3e94f16e8301`。
- 此文档所在的分发同步提交在构建完成后更新 `scripts/install.sh` 的版本与 ZIP 哈希。同步后脚本 SHA-256：`e3aae4ef2a6682d2152752b7664ae80dd4492784f55934129142b1325364bf4b`。冻结 ZIP 不重打；其包内助手是构建时的脚本快照，使用显式本地归档、目标版本与 SHA-256，不下载默认包。

## 已验收及待验

- `scripts/build-release.sh --candidate v058-icon-rc1`：arm64 原生和 Rosetta x86_64 隔离界面检查通过。独立解包得到 `余量 AI Quota Monitor.app`，版本 `0.5.8 / 22`，标识 `local.rex.quota.preview`，双架构严格验签与签名团队 `MS5XU6JBSM` 核对通过。解码的 10 个图标表示均含透明通道（16–1024 px），macOS 从实际解包路径读取到缎金 Q。
- `bash -n scripts/install.sh` 通过；`Tests/installer.test.mjs` 使用同一冻结 ZIP：23 通过、1 跳过（公网 HTTPS）。包括坏哈希和签名拒绝、同目录运行保护、临时目录安装和替换失败回滚。
- 官网切换前需验证正式签名 build 21 使用原助手，在隔离环境拒绝坏哈希并正确退出安装 build 22；核对旧包或新包的磁盘结果和测试偏好，不以退出码代替磁盘检查。上线后需从正式域名回验下载 ZIP、终端脚本、默认 `latest.json`，并补做正式 HTTPS 退出升级。未验证 Intel 真机、真实账户、定时调度或 Apple 公证。
- 保留 v0.5.7 的版本化 ZIP。回退工具页、脚本和清单不等于让已安装或已暂存 build 22 的客户端自动降级。
