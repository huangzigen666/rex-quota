import Foundation

/// Runtime mode reported by either an external full `clhub` bridge or the frozen read-only sidecar.
public enum KernelMode: String, Codable, Sendable, Equatable {
    case fullBridge = "full_bridge"
    case readonlySidecar = "readonly_sidecar"
    case unknown

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = KernelMode(rawValue: raw) ?? .unknown
    }
}

/// Response contract for `GET /health` and `GET /v1/health`.
public struct KernelHealth: Codable, Sendable, Equatable {
    public let status: String
    public let mode: KernelMode
    public let version: String
    public let schemaVersion: Int
    public let pid: Int?
    public let capabilities: [String]

    enum CodingKeys: String, CodingKey {
        case status
        case mode
        case version
        case schemaVersion = "schema_version"
        case pid
        case capabilities
    }

    public init(
        status: String,
        mode: KernelMode,
        version: String,
        schemaVersion: Int,
        pid: Int? = nil,
        capabilities: [String] = []
    ) {
        self.status = status
        self.mode = mode
        self.version = version
        self.schemaVersion = schemaVersion
        self.pid = pid
        self.capabilities = capabilities
    }

    public func isCompatible(minSchemaVersion: Int = 2) -> Bool {
        schemaVersion >= minSchemaVersion && mode != .unknown
    }
}

/// Single-line JSON handshake printed to stdout by `sidecar_server.py --port 0`.
public struct SidecarHandshake: Codable, Sendable, Equatable {
    public let status: String
    public let mode: KernelMode
    public let port: Int
    public let token: String
    public let pid: Int
    public let version: String
    public let schemaVersion: Int
    public let capabilities: [String]

    enum CodingKeys: String, CodingKey {
        case status
        case mode
        case port
        case token
        case pid
        case version
        case schemaVersion = "schema_version"
        case capabilities
    }

    public init(
        status: String,
        mode: KernelMode,
        port: Int,
        token: String,
        pid: Int,
        version: String,
        schemaVersion: Int,
        capabilities: [String]
    ) {
        self.status = status
        self.mode = mode
        self.port = port
        self.token = token
        self.pid = pid
        self.version = version
        self.schemaVersion = schemaVersion
        self.capabilities = capabilities
    }
}

/// Active discovered or managed kernel endpoint used by the HUD.
public struct KernelEndpoint: Sendable, Equatable {
    public let baseURL: URL
    public let mode: KernelMode
    public let version: String
    public let schemaVersion: Int
    public let capabilities: Set<String>
    public let sessionNonce: String?
    public let pid: Int?
    public let isManagedSidecar: Bool

    public init(
        baseURL: URL,
        mode: KernelMode,
        version: String,
        schemaVersion: Int,
        capabilities: Set<String>,
        sessionNonce: String? = nil,
        pid: Int? = nil,
        isManagedSidecar: Bool
    ) {
        self.baseURL = baseURL
        self.mode = mode
        self.version = version
        self.schemaVersion = schemaVersion
        self.capabilities = capabilities
        self.sessionNonce = sessionNonce
        self.pid = pid
        self.isManagedSidecar = isManagedSidecar
    }

    /// True only when connected to a full `clhub` daemon that advertises `control_mutations`.
    public var canMutate: Bool {
        mode == .fullBridge && capabilities.contains("control_mutations")
    }

    public func url(for path: String) -> URL {
        let normalized = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return baseURL.appendingPathComponent(normalized)
    }

    public static func loopbackBaseURL(host: String = "127.0.0.1", port: Int) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        return components.url
    }
}

// MARK: - Schema v2 HUD Snapshot DTOs

public struct KernelHUDSnapshot: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let generatedAt: Double
    public let kernel: KernelRuntimeInfo
    public let providers: [KernelProviderSnapshot]
    public let burnRate: KernelBurnRateSummary
    public let budget: KernelBudgetSummary
    public let breakers: KernelBreakersSummary

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case generatedAt = "generated_at"
        case kernel
        case providers
        case burnRate = "burn_rate"
        case budget
        case breakers
    }
}

public struct KernelRuntimeInfo: Codable, Sendable, Equatable {
    public let mode: KernelMode
    public let pid: Int?
    public let version: String
    public let activeRequests: Int
    public let warmPoolHitRate: Double
    public let capabilities: [String]

    enum CodingKeys: String, CodingKey {
        case mode
        case pid
        case version
        case activeRequests = "active_requests"
        case warmPoolHitRate = "warm_pool_hit_rate"
        case capabilities
    }
}

public struct KernelQuotaWindow: Codable, Sendable, Equatable {
    public let id: String
    public let bucketID: String?
    public let groupName: String?
    public let label: String
    public let remainingPercent: Double?
    public let windowMinutes: Int?
    public let resetsAt: Double?
    public let disabled: Bool?
    public let rawPeriod: String?

    enum CodingKeys: String, CodingKey {
        case id
        case bucketID = "bucket_id"
        case groupName = "group_name"
        case label
        case remainingPercent = "remaining_percent"
        case windowMinutes = "window_minutes"
        case resetsAt = "resets_at"
        case disabled
        case rawPeriod = "raw_period"
    }

