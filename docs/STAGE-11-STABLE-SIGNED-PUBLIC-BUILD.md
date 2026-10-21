# v0.4.6 · 公开下载包改用稳定签名

日期：2026-10-21。范围：`/Users/huanghao/Developer/rex-quota` 与 `codex-workspace/website` 的下载页；本机构建、发布与线上读回。

## 背景

v0.4.5 修好了「DeepSeek 余额不刷新」，并发现第二层问题：DeepSeek 密钥存在登录钥匙串，钥匙串条目的 partition 绑定 App 的代码身份；ad-hoc 签名每次重建都会换 cdhash，旧密钥在下次构建后就不可读。v0.4.5 已让**本机构建**优先使用稳定签名身份，但当时公开 zip 仍保持 ad-hoc，以便不改变分发语义——结果是公开用户每次升级仍要重存一次密钥。用户于 2026-10-21 确认接受用本机 Apple Development 证书签公开发布包，因此 v0.4.6 把公开 zip 也切到同一稳定身份。

## 变更

- `scripts/build-release.sh`：zip 内的 `余量.app` 不再固定 ad-hoc 重签；与本地 artifacts 包一样使用 `scripts/signing-identity.sh` 选出的稳定身份（Developer ID → Apple Development → ad-hoc 回退）。
- 版本 0.4.6 / build 10；重新构建通用（arm64 + x86_64）应用包与公开 zip，下载页同步更新版本、SHA-256、大小与升级说明。
- 未改任何额度读取、凭据存储与 UI 逻辑；v0.4.5 的密钥导入、旧值提示与连接设置窗口保持不变。

## 验证

- `scripts/build-release.sh`：arm64 原生与 Rosetta x86_64 各跑 11 项原生窗口检查通过；`lipo -info` 为 `x86_64 arm64`。
- `codesign -dvvv`：本地包与 zip 内 `余量.app` 均为 `Apple Development: huanghao9024@outlook.com (FV7A3JD34A)`，`codesign --verify --deep --strict` 通过；`spctl --assess` 仍为 rejected（未公证，首次打开说明不变）。
- 钥匙串 partition 仍为 `teamid:MS5XU6JBSM`：证书续期但团队不变时，已保存的密钥仍可读取；只有换团队/证书身份时才需要重存一次。
- 公开包：`RexQuota-v0.4.6-macos-universal.zip`，1,047,283 字节（页面 1023 KB），SHA-256 `5919454fa3ec9226fa9518d80402e117ee530142313157415f59f2c2900daf88`。
- 下载页 `npm run check` 封版通过；推送后 Vercel 自动部署，线上读回：`/tools/` 为 v0.4.6、SHA-256 与包一致，`/downloads/RexQuota-v0.4.6-macos-universal.zip` 返回 200（1,047,283 字节）且哈希一致；下载后 `ditto` 解压、`codesign --verify --deep --strict` 通过。
- `main` 推送触发的 GitHub Actions（macOS app checks、portable ubuntu/macos/windows、windows compiled CLI）全部通过。

## 边界

- Apple Development 证书用于公开分发不是 Apple 推荐的正式方式（应为 Developer ID + 公证）；本机目前没有 Developer ID，`spctl` 仍拒绝、首次打开仍需右键 →「打开」。拿到 Developer ID 后 `scripts/signing-identity.sh` 会优先使用它，公开包无需再改。
- 从 v0.4.5 及更早（ad-hoc）升级到本版的用户仍需重存一次 DeepSeek 密钥；页面升级说明已写明。之后的版本升级不会因签名变化而丢密钥。
- 未验证长期运行、睡眠唤醒、钥匙串锁定；未改自启动与网络设置。

## 官方依据

- [Apple Code Signing Guide](https://developer.apple.com/library/archive/documentation/Security/Conceptual/CodeSigningGuide/Introduction/Introduction.html)
- [Notarizing macOS software before distribution](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
