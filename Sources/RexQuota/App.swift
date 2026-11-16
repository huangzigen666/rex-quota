import AppKit
import SwiftUI
import QuotaCore
import QuotaRuntime
import Combine

private let projectRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)

@MainActor
final class QuotaStore: ObservableObject {
    @Published var snapshot = QuotaSnapshot.disconnected
    @Published var demo = false { didSet { modeChanged() } }
    @Published var busy = false
    @Published var message: String?
    @Published var theme = 0 { didSet { savePreferences() } }
    @Published var proxy = "" { didSet { savePreferences() } }
    @Published var automaticUpdates = true { didSet { savePreferences(); UpdateController.shared.automaticUpdatesChanged() } }
    @Published var settingsMessage: String?
    @Published var offlineUIClock: Date?
    private let demoSnapshot = QuotaSnapshot.demo(at: Date())
    var displaySnapshot: QuotaSnapshot { ProcessInfo.processInfo.arguments.contains("--offline-agy") ? snapshot : demo ? demoSnapshot : snapshot }
    /// DeepSeek spend rate derived from recorded balances; nil until two usable readings exist.
    @Published private(set) var deepSeekSpend: BalanceSpend?
    private var balanceReadings: [BalanceReading] = []
    private var balanceHistoryURL: URL { stateDirectory.appendingPathComponent("balance-history.json") }
    private let snapshotURL: URL
    let stateDirectory: URL
    private var ledger = RefreshLedger()
    private var scheduler: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private var generation = 0
    private var sleeping = false
    private var running = false
    private var deepSeekRevision = DeepSeekKeyRevision()
    private var testReader: (@Sendable (String) async -> ProviderSnapshot)?
    private var testSave: ((String) -> Bool)?
    private var isolatedKeyCheck = false
    init(keyCheckDirectory: URL? = nil, reader: (@Sendable (String) async -> ProviderSnapshot)? = nil, save: ((String) -> Bool)? = nil) {
        if let keyCheckDirectory {
            stateDirectory = keyCheckDirectory
            snapshotURL = keyCheckDirectory.appendingPathComponent("snapshot.json")
            isolatedKeyCheck = true; testReader = reader; testSave = save
            return
        }
        let args = ProcessInfo.processInfo.arguments
        if (args.contains("--verify-agy-ui") || args.contains("--verify-agy-ui-followup")) && !args.contains("--offline-agy") {
            fputs("AGY UI verification requires --offline-agy\n", stderr)
            exit(2)
        }
        if args.contains("--offline-agy") {
            guard FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("Package.swift").path),
                  FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("Sources/RexQuota/App.swift").path) else {
                fputs("offline AGY verification must run from the source project root\n", stderr)
                exit(2)
            }
            let allowed = ["--offline-agy", "--verify-agy-ui", "--verify-agy-ui-followup", "--state-directory"]
            guard let index = args.firstIndex(of: "--state-directory"), args.indices.contains(index + 1),
                  !args[index + 1].hasPrefix("--"),
                  args.dropFirst().enumerated().allSatisfy({ offset, arg in offset + 1 == index + 1 || allowed.contains(arg) }) else {
                fputs("offline AGY requires only --offline-agy [--verify-agy-ui] --state-directory <project artifacts path>\n", stderr)
                exit(2)
            }
            var componentPath = URL(fileURLWithPath: "/", isDirectory: true)
            for component in URL(fileURLWithPath: args[index + 1]).standardizedFileURL.pathComponents.dropFirst() {
                componentPath.appendPathComponent(component)
                if (try? FileManager.default.destinationOfSymbolicLink(atPath: componentPath.path)) != nil {
                    fputs("offline AGY state path must not contain symbolic links\n", stderr)
                    exit(2)
                }
            }
            var ancestor = URL(fileURLWithPath: args[index + 1]).standardizedFileURL
            var suffix: [String] = []
            while !FileManager.default.fileExists(atPath: ancestor.path), ancestor.path != "/" {
                suffix.insert(ancestor.lastPathComponent, at: 0)
                ancestor.deleteLastPathComponent()
            }
            var resolved = ancestor.resolvingSymlinksInPath().standardizedFileURL
            for component in suffix { resolved.appendPathComponent(component, isDirectory: true) }
            let destination = resolved.path
            let artifacts = projectRoot.appendingPathComponent("artifacts").resolvingSymlinksInPath().standardizedFileURL.path + "/"
            guard destination.hasPrefix(artifacts) else {
                fputs("offline AGY state must be beneath this project's artifacts directory\n", stderr)
                exit(2)
            }
        }
        if let index = args.firstIndex(of: "--state-directory"), args.indices.contains(index + 1) {
            stateDirectory = URL(fileURLWithPath: args[index + 1], isDirectory: true)
        } else {
            stateDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/RexQuota", isDirectory: true)
        }
        if let index = args.firstIndex(of: "--snapshot"), args.indices.contains(index + 1) {
            snapshotURL = URL(fileURLWithPath: args[index + 1])
        } else { snapshotURL = stateDirectory.appendingPathComponent("snapshot.json") }
        demo = args.contains("--demo")
        if !args.contains("--offline-agy"), let data = try? Data(contentsOf: stateDirectory.appendingPathComponent("preferences.json")),
            let prefs = try? JSONDecoder().decode(Preferences.self, from: data) {
            theme = (0...2).contains(prefs.theme) ? prefs.theme : 0; proxy = prefs.proxy
            automaticUpdates = prefs.automaticUpdates ?? true
        }
        if args.contains("--offline-agy") {
            snapshot = QuotaSnapshot.demo(at: Date())
            snapshot.providers[2].updateAntigravityModel("离线合成模型")
            demo = true
        } else {
            load()
            loadBalanceHistory()
            checkAntigravityModelChange()
        }
    }
    private var lastKnownAntigravityModel: String? = nil

    private func checkAntigravityModelChange() {
        let current = AntigravityEnvironment.detectCurrentModel()
        if current != lastKnownAntigravityModel {
            lastKnownAntigravityModel = current
            ledger.updateAntigravityModel(current)
            snapshot = QuotaSnapshot(providers: ledger.providers)
            saveSnapshot()
            ledger.markDue("agy", at: Date())
        }
    }
    func load() {
        guard FileManager.default.fileExists(atPath: snapshotURL.path) else { return }
        do {
            let data = try Data(contentsOf: snapshotURL)
            guard data.count <= 2 * 1024 * 1024 else { throw QuotaFailure.invalidResponse }
            let value = try JSONDecoder().decode(QuotaSnapshot.self, from: data)
            let canonical = QuotaSnapshot.disconnected.providers.map { empty in
                var provider = value.providers.first(where: { $0.id == empty.id && ["LIVE", "SNAPSHOT", "NOT_CONNECTED", "ERROR", "NEEDS_AUTH", "BLOCKED_INPUT", "UNSUPPORTED"].contains($0.status) }) ?? empty
                provider.name = empty.name
                return empty.id == "agy" ? empty : provider
            }
            snapshot = QuotaSnapshot(generatedAt: value.generatedAt, providers: canonical)
            ledger = RefreshLedger(providers: canonical); message = nil
        } catch { message = "额度记录无法读取，保留上一份结果" }
    }
    func refresh() {
        begin(ids: QuotaSnapshot.disconnected.providers.map(\.id))
    }
    func start() {
        guard !running else { return }; running = true
        modeChanged()
    }
    func suspend() { sleeping = true; stopTasks() }
    func resume() { sleeping = false; modeChanged() }
    func stop() { running = false; stopTasks() }
    func shutdown() async { let pending = operation; stop(); await pending?.value }
    private func stopTasks() {
        generation += 1; scheduler?.cancel(); scheduler = nil; operation?.cancel(); operation = nil; busy = false
    }
    private func modeChanged() {
        stopTasks()
        flushDeepSeekRefresh()
        guard running, !demo, !sleeping else { return }
        // One coalesced timer, no per-provider permanent process or animation loop.
        scheduler = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if !self.isolatedKeyCheck { self.checkAntigravityModelChange() }
                self.begin(ids: self.ledger.ready(at: Date()))
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
    }
    private func begin(ids: [String]) {
        guard operation == nil, !demo, !sleeping, !ids.isEmpty, !ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return }
        let read: @Sendable (String) async -> ProviderSnapshot
        if let testReader { read = testReader }
        else if isolatedKeyCheck { return }
        else {
            do { try ensureDirectory() } catch { message = "本机缓存目录不可写，未开始读取"; return }
            let client = ProviderClient(stateDirectory: stateDirectory, proxy: proxy)
            read = { await client.read($0) }
        }
        busy = true; message = nil
        generation += 1; let token = generation
        let revision = deepSeekRevision.value
        let operation = Task { @MainActor [weak self] in
            await withTaskGroup(of: ProviderSnapshot.self) { group in
                for id in ids { group.addTask { await read(id) } }
                for await result in group {
                    guard !Task.isCancelled, let self, self.generation == token else { group.cancelAll(); continue }
                    // A save may land while this read is in flight; its balance belongs to
                    // the previous key and must not be shown for the new one.
                    if result.id == "deepseek", !self.deepSeekRevision.accepts(revision) { continue }
                    if result.id == "agy", !self.isolatedKeyCheck { self.checkAntigravityModelChange() }
                    self.ledger.accept(result, at: Date())
                    self.snapshot = QuotaSnapshot(providers: self.ledger.providers)
                    self.saveSnapshot()
                }
            }
            guard let self, self.generation == token else { return }
            self.busy = false; self.operation = nil
            self.flushDeepSeekRefresh()
        }
        self.operation = operation
        if ids.contains("deepseek") { deepSeekRevision.didStart(accepting: revision) }
    }
    private struct Preferences: Codable { var theme: Int; var proxy: String; var automaticUpdates: Bool? }
    private func ensureDirectory() throws {
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    private func write<T: Encodable>(_ value: T, to file: URL) throws {
        try ensureDirectory()
        // Atomic replacement: a crash can't leave an empty/truncated cache.
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    private func savePreferences() {
        guard !isolatedKeyCheck else { return }
        guard !ProcessInfo.processInfo.arguments.contains("--render-previews"), !ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return }
        do { try write(Preferences(theme: theme, proxy: proxy, automaticUpdates: automaticUpdates), to: stateDirectory.appendingPathComponent("preferences.json")) }
        catch { settingsMessage = "外观、连接与更新设置未能保存" }
    }
    private func saveSnapshot() {
        guard !isolatedKeyCheck else { return }
        guard !ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return }
        var persisted = snapshot
        persisted.providers = persisted.providers.map { $0.id == "agy" ? QuotaSnapshot.disconnected.providers[2] : $0 }
        recordDeepSeekBalance(at: Date())
        do { try write(persisted, to: snapshotURL) }
        catch { message = "本次值已显示，本机缓存未能保存" }
    }
    /// Balance movements are the only spend evidence available; the official endpoint
    /// reports a total, not token usage. Recording is skipped for demo, offline and
    /// isolated runs so those never pollute the real history.
    private func recordDeepSeekBalance(at now: Date) {
        guard !demo, !ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return }
        guard let provider = snapshot.providers.first(where: { $0.id == "deepseek" }),
              provider.status == "LIVE", let raw = provider.balance, let amount = Double(raw) else { return }
        let updated = BalanceHistory.appending(balanceReadings, amount: amount, at: now)
        guard updated != balanceReadings else { return }
        balanceReadings = updated
        deepSeekSpend = BalanceHistory.spend(updated, at: now)
        do { try write(updated, to: balanceHistoryURL) }
        catch { deepSeekSpend = BalanceHistory.spend(updated, at: now) }
    }
    private func loadBalanceHistory() {
        guard !demo else { return }
        guard let data = try? Data(contentsOf: balanceHistoryURL),
              let stored = try? JSONDecoder().decode([BalanceReading].self, from: data) else { return }
        balanceReadings = stored
        deepSeekSpend = BalanceHistory.spend(stored, at: Date())
    }
    enum KeySaveFailure: Error { case invalid, storage, unavailable }
    func saveDeepSeekKey(_ raw: String) -> Result<Void, KeySaveFailure> {
        guard !ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return .failure(.unavailable) }
        guard let key = DeepSeekKeyPolicy.normalizedKey(raw) else { return .failure(.invalid) }
        let saved: Bool
        if let testSave { saved = testSave(key) }
        else if isolatedKeyCheck { return .failure(.unavailable) }
        else { saved = Credentials.saveDeepSeek(key) }
        guard saved else { return .failure(.storage) }
        deepSeekRevision.didSave()
        ledger.invalidateDeepSeek(at: Date())
        snapshot = QuotaSnapshot(providers: ledger.providers)
        saveSnapshot()
        flushDeepSeekRefresh()
        return .success(())
    }
    private var drainScheduled = false
    private func flushDeepSeekRefresh() {
        guard operation == nil, !demo, !sleeping, deepSeekRevision.pending else { return }
        guard !ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return }
        _ = deepSeekRevision.takePending()
        begin(ids: ["deepseek"])
        if operation == nil {
            deepSeekRevision.requestRefresh()
            // Nothing can start right now (for example the cache directory is unwritable);
            // retry on a bounded delay instead of silently dropping the new key's refresh.
            scheduleDrainRetry()
        }
    }
    private func scheduleDrainRetry() {
        guard !drainScheduled, running else { return }
        drainScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            self.drainScheduled = false
            self.flushDeepSeekRefresh()
        }
    }
    func saveProxy(_ proposed: String) {
        guard !ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return }
        let address = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty {
            guard let url = URL(string: address), url.scheme == "http", url.host != nil, let port = url.port, (1...65535).contains(port), url.user == nil, url.password == nil,
                url.path.isEmpty || url.path == "/", url.query == nil, url.fragment == nil else {
                settingsMessage = "代理格式应为 http://主机:端口，不含账号或路径"; return
            }
        }
        guard !isolatedKeyCheck else { return }
        proxy = address; settingsMessage = "代理设置已保存；不更改 API Key"
        stopTasks(); if running { modeChanged() }; refresh()
    }
}

