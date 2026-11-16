# v0.5.6 · DeepSeek 消耗速度

版本：0.5.6 / build 20。本文是可公开的变更与限定验收摘要；本机余额读数和账户数据不随源码发布。

## 行为变化

- DeepSeek 详情新增一行「消耗速度」：用本机记录的余额读数之间的真实差额计算日均消耗。
- 三种状态互斥，都要说出来：只有一次读数写「观察中」；余额在观测期内没动写「近 N 天未变动」；有下降才给出「约 ¥X.XX/天」并附依据的读数次数。
- 不把余额换算成 token。官方 `GET /user/balance` 只返回金额，换算必须假设模型价格、输入输出比例与无缓存命中，误差会让精确到两位小数的数字失真。
- 充值导致的余额上升不计为负消耗；该段被跳过并在内部记为 skipped segment。
- 读数写入独立的 `balance-history.json`（0600 权限、原子替换、保留 30 天），不改动 `snapshot.json` 结构，也不改变任何 provider 的读取节奏或告警阈值。
- 同一采样窗口内（默认 6 小时）出现的不同金额，用新值替换旧值而不是追加：缓存值与紧随其后的新读数属于同一次观察。

## 安装包内嵌脚本修复

此前 `Resources/install.sh` 固化的是封包时的版本 pin。0.5.5 的包内脚本 pin 指向 0.5.4，执行后会装回旧版。现在包内副本由 `scripts/bundle-installer.sh` 生成，与仓库脚本只差 `local bundled_mode=1` 一行：包内副本带该标记且调用方未给 `--sha256` 时跳过哈希，否则一律校验。跳过哈希时仍校验应用标识、版本与严格签名。公网 `install-rexquota.sh` pin 完整哈希，是权威来源。

0.5.6 的包内脚本曾是手工补丁（历史 14 个发布包中仅此一版含该标记），无法由构建脚本复现；现已改为构建时生成。

装包无法 pin 包含自身 ZIP 的哈希：回填哈希会改变 ZIP 字节，进而改变哈希。本轮实测确认该自引用两轮不收敛（`f51c623d…` → `d5f7867f…`）。

## 限定验证

| 检查 | 已执行结果与范围 |
|---|---|
| Core 回归 | `QuotaCoreChecks` 19 组通过；新增 2 组覆盖充值跳过、短间隔拒绝、持平余额、采样替换与文案输出 |
| 变异检验 | 故意把充值算作负消耗、去掉最小时长守卫，两组测试均如期失败 |
| Node / 读取侧 | 20 项 provider 与 CLI 测试通过 |
| 运行时 | `QuotaRuntimeChecks` 通过 |
| AGY 合成 UI | 84 张窗口内容位图通过 |
| 发布包 | 0.5.6 / build 20，arm64 + x86_64，严格签名通过，TeamIdentifier `MS5XU6JBSM`，二进制不含 `/Users/` 私有路径 |
| 安装器 | 本地 archive 模式 17/17 通过；包内脚本实测装出 0.5.6 |

## 发布包

- 文件：`AI-Quota-Monitor-v0.5.6-macos-universal.zip`
- 大小：3,152,326 bytes
- SHA-256：`021d9dfb69367c0e3bc536d5dcd2be379ab351fa0ea7c4f5e583fff360584256`

公网 HTTPS 安装测试在部署前为 404，不计为通过；部署后另行记录。

## 线上读回（2026-11-16）

- 源码合入：`c55f56d`（PR #6，merge 到 main）；网站提交 `a5e55e6` 推送后 Vercel 部署状态为 success。
- `https://www.huanghao.ink/tools/` 显示 v0.5.6、build 20、SHA-256 `021d9dfb…584256`、3.01 MiB（3,152,326 字节）与 v0.5.6 特性文案。
- `https://www.huanghao.ink/downloads/ai-quota-monitor/latest.json`：version `0.5.6`、build `20`、size `3152326`、sha256 与本地发布包一致。
- `https://www.huanghao.ink/install-rexquota.sh` 与仓库 `scripts/install.sh` 的 SHA-256 同为 `d6fb3d1fd5515a3b3338022e2fe2675c69ea32ff5ce87af79a85a15d12553a24`，pin 为 `0.5.6` / `021d9dfb…584256`。
- 从公网实际下载 ZIP：3,152,326 字节、SHA-256 一致；解包后版本 0.5.6 / build 20，严格签名校验通过。
- `REXQUOTA_TEST_NETWORK=1 node --test Tests/installer.test.mjs`：18/18 通过，真实公网 HTTPS 下载与隔离安装校验通过。

## 限制

消耗速度只反映余额变化，不区分具体模型与缓存命中；一次大额调用会让短线日均偏高，观测期越长越稳定。读数依赖应用保持运行与余额刷新成功，应用未运行期间的空档不计入。未在真实账户的长期使用上核验，无法确认与实际账单完全一致。
