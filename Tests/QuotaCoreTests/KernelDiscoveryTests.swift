import Foundation
import QuotaCore

private final class MockKernelTransport: KernelHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: Result<(Data, Int), Error>] = [:]
    private var postResponses: [String: Result<(Data, Int), Error>] = [:]
    private(set) var requestedURLs: [String] = []
    private(set) var postedRequests: [(url: String, token: String?, body: Data)] = []

    func setResponse(for url: URL, data: Data, status: Int = 200) {
        lock.lock()
        responses[url.absoluteString] = .success((data, status))
        lock.unlock()
    }

    func setPostResponse(for url: URL, data: Data, status: Int = 200) {
        lock.lock()
        postResponses[url.absoluteString] = .success((data, status))
        lock.unlock()
    }

    func get(url: URL, sessionNonce: String?, timeout: TimeInterval) async throws -> (Data, Int) {
        let entry = lock.withLock {
            requestedURLs.append(url.absoluteString)
            return responses[url.absoluteString]
        }
        guard let entry else {
            throw URLError(.cannotConnectToHost)
        }
        return try entry.get()
    }

    func post(url: URL, body: Data, bearerToken: String?, sessionNonce: String?, timeout: TimeInterval) async throws -> (Data, Int) {
        let entry = lock.withLock {
            postedRequests.append((url.absoluteString, bearerToken, body))
            return postResponses[url.absoluteString]
        }
        guard let entry else {
            throw URLError(.cannotConnectToHost)
        }
        return try entry.get()
    }
}

private final class MockSidecarHandle: ManagedSidecarHandle, @unchecked Sendable {
    let handshake: SidecarHandshake
    private let lock = NSLock()
    private var running = true
    private(set) var stopCount = 0

    init(handshake: SidecarHandshake) {
        self.handshake = handshake
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    func stop() {
        lock.lock()
        running = false
        stopCount += 1
        lock.unlock()
    }
}

private final class MockSidecarLauncher: SidecarLauncher, @unchecked Sendable {
    private let lock = NSLock()
    private let handshake: SidecarHandshake
    private(set) var launchCount = 0
    private(set) var lastHandle: MockSidecarHandle?

    init(handshake: SidecarHandshake) {
        self.handshake = handshake
    }

    func launch() async throws -> any ManagedSidecarHandle {
        lock.withLock {
            launchCount += 1
            let handle = MockSidecarHandle(handshake: handshake)
            lastHandle = handle
            return handle
        }
    }
}

extension QuotaTests {
    private func makeTestURL(scheme: String = "http", host: String, port: Int? = nil, path: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = port
        components.path = path
        return components.url!
    }

