import Foundation

public struct QuotaWindow: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var label: String
    public var remainingPercent: Double?
    public var windowMinutes: Int?
    public var resetsAt: Double?
    public var disabled: Bool?
    public var rawPeriod: String?
    public var bucketID: String?
    public var groupName: String?
    public init(id: String, label: String, remainingPercent: Double? = nil, windowMinutes: Int? = nil, resetsAt: Double? = nil,
                disabled: Bool? = nil, rawPeriod: String? = nil, bucketID: String? = nil, groupName: String? = nil) {
        self.id = id; self.label = label; self.remainingPercent = remainingPercent
        self.windowMinutes = windowMinutes; self.resetsAt = resetsAt
        self.disabled = disabled; self.rawPeriod = rawPeriod; self.bucketID = bucketID
        self.groupName = groupName
    }
    var resolvedAgyGroupName: String {
        let base: String
        if let groupName, !groupName.isEmpty { base = groupName }
        else if let range = label.range(of: " · ") { base = String(label[..<range.lowerBound]) }
        else { base = label }
        if base == "状态栏额度", let bucketID, !bucketID.isEmpty { return bucketID }
        return base
    }
    public func usableRemaining(at now: Date) -> Double? {
        guard disabled != true, let value = remainingPercent, value.isFinite, (0...100).contains(value) else { return nil }
        if let resetsAt, resetsAt <= now.timeIntervalSince1970 { return nil }
        return value
    }
}

public struct DeepSeekKeyRevision: Sendable {
    public private(set) var value: UInt64 = 0
    public init() {}
    public mutating func didSave() { value &+= 1 }
    public func accepts(_ revision: UInt64) -> Bool { revision == value }
}

