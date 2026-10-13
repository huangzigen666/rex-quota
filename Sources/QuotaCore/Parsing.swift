import Foundation
import CoreFoundation

public enum QuotaFailure: Error, Sendable, Equatable {
    case invalidResponse, needsAuth, timeout, unavailable, rateLimited, network, cancelled
    public var note: String {
        switch self {
        case .invalidResponse: "返回格式未通过校验，未采用本次数据"
        case .needsAuth: "现有登录凭据不可用，请在原客户端检查登录"
        case .timeout: "本次读取超时，将自动重试"
        case .unavailable: "未找到可用的本机客户端"
        case .rateLimited: "服务端要求稍后重试"
        case .network: "暂时无法连接额度服务"
        case .cancelled: "读取已取消"
        }
    }
}

public enum QuotaParsing {
    public static let names = ["claude": "Claude", "codex": "Codex", "agy": "Antigravity", "grok": "Grok Bot", "deepseek": "DeepSeek"]
    public static func unavailable(_ id: String, status: String, note: String, source: String = "") -> ProviderSnapshot {
        ProviderSnapshot(id: id, name: names[id] ?? id, status: status, source: source, note: note)
    }
    public static func object(_ data: Data) throws -> [String: Any] {
        guard data.count <= 2 * 1024 * 1024, let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw QuotaFailure.invalidResponse }
        return result
    }
    private static func number(_ value: Any?) throws -> Double {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { throw QuotaFailure.invalidResponse }
        return number.doubleValue
    }
    private static func percent(_ value: Any?) throws -> Double {
        let value = try number(value)
        guard (0...100).contains(value) else { throw QuotaFailure.invalidResponse }; return value
    }
    private static func epoch(_ value: Any?) throws -> Double? {
        guard let value, !(value is NSNull) else { return nil }
        let result: Double
        if let text = value as? String {
            let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let date = formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
            guard let date else { throw QuotaFailure.invalidResponse }; result = date.timeIntervalSince1970
        } else { result = try number(value) }
        guard result.isFinite, result > 0 else { throw QuotaFailure.invalidResponse }; return result
    }
    private static func duration(_ value: Any?) throws -> Int? {
        guard let value, !(value is NSNull) else { return nil }
        let result = try number(value)
        guard result > 0, result <= 525600, result.rounded() == result else { throw QuotaFailure.invalidResponse }; return Int(result)
    }
    private static func label(_ minutes: Int?) -> String {
        minutes == 300 ? "5 小时" : minutes == 10080 ? "本周" : minutes.map { "\($0) 分钟窗口" } ?? "模型额度"
    }
    public static func codex(_ data: Data, at now: Date = Date()) throws -> ProviderSnapshot {
        let result = try object(data)
        let single = result["rateLimits"] as? [String: Any]
        let buckets = result["rateLimitsByLimitId"] as? [String: Any] ?? single.map { [($0["limitId"] as? String ?? "codex"): $0] } ?? [:]
        var windows: [QuotaWindow] = []
        for key in buckets.keys.sorted() {
            guard let bucket = buckets[key] as? [String: Any] else { throw QuotaFailure.invalidResponse }
            for part in ["primary", "secondary"] {
                guard let raw = bucket[part], !(raw is NSNull) else { continue }
                guard let window = raw as? [String: Any] else { throw QuotaFailure.invalidResponse }
                let minutes = try duration(window["windowDurationMins"])
                windows.append(QuotaWindow(id: "\(key):\(part)", label: label(minutes), remainingPercent: 100 - (try percent(window["usedPercent"])), windowMinutes: minutes, resetsAt: try epoch(window["resetsAt"])))
            }
        }
        guard !windows.isEmpty else { return unavailable("codex", status: "UNSUPPORTED", note: "服务端未提供额度窗口", source: "Codex App Server") }
        return ProviderSnapshot(id: "codex", name: "Codex", status: "LIVE", source: "account/rateLimits/read", observedAt: now.timeIntervalSince1970,
            note: "ChatGPT · " + String((single?["planType"] as? String ?? "账户额度").prefix(32)), windows: windows)
    }
    public static func claude(_ data: Data, at now: Date = Date(), relay: Bool = false) throws -> ProviderSnapshot {
        let object = try object(data); let result = object["rate_limits"] as? [String: Any] ?? object
        var windows: [QuotaWindow] = []
        for key in ["five_hour", "seven_day", "seven_day_sonnet", "seven_day_opus"] {
            guard let window = result[key] as? [String: Any], let value = window["used_percentage"] ?? window["utilization"], !(value is NSNull) else { continue }
            let minutes = key == "five_hour" ? 300 : 10080
            let name = key.hasSuffix("sonnet") ? "Sonnet · 本周" : key.hasSuffix("opus") ? "Opus · 本周" : label(minutes)
            windows.append(QuotaWindow(id: key, label: name, remainingPercent: 100 - (try percent(value)), windowMinutes: minutes, resetsAt: try epoch(window["resets_at"])))
        }
        guard !windows.isEmpty else { return unavailable("claude", status: "UNSUPPORTED", note: "当前来源未提供订阅额度", source: "Claude usage") }
        return ProviderSnapshot(id: "claude", name: "Claude", status: relay ? "SNAPSHOT" : "LIVE", source: relay ? "Claude Code 状态栏" : "Claude OAuth usage（兼容接口）", observedAt: now.timeIntervalSince1970, note: "订阅 · 模型额度", windows: windows)
    }
    public static func agyRelay(_ data: Data, at now: Date) throws -> ProviderSnapshot {
        let object = try object(data)
        guard let quota = object["quota"] as? [String: Any] else { throw QuotaFailure.invalidResponse }
        var windows: [QuotaWindow] = []
        for key in quota.keys.sorted() {
            guard let window = quota[key] as? [String: Any], let raw = window["remaining_fraction"], !(raw is NSNull) else { continue }
            let fraction = try number(raw); guard (0...1).contains(fraction) else { throw QuotaFailure.invalidResponse }
            let minutes = try duration(window["window_duration_minutes"]) ?? (key.contains("weekly") ? 10080 : nil)
            windows.append(QuotaWindow(id: key, label: label(minutes), remainingPercent: fraction * 100, windowMinutes: minutes, resetsAt: try epoch(window["reset_time"])))
        }
        guard !windows.isEmpty else { throw QuotaFailure.invalidResponse }
        return ProviderSnapshot(id: "agy", name: "Antigravity", status: "SNAPSHOT", source: "Antigravity 状态栏", observedAt: now.timeIntervalSince1970, note: "模型额度", windows: windows)
    }
    public static func agyCommand(_ data: Data, at now: Date = Date()) throws -> ProviderSnapshot {
        let result = try object(data)
        guard result["status"] as? String == "SUCCESS", (try number(result["num_turns"])) == 0,
            let command = result["command"] as? [String: Any], command["name"] as? String == "usage",
            let payload = command["data"] as? [String: Any], let groups = payload["groups"] as? [[String: Any]] else { throw QuotaFailure.invalidResponse }
        var windows: [QuotaWindow] = []
        for group in groups {
            guard let name = group["name"] as? String, let buckets = group["buckets"] as? [[String: Any]] else { throw QuotaFailure.invalidResponse }
            for bucket in buckets {
                // A disabled five-hour bucket is not available quota, even if it contains a number.
                if bucket["disabled"] as? Bool == true { continue }
                guard let id = bucket["id"] as? String, let period = bucket["window"] as? String else { throw QuotaFailure.invalidResponse }
                let fraction = try number(bucket["remaining_fraction"])
                guard (0...1).contains(fraction), !windows.contains(where: { $0.id == id }) else { throw QuotaFailure.invalidResponse }
                let minutes = period == "5h" ? 300 : period == "weekly" ? 10080 : nil
                windows.append(QuotaWindow(id: id, label: String(name.prefix(40)) + " · " + label(minutes), remainingPercent: fraction * 100, windowMinutes: minutes, resetsAt: try epoch(bucket["reset_time"])))
            }
        }
        guard !windows.isEmpty else { throw QuotaFailure.invalidResponse }
        return ProviderSnapshot(id: "agy", name: "Antigravity", status: "LIVE", source: "Antigravity CLI /usage · 只读命令", observedAt: now.timeIntervalSince1970, note: "模型分组共享额度 · 5h 与每周同时约束", windows: windows)
    }
    public static func deepseek(_ data: Data, at now: Date = Date()) throws -> ProviderSnapshot {
        let result = try object(data)
        guard let balances = result["balance_infos"] as? [[String: Any]], let item = balances.first(where: { $0["currency"] as? String == "CNY" }) ?? balances.first,
            let currency = item["currency"] as? String, ["CNY", "USD"].contains(currency), let balance = item["total_balance"] as? String,
            balance.range(of: #"^\d+(\.\d+)?$"#, options: .regularExpression) != nil, balance.count <= 30 else { throw QuotaFailure.invalidResponse }
        return ProviderSnapshot(id: "deepseek", name: "DeepSeek", status: "LIVE", source: "GET /user/balance", observedAt: now.timeIntervalSince1970,
            note: result["is_available"] as? Bool == false ? "官方 API · 余额不足" : "官方 API · 可用余额", balance: balance, currency: currency)
    }
}