struct Palette {
    let dark: Bool
    var ink: Color { dark ? Color(red: 0.93, green: 0.94, blue: 0.97) : Color(red: 0.11, green: 0.14, blue: 0.20) }
    // Secondary text is still grey, but with enough contrast to read at 10-12 pt on
    // frosted surfaces and on the translucent rail; the old values washed out.
    var secondary: Color { dark ? Color(red: 0.73, green: 0.76, blue: 0.81) : Color(red: 0.26, green: 0.30, blue: 0.36) }
    var background: Color { dark ? Color(red: 0.085, green: 0.10, blue: 0.125) : Color(red: 0.97, green: 0.97, blue: 0.965) }
    var card: Color { dark ? Color.white.opacity(0.035) : Color.white.opacity(0.9) }
    var border: Color { dark ? Color.white.opacity(0.10) : Color.black.opacity(0.055) }
    var track: Color { dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08) }
    var accent: Color { Color(red: 0.35, green: 0.51, blue: 0.93) }
    // Amber is the one low-quota signal across rings, dots and detail rows. Dark mode
    // uses a brighter amber; light mode uses a deeper cognac so it stays legible.
    var low: Color { dark ? Color(red: 0.96, green: 0.72, blue: 0.40) : Color(red: 0.63, green: 0.35, blue: 0.06) }
    // Detail popovers need a bounded surface: frosted glass over an arbitrary wallpaper
    // is not a reliable background for small grey text. This keeps the blur visible but
    // pins the tone near the warm-paper / graphite palette.
    var surface: Color { dark ? Color(red: 0.10, green: 0.115, blue: 0.145).opacity(0.92) : Color(red: 0.985, green: 0.982, blue: 0.972).opacity(0.92) }
    var inset: Color { dark ? Color.white.opacity(0.055) : Color.black.opacity(0.045) }
}