    public func toQuotaWindow(normalizedAgyLabel: Bool = false) -> QuotaWindow {
        let normalizedReset: Double? = {
            guard let resetsAt, resetsAt.isFinite, resetsAt > 0 else { return nil }
            return resetsAt
        }()
        let resolvedLabel: String
        if normalizedAgyLabel, let groupName, !groupName.isEmpty {
            let periodLabel: String
            if windowMinutes == 300 {
                periodLabel = "5 小时"
            } else if windowMinutes == 10080 {
                periodLabel = "本周"
            } else if let rawPeriod, !rawPeriod.isEmpty {
                periodLabel = rawPeriod
            } else {
                periodLabel = ""
            }
            resolvedLabel = periodLabel.isEmpty ? groupName : "\(groupName) · \(periodLabel)"
        } else {
            resolvedLabel = label
        }
        return QuotaWindow(
            id: id,
            label: resolvedLabel,
            remainingPercent: remainingPercent,
            windowMinutes: windowMinutes,
            resetsAt: normalizedReset,
            disabled: disabled,
            rawPeriod: rawPeriod,
            bucketID: bucketID,
            groupName: groupName
        )
    }
}

public struct KernelAgyAccount: Codable, Sendable, Equatable {
    public let id: String
    public let status: String
    public let isActive: Bool
    public let disabled: Bool
    public let note: String
    public let coolingModels: [String: Double]?
    public let windows: [KernelQuotaWindow]

    enum CodingKeys: String, CodingKey {
        case id
        case status
        case isActive = "is_active"
        case disabled
        case note
        case coolingModels = "cooling_models"
        case windows
    }
}

public struct KernelAgyMetadata: Codable, Sendable, Equatable {
    public let activeAccount: String?
    public let configuredModel: String?
    public let accounts: [KernelAgyAccount]

    enum CodingKeys: String, CodingKey {
        case activeAccount = "active_account"
        case configuredModel = "configured_model"
        case accounts
    }
}

public struct KernelProviderSnapshot: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let status: String
    public let source: String
    public let observedAt: Double?
    public let primaryWindowID: String?
    public let balance: String?
    public let currency: String?
    public let meterKind: ProviderMeterKind?
    public let budgetLimitUSD: Double?
    public let budgetSpent24hUSD: Double?
    public let requests24h: Int?
    public let breakerOpen: Bool?
    public let refreshIssue: String?
    public let windows: [KernelQuotaWindow]
    public let agy: KernelAgyMetadata?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case status
        case source
        case observedAt = "observed_at"
        case primaryWindowID = "primary_window_id"
        case balance
        case currency
        case meterKind = "meter_kind"
        case budgetLimitUSD = "budget_limit_usd"
        case budgetSpent24hUSD = "budget_spent_24h_usd"
        case requests24h = "requests_24h"
        case breakerOpen = "breaker_open"
        case refreshIssue = "refresh_issue"
        case windows
        case agy
    }

    /// Convert a Schema v2 kernel provider payload into `rex-quota`'s native `ProviderSnapshot`.
    public func toProviderSnapshot() -> ProviderSnapshot {
        let resolvedNote: String = {
            if breakerOpen == true {
                return "clhub 熔断器已触发，请检查上游状态或复位熔断"
            }
            if meterKind == .budget, let limit = budgetLimitUSD {
                let spent = budgetSpent24hUSD ?? 0
                return String(format: "24h 预算上限 $%.2f · 已用 $%.2f", limit, spent)
            }
            if meterKind == .activity {
                let reqs = requests24h ?? 0
                if reqs > 0 {
                    if let spent = budgetSpent24hUSD, spent > 0 {
                        return String(format: "clhub 近 24h 调用 %d 次 · 估算 $%.2f", reqs, spent)
                    }
                    return "clhub 近 24h 调用 \(reqs) 次"
                }
                return status == "LIVE" ? "已通过 clhub 接入（无官方余量接口）" : "未在 clhub 配置密钥或暂无 24h 调用"
            }
            return ""
        }()
        let displayName = ProviderLinks.isWenQuPool(id) ? "WenQuPool" : name
        var snapshot = ProviderSnapshot(
            id: id,
            name: displayName,
            status: status,
            source: source,
            observedAt: observedAt,
            note: resolvedNote,
            windows: windows.map { $0.toQuotaWindow() },
            primaryWindowID: primaryWindowID,
            balance: balance,
            currency: currency,
            meterKind: meterKind,
            budgetLimitUSD: budgetLimitUSD,
            budgetSpent24hUSD: budgetSpent24hUSD,
            requests24h: requests24h,
            breakerOpen: breakerOpen
        )
        snapshot.refreshIssue = refreshIssue
        if let agy {
            snapshot.agyActiveAccount = agy.activeAccount
            snapshot.agyModel = agy.configuredModel
            snapshot.agyObservation = (id == "agy" && observedAt != nil)
            snapshot.agyAccounts = agy.accounts.map { acct in
                AgyAccountSnapshot(
                    id: acct.id,
                    status: acct.status,
                    source: source,
                    observedAt: observedAt,
                    note: acct.note,
                    windows: acct.windows.map { $0.toQuotaWindow() },
                    isActive: acct.isActive,
                    coolingModels: acct.coolingModels,
                    labelNote: acct.note.isEmpty ? nil : acct.note,
                    disabled: acct.disabled
                )
            }
        }
        return snapshot
    }
}

