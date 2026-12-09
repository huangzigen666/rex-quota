import SwiftUI
import QuotaCore

struct AppSettings: View {
    @ObservedObject var store: QuotaStore
    @ObservedObject private var login = LoginItemManager.shared
    @ObservedObject private var updates = UpdateController.shared
    @State private var key = ""
    @State private var proxy = ""
    @Environment(\.colorScheme) private var scheme
    private var palette: Palette { Palette(dark: scheme == .dark) }
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("设置").font(.system(size: 23, weight: .medium))
                    Text("启动、更新与连接都只影响本机。").font(.system(size: 11)).foregroundStyle(palette.secondary)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("启动与更新").font(.system(size: 12, weight: .semibold))
                    Toggle("登录时自动启动", isOn: Binding(get: { login.enabled }, set: { login.setEnabled($0) }))
                        .toggleStyle(.switch)
                        .disabled(!login.canManage)
                    Text("登录 macOS 后在后台打开余量。").font(.system(size: 10)).foregroundStyle(palette.secondary)
                    if let message = login.statusMessage {
                        Text(message).font(.system(size: 10)).foregroundStyle(palette.low).fixedSize(horizontal: false, vertical: true)
                    }
                    Rectangle().fill(palette.border).frame(height: 1)
                    Toggle("竖条自动隐藏未接入的服务", isOn: $store.hideDisconnected).toggleStyle(.switch)
                    Text("仅自动展示已连接、近期有活跃调用或触发告警的服务；可在下方对每家单独设为「置顶 / 自动 / 隐藏」，或在竖条图标上右键切换。").font(.system(size: 10)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                    Rectangle().fill(palette.border).frame(height: 1)
                    Toggle("数字光学彩蛋", isOn: $store.opticalEasterEggs).toggleStyle(.switch)
                    Text("当服务数或读数命中 7（七色棱镜）、42（银河微星）、100%（满潮扫光）等数字时，呈现克制的表镜光学彩蛋。").font(.system(size: 10)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                    Rectangle().fill(palette.border).frame(height: 1)
                    Toggle("自动更新", isOn: $store.automaticUpdates).toggleStyle(.switch)
                    Text("自动检查并下载新版本；退出余量时安装，不在工作时强制重启。").font(.system(size: 10)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Text("当前版本 \(version) (\(build))").font(.system(size: 10)).foregroundStyle(palette.secondary)
                        Spacer()
                        Button("检查更新") { Task { await updates.check(manual: true) } }
                            .disabled(updates.phase == .checking || updates.phase == .downloading)
                    }
                    if !updates.detail.isEmpty {
                        Text(updates.detail).font(.system(size: 10)).foregroundStyle(updates.phase == .failed ? palette.low : palette.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 10) {
                        if updates.pending != nil {
                            Button("立即重启安装") { updates.requestInstallNow() }.buttonStyle(.borderedProminent).tint(palette.accent)
                        }
                        if updates.phase == .failed || updates.phase == .available {
                            Button("打开下载页") { updates.openDownloadPage() }
                        }
                    }
                }.padding(14).background(palette.card, in: RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 6) {
                    Text("连接你的额度").font(.system(size: 17, weight: .medium))
                    Text("只读取额度，不发送模型任务。未接通的来源不会显示假百分比。").font(.system(size: 10)).foregroundStyle(palette.secondary)
                }
                VStack(spacing: 0) {
                    let providers = store.catalogProviders
                    ForEach(Array(providers.enumerated()), id: \.element.id) { idx, provider in
                        HStack(spacing: 12) {
                            AgentGlyph(id: provider.id, color: providerColor(provider.id, dark: palette.dark), dark: palette.dark)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(provider.name).font(.system(size: 12, weight: .medium))
                                    Text(railStatus(provider, now: Date())).font(.system(size: 9)).foregroundStyle(palette.secondary)
                                }
                                Text(provider.refreshIssue ?? provider.note).font(.system(size: 10)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Picker("", selection: Binding(
                                get: { store.visibilityMode(for: provider.id) },
                                set: { store.setVisibilityMode($0, for: provider.id) }
                            )) {
                                ForEach(ProviderVisibilityMode.allCases, id: \.self) { mode in
                                    Text(mode.label).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(width: 118)
                        }.padding(.vertical, 10)
                        if idx + 1 < providers.count { Rectangle().fill(palette.border).frame(height: 1) }
                    }
                }.padding(.horizontal, 14).background(palette.card, in: RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("内核引擎（自动发现）").font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Button("重新探测") { store.refreshKernelNow() }
                            .font(.system(size: 10, weight: .medium))
                    }
                    HStack(spacing: 8) {
                        Circle()
                            .fill(store.kernelState.isFullBridge ? Color.green : (store.kernelState.isSidecar ? palette.accent : palette.secondary.opacity(0.4)))
                            .frame(width: 7, height: 7)
                        Text(store.kernelState.title).font(.system(size: 11, weight: .medium))
                        Spacer(minLength: 6)
                        Text(store.kernelState.badgeText)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(store.kernelState.canMutate ? Color.green : palette.secondary)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(palette.inset, in: Capsule())
                    }
                    Text(store.kernelState.subtitle)
                        .font(.system(size: 10)).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if store.kernelState.canMutate {
                        HStack(spacing: 8) {
                            Button(store.kernelActionBusy ? "执行中…" : "刷新内核快照") {
                                store.triggerKernelRefresh(force: true)
                            }
                            .font(.system(size: 10, weight: .medium))
                            .disabled(store.kernelActionBusy)

                            if let openCount = store.kernelState.lastSnapshot?.breakers.openCount, openCount > 0 {
                                Button("复位熔断 (\(openCount))") {
                                    store.resetKernelBreaker(provider: nil)
                                }
                                .font(.system(size: 10, weight: .medium))
                                .disabled(store.kernelActionBusy)
                            }
                            Spacer(minLength: 0)
                        }
                        if let actionMessage = store.kernelActionMessage {
                            Text(actionMessage)
                                .font(.system(size: 10))
                                .foregroundStyle(palette.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }.padding(14).background(palette.card, in: RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("本机 CLI 日志扫描（只读）").font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Button("立即扫描") { store.scanLocalUsageNow() }
                            .font(.system(size: 10, weight: .medium))
                    }
                    Text("仅只读解析各 CLI 本地会话日志，不修改外部配置、不读取密钥。").font(.system(size: 10)).foregroundStyle(palette.secondary)
                    if store.cliDiagnostics.isEmpty {
                        Text("尚未完成首次扫描，点击右上角「立即扫描」即可查看本机 6 端日志状态。")
                            .font(.system(size: 10)).foregroundStyle(palette.secondary)
                            .padding(.vertical, 4)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(store.cliDiagnostics.enumerated()), id: \.element.id) { idx, item in
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(item.events24h > 0 ? Color.green : (item.exists ? palette.accent.opacity(0.65) : palette.secondary.opacity(0.3)))
                                        .frame(width: 6, height: 6)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.displayName).font(.system(size: 11, weight: .medium))
                                        Text(item.rootPath).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(palette.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    Text(cliDiagSummary(item))
                                        .font(.system(size: 9.5)).monospacedDigit()
                                        .foregroundStyle(item.events24h > 0 ? palette.ink : palette.secondary)
                                }.padding(.vertical, 7)
                                if idx + 1 < store.cliDiagnostics.count {
                                    Rectangle().fill(palette.border).frame(height: 1)
                                }
                            }
                        }
                    }
                }.padding(14).background(palette.card, in: RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 9) {
                    Text("DeepSeek · 已有 API 密钥").font(.system(size: 11, weight: .medium))
                    SecureField("留空则不更改已保存的密钥", text: $key).textFieldStyle(.roundedBorder)
                    Text("只存入本机钥匙串；不创建新密钥、不充值。API 余额不是网页聊天额度。").font(.system(size: 10)).foregroundStyle(palette.secondary)
                }
                VStack(alignment: .leading, spacing: 9) {
                    Text("网络代理（可选）").font(.system(size: 11, weight: .medium))
                    TextField("留空使用系统网络 · http://127.0.0.1:7892", text: $proxy).textFieldStyle(.roundedBorder)
                }
                HStack {
                    Text(store.settingsMessage ?? "Claude / ChatGPT（Codex）/ Antigravity 复用本机现有登录，应用不代替你登录。")
                        .font(.system(size: 10)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("保存并刷新") { store.saveConnection(key: key, proxy: proxy); key = "" }.buttonStyle(.borderedProminent).tint(palette.accent)
                }
            }.padding(28)
        }
        .frame(width: 460, height: 760)
        .foregroundStyle(palette.ink).background(palette.background)
        .onAppear { proxy = store.proxy }
    }

    private func cliDiagSummary(_ item: CLISourceDiagnostic) -> String {
        guard item.exists else { return "未检测到目录" }
        if item.events24h > 0 { return "24h \(item.events24h) 次 · 7d \(item.events7d) 次" }
        if item.events7d > 0 { return "7d \(item.events7d) 次（近 24h 静默）" }
        if item.recentFileCount > 0 { return "\(item.recentFileCount) 个日志 · 无新用量" }
        return "近 7 天无新日志"
    }
}
