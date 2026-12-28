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
    @Published var easterEggShowcase = false
    @Published var busy = false
    @Published var message: String?
    @Published var theme = 0 { didSet { savePreferences() } }
    @Published var proxy = "" { didSet { savePreferences() } }
    @Published var automaticUpdates = true { didSet { savePreferences(); UpdateController.shared.automaticUpdatesChanged() } }
    @Published var hideDisconnected = true { didSet { savePreferences() } }
    @Published var opticalEasterEggs = true { didSet { savePreferences() } }
    @Published var providerVisibility: [String: ProviderVisibilityMode] = [:] { didSet { savePreferences() } }
    @Published var settingsMessage: String?
    @Published var offlineUIClock: Date?
    @Published var burnRateReport: BurnRateReport?
    @Published var cliDiagnostics: [CLISourceDiagnostic] = []
    @Published var kernelState: KernelRuntimeState = .idle
    @Published var kernelActionBusy = false
    @Published var kernelActionMessage: String?
    private let demoSnapshot = QuotaSnapshot.demo(at: Date())
    var catalogProviders: [ProviderSnapshot] {
        if let kSnap = kernelState.lastSnapshot {
            return kSnap.mergedProviders(with: snapshot.providers)
        }
        return snapshot.providers
    }
    var displaySnapshot: QuotaSnapshot {
        if ProcessInfo.processInfo.arguments.contains("--offline-agy") { return snapshot }
        if easterEggShowcase { return Self.easterEggShowcaseSnapshot(at: Date()) }
        if demo { return demoSnapshot }
        return QuotaSnapshot(generatedAt: snapshot.generatedAt, providers: catalogProviders)
    }
    static func easterEggShowcaseSnapshot(at now: Date) -> QuotaSnapshot {
        let ts = now.timeIntervalSince1970
        func makeQuota(_ id: String, _ name: String, _ pct: Double, _ windowMin: Int = 300, reqs: Int? = nil) -> ProviderSnapshot {
            ProviderSnapshot(
                id: id, name: name, status: "LIVE", source: "showcase",
                observedAt: ts, note: "数字光学彩蛋试镜",
                windows: [QuotaWindow(id: "p", label: windowMin == 10080 ? "7d 额度" : "5h 额度", remainingPercent: pct, windowMinutes: windowMin, resetsAt: ts + 7200)],
                meterKind: .quota, requests24h: reqs
            )
        }
        let gemini = ProviderSnapshot(
            id: "gemini", name: "Gemini", status: "LIVE", source: "showcase",
            observedAt: ts, note: "七色棱镜 · 7 次调用",
            windows: [], meterKind: .activity, requests24h: 7
        )
        return QuotaSnapshot(generatedAt: ts, providers: [
            makeQuota("claude", "Claude", 55),
            makeQuota("codex", "Codex", 100),
            makeQuota("agy", "Antigravity", 77, 10080),
            gemini,
            makeQuota("minimax", "MiniMax", 88),
            makeQuota("mimo", "MiMo", 66),
            makeQuota("ollama", "Ollama", 42),
            makeQuota("deepseek", "DeepSeek", 0)
        ])
    }
    @Published private var balanceSeries: DeepSeekBalanceSeries?
    func deepSeekSpend(currency: String?, at now: Date) -> BalanceSpend? {
        guard !demo, let balanceSeries, balanceSeries.currency == currency else { return nil }
        return balanceSeries.spend(at: now)
    }
    private var savedBalanceSeries: DeepSeekBalanceSeries?
    private var balanceCredential: DeepSeekCredential?
    private var sessionBalanceScope = UUID()
    private var balanceHistoryURL: URL { stateDirectory.appendingPathComponent("balance-history.json") }
    private let snapshotURL: URL
    let stateDirectory: URL
    private var ledger = RefreshLedger()
    private var scheduler: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private var usageScanTask: Task<Void, Never>?
    private var lastUsageScanAt: Double = 0
    private let kernelCoordinator = KernelBridgeCoordinator()
    private var kernelSyncTask: Task<Void, Never>?
    private var lastKernelSyncAt: Double = 0
    private var generation = 0
    private var sleeping = false
    private var running = false
    private var deepSeekRevision = DeepSeekKeyRevision()
    init() {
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
            hideDisconnected = prefs.hideDisconnected ?? true
            opticalEasterEggs = prefs.opticalEasterEggs ?? true
            providerVisibility = prefs.providerVisibility ?? [:]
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
    private var lastExternalBillingLaunchAt: Date?

    func recordExternalBillingLaunch(at now: Date = Date()) {
        lastExternalBillingLaunchAt = now
    }

    func refreshIfReturningFromBilling(now: Date = Date()) {
        guard let launched = lastExternalBillingLaunchAt else { return }
        if now.timeIntervalSince(launched) <= 600 {
            lastExternalBillingLaunchAt = nil
            refresh()
            refreshKernelNow()
        } else {
            lastExternalBillingLaunchAt = nil
        }
    }

    func refresh() {
        begin(ids: QuotaSnapshot.disconnected.providers.map(\.id), manualRefresh: true)
        scheduleLocalUsageScanIfDue(force: true)
        scheduleKernelSyncIfDue(force: true)
    }
    /// Shows the chosen AGY account immediately from the rows already read, then syncs via full_bridge or native fallback.
    func preferAgyAccount(_ id: String) throws {
        let now = Date()
        if kernelState.canMutate {
            ledger.preferAgyAccount(id, at: now)
            snapshot = QuotaSnapshot(providers: ledger.providers)
            let coordinator = kernelCoordinator
            Task { [weak self] in
                do {
                    _ = try await coordinator.preferAgyAccount(id, now: Date())
                    let latest = await coordinator.state()
                    guard let self else { return }
                    self.applyKernelState(latest)
                    if !self.applyConvergedAgyFromKernelState(latest, at: Date()) {
                        self.begin(ids: ["agy"])
                    }
                } catch {
                    guard let self else { return }
                    try? AntigravityAccountControl.setPreferredAccount(id)
                    self.begin(ids: ["agy"])
                }
            }
            return
        }
        try AntigravityAccountControl.setPreferredAccount(id)
        ledger.preferAgyAccount(id, at: now)
        snapshot = QuotaSnapshot(providers: ledger.providers)
        begin(ids: ["agy"])
    }
    func start() {
        guard !running else { return }; running = true
        modeChanged()
    }
    func suspend() { sleeping = true; stopTasks() }
    func resume() { sleeping = false; modeChanged() }
    func stop() {
        running = false
        stopTasks()
        let coordinator = kernelCoordinator
        Task.detached { await coordinator.shutdown() }
    }
    func shutdown() async {
        let pending = operation
        running = false
        stopTasks()
        await pending?.value
        await kernelCoordinator.shutdown()
    }
    private func stopTasks() {
        generation += 1; scheduler?.cancel(); scheduler = nil; operation?.cancel(); operation = nil
        usageScanTask?.cancel(); usageScanTask = nil
        kernelSyncTask?.cancel(); kernelSyncTask = nil
        busy = false
    }
    func scanLocalUsageNow() {
        scheduleLocalUsageScanIfDue(force: true)
    }
    func refreshKernelNow() {
        scheduleKernelSyncIfDue(force: true)
    }
    func resetKernelBreaker(provider: String? = nil) {
        guard kernelState.canMutate, !kernelActionBusy else { return }
        kernelActionBusy = true
        kernelActionMessage = nil
        let coordinator = kernelCoordinator
        Task { [weak self] in
            defer { self?.kernelActionBusy = false }
            do {
                let res = try await coordinator.resetBreaker(provider: provider)
                let latest = await coordinator.state()
                guard let self else { return }
                self.applyKernelState(latest)
                let cleared = res.clearedProviders ?? []
                self.kernelActionMessage = cleared.isEmpty
                    ? "当前无打开的熔断器"
                    : "已复位熔断：\(cleared.joined(separator: ", "))"
            } catch {
                self?.kernelActionMessage = "熔断复位失败：\(Self.describeKernelError(error))"
            }
        }
    }
    func triggerKernelRefresh(force: Bool = true) {
        guard kernelState.canMutate, !kernelActionBusy else { return }
        kernelActionBusy = true
        kernelActionMessage = nil
        let coordinator = kernelCoordinator
        Task { [weak self] in
            defer { self?.kernelActionBusy = false }
            do {
                let res = try await coordinator.triggerRefresh(force: force)
                let latest = await coordinator.state()
                guard let self else { return }
                self.applyKernelState(latest)
                let count = res.refreshedAccounts?.count ?? 0
                self.kernelActionMessage = count > 0
                    ? "内核快照已刷新（已探测 \(count) 个 AGY 账号）"
                    : "内核快照已刷新"
                if !self.applyConvergedAgyFromKernelState(latest, at: Date()) {
                    self.begin(ids: ["agy"])
                }
            } catch {
                self?.kernelActionMessage = "内核刷新失败：\(Self.describeKernelError(error))"
            }
        }
    }
    func setProviderBudget(
        providerID: String,
        limitUSD: Double?,
        action: String? = nil,
        completion: (@MainActor (Result<KernelControlResult, Error>) -> Void)? = nil
    ) {
        guard kernelState.canMutate else {
            completion?(.failure(KernelDiscoveryError.readOnlyMode))
            return
        }
        guard !kernelActionBusy else { return }
        kernelActionBusy = true
        kernelActionMessage = nil
        let coordinator = kernelCoordinator
        Task { [weak self] in
            defer { self?.kernelActionBusy = false }
            do {
                let res = try await coordinator.setProviderBudget(provider: providerID, limitUSD: limitUSD, action: action)
                let latest = await coordinator.state()
                guard let self else { return }
                self.applyKernelState(latest)
                if let limit = res.limitUSD {
                    self.kernelActionMessage = String(format: "已设置 %@ 24h 预算上限 $%.2f", providerID, limit)
                } else {
                    self.kernelActionMessage = "已清除 \(providerID) 24h 预算上限"
                }
                completion?(.success(res))
            } catch {
                self?.kernelActionMessage = "预算设置失败：\(Self.describeKernelError(error))"
                completion?(.failure(error))
            }
        }
    }
    @discardableResult
    private func applyConvergedAgyFromKernelState(_ state: KernelRuntimeState, at now: Date = Date()) -> Bool {
        guard !demo, !ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return false }
        guard let projected = KernelBridgeCoordinator.projectAgySnapshot(
            from: state,
            configuredModel: lastKnownAntigravityModel,
            now: now
        ) else { return false }
        checkAntigravityModelChange()
        if ledger.accept(projected, at: now) {
            snapshot = QuotaSnapshot(providers: ledger.providers)
            saveSnapshot()
        }
        return true
    }
    private static func describeKernelError(_ error: Error) -> String {
        guard let kerr = error as? KernelDiscoveryError else { return error.localizedDescription }
        switch kerr {
        case .readOnlyMode: return "当前为只读模式"
        case .missingBridgeToken: return "未找到本机 bridge_token"
        case .httpStatus(let code, _): return "HTTP \(code)"
        case .nonLoopbackURL: return "拒绝非回环地址"
        case .sidecarNotFound: return "未打包 Sidecar"
        case .sidecarLaunchFailed(let msg): return msg
        case .incompatibleSchema(let got, let want): return "Schema v\(got) < v\(want)"
        case .invalidHandshake(let msg): return msg
        }
    }
    private func applyKernelState(_ next: KernelRuntimeState) {
        if let existing = kernelState.lastSnapshot, let incoming = next.lastSnapshot, incoming.generatedAt < existing.generatedAt {
            return
        }
        kernelState = next
    }
    private func scheduleKernelSyncIfDue(force: Bool) {
        guard !demo, !sleeping,
              !ProcessInfo.processInfo.arguments.contains("--offline-agy"),
              !ProcessInfo.processInfo.arguments.contains("--render-previews"),
              kernelSyncTask == nil else { return }
        let now = Date()
        guard force || now.timeIntervalSince1970 - lastKernelSyncAt >= 30 else { return }
        lastKernelSyncAt = now.timeIntervalSince1970
        let coordinator = kernelCoordinator
        kernelSyncTask = Task { [weak self] in
            let state = await coordinator.poll(now: now)
            guard !Task.isCancelled, let self else { return }
            self.applyKernelState(state)
            if state.isFullBridge {
                _ = self.applyConvergedAgyFromKernelState(state, at: Date())
            }
            self.kernelSyncTask = nil
        }
    }
    private func scheduleLocalUsageScanIfDue(force: Bool) {
        guard !demo, !sleeping,
              !ProcessInfo.processInfo.arguments.contains("--offline-agy"),
              !ProcessInfo.processInfo.arguments.contains("--render-previews"),
              usageScanTask == nil else { return }
        let now = Date()
        guard force || now.timeIntervalSince1970 - lastUsageScanAt >= 60 else { return }
        lastUsageScanAt = now.timeIntervalSince1970
        let scanner = LocalUsageScanner(stateDirectory: stateDirectory)
        usageScanTask = Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                scanner.scanWithDiagnostics(now: now)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.burnRateReport = result?.report
            self.cliDiagnostics = result?.diagnostics ?? []
            self.usageScanTask = nil
        }
    }
    private func modeChanged() {
        stopTasks()
        guard running, !demo, !sleeping else { return }
        // One coalesced timer, no per-provider permanent process or animation loop.
        scheduler = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.checkAntigravityModelChange()
                self.begin(ids: self.ledger.ready(at: Date()))
                self.scheduleLocalUsageScanIfDue(force: false)
                self.scheduleKernelSyncIfDue(force: false)
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
        }
    }
    private func begin(ids: [String], manualRefresh: Bool = false) {
        guard !demo, !sleeping, !ids.isEmpty, !ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return }
        if operation != nil {
            guard manualRefresh else { return }
            operation?.cancel()
            operation = nil
        }
        do { try ensureDirectory() } catch { message = "本机缓存目录不可写，未开始读取"; return }
        busy = true; message = nil
        generation += 1; let token = generation
        let revision = deepSeekRevision.value
        let client = ProviderClient(stateDirectory: stateDirectory, proxy: proxy)
        let coordinator = kernelCoordinator
        let agyModel = lastKnownAntigravityModel
        operation = Task { @MainActor [weak self] in
            await withTaskGroup(of: (ProviderSnapshot, DeepSeekCredential?, KernelRuntimeState?).self) { group in
                for id in ids {
                    group.addTask {
                        if id == "deepseek" {
                            let ds = await client.readDeepSeek()
                            return (ds.snapshot, ds.credential, nil)
                        }
                        if id == "agy" {
                            let resolved = await coordinator.resolveConvergedAgySnapshot(
                                configuredModel: agyModel,
                                forceRefreshIfStale: true,
                                now: Date(),
                                maxAgeSeconds: manualRefresh ? 15 : 120
                            )
                            if let converged = resolved.provider {
                                return (converged, nil, resolved.state)
                            }
                            return (await client.read(id), nil, resolved.state)
                        }
                        return (await client.read(id), nil, nil)
                    }
                }
                for await (result, credential, updatedKernelState) in group {
                    if let updatedKernelState, !Task.isCancelled, let self, self.generation == token {
                        self.applyKernelState(updatedKernelState)
                    }
                    guard !Task.isCancelled, let self, self.generation == token else { group.cancelAll(); continue }
                    // A save may land while this read is in flight; its balance belongs to
                    // the previous key and must not be shown for the new one.
                    if result.id == "deepseek" {
                        guard self.deepSeekRevision.accepts(revision) else { continue }
                        if let credential, credential != Credentials.deepSeekCredential() {
                            self.balanceCredential = nil
                            self.balanceSeries = nil
                            self.savedBalanceSeries = nil
                            self.ledger.invalidateDeepSeek(at: Date())
                            self.snapshot = QuotaSnapshot(providers: self.ledger.providers)
                            self.saveSnapshot()
                            continue
                        }
                    }
                    if result.id == "agy" { self.checkAntigravityModelChange() }
                    let now = Date()
                    let accepted = self.ledger.accept(result, at: now)
                    // A read that started before a manual switch carries the old order; the
                    // preference file is what the bridge follows, so the display follows it too.
                    if result.id == "agy", let preferred = AntigravityAccountControl.preferredAccount(),
                       let shown = self.ledger.providers.first(where: { $0.id == "agy" }), shown.agyActiveAccount != preferred {
                        self.ledger.preferAgyAccount(preferred, at: now)
                    }
                    if let credential { self.recordDeepSeekBalance(result, accepted: accepted, credential: credential, at: now) }
                    self.snapshot = QuotaSnapshot(providers: self.ledger.providers)
                    self.saveSnapshot()
                }
            }
            guard let self, self.generation == token else { return }
            self.busy = false; self.operation = nil
        }
    }
    func visibilityMode(for providerID: String) -> ProviderVisibilityMode {
        providerVisibility[providerID] ?? .auto
    }
    func setVisibilityMode(_ mode: ProviderVisibilityMode, for providerID: String) {
        if mode == .auto {
            providerVisibility.removeValue(forKey: providerID)
        } else {
            providerVisibility[providerID] = mode
        }
    }
    private struct Preferences: Codable {
        var theme: Int
        var proxy: String
        var automaticUpdates: Bool?
        var hideDisconnected: Bool?
        var opticalEasterEggs: Bool?
        var providerVisibility: [String: ProviderVisibilityMode]?
    }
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
        guard !ProcessInfo.processInfo.arguments.contains("--render-previews"), !ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return }
        do { try write(Preferences(theme: theme, proxy: proxy, automaticUpdates: automaticUpdates, hideDisconnected: hideDisconnected, opticalEasterEggs: opticalEasterEggs, providerVisibility: providerVisibility), to: stateDirectory.appendingPathComponent("preferences.json")) }
        catch { settingsMessage = "外观、连接与更新设置未能保存" }
    }
    private func saveSnapshot() {
        guard !ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return }
        var persisted = snapshot
        persisted.providers = persisted.providers.map { $0.id == "agy" ? QuotaSnapshot.disconnected.providers[2] : $0 }
        do { try write(persisted, to: snapshotURL) }
        catch { message = "本次值已显示，本机缓存未能保存" }
    }
    private func recordDeepSeekBalance(_ result: ProviderSnapshot, accepted: Bool, credential: DeepSeekCredential, at now: Date) {
        guard accepted else { return }
        if balanceCredential != credential {
            balanceCredential = credential
            sessionBalanceScope = UUID()
            balanceSeries = nil
        }
        let scope = credential.scope ?? sessionBalanceScope
        let previous = balanceSeries ?? (credential.scope == nil ? nil : savedBalanceSeries)
        guard let series = DeepSeekBalanceSeries.recording(result, accepted: accepted, scope: scope, previous: previous, at: now) else { return }
        balanceSeries = series
        if credential.scope != nil {
            do {
                try write(series, to: balanceHistoryURL)
                savedBalanceSeries = series
            } catch { message = "本次余额已显示，消耗历史未能保存" }
        }
    }
    private func loadBalanceHistory() {
        guard !demo, let data = try? Data(contentsOf: balanceHistoryURL), data.count <= 64 * 1024 else { return }
        savedBalanceSeries = try? JSONDecoder().decode(DeepSeekBalanceSeries.self, from: data)
    }
    func saveConnection(key: String, proxy proposed: String) {
        guard !ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return }
        let address = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty {
            guard let url = URL(string: address), url.scheme == "http", url.host != nil, let port = url.port, (1...65535).contains(port), url.user == nil, url.password == nil,
                url.path.isEmpty || url.path == "/", url.query == nil, url.fragment == nil else {
                settingsMessage = "代理格式应为 http://主机:端口，不含账号或路径"; return
            }
        }
        let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !secret.isEmpty {
            guard (10...4096).contains(secret.count), !secret.contains(where: { $0.isWhitespace || $0.isNewline }), Credentials.saveDeepSeek(secret) else {
                settingsMessage = "密钥未能保存到本机钥匙串"; return
            }
            deepSeekRevision.didSave()
            balanceCredential = nil
            balanceSeries = nil
            savedBalanceSeries = nil
            ledger.invalidateDeepSeek(at: Date())
            snapshot = QuotaSnapshot(providers: ledger.providers)
            saveSnapshot()
        }
        proxy = address; settingsMessage = "设置已保存；密钥不会出现在文件或日志中"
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
    var track: Color { dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12) }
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
        case "deepseek": return Color(red: 0.15, green: 0.35, blue: 0.68)
        case "gemini": return Color(red: 0.15, green: 0.39, blue: 0.78)
        case "qwen": return Color(red: 0.35, green: 0.22, blue: 0.71)
        case "kimi": return Color(red: 0.09, green: 0.49, blue: 0.60)
        case "zai": return Color(red: 0.17, green: 0.36, blue: 0.76)
        case "minimax": return Color(red: 0.72, green: 0.18, blue: 0.32)
        case "mimo": return Color(red: 0.76, green: 0.33, blue: 0.08)
        case "ollama": return Color(red: 0.28, green: 0.31, blue: 0.35)
        case "wenqu_pool", "wenyuan_pool": return Color(red: 0.08, green: 0.52, blue: 0.56)
        default:
            let fallback: [Color] = [
                Color(red: 0.22, green: 0.42, blue: 0.68),
                Color(red: 0.45, green: 0.32, blue: 0.66),
                Color(red: 0.18, green: 0.47, blue: 0.44),
                Color(red: 0.64, green: 0.36, blue: 0.22)
            ]
            let hash = id.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
            return fallback[abs(hash) % fallback.count]
        }
    }
    switch id {
    case "claude": return Color(red: 0.90, green: 0.57, blue: 0.42)
    case "codex": return Color(red: 0.34, green: 0.78, blue: 0.68)
    case "agy": return Color(red: 0.55, green: 0.62, blue: 1.00)
    case "grok": return Color(red: 0.72, green: 0.67, blue: 0.84)
    case "deepseek": return Color(red: 0.38, green: 0.68, blue: 1.00)
    case "gemini": return Color(red: 0.42, green: 0.72, blue: 1.00)
    case "qwen": return Color(red: 0.66, green: 0.54, blue: 1.00)
    case "kimi": return Color(red: 0.30, green: 0.82, blue: 0.95)
    case "zai": return Color(red: 0.44, green: 0.66, blue: 1.00)
    case "minimax": return Color(red: 0.98, green: 0.44, blue: 0.56)
    case "mimo": return Color(red: 0.99, green: 0.58, blue: 0.30)
    case "ollama": return Color(red: 0.80, green: 0.83, blue: 0.88)
    case "wenqu_pool", "wenyuan_pool": return Color(red: 0.24, green: 0.80, blue: 0.78)
    default:
        let fallback: [Color] = [
            Color(red: 0.48, green: 0.72, blue: 0.98),
            Color(red: 0.72, green: 0.58, blue: 0.96),
            Color(red: 0.40, green: 0.80, blue: 0.72),
            Color(red: 0.94, green: 0.62, blue: 0.44)
        ]
        let hash = id.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        return fallback[abs(hash) % fallback.count]
    }
}