extension KernelHUDSnapshot {
    /// Merge native probes with dynamic kernel providers from `clhub` `/v1/hud/snapshot`.
    /// Native providers keep their primary quota/balance probes while inheriting kernel activity,
    /// breaker, and budget telemetry; disconnected native slots upgrade to LIVE kernel telemetry
    /// when available; extra kernel providers (e.g. Qwen, GLM, Kimi, MiniMax, Ollama, Gemini)
    /// are appended in catalog order.
    public func mergedProviders(with nativeProviders: [ProviderSnapshot]) -> [ProviderSnapshot] {
        let kernelByID = Dictionary(uniqueKeysWithValues: providers.map { ($0.id, $0) })
        var merged: [ProviderSnapshot] = []
        var seen = Set<String>()

        for native in nativeProviders {
            seen.insert(native.id)
            guard let kp = kernelByID[native.id] else {
                merged.append(native)
                continue
            }
            let nativeDisconnected = ProviderVisibilityPolicy.disconnectedStatuses.contains(native.status) && native.observedAt == nil
            if native.id != "agy", nativeDisconnected, kp.status == "LIVE" {
                var upgraded = kp.toProviderSnapshot()
                upgraded.name = native.name
                merged.append(upgraded)
                continue
            }
            var enriched = native
            enriched.requests24h = kp.requests24h ?? native.requests24h
            enriched.breakerOpen = (kp.breakerOpen == true) || breakers.openProviders.contains(native.id)
            enriched.budgetLimitUSD = kp.budgetLimitUSD
            enriched.budgetSpent24hUSD = kp.budgetSpent24hUSD
            if native.id != "agy", kp.meterKind == .budget, native.windows.isEmpty, !kp.windows.isEmpty {
                enriched.meterKind = .budget
                enriched.windows = kp.windows.map { $0.toQuotaWindow() }
                enriched.primaryWindowID = kp.primaryWindowID ?? enriched.windows.first?.id
            } else if enriched.meterKind == nil {
                enriched.meterKind = kp.meterKind ?? .quota
            }
            merged.append(enriched)
        }

        for kp in providers where !seen.contains(kp.id) {
            seen.insert(kp.id)
            var dyn = kp.toProviderSnapshot()
            if breakers.openProviders.contains(kp.id) {
                dyn.breakerOpen = true
            }
            merged.append(dyn)
        }
        return merged
    }
    /// Project the AGY provider from an online `full_bridge` snapshot directly into `rex-quota`'s
    /// native `ProviderSnapshot`, eliminating duplicate local `agy` CLI probing.
    /// Returns `nil` for read-only sidecar snapshots, missing/non-LIVE AGY payloads, or stale observations.
    public func convergedAgyProviderSnapshot(
        configuredModel: String? = nil,
        now: Date = Date(),
        maxAgeSeconds: TimeInterval = 120,
        rotationSummary: AgyRotationSummary? = nil
    ) -> ProviderSnapshot? {
        guard kernel.mode == .fullBridge else { return nil }
        guard let agyProvider = providers.first(where: { $0.id == "agy" }) else { return nil }
        guard agyProvider.status == "LIVE",
              let observedAt = agyProvider.observedAt,
              observedAt.isFinite,
              observedAt > 0 else { return nil }

        let nowEpoch = now.timeIntervalSince1970
        guard observedAt <= nowEpoch + 5,
              nowEpoch - observedAt <= maxAgeSeconds else { return nil }

        let activeWindows = agyProvider.windows.map { $0.toQuotaWindow(normalizedAgyLabel: true) }
        guard !activeWindows.isEmpty else { return nil }

        let normalizedModel: String? = {
            let candidate = configuredModel ?? agyProvider.agy?.configuredModel
            let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.flatMap { $0.isEmpty ? nil : $0 }
        }()
        let kernelSource = "clhub 内核 v\(kernel.version)"

        let rawAccounts = agyProvider.agy?.accounts ?? []
        let activeID = agyProvider.agy?.activeAccount
            ?? rawAccounts.first(where: \.isActive)?.id
            ?? rawAccounts.first?.id
            ?? "default"

        let orderedRawAccounts: [KernelAgyAccount] = {
            guard !rawAccounts.isEmpty else { return [] }
            let primary = rawAccounts.filter { $0.id == activeID }
            let others = rawAccounts.filter { $0.id != activeID }
            return primary + others
        }()

        var coolingByAccount: [String: [String: Double]] = [:]
        let mappedAccounts: [AgyAccountSnapshot] = orderedRawAccounts.map { acct in
            let activeCooling = (acct.coolingModels ?? [:]).filter { $0.value > nowEpoch }
            coolingByAccount[acct.id] = activeCooling
            let modelCooldown: Double? = normalizedModel.flatMap { activeCooling[$0] }
            return AgyAccountSnapshot(
                id: acct.id,
                status: acct.status,
                source: kernelSource,
                observedAt: observedAt,
                note: acct.note,
                windows: acct.windows.map { $0.toQuotaWindow(normalizedAgyLabel: true) },
                agyModel: normalizedModel,
                agyIssues: nil,
                cooldownUntil: modelCooldown,
                isActive: acct.id == activeID,
                coolingModels: activeCooling.isEmpty ? nil : activeCooling,
                labelNote: acct.note.isEmpty ? nil : acct.note,
                disabled: acct.disabled
            )
        }

        var snapshot = ProviderSnapshot(
            id: "agy",
            name: "Antigravity",
            status: "LIVE",
            source: kernelSource,
            observedAt: observedAt,
            windows: activeWindows,
            primaryWindowID: nil,
            balance: nil,
            currency: nil
        )
        snapshot.refreshIssue = agyProvider.refreshIssue
        snapshot.agyObservation = true
        snapshot.agyActiveAccount = activeID
        if mappedAccounts.count > 1 {
            snapshot.agyAccounts = mappedAccounts
            let order = mappedAccounts.map(\.id)
            snapshot.agyFailoverNote = AgyAccountRouting.note(
                active: activeID,
                ordered: order,
                cooling: coolingByAccount,
                at: nowEpoch
            )
        } else {
            let own = coolingByAccount[activeID] ?? [:]
            if !own.isEmpty, let earliest = own.values.min() {
                snapshot.agyFailoverNote = "\(own.keys.sorted().joined(separator: "、")) 冷却中，最早约 \(AgyAccountRouting.format(earliest - nowEpoch)) 后恢复"
            }
        }
        snapshot.agyRotation = rotationSummary
        snapshot.updateAntigravityModel(normalizedModel)
        return snapshot
    }
}

