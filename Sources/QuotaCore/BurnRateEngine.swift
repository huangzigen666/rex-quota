import Foundation

public enum BurnRateStatus: String, Codable, Equatable, Sendable {
    case idle
    case safe
    case watch
    case burn
}

public struct CLIShare: Codable, Equatable, Sendable {
    public var cli: String
    public var weightedUnits: Double
    public var sharePercent: Double

    public init(cli: String, weightedUnits: Double, sharePercent: Double) {
        self.cli = cli
        self.weightedUnits = weightedUnits
        self.sharePercent = sharePercent
    }
}

/// Per-CLI local usage breakdown over the last 24h plus its own active burn status.
public struct CLIUsageDetail: Codable, Equatable, Sendable {
    public var cli: String
    public var requestCount: Int
    public var freshInput: Int
    public var cacheRead: Int
    public var cacheWrite: Int
    public var billableOutput: Int
    public var cacheHitPercent: Double?
    public var topProject: String?
    public var activeRatePerHour: Double
    public var status: BurnRateStatus
    public var spike: SpikeAlert?

    public init(
        cli: String,
        requestCount: Int,
        freshInput: Int,
        cacheRead: Int,
        cacheWrite: Int,
        billableOutput: Int,
        cacheHitPercent: Double?,
        topProject: String?,
        activeRatePerHour: Double,
        status: BurnRateStatus,
        spike: SpikeAlert?
    ) {
        self.cli = cli
        self.requestCount = requestCount
        self.freshInput = freshInput
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
        self.billableOutput = billableOutput
        self.cacheHitPercent = cacheHitPercent
        self.topProject = topProject
        self.activeRatePerHour = activeRatePerHour
        self.status = status
        self.spike = spike
    }
}

public struct ProjectUsage: Codable, Equatable, Sendable {
    public var project: String
    public var cli: String
    public var weightedUnits: Double
    public var requestCount: Int

    public init(project: String, cli: String, weightedUnits: Double, requestCount: Int) {
        self.project = project
        self.cli = cli
        self.weightedUnits = weightedUnits
        self.requestCount = requestCount
    }
}

public struct DailyUsageBucket: Codable, Equatable, Sendable {
    public var dayLabel: String
    public var weightedUnits: Double
    public var requestCount: Int
    public var isToday: Bool

    public init(dayLabel: String, weightedUnits: Double, requestCount: Int, isToday: Bool) {
        self.dayLabel = dayLabel
        self.weightedUnits = weightedUnits
        self.requestCount = requestCount
        self.isToday = isToday
    }
}

public struct CLISourceDiagnostic: Codable, Equatable, Sendable, Identifiable {
    public var id: String { cli }
    public var cli: String
    public var displayName: String
    public var rootPath: String
    public var exists: Bool
    public var recentFileCount: Int
    public var events24h: Int
    public var events7d: Int

    public init(
        cli: String,
        displayName: String,
        rootPath: String,
        exists: Bool,
        recentFileCount: Int,
        events24h: Int,
        events7d: Int
    ) {
        self.cli = cli
        self.displayName = displayName
        self.rootPath = rootPath
        self.exists = exists
        self.recentFileCount = recentFileCount
        self.events24h = events24h
        self.events7d = events7d
    }
}

public struct BurnRateReport: Codable, Equatable, Sendable {
    public var activeRatePerHour: Double
    public var rate15mPerHour: Double
    public var rate60mPerHour: Double
    public var estimatedTimeToEmpty: TimeInterval?
    public var status: BurnRateStatus
    public var cliShares: [CLIShare]
    public var cliDetails: [String: CLIUsageDetail]
    public var totalRequests24h: Int
    public var totalFreshInput24h: Int
    public var totalCacheRead24h: Int
    public var totalCacheWrite24h: Int
    public var totalOutput24h: Int
    public var overallCacheHitPercent: Double?
    public var topProjects24h: [ProjectUsage]
    public var dailyTrend7d: [DailyUsageBucket]
    public var spike: SpikeAlert?

