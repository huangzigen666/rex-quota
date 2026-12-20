import Foundation
import QuotaCore

/// Observable snapshot of the local kernel discovery / sidecar runtime state for HUD & Settings UI.
public struct KernelRuntimeState: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case idle
        case connected(KernelEndpoint)
        case unavailable(String)
    }

    public let phase: Phase
    public let lastSnapshot: KernelHUDSnapshot?
    public let lastSyncedAt: Date?

    public static let idle = KernelRuntimeState(phase: .idle, lastSnapshot: nil, lastSyncedAt: nil)

    public init(phase: Phase, lastSnapshot: KernelHUDSnapshot?, lastSyncedAt: Date?) {
        self.phase = phase
        self.lastSnapshot = lastSnapshot
        self.lastSyncedAt = lastSyncedAt
    }

    public var endpoint: KernelEndpoint? {
        if case .connected(let ep) = phase { return ep }
        return nil
    }

    public var isFullBridge: Bool {
        endpoint?.mode == .fullBridge
    }

    public var isSidecar: Bool {
        endpoint?.mode == .readonlySidecar
    }

    public var canMutate: Bool {
        endpoint?.canMutate ?? false
    }

    public var title: String {
        switch phase {
        case .idle:
            return "等待内核探测"
        case .connected(let ep):
            switch ep.mode {
            case .fullBridge:
                return "clhub 完整内核 v\(ep.version)"
            case .readonlySidecar:
                return "内置只读 Sidecar v\(ep.version)"
            case .unknown:
                return "未知内核模式 v\(ep.version)"
            }
        case .unavailable:
            return "独立原生探针模式"
        }
    }

    public var badgeText: String {
        switch phase {
        case .idle:
            return "未探测"
        case .connected(let ep):
            if ep.canMutate { return "读写控制" }
            if ep.mode == .readonlySidecar { return "只读冻结" }
            return "只读"
        case .unavailable:
            return "原生直采"
        }
    }

    public var subtitle: String {
        switch phase {
        case .idle:
            return "启动后将自动探测本机 clhub，未检测到时回退至内置只读 Sidecar。"
        case .connected(let ep):
            let portText = ep.baseURL.port.map { ":\($0)" } ?? ""
            if ep.mode == .fullBridge {
                return "已接入本机 127.0.0.1\(portText)（Schema v\(ep.schemaVersion)），自动接管实时监控与控制面。"
            }
            return "本机 127.0.0.1\(portText)（Schema v\(ep.schemaVersion)），零配置只读运行；启动 clhub 后将自动热升级。"
        case .unavailable(let reason):
            return "未检测到本机 clhub 或内置 Sidecar（\(reason)），当前由原生探针独立运行。"
        }
    }
}