public struct KernelBurnRateProject: Codable, Sendable, Equatable {
    public let project: String
    public let cli: String
    public let weightedUnits: Double
    public let requestCount: Int

    enum CodingKeys: String, CodingKey {
        case project
        case cli
        case weightedUnits = "weighted_units"
        case requestCount = "request_count"
    }
}

public struct KernelBurnRateSummary: Codable, Sendable, Equatable {
    public let activeRatePerHour: Double
    public let rate15mPerHour: Double
    public let rate60mPerHour: Double
    public let status: String
    public let overallCacheHitPercent: Double?
    public let totalRequests24h: Int
    public let topProjects24h: [KernelBurnRateProject]

    enum CodingKeys: String, CodingKey {
        case activeRatePerHour = "active_rate_per_hour"
        case rate15mPerHour = "rate_15m_per_hour"
        case rate60mPerHour = "rate_60m_per_hour"
        case status
        case overallCacheHitPercent = "overall_cache_hit_percent"
        case totalRequests24h = "total_requests_24h"
        case topProjects24h = "top_projects_24h"
    }
}

public struct KernelBudgetSummary: Codable, Sendable, Equatable {
    public let active: Bool
    public let dailyUSD: Double?
    public let dailySpent24hUSD: Double
    public let dailyWarning: Bool
    public let dailyExceeded: Bool
    public let action: String
    public let warnPct: Int

    enum CodingKeys: String, CodingKey {
        case active
        case dailyUSD = "daily_usd"
        case dailySpent24hUSD = "daily_spent_24h_usd"
        case dailyWarning = "daily_warning"
        case dailyExceeded = "daily_exceeded"
        case action
        case warnPct = "warn_pct"
    }
}

public struct KernelBreakersSummary: Codable, Sendable, Equatable {
    public let openCount: Int
    public let openProviders: [String]

    enum CodingKeys: String, CodingKey {
        case openCount = "open_count"
        case openProviders = "open_providers"
    }
}

// MARK: - Rail Status Badge Projection

/// Compact badge projected onto the 88 pt desktop `QuotaRail`.
public struct KernelRailPill: Sendable, Equatable {
    public let label: String
    public let icon: String
    public let isAlert: Bool

    public init(label: String, icon: String, isAlert: Bool) {
        self.label = label
        self.icon = icon
        self.isAlert = isAlert
    }
}

/// Unified projection of `burn_rate`, `budget`, and `breakers` for `QuotaRail` badges and popovers.
public struct KernelRailBadges: Sendable, Equatable {
    public let primaryPill: KernelRailPill?
    public let hasAlert: Bool
    public let openBreakerCount: Int
    public let openBreakerProviders: [String]
    public let budgetPercent: Int?
    public let budgetSummary: String
    public let burnStatusLabel: String
    public let isBurnElevated: Bool
    public let tooltipSummary: String

    public init(
        primaryPill: KernelRailPill?,
        hasAlert: Bool,
        openBreakerCount: Int,
        openBreakerProviders: [String],
        budgetPercent: Int?,
        budgetSummary: String,
        burnStatusLabel: String,
        isBurnElevated: Bool,
        tooltipSummary: String
    ) {
        self.primaryPill = primaryPill
        self.hasAlert = hasAlert
        self.openBreakerCount = openBreakerCount
        self.openBreakerProviders = openBreakerProviders
        self.budgetPercent = budgetPercent
        self.budgetSummary = budgetSummary
        self.burnStatusLabel = burnStatusLabel
        self.isBurnElevated = isBurnElevated
        self.tooltipSummary = tooltipSummary
    }
}

