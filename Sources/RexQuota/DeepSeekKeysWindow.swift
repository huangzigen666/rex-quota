import AppKit
import SwiftUI
import WebKit
import QuotaCore

@MainActor
final class DeepSeekKeysModel: ObservableObject {
    @Published var draft = DeepSeekKeyDraft()
    @Published var pageStatus = "尚未加载官网"
    let webView: WKWebView
    let browser: DeepSeekBrowserDelegate
    let isSynthetic: Bool
    private let save: (String) -> Bool
    private let external: () -> Bool

    init(localPage: String? = nil, save: @escaping (String) -> Bool, external: @escaping () -> Bool) {
        self.save = save; self.external = external; isSynthetic = localPage != nil
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        webView = WKWebView(frame: .zero, configuration: config)
        browser = DeepSeekBrowserDelegate(synthetic: localPage != nil)
        browser.status = { [weak self] message in self?.pageStatus = message }
        webView.navigationDelegate = browser; webView.uiDelegate = browser
        if let localPage { webView.loadHTMLString(localPage, baseURL: nil) }
        else { webView.load(URLRequest(url: ProviderLinks.deepSeekKeys)) }
    }
    func retry() {
        guard !isSynthetic else { return }
        webView.load(URLRequest(url: ProviderLinks.deepSeekKeys))
    }
    func openExternal() { if !external() { pageStatus = "无法打开外部浏览器；可手动访问官方密钥管理页" } }
    func confirmSave() { _ = draft.confirm(save: save) }
    func dispose() {
        draft.cancel(); webView.stopLoading()
        webView.navigationDelegate = nil; webView.uiDelegate = nil
        browser.status = nil
    }
}

@MainActor
final class DeepSeekBrowserDelegate: NSObject, WKNavigationDelegate, WKUIDelegate {
    var status: ((String) -> Void)?
    private let synthetic: Bool
    init(synthetic: Bool) { self.synthetic = synthetic }
    enum Action { case allow, cancel(String)
        var isCancel: Bool { if case .cancel = self { return true }; return false } }
    func decision(url: URL?, isDownload: Bool, isPopup: Bool) -> Action {
        if synthetic { return url?.absoluteString == "about:blank" ? .allow : .cancel("离线合成页禁止导航") }
        guard !isDownload, DeepSeekKeyPolicy.allows(url) else { return .cancel("已阻止非官方导航或下载；未自动打开外部应用") }
        if isPopup { return .cancel("官网请求打开新窗口，已阻止；请在当前页操作") }
        return .allow
    }
    typealias Response = DeepSeekKeyPolicy.PageResponse
    func decision(url: URL?, showable: Bool, contentType: String?, statusCode: Int?) -> Response {
        DeepSeekKeyPolicy.pageResponse(url: url, showable: showable, contentDisposition: contentType, statusCode: statusCode, synthetic: synthetic)
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        switch decision(url: navigationAction.request.url, isDownload: navigationAction.shouldPerformDownload, isPopup: navigationAction.targetFrame == nil) {
        case .allow: decisionHandler(.allow)
        case .cancel(let message): status?(message); decisionHandler(.cancel)
        }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        let http = navigationResponse.response as? HTTPURLResponse
        switch decision(url: navigationResponse.response.url, showable: navigationResponse.canShowMIMEType,
                        contentType: http?.value(forHTTPHeaderField: "Content-Disposition"), statusCode: http?.statusCode) {
        case .allow: decisionHandler(.allow)
        case .cancel(let message): status?(message); decisionHandler(.cancel)
        }
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { status?("正在加载官方页面；请自行登录") }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { status?(synthetic ? "离线合成页面，不连接官网" : "官网已加载；登录、验证码与创建需由你完成") }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { status?("页面加载失败；未自动创建或保存任何密钥") }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { status?("页面加载失败；请手动重试或选择外部官网") }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { status?("网页进程已停止；请手动重新加载") }
    /// Rule used for server-trust challenges; any non-official, non-built-in host is cancelled.
    static func serverTrustDecision(host: String, method: String) -> Response {
        if method == NSURLAuthenticationMethodServerTrust {
            return host.lowercased() == "platform.deepseek.com" ? .allow : .cancel("已阻止非官方站点的证书校验")
        }
        return .cancel("不在余量保存网页认证凭据")
    }
    @MainActor func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping @MainActor (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        switch Self.serverTrustDecision(host: challenge.protectionSpace.host, method: challenge.protectionSpace.authenticationMethod) {
        case .allow: completionHandler(.performDefaultHandling, nil)
        case .cancel(let message): status?(message); completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        status?("已阻止新网页窗口；未自动外跳"); return nil
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, preferences: WKWebpagePreferences, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        let policy: WKNavigationActionPolicy
        switch decision(url: navigationAction.request.url, isDownload: navigationAction.shouldPerformDownload, isPopup: navigationAction.targetFrame == nil) {
        case .allow: policy = .allow
        case .cancel(let message): status?(message); policy = .cancel
        }
        decisionHandler(policy, preferences)
    }
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) { completionHandler(nil) }
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) { decisionHandler(.deny) }
}

