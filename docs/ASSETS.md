# 标识来源

`Sources/RexQuota/Resources/antigravity-logo.png` 为 Google 官方 Antigravity Press Assets 的 Icon - Full Color 原始 PNG。

- 官方资产页：https://antigravity.google/press
- 原始文件：https://antigravity.google/assets/image/brand/antigravity-icon__full-color.png
- 使用方式：按比例显示，保留原始形状、渐变和透明背景，不重新描画、不应用模板染色。与外围余量圆环分离。
- 仅用于辨认所监测的服务，不暗示官方合作、背书或所有权；品牌权利属于原权利人。当前为个人本地原型，公开分发前仍需检查相关品牌规范。

## Grok Bot 机器人头像

`Sources/RexQuota/Resources/grok-bot-icon.png` 从本机官方 Grok Bot 0.70.2 应用包的原始 `Contents/Resources/icon.icns` 提取为 PNG。`Info.plist` 的 `CFBundleIconFile` 明确指向该文件，原图已目视确认是机器人头像；不是 X 品牌符号，也不是自画机器人。

源文件：`/Applications/Grok Bot.app/Contents/Resources/icon.icns`。只做 macOS 原生格式转换，未重画、裁切或改色。app 包内资源与源码资源字节一致；展示时按比例缩放。

Claude、Codex、DeepSeek 的图标仍为阶段 02 原型图形／系统符号，不冒称官方资产。后续如要求替换，分别核对权威来源。

## v0.4 菜单栏模式

用户要求顶部图标的大小和颜色与其他菜单栏应用保持一致。顶部使用 macOS 单色模板图形：Claude／DeepSeek 沿用原型轮廓，Codex 使用 terminal，Antigravity 使用 triangle，Grok Bot 使用 g.circle。它们是紧凑的菜单栏识别标记，不冒称官方单色资产；完整服务名和额度在点击详情中展示。桌面及详情仍展示原始官方彩色图片，没有对官方 PNG 改色。浅色模式仅加深可控的原型图形、外围圆环与文字，并加入轻微亮色图标衬底。