func providerColor(_ id: String, dark: Bool = true) -> Color {
    if !dark {
        switch id {
        case "claude": return Color(red: 0.63, green: 0.31, blue: 0.20)
        case "codex": return Color(red: 0.12, green: 0.43, blue: 0.35)
        case "agy": return Color(red: 0.30, green: 0.35, blue: 0.75)
        case "grok": return Color(red: 0.38, green: 0.32, blue: 0.47)
        default: return Color(red: 0.15, green: 0.35, blue: 0.68)
        }
    }
    switch id {
    case "claude": return Color(red: 0.78, green: 0.48, blue: 0.35)
    case "codex": return Color(red: 0.27, green: 0.61, blue: 0.53)
    case "agy": return Color(red: 0.45, green: 0.52, blue: 0.94)
    case "grok": return Color(red: 0.58, green: 0.54, blue: 0.68)
    default: return Color(red: 0.31, green: 0.52, blue: 0.87)
    }
}

func remainingText(_ p: ProviderSnapshot, now: Date) -> String {
    if let balance = p.balance {
        return (p.currency == "CNY" ? "¥" : p.currency == "USD" ? "$" : "") + balance
    }
    return p.headlineRemaining(at: now).map(QuotaFormatting.percent) ?? "—"
}

struct ProviderRow: View {
    let provider: ProviderSnapshot
    let now: Date
    let palette: Palette
    @State private var expanded = false
    private var tint: Color { providerColor(provider.id) }
    private var state: String { provider.freshness(at: now) }
    private var freshLabel: String {
        switch state {
        case "DEMO": return "演示"
        case "LIVE":
            guard let date = provider.observedAt else { return "已读取" }
            return "\(max(0, Int(now.timeIntervalSince1970 - date))) 秒前"
        case "SNAPSHOT": return "会话快照"
        case "STALE": return "数据已过期"
        case "RESET_PENDING": return "待确认重置"
        case "NEEDS_AUTH": return "需登录"
        case "BLOCKED_INPUT": return "待提供输入"
        case "BLOCKED_PERMISSION": return "接入待授权"
        case "UNSUPPORTED": return "接入待验证"
        case "ERROR": return "读取失败"
        default: return "待连接"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.easeInOut(duration: 0.16)) { expanded.toggle() } } label: {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10).fill(tint.opacity(palette.dark ? 0.18 : 0.10))
                        if provider.id == "codex" {
                            // ChatGPT and Claude would otherwise both show "C".
                            if let image = OfficialAssets.chatgpt {
                                Image(nsImage: image).resizable().interpolation(.high).scaledToFit().frame(width: 22, height: 22)
                            } else {
                                AgentGlyph(id: "codex", color: tint).frame(width: 20, height: 20)
                            }
                        } else {
                            Text(provider.id == "agy" ? "a" : String(provider.name.prefix(1)))
                                .font(.system(size: 19, weight: .semibold, design: .rounded)).foregroundStyle(tint)
                        }
                    }.frame(width: 35, height: 35)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(provider.name).font(.system(size: 14, weight: .semibold))
                            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(expanded ? 90 : 0)).foregroundStyle(palette.secondary.opacity(0.7))
                        }
                        Text(provider.id == "agy" ? provider.agySummary : provider.note.isEmpty ? "账户额度" : provider.note)
                            .font(.system(size: 10)).foregroundStyle(palette.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(remainingText(provider, now: now)).font(.system(size: 24, weight: .medium, design: .rounded)).monospacedDigit()
                            .foregroundStyle((provider.headlineRemaining(at: now) ?? 100) < 15 ? Color.orange : palette.ink)
                        Text(provider.balance != nil ? "可用余额" : provider.id == "agy" ? "剩余 · 本周" : "剩余额度").font(.system(size: 9)).foregroundStyle(palette.secondary)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let weekly = provider.id == "agy" ? provider.agyWeekly(at: now) : nil {
                // One named pool instead of an arc for a pool that is not shared.
                HStack(spacing: 5) {
                    Text("本周额度 · 组内最低 · " + weekly.label)
                    Spacer(minLength: 0)
                    Text(freshLabel).foregroundStyle(state == "STALE" ? Color.orange : palette.secondary)
                }.font(.system(size: 9)).foregroundStyle(palette.secondary)
            } else if let window = provider.primary, let remaining = window.usableRemaining(at: now) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(palette.track)
                        Capsule().fill(LinearGradient(colors: [tint.opacity(0.68), tint], startPoint: .leading, endPoint: .trailing))
                            .frame(width: proxy.size.width * remaining / 100)
                    }
                }.frame(height: 4)
                HStack(spacing: 5) {
                    Text(window.label + " · " + QuotaFormatting.resetDescription(window.resetsAt, now: now))
                    Spacer(minLength: 0)
                    Text(freshLabel).foregroundStyle(state == "STALE" ? Color.orange : palette.secondary)
                }.font(.system(size: 9)).foregroundStyle(palette.secondary)
            } else {
                HStack {
                    Image(systemName: provider.balance != nil ? "creditcard" : "circle.dashed").font(.system(size: 10))
                    Text(provider.balance != nil ? "按实际账户余额展示" : "尚无可确认的额度数据").font(.system(size: 10))
                    Spacer()
                    Text(freshLabel).font(.system(size: 9))
                }.foregroundStyle(palette.secondary)
            }
            if expanded {
                Rectangle().fill(palette.border).frame(height: 1)
                ForEach(provider.windows.filter { $0.id != provider.primary?.id }) { window in
                    HStack {
                        Text(window.label).font(.system(size: 10))
                        Spacer()
                        Text(window.disabled == true ? "停用（含义未确认）" : window.usableRemaining(at: now).map { String(format: "%.0f%% 剩余", $0) } ?? "待确认").font(.system(size: 10)).monospacedDigit()
                    }.foregroundStyle(palette.secondary)
                }
                Text("来源：" + (provider.source.isEmpty ? "尚未接入" : provider.source)).font(.system(size: 9)).foregroundStyle(palette.secondary).textSelection(.enabled)
                if let observedAt = provider.observedAt {
                    Text("采集于 " + Date(timeIntervalSince1970: observedAt).formatted(date: .omitted, time: .standard)).font(.system(size: 9)).foregroundStyle(palette.secondary)
                }
            }
        }.padding(14).background(palette.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(palette.border, lineWidth: 1))
    }
}

