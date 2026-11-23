# STAGE-23 · 竖条状态不再显示「有旧值 · 刷新失败」，短暂过期不降级

日期：2026-11-23。范围：`/Users/huanghao/Developer/rex-quota`。没有 push、没有发布、没有改动钥匙串、ACL 或自启动配置。

## 用户报告

使用时，刷新按钮下方会突然出现一行琥珀色小字「有旧值，刷新失败」。用户明确要求这行字不再出现。

## 根因（已验证事实）

竖条底部的聚合状态 `hasStaleProvider`（`Sources/RexQuota/Rail.swift`）把**任一** provider 的 `freshness == STALE` 渲染为「有旧值 · 刷新失败」。而 `ProviderSnapshot.freshness`（`Sources/QuotaCore/Quota.swift`）在三种情况下返回 STALE：

1. `refreshIssue != nil`，即最近一次读取失败但保留了旧值；
2. `observedAt` 落后超过 120 秒；
3. `observedAt` 在未来 5 秒以上。

因此，即使用户什么都没做、后台也不报错，只要某个来源超过 120 秒没刷新，这行字就会出现；刷新失败时同样出现。睡眠唤醒、网络波动、没有配置的来源都可以触发。这就是「突然出现」的来源，而不是模型额度本身出了问题。

本机 `snapshot.json` 实例：DeepSeek 为 `status: LIVE`、`observedAt` 已冻结超过 120 秒，且带 `refreshIssue`（「密钥未保存或钥匙串暂不可读」）。同一钥匙串条目 `local.rex.quota.deepseek` 在本次检查的独立进程里可被静默读取，说明是应用自身的读取路径偶发失败后把旧值标成了过期，而非条目缺失或权限不足。

## 改动

1. `Sources/RexQuota/Rail.swift`
   - `hasStaleProvider` 改为 `hasRefreshIssue`，只统计「最近一次读取失败」的来源。
   - 底部小字不再出现「有旧值」「刷新失败」：显示「演示 / 同步中 / 自动」。
   - 读取失败时把按钮悬停提示改为「后台自动更新：额度约每 60 秒，余额约每 120 秒；某来源读取失败时保留上次有效值，并会在一次同步周期内自动重试」。
2. `Sources/QuotaCore/Quota.swift`
   - 超过 120 秒未更新不再降级为 STALE：只要 scheduler 在运行，它会在一个周期内重新读取，旧值不会滞留在界面上；真正停止更新（读取失败、被替换）由 `refreshIssue` 或状态位表达。
   - 仅保留「来源时间在未来」作为 STALE 条件。
   - 读取失败仍设 `refreshIssue`，失败状态在详情页、圆环暗色图标与次要色数字上可见，只是不再放大成一行琥珀色小字。
3. `Tests/QuotaCoreTests/QuotaTests.swift`
   - 更新依赖「120 秒降级」的断言，新增「短暂未更新不降级 / 未来时间仍降级」检查。
   - 检查组总数由 22 组变为 23 组，运行器提示文本同步。

## 未改动的约束

- 无人值守时钥匙串仍然静默读取，不弹出密码框（`docs/KEYCHAIN-SILENT-READ.md`）。
- 失败退避、旧值保留、不改变来源采集时间、低额度提醒、`refreshIssue` 在详情页中的显示都未改变。

## 验收

- `swift build` 与 `QuotaCoreChecks` 全组通过；`QuotaRuntimeChecks` 通过；Node 检查通过。
- 以稳定身份重新签名并安装到 `/Applications/余量 AI Quota Monitor.app` 后，竖条底部只出现「自动 / 同步中」，不再出现琥珀色「有旧值 · 刷新失败」。

## 支撑关系

本次维护让制作流程依赖的额度观察保持稳定、不打扰（REX-PRODUCER-001 P4/P5），以用户报告和真实竖条显示作为验收标准；不宣称教育或学习效果已获验证。