func remainingText(_ p: ProviderSnapshot, now: Date) -> String {
    if let balance = p.balance {
        return (p.currency == "CNY" ? "¥" : p.currency == "USD" ? "$" : "") + balance
    }
    if let headline = p.headlineRemaining(at: now) {
        return QuotaFormatting.percent(headline)
    }
    if p.meterKind == .activity {
        if p.breakerOpen == true { return "熔断" }
        if let reqs = p.requests24h, reqs > 0 { return "\(reqs)次" }
        if p.status == "LIVE" { return "在线" }
    }
    return "—"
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
                    let agyHeadline = provider.id == "agy" ? provider.agyDisplayHeadline(at: now) : nil
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(remainingText(provider, now: now)).font(.system(size: 24, weight: .medium, design: .rounded)).monospacedDigit()
                            .foregroundStyle((provider.headlineRemaining(at: now) ?? 100) < 15 ? Color.orange : palette.ink)
                        Text(provider.balance != nil ? "可用余额" : provider.id == "agy" ? (agyHeadline.map { "剩余 · \($0.label)" } ?? "额度概览") : "剩余额度").font(.system(size: 9)).foregroundStyle(palette.secondary)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let agyHeadline = provider.id == "agy" ? provider.agyDisplayHeadline(at: now) : nil {
                // One named pool instead of an arc for a pool that is not shared.
                HStack(spacing: 5) {
                    Text((agyHeadline.matchedGroup ?? "可用分组最低") + " · " + agyHeadline.label)
                    Spacer(minLength: 0)
                    Text(freshLabel).foregroundStyle(state == "STALE" ? Color.orange : palette.secondary)
                }.font(.system(size: 9)).foregroundStyle(palette.secondary)
                if let third = provider.agyThirdPartyWeekly {
                    HStack(spacing: 5) {
                        Text("Claude/GPT 本周剩余")
                        Spacer(minLength: 0)
                        Text(QuotaFormatting.percent(third.usableRemaining(at: now))).monospacedDigit()
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.ink)
                    }.font(.system(size: 10, weight: .medium)).foregroundStyle(palette.secondary)
                }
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
    @ViewBuilder
    private var headerTitle: some View {
        Text("余量").font(.system(size: 17, weight: .semibold))
        Text("QUOTA").font(.system(size: 8, weight: .medium)).tracking(2).foregroundStyle(palette.secondary)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(palette.ink)
                    Image(systemName: "chart.bar.xaxis").font(.system(size: 14)).foregroundStyle(palette.background)
                }.frame(width: 28, height: 28)
                headerTitle
                Spacer()
                Button(action: { pin?() }) { Image(systemName: "pin").font(.system(size: 12)).foregroundStyle(palette.secondary) }
                    .buttonStyle(.plain).help("固定在桌面")
            }.fontWeight(.medium).padding(.bottom, 22)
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
                demo: store.demo || store.easterEggShowcase,
                easterEggShowcase: store.easterEggShowcase,
                dark: store.theme == 0 ? systemScheme == .dark : store.theme == 2,
                now: ProcessInfo.processInfo.arguments.contains("--offline-agy") ? store.offlineUIClock ?? timeline.date : timeline.date, busy: store.busy, message: store.message,
                hideDisconnected: store.hideDisconnected,
                opticalEasterEggs: store.opticalEasterEggs,
                providerVisibility: store.providerVisibility,
                setProviderVisibility: { id, mode in store.setVisibilityMode(mode, for: id) },
                kernelSnapshot: store.kernelState.lastSnapshot,
                kernelCanMutate: store.kernelState.canMutate,
                resetKernelBreaker: { store.resetKernelBreaker() },
                toggleMode: { store.easterEggShowcase = false; store.demo.toggle(); store.message = nil },
                toggleEasterEggShowcase: { store.easterEggShowcase.toggle(); if store.easterEggShowcase { store.demo = false }; store.message = nil },
                toggleTheme: { store.theme = (store.theme + 1) % 3 },
                refresh: { store.refresh() }, pin: { PanelController.shared.show(store: store) },
                connections: { PanelController.shared.showSettings(store: store) })
                .fixedSize(horizontal: false, vertical: true)
                .background {
                    if desktop {
                        GeometryReader { proxy in
                            Color.clear
                                .onAppear { controller.updateRailSize(proxy.size) }
                                .onChange(of: proxy.size) { _, newSize in
                                    controller.updateRailSize(newSize)
                                }
                        }
                    }
                }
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
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in Self.store?.refreshIfReturningFromBilling() }
        })
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "rexquota" {
            if url.host?.lowercased() == "topup-done" || url.path.contains("topup-done") {
                Self.store?.refresh()
                Self.store?.refreshKernelNow()
            }
        }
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
    let demoBurnReport = BurnRateReport(
        activeRatePerHour: 42_500,
        rate15mPerHour: 48_000,
        rate60mPerHour: 34_250,
        estimatedTimeToEmpty: nil,
        status: .safe,
        cliShares: [
            CLIShare(cli: "claude", weightedUnits: 460_000, sharePercent: 46),
            CLIShare(cli: "codex", weightedUnits: 310_000, sharePercent: 31),
            CLIShare(cli: "gemini", weightedUnits: 180_000, sharePercent: 18),
            CLIShare(cli: "dsh", weightedUnits: 50_000, sharePercent: 5),
        ],
        cliDetails: [:],
        totalRequests24h: 42,
        totalFreshInput24h: 128_400,
        totalCacheRead24h: 272_800,
        totalCacheWrite24h: 0,
        totalOutput24h: 34_200,
        overallCacheHitPercent: 68,
        topProjects24h: [
            ProjectUsage(project: "api-gateway", cli: "claude", weightedUnits: 460_000, requestCount: 19),
            ProjectUsage(project: "web-studio", cli: "codex", weightedUnits: 310_000, requestCount: 14),
            ProjectUsage(project: "cli-tools", cli: "gemini", weightedUnits: 180_000, requestCount: 9),
        ],
        dailyTrend7d: [
            DailyUsageBucket(dayLabel: "12/2", weightedUnits: 210_000, requestCount: 18, isToday: false),
            DailyUsageBucket(dayLabel: "12/3", weightedUnits: 340_000, requestCount: 27, isToday: false),
            DailyUsageBucket(dayLabel: "12/4", weightedUnits: 180_000, requestCount: 14, isToday: false),
            DailyUsageBucket(dayLabel: "12/5", weightedUnits: 490_000, requestCount: 39, isToday: false),
            DailyUsageBucket(dayLabel: "12/6", weightedUnits: 620_000, requestCount: 51, isToday: false),
            DailyUsageBucket(dayLabel: "12/7", weightedUnits: 410_000, requestCount: 33, isToday: false),
            DailyUsageBucket(dayLabel: "今", weightedUnits: 540_000, requestCount: 42, isToday: true),
        ],
        spike: nil
    )
    let demoClaudeDetail = CLIUsageDetail(
        cli: "claude",
        requestCount: 19,
        freshInput: 58_600,
        cacheRead: 164_200,
        cacheWrite: 0,
        billableOutput: 15_400,
        cacheHitPercent: 74,
        topProject: "api-gateway",
        activeRatePerHour: 24_000,
        status: .safe,
        spike: nil
    )
    let views: [(String, AnyView)] = [
        ("rail-board", AnyView(RailDesignBoard(snapshot: .demo(at: now), demo: true, now: now))),
        ("rail-light", AnyView(QuotaRail(snapshot: .demo(at: now), demo: true, dark: false, now: now))),
        ("rail-dark", AnyView(QuotaRail(snapshot: .demo(at: now), demo: true, dark: true, now: now))),
        ("rail-detail", AnyView(RailDetails(provider: QuotaSnapshot.demo(at: now).providers[0], now: now, palette: Palette(dark: true), previewStatic: true, previewLocalUsage: demoClaudeDetail))),
        ("rail-detail-light", AnyView(RailDetails(provider: QuotaSnapshot.demo(at: now).providers[0], now: now, palette: Palette(dark: false), previewStatic: true, previewLocalUsage: demoClaudeDetail))),
        ("rail-detail-dark", AnyView(RailDetails(provider: QuotaSnapshot.demo(at: now).providers[0], now: now, palette: Palette(dark: true), previewStatic: true, previewLocalUsage: demoClaudeDetail))),
        ("global-usage-light", AnyView(GlobalUsagePopover(report: demoBurnReport, palette: Palette(dark: false)))),
        ("global-usage-dark", AnyView(GlobalUsagePopover(report: demoBurnReport, palette: Palette(dark: true)))),
        ("rail-antigravity-detail", AnyView(RailDetails(provider: QuotaSnapshot.demo(at: now).providers[2], now: now, palette: Palette(dark: true), previewStatic: true))),
        ("rail-antigravity-low-detail", AnyView(RailDetails(provider: lowSnapshot.providers[2], now: now, palette: Palette(dark: true), previewStatic: true))),
        ("rail-antigravity-low-detail-light", AnyView(RailDetails(provider: lowSnapshot.providers[2], now: now, palette: Palette(dark: false), previewStatic: true))),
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
        ("deepseek-detail-light", AnyView(RailDetails(provider: QuotaSnapshot.demo(at: now).providers[4], now: now, palette: Palette(dark: false), previewStatic: true))),
        ("deepseek-detail-dark", AnyView(RailDetails(provider: QuotaSnapshot.demo(at: now).providers[4], now: now, palette: Palette(dark: true), previewStatic: true))),
        ("rail-live", AnyView(RailDesignBoard(snapshot: store.snapshot, demo: false, now: now))),
        ("v3-showcase-board", AnyView(V3VisualShowcaseBoard(now: now)))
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
        // faber-allow: chrome-native Design preview board displays frameless rail specimens
        }.windowStyle(.hiddenTitleBar).windowResizability(.contentSize)
    }
}