struct QuotaPanel: View {
    let snapshot: QuotaSnapshot
    let demo: Bool
    let dark: Bool
    let now: Date
    var busy = false
    var message: String? = nil
    var toggleMode: (() -> Void)?
    var toggleTheme: (() -> Void)?
    var refresh: (() -> Void)?
    var pin: (() -> Void)?
    private var palette: Palette { Palette(dark: dark) }
    private var nextReset: (String, Double)? {
        snapshot.providers.compactMap { p -> (String, Double)? in
            guard p.status == "LIVE" || p.status == "DEMO", let epoch = p.primary?.resetsAt, epoch > now.timeIntervalSince1970 else { return nil }
            return (p.name, epoch)
        }.min { $0.1 < $1.1 }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(palette.ink)
                    Image(systemName: "chart.bar.xaxis").font(.system(size: 14, weight: .medium)).foregroundStyle(palette.background)
                }.frame(width: 28, height: 28)
                Text("余量").font(.system(size: 17, weight: .semibold))
                Text("QUOTA").font(.system(size: 8, weight: .medium)).tracking(2).foregroundStyle(palette.secondary)
                Spacer()
                Button(action: { pin?() }) { Image(systemName: "pin").font(.system(size: 12)).foregroundStyle(palette.secondary) }
                    .buttonStyle(.plain).help("固定在桌面")
            }.padding(.bottom, 22)
            HStack(alignment: .firstTextBaseline) {
                Text("留一点余量，\n继续做点好东西。")
                    .font(.system(size: 25, weight: .medium)).tracking(-0.8).lineSpacing(3)
                Spacer(minLength: 0)
            }.padding(.bottom, 12)
            HStack(spacing: 5) {
                Circle().fill(demo ? Color.orange : palette.accent).frame(width: 4, height: 4)
                if demo {
                    Text("设计预览 · 以下均为演示数据")
                } else if let next = nextReset {
                    Text("下一次恢复  " + next.0 + " · " + QuotaFormatting.resetDescription(next.1, now: now))
                } else { Text("真实额度 · 等待可确认的数据") }
            }.font(.system(size: 10)).foregroundStyle(palette.secondary).padding(.bottom, 18)
            VStack(spacing: 8) { ForEach(snapshot.providers) { ProviderRow(provider: $0, now: now, palette: palette) } }
            if let message {
                Text(message).font(.system(size: 10)).foregroundStyle(palette.secondary).padding(.top, 10)
            }
            HStack(spacing: 10) {
                Button(action: { refresh?() }) {
                    HStack(spacing: 5) {
                        Image(systemName: busy ? "hourglass" : "arrow.clockwise")
                        Text(busy ? "读取中" : "刷新额度")
                    }.font(.system(size: 10, weight: .medium)).foregroundStyle(palette.ink)
                }.buttonStyle(.plain).disabled(busy).help("执行只读额度探测")
                Spacer()
                Button(action: { toggleMode?() }) {
                    Text(demo ? "查看真实数据" : "设计预览").font(.system(size: 9)).foregroundStyle(palette.secondary)
                }.buttonStyle(.plain)
                Rectangle().fill(palette.border).frame(width: 1, height: 12)
                Button(action: { toggleTheme?() }) { Image(systemName: dark ? "sun.max" : "moon").font(.system(size: 12)).foregroundStyle(palette.secondary) }
                    .buttonStyle(.plain).help("切换浅色／深色")
            }.padding(.top, 18)
        }.padding(22).frame(width: 392).foregroundStyle(palette.ink)
            .background(palette.background)
            .overlay(alignment: .top) { Rectangle().fill(LinearGradient(colors: [providerColor("claude"), providerColor("agy"), providerColor("codex")], startPoint: .leading, endPoint: .trailing)).frame(height: 2).opacity(0.7) }
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .preferredColorScheme(dark ? .dark : .light)
    }
}