extension KernelHUDSnapshot {
    /// Project `breakers`, `budget`, and `burn_rate` into a priority-ordered rail badge and popover summary.
    public func railBadges() -> KernelRailBadges {
        let openCount = max(0, breakers.openCount)
        let openProviders = breakers.openProviders

        let budgetPercent: Int?
        if budget.active, let limit = budget.dailyUSD, limit > 0 {
            budgetPercent = max(0, Int((budget.dailySpent24hUSD / limit * 100.0).rounded()))
        } else {
            budgetPercent = nil
        }

        let spentText = Self.formatUSD(budget.dailySpent24hUSD)
        let budgetSummary: String
        if budget.active, let limit = budget.dailyUSD, limit > 0 {
            let pctPart = budgetPercent.map { " (\($0)%)" } ?? ""
            budgetSummary = "预算 \(spentText) / \(Self.formatUSD(limit))\(pctPart)"
        } else if budget.dailySpent24hUSD > 0 {
            budgetSummary = "24h 花费 \(spentText)"
        } else {
            budgetSummary = "预算未启用"
        }

        let normalizedBurn = burnRate.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let burnStatusLabel: String
        let isBurnElevated: Bool
        switch normalizedBurn {
        case "burn":
            burnStatusLabel = "消耗偏高"
            isBurnElevated = true
        case "watch":
            burnStatusLabel = "偏快"
            isBurnElevated = true
        case "safe":
            burnStatusLabel = "平稳"
            isBurnElevated = false
        default:
            burnStatusLabel = "静默"
            isBurnElevated = false
        }

        let hasAlert = openCount > 0 || budget.dailyExceeded || budget.dailyWarning || isBurnElevated

        let primaryPill: KernelRailPill?
        if openCount > 0 {
            primaryPill = KernelRailPill(label: "熔断 \(openCount)", icon: "bolt.slash.fill", isAlert: true)
        } else if budget.dailyExceeded {
            primaryPill = KernelRailPill(label: "预算超限", icon: "dollarsign.circle.fill", isAlert: true)
        } else if budget.dailyWarning {
            let pctLabel = budgetPercent.map { "预算 \($0)%" } ?? "预算预警"
            primaryPill = KernelRailPill(label: pctLabel, icon: "dollarsign.circle.fill", isAlert: true)
        } else if normalizedBurn == "burn" {
            primaryPill = KernelRailPill(label: "速率偏高", icon: "flame.fill", isAlert: true)
        } else if normalizedBurn == "watch" {
            primaryPill = KernelRailPill(label: "速率偏快", icon: "flame.fill", isAlert: true)
        } else if let pct = budgetPercent {
            primaryPill = KernelRailPill(label: "预算 \(pct)%", icon: "dollarsign.circle", isAlert: false)
        } else if burnRate.totalRequests24h > 0 {
            primaryPill = KernelRailPill(label: "24h·\(burnRate.totalRequests24h)次", icon: "gauge.with.dots.needle.33percent", isAlert: false)
        } else if kernel.mode == .fullBridge {
            primaryPill = KernelRailPill(label: "内核就绪", icon: "bolt.horizontal.circle", isAlert: false)
        } else {
            primaryPill = nil
        }

        var parts: [String] = []
        if openCount > 0 {
            let names = openProviders.isEmpty ? "\(openCount) 项" : openProviders.joined(separator: ", ")
            parts.append("熔断：\(names)")
        } else {
            parts.append("熔断正常")
        }
        parts.append(budgetSummary)
        parts.append("速率：\(burnStatusLabel)（24h \(burnRate.totalRequests24h) 次）")

        return KernelRailBadges(
            primaryPill: primaryPill,
            hasAlert: hasAlert,
            openBreakerCount: openCount,
            openBreakerProviders: openProviders,
            budgetPercent: budgetPercent,
            budgetSummary: budgetSummary,
            burnStatusLabel: burnStatusLabel,
            isBurnElevated: isBurnElevated,
            tooltipSummary: parts.joined(separator: " · ")
        )
    }

    private static func formatUSD(_ value: Double) -> String {
        if value >= 10 { return String(format: "$%.2f", value) }
        if value >= 0.01 || value == 0 { return String(format: "$%.2f", value) }
        return String(format: "$%.4f", value)
    }
}

// MARK: - Control Mutation DTO

public struct KernelControlResult: Codable, Sendable, Equatable {
    public let ok: Bool
    public let action: String
    public let accountID: String?
    public let previousAccountID: String?
    public let provider: String?
    public let clearedProviders: [String]?
    public let refreshedAccounts: [String]?
    public let limitUSD: Double?
    public let cleared: Bool?
    public let snapshot: KernelHUDSnapshot?

    enum CodingKeys: String, CodingKey {
        case ok
        case action
        case accountID = "account_id"
        case previousAccountID = "previous_account_id"
        case provider
        case clearedProviders = "cleared_providers"
        case refreshedAccounts = "refreshed_accounts"
        case limitUSD = "limit_usd"
        case cleared
        case snapshot
    }
}

// MARK: - Errors & Protocols