    public init(
        activeRatePerHour: Double,
        rate15mPerHour: Double,
        rate60mPerHour: Double,
        estimatedTimeToEmpty: TimeInterval?,
        status: BurnRateStatus,
        cliShares: [CLIShare],
        cliDetails: [String: CLIUsageDetail] = [:],
        totalRequests24h: Int = 0,
        totalFreshInput24h: Int = 0,
        totalCacheRead24h: Int = 0,
        totalCacheWrite24h: Int = 0,
        totalOutput24h: Int = 0,
        overallCacheHitPercent: Double? = nil,
        topProjects24h: [ProjectUsage] = [],
        dailyTrend7d: [DailyUsageBucket] = [],
        spike: SpikeAlert?
    ) {
        self.activeRatePerHour = activeRatePerHour
        self.rate15mPerHour = rate15mPerHour
        self.rate60mPerHour = rate60mPerHour
        self.estimatedTimeToEmpty = estimatedTimeToEmpty
        self.status = status
        self.cliShares = cliShares
        self.cliDetails = cliDetails
        self.totalRequests24h = totalRequests24h
        self.totalFreshInput24h = totalFreshInput24h
        self.totalCacheRead24h = totalCacheRead24h
        self.totalCacheWrite24h = totalCacheWrite24h
        self.totalOutput24h = totalOutput24h
        self.overallCacheHitPercent = overallCacheHitPercent
        self.topProjects24h = topProjects24h
        self.dailyTrend7d = dailyTrend7d
        self.spike = spike
    }

    /// Maps a RexQuota provider ID (`claude`, `codex`, `agy`, `grok`, `deepseek`)
    /// strictly to its own local CLI detail, returning nil when that provider has
    /// no local CLI usage in the last 24h.
    public func detail(forProviderID providerID: String) -> CLIUsageDetail? {
        switch providerID {
        case "claude": return cliDetails["claude"]
        case "codex": return cliDetails["codex"]
        case "agy": return cliDetails["gemini"]
        case "grok": return cliDetails["grok_cli"]
        case "deepseek": return cliDetails["dsh"]
        default: return cliDetails[providerID]
        }
    }
}

