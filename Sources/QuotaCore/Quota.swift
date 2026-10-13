import Foundation

public struct QuotaWindow: Codable, Identifiable, Sendable, Equatable {
    public var id: String
    public var label: String
    public var remainingPercent: Double?
    public var windowMinutes: Int?
    public var resetsAt: Double?
    public init(id: String, label: String, remainingPercent: Double? = nil, windowMinutes: Int? = nil, resetsAt: Double? = nil) {
        self.id = id; self.label = label; self.remainingPercent = remainingPercent
        self.windowMinutes = windowMinutes; self.resetsAt = resetsAt
    }
    public func usableRemaining(at now: Date) -> Double? {
        guard let value = remainingPercent, value.isFinite, (0...100).contains(value) else { return nil }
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
    public var balance: String?
    public var currency: String?
    public init(id: String, name: String, status: String, source: String, observedAt: Double? = nil, note: String = "", windows: [QuotaWindow] = [], balance: String? = nil, currency: String? = nil) {
        self.id = id; self.name = name; self.status = status; self.source = source; self.observedAt = observedAt
        self.note = note; self.windows = windows; self.balance = balance; self.currency = currency
    }
    public var primary: QuotaWindow? { windows.first(where: { $0.windowMinutes == 300 }) ?? windows.first }
    public func freshness(at now: Date) -> String {
        guard status == "LIVE" || status == "SNAPSHOT", let observedAt else { return status }
        if let window = primary, let reset = window.resetsAt, reset <= now.timeIntervalSince1970 { return "RESET_PENDING" }
        if now.timeIntervalSince1970 - observedAt > 120 { return "STALE" }
        return status
    }
}

public struct QuotaSnapshot: Codable, Sendable {
    public var generatedAt: Double
    public var providers: [ProviderSnapshot]
    public init(generatedAt: Double = Date().timeIntervalSince1970, providers: [ProviderSnapshot]) {
        self.generatedAt = generatedAt; self.providers = providers
    }
    public static var disconnected: QuotaSnapshot {
        QuotaSnapshot(providers: [("claude", "Claude"), ("codex", "Codex"), ("agy", "agy"), ("grok", "Grok Bot"), ("deepseek", "DeepSeek")].map {
            ProviderSnapshot(id: $0.0, name: $0.1, status: "NOT_CONNECTED", source: "", note: "等待首次额度读取")
        })
    }
    public static func demo(at now: Date) -> QuotaSnapshot {
        let timestamp = now.timeIntervalSince1970
        return QuotaSnapshot(generatedAt: timestamp, providers: [
            ProviderSnapshot(id: "claude", name: "Claude", status: "DEMO", source: "演示数据", observedAt: timestamp - 12,
                note: "Pro · 所有模型", windows: [QuotaWindow(id: "5h", label: "5 小时", remainingPercent: 68, windowMinutes: 300, resetsAt: timestamp + 8040), QuotaWindow(id: "week", label: "本周", remainingPercent: 46, windowMinutes: 10080, resetsAt: timestamp + 213840)]),
            ProviderSnapshot(id: "codex", name: "Codex", status: "DEMO", source: "演示数据", observedAt: timestamp - 8,
                note: "ChatGPT · Codex", windows: [QuotaWindow(id: "5h", label: "5 小时", remainingPercent: 42, windowMinutes: 300, resetsAt: timestamp + 2880), QuotaWindow(id: "week", label: "本周", remainingPercent: 72, windowMinutes: 10080, resetsAt: timestamp + 387000)]),
            ProviderSnapshot(id: "agy", name: "agy", status: "DEMO", source: "演示数据", observedAt: timestamp - 24,
                note: "Gemini · 模型额度", windows: [QuotaWindow(id: "gemini", label: "5 小时", remainingPercent: 81, windowMinutes: 300, resetsAt: timestamp + 11940), QuotaWindow(id: "week", label: "本周", remainingPercent: 63, windowMinutes: 10080, resetsAt: timestamp + 453000)]),
            ProviderSnapshot(id: "grok", name: "Grok Bot", status: "DEMO", source: "演示数据", observedAt: timestamp - 30,
                note: "账户 · 周额度", windows: [QuotaWindow(id: "week", label: "本周", remainingPercent: 57, windowMinutes: 10080, resetsAt: timestamp + 203000)]),
            ProviderSnapshot(id: "deepseek", name: "DeepSeek", status: "DEMO", source: "演示数据", observedAt: timestamp - 16,
                note: "官方 API · 可用余额", balance: "26.80", currency: "CNY")
        ])
    }
}