public enum AntigravityAccountControl {
    public static func preferredAccountURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment["CLHUB_AGY_PREFERRED_FILE"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let home = environment["HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(".claude-agy/preferred_account")
    }

    public static func preferredAccount(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let url = preferredAccountURL(environment: environment)
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func setPreferredAccount(_ id: String, environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        let url = preferredAccountURL(environment: environment)
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data((id + "\n").utf8).write(to: url, options: .atomic)
        AntigravitySharedState.updateSnapshotPreferred(id, environment: environment)
    }
}

public struct AgyAccountMeta: Codable, Sendable, Equatable {
    public var note: String
    public var disabled: Bool
    public init(note: String = "", disabled: Bool = false) {
        self.note = note; self.disabled = disabled
    }
}

public struct AgyRotationSummary: Codable, Sendable, Equatable {
    public var mode: String
    public var thresholdPct: Int
    public var suggestedTarget: String?
    public var suggestedReason: String?
    public var lastSwapText: String?
    public init(mode: String = "confirm", thresholdPct: Int = 15, suggestedTarget: String? = nil,
                suggestedReason: String? = nil, lastSwapText: String? = nil) {
        self.mode = mode; self.thresholdPct = thresholdPct
        self.suggestedTarget = suggestedTarget; self.suggestedReason = suggestedReason
        self.lastSwapText = lastSwapText
    }
}

/// Interop with claude-provider-hub (`clhub`) shared AGY state under `~/.claude-agy/`.
/// Strictly reads/writes non-secret JSON snapshots, rules, metadata, and audit trails (mode 0600).
public enum AntigravitySharedState {
    private static func stateDir(environment: [String: String]) -> URL {
        if let stateFile = environment["CLHUB_AGY_STATE_FILE"], !stateFile.isEmpty {
            return URL(fileURLWithPath: stateFile).deletingLastPathComponent()
        }
        let home = environment["HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(".claude-agy", isDirectory: true)
    }

    public static func snapshotURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment["CLHUB_AGY_SNAPSHOT_FILE"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return stateDir(environment: environment).appendingPathComponent("usage-snapshot.json")
    }

    public static func metaURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment["CLHUB_AGY_META_FILE"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return stateDir(environment: environment).appendingPathComponent("agy_accounts_meta.json")
    }

    public static func rulesURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment["CLHUB_AGY_ROTATION_RULES_FILE"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return stateDir(environment: environment).appendingPathComponent("rotation-rules.json")
    }

    public static func auditURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment["CLHUB_AGY_ROTATION_AUDIT_FILE"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return stateDir(environment: environment).appendingPathComponent("rotation-audit.json")
    }

    public static func readAccountMeta(environment: [String: String] = ProcessInfo.processInfo.environment) -> [String: AgyAccountMeta] {
        guard let data = try? Data(contentsOf: metaURL(environment: environment)),
              let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawAccounts = doc["accounts"] as? [String: Any] else { return [:] }
        var out: [String: AgyAccountMeta] = [:]
        for (aid, raw) in rawAccounts {
            guard let entry = raw as? [String: Any] else { continue }
            let note = (entry["note"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let disabled = (entry["disabled"] as? Bool) ?? false
            out[aid] = AgyAccountMeta(note: note, disabled: disabled)
        }
        return out
    }

    public static func writeUnifiedSnapshot(
        accounts: [AgyAccountSnapshot],
        preferred: String,
        now: Date = Date(),
        ttlSecs: Int = 300,
        source: String = "rex-quota",
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        let url = snapshotURL(environment: environment)
        let dir = url.deletingLastPathComponent()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        let existingAccounts: [String: [String: Any]] = {
            guard let existingData = try? Data(contentsOf: url),
                  let existingDoc = try? JSONSerialization.jsonObject(with: existingData) as? [String: Any],
                  let map = existingDoc["accounts"] as? [String: [String: Any]] else { return [:] }
            return map
        }()

        var accMap: [String: Any] = [:]
        for acct in accounts {
            var buckets: [String: Any] = [:]
            for w in acct.windows {
                guard let bid = w.bucketID, !bid.isEmpty else { continue }
                var b: [String: Any] = [
                    "id": bid,
                    "group": w.groupName ?? "",
                    "window": w.rawPeriod ?? "",
                    "remaining_fraction": (w.remainingPercent ?? 0) / 100.0,
                    "disabled": w.disabled ?? false,
                    "description": ""
                ]
                if let reset = w.resetsAt {
                    b["reset_time"] = iso.string(from: Date(timeIntervalSince1970: reset))
                    b["reset_epoch"] = reset
                }
                buckets[bid] = b
            }
            // Do not overwrite previously cached buckets with an empty snapshot on a transient read failure.
            if buckets.isEmpty && acct.status == "ERROR",
               var preserved = existingAccounts[acct.id],
               let prevBuckets = preserved["buckets"] as? [String: Any], !prevBuckets.isEmpty {
                preserved["preferred"] = acct.id == preferred
                preserved["disabled"] = acct.disabled ?? false
                preserved["note"] = acct.labelNote ?? ""
                preserved["cooldowns"] = acct.coolingModels ?? [:]
                accMap[acct.id] = preserved
                continue
            }
            func bucketPct(_ key: String) -> Int? {
                guard let w = acct.windows.first(where: { $0.bucketID == key }),
                      w.disabled != true, let pct = w.remainingPercent, pct.isFinite else { return nil }
                return max(0, min(100, Int(pct.rounded())))
            }
            let status: String
            if acct.status == "LIVE" || !buckets.isEmpty { status = "ok" }
            else if acct.status == "NEEDS_AUTH" { status = "error" }
            else { status = "unavailable" }

            var summaryParts: [String] = []
            for (k, lbl) in [("gemini-5h", "gem5h"), ("gemini-weekly", "gemWk"), ("3p-5h", "3p5h"), ("3p-weekly", "3pWk")] {
                if let w = acct.windows.first(where: { $0.bucketID == k }) {
                    if w.disabled == true { summaryParts.append("\(lbl)=disabled") }
                    else if let p = bucketPct(k) { summaryParts.append("\(lbl)=\(p)%") }
                }
            }
            var entry: [String: Any] = [
                "id": acct.id,
                "preferred": acct.id == preferred,
                "disabled": acct.disabled ?? false,
                "note": acct.labelNote ?? "",
                "status": status,
                "fetched_at": Int((acct.observedAt ?? now.timeIntervalSince1970)),
                "ttl_secs": ttlSecs,
                "buckets": buckets,
                "cooldowns": acct.coolingModels ?? [:]
            ]
            if !summaryParts.isEmpty { entry["summary"] = summaryParts.joined(separator: " ") }
            if let p = bucketPct("gemini-5h") { entry["gemini_5h_pct"] = p }
            if let p = bucketPct("gemini-weekly") { entry["gemini_weekly_pct"] = p }
            if let p = bucketPct("3p-5h") { entry["3p_5h_pct"] = p }
            if let p = bucketPct("3p-weekly") { entry["3p_weekly_pct"] = p }
            accMap[acct.id] = entry
        }

        let doc: [String: Any] = [
            "schema_version": 1,
            "written_at": Int(now.timeIntervalSince1970),
            "ttl_secs": ttlSecs,
            "source": source,
            "preferred": preferred,
            "accounts": accMap
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys]) else { return }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {}
    }

    public static func updateSnapshotPreferred(_ preferred: String, environment: [String: String] = ProcessInfo.processInfo.environment) {
        let url = snapshotURL(environment: environment)
        guard let data = try? Data(contentsOf: url),
              var doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        doc["preferred"] = preferred
        if var accounts = doc["accounts"] as? [String: Any] {
            for (aid, raw) in accounts {
                if var entry = raw as? [String: Any] {
                    entry["preferred"] = (aid == preferred)
                    accounts[aid] = entry
                }
            }
            doc["accounts"] = accounts
        }
        if let updated = try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys]) {
            try? updated.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    public static func readRotationSummary(
        accounts: [AgyAccountSnapshot],
        activeID: String,
        now: Date = Date(),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AgyRotationSummary? {
        guard let rulesData = try? Data(contentsOf: rulesURL(environment: environment)),
              let rulesDoc = try? JSONSerialization.jsonObject(with: rulesData) as? [String: Any],
              let rawRules = rulesDoc["rules"] as? [[String: Any]] else { return nil }
        guard let rule = rawRules.first(where: { ($0["enabled"] as? Bool) ?? true }) else { return nil }

        let mode = (rule["mode"] as? String) ?? "confirm"
        let group = (rule["group"] as? String) ?? "gemini"
        let window = (rule["window"] as? String) ?? "any"
        let trigLTE = (rule["trigger_remaining_lte"] as? Int) ?? 15
        let targetGTE = (rule["target_remaining_gte"] as? Int) ?? 25
        let guards = rule["guards"] as? [String: Any]
        let minMargin = (guards?["min_margin_pct"] as? Int) ?? 10

        func minPct(_ acct: AgyAccountSnapshot) -> Int? {
            let groups = group == "any" ? ["gemini", "3p"] : [group]
            let windows = window == "any" ? ["5h", "weekly"] : [window]
            var vals: [Int] = []
            for g in groups {
                for w in windows {
                    let bid = "\(g)-\(w)"
                    if let row = acct.windows.first(where: { $0.bucketID == bid }),
                       let pct = row.usableRemaining(at: now) {
                        vals.append(max(0, min(100, Int(pct.rounded()))))
                    }
                }
            }
            return vals.min()
        }

        func groupCooling(_ acct: AgyAccountSnapshot) -> Bool {
            let nowEpoch = now.timeIntervalSince1970
            for (mid, resetAt) in acct.coolingModels ?? [:] where resetAt > nowEpoch {
                let low = mid.lowercased()
                let is3p = low.hasPrefix("claude-") || low.hasPrefix("gpt-")
                if group == "any" || (group == "3p" && is3p) || (group == "gemini" && !is3p) { return true }
            }
            return false
        }

        var suggestedTarget: String?
        var suggestedReason: String?
        if let active = accounts.first(where: { $0.id == activeID }) {
            let activeRem = minPct(active)
            let activeCool = groupCooling(active)
            let triggered = activeCool || (activeRem.map { $0 <= trigLTE } ?? false)
            if triggered {
                let candidates = accounts.compactMap { cand -> (Int, String)? in
                    guard cand.id != activeID, cand.disabled != true, cand.status == "LIVE", !groupCooling(cand),
                          let crem = minPct(cand), crem >= targetGTE else { return nil }
                    if !activeCool, let arem = activeRem, (crem - arem) < minMargin { return nil }
                    return (crem, cand.id)
                }.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }
                if let best = candidates.first {
                    suggestedTarget = best.1
                    if activeCool {
                        suggestedReason = "\(activeID) 冷却中，建议切到 \(best.1)（剩余 \(best.0)%）"
                    } else {
                        suggestedReason = "\(activeID) 剩余 \(activeRem ?? 0)% ≤ \(trigLTE)%，建议切到 \(best.1)（\(best.0)%）"
                    }
                }
            }
        }

        var lastSwapText: String?
        if let auditData = try? Data(contentsOf: auditURL(environment: environment)),
           let auditDoc = try? JSONSerialization.jsonObject(with: auditData) as? [String: Any],
           let entries = auditDoc["entries"] as? [[String: Any]],
           let lastSwap = entries.last(where: { ($0["outcome"] as? String) == "swapped" }),
           let fromAcc = lastSwap["from_account"] as? String,
           let toAcc = lastSwap["to_account"] as? String {
            if let ts = lastSwap["timestamp"] as? Double {
                let dt = Date(timeIntervalSince1970: ts).formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute())
                lastSwapText = "最近切换：\(fromAcc) → \(toAcc)（\(dt)）"
            } else {
                lastSwapText = "最近切换：\(fromAcc) → \(toAcc)"
            }
        }

        return AgyRotationSummary(
            mode: mode,
            thresholdPct: trigLTE,
            suggestedTarget: suggestedTarget,
            suggestedReason: suggestedReason,
            lastSwapText: lastSwapText
        )
    }
}

public struct AgyAccountSnapshot: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var status: String
    public var source: String
    public var observedAt: Double?
    public var note: String
    public var windows: [QuotaWindow]
    public var agyModel: String?
    public var agyIssues: [String]?
    public var cooldownUntil: Double?
    public var isActive: Bool
    /// Model id -> cooldown end recorded by the bridge. A cooldown is per model, never
    /// for the whole account: the bridge only skips this account for those models.
    public var coolingModels: [String: Double]?
    public var labelNote: String?
    public var disabled: Bool?
    public init(id: String, status: String, source: String, observedAt: Double? = nil, note: String = "",
                windows: [QuotaWindow] = [], agyModel: String? = nil, agyIssues: [String]? = nil,
                cooldownUntil: Double? = nil, isActive: Bool = false, coolingModels: [String: Double]? = nil,
                labelNote: String? = nil, disabled: Bool? = nil) {
        self.id = id; self.status = status; self.source = source; self.observedAt = observedAt
        self.note = note; self.windows = windows; self.agyModel = agyModel; self.agyIssues = agyIssues
        self.cooldownUntil = cooldownUntil; self.isActive = isActive; self.coolingModels = coolingModels
        self.labelNote = labelNote; self.disabled = disabled
    }
}

public enum AgyAccountRouting {
    /// The bridge tries the preferred account first for every model and only falls through
    /// for a model that account has in cooldown. The account shown must follow the same rule.
    public static func activeAccount(ordered ids: [String]) -> String { ids.first ?? "default" }

    public static func note(active: String, ordered ids: [String], cooling: [String: [String: Double]], at now: Double) -> String {
        let own = (cooling[active] ?? [:]).filter { $0.value > now }
        guard !own.isEmpty else { return "当前使用 \(active) · 共 \(ids.count) 个账号，某个模型冷却时该模型自动改用其他账号" }
        let names = own.keys.sorted()
        let shown = names.prefix(3).joined(separator: "、") + (names.count > 3 ? " 等 \(names.count) 个模型" : "")
        let wait = format(own.values.min()! - now)
        let backup = ids.first { id in id != active && names.contains { ((cooling[id] ?? [:])[$0] ?? 0) <= now } }
        let route = backup.map { "这些模型的请求会改用 \($0)" } ?? "其他账号也在冷却"
        return "当前使用 \(active) · \(shown) 冷却中（最早约 \(wait) 后恢复），\(route)"
    }

    public static func format(_ seconds: Double) -> String {
        let sec = max(1, Int(seconds.rounded(.up)))
        if sec >= 3600 { return "\(sec / 3600)h\((sec % 3600) / 60)m" }
        if sec >= 60 { return "\(sec / 60)m" }
        return "\(sec)s"
    }
}

public enum ProviderMeterKind: String, Codable, Sendable, Equatable {
    case quota
    case budget
    case activity
}

public struct ProviderSnapshot: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var status: String
    public var source: String
    public var observedAt: Double?
    public var note: String
    public var windows: [QuotaWindow]
    // A multi-bucket source (for example Codex model-specific pools) must name the
    // account's main pool. Nil keeps the legacy duration-based choice for old caches.
    public var primaryWindowID: String?
    public var balance: String?
    public var currency: String?
    public var meterKind: ProviderMeterKind?
    public var budgetLimitUSD: Double?
    public var budgetSpent24hUSD: Double?
    public var requests24h: Int?
    public var breakerOpen: Bool?
    // A failed refresh must not make the previous observation look current.
    public var refreshIssue: String?
    public var agyModel: String?
    public var agyObservation: Bool?
    public var agyIssues: [String]?
    public var agyAccounts: [AgyAccountSnapshot]?
    public var agyActiveAccount: String?
    public var agyFailoverNote: String?
    public var agyRotation: AgyRotationSummary?
    public var inferredAgyGroup: String?
    var inferredAgyUntil: Double?
    public var agySummary: String {
        let model = agyModel.map { "配置模型：\($0) · " } ?? ""
        return model + "未确认对应额度 · 权限未确认 · 账户未核验"
    }
    public init(id: String, name: String, status: String, source: String, observedAt: Double? = nil, note: String = "", windows: [QuotaWindow] = [], primaryWindowID: String? = nil, balance: String? = nil, currency: String? = nil, meterKind: ProviderMeterKind? = nil, budgetLimitUSD: Double? = nil, budgetSpent24hUSD: Double? = nil, requests24h: Int? = nil, breakerOpen: Bool? = nil) {
        self.id = id; self.name = name; self.status = status; self.source = source; self.observedAt = observedAt
        self.note = note; self.windows = windows; self.primaryWindowID = primaryWindowID
        self.balance = balance; self.currency = currency
        self.meterKind = meterKind; self.budgetLimitUSD = budgetLimitUSD
        self.budgetSpent24hUSD = budgetSpent24hUSD; self.requests24h = requests24h; self.breakerOpen = breakerOpen
    }
    public var primary: QuotaWindow? {
        // Current AGY sources do not establish exact model bindings or complete constraints.
        if id == "agy" { return nil }
        if let primaryWindowID, let match = windows.first(where: { $0.id == primaryWindowID }) { return match }
        return windows.first(where: { $0.windowMinutes == 300 }) ?? windows.first
    }
    // An independent bucket (for example Gemini 4 Argon's separate weekly quota)
    // must be able to raise a low-quota signal even when the primary 5h pool is healthy.
    public func lowWindows(at now: Date, threshold: Double = LowQuota.threshold) -> [QuotaWindow] {
        // Quota presence is not evidence of access, applicability or shared-resource identity.
        guard id != "agy" else { return [] }
        return windows.filter { window in
            guard let value = window.usableRemaining(at: now) else { return false }
            return value < threshold
        }
    }
    public func hasLowQuota(at now: Date, threshold: Double = LowQuota.threshold) -> Bool {
        !lowWindows(at: now, threshold: threshold).isEmpty
    }
    public struct Headline: Sendable, Equatable {
        public var value: Double
        /// Period whose constraint produced the value (for example 300 or 10080).
        public var windowMinutes: Int?
        public var label: String
        public enum Basis: Sendable { case overview, configured, observedChange }
        public var matchedGroup: String?
        public var basis: Basis
        public init(value: Double, windowMinutes: Int?, label: String, matchedGroup: String? = nil, basis: Basis = .overview) {
            self.value = value; self.windowMinutes = windowMinutes; self.label = label; self.matchedGroup = matchedGroup; self.basis = basis
        }
        public func agyExplanation(configuredModel: String?) -> String {
            switch basis {
            case .observedChange:
                return "配置组为 0%，观察到「\(matchedGroup ?? "")」同周期额度下降，暂显示该组\(label)额度；会话模型未确认"
            case .configured:
                return "按配置模型（\(configuredModel ?? "")）匹配「\(matchedGroup ?? "")」的\(label)额度；会话模型未确认"
            case .overview:
                return "额度概览：按\(label)取可用分组的最低一档；有非零分组时跳过已归零分组"
            }
        }
    }
    /// One number for a provider whose buckets have no official exchange rate.
    ///
    /// When AGY has a configured model (or an inferred active group after the configured
    /// group hit 0% and another group began consuming), the headline tracks that group's
    /// weekly pool (or its tightest usable pool if it has no weekly bucket) so exhausting one
    /// model group does not pin the main rail to 0% after switching models. Without a matched
    /// model, AGY shows the lowest non-zero weekly group (returning 0% only if all groups
    /// are exhausted). Non-AGY providers keep their primary window.
    public func headlineRemaining(at now: Date) -> Double? {
        agyDisplayHeadline(at: now)?.value ?? primary?.usableRemaining(at: now)
    }
    public func agyDisplayHeadline(at now: Date) -> Headline? {
        guard id == "agy" else { return nil }
        if let model = agyModel, let matched = Self.agyMatchedGroup(in: windows, for: model),
           var headline = Self.agyGroupHeadline(in: matched.windows, groupName: matched.name, at: now, weeklyOnly: false) {
            if headline.value == 0, let inferred = inferredAgyGroup, let until = inferredAgyUntil, now.timeIntervalSince1970 < until,
               var alternative = Self.agyGroupHeadline(in: windows.filter { $0.resolvedAgyGroupName == inferred }, groupName: inferred, at: now, weeklyOnly: false),
               alternative.value > 0 {
                alternative.basis = .observedChange
                return alternative
            }
            headline.basis = .configured
            return headline
        }
        return agyWeekly(at: now)
    }
    public func agyWeekly(at now: Date) -> Headline? {
        guard id == "agy" else { return nil }
        let groups = Self.agyGroupedWindows(in: windows)
        let weeklyPerGroup = groups.compactMap { Self.agyGroupHeadline(in: $0.windows, groupName: nil, at: now, weeklyOnly: true) }
        if let positive = weeklyPerGroup.filter({ $0.value > 0 }).min(by: { $0.value < $1.value }) {
            return positive
        }
        return weeklyPerGroup.min(by: { $0.value < $1.value })
    }
    public func agyHeadline(at now: Date) -> Headline? {
        guard id == "agy" else { return nil }
        return Self.agyConstraint(in: windows, at: now, matching: nil)
    }
    /// The Claude/GPT group's weekly row. It is a separate pool from Gemini, so it is
    /// shown on its own and never folded into the Gemini headline.
    public static func agyThirdPartyWeekly(in windows: [QuotaWindow]) -> QuotaWindow? {
        windows.first { window in
            guard window.windowMinutes == 10080, window.disabled != true else { return false }
            let tokens = Set(agyTokens(window.resolvedAgyGroupName))
            return !tokens.isDisjoint(with: thirdPartyGroupTokens) && !tokens.contains("gemini")
        }
    }
    public var agyThirdPartyWeekly: QuotaWindow? { id == "agy" ? Self.agyThirdPartyWeekly(in: windows) : nil }
    private static let agyFillerTokens: Set<String> = [
        "model", "models", "high", "medium", "low", "minimal", "fast",
        "thinking", "preview", "latest", "and", "the", "for", "with",
        "wtu", "weekly", "5h", "hour"
    ]
    private static let thirdPartyModelTokens: Set<String> = [
        "claude", "sonnet", "opus", "haiku", "anthropic", "gpt", "openai", "o1", "o3", "o4", "codex", "3p"
    ]
    private static let thirdPartyGroupTokens: Set<String> = [
        "claude", "gpt", "3p", "openai", "anthropic"
    ]
    private static func agyTokens(_ text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { !$0.isEmpty && !agyFillerTokens.contains($0) }
    }
    private static func agyGroupedWindows(in windows: [QuotaWindow]) -> [(name: String, windows: [QuotaWindow])] {
        var order: [String] = []
        var grouped: [String: [QuotaWindow]] = [:]
        for window in windows {
            let key = window.resolvedAgyGroupName
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(window)
        }
        return order.map { ($0, grouped[$0] ?? []) }
    }
    static func agyMatchedGroup(in windows: [QuotaWindow], for modelName: String) -> (name: String, windows: [QuotaWindow])? {
        let modelTokens = Set(agyTokens(modelName))
        guard !modelTokens.isEmpty else { return nil }
        let isThirdPartyModel = !modelTokens.isDisjoint(with: thirdPartyModelTokens)
        var best: (score: Int, group: (name: String, windows: [QuotaWindow]))?
        var tied = false
        for group in agyGroupedWindows(in: windows) {
            let nameTokens = Set(agyTokens(group.name))
            let bucketTokens = Set(group.windows.flatMap { agyTokens($0.bucketID ?? "") })
            let allGroupTokens = nameTokens.union(bucketTokens)
            let isThirdPartyGroup = !allGroupTokens.isDisjoint(with: thirdPartyGroupTokens) && nameTokens.isDisjoint(with: ["gemini"])
            let score: Int
            if isThirdPartyModel {
                guard !allGroupTokens.isDisjoint(with: thirdPartyGroupTokens) else { continue }
                score = 100 + modelTokens.intersection(allGroupTokens).count
            } else {
                guard !isThirdPartyGroup else { continue }
                let unmatchedWords = nameTokens.subtracting(modelTokens).filter { !$0.allSatisfy(\.isNumber) }
                guard unmatchedWords.isEmpty else { continue }
                let overlap = modelTokens.intersection(allGroupTokens)
                guard !overlap.isEmpty else { continue }
                score = overlap.count * 10 + modelTokens.intersection(nameTokens).count
            }
            if best == nil || score > best!.score {
                best = (score, group); tied = false
            } else if score == best?.score { tied = true }
        }
        guard !tied, let group = best?.group, agyGroupIsUnambiguous(group.windows) else { return nil }
        return group
    }
    static func agyGroupIsUnambiguous(_ rows: [QuotaWindow]) -> Bool {
        let positionalGroups = Set(rows.compactMap { row -> Substring? in
            guard row.id.hasPrefix("agy:"), let end = row.id.lastIndex(of: ":") else { return nil }
            return row.id[..<end]
        })
        let ids = rows.compactMap(\.bucketID)
        return positionalGroups.count <= 1 && Set(ids).count == ids.count
    }
    static func agyGroupHeadline(in groupWindows: [QuotaWindow], groupName: String?, at now: Date, weeklyOnly: Bool) -> Headline? {
        if var weekly = agyConstraint(in: groupWindows, at: now, matching: 10080) {
            weekly.matchedGroup = groupName
            return weekly
        }
        guard !weeklyOnly, var fallback = agyConstraint(in: groupWindows, at: now, matching: nil) else { return nil }
        fallback.matchedGroup = groupName
        return fallback
    }
    /// `minutes == nil` keeps every period and returns the tighter one; a value keeps only that
    /// period's buckets, where the lowest usable bucket in the group is the binding one.
    private static func agyConstraint(in windows: [QuotaWindow], at now: Date, matching minutes: Int?) -> Headline? {
        var perPeriod: [Int: Headline] = [:]
        var unknown: Headline?
        for window in windows where window.disabled != true {
            guard let value = window.usableRemaining(at: now) else { continue }
            if let windowMinutes = window.windowMinutes {
                if let minutes, windowMinutes != minutes { continue }
                if let existing = perPeriod[windowMinutes], existing.value <= value { continue }
                perPeriod[windowMinutes] = Headline(value: value, windowMinutes: windowMinutes, label: QuotaFormatting.periodLabel(windowMinutes))
            } else if minutes == nil, unknown == nil || value < (unknown?.value ?? .infinity) {
                unknown = Headline(value: value, windowMinutes: nil, label: "周期未提供")
            }
        }
        var candidates = Array(perPeriod.values)
        if let unknown { candidates.append(unknown) }
        return candidates.min { left, right in
            if left.value != right.value { return left.value < right.value }
            // Equal values: the shorter period refills first, so it is the tighter one.
            return (left.windowMinutes ?? .max) < (right.windowMinutes ?? .max)
        }
    }
    public func freshness(at now: Date) -> String {
        guard status == "LIVE" || status == "SNAPSHOT", let observedAt else { return status }
        if id == "agy", windows.contains(where: { $0.disabled != true && ($0.resetsAt.map { $0 <= now.timeIntervalSince1970 } ?? false) }) { return "RESET_PENDING" }
        if let window = primary, let reset = window.resetsAt, reset <= now.timeIntervalSince1970 { return "RESET_PENDING" }
        if refreshIssue != nil { return "STALE" }
        if observedAt > now.timeIntervalSince1970 + 5 { return "STALE" }
        // Age alone is not a failure: the scheduler re-reads every 60-120 seconds, and a
        // failed read sets refreshIssue above. Demoting a value that is merely due for its
        // next read made the rail flash a stale state between ordinary refreshes.
        return status
    }
    public mutating func updateAntigravityModel(_ modelName: String?) {
        guard id == "agy" else { return }
        let trimmed = modelName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.flatMap { $0.isEmpty ? nil : $0 }
        if normalized != agyModel { inferredAgyGroup = nil; inferredAgyUntil = nil }
        agyModel = normalized
        primaryWindowID = nil
        note = agySummary
    }
}

public struct RefreshLedger: Sendable {
    public private(set) var providers: [ProviderSnapshot]
    public private(set) var failures: [String: Int] = [:]
    public private(set) var due: [String: Double] = [:]
    private var agyModel: String?
    private var agyObservationModel: String?
    public init(providers: [ProviderSnapshot] = QuotaSnapshot.disconnected.providers) {
        self.providers = providers.map { $0.id == "agy" ? QuotaSnapshot.disconnected.providers[2] : $0 }
    }
    public mutating func updateAntigravityModel(_ modelName: String?) {
        let trimmed = modelName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.flatMap { $0.isEmpty ? nil : $0 }
        if normalized != agyModel { agyObservationModel = nil }
        agyModel = normalized
        guard let index = providers.firstIndex(where: { $0.id == "agy" }) else { return }
        providers[index].updateAntigravityModel(normalized)
    }
    public mutating func invalidateDeepSeek(at now: Date) {
        guard let index = providers.firstIndex(where: { $0.id == "deepseek" }) else { return }
        providers[index] = QuotaParsing.unavailable("deepseek", status: "NOT_CONNECTED", note: "密钥已更换，等待本次余额读取")
        failures["deepseek"] = 0
        due["deepseek"] = now.timeIntervalSince1970
    }
    public mutating func markDue(_ id: String, at now: Date) {
        due[id] = now.timeIntervalSince1970
    }
    /// A manual switch must show the chosen account at once from the rows already read,
    /// instead of keeping the previous account until the next slow CLI read lands.
    @discardableResult public mutating func preferAgyAccount(_ accountID: String, at now: Date) -> Bool {
        guard let index = providers.firstIndex(where: { $0.id == "agy" }),
              var accounts = providers[index].agyAccounts,
              let picked = accounts.firstIndex(where: { $0.id == accountID }) else { return false }
        let order = [accountID] + accounts.map(\.id).filter { $0 != accountID }
        for i in accounts.indices { accounts[i].isActive = accounts[i].id == accountID }
        let chosen = accounts[picked]
        var next = providers[index]
        next.status = chosen.status; next.source = chosen.source; next.observedAt = chosen.observedAt
        next.windows = chosen.windows; next.agyIssues = chosen.agyIssues
        next.inferredAgyGroup = nil; next.inferredAgyUntil = nil
        next.agyAccounts = accounts
        next.agyActiveAccount = accountID
        let cooling = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.coolingModels ?? [:]) })
        next.agyFailoverNote = AgyAccountRouting.note(active: accountID, ordered: order, cooling: cooling, at: now.timeIntervalSince1970)
        next.agyRotation = AntigravitySharedState.readRotationSummary(accounts: accounts, activeID: accountID, now: now)
        next.updateAntigravityModel(agyModel)
        providers[index] = next
        agyObservationModel = nil
        due["agy"] = now.timeIntervalSince1970
        return true
    }
    @discardableResult public mutating func accept(_ value: ProviderSnapshot, at now: Date) -> Bool {
        var incoming = value
        if incoming.id == "agy" {
            if let observed = incoming.observedAt, !observed.isFinite || observed <= 0 || now.timeIntervalSince1970 - observed > 120 {
                incoming = QuotaParsing.unavailable("agy", status: "ERROR", note: "额度观察已过期，未采用旧额度", source: incoming.source)
            }
            incoming.updateAntigravityModel(agyModel)
        }
        guard let index = providers.firstIndex(where: { $0.id == incoming.id }) else { return false }
        let valid = (incoming.status == "LIVE" || incoming.status == "SNAPSHOT") && incoming.observedAt != nil
            && incoming.observedAt! <= now.timeIntervalSince1970 + 5 && (!incoming.windows.isEmpty || incoming.balance != nil || (incoming.id == "agy" && incoming.agyObservation == true))
        if valid {
            let previous = providers[index]
            if let oldTime = previous.observedAt, let newTime = incoming.observedAt,
               newTime <= oldTime { return false }
            if incoming.id == "agy" {
                incoming.inferredAgyGroup = nil
                incoming.inferredAgyUntil = nil
                // A late response can supply display rows but not seed a comparison
                // under a configuration it did not observe.
                let contextMatches = value.agyModel == agyModel
                if contextMatches, agyObservationModel == agyModel,
                   let evidence = Self.detectAgyChange(previous: previous, current: incoming, at: now) {
                    incoming.inferredAgyGroup = evidence.group
                    incoming.inferredAgyUntil = evidence.until
                }
                agyObservationModel = contextMatches ? agyModel : nil
            }
            providers[index] = incoming; failures[incoming.id] = 0
            var delay: Double = 60
            let reset = incoming.id == "agy"
                ? incoming.windows.filter { $0.disabled != true }.compactMap(\.resetsAt).filter { $0 > now.timeIntervalSince1970 }.min()
                : incoming.primary?.resetsAt
            if let reset, reset > now.timeIntervalSince1970 {
                delay = min(delay, max(5, reset - now.timeIntervalSince1970 + 1))
            }
            due[incoming.id] = now.timeIntervalSince1970 + delay
            return true
        } else {
            let count = min(6, (failures[incoming.id] ?? 0) + 1); failures[incoming.id] = count
            // Auth/input gaps don't disappear by hammering the server.
            let isAuthOrConfigGap = ["NEEDS_AUTH", "BLOCKED_INPUT", "UNSUPPORTED", "BLOCKED_PERMISSION"].contains(incoming.status)
            let maxBackoff: Double = incoming.id == "agy" ? 120.0 : 600.0
            let delay = isAuthOrConfigGap ? 600.0 : min(maxBackoff, 60 * pow(2, Double(count - 1)))
            due[incoming.id] = now.timeIntervalSince1970 + delay
            if incoming.id == "agy" {
                let prev = providers[index]
                let sameKnownAccount = (prev.agyActiveAccount == nil && incoming.agyActiveAccount == nil)
                    || (prev.agyActiveAccount.map { !$0.isEmpty && $0 == incoming.agyActiveAccount } ?? false)
                let recentValid = (prev.status == "LIVE" || prev.status == "SNAPSHOT")
                    && !prev.windows.isEmpty
                    && prev.observedAt.map { now.timeIntervalSince1970 - $0 <= 1800 } ?? false
                if incoming.status == "ERROR", sameKnownAccount, recentValid {
                    providers[index].refreshIssue = value.note.isEmpty ? "本次读取失败" : value.note
                } else {
                    // Account switch, auth failure, or long outage: never keep old values.
                    providers[index] = incoming
                }
            } else if incoming.status != "NEEDS_AUTH", providers[index].observedAt != nil, providers[index].status == "LIVE" || providers[index].status == "SNAPSHOT" {
                providers[index].refreshIssue = incoming.note.isEmpty ? "本次读取失败" : incoming.note
            } else { providers[index] = incoming }
            return false
        }
    }
    private static func detectAgyChange(previous: ProviderSnapshot, current: ProviderSnapshot, at now: Date) -> (group: String, until: Double)? {
        let time = now.timeIntervalSince1970
        guard previous.status == current.status, !current.source.isEmpty, previous.source == current.source,
              previous.refreshIssue == nil, current.refreshIssue == nil,
              previous.agyIssues?.isEmpty != false, current.agyIssues?.isEmpty != false,
              let before = previous.observedAt, let after = current.observedAt,
              before > 0, before >= time - 120, before < after, after <= time,
              let model = current.agyModel, previous.agyModel == model,
              let configured = ProviderSnapshot.agyMatchedGroup(in: current.windows, for: model),
              ProviderSnapshot.agyGroupHeadline(in: configured.windows, groupName: configured.name, at: now, weeklyOnly: false)?.value == 0 else { return nil }
        let oldGroups = Dictionary(grouping: previous.windows, by: \.resolvedAgyGroupName)
        let groups = Dictionary(grouping: current.windows, by: \.resolvedAgyGroupName)
        var candidate: (group: String, until: Double)?
        var sawDrop = false
        for (name, rows) in groups where name != configured.name {
            guard let old = oldGroups[name], ProviderSnapshot.agyGroupIsUnambiguous(rows), ProviderSnapshot.agyGroupIsUnambiguous(old),
                  let headline = ProviderSnapshot.agyGroupHeadline(in: rows, groupName: name, at: now, weeklyOnly: false),
                  let period = headline.windowMinutes else { continue }
            let currentRows = rows.filter { $0.windowMinutes == period && $0.disabled != true }
            let oldRows = old.filter { $0.windowMinutes == period && $0.disabled != true }
            guard currentRows.count == oldRows.count else { continue }
            var resetLimit = after + 120
            var fell = false
            var comparable = true
            for row in currentRows {
                guard let id = row.bucketID, !id.isEmpty, let reset = row.resetsAt, reset.isFinite, reset > time,
                      let prior = oldRows.first(where: { $0.bucketID == id }), prior.resetsAt == reset,
                      let a = prior.usableRemaining(at: now), let b = row.usableRemaining(at: now), b <= a else {
                    comparable = false; break
                }
                resetLimit = min(resetLimit, reset)
                fell = fell || a - b > 0.0001
            }
            if comparable && fell {
                guard !sawDrop else { return nil }
                sawDrop = true
                if headline.value > 0 { candidate = (name, resetLimit) }
            }
        }
        return candidate
    }
    public func ready(at now: Date) -> [String] {
        providers.filter { (due[$0.id] ?? 0) <= now.timeIntervalSince1970 }.map(\.id)
    }
}

