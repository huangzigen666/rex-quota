import Foundation
import Security
import LocalAuthentication
import QuotaCore
import QuotaRuntime

struct CheckFailure: Error { let message: String }
final class ConcurrentReadState: @unchecked Sendable {
    let lock = NSLock()
    var active = 0
    var maximum = 0
    var allowedUI = false
    func enter() {
        lock.withLock {
            active += 1; maximum = max(maximum, active)
            var allowed: DarwinBoolean = true
            _ = LegacyKeychainInteraction.getUserInteractionAllowed(&allowed)
            allowedUI = allowedUI || allowed.boolValue
        }
    }
    func leave() { lock.withLock { active -= 1 } }
}
func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw CheckFailure(message: message) }
}

@main
struct RuntimeChecks {
    static func main() async throws {
        var original: DarwinBoolean = false
        guard LegacyKeychainInteraction.getUserInteractionAllowed(&original) == errSecSuccess else {
            throw CheckFailure(message: "cannot inspect keychain interaction policy")
        }
        defer { _ = LegacyKeychainInteraction.setUserInteractionAllowed(original.boolValue) }
        _ = LegacyKeychainInteraction.setUserInteractionAllowed(true)
        var legacyAllowsUI = true
        var modernAllowsUI = true
        let fixture = Data("synthetic-quota-check".utf8)
        let result = Credentials.read(service: "synthetic-test", copyMatching: { query, output in
            var allowed: DarwinBoolean = true
            _ = LegacyKeychainInteraction.getUserInteractionAllowed(&allowed)
            legacyAllowsUI = allowed.boolValue
            let attributes = query as NSDictionary
            let refusesUI = (attributes[kSecUseAuthenticationUI as String] as? String) == (LegacyKeychainInteraction.useAuthenticationUIFail as String)
            modernAllowsUI = !refusesUI && (attributes[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed != true
            output?.pointee = fixture as CFData
            return errSecSuccess
        })
        try expect(!legacyAllowsUI, "RED: scheduled read still permits legacy keychain password dialogs")
        try expect(!modernAllowsUI, "modern authentication must not prompt")
        try expect(result == fixture, "authorized data must remain readable")
        var restored: DarwinBoolean = false
        _ = LegacyKeychainInteraction.getUserInteractionAllowed(&restored)
        try expect(restored.boolValue, "interaction policy must be restored after success")
        for status in [errSecInteractionNotAllowed, errSecAuthFailed, errSecItemNotFound] {
            let denied = Credentials.read(service: "synthetic-test", copyMatching: { _, _ in status })
            try expect(denied == nil, "denied, locked and missing items fail closed")
            _ = LegacyKeychainInteraction.getUserInteractionAllowed(&restored)
            try expect(restored.boolValue, "interaction policy must be restored after failure")
        }
        _ = LegacyKeychainInteraction.setUserInteractionAllowed(false)
        _ = Credentials.read(service: "synthetic-test", copyMatching: { _, _ in errSecItemNotFound })
        _ = LegacyKeychainInteraction.getUserInteractionAllowed(&restored)
        try expect(!restored.boolValue, "never enable interaction for a caller that disabled it")
        _ = LegacyKeychainInteraction.setUserInteractionAllowed(true)
        let concurrent = ConcurrentReadState()
        DispatchQueue.concurrentPerform(iterations: 12) { _ in
            _ = Credentials.read(service: "synthetic-test", copyMatching: { _, _ in
                concurrent.enter()
                Thread.sleep(forTimeInterval: 0.01)
                concurrent.leave()
                return errSecInteractionNotAllowed
            })
        }
        try expect(concurrent.maximum == 1 && !concurrent.allowedUI, "concurrent reads must not race the process-wide interaction flag")
        _ = LegacyKeychainInteraction.getUserInteractionAllowed(&restored)
        try expect(restored.boolValue, "restore policy after concurrent failures")
        // DeepSeek key import: dotenv/raw parsing and the save seam stay local and testable.
        try expect(Credentials.parseDeepSeekKey("DEEPSEEK_API_KEY=sk-synthetic-dotenv\nOTHER=x\n") == "sk-synthetic-dotenv", "dotenv key import")
        try expect(Credentials.parseDeepSeekKey("export DEEPSEEK_API_KEY=\"sk-synthetic-quoted\"\n") == "sk-synthetic-quoted", "export prefix and quotes are stripped")
        try expect(Credentials.parseDeepSeekKey("sk-synthetic-raw-key\n") == "sk-synthetic-raw-key", "bare key file import")
        try expect(Credentials.parseDeepSeekKey("OTHER=1\n") == nil, "missing key is rejected")
        try expect(Credentials.parseDeepSeekKey("DEEPSEEK_API_KEY=bad key") == nil, "whitespace key is rejected")
        try expect(Credentials.parseDeepSeekKey("DEEPSEEK_API_KEY=short") == nil, "short key is rejected")
        var importedKey: String?
        let fixtureKey = "sk-synthetic-import-12345"
        try Credentials.importDeepSeekKey(fromContents: "DEEPSEEK_API_KEY=\(fixtureKey)\n", save: { importedKey = $0; return true })
        try expect(importedKey == fixtureKey, "import passes the exact key to the keychain seam")
        var saveFailure = false
        do {
            try Credentials.importDeepSeekKey(fromContents: "DEEPSEEK_API_KEY=\(fixtureKey)\n", save: { _ in false })
        } catch Credentials.ImportFailure.saveFailed { saveFailure = true }
        try expect(saveFailure, "keychain save failure surfaces")
        try await checkDeepSeekRotation(key: fixtureKey)
        try checkLocalUsageScanner()
        try await checkKernelBridgeCoordinator()
        print("PASS: synthetic DeepSeek key import, scoped writes and in-flight rotation")
        print("PASS: silent legacy/modern reads, readable data, denial, restoration and 12 concurrent reads")
        print("PASS: LocalUsageScanner multi-CLI discovery, cursor dedup & zero external side effects")
        print("PASS: KernelBridgeCoordinator sidecar fallback, live clhub upgrade & clean shutdown")
    }

    nonisolated static func checkKernelBridgeCoordinator() async throws {
        final class StubTransport: KernelHTTPTransport, @unchecked Sendable {
            let lock = NSLock()
            var map: [String: Data] = [:]
            var postMap: [String: (Data, Int)] = [:]
            var postCount = 0
            var getHandler: ((URL) async throws -> (Data, Int))?
            func get(url: URL, sessionNonce: String?, timeout: TimeInterval) async throws -> (Data, Int) {
                let handler = lock.withLock { getHandler }
                if let handler { return try await handler(url) }
                let data = lock.withLock { map[url.absoluteString] }
                guard let data else { throw URLError(.cannotConnectToHost) }
                return (data, 200)
            }
            func post(url: URL, body: Data, bearerToken: String?, sessionNonce: String?, timeout: TimeInterval) async throws -> (Data, Int) {
                let res = lock.withLock {
                    postCount += 1
                    return postMap[url.absoluteString]
                }
                guard let res else { throw URLError(.cannotConnectToHost) }
                return res
            }
        }
        final class StubHandle: ManagedSidecarHandle, @unchecked Sendable {
            let handshake: SidecarHandshake
            let lock = NSLock()
            var running = true
            init(handshake: SidecarHandshake) { self.handshake = handshake }
            var isRunning: Bool { lock.withLock { running } }
            func stop() { lock.withLock { running = false } }
        }
        final class StubLauncher: SidecarLauncher, @unchecked Sendable {
            let handshake: SidecarHandshake
            let lock = NSLock()
            var handle: StubHandle?
            init(handshake: SidecarHandshake) { self.handshake = handshake }
            func launch() async throws -> any ManagedSidecarHandle {
                lock.withLock {
                    let h = StubHandle(handshake: handshake)
                    handle = h
                    return h
                }
            }
        }

        let transport = StubTransport()
        let hs = SidecarHandshake(
            status: "ready",
            mode: .readonlySidecar,
            port: 54322,
            token: "tok",
            pid: 777,
            version: "0.8.0",
            schemaVersion: 2,
            capabilities: ["quota_probes", "burn_rate", "ledger_readonly"]
        )
        let launcher = StubLauncher(handshake: hs)
        let client = KernelDiscoveryClient(
            externalPorts: [18442],
            minSchemaVersion: 2,
            transport: transport,
            launcher: launcher,
            bridgeTokenProvider: { "clhub_tok_test_bridge_123456" }
        )
        let coordinator = KernelBridgeCoordinator(client: client)

        let s1 = await coordinator.poll()
        try expect(s1.isSidecar && !s1.canMutate && s1.badgeText == "只读冻结", "coordinator must fall back to readonly sidecar")

        // Read-only sidecar must block control mutations locally without issuing any HTTP POST.
        var blockedReadOnly = false
        do {
            _ = try await coordinator.resetBreaker(provider: "all")
        } catch KernelDiscoveryError.readOnlyMode {
            blockedReadOnly = true
        }
        try expect(blockedReadOnly && transport.lock.withLock { transport.postCount == 0 }, "readonly sidecar must reject control mutations with zero POSTs")

        var extHealth = URLComponents()
        extHealth.scheme = "http"; extHealth.host = "127.0.0.1"; extHealth.port = 18442; extHealth.path = "/health"
        let fullHealth = Data(#"{"status":"ok","mode":"full_bridge","version":"0.9.0","schema_version":2,"pid":888,"capabilities":["quota_probes","burn_rate","control_mutations"]}"#.utf8)
        transport.lock.withLock { transport.map[extHealth.url!.absoluteString] = fullHealth }

        let s2 = await coordinator.poll()
        try expect(s2.isFullBridge && s2.canMutate && s2.badgeText == "读写控制", "coordinator must hot-upgrade to full_bridge")
        let sidecarRunningAfterUpgrade = launcher.lock.withLock { launcher.handle?.isRunning ?? true }
        try expect(!sidecarRunningAfterUpgrade, "managed sidecar must stop on upgrade")

        var resetURL = URLComponents()
        resetURL.scheme = "http"; resetURL.host = "127.0.0.1"; resetURL.port = 18442; resetURL.path = "/v1/control/breaker/reset"
        let resetResp = Data(#"{"ok":true,"action":"breaker_reset","provider":"all","cleared_providers":["deepseek"],"snapshot":{"schema_version":2,"generated_at":1765280200.0,"kernel":{"mode":"full_bridge","pid":888,"version":"0.9.0","active_requests":0,"warm_pool_hit_rate":0.0,"capabilities":["quota_probes","burn_rate","control_mutations"]},"providers":[],"burn_rate":{"active_rate_per_hour":0.0,"rate_15m_per_hour":0.0,"rate_60m_per_hour":0.0,"status":"idle","overall_cache_hit_percent":null,"total_requests_24h":0,"top_projects_24h":[]},"budget":{"active":false,"daily_usd":null,"daily_spent_24h_usd":0.0,"daily_warning":false,"daily_exceeded":false,"action":"downgrade","warn_pct":80},"breakers":{"open_count":0,"open_providers":[]}}}"#.utf8)
        transport.lock.withLock { transport.postMap[resetURL.url!.absoluteString] = (resetResp, 200) }
        let resetResult = try await coordinator.resetBreaker(provider: "all")
        try expect(resetResult.ok && resetResult.clearedProviders == ["deepseek"], "coordinator resetBreaker decodes control response")
        let s3 = await coordinator.state()
        try expect(s3.lastSnapshot?.breakers.openCount == 0, "coordinator updates cached snapshot after control mutation")

        // Single-source AGY convergence: fresh full_bridge snapshot avoids POST /v1/control/refresh.
        let nowConverge = Date(timeIntervalSince1970: 1765280300.0)
        var extSnapURL = URLComponents()
        extSnapURL.scheme = "http"; extSnapURL.host = "127.0.0.1"; extSnapURL.port = 18442; extSnapURL.path = "/v1/hud/snapshot"
        let freshAgySnap = Data(#"{"schema_version":2,"generated_at":1765280300.0,"kernel":{"mode":"full_bridge","pid":888,"version":"0.9.0","active_requests":0,"warm_pool_hit_rate":0.0,"capabilities":["quota_probes","burn_rate","control_mutations"]},"providers":[{"id":"agy","name":"Antigravity","status":"LIVE","source":"sidecar:agy-usage-probe","observed_at":1765280270.0,"primary_window_id":null,"balance":null,"currency":null,"refresh_issue":null,"windows":[{"id":"gemini-5h","bucket_id":"gemini-5h","group_name":"Gemini Models","label":"Gemini Models · 5h","remaining_percent":84.0,"window_minutes":300,"resets_at":1765290000.0,"disabled":false,"raw_period":"5h"}],"agy":{"active_account":"default","configured_model":null,"accounts":[{"id":"default","status":"LIVE","is_active":true,"disabled":false,"note":"","cooling_models":{},"windows":[{"id":"gemini-5h","bucket_id":"gemini-5h","group_name":"Gemini Models","label":"Gemini Models · 5h","remaining_percent":84.0,"window_minutes":300,"resets_at":1765290000.0,"disabled":false,"raw_period":"5h"}]}]}}],"burn_rate":{"active_rate_per_hour":0.0,"rate_15m_per_hour":0.0,"rate_60m_per_hour":0.0,"status":"idle","overall_cache_hit_percent":null,"total_requests_24h":0,"top_projects_24h":[]},"budget":{"active":false,"daily_usd":null,"daily_spent_24h_usd":0.0,"daily_warning":false,"daily_exceeded":false,"action":"downgrade","warn_pct":80},"breakers":{"open_count":0,"open_providers":[]}}"#.utf8)
        transport.lock.withLock { transport.map[extSnapURL.url!.absoluteString] = freshAgySnap }
        let postsBeforeFresh = transport.lock.withLock { transport.postCount }
        let resolvedFresh = await coordinator.resolveConvergedAgySnapshot(
            configuredModel: "gemini-4-hydrogen-medium",
            now: nowConverge,
            environment: [:]
        )
        let postsAfterFresh = transport.lock.withLock { transport.postCount }
        try expect(resolvedFresh.provider?.status == "LIVE" && resolvedFresh.provider?.windows.first?.remainingPercent == 84.0, "fresh full_bridge AGY converges directly")
        try expect(postsAfterFresh == postsBeforeFresh, "fresh AGY convergence must not trigger control refresh POST")

        // Stale full_bridge AGY observation triggers exactly one POST /v1/control/refresh and returns fresh snapshot.
        var refreshURL = URLComponents()
        refreshURL.scheme = "http"; refreshURL.host = "127.0.0.1"; refreshURL.port = 18442; refreshURL.path = "/v1/control/refresh"
        let staleTime = Date(timeIntervalSince1970: 1765280600.0)
        let refreshedResp = Data(#"{"ok":true,"action":"refresh","refreshed_accounts":["default"],"snapshot":{"schema_version":2,"generated_at":1765280600.0,"kernel":{"mode":"full_bridge","pid":888,"version":"0.9.0","active_requests":0,"warm_pool_hit_rate":0.0,"capabilities":["quota_probes","burn_rate","control_mutations"]},"providers":[{"id":"agy","name":"Antigravity","status":"LIVE","source":"sidecar:agy-usage-probe","observed_at":1765280595.0,"primary_window_id":null,"balance":null,"currency":null,"refresh_issue":null,"windows":[{"id":"gemini-5h","bucket_id":"gemini-5h","group_name":"Gemini Models","label":"Gemini Models · 5h","remaining_percent":61.0,"window_minutes":300,"resets_at":1765290000.0,"disabled":false,"raw_period":"5h"}],"agy":{"active_account":"default","configured_model":null,"accounts":[{"id":"default","status":"LIVE","is_active":true,"disabled":false,"note":"","cooling_models":{},"windows":[{"id":"gemini-5h","bucket_id":"gemini-5h","group_name":"Gemini Models","label":"Gemini Models · 5h","remaining_percent":61.0,"window_minutes":300,"resets_at":1765290000.0,"disabled":false,"raw_period":"5h"}]}]}}],"burn_rate":{"active_rate_per_hour":0.0,"rate_15m_per_hour":0.0,"rate_60m_per_hour":0.0,"status":"idle","overall_cache_hit_percent":null,"total_requests_24h":0,"top_projects_24h":[]},"budget":{"active":false,"daily_usd":null,"daily_spent_24h_usd":0.0,"daily_warning":false,"daily_exceeded":false,"action":"downgrade","warn_pct":80},"breakers":{"open_count":0,"open_providers":[]}}}"#.utf8)
        transport.lock.withLock { transport.postMap[refreshURL.url!.absoluteString] = (refreshedResp, 200) }
        let resolvedStale = await coordinator.resolveConvergedAgySnapshot(
            configuredModel: "gemini-4-hydrogen-medium",
            now: staleTime,
            environment: [:]
        )
        let postsAfterStale = transport.lock.withLock { transport.postCount }
        try expect(postsAfterStale == postsAfterFresh + 1, "stale AGY must invoke POST /v1/control/refresh once")
        try expect(resolvedStale.provider?.windows.first?.remainingPercent == 61.0, "stale AGY refresh returns newly probed values")

        // Bug 1B & 3C regression checks: overlapping poll() order and transient error preservation.
        let oldSnapData = Data(#"{"schema_version":2,"generated_at":1765280700.0,"kernel":{"mode":"full_bridge","pid":888,"version":"0.9.0","active_requests":0,"warm_pool_hit_rate":0.0,"capabilities":["quota_probes","burn_rate","control_mutations"]},"providers":[],"burn_rate":{"active_rate_per_hour":0.0,"rate_15m_per_hour":0.0,"rate_60m_per_hour":0.0,"status":"idle","overall_cache_hit_percent":null,"total_requests_24h":0,"top_projects_24h":[]},"budget":{"active":false,"daily_usd":null,"daily_spent_24h_usd":0.0,"daily_warning":false,"daily_exceeded":false,"action":"downgrade","warn_pct":80},"breakers":{"open_count":1,"open_providers":["claude"]}}"#.utf8)
        let newSnapData = Data(#"{"schema_version":2,"generated_at":1765280800.0,"kernel":{"mode":"full_bridge","pid":888,"version":"0.9.0","active_requests":0,"warm_pool_hit_rate":0.0,"capabilities":["quota_probes","burn_rate","control_mutations"]},"providers":[],"burn_rate":{"active_rate_per_hour":0.0,"rate_15m_per_hour":0.0,"rate_60m_per_hour":0.0,"status":"idle","overall_cache_hit_percent":null,"total_requests_24h":0,"top_projects_24h":[]},"budget":{"active":false,"daily_usd":null,"daily_spent_24h_usd":0.0,"daily_warning":false,"daily_exceeded":false,"action":"downgrade","warn_pct":80},"breakers":{"open_count":0,"open_providers":[]}}"#.utf8)
        final class Counter: @unchecked Sendable {
            let lock = NSLock()
            var snapCalls = 0
            func next() -> Int { lock.withLock { snapCalls += 1; return snapCalls } }
        }
        let counter = Counter()
        let snapURLString = extSnapURL.url!.absoluteString
        transport.lock.withLock {
            transport.getHandler = { url in
                if url.absoluteString == snapURLString {
                    let n = counter.next()
                    if n == 1 {
                        try? await Task.sleep(nanoseconds: 120_000_000)
                        return (oldSnapData, 200)
                    }
                    return (newSnapData, 200)
                }
                let data = transport.lock.withLock { transport.map[url.absoluteString] }
                guard let data else { throw URLError(.cannotConnectToHost) }
                return (data, 200)
            }
        }
        async let slowOlderPoll = coordinator.poll(now: Date(timeIntervalSince1970: 1765280705.0))
        try? await Task.sleep(nanoseconds: 25_000_000)
        _ = await coordinator.poll(now: Date(timeIntervalSince1970: 1765280805.0))
        _ = await slowOlderPoll
        let afterOverlap = await coordinator.state()
        try expect(afterOverlap.lastSnapshot?.generatedAt == 1765280800.0, "Bug 1B: older poll response must not overwrite newer snapshot")

        // Bug 3C: transient poll error right after valid connected snapshot must preserve lastSnapshot.
        transport.lock.withLock {
            transport.getHandler = { url in
                if url.absoluteString == snapURLString {
                    throw URLError(.timedOut)
                }
                let data = transport.lock.withLock { transport.map[url.absoluteString] }
                guard let data else { throw URLError(.cannotConnectToHost) }
                return (data, 200)
            }
        }
        let afterError = await coordinator.poll(now: Date(timeIntervalSince1970: 1765280815.0))
        try expect(afterError.lastSnapshot?.generatedAt == 1765280800.0, "Bug 3C: transient poll error must preserve lastSnapshot instead of clearing to nil")
        transport.lock.withLock { transport.getHandler = nil }

        await coordinator.shutdown()
        let afterShutdown = await coordinator.state()
        try expect(afterShutdown == .idle, "shutdown resets coordinator state to idle")
    }

    nonisolated static func checkLocalUsageScanner() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("rex-quota-scanner-\(UUID().uuidString)", isDirectory: true)
        let fakeHome = root.appendingPathComponent("home", isDirectory: true)
        let stateDir = root.appendingPathComponent("state", isDirectory: true)
        try fm.createDirectory(at: fakeHome, withIntermediateDirectories: true)
        try fm.createDirectory(at: stateDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let now = Date()
        let iso = ISO8601DateFormatter()
        let recentISO = iso.string(from: now.addingTimeInterval(-60))

        // Seed synthetic Claude + Codex + DSH logs under isolated fakeHome.
        let claudeDir = fakeHome.appendingPathComponent(".claude/projects/-Users-demo-wenlu", isDirectory: true)
        try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        try Data(#"{"type":"assistant","timestamp":"\#(recentISO)","message":{"id":"rt_m1","model":"claude-sonnet-4","usage":{"input_tokens":8000,"output_tokens":600,"cache_read_input_tokens":12000,"cache_creation_input_tokens":0}}}"#.utf8)
            .write(to: claudeDir.appendingPathComponent("s1.jsonl"))

        let codexDir = fakeHome.appendingPathComponent(".codex/sessions/2026/12/08", isDirectory: true)
        try fm.createDirectory(at: codexDir, withIntermediateDirectories: true)
        try Data(#"{"type":"event_msg","timestamp":"\#(recentISO)","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":15000,"cached_input_tokens":10000,"cache_write_input_tokens":0,"output_tokens":500}}}}"#.utf8)
            .write(to: codexDir.appendingPathComponent("rollout-2026-12-08-s1.jsonl"))

        let dshDir = fakeHome.appendingPathComponent(".dsh/sessions/quota/s1", isDirectory: true)
        try fm.createDirectory(at: dshDir, withIntermediateDirectories: true)
        try Data(#"{"seq":1,"timestamp":\#(Int(now.timeIntervalSince1970 - 30)),"data":{"model":"deepseek-v4","usage":{"uncachedInputTokens":3000,"cacheReadTokens":5000,"outputTokens":400}}}"#.utf8)
            .write(to: dshDir.appendingPathComponent("session.jsonl"))

        let scanner = LocalUsageScanner(stateDirectory: stateDir, environment: ["HOME": fakeHome.path])
        let firstResult = scanner.scanWithDiagnostics(now: now)
        let first = firstResult?.report
        try expect(first != nil, "LocalUsageScanner must return a BurnRateReport")
        try expect(first?.cliShares.count == 3, "LocalUsageScanner must discover Claude, Codex, and DSH")
        try expect(first?.status != .idle, "recent activity within 15m must not be idle")
        try expect(first?.dailyTrend7d.count == 7 && first?.dailyTrend7d.last?.isToday == true, "7-day trend buckets populated")
        try expect(firstResult?.diagnostics.count == 6, "diagnostics must cover all 6 local CLI sources")
        let claudeDiag = firstResult?.diagnostics.first { $0.cli == "claude" }
        let grokDiag = firstResult?.diagnostics.first { $0.cli == "grok_cli" }
        try expect(claudeDiag?.exists == true && claudeDiag?.events24h == 1 && grokDiag?.exists == false,
                   "diagnostics must accurately report existing vs missing CLI roots")

        // Second scan on unchanged files must be idempotent (cursor skip, exact same event count).
        let second = scanner.scan(now: now)
        try expect(second?.cliShares == first?.cliShares, "repeated scan on unchanged files must stay idempotent")
        let store = try LocalUsageStore(url: scanner.databaseURL)
        defer { store.close() }
        let stored = try store.fetchEvents()
        try expect(stored.count == 3, "no duplicate rows after repeated scan")
    }

    nonisolated static func checkDeepSeekRotation(key fixtureKey: String) async throws {
        var stored: [String: Any] = [:]
        func save(_ key: String) -> Bool {
            Credentials.saveDeepSeek(key, update: { _, changes in
                stored = (changes as NSDictionary) as? [String: Any] ?? [:]
                return errSecSuccess
            }, add: { _, _ in errSecParam })
        }
        func load() -> DeepSeekCredential? {
            Credentials.deepSeekCredential(environment: [:], copyMatching: { query, output in
                guard (query as NSDictionary)[kSecReturnAttributes as String] as? Bool == true else { return errSecParam }
                output?.pointee = stored as CFDictionary
                return errSecSuccess
            })
        }
        try expect(save(fixtureKey), "synthetic Keychain update succeeds")
        let initial = load()
        try expect(initial?.scope != nil && stored[kSecValueData as String] as? Data == Data(fixtureKey.utf8), "read the opaque epoch together with the unchanged key representation")
        let response = Data(#"{"balance_infos":[{"currency":"CNY","total_balance":"8"}]}"#.utf8)
        let steady = await ProviderClient.readDeepSeek(credential: load, fetch: { _ in response })
        try expect(steady.snapshot.balance == "8" && steady.credential == initial, "unchanged credential accepts the response")
        let rotated = await ProviderClient.readDeepSeek(credential: load, fetch: { _ in
            _ = save("sk-synthetic-rotated-12345")
            return response
        })
        try expect(load()?.scope != initial?.scope && rotated.snapshot.balance == nil && rotated.credential == nil, "rotation during a request discards the old balance")
        // An older binary updates the item value but leaves the newer attribute intact.
        stored[kSecValueData as String] = Data("sk-synthetic-legacy-writer".utf8)
        let changedByLegacyWriter = load()
        try expect(changedByLegacyWriter != nil && changedByLegacyWriter?.scope == nil,
                   "a marker for a different key must not authorize history restoration")
    }
}
