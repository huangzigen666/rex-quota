# v0.4.7 · 暖橙圆表盘应用图标

日期：2026-10-21。用户已通过 04B2，并明确授权图标集、构建接入、v0.4.7 发布和下载页更新。

## 范围

- `packaging/AppIcon.png`：1024 px 透明母图；`icon-reference-04B2.png`：获批展示原图。透明提取使用内置 image_gen，尺寸转换使用 macOS sips。
- `scripts/build-icons.sh`：生成完整十个 1× / 2× 图标表示与 `.icns`；本地和通用构建都在签名前嵌入 `Contents/Resources/AppIcon.icns`。
- `packaging/Info.plist`：`CFBundleIconFile = AppIcon.icns`，版本 0.4.7 / build 11。
- 下载页新增应用图标，更新版本、大小、SHA-256 和图标说明。功能代码、凭据逻辑、服务菜单栏标识未改。

## 发布前判别检查与结果

1. **尺寸遗漏／无 Alpha**：`iconutil` 从实际 `.icns` 反解；十个 PNG 的 IHDR 尺寸和 RGBA 类型逐项校验通过，覆盖 16–1024 px。
2. **plist 指向未打包资源**：检查实际应用 bundle 中版本、build、资源文件，并比较 `.icns` 字节。通过。
3. **系统仍使用通用图标**：`swift scripts/verify-app-icon.swift` 通过 `NSWorkspace.icon(forFile:)` 解析实际 `.app`，保存 256 px 原生渲染，目视确认是新表盘。脚本必须使用绝对路径；相对路径会得到通用文件图标，已修正校验脚本。
4. **架构／签名破损**：本地构建通过；通用构建为 x86_64 + arm64，两个架构的合成原生窗口检查均正常退出；`codesign --verify --deep --strict` 与 ZIP 完整性检查通过。签名团队仍为 `MS5XU6JBSM`，Apple Development 身份与上一版一致。
5. **网页或文件错配**：下载页 `npm run check` 完整封版通过；Chrome 桌面及 390×844 视口目视确认新图标、版本、链接和校验值，移动布局无可见横向溢出。线上读回另记。

这些检查依据实际产物和工具结果（I2），不是第二模型一致意见。未执行跨模型审议；未将视觉通过升级为学习效果或完整长期运行证明。

## 发布包

- `RexQuota-v0.4.7-macos-universal.zip`
- 2,934,402 字节（页面显示 2.80 MB）。
- SHA-256：`d4142ae93e4bcf5e82521693fd929a2d3ee59a77f45ae88b6a04ed0354776bf4`
- `.icns` SHA-256：`f4cb8a267d7f6f1741dcd012ff3d641f1cfb930089ac40f05cdb3aefb3aee695`
- 完整图标集另附 `RexQuota-v0.4.7-icons.zip`。

## 边界与回滚

沿用 Apple Development 签名，未做 Apple 公证；首次打开限制沿用上一版。未改动用户本机安装目录、未强制重启正在运行的旧版，Finder 历史图标缓存可能需要重新打开相关窗口。长期运行、休眠和账户实际额度读取不属于本次图标变更验证。

停止条件：版本／资源／签名／远端 SHA／下载包哈希任一不符即暂停发布或回滚页面链接。回滚为恢复网站上一个已验证 v0.4.6 下载链接和包元数据，原 v0.4.6 文件保留；应用源码可逆向恢复本次图标提交。未修改任何密钥或访问权限。

## REX-PRODUCER-001 支撑关系

P1 的作者立场保持不变；P2/P4 由工具支持制作过程中的 AI 额度掌握，本次减少应用识别成本；P3 本次非书籍或课程结构变更，未新增学习效果主张；P5 的具体输入是 Rex 选择 04、04B、通过 04B2，并授权工程接入。图标审美验收与功能／学习效果分别记录。

## 线上回验

- 应用发布提交与 `v0.4.7` 标签：`6266b90e4e42cd3803c82be4c39e73f84c7ce621`。GitHub Release 为正式发布，三个附件的服务端 SHA-256 与本地产物一致：[发布记录](https://github.com/huangzigen666/rex-quota/releases/tag/v0.4.7)。
- 网站提交：`c82cf626c75ceccce5064245bd3d50e9dc2971db`；GitHub Vercel 状态为 success；部署 ID `dpl_HgdiKJpTDjztUc1xTceE61npEPGx` 为 production / READY，正式域名 aliases 包含 `www.huanghao.ink`。
- 正式域名 `/tools/` 返回 v0.4.7、正确图标 URL、2.80 MB 和完整 SHA-256；公开安装包与图标下载后分别逐字节匹配本地产物。解压线上安装包，核对版本、build、`CFBundleIconFile`、实际 `.icns` 字节与严格签名均通过。沙箱中的签名检查因信任链访问限制报 `CSSMERR_TP_NOT_TRUSTED`，正常权限下同文件严格检查退出 0。
- GitHub Actions [run 39609059322](https://github.com/huangzigen666/rex-quota/actions/runs/39609059322)：macOS app checks、portable Ubuntu、portable Windows、Windows compiled CLI 均通过。portable macos-latest 初次未获得托管运行器而取消，注释为 `The job was not acquired by Runner of type hosted even after multiple attempts` 及 macOS arm64 容量不足。仅重跑未通过作业，目前排队；本机对应的 `node --test Tests/providers.test.mjs Tests/cli.test.mjs` 17/17 通过，不据此把远端排队项记为通过。
- 浏览器已完成本地构建的桌面与手机目视检查；正式域名浏览器连接超时，未声称生产页面完成截图验收。线上页面与资产结果来自实际 HTTP 下载、哈希与包检查。

交付状态：版本和下载页 `DEPLOYED_VERIFIED`（HTTP、产物及部署身份）；远端 portable macOS CI 仍待运行器，线上浏览器截图 `NOT_VERIFIED`。未替换用户正在运行的本地旧版。
