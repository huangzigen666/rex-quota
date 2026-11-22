# v0.5.7 / build 21 · 本地候选验收

状态：v0.5.7 / build 21 已于 2026-11-22 在正式域名发布，使用下述 rc3 签名候选包。候选来自 `8c595c8` 与本地未提交改动，不是从该提交单独重建。构建时 `git diff -- Sources Tests scripts` 的 SHA-256 为 `a5331a15be4d9bf5c11fb4b0d938e1b2ba9f247d8f91a110596bab2a66687240`。保留以下本地验收历史；正式域名的退出升级另有实测。

## 改动

- 安装：包内助手从 App 取得自身版本，仅接受带目标版本和 SHA-256 的本地归档。安装前校验标识、签名和团队，保护目标目录内正在运行的新旧名称副本；失败时恢复原 App。改名运行的 App 提示手动更新。
- AGY：只有配置组存在可用的 `0%`，且两次同源、同配置、同周期观察显示唯一备选组下降，才暂时按该组显示。主轨、菜单和详情共用取数依据。会话模型、权限与跨组关系未核验。
- DeepSeek：只记录成功、已接受的余额响应，以观察时间计算。历史按凭据和币种分隔；旧的无归属历史不复用。历史文件只存随机标记，不存密钥或配对校验材料。换密钥后样本重新积累；充值区间不用于估算消耗。

## 候选包与已运行检查

- `artifacts/v057-local-rc3/AI-Quota-Monitor-v0.5.7-macos-universal.zip` · 3,139,920 字节 · SHA-256 `3864bfaa325097edc1871c2451271d5d06f8750680dfe996da569492034ad87f`。
- 解包后的 App 通过双架构严格签名校验，标识 `local.rex.quota.preview`、签名团队 `MS5XU6JBSM`，两个切片的构建最低系统均为 macOS 14.0。未公证。
- Swift 构建、`QuotaCoreChecks` 22 组、`QuotaRuntimeChecks` 通过；Node 43 项通过，公网安装一项跳过。Runtime 测试使用合成钥匙串响应，未核验真实账户或真实钥匙串条目。
- arm64 与 Rosetta x86_64 均完成禁网原生窗口检查。`release-ui-*/agy-ui/events.jsonl` 记录无匹配 33%、配置匹配 48%，以及 `0% → 61% → 0%` 的推断与回退；Rosetta 不等于 Intel 真机或最低系统实测。
- `helper-check-lu73651i/receipt.json` 记录从此 ZIP 提取的助手拒绝无归档、缺失或错误哈希，并在隔离目录成功安装和验签。替换失败的恢复由 Node 测试在 v0.5.6 签名归档夹具上验证，不算旧 App 的真实退出升级。

## 本地退出升级实测（2026-11-22）

只对隔离 v0.5.6 副本使用 `http://127.0.0.1` 更新源；同机其他监听端口的连通性检查被沙箱拒绝。原 ZIP、现有安装和官网均未改动。

| 分支 | 结果 |
|---|---|
| 坏 SHA-256 | 旧 App 返回 `2` 并报告 SHA-256 校验失败；未启动助手，build 20 的 App 文件哈希逐项一致，严格验签通过。 |
| 正确 SHA-256 | 候选 ZIP 下载并暂存，暂存的 build 21 验签通过；旧 App 返回 `0`，但磁盘安装仍是 build 20，助手日志为空。未通过退出升级验收。 |

收据：`artifacts/v057-exit-upgrade-2s89njy7/receipt.json`。用原包中同一个未改动的 v0.5.6 助手独立重放本地安装步骤，复现了旧进程守卫阻塞：从隔离环境运行 `pgrep -x RexQuota` 匹配到 `/Applications` 下正在运行的余量，助手打印「余量仍在运行」并返回 `1`，诊断副本未改变。见 `artifacts/v057-helper-diagnostic-tmikqufe/receipt.json`。这是独立复现的阻塞，不是首次退出流程的空日志中直接读取到的原因。

### 正确哈希复测：通过

用户退出正在运行的余量后，确认没有其他 `RexQuota` 进程。从原签名 v0.5.6 ZIP 重新解出隔离副本，保留旧版助手，通过 `http://127.0.0.1` 下载同一个 rc3 候选包并走退出安装流程。磁盘上的 App 实际变为 v0.5.7 / build 21；13 个目录及文件条目与候选 ZIP 解包结果逐项一致；双架构严格验签通过，团队为 `MS5XU6JBSM`。隔离偏好值不变，测试结束后无 `RexQuota` 进程残留。收据：`artifacts/v057-clean-exit-upgrade-je8xoosm/receipt.json`。

首次失败仍保留：若其他目录中的余量副本仍在运行，v0.5.6 助手的全局进程检查可阻止替换。此次通过限定在无其他副本运行的环境，不代表旧助手支持并行运行多个副本。

## 正式发布与隔离生产实测（2026-11-22）

网站生产提交 `fb6501f`。三个渠道使用同一 v0.5.7 / build 21 rc3 通用 ZIP（3,139,920 字节，SHA-256 `3864bfaa325097edc1871c2451271d5d06f8750680dfe996da569492034ad87f`）：

| 渠道 | 正式状态 |
|---|---|
| 官网下载 | [工具页](https://www.huanghao.ink/tools/) 提供 `AI-Quota-Monitor-v0.5.7-macos-universal.zip`。 |
| 终端安装 | [`install-rexquota.sh`](https://www.huanghao.ink/install-rexquota.sh) 固定下载该 ZIP。正式脚本 SHA-256 `763b637f310df481f878f0f7b6511a522c4265a7a32eb92deb4ea5bd4b70ea77`；本次源码同步只比对字节，未执行公网安装器。 |
| 应用内升级 | 默认 [HTTPS 清单](https://www.huanghao.ink/downloads/ai-quota-monitor/latest.json) 指向该 ZIP；从原签名 v0.5.6 / build 20 到 v0.5.7 / build 21 的退出安装实测通过。 |

2026-11-22T18:20:17Z，在隔离 Tart 虚拟机（macOS Sonoma 14.8.7 / arm64，Gatekeeper 与 SIP 开启，无宿主目录挂载）内，原签名 v0.5.6 / build 20 通过 `--verify-update-flow` 使用默认 `www.huanghao.ink` HTTPS 清单，调用原包内助手退出安装。磁盘上的 App 为 v0.5.7 / build 21，与独立下载的 rc3 解包树逐文件一致；arm64/x86_64 严格验签通过，团队为 `MS5XU6JBSM`。测试偏好值不变，无 `RexQuota` 进程残留，新版未启动。

此次实测不覆盖定时调度、真实账户、Intel 真机或 Apple 公证。v0.5.6 的旧助手仍有上述全局进程检查，升级前请退出其他运行中的余量副本。回退站点能阻止新的升级，但不能让已安装 build 21 的用户自动降级；需另备可验证的签名修复包或手动回退路径。
