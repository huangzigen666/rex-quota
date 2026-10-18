# Apple 公证（notarization）

状态：**NOT_READY / 被账号材料阻塞**（2026-10-18 本机核验）

## 为什么现在做不了

| 必要项 | 现状 |
|---|---|
| 付费 Apple Developer Program 会员 | 未验证；钥匙串只有 Apple Development 证书 |
| Developer ID Application 证书 | 缺失（`security find-identity` 只有 Apple Development） |
| notarytool 凭据（App Store Connect API key 或 Apple ID 专用密码） | 缺失（无 `rexquota-notary` 钥匙串 profile） |
| `xcrun notarytool` | 已安装（1.1.3） |

ad-hoc 签名（`codesign --sign -`）无法通过公证：公证要求 Developer ID Application 证书签名，并提交 Apple 的自动化检查。没有账号材料时，任何代码改动都替代不了这一步。

## 本机已交付的准备

- `scripts/notarize.sh --check`：只读检查版本、证书、notarytool profile，输出 `READY` / `NOT_READY`。
- `scripts/notarize.sh`：完整流程——通用构建 → Developer ID + hardened runtime + timestamp 签名 → 校验签名 → 打包 → `notarytool submit --wait` → `stapler staple` → `spctl` 验收 → 重新打包并输出 SHA-256。
- 页面与 README 仍保留「未公证、首次右键打开」的说明；只有公证成功后，才应删除 Gatekeeper 提示。

## 需要用户提供的材料（一次性）

1. **Developer ID Application 证书**（需要付费 Apple Developer Program）：
   - Xcode → Settings → Accounts → 选中团队 → Manage Certificates → `+` → Developer ID Application；
   - 或在 [developer.apple.com](https://developer.apple.com/account/resources/certificates) 创建并安装到本机钥匙串。
   - 验证：`security find-identity -v -p codesigning | grep "Developer ID Application"`。
2. **notarytool 凭据**（二选一）：
   - App Store Connect API Key（推荐）：在 App Store Connect → Users and Access → Integrations 创建 `.p8`，记下 Key ID 与 Issuer ID：
     ```sh
     xcrun notarytool store-credentials rexquota-notary \
       --key AuthKey_XXXXXXXXXX.p8 --key-id XXXXXXXXXX --issuer xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
     ```
   - 或 Apple ID + App 专用密码 + Team ID：
     ```sh
     xcrun notarytool store-credentials rexquota-notary \
       --apple-id "你的 Apple ID" --team-id "TEAMID" --password "app-specific-password"
     ```
3. 验证：`scripts/notarize.sh --check` 输出 `READY`。

## 公证成功后

```sh
DEVELOPER_ID="Developer ID Application: Name (TEAMID)" scripts/notarize.sh
```

脚本会产出已签名、已装订公证票据的 `artifacts/RexQuota-v<version>-macos-universal.zip` 并打印 SHA-256。随后：

1. 用新 zip 与 SHA 更新 huanghao.ink 工具页；
2. 页面删除「未公证 / 右键打开 / xattr」说明；
3. 读回：`spctl --assess --type execute -vv 余量.app` 应为 `accepted`；`xcrun stapler validate 余量.app` 应通过；
4. 在另一台未装过本机的 Mac 上做一次真实下载与打开（本机来源签名缓存不能代替）。

## 边界

- 本机没有 Developer ID 证书，也没有任何 notarytool 凭据；没有伪造或绕过公证的替代方案。
- 现有 ad-hoc 通用包仍可下载使用，但非技术用户会被 Gatekeeper 拦一次，页面的右键打开说明暂时保留。
- 未安装、未自启动、未 push 任何跨账号材料到仓库。