/// Dual-window burn-rate estimator and 4-rule local spike attribution engine.
public enum BurnRateEngine {
    public static func evaluate(
        events: [UsageEvent],
        remainingUnits: Double? = nil,
        remainingPercent: Double? = nil,
        resetRemainingSeconds: TimeInterval? = nil,
        now: Date = Date(),
        hardSpikeFloorUnits: Double = 50_000
    ) -> BurnRateReport {
        let nowTs = now.timeIntervalSince1970
        let win15 = events.filter { $0.ts > nowTs - 900 && $0.ts <= nowTs }
        let win60 = events.filter { $0.ts > nowTs - 3600 && $0.ts <= nowTs }
        let sum15 = win15.reduce(0.0) { $0 + $1.weightedUnits }
        let sum60 = win60.reduce(0.0) { $0 + $1.weightedUnits }

        let rate15 = sum15 * 4.0
        let rate60 = sum60
        let activeRate = 0.6 * rate15 + 0.4 * rate60

        // Cross-CLI breakdown & per-CLI detail over last 24h.
        let win24h = events.filter { $0.ts > nowTs - 86_400 && $0.ts <= nowTs }
        let total24h = win24h.reduce(0.0) { $0 + $1.weightedUnits }
        let byCLI24h = Dictionary(grouping: win24h, by: \.cli)
        let byCLIAll = Dictionary(grouping: events, by: \.cli)

        let shares: [CLIShare] = byCLI24h.map { cli, list in
            let sum = list.reduce(0.0) { $0 + $1.weightedUnits }
            let pct = total24h > 0 ? (sum / total24h) * 100.0 : 0.0
            return CLIShare(cli: cli, weightedUnits: sum, sharePercent: pct)
        }.sorted { $0.weightedUnits != $1.weightedUnits ? $0.weightedUnits > $1.weightedUnits : $0.cli < $1.cli }

        var details: [String: CLIUsageDetail] = [:]
        for (cli, list24h) in byCLI24h {
            let fresh = list24h.reduce(0) { $0 + $1.freshInput }
            let cRead = list24h.reduce(0) { $0 + $1.cacheRead }
            let cWrite = list24h.reduce(0) { $0 + $1.cacheWrite }
            let outp = list24h.reduce(0) { $0 + $1.billableOutput }
            let totalIn = fresh + cRead + cWrite
            let hitPct: Double? = totalIn > 0 ? (Double(cRead) / Double(totalIn)) * 100.0 : nil

            let byProject = Dictionary(grouping: list24h, by: \.project)
            let namedProjects = byProject.filter { $0.key != "unknown" && !$0.key.isEmpty }
            let projectPool = namedProjects.isEmpty ? byProject : namedProjects
            let topProj = projectPool.max {
                $0.value.reduce(0.0) { $0 + $1.weightedUnits } < $1.value.reduce(0.0) { $0 + $1.weightedUnits }
            }?.key
            let resolvedTopProject = (topProj == nil || topProj == "unknown") ? nil : topProj

            let cliAll = byCLIAll[cli] ?? list24h
            let c15 = cliAll.filter { $0.ts > nowTs - 900 && $0.ts <= nowTs }.reduce(0.0) { $0 + $1.weightedUnits }
            let c60 = cliAll.filter { $0.ts > nowTs - 3600 && $0.ts <= nowTs }.reduce(0.0) { $0 + $1.weightedUnits }
            let cliActive = 0.6 * (c15 * 4.0) + 0.4 * c60
            let cliSpike = detectSpike(events: cliAll, nowTs: nowTs, hardFloorUnits: hardSpikeFloorUnits)
            let cliStatus: BurnRateStatus = {
                if c15 <= 0 { return .idle }
                if cliSpike != nil { return .burn }
                return .safe
            }()

            details[cli] = CLIUsageDetail(
                cli: cli,
                requestCount: list24h.count,
                freshInput: fresh,
                cacheRead: cRead,
                cacheWrite: cWrite,
                billableOutput: outp,
                cacheHitPercent: hitPct,
                topProject: resolvedTopProject,
                activeRatePerHour: cliActive,
                status: cliStatus,
                spike: cliSpike
            )
        }

        let tte: TimeInterval? = {
            guard sum15 > 0, activeRate > 0, let rem = remainingUnits, rem.isFinite, rem >= 0 else { return nil }
            return (rem / activeRate) * 3600.0
        }()

        let status: BurnRateStatus = {
            if sum15 <= 0 { return .idle }
            if let pct = remainingPercent, pct < 15.0 { return .burn }
            if let tte, let reset = resetRemainingSeconds, reset > 0 {
                if tte <= 0.5 * reset { return .burn }
                if tte <= reset { return .watch }
                return .safe
            }
            return .safe
        }()

        let totalFresh24h = win24h.reduce(0) { $0 + $1.freshInput }
        let totalCacheRead24h = win24h.reduce(0) { $0 + $1.cacheRead }
        let totalCacheWrite24h = win24h.reduce(0) { $0 + $1.cacheWrite }
        let totalOut24h = win24h.reduce(0) { $0 + $1.billableOutput }
        let totalIn24h = totalFresh24h + totalCacheRead24h + totalCacheWrite24h
        let overallHitPct: Double? = totalIn24h > 0 ? (Double(totalCacheRead24h) / Double(totalIn24h)) * 100.0 : nil

        let namedEvents24h = win24h.filter { $0.project != "unknown" && !$0.project.isEmpty }
        let byProjCLI = Dictionary(grouping: namedEvents24h) { "\($0.project)\u{0}\($0.cli)" }
        let topProjects: [ProjectUsage] = byProjCLI.values.compactMap { list -> ProjectUsage? in
            guard let first = list.first else { return nil }
            let sum = list.reduce(0.0) { $0 + $1.weightedUnits }
            return ProjectUsage(project: first.project, cli: first.cli, weightedUnits: sum, requestCount: list.count)
        }
        .sorted { $0.weightedUnits != $1.weightedUnits ? $0.weightedUnits > $1.weightedUnits : $0.project < $1.project }
        .prefix(3)
        .map { $0 }

        // 7-day local-calendar daily buckets (oldest -> today).
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        var dailyBuckets: [DailyUsageBucket] = []
        for offset in stride(from: -6, through: 0, by: 1) {
            guard let dayStart = cal.date(byAdding: .day, value: offset, to: todayStart),
                  let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { continue }
            let lo = dayStart.timeIntervalSince1970
            let hi = dayEnd.timeIntervalSince1970
            let dayEvents = events.filter { $0.ts >= lo && $0.ts < hi }
            let sum = dayEvents.reduce(0.0) { $0 + $1.weightedUnits }
            let comps = cal.dateComponents([.month, .day], from: dayStart)
            let label = offset == 0 ? "今" : String(format: "%d/%d", comps.month ?? 0, comps.day ?? 0)
            dailyBuckets.append(DailyUsageBucket(
                dayLabel: label,
                weightedUnits: sum,
                requestCount: dayEvents.count,
                isToday: offset == 0
            ))
        }

        let spike = detectSpike(events: events, nowTs: nowTs, hardFloorUnits: hardSpikeFloorUnits)

        return BurnRateReport(
            activeRatePerHour: activeRate,
            rate15mPerHour: rate15,
            rate60mPerHour: rate60,
            estimatedTimeToEmpty: tte,
            status: status,
            cliShares: shares,
            cliDetails: details,
            totalRequests24h: win24h.count,
            totalFreshInput24h: totalFresh24h,
            totalCacheRead24h: totalCacheRead24h,
            totalCacheWrite24h: totalCacheWrite24h,
            totalOutput24h: totalOut24h,
            overallCacheHitPercent: overallHitPct,
            topProjects24h: topProjects,
            dailyTrend7d: dailyBuckets,
            spike: spike
        )
    }