struct LivePanel: View {
    @ObservedObject var store: QuotaStore
    @ObservedObject private var controller = PanelController.shared
    var desktop = false
    @Environment(\.colorScheme) private var systemScheme
    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { timeline in
            if desktop && controller.collapsed {
                EdgeHandle(dock: controller.dock,
                    dark: store.theme == 0 ? systemScheme == .dark : store.theme == 2,
                    reveal: { controller.reveal() }).frame(width: 14, height: 44)
            } else {
            QuotaRail(snapshot: store.displaySnapshot,
                demo: store.demo, dark: store.theme == 0 ? systemScheme == .dark : store.theme == 2,
                now: ProcessInfo.processInfo.arguments.contains("--offline-agy") ? store.offlineUIClock ?? timeline.date : timeline.date, busy: store.busy, message: store.message,
                toggleMode: { store.demo.toggle(); store.message = nil },
                toggleTheme: { store.theme = (store.theme + 1) % 3 },
                refresh: { store.refresh() }, pin: { PanelController.shared.show(store: store) },
                connections: { PanelController.shared.showSettings(store: store) })
                .onHover { if desktop { controller.hover($0) } }
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var store: QuotaStore?
    static var userRequestedTermination = false
    private var systemPowerOff = false
    private var observers: [NSObjectProtocol] = []
    private var shuttingDown = false

    static func requestUserTermination() {
        userRequestedTermination = true
        NSApp.terminate(nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let store = Self.store {
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("--offline-deepseek-keys") {
                Task { @MainActor in
                    do { try await verifyDeepSeekKeys(store: store); exit(0) }
                    catch { print("FAIL: offline DeepSeek keys: \(error)"); exit(1) }
                }
                return
            }
            PanelController.shared.show(store: store)
            if arguments.contains("--offline-agy") {
                if arguments.contains("--verify-agy-ui") || arguments.contains("--verify-agy-ui-followup") {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        do { try await verifyOfflineAgyUI(store: store); exit(0) }
                        catch { print("FAIL: offline AGY UI: \(error)"); exit(1) }
                    }
                }
            } else if arguments.contains("--verify-login-plist") {
                let path = "/Applications/余量 AI Quota Monitor.app"
                let pass = (try? LoginItemManager.plistData(appPath: path)).flatMap(LoginItemManager.appPath(from:)) == path
                print(pass ? "PASS: login plist encodes the current app path" : "FAIL: login plist path mismatch")
                exit(pass ? 0 : 1)
            } else if arguments.contains("--verify-login-state") {
                let manager = LoginItemManager.shared
                print("enabled=\(manager.enabled) canManage=\(manager.canManage) plist=\(manager.plistURL.path)")
                exit(manager.enabled ? 0 : 1)
            } else if let index = arguments.firstIndex(of: "--set-login-item"), arguments.indices.contains(index + 1) {
                let value = arguments[index + 1] == "on"
                LoginItemManager.shared.setEnabled(value)
                print("enabled=\(LoginItemManager.shared.enabled) message=\(LoginItemManager.shared.statusMessage ?? "")")
                exit(LoginItemManager.shared.enabled == value ? 0 : 1)
            } else if arguments.contains("--verify-widget") {
                Task { @MainActor in
                    do { try await PanelController.shared.verifyWidget(); exit(0) }
                    catch { print("Widget verification failed: \(error)"); exit(1) }
                }
            } else if arguments.contains("--verify-key-window") {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    let controller = DeepSeekKeysWindowController.shared
                    // Synthesized page: the check must not reach the real platform.
                    controller.show(localPage: "<html><body><h1>official key page stand-in</h1></body></html>",
                                    save: { _ in false }, external: { false })
                    try? await Task.sleep(for: .milliseconds(800))
                    guard let window = controller.window, window.isVisible, let model = controller.model else {
                        print("FAIL: DeepSeek key window did not open"); exit(1)
                    }
                    let pass = model.isSynthetic && model.draft.input.isEmpty
                        && model.browser.decision(url: URL(string: "https://evil.test/"), isDownload: false, isPopup: false).isCancel
                    controller.release()
                    guard pass, controller.window == nil else {
                        print("FAIL: key window accepted state it must block"); exit(1)
                    }
                    print("PASS: DeepSeek key window opens, renders, blocks non-official navigation and releases")
                    exit(0)
                }
            } else if arguments.contains("--verify-connections-window") || arguments.contains("--verify-settings-window") {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    PanelController.shared.showSettings(store: store)
                    try? await Task.sleep(for: .milliseconds(600))
                    let visible = NSApp.windows.filter { $0.title == "余量 · 设置" && $0.isVisible }
                    let size = visible.first?.contentView?.fittingSize ?? .zero
                    let pass = visible.count == 1 && size.width >= 300 && size.height >= 300
                    for window in visible { window.close() }
                    print(pass ? "PASS: settings window opens from the desktop rail (\(Int(size.width))x\(Int(size.height)))" : "FAIL: settings window did not open")
                    exit(pass ? 0 : 1)
                }
            } else if arguments.contains("--verify-update-flow") {
                UpdateController.shared.start(store: store)
                Task { @MainActor in
                    await UpdateController.shared.check(manual: true)
                    for _ in 0..<20 {
                        if UpdateController.shared.pending != nil { break }
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                    guard UpdateController.shared.pending != nil else {
                        print("FAIL: update flow did not stage a package (\(UpdateController.shared.detail))")
                        exit(2)
                    }
                    UpdateController.shared.requestInstallNow()
                }
            } else {
                store.start()
                UpdateController.shared.start(store: store)
                LoginItemManager.shared.refresh()
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in Task { @MainActor in Self.store?.suspend() } })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                Self.store?.resume()
                PanelController.shared.validateScreenState()
            }
        })
        observers.append(center.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.systemPowerOff = true }
        })
    }
    func applicationWillTerminate(_ notification: Notification) { Self.store?.stop() }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if shuttingDown { return .terminateNow }
        guard Self.userRequestedTermination || systemPowerOff else {
            fputs("Warning: Spurious application termination request intercepted and cancelled.\n", stderr)
            PanelController.shared.validateScreenState()
            return .terminateCancel
        }
        if !ProcessInfo.processInfo.arguments.contains("--offline-agy"), Self.userRequestedTermination && !systemPowerOff && UpdateController.shared.shouldInstallOnQuit {
            if !UpdateController.shared.prepareInstallOnQuit() {
                fputs("Warning: update install helper could not be started; pending update retained.\n", stderr)
            }
        }
        shuttingDown = true
        Self.store?.stop()
        // Do not return .terminateLater here: NSApplication's termination
        // nested event loop does not reliably drain main-queue/Task replies.
        // Stop work synchronously; the on-quit updater waits for this PID.
        return .terminateNow
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let store = Self.store { PanelController.shared.show(store: store) }
        return true
    }
}

