import Foundation

/// Official destinations opened only through explicit user actions.
public enum ProviderLinks {
    /// DeepSeek Platform "Top Up" page. The official FAQ links exactly this URL
    /// ("在线充值：…在「充值」页面使用支付宝/微信进行在线充值").
    public static let deepSeekTopUp = URL(string: "https://platform.deepseek.com/top_up")!

    private static func makePoolURL(path: String, queryItems: [URLQueryItem]) -> URL {
        var comps = URLComponents()
        if let customHost = ProcessInfo.processInfo.environment["WENYUAN_POOL_HOST"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !customHost.isEmpty {
            comps.scheme = customHost == "127.0.0.1" || customHost == "localhost" ? "http" : "https"
            comps.host = customHost
            if let portStr = ProcessInfo.processInfo.environment["WENYUAN_POOL_PORT"],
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

    public static var wenyuanPoolTopUp: URL {
        makePoolURL(
            path: "/pricing",
            queryItems: [
                URLQueryItem(name: "utm_source", value: "rex-quota"),
                URLQueryItem(name: "trigger", value: "top_up"),
            ]
        )
    }

    public static func wenyuanPoolFailover(from providerID: String) -> URL {
        makePoolURL(
            path: "/pricing",
            queryItems: [
                URLQueryItem(name: "utm_source", value: "rex-quota"),
                URLQueryItem(name: "trigger", value: "low_quota_\(providerID)"),
            ]
        )
    }

    /// Only providers with a verified official top-up page get a button; never guess.
    public static func topUpURL(for providerID: String) -> URL? {
        switch providerID {
        case "deepseek": return deepSeekTopUp
        case "wenyuan_pool": return wenyuanPoolTopUp
        default: return nil
        }
    }
}
