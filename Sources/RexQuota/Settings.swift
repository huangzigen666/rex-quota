import SwiftUI

struct ConnectionSettings: View {
    @ObservedObject var store: QuotaStore
    @State private var key = ""
    @State private var proxy = ""
    @Environment(\.colorScheme) private var scheme
    private var palette: Palette { Palette(dark: scheme == .dark) }
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("连接你的额度").font(.system(size: 23, weight: .medium))
                Text("只读取额度，不发送模型任务。未接通的来源不会显示假百分比。")
                    .font(.system(size: 11)).foregroundStyle(palette.secondary)
            }
            VStack(spacing: 0) {
                ForEach(store.snapshot.providers) { provider in
                    HStack(spacing: 12) {
                        AgentGlyph(id: provider.id, color: providerColor(provider.id))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(provider.name).font(.system(size: 12, weight: .medium))
                            Text(provider.refreshIssue ?? provider.note).font(.system(size: 10)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Text(railStatus(provider, now: Date())).font(.system(size: 9)).foregroundStyle(palette.secondary)
                    }.padding(.vertical, 10)
                    if provider.id != "deepseek" { Rectangle().fill(palette.border).frame(height: 1) }
                }
            }.padding(.horizontal, 14).background(palette.card, in: RoundedRectangle(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 9) {
                Text("DeepSeek · 已有 API 密钥").font(.system(size: 11, weight: .medium))
                SecureField("留空则不更改已保存的密钥", text: $key).textFieldStyle(.roundedBorder)
                Text("只存入本机钥匙串；不创建新密钥、不充值。API 余额不是网页聊天额度。")
                    .font(.system(size: 10)).foregroundStyle(palette.secondary)
            }
            VStack(alignment: .leading, spacing: 9) {
                Text("网络代理（可选）").font(.system(size: 11, weight: .medium))
                TextField("留空使用系统网络 · http://127.0.0.1:7892", text: $proxy).textFieldStyle(.roundedBorder)
            }
            HStack {
                Text(store.settingsMessage ?? "Claude / Codex / Antigravity 复用本机现有登录，应用不代替你登录。")
                    .font(.system(size: 10)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("保存并刷新") { store.saveConnection(key: key, proxy: proxy); key = "" }.buttonStyle(.borderedProminent).tint(palette.accent)
            }
        }.padding(28).frame(width: 440).foregroundStyle(palette.ink).background(palette.background)
            .onAppear { proxy = store.proxy }
    }
}