struct DesignBoard: View {
    let snapshot: QuotaSnapshot
    let demo: Bool
    let now: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("余量 / QUOTA").font(.system(size: 26, weight: .semibold)).foregroundStyle(Color(red: 0.16, green: 0.19, blue: 0.25))
                    Text(demo ? "macOS 原生界面 · 浅色与深色 · 演示数据" : "macOS 原生界面 · 真实采集结果 · 阶段预览").font(.system(size: 12)).foregroundStyle(Color.gray)
                }
                Spacer()
                Text("01 / NATIVE PREVIEW").font(.system(size: 9, weight: .medium)).tracking(2).foregroundStyle(Color.gray)
            }
            HStack(alignment: .top, spacing: 34) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("LIGHT / 暖白").font(.system(size: 9, weight: .medium)).tracking(2).foregroundStyle(Color.gray)
                    QuotaPanel(snapshot: snapshot, demo: demo, dark: false, now: now).shadow(color: .black.opacity(0.08), radius: 24, y: 14)
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("DARK / 石墨").font(.system(size: 9, weight: .medium)).tracking(2).foregroundStyle(Color.gray)
                    QuotaPanel(snapshot: snapshot, demo: demo, dark: true, now: now).shadow(color: .black.opacity(0.12), radius: 24, y: 14)
                }
            }
            Text("按真实周期展示 · 重置前后校验 · 数据过期可见").font(.system(size: 10)).foregroundStyle(Color.gray)
        }.padding(40).background(Color(red: 0.91, green: 0.925, blue: 0.94))
    }
}