    func testKernelDiscoveryAndSidecarContract() async throws {
        // 0. Default external ports must prioritize bridge.py's real DEFAULT_PORT (58488) and honor CLHUB_BRIDGE_PORT.
        let defaultPorts = KernelDiscoveryClient.defaultExternalPorts(environment: [:])
        try expect(defaultPorts == [58488, 18442], "defaultExternalPorts must prioritize 58488 before 18442")
        let customPorts = KernelDiscoveryClient.defaultExternalPorts(environment: ["CLHUB_BRIDGE_PORT": "59999"])
        try expect(customPorts == [59999, 58488, 18442], "CLHUB_BRIDGE_PORT must take precedence")

        // 1. Loopback security guard must reject non-loopback URLs.
        try expect(LoopbackURLSessionTransport.isLoopback(makeTestURL(host: "127.0.0.1", port: 18442, path: "/health")), "127.0.0.1 must be allowed")
        try expect(LoopbackURLSessionTransport.isLoopback(makeTestURL(host: "localhost", port: 18442, path: "/health")), "localhost must be allowed")
        try expect(!LoopbackURLSessionTransport.isLoopback(makeTestURL(host: "remote.invalid", path: "/health")), "remote host must be rejected")
        try expect(!LoopbackURLSessionTransport.isLoopback(makeTestURL(host: "192.168.1.10", port: 18442, path: "/health")), "LAN IP must be rejected")

        // 2. Schema v2 HUD snapshot decoding + conversion to native ProviderSnapshot.
        let snapshotJSON = """
        {
          "schema_version": 2,
          "generated_at": 1765280100.0,
          "kernel": {
            "mode": "readonly_sidecar",
            "pid": 4242,
            "version": "0.8.0",
            "active_requests": 0,
            "warm_pool_hit_rate": 0.0,
            "capabilities": ["quota_probes", "burn_rate", "ledger_readonly"]
          },
          "providers": [
            {
              "id": "agy",
              "name": "Antigravity",
              "status": "LIVE",
              "source": "sidecar:agy-snapshot",
              "observed_at": 1765280000.0,
              "primary_window_id": null,
              "balance": null,
              "currency": null,
              "refresh_issue": null,
              "windows": [
                {
                  "id": "gemini-weekly",
                  "bucket_id": "gemini-weekly",
                  "group_name": "Gemini Models",
                  "label": "Gemini Models · weekly",
                  "remaining_percent": 64.0,
                  "window_minutes": 10080,
                  "resets_at": 1765884800.0,
                  "disabled": false,
                  "raw_period": "weekly"
                }
              ],
              "agy": {
                "active_account": "account2",
                "configured_model": null,
                "accounts": [
                  {
                    "id": "account2",
                    "status": "LIVE",
                    "is_active": true,
                    "disabled": false,
                    "note": "备用号",
                    "cooling_models": {},
                    "windows": [
                      {
                        "id": "gemini-weekly",
                        "bucket_id": "gemini-weekly",
                        "group_name": "Gemini Models",
                        "label": "Gemini Models · weekly",
                        "remaining_percent": 64.0,
                        "window_minutes": 10080,
                        "resets_at": 1765884800.0,
                        "disabled": false,
                        "raw_period": "weekly"
                      }
                    ]
                  }
                ]
              }
            }
          ],
          "burn_rate": {
            "active_rate_per_hour": 12500.0,
            "rate_15m_per_hour": 15000.0,
            "rate_60m_per_hour": 8750.0,
            "status": "safe",
            "overall_cache_hit_percent": 82.4,
            "total_requests_24h": 42,
            "top_projects_24h": [
              {"project": "rex-quota", "cli": "clhub", "weighted_units": 90000.0, "request_count": 12}
            ]
          },
          "budget": {
            "active": false,
            "daily_usd": null,
            "daily_spent_24h_usd": 0.0,
            "daily_warning": false,
            "daily_exceeded": false,
            "action": "downgrade",
            "warn_pct": 80
          },
          "breakers": {
            "open_count": 0,
            "open_providers": []
          }
        }
        """
        let decoded = try JSONDecoder().decode(KernelHUDSnapshot.self, from: Data(snapshotJSON.utf8))
        try expect(decoded.schemaVersion == 2 && decoded.kernel.mode == .readonlySidecar, "schema v2 header decoded")
        try expect(decoded.burnRate.overallCacheHitPercent == 82.4 && decoded.burnRate.topProjects24h.count == 1, "burn rate summary decoded")
        let nativeProvider = decoded.providers[0].toProviderSnapshot()
        try expect(nativeProvider.id == "agy" && nativeProvider.status == "LIVE", "provider converted to native ProviderSnapshot")
        try expect(nativeProvider.windows.first?.remainingPercent == 64.0, "window remaining_percent preserved")
        try expect(nativeProvider.agyActiveAccount == "account2" && nativeProvider.agyAccounts?.first?.labelNote == "备用号", "AGY multi-account metadata preserved")

        // 3. Auto-discovery fallback: external clhub absent -> launch frozen read-only sidecar.
        let transport = MockKernelTransport()
        let sidecarHandshake = SidecarHandshake(
            status: "ready",
            mode: .readonlySidecar,
            port: 54321,
            token: "tok_sidecar",
            pid: 9001,
            version: "0.8.0",
            schemaVersion: 2,
            capabilities: ["quota_probes", "burn_rate", "ledger_readonly"]
        )
        let launcher = MockSidecarLauncher(handshake: sidecarHandshake)
        let client = KernelDiscoveryClient(
            externalPorts: [18442],
            minSchemaVersion: 2,
            transport: transport,
            launcher: launcher
        )

        let ep1 = try await client.discoverOrStart()
        try expect(ep1.isManagedSidecar && ep1.mode == .readonlySidecar && !ep1.canMutate, "must fall back to readonly sidecar when clhub is absent")
        try expect(launcher.launchCount == 1, "sidecar must be launched once")

        // Fetch snapshot via managed sidecar endpoint.
        let sidecarSnapURL = makeTestURL(host: "127.0.0.1", port: 54321, path: "/v1/hud/snapshot")
        transport.setResponse(for: sidecarSnapURL, data: Data(snapshotJSON.utf8))
        let fetched = try await client.fetchSnapshot(from: ep1)
        try expect(fetched.providers.count == 1 && fetched.providers[0].id == "agy", "snapshot fetched cleanly from sidecar")

        // 4. Incompatible external clhub (schema_version 1) must be ignored in favor of healthy sidecar.
        let oldClhubHealth = #"{"status":"ok","mode":"full_bridge","version":"0.7.0","schema_version":1,"pid":1001,"capabilities":["control_mutations"]}"#
        let sidecarHealth = #"{"status":"clhub_sidecar","mode":"readonly_sidecar","version":"0.8.0","schema_version":2,"pid":9001,"capabilities":["quota_probes","burn_rate","ledger_readonly"]}"#
        let extHealthURL = makeTestURL(host: "127.0.0.1", port: 18442, path: "/health")
        let sidecarHealthURL = makeTestURL(host: "127.0.0.1", port: 54321, path: "/health")
        transport.setResponse(for: extHealthURL, data: Data(oldClhubHealth.utf8))
        transport.setResponse(for: sidecarHealthURL, data: Data(sidecarHealth.utf8))
        let ep2 = try await client.discoverOrStart()
        try expect(ep2.isManagedSidecar && launcher.launchCount == 1, "incompatible external schema v1 must keep reusing existing healthy sidecar")

        // 5. External full clhub (schema_version 2 + control_mutations) comes online -> auto-upgrade & stop sidecar.
        let newClhubHealth = #"{"status":"ok","mode":"full_bridge","version":"0.9.0","schema_version":2,"pid":2002,"capabilities":["quota_probes","burn_rate","ledger_readonly","control_mutations"]}"#
        transport.setResponse(for: extHealthURL, data: Data(newClhubHealth.utf8))
        let ep3 = try await client.discoverOrStart()
        try expect(!ep3.isManagedSidecar && ep3.mode == .fullBridge && ep3.canMutate, "compatible external clhub must take over with control_mutations")
        try expect(launcher.lastHandle?.stopCount == 1 && launcher.lastHandle?.isRunning == false, "upgrading to external clhub must cleanly stop managed sidecar")

        // 6. Control mutations must fail closed on read-only sidecar (zero POSTs) and when bridge_token is missing.
        var readOnlyThrown = false
        do {
            _ = try await client.preferAgyAccount("account2", on: ep1)
        } catch KernelDiscoveryError.readOnlyMode {
            readOnlyThrown = true
        }
        try expect(readOnlyThrown && transport.postedRequests.isEmpty, "readonly endpoint must throw readOnlyMode without sending POST")

        let noTokenClient = KernelDiscoveryClient(
            externalPorts: [18442],
            minSchemaVersion: 2,
            transport: transport,
            launcher: launcher,
            bridgeTokenProvider: { nil }
        )
        var missingTokenThrown = false
        do {
            _ = try await noTokenClient.triggerRefresh(force: false, on: ep3)
        } catch KernelDiscoveryError.missingBridgeToken {
            missingTokenThrown = true
        }
        try expect(missingTokenThrown && transport.postedRequests.isEmpty, "missing bridge_token must throw missingBridgeToken without sending POST")

        // 7. Authenticated control mutations on full_bridge attach Bearer token and decode KernelControlResult.
        let authedClient = KernelDiscoveryClient(
            externalPorts: [18442],
            minSchemaVersion: 2,
            transport: transport,
            launcher: launcher,
            bridgeTokenProvider: { "clhub_tok_unit_test_999999" }
        )
        let preferURL = makeTestURL(host: "127.0.0.1", port: 18442, path: "/v1/control/agy/prefer")
        let preferResp = #"{"ok":true,"action":"agy_prefer","account_id":"account2","previous_account_id":"default"}"#
        transport.setPostResponse(for: preferURL, data: Data(preferResp.utf8), status: 200)
        let prefRes = try await authedClient.preferAgyAccount("account2", on: ep3)
        try expect(prefRes.ok && prefRes.accountID == "account2" && prefRes.previousAccountID == "default", "preferAgyAccount decodes response")
        try expect(transport.postedRequests.last?.token == "clhub_tok_unit_test_999999", "control POST must attach local bridge token")

        // 8. Rail status badge projection priority: breakers > budget exceeded/warning > burn > info.
        func decodeSnap(
            mode: String = "full_bridge",
            burnStatus: String = "idle",
            req24h: Int = 0,
            budgetActive: Bool = false,
            dailyUSD: String = "null",
            spentUSD: Double = 0.0,
            dailyWarn: Bool = false,
            dailyExceeded: Bool = false,
            openBreakers: Int = 0,
            openProviders: [String] = []
        ) throws -> KernelHUDSnapshot {
            let provJSON = openProviders.map { "\"\($0)\"" }.joined(separator: ",")
            let raw = """
            {
              "schema_version": 2,
              "generated_at": 1765280100.0,
              "kernel": {"mode": "\(mode)", "pid": 1, "version": "0.8.0", "active_requests": 0, "warm_pool_hit_rate": 0.0, "capabilities": ["quota_probes"]},
              "providers": [],
              "burn_rate": {"active_rate_per_hour": 0.0, "rate_15m_per_hour": 0.0, "rate_60m_per_hour": 0.0, "status": "\(burnStatus)", "overall_cache_hit_percent": null, "total_requests_24h": \(req24h), "top_projects_24h": []},
              "budget": {"active": \(budgetActive), "daily_usd": \(dailyUSD), "daily_spent_24h_usd": \(spentUSD), "daily_warning": \(dailyWarn), "daily_exceeded": \(dailyExceeded), "action": "downgrade", "warn_pct": 80},
              "breakers": {"open_count": \(openBreakers), "open_providers": [\(provJSON)]}
            }
            """
            return try JSONDecoder().decode(KernelHUDSnapshot.self, from: Data(raw.utf8))
        }

        let bBreaker = try decodeSnap(burnStatus: "burn", req24h: 10, budgetActive: true, dailyUSD: "5.0", spentUSD: 6.0, dailyWarn: true, dailyExceeded: true, openBreakers: 2, openProviders: ["deepseek", "gemini"]).railBadges()
        try expect(bBreaker.hasAlert && bBreaker.primaryPill?.label == "熔断 2" && bBreaker.primaryPill?.isAlert == true, "open breakers must take top rail badge priority")

        let bExceeded = try decodeSnap(burnStatus: "watch", budgetActive: true, dailyUSD: "5.0", spentUSD: 5.5, dailyWarn: true, dailyExceeded: true).railBadges()
        try expect(bExceeded.hasAlert && bExceeded.primaryPill?.label == "预算超限", "budget exceeded must rank above burn rate")

        let bWarn = try decodeSnap(budgetActive: true, dailyUSD: "10.0", spentUSD: 8.5, dailyWarn: true).railBadges()
        try expect(bWarn.hasAlert && bWarn.primaryPill?.label == "预算 85%" && bWarn.budgetPercent == 85, "budget warning must display rounded percent")

        let bBurn = try decodeSnap(burnStatus: "burn", req24h: 18).railBadges()
        try expect(bBurn.hasAlert && bBurn.primaryPill?.label == "速率偏高" && bBurn.isBurnElevated, "burn status must raise alert badge")

        let bInfoBudget = try decodeSnap(burnStatus: "safe", req24h: 12, budgetActive: true, dailyUSD: "10.0", spentUSD: 4.0).railBadges()
        try expect(!bInfoBudget.hasAlert && bInfoBudget.primaryPill?.label == "预算 40%" && bInfoBudget.primaryPill?.isAlert == false, "healthy active budget shows calm pill")

        let bInfoCalls = try decodeSnap(mode: "full_bridge", burnStatus: "idle", req24h: 3, spentUSD: 0.0072).railBadges()
        try expect(!bInfoCalls.hasAlert && bInfoCalls.primaryPill?.label == "24h·3次", "24h ledger calls show calm count pill")

        let bIdleFull = try decodeSnap(mode: "full_bridge", burnStatus: "idle", req24h: 0).railBadges()
        try expect(!bIdleFull.hasAlert && bIdleFull.primaryPill?.label == "内核就绪", "idle full_bridge shows ready pill")

        let bIdleSidecar = try decodeSnap(mode: "readonly_sidecar", burnStatus: "idle", req24h: 0).railBadges()
        try expect(!bIdleSidecar.hasAlert && bIdleSidecar.primaryPill == nil, "idle sidecar with no data stays quiet")

        // 9. AGY main card single-source convergence from full_bridge snapshot.
        let nowConverge = Date(timeIntervalSince1970: 1765280100.0)
        // Sidecar snapshot must NOT converge (returns nil so native probing remains independent).
        try expect(
            decoded.convergedAgyProviderSnapshot(configuredModel: "gemini-4-hydrogen-medium", now: nowConverge) == nil,
            "readonly_sidecar snapshot must not hijack AGY main card"
        )

        let fullBridgeAgyJSON = """
        {
          "schema_version": 2,
          "generated_at": 1765280100.0,
          "kernel": {
            "mode": "full_bridge",
            "pid": 8888,
            "version": "0.9.0",
            "active_requests": 1,
            "warm_pool_hit_rate": 0.5,
            "capabilities": ["quota_probes", "burn_rate", "ledger_readonly", "control_mutations"]
          },
          "providers": [
            {
              "id": "agy",
              "name": "Antigravity",
              "status": "LIVE",
              "source": "sidecar:agy-usage-probe",
              "observed_at": 1765280060.0,
              "primary_window_id": null,
              "balance": null,
              "currency": null,
              "refresh_issue": null,
              "windows": [
                {
                  "id": "gemini-5h",
                  "bucket_id": "gemini-5h",
                  "group_name": "Gemini Models",
                  "label": "Gemini Models · 5h",
                  "remaining_percent": 72.0,
                  "window_minutes": 300,
                  "resets_at": 1765290000.0,
                  "disabled": false,
                  "raw_period": "5h"
                },
                {
                  "id": "3p-weekly",
                  "bucket_id": "3p-weekly",
                  "group_name": "Claude/GPT",
                  "label": "Claude/GPT · weekly",
                  "remaining_percent": 100.0,
                  "window_minutes": 10080,
                  "resets_at": 0.0,
                  "disabled": false,
                  "raw_period": "weekly"
                }
              ],
              "agy": {
                "active_account": "account2",
                "configured_model": null,
                "accounts": [
                  {
                    "id": "default",
                    "status": "LIVE",
                    "is_active": false,
                    "disabled": false,
                    "note": "主号",
                    "cooling_models": {},
                    "windows": [
                      {
                        "id": "gemini-5h",
                        "bucket_id": "gemini-5h",
                        "group_name": "Gemini Models",
                        "label": "Gemini Models · 5h",
                        "remaining_percent": 20.0,
                        "window_minutes": 300,
                        "resets_at": 1765290000.0,
                        "disabled": false,
                        "raw_period": "5h"
                      }
                    ]
                  },
                  {
                    "id": "account2",
                    "status": "LIVE",
                    "is_active": true,
                    "disabled": false,
                    "note": "备用号",
                    "cooling_models": {"gemini-4-hydrogen-medium": 1765281900.0, "expired-model": 1765270000.0},
                    "windows": [
                      {
                        "id": "gemini-5h",
                        "bucket_id": "gemini-5h",
                        "group_name": "Gemini Models",
                        "label": "Gemini Models · 5h",
                        "remaining_percent": 72.0,
                        "window_minutes": 300,
                        "resets_at": 1765290000.0,
                        "disabled": false,
                        "raw_period": "5h"
                      }
                    ]
                  }
                ]
              }
            }
          ],
          "burn_rate": {"active_rate_per_hour": 0.0, "rate_15m_per_hour": 0.0, "rate_60m_per_hour": 0.0, "status": "idle", "overall_cache_hit_percent": null, "total_requests_24h": 0, "top_projects_24h": []},
          "budget": {"active": false, "daily_usd": null, "daily_spent_24h_usd": 0.0, "daily_warning": false, "daily_exceeded": false, "action": "downgrade", "warn_pct": 80},
          "breakers": {"open_count": 0, "open_providers": []}
        }
        """
        let fullBridgeSnap = try JSONDecoder().decode(KernelHUDSnapshot.self, from: Data(fullBridgeAgyJSON.utf8))
        let converged = fullBridgeSnap.convergedAgyProviderSnapshot(
            configuredModel: "gemini-4-hydrogen-medium",
            now: nowConverge
        )
        try expect(converged != nil, "fresh full_bridge AGY snapshot must converge")
        if let converged {
            try expect(converged.source == "clhub 内核 v0.9.0", "converged source must identify clhub kernel")
            try expect(converged.agyObservation == true && converged.agyActiveAccount == "account2", "active account and observation flag set")
            try expect(converged.agyModel == "gemini-4-hydrogen-medium", "configured model attached")
            try expect(converged.windows.first?.label == "Gemini Models · 5 小时", "window period label normalized to Chinese")
            try expect(converged.windows.last?.label == "Claude/GPT · 本周" && converged.windows.last?.resetsAt == nil, "zero reset epoch normalized to nil")
            try expect(converged.agyAccounts?.first?.id == "account2" && converged.agyAccounts?.first?.isActive == true, "active account sorted first")
            try expect(converged.agyAccounts?.first?.cooldownUntil == 1765281900.0, "model cooldown populated from active cooling_models")
            try expect(converged.agyAccounts?.first?.coolingModels?["expired-model"] == nil, "expired cooldown entries pruned")
            try expect(converged.agyFailoverNote?.contains("冷却中") == true, "failover note synthesized for cooling model")

            var ledger = RefreshLedger()
            ledger.updateAntigravityModel("gemini-4-hydrogen-medium")
            try expect(ledger.accept(converged, at: nowConverge), "RefreshLedger must accept fresh converged AGY snapshot")
        }

        // Stale full_bridge AGY observation (> 120s old) must return nil so coordinator refreshes or falls back.
        let staleNow = Date(timeIntervalSince1970: 1765280300.0)
        try expect(
            fullBridgeSnap.convergedAgyProviderSnapshot(configuredModel: "gemini-4-hydrogen-medium", now: staleNow) == nil,
            "stale full_bridge AGY observation (>120s) must not converge directly"
        )

        // 10. Provider 3-state visibility policy (pinned / auto / hidden + activity & alert surfacing + empty fallback).
        let pClaude = ProviderSnapshot(id: "claude", name: "Claude", status: "LIVE", source: "oauth", observedAt: 1765280000.0, note: "", windows: [])
        let pCodex = ProviderSnapshot(id: "codex", name: "Codex", status: "NOT_CONNECTED", source: "", observedAt: nil, note: "", windows: [])
        let pAgy = ProviderSnapshot(id: "agy", name: "Antigravity", status: "LIVE", source: "sidecar", observedAt: 1765280000.0, note: "", windows: [])
        let pGrok = ProviderSnapshot(id: "grok", name: "Grok", status: "NEEDS_AUTH", source: "", observedAt: nil, note: "", windows: [])
        let pDeepSeek = ProviderSnapshot(id: "deepseek", name: "DeepSeek", status: "NOT_CONNECTED", source: "", observedAt: nil, note: "", windows: [])
        let allProviders = [pClaude, pCodex, pAgy, pGrok, pDeepSeek]

        // Default auto-hide hides disconnected providers with no observation.
        let autoDefault = ProviderVisibilityPolicy.resolveVisibleProviders(
            allProviders,
            modes: [:],
            autoHideDisconnected: true
        )
        try expect(autoDefault.map(\.id) == ["claude", "agy"], "auto-hide must keep only active/observed providers by default")

        // Pinned providers sort first (even if disconnected); hidden providers stay excluded (even if LIVE).
        let pinnedAndHidden = ProviderVisibilityPolicy.resolveVisibleProviders(
            allProviders,
            modes: ["deepseek": .pinned, "claude": .hidden],
            autoHideDisconnected: true
        )
        try expect(pinnedAndHidden.map(\.id) == ["deepseek", "agy"], "pinned provider must sort first and hidden provider must be excluded")

        // Disconnected provider with recent 24h CLI activity or open circuit breaker must surface in auto mode.
        let surfaced = ProviderVisibilityPolicy.resolveVisibleProviders(
            allProviders,
            modes: [:],
            autoHideDisconnected: true,
            recentActiveProviderIDs: ["codex"],
            alertProviderIDs: ["grok"]
        )
        try expect(surfaced.map(\.id) == ["claude", "codex", "agy", "grok"], "recent activity and breaker alerts must surface auto providers")

        // Empty-rail guardrail: if all providers are disconnected (none pinned), fall back to non-hidden providers; if all hidden, fall back to all.
        let disconnectedOnly = [pCodex, pGrok, pDeepSeek]
        let fallbackNonHidden = ProviderVisibilityPolicy.resolveVisibleProviders(
            disconnectedOnly,
            modes: ["grok": .hidden],
            autoHideDisconnected: true
        )
        try expect(fallbackNonHidden.map(\.id) == ["codex", "deepseek"], "empty-rail guardrail must fall back to non-hidden providers")

        let fallbackAllHidden = ProviderVisibilityPolicy.resolveVisibleProviders(
            [pCodex, pGrok],
            modes: ["codex": .hidden, "grok": .hidden],
            autoHideDisconnected: true
        )
        try expect(fallbackAllHidden.map(\.id) == ["codex", "grok"], "guardrail must fall back to full list when every provider is hidden")

        // 11. Dynamic provider catalog merge & meter_kind (quota / budget / activity) decoding.
        let dynamicJSON = """
        {
          "schema_version": 2,
          "generated_at": 1765280100.0,
          "kernel": {"mode": "full_bridge", "pid": 42, "version": "0.10.0", "active_requests": 0, "warm_pool_hit_rate": 0.0, "capabilities": ["quota_probes", "burn_rate", "ledger_readonly", "control_mutations"]},
          "providers": [
            {
              "id": "agy",
              "name": "Antigravity",
              "status": "LIVE",
              "meter_kind": "quota",
              "source": "sidecar:agy",
              "observed_at": 1765280090.0,
              "requests_24h": 5,
              "breaker_open": false,
              "windows": []
            },
            {
              "id": "grok",
              "name": "Grok Bot",
              "status": "LIVE",
              "meter_kind": "activity",
              "source": "clhub:ledger",
              "observed_at": 1765280090.0,
              "requests_24h": 7,
              "breaker_open": false,
              "windows": []
            },
            {
              "id": "qwen",
              "name": "Qwen",
              "status": "LIVE",
              "meter_kind": "budget",
              "source": "clhub:ledger+budget",
              "observed_at": 1765280090.0,
              "primary_window_id": "budget-24h",
              "currency": "USD",
              "budget_limit_usd": 5.0,
              "budget_spent_24h_usd": 1.2,
              "requests_24h": 12,
              "breaker_open": false,
              "windows": [
                {"id": "budget-24h", "label": "24h 预算", "remaining_percent": 76.0, "window_minutes": 1440, "resets_at": null, "disabled": false, "raw_period": "24h"}
              ]
            },
            {
              "id": "zai",
              "name": "GLM",
              "status": "LIVE",
              "meter_kind": "activity",
              "source": "clhub:ledger",
              "observed_at": 1765280090.0,
              "requests_24h": 0,
              "breaker_open": true,
              "windows": []
            },
            {
              "id": "ollama",
              "name": "Ollama",
              "status": "NOT_CONNECTED",
              "meter_kind": "activity",
              "source": "clhub:catalog",
              "observed_at": null,
              "requests_24h": 0,
              "breaker_open": false,
              "windows": []
            }
          ],
          "burn_rate": {"active_rate_per_hour": 0.0, "rate_15m_per_hour": 0.0, "rate_60m_per_hour": 0.0, "status": "idle", "overall_cache_hit_percent": null, "total_requests_24h": 24, "top_projects_24h": []},
          "budget": {"active": true, "daily_usd": 10.0, "daily_spent_24h_usd": 1.2, "daily_warning": false, "daily_exceeded": false, "action": "downgrade", "warn_pct": 80},
          "breakers": {"open_count": 1, "open_providers": ["zai"]}
        }
        """
        let dynSnap = try JSONDecoder().decode(KernelHUDSnapshot.self, from: Data(dynamicJSON.utf8))
        let merged = dynSnap.mergedProviders(with: allProviders)
        try expect(merged.map(\.id) == ["claude", "codex", "agy", "grok", "deepseek", "qwen", "zai", "ollama"], "merged catalog must keep native 5 order and append extra kernel providers")
        let mergedGrok = merged.first { $0.id == "grok" }
        try expect(mergedGrok?.status == "LIVE" && mergedGrok?.meterKind == .activity && mergedGrok?.requests24h == 7, "disconnected native provider must upgrade to LIVE kernel telemetry")
        let mergedQwen = merged.first { $0.id == "qwen" }
        try expect(mergedQwen?.meterKind == .budget && mergedQwen?.headlineRemaining(at: nowConverge) == 76.0 && mergedQwen?.budgetLimitUSD == 5.0, "budget-tier dynamic provider must expose remaining budget percent")
        let mergedZai = merged.first { $0.id == "zai" }
        try expect(mergedZai?.breakerOpen == true, "breaker-open dynamic provider must propagate breakerOpen")

        // Visibility policy over merged 8-provider catalog: hides disconnected codex/deepseek/ollama, keeps LIVE + budget + breaker-open.
        let mergedVisible = ProviderVisibilityPolicy.resolveVisibleProviders(
            merged,
            modes: [:],
            autoHideDisconnected: true,
            recentActiveProviderIDs: Set(merged.filter { ($0.requests24h ?? 0) > 0 }.map(\.id)),
            alertProviderIDs: Set(dynSnap.breakers.openProviders)
        )
        try expect(mergedVisible.map(\.id) == ["claude", "agy", "grok", "qwen", "zai"], "auto visibility over merged catalog must hide unused services and surface active/budget/breaker providers")

        // 12. Per-provider 24h budget control mutation (set USD cap + clear cap + read-only guard).
        let budgetURL = makeTestURL(host: "127.0.0.1", port: 18442, path: "/v1/control/budget/set")
        let budgetSetResp = #"{"ok":true,"action":"budget_set","provider":"qwen","limit_usd":5.0,"cleared":false}"#
        transport.setPostResponse(for: budgetURL, data: Data(budgetSetResp.utf8), status: 200)
        let setRes = try await authedClient.setProviderBudget(provider: "qwen", limitUSD: 5.0, action: "downgrade", on: ep3)
        try expect(setRes.ok && setRes.action == "budget_set" && setRes.provider == "qwen" && setRes.limitUSD == 5.0 && setRes.cleared == false, "setProviderBudget must decode limit_usd and cleared=false")
        let lastSetBody = try JSONSerialization.jsonObject(with: transport.postedRequests.last?.body ?? Data()) as? [String: Any]
        try expect(lastSetBody?["provider"] as? String == "qwen" && (lastSetBody?["limit_usd"] as? Double) == 5.0, "setProviderBudget must POST provider and limit_usd")

        let budgetClearResp = #"{"ok":true,"action":"budget_set","provider":"qwen","limit_usd":null,"cleared":true}"#
        transport.setPostResponse(for: budgetURL, data: Data(budgetClearResp.utf8), status: 200)
        let clearRes = try await authedClient.setProviderBudget(provider: "qwen", limitUSD: nil, on: ep3)
        try expect(clearRes.ok && clearRes.cleared == true && clearRes.limitUSD == nil, "setProviderBudget(nil) must decode cleared=true")
        let lastClearBody = try JSONSerialization.jsonObject(with: transport.postedRequests.last?.body ?? Data()) as? [String: Any]
        try expect(lastClearBody?["clear"] as? Bool == true, "setProviderBudget(nil) must POST clear=true")

        var budgetReadOnlyThrown = false
        do {
            _ = try await authedClient.setProviderBudget(provider: "qwen", limitUSD: 5.0, on: ep1)
        } catch KernelDiscoveryError.readOnlyMode {
            budgetReadOnlyThrown = true
        }
        try expect(budgetReadOnlyThrown, "setProviderBudget on readonly sidecar must fail closed with readOnlyMode")

        // 13. Native LIVE balance provider (e.g. DeepSeek) inherits clhub budget window for ring % and reverts on clear.
        let nativeDeepSeek = ProviderSnapshot(
            id: "deepseek",
            name: "DeepSeek",
            status: "LIVE",
            source: "deepseek-api",
            observedAt: 1765280090.0,
            note: "",
            windows: [],
            balance: "28.50",
            currency: "CNY"
        )
        let dsBudgetJSON = """
        {
          "schema_version": 2,
          "generated_at": 1765280100.0,
          "kernel": {"mode": "full_bridge", "pid": 42, "version": "0.10.0", "active_requests": 0, "warm_pool_hit_rate": 0.0, "capabilities": ["quota_probes", "burn_rate", "ledger_readonly", "control_mutations"]},
          "providers": [
            {
              "id": "deepseek",
              "name": "DeepSeek",
              "status": "LIVE",
              "meter_kind": "budget",
              "source": "clhub:ledger+budget",
              "observed_at": 1765280095.0,
              "primary_window_id": "budget-24h",
              "currency": "USD",
              "budget_limit_usd": 4.17,
              "budget_spent_24h_usd": 0.42,
              "requests_24h": 4,
              "breaker_open": false,
              "windows": [
                {"id": "budget-24h", "label": "24h 预算", "remaining_percent": 89.9, "window_minutes": 1440, "resets_at": null, "disabled": false, "raw_period": "24h"}
              ]
            }
          ],
          "burn_rate": {"active_rate_per_hour": 0.0, "rate_15m_per_hour": 0.0, "rate_60m_per_hour": 0.0, "status": "idle", "overall_cache_hit_percent": null, "total_requests_24h": 4, "top_projects_24h": []},
          "budget": {"active": true, "daily_usd": null, "daily_spent_24h_usd": 0.42, "daily_warning": false, "daily_exceeded": false, "action": "downgrade", "warn_pct": 80},
          "breakers": {"open_count": 0, "open_providers": []}
        }
        """
        let dsBudgetSnap = try JSONDecoder().decode(KernelHUDSnapshot.self, from: Data(dsBudgetJSON.utf8))
        let mergedDSBudget = dsBudgetSnap.mergedProviders(with: [nativeDeepSeek]).first!
        try expect(mergedDSBudget.balance == "28.50" && mergedDSBudget.currency == "CNY", "native DeepSeek balance must be preserved")
        try expect(mergedDSBudget.meterKind == .budget && mergedDSBudget.budgetLimitUSD == 4.17, "native DeepSeek must inherit budget meterKind and limit")
        try expect(mergedDSBudget.headlineRemaining(at: nowConverge) == 89.9, "native DeepSeek with budget cap must expose headlineRemaining for percentage ring")

        let dsClearedJSON = """
        {
          "schema_version": 2,
          "generated_at": 1765280110.0,
          "kernel": {"mode": "full_bridge", "pid": 42, "version": "0.10.0", "active_requests": 0, "warm_pool_hit_rate": 0.0, "capabilities": ["quota_probes", "burn_rate", "ledger_readonly", "control_mutations"]},
          "providers": [
            {
              "id": "deepseek",
              "name": "DeepSeek",
              "status": "LIVE",
              "meter_kind": "activity",
              "source": "clhub:ledger",
              "observed_at": 1765280105.0,
              "primary_window_id": null,
              "currency": null,
              "budget_limit_usd": null,
              "budget_spent_24h_usd": 0.42,
              "requests_24h": 4,
              "breaker_open": false,
              "windows": []
            }
          ],
          "burn_rate": {"active_rate_per_hour": 0.0, "rate_15m_per_hour": 0.0, "rate_60m_per_hour": 0.0, "status": "idle", "overall_cache_hit_percent": null, "total_requests_24h": 4, "top_projects_24h": []},
          "budget": {"active": false, "daily_usd": null, "daily_spent_24h_usd": 0.42, "daily_warning": false, "daily_exceeded": false, "action": "downgrade", "warn_pct": 80},
          "breakers": {"open_count": 0, "open_providers": []}
        }
        """
        let dsClearedSnap = try JSONDecoder().decode(KernelHUDSnapshot.self, from: Data(dsClearedJSON.utf8))
        let mergedDSCleared = dsClearedSnap.mergedProviders(with: [nativeDeepSeek]).first!
        try expect(mergedDSCleared.meterKind == .activity && mergedDSCleared.budgetLimitUSD == nil, "clearing budget cap must clear budgetLimitUSD on native provider")
        try expect(mergedDSCleared.headlineRemaining(at: nowConverge) == nil, "clearing budget cap must remove percentage ring window on native balance provider")
    }
}