private struct DeepSeekWebContent: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct DeepSeekKeysView: View {
    @ObservedObject var model: DeepSeekKeysModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("DeepSeek · 官网密钥管理").font(.title2)
                    Text("https://platform.deepseek.com · 临时网页登录会话").font(.caption)
                }
                Spacer()
                Button("重新加载") { model.retry() }.disabled(model.isSynthetic)
                Button("外部官网") { model.openExternal() }.disabled(model.isSynthetic)
            }
            Text("由你在官网登录并创建密钥。余量不自动签发、不提取网页密钥、密码或 Cookie。关闭窗口结束会话；不复用 Safari 登录。")
                .font(.caption).fixedSize(horizontal: false, vertical: true)
            Text(model.pageStatus).font(.caption).accessibilityIdentifier("deepseek-page-status")
            DeepSeekWebContent(webView: model.webView).frame(minHeight: 220)
            Divider()
            Text("将新建或已有 API Key 手动粘贴到本机").font(.headline)
            SecureField("API Key（不会自动读取剪贴板）", text: $model.draft.input).textFieldStyle(.roundedBorder).accessibilityIdentifier("deepseek-key-input")
            HStack {
                Text(model.draft.message ?? "只存入本机钥匙串；格式检查不代表远端有效。保存后仅刷新 DeepSeek 余额。")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("清空") { model.draft.cancel() }
                Button("保存到钥匙串") { _ = model.draft.requestConfirmation() }.buttonStyle(.borderedProminent)
            }
            Text("官网网络使用 WebKit 系统网络，不保证使用余量的余额查询代理。若登录跳转或验证码不兼容，请自行选择外部官网；未验证的认证域不会自动放开。")
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(minWidth: 680, minHeight: 560)
        .alert("写入或替换本机 DeepSeek API Key？", isPresented: Binding(get: { model.draft.awaitingConfirmation }, set: { _ in })) {
            Button("取消", role: .cancel) { model.draft.cancel() }
            Button("确认保存") { model.confirmSave() }
        } message: {
            Text("不读取旧密钥确认是否存在。保存成功会停止显示旧余额；这不会在官网创建、撤销或验证密钥。")
        }
    }
}

@MainActor
final class DeepSeekKeysWindowController: NSObject, NSWindowDelegate {
    static let shared = DeepSeekKeysWindowController()
    private(set) var window: NSWindow?
    private(set) var model: DeepSeekKeysModel?
    func show(store: QuotaStore) {
        guard !ProcessInfo.processInfo.arguments.contains("--offline-agy") else { return }
        show(localPage: nil, save: { [weak store] key in
            guard let store else { return false }
            if case .success = store.saveDeepSeekKey(key) { return true }
            return false
        }, external: { NSWorkspace.shared.open(ProviderLinks.deepSeekKeys) })
    }
    func show(localPage: String?, save: @escaping (String) -> Bool, external: @escaping () -> Bool) {
        if let window { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); return }
        let model = DeepSeekKeysModel(localPage: localPage, save: save, external: external)
        let host = NSHostingController(rootView: DeepSeekKeysView(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "余量 · DeepSeek 官网密钥管理"
        window.minSize = NSSize(width: 700, height: 610)
        window.contentViewController = host; window.isReleasedWhenClosed = false; window.delegate = self
        self.model = model; self.window = window
        window.center(); NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        release()
    }
    /// Releases the page content and the ephemeral session; the next open starts fresh.
    func release() {
        model?.dispose(); window?.contentViewController = nil; window?.delegate = nil
        window = nil; model = nil
    }
}