@MainActor
func exportPreviews() throws {
    let destination = projectRoot.appendingPathComponent("artifacts/previews-v3", isDirectory: true)
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    let now = Date()
    let store = QuotaStore()
    // Synthetic only, never account data: an independent model-group bucket is exhausted
    // while the shared 5h pool is healthy. Gemini 4 Argon can reach exactly this state.
    var lowSnapshot = QuotaSnapshot.demo(at: now)
    lowSnapshot.providers[2].windows[2].remainingPercent = 0
    let views: [(String, AnyView)] = [
        ("rail-board", AnyView(RailDesignBoard(snapshot: .demo(at: now), demo: true, now: now))),
        ("rail-light", AnyView(QuotaRail(snapshot: .demo(at: now), demo: true, dark: false, now: now))),
        ("rail-dark", AnyView(QuotaRail(snapshot: .demo(at: now), demo: true, dark: true, now: now))),
        ("rail-detail", AnyView(RailDetails(provider: QuotaSnapshot.demo(at: now).providers[0], now: now, palette: Palette(dark: true)))),
        ("rail-antigravity-detail", AnyView(RailDetails(provider: QuotaSnapshot.demo(at: now).providers[2], now: now, palette: Palette(dark: true)))),
        ("rail-antigravity-low-detail", AnyView(RailDetails(provider: lowSnapshot.providers[2], now: now, palette: Palette(dark: true)))),
        ("rail-antigravity-low-detail-light", AnyView(RailDetails(provider: lowSnapshot.providers[2], now: now, palette: Palette(dark: false)))),
        ("rail-options-dark", AnyView(RailOptions(palette: Palette(dark: true), demo: true, toggleMode: {}, toggleTheme: {}, pin: {}, connections: {}))),
        ("rail-options-light", AnyView(RailOptions(palette: Palette(dark: false), demo: true, toggleMode: {}, toggleTheme: {}, pin: {}, connections: {}))),
        ("rail-low", AnyView(QuotaRail(snapshot: lowSnapshot, demo: true, dark: true, now: now))),
        ("rail-light-solid", AnyView(QuotaRail(snapshot: .demo(at: now), demo: true, dark: false, now: now, previewSolid: true))),
        ("rail-dark-solid", AnyView(QuotaRail(snapshot: .demo(at: now), demo: true, dark: true, now: now, previewSolid: true))),
        ("dock-collapsed-light", AnyView(PreviewDockShowcase(dark: false, revealed: false, now: now))),
        ("dock-collapsed-dark", AnyView(PreviewDockShowcase(dark: true, revealed: false, now: now))),
        ("dock-revealed-light", AnyView(PreviewDockShowcase(dark: false, revealed: true, now: now))),
        ("dock-revealed-dark", AnyView(PreviewDockShowcase(dark: true, revealed: true, now: now))),
        ("menubar-light", AnyView(PreviewMenuBarShowcase(dark: false, now: now))),
        ("menubar-dark", AnyView(PreviewMenuBarShowcase(dark: true, now: now))),
        ("deepseek-detail-light", AnyView(RailDetails(provider: QuotaSnapshot.demo(at: now).providers[4], now: now, palette: Palette(dark: false)))),
        ("deepseek-detail-dark", AnyView(RailDetails(provider: QuotaSnapshot.demo(at: now).providers[4], now: now, palette: Palette(dark: true)))),
        ("rail-live", AnyView(RailDesignBoard(snapshot: store.snapshot, demo: false, now: now)))
    ]
    for (name, view) in views {
        let renderer = ImageRenderer(content: view); renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { throw NSError(domain: "Preview", code: 1) }
        try png.write(to: destination.appendingPathComponent(name + ".png"), options: .atomic)
    }
    try exportRingMotion(to: destination.appendingPathComponent("ring-motion.gif"), now: now)
}

