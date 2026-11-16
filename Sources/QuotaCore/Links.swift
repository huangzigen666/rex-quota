import Foundation

/// Official destinations opened only through explicit user actions.
public enum ProviderLinks {
    /// DeepSeek Platform "Top Up" page. The official FAQ links exactly this URL
    /// ("在线充值：…在「充值」页面使用支付宝/微信进行在线充值").
    public static let deepSeekKeys = DeepSeekKeyPolicy.managementURL
    public static let deepSeekTopUp = URL(string: "https://platform.deepseek.com/top_up")!

    /// Only providers with a verified official top-up page get a button; never guess.
    public static func topUpURL(for providerID: String) -> URL? {
        providerID == "deepseek" ? deepSeekTopUp : nil
    }
}