public enum KernelDiscoveryError: Error, Sendable, Equatable {
    case nonLoopbackURL(String)
    case httpStatus(Int, String)
    case sidecarNotFound(String)
    case sidecarLaunchFailed(String)
    case incompatibleSchema(Int, Int)
    case invalidHandshake(String)
    case readOnlyMode
    case missingBridgeToken
}

public protocol KernelHTTPTransport: Sendable {
    func get(url: URL, sessionNonce: String?, timeout: TimeInterval) async throws -> (Data, Int)
    func post(url: URL, body: Data, bearerToken: String?, sessionNonce: String?, timeout: TimeInterval) async throws -> (Data, Int)
}

/// Strict loopback-only HTTP transport (refuses any non-loopback host, bypasses system proxies).
public struct LoopbackURLSessionTransport: KernelHTTPTransport {
    public init() {}

    public static func isLoopback(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" else { return false }
        guard let host = url.host?.lowercased() else { return false }
        return host == "127.0.0.1" || host == "localhost"
    }

    public func get(url: URL, sessionNonce: String?, timeout: TimeInterval) async throws -> (Data, Int) {
        guard Self.isLoopback(url) else {
            throw KernelDiscoveryError.nonLoopbackURL(url.absoluteString)
        }
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let sessionNonce, !sessionNonce.isEmpty {
            request.setValue(sessionNonce, forHTTPHeaderField: "X-Clhub-Session")
        }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (data, status)
    }

    public func post(url: URL, body: Data, bearerToken: String?, sessionNonce: String?, timeout: TimeInterval) async throws -> (Data, Int) {
        guard Self.isLoopback(url) else {
            throw KernelDiscoveryError.nonLoopbackURL(url.absoluteString)
        }
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        if let sessionNonce, !sessionNonce.isEmpty {
            request.setValue(sessionNonce, forHTTPHeaderField: "X-Clhub-Session")
        }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (data, status)
    }
}

public protocol ManagedSidecarHandle: Sendable {
    var handshake: SidecarHandshake { get }
    var isRunning: Bool { get }
    func stop()
}

public protocol SidecarLauncher: Sendable {
    func launch() async throws -> any ManagedSidecarHandle
}

/// Process-backed handle for the bundled read-only `sidecar_server.py`.
public final class ProcessSidecarHandle: ManagedSidecarHandle, @unchecked Sendable {
    public let handshake: SidecarHandshake
    private let process: Process
    private let lock = NSLock()

    public init(process: Process, handshake: SidecarHandshake) {
        self.process = process
        self.handshake = handshake
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return process.isRunning
    }

    public func stop() {
        lock.lock()
        let proc = process
        lock.unlock()
        if proc.isRunning {
            proc.terminate()
        }
    }

    deinit {
        stop()
    }
}

/// Spawns `Contents/Resources/Sidecar/sidecar_server.py --port 0 --parent-pid <pid>`
/// and parses its single-line JSON readiness handshake from stdout.
public struct BundledSidecarLauncher: SidecarLauncher {
    public let scriptURL: URL?
    public let pythonURL: URL
    public let handshakeTimeout: TimeInterval

    public init(
        scriptURL: URL? = Bundle.main.resourceURL?
            .appendingPathComponent("Sidecar", isDirectory: true)
            .appendingPathComponent("sidecar_server.py"),
        pythonURL: URL = URL(fileURLWithPath: "/usr/bin/python3"),
        handshakeTimeout: TimeInterval = 5.0
    ) {
        self.scriptURL = scriptURL
        self.pythonURL = pythonURL
        self.handshakeTimeout = handshakeTimeout
    }

    public func launch() async throws -> any ManagedSidecarHandle {
        guard let scriptURL, FileManager.default.isReadableFile(atPath: scriptURL.path) else {
            throw KernelDiscoveryError.sidecarNotFound(scriptURL?.path ?? "<nil>")
        }
        let process = Process()
        process.executableURL = pythonURL
        process.arguments = [
            "-B",
            scriptURL.path,
            "--port", "0",
            "--parent-pid", String(ProcessInfo.processInfo.processIdentifier)
        ]
        var env = ProcessInfo.processInfo.environment
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            throw KernelDiscoveryError.sidecarLaunchFailed(error.localizedDescription)
        }

        let lineData = try await readFirstLine(
            from: stdoutPipe.fileHandleForReading,
            timeout: handshakeTimeout,
            process: process
        )
        guard !lineData.isEmpty else {
            let errText = String(data: stderrPipe.fileHandleForReading.availableData, encoding: .utf8) ?? ""
            process.terminate()
            throw KernelDiscoveryError.invalidHandshake(errText.isEmpty ? "empty stdout handshake" : errText)
        }