    public static func detectSpike(
        events: [UsageEvent],
        nowTs: Double,
        hardFloorUnits: Double = 50_000
    ) -> SpikeAlert? {
        let winStart = nowTs - 300
        let current = events.filter { $0.ts > winStart && $0.ts <= nowTs }
        let currentTotal = current.reduce(0.0) { $0 + $1.weightedUnits }
        guard currentTotal >= hardFloorUnits else { return nil }

        // 7-day non-zero 5-minute bucket median (P50), excluding current bucket.
        let sevenDaysAgo = nowTs - 7 * 86_400
        var bucketSums: [Int: Double] = [:]
        for e in events where e.ts >= sevenDaysAgo && e.ts <= winStart {
            let bucket = Int(floor(e.ts / 300.0))
            bucketSums[bucket, default: 0] += e.weightedUnits
        }
        let nonZero = bucketSums.values.filter { $0 > 0 }.sorted()
        let p50: Double
        if nonZero.isEmpty {
            p50 = hardFloorUnits / 3.0
        } else {
            let mid = nonZero.count / 2
            p50 = nonZero.count % 2 == 1 ? nonZero[mid] : (nonZero[mid - 1] + nonZero[mid]) / 2.0
        }
        let threshold = max(3.0 * p50, hardFloorUnits)
        guard currentTotal >= threshold else { return nil }
        let multiplier = p50 > 0 ? currentTotal / p50 : 3.0

        // Identify top contributing session.
        let bySession = Dictionary(grouping: current, by: \.sessionID)
        let topSessionEntry = bySession.max { lhs, rhs in
            lhs.value.reduce(0.0) { $0 + $1.weightedUnits } < rhs.value.reduce(0.0) { $0 + $1.weightedUnits }
        }
        guard let topSessionID = topSessionEntry?.key,
              let topEvents = topSessionEntry?.value.sorted(by: { $0.ts < $1.ts }),
              let sample = topEvents.last else { return nil }

        // Priority 1: RETRY_LOOP (>= 8 calls in 3m, avg output < 400, non-decreasing context).
        let recent3m = topEvents.filter { $0.ts > nowTs - 180 }
        if recent3m.count >= 8 {
            let avgOut = Double(recent3m.reduce(0) { $0 + $1.billableOutput }) / Double(recent3m.count)
            let contexts = recent3m.map { $0.freshInput + $0.cacheRead }
            let monotonic = zip(contexts, contexts.dropFirst()).allSatisfy { $0 <= $1 }
            if avgOut < 400 && monotonic {
                return SpikeAlert(
                    windowStart: winStart,
                    windowEnd: nowTs,
                    multiplier: multiplier,
                    topCLI: sample.cli,
                    topProject: sample.project,
                    topSessionID: topSessionID,
                    reason: .retryLoop,
                    summary: "3 分钟内连续重试 \(recent3m.count) 次且输出极短，疑似卡在报错循环"
                )
            }
        }

        // Priority 2: CACHE_MISS (cache_write >= 40% of total input, and hit rate dropped >= 30% vs prior 30m).
        let curFresh = current.reduce(0) { $0 + $1.freshInput }
        let curRead = current.reduce(0) { $0 + $1.cacheRead }
        let curWrite = current.reduce(0) { $0 + $1.cacheWrite }
        let curInputTotal = curFresh + curRead + curWrite
        if curInputTotal > 0 {
            let writeRatio = Double(curWrite) / Double(curInputTotal)
            let curHitRate = Double(curRead) / Double(curInputTotal)
            let prior30m = events.filter { $0.sessionID == topSessionID && $0.ts > nowTs - 2100 && $0.ts <= winStart }
            let priorRead = prior30m.reduce(0) { $0 + $1.cacheRead }
            let priorTotal = prior30m.reduce(0) { $0 + $1.freshInput + $1.cacheRead + $1.cacheWrite }
            let priorHitRate = priorTotal > 0 ? Double(priorRead) / Double(priorTotal) : 1.0
            if writeRatio >= 0.40 && (priorHitRate - curHitRate) >= 0.30 {
                return SpikeAlert(
                    windowStart: winStart,
                    windowEnd: nowTs,
                    multiplier: multiplier,
                    topCLI: sample.cli,
                    topProject: sample.project,
                    topSessionID: topSessionID,
                    reason: .cacheMiss,
                    summary: "缓存写入占比达 \(Int((writeRatio * 100).rounded()))%，提示词缓存疑似失效重算"
                )
            }
        }

        // Priority 3: CONTEXT_BLOAT (>= 3 consecutive turns >= 120K and rising).
        if topEvents.count >= 3 {
            let tail = Array(topEvents.suffix(3))
            let ctx = tail.map { $0.freshInput + $0.cacheRead }
            if ctx.allSatisfy({ $0 >= 120_000 }) && ctx[0] <= ctx[1] && ctx[1] < ctx[2] {
                let k = ctx[2] / 1000
                return SpikeAlert(
                    windowStart: winStart,
                    windowEnd: nowTs,
                    multiplier: multiplier,
                    topCLI: sample.cli,
                    topProject: sample.project,
                    topSessionID: topSessionID,
                    reason: .contextBloat,
                    summary: "单会话上下文已达 \(k)K 且持续膨胀，建议 /compact 或新开会话"
                )
            }
        }

        // Priority 4: PARALLEL_BURST (>= 3 distinct active sessions in 5m).
        if bySession.count >= 3 {
            let ranked = bySession.values.sorted {
                $0.reduce(0.0) { $0 + $1.weightedUnits } > $1.reduce(0.0) { $0 + $1.weightedUnits }
            }
            let labels = ranked.prefix(2).compactMap { list -> String? in
                guard let first = list.first else { return nil }
                return "\(first.cli) @ \(first.project)"
            }.joined(separator: "、")
            return SpikeAlert(
                windowStart: winStart,
                windowEnd: nowTs,
                multiplier: multiplier,
                topCLI: sample.cli,
                topProject: sample.project,
                topSessionID: topSessionID,
                reason: .parallelBurst,
                summary: "\(bySession.count) 个会话并行消耗（主力：\(labels)）"
            )
        }

        return nil
    }
}
