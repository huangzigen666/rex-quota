import Foundation

public enum DeepSeekKeyPolicy {
    public static let managementURL = URL(string: "https://platform.deepseek.com/api_keys")!
    public static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", url.host?.lowercased() == "platform.deepseek.com",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        // Percent-encoded delimiters can be decoded into host (`%2f`) or split userinfo (`%2f@`);
        // require the serialized string to be a literal official origin.
        let text = url.absoluteString.lowercased()
        guard text == "https://platform.deepseek.com" || text.hasPrefix("https://platform.deepseek.com/") ||
              text.hasPrefix("https://platform.deepseek.com:443/") ||
              text.hasPrefix("https://platform.deepseek.com?") || text.hasPrefix("https://platform.deepseek.com#") else { return false }
        return true
    }
    /// Page responses for the embedded window. Kept in QuotaCore so the route rules and the
    /// offline acceptance run the same code.
    public enum PageResponse: Equatable, Sendable { case allow, cancel(String) }
    public static func pageResponse(url: URL?, showable: Bool, contentDisposition: String?, statusCode: Int?, synthetic: Bool) -> PageResponse {
        let official = synthetic ? url?.absoluteString == "about:blank" : allows(url)
        guard showable, official, contentDisposition?.lowercased().contains("attachment") != true else {
            return .cancel("已阻止下载或非官方页面响应")
        }
        if let statusCode, statusCode >= 400 {
            return .cancel(statusCode == 429 ? "官网暂时限制访问（429）；请稍后手动重试，不自动绕过" : "官网返回错误；登录和创建尚未验证")
        }
        return .allow
    }
    public static func normalizedKey(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (10...4096).contains(value.count), !value.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }
        return value
    }
}

public struct DeepSeekKeyDraft {
    public var input = "" { didSet { awaitingConfirmation = false; confirmedInput = nil } }
    public private(set) var awaitingConfirmation = false
    public private(set) var message: String?
    private var confirmedInput: String?
    public init() {}
    public mutating func requestConfirmation() -> Bool {
        guard let key = DeepSeekKeyPolicy.normalizedKey(input) else {
            message = "请输入有效格式的 API Key；格式检查不验证官方权限"
            return false
        }
        confirmedInput = key
        awaitingConfirmation = true
        message = nil
        return true
    }
    public mutating func cancel() {
        input = ""; confirmedInput = nil; awaitingConfirmation = false; message = nil
    }
    public mutating func confirm(save: (String) -> Bool) -> Bool {
        guard awaitingConfirmation, let key = confirmedInput, key == DeepSeekKeyPolicy.normalizedKey(input) else { return false }
        awaitingConfirmation = false; confirmedInput = nil
        guard save(key) else { message = "本机钥匙串保存失败；未替换连接，请手动重试"; return false }
        input = ""; message = "已保存到本机钥匙串；余额读取结果另行确认"
        return true
    }
}

public struct DeepSeekKeyRevision: Sendable {
    public private(set) var value: UInt64 = 0
    public private(set) var pending = false
    public init() {}
    public mutating func didSave() { value &+= 1; pending = true }
    public mutating func requestRefresh() { pending = true }
    public mutating func didStart(accepting value: UInt64) { guard accepts(value) else { return }; pending = false }
    public func accepts(_ revision: UInt64) -> Bool { revision == value }
    public mutating func takePending() -> Bool {
        guard pending else { return false }
        pending = false
        return true
    }
}
