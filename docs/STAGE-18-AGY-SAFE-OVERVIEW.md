# v0.5.4 · AGY 额度安全概览

版本：0.5.4 / build 18。本文是可公开的变更与限定验收摘要；原始账户输出、私有会话及本机安装回执不随源码发布。

## 行为变化

- AGY 来源没有经核实的精确模型绑定、权限或共享资源身份时，主值为 `—`；保留每组每条额度记录，不按关键词猜组，不回退到首桶。
- 配置模型不代表活动会话模型。停用、0%、缺值、未知周期和局部无效记录分别呈现；合法空明确显示“本次没有额度明细”。
- 不产生未经证实的 AGY 主动低额度告警；明细行可标记已观察到的低值，但不据此宣称模型无权限或不可调用。
- AGY 不恢复跨启动额度缓存，失败不回填旧数值。陈旧 relay 超过120秒返回显式错误，不静默切换来源；模型变为nil时清除旧选择，晚到结果使用最新配置上下文。
- 详情保持固定尺寸并支持滚动；长名称和多组保留，滚动内容在边缘裁切。主轨直接显示“重置待确认”，不会自动补成100%。其他provider兼容策略不变。

## 限定验证

独立验收先设计反例再实际执行，发现的日期解析、陈旧relay、离线路径和UI边缘问题均修复后复验；早期FAIL/PARTIAL没有追溯改判。技术范围和限定离线UI最终通过，不把模型同意或构建成功当作全部功能证明。

| 检查 | 已执行结果与范围 |
|---|---|
| Core / Node回归 | 15组Swift、20项Node通过；额度读取使用合成/注入边界 |
| 跨端与状态 | 独立设计的100个输入对照、23项行为、7项实际Store抽取接收检查通过；去掉对应修复的baseline/mutant变红 |
| 陈旧来源与路径 | 8项relay/ledger年龄边界、18项路径正反例通过；移除路径保护的mutant在6项软链反例变红 |
| UI | 事前S01–S10标准；本机隔离运行真实窗口、原生应用内鼠标事件和滚动，独立查看80张原图及最小补图；最终限定离线UI通过 |
| 发布包 | universal签名包两架构离线冒烟完成；最终ZIP的隔离安装器17项通过，公网安装验证待上线后执行 |

UI证据为可见窗口内容位图，不是全桌面或原popover合成器截图；不冒称物理鼠标、完整无障碍或所有睡眠/取消交错已验证。独立验收者审查实际图片和运行记录，桌面运行由本机执行上下文完成。

可复现的离线入口（macOS；在仓库根执行）：

```sh
swift build --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk --build-system native
.build/debug/QuotaCoreChecks
node --test Tests/providers.test.mjs Tests/cli.test.mjs
.build/debug/QuotaCoreChecks --agy-parity Tests/fixtures/agy/overview-synthetic.json
.build/debug/RexQuota --offline-agy --verify-agy-ui --state-directory "$PWD/artifacts/ui-check-unique"
```

UI输出必须使用新的项目内普通目录，不支持软链；验收参数缺少offline时拒绝。`QuotaRuntimeChecks`另外验证进程级Security交互策略，使用注入的凭据数据，不属于上述纯额度检查；不需要真实账户。

## 发布包

- 文件：`AI-Quota-Monitor-v0.5.4-macos-universal.zip`
- 大小：3,019,318 bytes
- SHA-256：`6820ae7cce5e85a388c3e15da2b2bfabf229b26f7f85f6345ee830a98e87d8fb`
- 版本/build：0.5.4 / 18；arm64 + x86_64；沿用稳定团队签名，未做Apple公证。

ZIP封定后更新对外安装脚本pin，不反复重包以追逐自引用哈希；包内安装器由更新器通过明确的archive/hash/version参数调用。安装器真实包测试覆盖该覆盖参数路径。Rosetta通过不等于物理Intel或最低macOS实测。

## 限制

没有重新取得CLI1.5.9完整原始wire契约；历史事故未还原，不宣称已完整复现并修复该事故。未验证当前各套餐/试用、精确模型权限或跨组共池；没有证据就不启用这些推断。离线通过不证明真实账户恢复或新模型一定可调用。

这是基础设施层的可信信息修复，帮助人在学习和制作时选择AI工具；人的异常反馈、边界和反例改变实现，并由可证伪检查复核，不据此宣称学习效果或效率数值。
