import Foundation
import Security
import LocalAuthentication
import CFNetwork
import CryptoKit
import QuotaCore

// Stored with the Keychain item, never in the balance history. The proof lets
// newer readers reject a scope left behind by old builds that only update data.
private struct DeepSeekScopeMarker: Codable {
    let scope: UUID
    let proof: Data

    init(key: Data) {
        scope = UUID()
        proof = Data(HMAC<SHA256>.authenticationCode(for: Self.context(scope), using: SymmetricKey(data: key)))
    }

    func matches(_ key: Data) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: Self.context(scope), using: SymmetricKey(data: key))
    }

    private static func context(_ scope: UUID) -> Data { Data("rex-quota.balance-history.v1:\(scope.uuidString)".utf8) }
}

package struct DeepSeekCredential: Equatable, Sendable {
    fileprivate let key: String
    package let scope: UUID?
}

// Intentionally retains macOS file-based keychain interaction suppression APIs.
// LAContext alone does not suppress legacy ACL/unlock dialogs on file-based keychains,
// and on recent macOS builds LAContext.interactionNotAllowed can read back false unless
// kSecUseAuthenticationUI is also set to kSecUseAuthenticationUIFail.
private protocol LegacyKeychainInteractionBridge: Sendable {
    static func getUserInteractionAllowed(_ state: UnsafeMutablePointer<DarwinBoolean>) -> OSStatus
    static func setUserInteractionAllowed(_ state: Bool) -> OSStatus
    static var useAuthenticationUIFail: CFString { get }
}

private enum SystemLegacyKeychainBridge: LegacyKeychainInteractionBridge {
    @available(*, deprecated)
    static func getUserInteractionAllowed(_ state: UnsafeMutablePointer<DarwinBoolean>) -> OSStatus {
        SecKeychainGetUserInteractionAllowed(state)
    }

    @available(*, deprecated)
    static func setUserInteractionAllowed(_ state: Bool) -> OSStatus {
        SecKeychainSetUserInteractionAllowed(state)
    }

    @available(*, deprecated)
    static var useAuthenticationUIFail: CFString {
        kSecUseAuthenticationUIFail
    }
}

package enum LegacyKeychainInteraction: Sendable {
    private static var bridge: any LegacyKeychainInteractionBridge.Type { SystemLegacyKeychainBridge.self }

    package static func getUserInteractionAllowed(_ state: UnsafeMutablePointer<DarwinBoolean>) -> OSStatus {
        bridge.getUserInteractionAllowed(state)
    }

    package static func setUserInteractionAllowed(_ state: Bool) -> OSStatus {
        bridge.setUserInteractionAllowed(state)
    }

    package static var useAuthenticationUIFail: CFString {
        bridge.useAuthenticationUIFail
    }
}