        do {
            let handshake = try JSONDecoder().decode(SidecarHandshake.self, from: lineData)
            guard handshake.status == "ready", handshake.port > 0 else {
                process.terminate()
                throw KernelDiscoveryError.invalidHandshake("unexpected handshake status or port")
            }
            return ProcessSidecarHandle(process: process, handshake: handshake)
        } catch let err as KernelDiscoveryError {
            throw err
        } catch {
            process.terminate()
            throw KernelDiscoveryError.invalidHandshake(error.localizedDescription)
        }
    }

    private func readFirstLine(
        from handle: FileHandle,
        timeout: TimeInterval,
        process: Process
    ) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "rexquota.sidecar.handshake")
            let finished = LockedFlag()

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeout)
            timer.setEventHandler {
                if finished.markIfUnset() {
                    process.terminate()
                    continuation.resume(throwing: KernelDiscoveryError.sidecarLaunchFailed("handshake timeout"))
                }
            }
            timer.resume()

            queue.async {
                var buffer = Data()
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    if let nl = chunk.firstIndex(of: 0x0A) {
                        buffer.append(chunk[..<nl])
                        break
                    }
                    buffer.append(chunk)
                }
                timer.cancel()
                if finished.markIfUnset() {
                    continuation.resume(returning: buffer)
                }
            }
        }
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    func markIfUnset() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if flag { return false }
        flag = true
        return true
    }
}

// MARK: - KernelDiscoveryClient Actor

