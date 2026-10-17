# v0.4.2 · Gemini 4 Argon 独立额度显示

日期：2026-10-18。范围：本地源码、解析回归、显示规则与预览；没有 push、安装、自启动或发布。

## 触发

Gemini 4 Argon 于 2026-10-15 起在 Google Antigravity 面向 AI Pro 订阅者推出（Google 官方博客与 9to5Google 同日报道）。Antigravity CLI 1.4.1 的只读 `/usage` 在 2026-10-18 的本机响应中新增第三个模型分组。实测时刻 Argon 的独立周额度已用尽，而共享的 Gemini 5h 池仍接近满额；顶部竖条依旧显示很高的百分比，用户因此怀疑额度显示有误。

## 实际响应形状（本机 agy 1.4.1，只读）

`agy --print /usage --output-format json --mode plan --sandbox` 返回 `status=SUCCESS`、`num_turns=0`，`command.data.groups` 为三组：

| 分组 | 桶 id | 周期 | 说明 |
|---|---|---|---|
| Gemini Models | `gemini-weekly` / `gemini-5h` | weekly / 5h | 组内共享 |
| Claude and GPT models | `3p-weekly` / `3p-5h` | weekly / 5h | `3p-5h` 可带 `disabled=true`，跳过 |
| Gemini 4 Argon | `gemini-argon-wtu-weekly` | weekly | Pro 计划为独立周额度；Ultra 计划包含在更大的 Gemini 桶内 |

`QuotaParsing.agyCommand` 原本就按 `groups → buckets` 通用遍历，不依赖固定分组名；把真实响应交给解析器时，四个有效窗口（两组各两个 + Argon 一个，`3p-5h` 停用）全部进入快照，标签为「Gemini 4 Argon · 本周」，数值取 `remaining_fraction`，重置时间按 `reset_time` 解析。**因此数据层没有 bug，本次问题在显示层。**

## 发现的两个显示问题

1. **独立分组额度被健康 5h 池掩盖。** 竖条的圆环/主数字取 `primary`（300 分钟窗口 = Gemini Models 5h），低额度琥珀点也只看这个主窗口；详情里其他分组按原顺序排在主窗口之后，颜色与健康行相同。Argon 独立周额度为 0% 时，图标仍然是一个健康的蓝色圆环，详情里 0% 只是灰色末行——这解释了「用不了 Argon，余量却显示还有 97%」的观感。
2. **超过一天的重置时间只显示星期与时刻，可能读成今天。** 旧实现用 `EEE HH:mm`，例如周额度在 2026-10-18（周日）06:26 读到 2026-10-25（下周日）02:08 重置时显示「周日 02:08 重置」，看起来像今天 02:08 已经过去、额度仍未恢复，像是倒计时算错。

## 修复

- `Sources/QuotaCore/Formatting.swift`：新增 `QuotaFormatting.resetDescription`（超过 24 小时显示「10月25日 02:08 重置」）与 `percent`。所有界面的重置文案统一走这里。
- `Sources/QuotaCore/Quota.swift`：`ProviderSnapshot.lowWindows(at:threshold:)` / `hasLowQuota(at:threshold:)`，低额度判断覆盖每一个有效窗口，不再只看 primary。
- `Sources/QuotaCore/Docking.swift`：`LowQuota` 公开 10% 与 ¥5 阈值常量，并复用窗口级判断；停靠自动展开、图标琥珀点、详情琥珀行使用同一语义，避免两套阈值漂移。
- `Sources/RexQuota/Rail.swift`：任一独立窗口低于阈值时图标显示琥珀点；详情在圆环下增加「低额度：…」琥珀摘要，低额度窗口优先排列并标为琥珀；悬停提示与辅助功能标签带上低额度窗口。
- `Sources/RexQuota/App.swift`：`Palette.low` 统一琥珀色；`remainingText` / `resetDescription` 改用 `QuotaFormatting`；演示数据补上 Gemini 4 Argon 行（合成值），并新增合成预览 `rail-antigravity-low-detail.png`、`rail-low.png`，不写入真实账户值。
- `Sources/QuotaCore/Parsing.swift`：Antigravity 备注从「模型分组共享额度 · 5h 与每周同时约束」改为「模型分组额度 · 组内共享，组间独立」，与 Argon 的独立周额度语义一致。
- 版本：`packaging/Info.plist` 0.4.2 / build 6；`scripts/build-app.sh` 产出 `artifacts/余量-v0.4.2.app`。旧 v0.4.1.app 保留，可回退。

## 已运行的检查

- 12 组 Swift 检查通过（`.build/debug/QuotaCoreChecks`）。新增 3 组：
  - 三分组真实形状解析：4 个有效窗口、`3p-5h` 停用桶被跳过、Argon 标签/周期/余量/重置时间、primary 仍为共享 5h；
  - 独立低额度：健康 5h 下 Argon 与 3p 的 0% 桶仍分别报低，warning key 用桶 id；已到重置时间的桶不算当前低额度；12% 不触发 10% 阈值；
  - 重置文案：缺省、已到重置、分钟/小时相对文案、超过 24 小时必须带月日（用 2026-10-18 周日 → 下周日 02:08 的边界）。
- `.build/debug/QuotaRuntimeChecks` 通过（静默钥匙串读取与并发/恢复边界）。
- `node --test Tests/providers.test.mjs` 7 项全部通过。
- `.build/debug/RexQuota --render-previews` 生成演示与合成低额度预览，已逐张查看：Argon 行进入演示详情；合成低额度图中「低额度：Gemini 4 Argon · 本周 0%」为琥珀、Argon 行排在详情首行、图标出现琥珀点。
- 原生只读核验：`.build/debug/QuotaNativeProbe --providers agy` 成功，第三分组进入窗口列表；不把真实数值写入文档或 Git。
- `artifacts/余量-v0.4.2.app` 的 `--verify-widget --demo` 11 项原生 AppKit 检查通过（透明窗口、玻璃、停靠、箭头展开、低额度展开、顶部图标组等，全部合成数据）。

## 边界与未完成

- 本次没有改变额度真实值的语义，也没有修复「额度没恢复」的账户侧问题；Argon 仍是 0% 是后端事实，正确显示为 0%。
- 真实账户下的浅色/深色观感、悬停提示、鼠标点击详情仍需用户在本机目视验收；ImageRenderer 不能替代原生窗口截图。
- 未改 Agent 配置、未确认项目信任、未登录账户、未改套餐/充值、未安装自启动、未 push；旧版 app 与旧预览保留。