public enum Credentials {
    public static let service = "local.rex.quota.deepseek"
    // SecKeychain's interaction setting is process-wide. Serialize reads and writes
    // so a user-initiated save cannot overlap a silent scheduled read.
    private static let keychainLock = NSLock()
    public static func read(service: String, account: String? = nil) -> Data? {
        read(service: service, account: account, copyMatching: SecItemCopyMatching)
    }
    // A test seam at the Security boundary; production always uses SecItemCopyMatching.
    package static func read(service: String, account: String? = nil,
                     copyMatching: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus) -> Data? {
        readItem(service: service, account: account, attributes: false, copyMatching: copyMatching) as? Data
    }
    private static func readItem(service: String, account: String? = nil, attributes: Bool,
                                 copyMatching: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus) -> CFTypeRef? {
        keychainLock.lock()
        defer { keychainLock.unlock() }
        // LAContext suppresses modern authentication, but file-based macOS keychains
        // also have legacy ACL/unlock dialogs. Fail closed if we cannot disable them.
        var previous: DarwinBoolean = false
        guard LegacyKeychainInteraction.getUserInteractionAllowed(&previous) == errSecSuccess,
              LegacyKeychainInteraction.setUserInteractionAllowed(false) == errSecSuccess else { return nil }
        defer { _ = LegacyKeychainInteraction.setUserInteractionAllowed(previous.boolValue) }
        let context = LAContext(); context.interactionNotAllowed = true
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context,
            // Compatibility fallback: on this macOS, LAContext's setter reads back
            // false. The query itself must also explicitly refuse authentication UI.
            kSecUseAuthenticationUI as String: LegacyKeychainInteraction.useAuthenticationUIFail]
        if let account { query[kSecAttrAccount as String] = account }
        if attributes { query[kSecReturnAttributes as String] = true }
        var result: CFTypeRef?
        guard copyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result
    }
    package static func deepSeekCredential(environment: [String: String] = ProcessInfo.processInfo.environment,
                                           copyMatching: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemCopyMatching) -> DeepSeekCredential? {
        let item = readItem(service: service, account: "api-key", attributes: true, copyMatching: copyMatching) as? [String: Any]
        if let data = item?[kSecValueData as String] as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty {
            let marker = (item?[kSecAttrGeneric as String] as? Data).flatMap { try? JSONDecoder().decode(DeepSeekScopeMarker.self, from: $0) }
            return DeepSeekCredential(key: key, scope: marker.flatMap { $0.matches(data) ? $0.scope : nil })
        }
        return environment["DEEPSEEK_API_KEY"].flatMap { $0.isEmpty ? nil : DeepSeekCredential(key: $0, scope: nil) }
    }
    public static func saveDeepSeek(_ key: String) -> Bool {
        saveDeepSeek(key, update: SecItemUpdate, add: SecItemAdd)
    }
    package static func saveDeepSeek(_ key: String, update: (CFDictionary, CFDictionary) -> OSStatus,
                                    add: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus) -> Bool {
        keychainLock.lock()
        defer { keychainLock.unlock() }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "api-key"]
        let keyData = Data(key.utf8)
        guard let marker = try? JSONEncoder().encode(DeepSeekScopeMarker(key: keyData)) else { return false }
        let changes: [String: Any] = [kSecValueData as String: keyData, kSecAttrGeneric as String: marker]
        let status = update(query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            return add(query.merging(changes) { _, new in new }.merging([kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { _, new in new } as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    // A Finder-launched menu-bar app has no shell environment, so the keychain is
    // the only durable key source. The helpers below let the connection window or a
    // repair command seed that entry from an existing local source, without ever
    // printing the key.
    public enum ImportFailure: Error, Equatable { case fileUnreadable, keyNotFound, saveFailed }

    public static func validDeepSeekKey(_ raw: String) -> String? {
        let key = raw.trimmingCharacters(in: .whitespaces)
        guard (10...4096).contains(key.count), !key.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }
        return key
    }

    /// Parse `DEEPSEEK_API_KEY=...` from a dotenv-style file (optional `export`,
    /// optional surrounding quotes) or a bare `sk-...` file. Returns nil instead of
    /// guessing when the source does not clearly contain a key.
    public static func parseDeepSeekKey(_ contents: String) -> String? {
        let normalized = contents.replacingOccurrences(of: "\r\n", with: "\n")
        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("export ") { line.removeFirst("export ".count) }
            guard let separator = line.firstIndex(of: "=") else { continue }
            guard line[..<separator].trimmingCharacters(in: .whitespaces) == "DEEPSEEK_API_KEY" else { continue }
            var value = String(line[line.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
            if value.count >= 2,
                (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
                value = String(value.dropFirst().dropLast())
            }
            return validDeepSeekKey(value)
        }
        let bare = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard bare.hasPrefix("sk-") else { return nil }
        return validDeepSeekKey(bare)
    }

    public static func importDeepSeekKey(fromContents contents: String,
                                         save: (String) -> Bool = { Credentials.saveDeepSeek($0) }) throws {
        guard let key = parseDeepSeekKey(contents) else { throw ImportFailure.keyNotFound }
        guard save(key) else { throw ImportFailure.saveFailed }
    }

    public static func importDeepSeekKey(fromFile url: URL,
                                         save: (String) -> Bool = { Credentials.saveDeepSeek($0) }) throws {
        // An env file is tiny; refuse anything that looks like a mis-pointed path.
        guard let data = try? Data(contentsOf: url), data.count <= 64 * 1024,
            let contents = String(data: data, encoding: .utf8) else { throw ImportFailure.fileUnreadable }
        try importDeepSeekKey(fromContents: contents, save: save)
    }

    public static func importDeepSeekKey(fromEnvironment environment: [String: String] = ProcessInfo.processInfo.environment,
                                         save: (String) -> Bool = { Credentials.saveDeepSeek($0) }) throws {
        guard let raw = environment["DEEPSEEK_API_KEY"] else { throw ImportFailure.keyNotFound }
        guard let key = validDeepSeekKey(raw) else { throw ImportFailure.keyNotFound }
        guard save(key) else { throw ImportFailure.saveFailed }
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}

public struct ProviderClient: Sendable {
    public let stateDirectory: URL
    public let proxy: String
    public init(stateDirectory: URL, proxy: String = "") { self.stateDirectory = stateDirectory; self.proxy = proxy }
    private var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        if !proxy.isEmpty { env["HTTPS_PROXY"] = proxy; env["HTTP_PROXY"] = proxy; env["ALL_PROXY"] = proxy }
        return env
    }
    private func executable(_ name: String) -> URL? {
        (environment["PATH"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
    public func read(_ id: String) async -> ProviderSnapshot {
        do {
            switch id {
            case "codex":
                guard let cli = executable("codex") else { throw QuotaFailure.unavailable }
                let raw = try await ChildCommand().run(executable: cli, arguments: ["-c", "mcp_servers={}", "-c", "analytics.enabled=false", "app-server", "--stdio"], directory: stateDirectory, environment: environment, codexRPC: true)
                return try QuotaParsing.codex(raw)
            case "claude":
                if let relay = try relay("claude") { return relay }
                guard let data = Credentials.read(service: "Claude Code-credentials") else {
                    return QuotaParsing.unavailable(id, status: "NEEDS_AUTH", note: "现有登录或钥匙串权限不可用；已跳过读取，不弹出密码框", source: "Claude OAuth usage")
                }
                guard let oauth = try QuotaParsing.object(data)["claudeAiOauth"] as? [String: Any],
                    let token = oauth["accessToken"] as? String, !token.isEmpty else { throw QuotaFailure.needsAuth }
                if let expires = oauth["expiresAt"] as? Double, expires > 0, expires <= Date().timeIntervalSince1970 * 1000 { throw QuotaFailure.needsAuth }
                return try QuotaParsing.claude(await request("https://api.anthropic.com/api/oauth/usage", token: token, beta: true))
            case "agy":
                if let relay = try relay("agy") { return relay }
                guard let cli = executable("agy") else { throw QuotaFailure.unavailable }
                // No prompts, no trust approval, no auto-login. The native CLI may still start its own MCPs;
                // only enable this source after its bounded read-only command has been verified locally.
                let directory = stateDirectory.appendingPathComponent("agy-readonly", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let guardData = Data("#!/bin/sh\nexit 1\n".utf8)
                for name in ["open", "xdg-open", "browser-guard"] {
                    let file = directory.appendingPathComponent(name)
                    try guardData.write(to: file, options: .atomic)
                    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
                }
                var baseEnv = environment; baseEnv["PATH"] = directory.path + ":" + (baseEnv["PATH"] ?? "")
                baseEnv["BROWSER"] = directory.appendingPathComponent("browser-guard").path
                baseEnv["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = "1"
                let currentModel = AntigravityEnvironment.detectCurrentModel(environment: environment)
                var accounts = discoverAgyAccounts(environment: environment)
                if let preferred = AntigravityAccountControl.preferredAccount(environment: environment),
                   let idx = accounts.firstIndex(where: { $0.id == preferred }) {
                    let picked = accounts.remove(at: idx)
                    accounts.insert(picked, at: 0)
                }
                let cooldowns = readAgyCooldowns(environment: environment)
                let accountMeta = AntigravitySharedState.readAccountMeta(environment: environment)
                let now = Date()
                let nowEpoch = now.timeIntervalSince1970
                // Same rule as the bridge: the preferred account serves every model except the
                // ones it has in cooldown. An unrelated model's cooldown must not swap the account shown.
                let order = accounts.map(\.id)
                let activeID = AgyAccountRouting.activeAccount(ordered: order)
                func modelCooldown(_ id: String) -> Double? {
                    guard let currentModel, let reset = cooldowns[id]?[currentModel], reset > nowEpoch else { return nil }
                    return reset
                }

                if accounts.count <= 1 {
                    let raw: Data
                    do {
                        raw = try await ChildCommand().run(executable: cli, arguments: ["--print", "/usage", "--output-format", "json", "--mode", "plan", "--sandbox", "--print-timeout", "30s", "--log-file", "/dev/null"], directory: directory, environment: baseEnv, timeout: 40)
                    } catch {
                        let reason = error as? QuotaFailure ?? (error is CancellationError ? .cancelled : .network)
                        var failed = QuotaParsing.unavailable("agy", status: reason == .needsAuth ? "NEEDS_AUTH" : "ERROR", note: reason.note)
                        if reason != .needsAuth { failed.agyActiveAccount = "default" }
                        return failed
                    }
                    var snap = try QuotaParsing.agyCommand(raw, currentModel: currentModel)
                    snap.agyActiveAccount = "default"
                    let own = (cooldowns["default"] ?? [:]).filter { $0.value > nowEpoch }
                    if !own.isEmpty {
                        snap.agyFailoverNote = "\(own.keys.sorted().joined(separator: "、")) 冷却中，最早约 \(AgyAccountRouting.format(own.values.min()! - nowEpoch)) 后恢复"
                    }
                    let meta = accountMeta["default"]
                    let singleItem = AgyAccountSnapshot(
                        id: "default", status: snap.status, source: snap.source,
                        observedAt: snap.observedAt, note: snap.note, windows: snap.windows,
                        agyModel: snap.agyModel, agyIssues: snap.agyIssues,
                        cooldownUntil: modelCooldown("default"), isActive: true,
                        coolingModels: own.isEmpty ? nil : own,
                        labelNote: meta?.note.isEmpty == false ? meta?.note : nil,
                        disabled: meta?.disabled
                    )
                    AntigravitySharedState.writeUnifiedSnapshot(accounts: [singleItem], preferred: "default", now: now, environment: environment)
                    snap.agyRotation = AntigravitySharedState.readRotationSummary(accounts: [singleItem], activeID: "default", now: now, environment: environment)
                    return snap
                }

                var accountSnapshots: [AgyAccountSnapshot] = []
                var primarySnapshot: ProviderSnapshot?
                for account in accounts {
                    var accEnv = baseEnv
                    if let home = account.home { accEnv["HOME"] = home }
                    let isActive = account.id == activeID
                    let cd = modelCooldown(account.id)
                    let cooling = (cooldowns[account.id] ?? [:]).filter { $0.value > nowEpoch }
                    let meta = accountMeta[account.id]
                    let labelNote = meta?.note.isEmpty == false ? meta?.note : nil
                    do {
                        let raw = try await ChildCommand().run(executable: cli, arguments: ["--print", "/usage", "--output-format", "json", "--mode", "plan", "--sandbox", "--print-timeout", "30s", "--log-file", "/dev/null"], directory: directory, environment: accEnv, timeout: 40)
                        let parsed = try QuotaParsing.agyCommand(raw, currentModel: currentModel)
                        let item = AgyAccountSnapshot(
                            id: account.id, status: parsed.status, source: parsed.source,
                            observedAt: parsed.observedAt, note: parsed.note, windows: parsed.windows,
                            agyModel: parsed.agyModel, agyIssues: parsed.agyIssues,
                            cooldownUntil: cd, isActive: isActive, coolingModels: cooling.isEmpty ? nil : cooling,
                            labelNote: labelNote, disabled: meta?.disabled
                        )
                        accountSnapshots.append(item)
                        if isActive { primarySnapshot = parsed }
                    } catch {
                        let reason = error as? QuotaFailure ?? (error is CancellationError ? .cancelled : .network)
                        accountSnapshots.append(AgyAccountSnapshot(
                            id: account.id, status: reason == .needsAuth ? "NEEDS_AUTH" : "ERROR",
                            source: "Antigravity CLI /usage · 只读命令", observedAt: nowEpoch,
                            note: reason.note, agyModel: currentModel, cooldownUntil: cd, isActive: isActive,
                            coolingModels: cooling.isEmpty ? nil : cooling,
                            labelNote: labelNote, disabled: meta?.disabled
                        ))
                    }
                }

                AntigravitySharedState.writeUnifiedSnapshot(accounts: accountSnapshots, preferred: activeID, now: now, environment: environment)

                var result = primarySnapshot
                    ?? accountSnapshots.first(where: { $0.status == "LIVE" }).map {
                        var s = ProviderSnapshot(id: "agy", name: "Antigravity", status: $0.status, source: $0.source, observedAt: $0.observedAt, note: $0.note, windows: $0.windows)
                        s.agyObservation = true; s.agyModel = $0.agyModel; s.agyIssues = $0.agyIssues
                        return s
                    }
                    ?? QuotaParsing.unavailable("agy", status: "ERROR", note: "未能读取任何 Antigravity 账号额度")
                result.agyAccounts = accountSnapshots
                result.agyActiveAccount = activeID
                result.agyFailoverNote = AgyAccountRouting.note(active: activeID, ordered: order, cooling: cooldowns, at: nowEpoch)
                result.agyRotation = AntigravitySharedState.readRotationSummary(accounts: accountSnapshots, activeID: activeID, now: now, environment: environment)
                return result
            case "deepseek":
                return await readDeepSeek().snapshot
            case "grok":
                if let relay = try relay("grok") { return relay }
                return QuotaParsing.unavailable(id, status: "UNSUPPORTED", note: "Grok Bot 自动额度来源尚未验证；不会读取聊天或浏览器凭据", source: "Grok Bot · Usage & Billing")
            default: throw QuotaFailure.unavailable
            }
        } catch {
            let reason = error as? QuotaFailure ?? (error is CancellationError ? .cancelled : .network)
            return QuotaParsing.unavailable(id, status: reason == .needsAuth ? "NEEDS_AUTH" : "ERROR", note: reason.note)
        }
    }
    package func readDeepSeek() async -> (snapshot: ProviderSnapshot, credential: DeepSeekCredential?) {
        await Self.readDeepSeek(credential: { Credentials.deepSeekCredential(environment: environment) }, fetch: {
            try await request("https://api.deepseek.com/user/balance", token: $0)
        })
    }
    package static func readDeepSeek(credential: () -> DeepSeekCredential?, fetch: (String) async throws -> Data) async -> (snapshot: ProviderSnapshot, credential: DeepSeekCredential?) {
        guard let selected = credential() else {
            return (QuotaParsing.unavailable("deepseek", status: "BLOCKED_INPUT", note: "密钥未保存或钥匙串暂不可读；已跳过读取，不弹出密码框", source: "DeepSeek 官方 API"), nil)
        }
        func failed(_ note: String) -> ProviderSnapshot {
            QuotaParsing.unavailable("deepseek", status: "ERROR", note: note, source: "DeepSeek 官方 API")
        }
        do {
            let data = try await fetch(selected.key)
            try Task.checkCancellation()
            guard selected == credential() else { return (failed("凭据已变化，已丢弃本次读数"), nil) }
            return (try QuotaParsing.deepseek(data), selected)
        } catch {
            let reason = error as? QuotaFailure ?? (error is CancellationError ? .cancelled : .network)
            return (failed(reason.note), nil)
        }
    }
    private func relay(_ id: String) throws -> ProviderSnapshot? {
        let file = stateDirectory.appendingPathComponent("\(id)-relay.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let values = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, (values.fileSize ?? Int.max) <= 2 * 1024 * 1024 else { throw QuotaFailure.invalidResponse }
        let object = try QuotaParsing.object(Data(contentsOf: file))
        guard let time = object["observedAt"] as? Double, time > 0, time <= Date().timeIntervalSince1970 + 5,
            let payload = object["payload"] as? [String: Any] else { throw QuotaFailure.invalidResponse }
        if id == "agy", Date().timeIntervalSince1970 - time > 120 {
            return QuotaParsing.unavailable("agy", status: "ERROR", note: "状态栏来源已过期；未采用旧额度，未自动切换来源", source: "Antigravity 状态栏")
        }
        let data = try JSONSerialization.data(withJSONObject: payload)
        let now = Date(timeIntervalSince1970: time)
        if id == "claude" { return try QuotaParsing.claude(data, at: now, relay: true) }
        if id == "agy" { return try QuotaParsing.agyRelay(data, at: now) }
        // Grok relay is an explicit normalized snapshot, never promoted to a live source.
        var snapshot = try JSONDecoder().decode(ProviderSnapshot.self, from: data)
        guard snapshot.id == "grok", snapshot.balance == nil, !snapshot.windows.isEmpty,
            snapshot.windows.allSatisfy({ $0.remainingPercent.map { $0.isFinite && (0...100).contains($0) } == true }) else { throw QuotaFailure.invalidResponse }
        snapshot.status = "SNAPSHOT"; snapshot.observedAt = time; snapshot.source = "Grok Bot · 显式来源快照"; snapshot.refreshIssue = nil
        return snapshot
    }
    private func request(_ address: String, token: String, beta: Bool = false) async throws -> Data {
        guard let url = URL(string: address), !token.contains("\n"), !token.contains("\r") else { throw QuotaFailure.invalidResponse }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15; config.timeoutIntervalForResource = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData; config.httpShouldSetCookies = false; config.urlCredentialStorage = nil
        let effectiveProxy = proxy.isEmpty ? ProcessInfo.processInfo.environment["HTTPS_PROXY"] ?? "" : proxy
        if !effectiveProxy.isEmpty, let endpoint = URL(string: effectiveProxy), endpoint.scheme == "http", let host = endpoint.host, let port = endpoint.port {
            config.connectionProxyDictionary = [kCFNetworkProxiesHTTPEnable as String: 1, kCFNetworkProxiesHTTPProxy as String: host,
                kCFNetworkProxiesHTTPPort as String: port, kCFNetworkProxiesHTTPSEnable as String: 1,
                kCFNetworkProxiesHTTPSProxy as String: host, kCFNetworkProxiesHTTPSPort as String: port]
        }
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url); request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if beta { request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta") }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw QuotaFailure.invalidResponse }
            if [401, 403].contains(http.statusCode) { throw QuotaFailure.needsAuth }
            if http.statusCode == 429 { throw QuotaFailure.rateLimited }
            guard http.statusCode == 200 else { throw QuotaFailure.network }
            var data = Data()
            for try await byte in bytes { data.append(byte); if data.count > 2 * 1024 * 1024 { throw QuotaFailure.invalidResponse } }
            return data
        } catch let error as QuotaFailure { throw error }
        catch { throw Task.isCancelled ? QuotaFailure.cancelled : .network }
    }

    private struct AgyAccountEntry {
        let id: String
        let home: String?
    }

    private func discoverAgyAccounts(environment: [String: String]) -> [AgyAccountEntry] {
        var result = [AgyAccountEntry(id: "default", home: nil)]
        let fm = FileManager.default
        let homeDir = environment["HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? fm.homeDirectoryForCurrentUser
        let base = environment["CLHUB_AGY_ACCOUNTS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? homeDir.appendingPathComponent(".clhub-agy-accounts", isDirectory: true)
        guard let names = try? fm.contentsOfDirectory(atPath: base.path) else { return result }
        for name in names.sorted() where !name.hasPrefix(".") {
            let accHome = base.appendingPathComponent(name, isDirectory: true)
            let cliDir = accHome.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: cliDir.path, isDirectory: &isDir), isDir.boolValue {
                result.append(AgyAccountEntry(id: name, home: accHome.path))
            }
        }
        return result
    }

    /// account id -> (model id -> cooldown end). Mirrors bridge.py `read_quota_state`.
    private func readAgyCooldowns(environment: [String: String]) -> [String: [String: Double]] {
        let fm = FileManager.default
        let homeDir = environment["HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? fm.homeDirectoryForCurrentUser
        let quotaURL = environment["CLHUB_AGY_STATE_FILE"].map { URL(fileURLWithPath: $0) }
            ?? homeDir.appendingPathComponent(".claude-agy/quota.json")
        guard let data = try? Data(contentsOf: quotaURL),
              let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        func resets(_ map: [String: Any]) -> [String: Double] {
            map.compactMapValues { ($0 as? [String: Any])?["reset_at"] as? Double }
        }
        var out: [String: [String: Double]] = [:]
        if let accounts = doc["accounts"] as? [String: Any] {
            for (aid, rawMap) in accounts {
                if let map = rawMap as? [String: Any] { out[aid] = resets(map) }
            }
        }
        if out["default"] == nil, let models = doc["models"] as? [String: Any] {
            out["default"] = resets(models)
        }
        return out
    }
}

public enum AntigravityEnvironment: Sendable {
    public static func detectCurrentModel(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        if let env = environment["ANTIGRAVITY_MODEL"] ?? environment["AGY_MODEL"] ?? environment["GEMINI_MODEL"], !env.isEmpty {
            let trimmed = env.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent(".gemini/antigravity-cli/settings.json"),
            home.appendingPathComponent(".gemini/antigravity-cli/state.json"),
            home.appendingPathComponent(".gemini/settings.json")
        ]
        for file in candidates {
            if let model = readModel(from: file) { return model }
        }
        return nil
    }

    private static func readModel(from file: URL) -> String? {
        guard let data = try? Data(contentsOf: file), data.count <= 2 * 1024 * 1024 else { return nil }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let raw = (json["model"] as? String)
            ?? (json["model"] as? [String: Any])?["name"] as? String
            ?? (json["selectedModel"] as? String)
            ?? (json["defaultModel"] as? String)
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