public struct QuotaSnapshot: Codable, Sendable {
    public var generatedAt: Double
    public var providers: [ProviderSnapshot]
    public init(generatedAt: Double = Date().timeIntervalSince1970, providers: [ProviderSnapshot]) {
        self.generatedAt = generatedAt; self.providers = providers
    }
    public static var disconnected: QuotaSnapshot {
        QuotaSnapshot(providers: [("claude", "Claude"), ("codex", "ChatGPT"), ("agy", "Antigravity"), ("grok", "Grok Bot"), ("deepseek", "DeepSeek")].map {
            ProviderSnapshot(id: $0.0, name: $0.1, status: "NOT_CONNECTED", source: "", note: "等待首次额度读取")
        })
    }
    public static func demo(at now: Date) -> QuotaSnapshot {
        let timestamp = now.timeIntervalSince1970
        return QuotaSnapshot(generatedAt: timestamp, providers: [
            ProviderSnapshot(id: "claude", name: "Claude", status: "DEMO", source: "演示数据", observedAt: timestamp - 12,
                note: "Pro · 所有模型", windows: [QuotaWindow(id: "5h", label: "5 小时", remainingPercent: 68, windowMinutes: 300, resetsAt: timestamp + 8040), QuotaWindow(id: "week", label: "本周", remainingPercent: 46, windowMinutes: 10080, resetsAt: timestamp + 213840)]),
            ProviderSnapshot(id: "codex", name: "ChatGPT", status: "DEMO", source: "演示数据", observedAt: timestamp - 8,
                note: "Codex 额度 · 演示", windows: [QuotaWindow(id: "5h", label: "5 小时", remainingPercent: 42, windowMinutes: 300, resetsAt: timestamp + 2880), QuotaWindow(id: "week", label: "本周", remainingPercent: 72, windowMinutes: 10080, resetsAt: timestamp + 387000)]),
            ProviderSnapshot(id: "agy", name: "Antigravity", status: "DEMO", source: "演示数据", observedAt: timestamp - 24,
                note: "模型分组额度 · 组内共享，组间独立", windows: [
                    QuotaWindow(id: "gemini-5h", label: "Gemini Models · 5 小时", remainingPercent: 81, windowMinutes: 300, resetsAt: timestamp + 11940),
                    QuotaWindow(id: "gemini-weekly", label: "Gemini Models · 本周", remainingPercent: 63, windowMinutes: 10080, resetsAt: timestamp + 453000),
                    QuotaWindow(id: "gemini-argon-weekly", label: "Gemini 4 Argon · 本周", remainingPercent: 37, windowMinutes: 10080, resetsAt: timestamp + 377000)
                ]),
            ProviderSnapshot(id: "grok", name: "Grok Bot", status: "DEMO", source: "演示数据", observedAt: timestamp - 30,
                note: "账户 · 周额度", windows: [QuotaWindow(id: "week", label: "本周", remainingPercent: 57, windowMinutes: 10080, resetsAt: timestamp + 203000)]),
            ProviderSnapshot(id: "deepseek", name: "DeepSeek", status: "DEMO", source: "演示数据", observedAt: timestamp - 16,
                note: "官方 API · 可用余额", balance: "26.80", currency: "CNY")
        ])
    }
}
