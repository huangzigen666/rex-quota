import Foundation

/// Single distribution switch so future Mac App Store builds can disable external billing UI cleanly.
public enum AppDistribution {
    public static let supportsExternalBilling: Bool = true
}

/// Three-state low-quota failover presentation for WenQuPool so the UI never nags funded users
/// or makes unverified claims about one-click activation.
public enum WenQuFailoverState: Equatable, Sendable {
    case unconfigured
    case healthy(balanceText: String)
    case lowBalance

    public static func evaluate(providers: [ProviderSnapshot], lowThresholdCNY: Double = 5.0) -> WenQuFailoverState {
        guard let pool = providers.first(where: { ProviderLinks.isWenQuPool($0.id) }) else {
            return .unconfigured
        }
        if let raw = pool.balance?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            let cleaned = raw.replacingOccurrences(of: ",", with: "")
            let prefix = pool.currency == "CNY" ? "¥" : pool.currency == "USD" ? "$" : ""
            if let value = Double(cleaned) {
                return value > lowThresholdCNY ? .healthy(balanceText: "\(prefix)\(raw)") : .lowBalance
            }
            return .healthy(balanceText: "\(prefix)\(raw)")
        }
        if pool.status == "LIVE" {
            return .lowBalance
        }
        return .unconfigured
    }
}

/// Official destinations opened only through explicit user actions.
public enum ProviderLinks {
    /// DeepSeek Platform "Top Up" page. The official FAQ links exactly this URL
    /// ("在线充值：…在「充值」页面使用支付宝/微信进行在线充值").
    public static let deepSeekTopUp = URL(string: "https://platform.deepseek.com/top_up")!

    /// Canonical ID is `wenqu_pool`; `wenyuan_pool` is retained as a silent legacy alias.
    public static func isWenQuPool(_ providerID: String) -> Bool {
        providerID == "wenqu_pool" || providerID == "wenyuan_pool"
    }

    private static func makePoolURL(path: String, queryItems: [URLQueryItem]) -> URL {
        let env = ProcessInfo.processInfo.environment
        var comps = URLComponents()
        let customHost = (env["WENQU_POOL_HOST"] ?? env["WENYUAN_POOL_HOST"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let customHost, !customHost.isEmpty {
            comps.scheme = customHost == "127.0.0.1" || customHost == "localhost" ? "http" : "https"
            comps.host = customHost
            if let portStr = env["WENQU_POOL_PORT"] ?? env["WENYUAN_POOL_PORT"],
               let port = Int(portStr) {
                comps.port = port
            }
        } else {
            comps.scheme = "https"
            comps.host = "pool.huanghao.ink"
        }
        comps.path = path
        comps.queryItems = queryItems
        return comps.url!
    }

    public static var wenquPoolTopUp: URL {
        makePoolURL(
            path: "/pricing",
            queryItems: [
                URLQueryItem(name: "utm_source", value: "rex-quota"),
                URLQueryItem(name: "trigger", value: "top_up"),
                URLQueryItem(name: "callback", value: "topup-done"),
            ]
        )
    }

    public static var wenquPoolRedeem: URL {
        makePoolURL(
            path: "/redeem",
            queryItems: [
                URLQueryItem(name: "utm_source", value: "rex-quota"),
                URLQueryItem(name: "trigger", value: "redeem"),
                URLQueryItem(name: "callback", value: "topup-done"),
            ]
        )
    }

    public static func wenquPoolDocs(from providerID: String) -> URL {
        makePoolURL(
            path: "/docs",
            queryItems: [
                URLQueryItem(name: "utm_source", value: "rex-quota"),
                URLQueryItem(name: "trigger", value: "low_quota_\(providerID)"),
            ]
        )
    }

    public static func wenquPoolFailover(from providerID: String) -> URL {
        makePoolURL(
            path: "/pricing",
            queryItems: [
                URLQueryItem(name: "utm_source", value: "rex-quota"),
                URLQueryItem(name: "trigger", value: "low_quota_\(providerID)"),
                URLQueryItem(name: "callback", value: "topup-done"),
            ]
        )
    }

    // Legacy compatibility aliases
    public static var wenyuanPoolTopUp: URL { wenquPoolTopUp }
    public static func wenyuanPoolFailover(from providerID: String) -> URL { wenquPoolFailover(from: providerID) }

    /// Only providers with a verified official top-up page get a button; never guess.
    public static func topUpURL(for providerID: String) -> URL? {
        if providerID == "deepseek" { return deepSeekTopUp }
        if isWenQuPool(providerID) { return wenquPoolTopUp }
        return nil
    }

    public static func redeemURL(for providerID: String) -> URL? {
        isWenQuPool(providerID) ? wenquPoolRedeem : nil
    }
}