private func importDeepSeekKey(arguments: [String]) -> Int32 {
    do {
        if let index = arguments.firstIndex(of: "--import-deepseek-key-from-file"), arguments.indices.contains(index + 1) {
            try Credentials.importDeepSeekKey(fromFile: URL(fileURLWithPath: arguments[index + 1]))
        } else {
            try Credentials.importDeepSeekKey(fromEnvironment: ProcessInfo.processInfo.environment)
        }
        print("PASS: DeepSeek key saved to the local keychain")
        return 0
    } catch Credentials.ImportFailure.fileUnreadable {
        print("FAIL: key file unreadable"); return 2
    } catch Credentials.ImportFailure.keyNotFound {
        print("FAIL: DEEPSEEK_API_KEY missing or invalid in the source"); return 3
    } catch {
        print("FAIL: keychain save failed"); return 4
    }
}

@main
struct RexQuotaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store: QuotaStore
    @ObservedObject private var controller = PanelController.shared
    init() {
        let arguments = ProcessInfo.processInfo.arguments
        if (arguments.contains("--verify-agy-ui") || arguments.contains("--verify-agy-ui-followup")) && !arguments.contains("--offline-agy") {
            fputs("AGY UI verification requires --offline-agy\n", stderr)
            exit(2)
        }
        if arguments.contains("--verify-deepseek-keys") || arguments.contains("--offline-deepseek-keys") {
            guard arguments.contains("--verify-deepseek-keys"), arguments.contains("--offline-deepseek-keys"),
                  !arguments.contains("--offline-agy"),
                  let index = arguments.firstIndex(of: "--state-directory"), arguments.indices.contains(index + 1),
                  !arguments[index + 1].hasPrefix("--"),
                  arguments.dropFirst().enumerated().allSatisfy({ offset, arg in offset + 1 == index + 1 || ["--offline-deepseek-keys", "--verify-deepseek-keys", "--state-directory"].contains(arg) }) else {
                fputs("offline DeepSeek verification requires only --offline-deepseek-keys --verify-deepseek-keys --state-directory <new artifacts directory>\n", stderr)
                exit(2)
            }
            let url = URL(fileURLWithPath: arguments[index + 1]).standardizedFileURL
            guard (try? FileManager.default.attributesOfItem(atPath: url.path)) == nil,
                  (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == nil,
                  url.resolvingSymlinksInPath().path.hasPrefix(projectRoot.appendingPathComponent("artifacts").resolvingSymlinksInPath().path + "/") else {
                fputs("DeepSeek verification output must be a new ordinary directory beneath artifacts\n", stderr)
                exit(2)
            }
            do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
            catch { fputs("cannot create isolated output directory\n", stderr); exit(2) }
            let check = QuotaStore(keyCheckDirectory: url, reader: DeepSeekKeysFixture.reader, save: DeepSeekKeysFixture.save)
            _store = StateObject(wrappedValue: check); AppDelegate.store = check
            return
        }
        if !arguments.contains("--offline-agy"), arguments.contains("--import-deepseek-key-from-env") || arguments.contains("--import-deepseek-key-from-file") {
            exit(importDeepSeekKey(arguments: arguments))
        }
        let model = QuotaStore()
        _store = StateObject(wrappedValue: model)
        AppDelegate.store = model
        if ProcessInfo.processInfo.arguments.contains("--render-previews") {
            do { try exportPreviews(); print("Rendered native previews."); exit(0) }
            catch { fputs("Preview rendering failed.\n", stderr); exit(1) }
        }
    }
    var body: some Scene {
        MenuBarExtra(isInserted: Binding(get: { controller.dock != .top }, set: { _ in })) {
            LivePanel(store: store)
        } label: {
            // A TimelineView inside the status-item label triggers a macOS layout/update loop.
            // Keep the menu-bar glyph static; live values belong to the rail/popover.
            Image(systemName: "circle.circle").accessibilityLabel("余量")
        }.menuBarExtraStyle(.window)
        Window("余量 · 设计预览", id: "design") {
            RailDesignBoard(snapshot: .demo(at: Date()), demo: true, now: Date())
        }.windowStyle(.hiddenTitleBar).windowResizability(.contentSize)
    }
}
