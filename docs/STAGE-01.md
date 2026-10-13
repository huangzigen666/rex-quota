# 阶段 01：原生预览与接入验证

## 验收范围

交付浅色、深色高保真原生界面及最小只读额度探测。不将单次读取、模型列表或人工 UI 快照升级为完整实时监测。

## 已运行检查

- SwiftUI 以 macOS 26.5 SDK 编译成功；macOS 27 SDK 的缺失宏插件问题有真实失败输出。
- 原生 ImageRenderer 输出双主题和真实采集预览，已逐图查看；非 AI 概念图。
- Node 七项行为检查通过：分片 JSON-RPC、周期缺失、共享桶去重、非法数值、Claude 两种字段结构、agy 周期不推断、金额精度。
- Swift 五项行为检查通过：到期不填满、非法与缺失值、按 300 分钟识别、快照过期、余额与百分比隔离。
- Codex、DeepSeek 的只读请求真实完成；Grok Bot 在原生用量页确认试用状态。Claude 与 agy 保留接入缺口。

## 已证伪的假设

| 初步假设 | 判别检查 | 实际结果 |
|---|---|---|
| Codex 一定返回五小时窗口 | 读取服务端所有 quota windows，检查 duration=300 | 当前账户只返回 10080 分钟窗口 |
| Grok Bot 当前一定是周额度 | 进入当前账户原生用量页 | 当前账户为试用，试用用量 100% 已用 |
| 有登录记录即可查询 Claude | 检查指定记录 token 存在性，不输出值 | 指定记录的访问令牌为空；其他登录来源未验证 |
| agy 模型列表可证明额度 | 原生 models 与 /usage 分别检查 | models 返回模型；/usage 路径要求新增项目信任，未继续 |

## 未完成项与停止条件

未完成：Claude 有效的当前订阅额度来源、agy 无扩权主动刷新、Grok Bot 稳定自动接入、官方页面同步数值对照、跨设备消耗、真实跨重置观察、十分钟性能验收。

此阶段遇到新增信任或权限、缺失账户输入时停止该适配器；不替换为 Token 估算、不购买额度、不更改账户。视觉由用户判断是否采用，源码检查或本机编译不能替代该决定。

## 原生进程与交互证据

65 秒、13 次采样中，预览进程保持运行，RSS 峰值约 106.7 MB。第 5 秒到第 65 秒累计 CPU 时间增加 0.54 秒，约占单核 0.9%；包含启动后的窗口／观察活动。该数据是短时观测，不是十分钟空闲性能达标，也未测量后台网络刷新和辅助进程成本。后续 UI 计时细节有小改动，最终构建需重新进行完整性能验收。

Computer Use 三次选择此新应用均返回 timeout；只读应用清单未能识别它。已停止这条路线，不声称按钮点击、菜单栏展开或固定窗口的实际交互通过。打包程序可以运行并原生渲染设计 PNG，属于不同证据边界。

## 产品原则的具体支撑

遵循 `/Users/huanghao/governance/constitutions/REX-PRODUCER-001.md` v1.0。该工具是学习与制作的资源观察基础设施：人给出真实任务、关注服务和额度标准，工具帮助判断制作过程何时遇到资源等待，再根据实际使用反馈调整下一版。P1 不做新的行业排序事实宣称；P2、P4 对应制作中的资源可见性；P3 的书籍四维重构在本基础设施阶段无直接对象；P5 由用户的真实套餐、材料、显示偏好与纠错落实。未声称学习效果或制作效率已获验证。

## 留存与隐私

设计与代码保存在本地 Git 仓库。真实余额、采集 JSON、CLI 日志和构建产物由 `.gitignore` 排除。未创建 GitHub 远程、未 push、未发布。最终远程留存需要用户对交付内容确认及明确授权。

## 文件变更清单

全部为新建：A = 15，M = 0，D = 0。

| 状态 | 文件 |
|---|---|
| A | `.gitignore`、`Package.swift`、`README.md` |
| A | `Sources/QuotaCore/Quota.swift`、`Sources/RexQuota/App.swift` |
| A | `Tests/QuotaCoreTests/QuotaTests.swift`、`Tests/providers.test.mjs`、`Tests/fixtures/mock-codex.mjs` |
| A | `docs/STAGE-01.md`、`packaging/Info.plist` |
| A | `scripts/build-app.sh`、`scripts/inspect-runtime.mjs`、`scripts/probe.mjs`、`scripts/providers.mjs`、`scripts/verify-native.mjs` |