/// Auto-discovers a running full `clhub` daemon on loopback; if absent or schema-incompatible,
/// falls back to launching the app-bundled frozen read-only sidecar.
public actor KernelDiscoveryClient {
    public typealias BridgeTokenProvider = @Sendable () -> String?

    public let externalPorts: [Int]
    public let minSchemaVersion: Int
    public let probeTimeout: TimeInterval
    public let snapshotTimeout: TimeInterval
    public let controlTimeout: TimeInterval

    private let transport: any KernelHTTPTransport
    private let launcher: any SidecarLauncher
    private let bridgeTokenProvider: BridgeTokenProvider
    private var managedSidecar: (any ManagedSidecarHandle)?

    public init(
        externalPorts: [Int] = KernelDiscoveryClient.defaultExternalPorts(),
        minSchemaVersion: Int = 2,
        probeTimeout: TimeInterval = 1.2,
        snapshotTimeout: TimeInterval = 5.0,
        controlTimeout: TimeInterval = 15.0,
        transport: any KernelHTTPTransport = LoopbackURLSessionTransport(),
        launcher: any SidecarLauncher = BundledSidecarLauncher(),
        bridgeTokenProvider: @escaping BridgeTokenProvider = KernelDiscoveryClient.defaultBridgeToken
    ) {
        self.externalPorts = externalPorts
        self.minSchemaVersion = minSchemaVersion
        self.probeTimeout = probeTimeout
        self.snapshotTimeout = snapshotTimeout
        self.controlTimeout = controlTimeout
        self.transport = transport
        self.launcher = launcher
        self.bridgeTokenProvider = bridgeTokenProvider
    }

    public static func defaultBridgeToken() -> String? {
        let env = ProcessInfo.processInfo.environment
        let tokenURL: URL
        if let custom = env["CLHUB_BRIDGE_TOKEN_FILE"], !custom.isEmpty {
            tokenURL = URL(fileURLWithPath: custom)
        } else {
            tokenURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".claude-agy/bridge_token")
        }
        guard let raw = try? String(contentsOf: tokenURL, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func defaultExternalPorts(environment: [String: String] = ProcessInfo.processInfo.environment) -> [Int] {
        var ports: [Int] = []
        if let raw = environment["CLHUB_BRIDGE_PORT"], let parsed = Int(raw), parsed > 0, parsed <= 65535 {
            ports.append(parsed)
        }
        for fallbackPort in [58488, 18442] where !ports.contains(fallbackPort) {
            ports.append(fallbackPort)
        }
        return ports
    }

    /// Discover a compatible external `clhub` daemon first; otherwise reuse or start the bundled sidecar.
    public func discoverOrStart() async throws -> KernelEndpoint {
        // 1. Prefer an external running clhub bridge if healthy and schema-compatible.
        for port in externalPorts {
            guard let baseURL = KernelEndpoint.loopbackBaseURL(port: port) else { continue }
            if let health = await probeHealth(baseURL: baseURL, sessionNonce: nil),
               health.isCompatible(minSchemaVersion: minSchemaVersion) {
                if let existing = managedSidecar {
                    existing.stop()
                    managedSidecar = nil
                }
                return KernelEndpoint(
                    baseURL: baseURL,
                    mode: health.mode,
                    version: health.version,
                    schemaVersion: health.schemaVersion,
                    capabilities: Set(health.capabilities),
                    sessionNonce: nil,
                    pid: health.pid,
                    isManagedSidecar: false
                )
            }
        }

        // 2. Reuse existing managed sidecar if still alive and healthy.
        if let existing = managedSidecar, existing.isRunning {
            let hs = existing.handshake
            if let baseURL = KernelEndpoint.loopbackBaseURL(port: hs.port),
               let health = await probeHealth(baseURL: baseURL, sessionNonce: hs.token),
               health.isCompatible(minSchemaVersion: minSchemaVersion) {
                return KernelEndpoint(
                    baseURL: baseURL,
                    mode: health.mode,
                    version: health.version,
                    schemaVersion: health.schemaVersion,
                    capabilities: Set(health.capabilities),
                    sessionNonce: hs.token,
                    pid: health.pid ?? hs.pid,
                    isManagedSidecar: true
                )
            }
            existing.stop()
            managedSidecar = nil
        }

        // 3. Fall back to launching the frozen read-only bundled sidecar.
        let handle = try await launcher.launch()
        let hs = handle.handshake
        guard hs.schemaVersion >= minSchemaVersion else {
            handle.stop()
            throw KernelDiscoveryError.incompatibleSchema(hs.schemaVersion, minSchemaVersion)
        }
        guard let baseURL = KernelEndpoint.loopbackBaseURL(port: hs.port) else {
            handle.stop()
            throw KernelDiscoveryError.invalidHandshake("invalid port \(hs.port)")
        }
        managedSidecar = handle
        return KernelEndpoint(
            baseURL: baseURL,
            mode: hs.mode,
            version: hs.version,
            schemaVersion: hs.schemaVersion,
            capabilities: Set(hs.capabilities),
            sessionNonce: hs.token,
            pid: hs.pid,
            isManagedSidecar: true
        )
    }

    /// Fetch the unified Schema v2 HUD snapshot from an active endpoint.
    public func fetchSnapshot(from endpoint: KernelEndpoint) async throws -> KernelHUDSnapshot {
        let url = endpoint.url(for: "/v1/hud/snapshot")
        let (data, status) = try await transport.get(url: url, sessionNonce: endpoint.sessionNonce, timeout: snapshotTimeout)
        guard status == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw KernelDiscoveryError.httpStatus(status, body)
        }
        let snapshot = try JSONDecoder().decode(KernelHUDSnapshot.self, from: data)
        guard snapshot.schemaVersion >= minSchemaVersion else {
            throw KernelDiscoveryError.incompatibleSchema(snapshot.schemaVersion, minSchemaVersion)
        }
        return snapshot
    }

    /// Switch the preferred AGY account on a connected `full_bridge` daemon.
    public func preferAgyAccount(_ accountID: String, on endpoint: KernelEndpoint) async throws -> KernelControlResult {
        try await postControl(
            path: "/v1/control/agy/prefer",
            payload: ["account_id": accountID],
            on: endpoint
        )
    }

    /// Reset a single provider circuit breaker or all breakers (`provider == nil` or `"all"`).
    public func resetBreaker(provider: String? = nil, on endpoint: KernelEndpoint) async throws -> KernelControlResult {
        var payload: [String: String] = [:]
        if let provider, !provider.isEmpty {
            payload["provider"] = provider
        }
        return try await postControl(
            path: "/v1/control/breaker/reset",
            payload: payload,
            on: endpoint
        )
    }

    /// Trigger a manual refresh on a connected `full_bridge` daemon and return its fresh Schema v2 snapshot.
    public func triggerRefresh(force: Bool = true, on endpoint: KernelEndpoint) async throws -> KernelControlResult {
        try await postControl(
            path: "/v1/control/refresh",
            payload: ["force": force],
            on: endpoint
        )
    }

    private struct BudgetSetPayload: Encodable {
        let provider: String
        let limitUSD: Double?
        let clear: Bool?
        let action: String?

        enum CodingKeys: String, CodingKey {
            case provider
            case limitUSD = "limit_usd"
            case clear
            case action
        }
    }

    /// Set or clear a per-provider rolling 24h USD budget cap on a connected `full_bridge` daemon.
    public func setProviderBudget(
        provider: String,
        limitUSD: Double?,
        action: String? = nil,
        on endpoint: KernelEndpoint
    ) async throws -> KernelControlResult {
        let payload = BudgetSetPayload(
            provider: provider,
            limitUSD: limitUSD,
            clear: limitUSD == nil ? true : nil,
            action: limitUSD == nil ? nil : action
        )
        return try await postControl(
            path: "/v1/control/budget/set",
            payload: payload,
            on: endpoint
        )
    }

    private func postControl<T: Encodable>(path: String, payload: T, on endpoint: KernelEndpoint) async throws -> KernelControlResult {
        guard endpoint.canMutate else {
            throw KernelDiscoveryError.readOnlyMode
        }
        guard let token = bridgeTokenProvider(), !token.isEmpty else {
            throw KernelDiscoveryError.missingBridgeToken
        }
        let body = try JSONEncoder().encode(payload)
        let url = endpoint.url(for: path)
        let (data, status) = try await transport.post(
            url: url,
            body: body,
            bearerToken: token,
            sessionNonce: endpoint.sessionNonce,
            timeout: controlTimeout
        )
        guard status == 200 else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw KernelDiscoveryError.httpStatus(status, text)
        }
        return try JSONDecoder().decode(KernelControlResult.self, from: data)
    }

    public func shutdownManagedSidecar() {
        managedSidecar?.stop()
        managedSidecar = nil
    }

    private func probeHealth(baseURL: URL, sessionNonce: String?) async -> KernelHealth? {
        let url = baseURL.appendingPathComponent("health")
        do {
            let (data, status) = try await transport.get(url: url, sessionNonce: sessionNonce, timeout: probeTimeout)
            guard status == 200 else { return nil }
            return try JSONDecoder().decode(KernelHealth.self, from: data)
        } catch {
            return nil
        }
    }
}
