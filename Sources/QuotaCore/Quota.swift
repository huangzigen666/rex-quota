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
    public init(id: String, label: String, remainingPercent: Double? = nil, windowMinutes: Int? = nil, resetsAt: Double? = nil,
                disabled: Bool? = nil, rawPeriod: String? = nil, bucketID: String? = nil) {
        self.id = id; self.label = label; self.remainingPercent = remainingPercent
        self.windowMinutes = windowMinutes; self.resetsAt = resetsAt
        self.disabled = disabled; self.rawPeriod = rawPeriod; self.bucketID = bucketID
    }
    public func usableRemaining(at now: Date) -> Double? {
        guard disabled != true, let value = remainingPercent, value.isFinite, (0...100).contains(value) else { return nil }
        if let resetsAt, resetsAt <= now.timeIntervalSince1970 { return nil }
        return value
    }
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
    // A failed refresh must not make the previous observation look current.
    public var refreshIssue: String?
    public var agyModel: String?
    public var agyObservation: Bool?
    public var agyIssues: [String]?
    public var agySummary: String {
        let model = agyModel.map { "配置模型：\($0) · " } ?? ""
        return model + "未确认对应额度 · 权限未确认 · 账户未核验"
    }
    public init(id: String, name: String, status: String, source: String, observedAt: Double? = nil, note: String = "", windows: [QuotaWindow] = [], primaryWindowID: String? = nil, balance: String? = nil, currency: String? = nil) {
        self.id = id; self.name = name; self.status = status; self.source = source; self.observedAt = observedAt
        self.note = note; self.windows = windows; self.primaryWindowID = primaryWindowID
        self.balance = balance; self.currency = currency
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
        public init(value: Double, windowMinutes: Int?, label: String) {
            self.value = value; self.windowMinutes = windowMinutes; self.label = label
        }
    }
    /// One number for a provider whose buckets have no official exchange rate.
    ///
    /// AGY reports independently-scoped pools per group and per period. Nothing published
    /// relates them, so summing or averaging would invent a denominator. The weekly pool is
    /// the display basis: it is the slowest-refilling one people plan around, and a single
    /// period keeps the badge to one arc instead of layering a second gauge on the icon.
    /// A provider with no weekly pool falls back to its primary window, the same rule used for
    /// every other provider; it is never shown as unconnected while it still reports quota.
    public func headlineRemaining(at now: Date) -> Double? {
        agyWeekly(at: now)?.value ?? primary?.usableRemaining(at: now)
    }
    public func agyWeekly(at now: Date) -> Headline? {
        agyConstraint(at: now, matching: 10080)
    }
    public func agyHeadline(at now: Date) -> Headline? {
        agyConstraint(at: now, matching: nil)
    }
    /// `minutes == nil` keeps every period and returns the tighter one; a value keeps only that
    /// period's buckets, where the lowest usable bucket in the group is the binding one.
    private func agyConstraint(at now: Date, matching minutes: Int?) -> Headline? {
        guard id == "agy" else { return nil }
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
        if now.timeIntervalSince1970 - observedAt > 120 { return "STALE" }
        return status
    }
    public mutating func updateAntigravityModel(_ modelName: String?) {
        guard id == "agy" else { return }
        let trimmed = modelName?.trimmingCharacters(in: .whitespacesAndNewlines)
        agyModel = trimmed.flatMap { $0.isEmpty ? nil : $0 }
        primaryWindowID = nil
        note = agySummary
    }
}

public struct RefreshLedger: Sendable {
    public private(set) var providers: [ProviderSnapshot]
    public private(set) var failures: [String: Int] = [:]
    public private(set) var due: [String: Double] = [:]
    private var agyModel: String?
    public init(providers: [ProviderSnapshot] = QuotaSnapshot.disconnected.providers) {
        self.providers = providers.map { $0.id == "agy" ? QuotaSnapshot.disconnected.providers[2] : $0 }
    }
    public mutating func updateAntigravityModel(_ modelName: String?) {
        agyModel = modelName
        guard let index = providers.firstIndex(where: { $0.id == "agy" }) else { return }
        providers[index].updateAntigravityModel(modelName)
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
    public mutating func accept(_ value: ProviderSnapshot, at now: Date) {
        var incoming = value
        if incoming.id == "agy" {
            if let observed = incoming.observedAt, !observed.isFinite || observed <= 0 || now.timeIntervalSince1970 - observed > 120 {
                incoming = QuotaParsing.unavailable("agy", status: "ERROR", note: "额度观察已过期，未采用旧额度", source: incoming.source)
            }
            incoming.updateAntigravityModel(agyModel)
        }
        guard let index = providers.firstIndex(where: { $0.id == incoming.id }) else { return }
        let valid = (incoming.status == "LIVE" || incoming.status == "SNAPSHOT") && incoming.observedAt != nil
            && incoming.observedAt! <= now.timeIntervalSince1970 + 5 && (!incoming.windows.isEmpty || incoming.balance != nil || (incoming.id == "agy" && incoming.agyObservation == true))
        if valid {
            // Re-reading an older relay must never roll back a newer observation.
            if let oldTime = providers[index].observedAt, let newTime = incoming.observedAt, newTime < oldTime { return }
            providers[index] = incoming; failures[incoming.id] = 0
            var delay: Double = incoming.id == "deepseek" ? 120 : 60
            let reset = incoming.id == "agy"
                ? incoming.windows.filter { $0.disabled != true }.compactMap(\.resetsAt).filter { $0 > now.timeIntervalSince1970 }.min()
                : incoming.primary?.resetsAt
            if let reset, reset > now.timeIntervalSince1970 {
                delay = min(delay, max(5, reset - now.timeIntervalSince1970 + 1))
            }
            due[incoming.id] = now.timeIntervalSince1970 + delay
        } else {
            let count = min(6, (failures[incoming.id] ?? 0) + 1); failures[incoming.id] = count
            // Auth/input gaps don't disappear by hammering the server.
            let delay = ["NEEDS_AUTH", "BLOCKED_INPUT", "UNSUPPORTED", "BLOCKED_PERMISSION"].contains(incoming.status)
                ? 600.0 : min(600, 60 * pow(2, Double(count - 1)))
            due[incoming.id] = now.timeIntervalSince1970 + delay
            if incoming.id == "agy" {
                // No account identity: failure must not refill values from a previous observation.
                providers[index] = incoming
            } else if providers[index].observedAt != nil, providers[index].status == "LIVE" || providers[index].status == "SNAPSHOT" {
                providers[index].refreshIssue = incoming.note.isEmpty ? "本次读取失败" : incoming.note
            } else { providers[index] = incoming }
        }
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