/// Non-blocking runtime coordinator bridging `KernelDiscoveryClient` into `QuotaStore`.
public actor KernelBridgeCoordinator {
    private let client: KernelDiscoveryClient
    private var currentState: KernelRuntimeState = .idle

    public init(client: KernelDiscoveryClient = KernelDiscoveryClient()) {
        self.client = client
    }

    public func state() -> KernelRuntimeState {
        currentState
    }

    /// Probe external `clhub` or start/reuse bundled read-only sidecar, then fetch Schema v2 HUD snapshot.
    /// Never throws: failures gracefully fall back to `.unavailable` so native providers remain unaffected.
    public func poll(now: Date = Date()) async -> KernelRuntimeState {
        do {
            let endpoint = try await client.discoverOrStart()
            let snapshot = try? await client.fetchSnapshot(from: endpoint)
            let next = KernelRuntimeState(
                phase: .connected(endpoint),
                lastSnapshot: mergeSnapshot(snapshot, over: currentState.lastSnapshot),
                lastSyncedAt: now
            )
            currentState = next
            return next
        } catch let err as KernelDiscoveryError {
            let reason: String
            switch err {
            case .sidecarNotFound:
                reason = "当前构建未打包 Sidecar"
            case .sidecarLaunchFailed(let detail):
                reason = "Sidecar 启动失败：\(detail)"
            case .incompatibleSchema(let got, let want):
                reason = "Schema v\(got) 低于最低要求 v\(want)"
            case .invalidHandshake(let detail):
                reason = "握手异常：\(detail)"
            case .httpStatus(let code, _):
                reason = "HTTP \(code)"
            case .nonLoopbackURL:
                reason = "拒绝非回环地址"
            case .readOnlyMode:
                reason = "当前为只读模式，未开放控制写入"
            case .missingBridgeToken:
                reason = "缺少本机 bridge_token，无法执行控制操作"
            }
            let next = KernelRuntimeState(phase: .unavailable(reason), lastSnapshot: currentState.lastSnapshot, lastSyncedAt: now)
            currentState = next
            return next
        } catch {
            let next = KernelRuntimeState(
                phase: .unavailable(error.localizedDescription),
                lastSnapshot: currentState.lastSnapshot,
                lastSyncedAt: now
            )
            currentState = next
            return next
        }
    }

    public func preferAgyAccount(_ accountID: String, now: Date = Date()) async throws -> KernelControlResult {
        let ep = try await resolveMutableEndpoint()
        let result = try await client.preferAgyAccount(accountID, on: ep)
        applyControlSnapshot(result.snapshot, endpoint: ep, now: now)
        return result
    }

    public func resetBreaker(provider: String? = nil, now: Date = Date()) async throws -> KernelControlResult {
        let ep = try await resolveMutableEndpoint()
        let result = try await client.resetBreaker(provider: provider, on: ep)
        applyControlSnapshot(result.snapshot, endpoint: ep, now: now)
        return result
    }

    public func triggerRefresh(force: Bool = true, now: Date = Date()) async throws -> KernelControlResult {
        let ep = try await resolveMutableEndpoint()
        let result = try await client.triggerRefresh(force: force, on: ep)
        applyControlSnapshot(result.snapshot, endpoint: ep, now: now)
        return result
    }

    public func setProviderBudget(
        provider: String,
        limitUSD: Double?,
        action: String? = nil,
        now: Date = Date()
    ) async throws -> KernelControlResult {
        let ep = try await resolveMutableEndpoint()
        let result = try await client.setProviderBudget(provider: provider, limitUSD: limitUSD, action: action, on: ep)
        applyControlSnapshot(result.snapshot, endpoint: ep, now: now)
        return result
    }

    /// Project a fresh AGY `ProviderSnapshot` directly from a `full_bridge` runtime state,
    /// enriching it with local rotation rules when present.
    public nonisolated static func projectAgySnapshot(
        from state: KernelRuntimeState,
        configuredModel: String?,
        now: Date = Date(),
        maxAgeSeconds: TimeInterval = 120,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> ProviderSnapshot? {
        guard state.isFullBridge, let snap = state.lastSnapshot else { return nil }
        guard var projected = snap.convergedAgyProviderSnapshot(
            configuredModel: configuredModel,
            now: now,
            maxAgeSeconds: maxAgeSeconds
        ) else { return nil }
        let activeID = projected.agyActiveAccount ?? "default"
        let accountsForRotation: [AgyAccountSnapshot]
        if let multi = projected.agyAccounts, !multi.isEmpty {
            accountsForRotation = multi
        } else {
            accountsForRotation = [
                AgyAccountSnapshot(
                    id: activeID,
                    status: projected.status,
                    source: projected.source,
                    observedAt: projected.observedAt,
                    note: projected.note,
                    windows: projected.windows,
                    agyModel: projected.agyModel,
                    isActive: true
                )
            ]
        }
        projected.agyRotation = AntigravitySharedState.readRotationSummary(
            accounts: accountsForRotation,
            activeID: activeID,
            now: now,
            environment: environment
        )
        return projected
    }

    /// Resolve AGY quota from `full_bridge` when online, avoiding duplicate local `agy` CLI probes.
    /// Returns `(provider: nil, state)` whenever `full_bridge` is offline, read-only, or cannot
    /// supply a fresh AGY observation so callers cleanly fall back to native `ProviderClient`.
    public func resolveConvergedAgySnapshot(
        configuredModel: String?,
        forceRefreshIfStale: Bool = true,
        now: Date = Date(),
        maxAgeSeconds: TimeInterval = 120,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> (provider: ProviderSnapshot?, state: KernelRuntimeState) {
        var didPoll = false
        if case .idle = currentState.phase {
            _ = await poll(now: now)
            didPoll = true
        }

        guard currentState.isFullBridge else {
            return (nil, currentState)
        }

        let syncAge = currentState.lastSyncedAt.map { now.timeIntervalSince($0) } ?? .infinity
        if syncAge >= 0, syncAge < 15,
           let projected = Self.projectAgySnapshot(
               from: currentState,
               configuredModel: configuredModel,
               now: now,
               maxAgeSeconds: maxAgeSeconds,
               environment: environment
           ) {
            return (projected, currentState)
        }

        if !didPoll {
            _ = await poll(now: now)
        }

        guard currentState.isFullBridge else {
            return (nil, currentState)
        }

        if let projected = Self.projectAgySnapshot(
            from: currentState,
            configuredModel: configuredModel,
            now: now,
            maxAgeSeconds: maxAgeSeconds,
            environment: environment
        ) {
            return (projected, currentState)
        }

        if forceRefreshIfStale, currentState.canMutate {
            if let _ = try? await triggerRefresh(force: true, now: now),
               let projected = Self.projectAgySnapshot(
                   from: currentState,
                   configuredModel: configuredModel,
                   now: now,
                   maxAgeSeconds: max(maxAgeSeconds, 120),
                   environment: environment
               ) {
                return (projected, currentState)
            }
        }

        return (nil, currentState)
    }

    private func resolveMutableEndpoint() async throws -> KernelEndpoint {
        let endpoint: KernelEndpoint
        if let existing = currentState.endpoint {
            endpoint = existing
        } else {
            endpoint = try await client.discoverOrStart()
        }
        guard endpoint.canMutate else {
            throw KernelDiscoveryError.readOnlyMode
        }
        return endpoint
    }

    private func mergeSnapshot(_ incoming: KernelHUDSnapshot?, over existing: KernelHUDSnapshot?) -> KernelHUDSnapshot? {
        guard let incoming else { return existing }
        guard let existing else { return incoming }
        return incoming.generatedAt >= existing.generatedAt ? incoming : existing
    }

    private func applyControlSnapshot(_ snapshot: KernelHUDSnapshot?, endpoint: KernelEndpoint, now: Date) {
        if let snapshot {
            guard let merged = mergeSnapshot(snapshot, over: currentState.lastSnapshot) else { return }
            currentState = KernelRuntimeState(
                phase: .connected(endpoint),
                lastSnapshot: merged,
                lastSyncedAt: now
            )
        }
    }

    public func shutdown() async {
        await client.shutdownManagedSidecar()
        currentState = .idle
    }
}
