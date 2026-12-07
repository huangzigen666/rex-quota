import AppKit
import Combine
import CryptoKit
import Foundation
import QuotaCore
import Security

@MainActor
final class UpdateController: ObservableObject {
    static let shared = UpdateController()
    static let defaultFeed = URL(string: "https://www.huanghao.ink/downloads/ai-quota-monitor/latest.json")!
    static let downloadPage = URL(string: "https://www.huanghao.ink/tools/quota/")!

    enum Phase: Equatable {
        case idle, checking, upToDate, available, downloading, ready, installing, failed
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var detail = ""
    @Published private(set) var available: UpdateManifest?
    @Published private(set) var pending: PendingUpdate?
    @Published private(set) var installRequested = false

    private weak var store: QuotaStore?
    private var stateDirectory: URL?
    private var scheduler: Task<Void, Never>?
    private var checkInFlight = false

    private var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
    private var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }
    private var automaticUpdates: Bool { store?.automaticUpdates ?? false }
    private var updatesDirectory: URL {
        (stateDirectory ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/RexQuota", isDirectory: true))
            .appendingPathComponent("Updates", isDirectory: true)
    }

    struct PendingUpdate: Codable, Equatable, Sendable {
        let manifest: UpdateManifest
        let zipPath: String
        let appPath: String
    }

    private enum UpdateFailure: LocalizedError {
        case manifest, network, tooLarge, size, hash, extract, app, signature, write, installer
        var errorDescription: String? {
            switch self {
            case .manifest: return "更新清单格式不正确或来源不可信"
            case .network: return "无法连接更新服务器"
            case .tooLarge: return "更新包超过允许大小"
            case .size: return "更新包大小与清单不一致"
            case .hash: return "更新包 SHA-256 校验失败"
            case .extract: return "更新包解压失败"
            case .app: return "更新包内 App 结构或版本不正确"
            case .signature: return "更新包签名或 TeamIdentifier 校验失败"
            case .write: return "无法写入更新暂存目录"
            case .installer: return "更新安装器无法启动"
            }
        }
    }

    func start(store: QuotaStore) {
        self.store = store
        self.stateDirectory = store.stateDirectory
        loadPending()
        guard automaticUpdates else { return }
        schedule()
    }

    func stop() {
        scheduler?.cancel(); scheduler = nil
    }

    func automaticUpdatesChanged() {
        if automaticUpdates {
            schedule()
        } else {
            scheduler?.cancel(); scheduler = nil
            if phase == .checking || phase == .downloading { phase = .idle; detail = "" }
        }
    }

    private func schedule() {
        scheduler?.cancel()
        scheduler = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            await self?.check(manual: false)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(24 * 60 * 60))
                guard !Task.isCancelled else { return }
                await self?.check(manual: false)
            }
        }
    }

    func check(manual: Bool) async {
        guard !checkInFlight else { return }
        checkInFlight = true
        phase = .checking; detail = "正在检查更新…"
        defer { checkInFlight = false }
        do {
            let feed = try feedURL()
            let manifest = try await fetchManifest(from: feed)
            available = manifest
            guard manifest.supports(macOS: ProcessInfo.processInfo.operatingSystemVersion) else {
                phase = .upToDate; detail = "新版本需要更高版本的 macOS"; return
            }
            guard manifest.isNewer(thanVersion: currentVersion, build: currentBuild) else {
                phase = .upToDate; detail = "已是最新版本"; return
            }
            if let pending, pending.manifest.build == manifest.build, pendingFilesExist(pending) {
                phase = .ready; detail = "v\(manifest.version) 已下载，可立即重启安装"; return
            }
            if automaticUpdates || manual {
                try await download(manifest)
            } else {
                phase = .available; detail = "发现 v\(manifest.version)"
            }
        } catch {
            phase = .failed
            detail = (error as? LocalizedError)?.errorDescription ?? "检查更新失败"
        }
    }

    private func feedURL() throws -> URL {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--update-feed"), arguments.indices.contains(index + 1),
            let override = URL(string: arguments[index + 1]) {
            let local = ["127.0.0.1", "localhost"].contains(override.host ?? "")
            if override.scheme == "https" || (override.scheme == "http" && local && arguments.contains("--allow-insecure-update-feed")) {
                return override
            }
        }
        return Self.defaultFeed
    }

    private func fetchManifest(from feed: URL) async throws -> UpdateManifest {
        var components = URLComponents(url: feed, resolvingAgainstBaseURL: false)
        let existingItems = components?.queryItems ?? []
        components?.queryItems = existingItems + [URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970)))]
        guard let url = components?.url else { throw UpdateFailure.manifest }
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request(url))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 2 * 1024 * 1024 else { throw UpdateFailure.network }
        guard let host = http.url?.host, allowedHost(host) else { throw UpdateFailure.manifest }
        let manifest = try JSONDecoder().decode(UpdateManifest.self, from: data)
        let allowLocal = isLocalFeed(feed)
        guard manifest.isStructurallyValid(allowInsecureLocalhost: allowLocal), allowedHost(manifest.url.host ?? ""),
            manifest.url.host == feed.host else { throw UpdateFailure.manifest }
        return manifest
    }

    private func download(_ manifest: UpdateManifest) async throws {
        phase = .downloading; detail = "正在下载 v\(manifest.version)…"
        guard manifest.size <= 50 * 1024 * 1024 else { throw UpdateFailure.tooLarge }
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        let (temporary, response) = try await session.download(for: request(manifest.url))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw UpdateFailure.network }
        guard let host = http.url?.host, allowedHost(host) else { throw UpdateFailure.manifest }
        let values = try temporary.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let fileSize = values.fileSize, fileSize == manifest.size else { throw UpdateFailure.size }
        let hash = try sha256(of: temporary)
        guard hash.caseInsensitiveCompare(manifest.sha256) == .orderedSame else { throw UpdateFailure.hash }
        let work = updatesDirectory.appendingPathComponent("tmp-\(UUID().uuidString)", isDirectory: true)
        let root = work.appendingPathComponent("unpacked", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try runDitto(arguments: ["-x", "-k", temporary.path, root.path])
        let app = try findApp(in: root)
        try verify(app, manifest: manifest)
        let destination = updatesDirectory.appendingPathComponent(manifest.version, isDirectory: true)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stagedApp = destination.appendingPathComponent("余量 AI Quota Monitor.app", isDirectory: true)
        let stagedZip = destination.appendingPathComponent("update.zip")
        try FileManager.default.copyItem(at: app, to: stagedApp)
        try FileManager.default.copyItem(at: temporary, to: stagedZip)
        let value = PendingUpdate(manifest: manifest, zipPath: stagedZip.path, appPath: stagedApp.path)
        let data = try JSONEncoder().encode(value)
        let pendingURL = updatesDirectory.appendingPathComponent("pending.json")
        try data.write(to: pendingURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: pendingURL.path)
        pending = value
        phase = .ready; detail = "v\(manifest.version) 已下载，可立即重启安装"
    }

    func requestInstallNow() {
        guard pending != nil else { return }
        installRequested = true
        // NSApp.terminate enters a nested event loop. If it is called from the
        // current main-actor update task, the termination reply task cannot run
        // and the app hangs. Hand termination back to the main run loop first.
        DispatchQueue.main.async { AppDelegate.requestUserTermination() }
    }

    var shouldInstallOnQuit: Bool {
        pending != nil && (automaticUpdates || installRequested)
    }

    func prepareInstallOnQuit() -> Bool {
        guard let pending else { return false }
        let app = Bundle.main.bundleURL
        guard app.lastPathComponent == "余量 AI Quota Monitor.app" else {
            detail = "当前 App 名称与安装目标不一致，请打开下载页手动更新"
            return false
        }
        let parent = app.deletingLastPathComponent()
        guard !app.path.contains("/AppTranslocation/"), FileManager.default.isWritableFile(atPath: parent.path) else {
            detail = "当前 App 位置不可写，请打开下载页手动更新"
            return false
        }
        guard let installer = Bundle.main.url(forResource: "install", withExtension: "sh") else {
            detail = "更新安装器缺失，请打开下载页手动更新"
            return false
        }
        do {
            try FileManager.default.createDirectory(at: updatesDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let helper = updatesDirectory.appendingPathComponent("install-\(pending.manifest.version).sh")
            try? FileManager.default.removeItem(at: helper)
            try FileManager.default.copyItem(at: installer, to: helper)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
            let logDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/RexQuota", isDirectory: true)
            try FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true)
            let log = logDirectory.appendingPathComponent("update.log")
            if !FileManager.default.fileExists(atPath: log.path) { FileManager.default.createFile(atPath: log.path, contents: nil) }
            guard let handle = FileHandle(forWritingAtPath: log.path) else { throw UpdateFailure.write }
            handle.seekToEndOfFile()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            var helperArgs = [helper.path, "--archive", pending.zipPath, "--sha256", pending.manifest.sha256,
                "--expected-version", pending.manifest.version, "--dir", parent.path, "--wait-pid", String(getpid())]
            if installRequested && !ProcessInfo.processInfo.arguments.contains("--verify-update-flow") {
                helperArgs.append("--relaunch")
            }
            process.arguments = helperArgs
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
            process.environment = environment
            process.standardOutput = handle; process.standardError = handle
            try process.run()
            try? handle.close()
            phase = .installing; detail = "更新将在退出后安装"
            return true
        } catch {
            detail = "无法启动更新安装器：\(error.localizedDescription)"
            return false
        }
    }

    func openDownloadPage() {
        NSWorkspace.shared.open(Self.downloadPage)
    }

    private func loadPending() {
        let url = updatesDirectory.appendingPathComponent("pending.json")
        guard let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(PendingUpdate.self, from: data) else { return }
        guard value.manifest.build > currentBuild else {
            try? FileManager.default.removeItem(at: updatesDirectory.appendingPathComponent(value.manifest.version, isDirectory: true))
            return
        }
        guard pendingFilesExist(value) else { return }
        pending = value
        phase = .ready; detail = "v\(value.manifest.version) 已下载，可立即重启安装"
    }

    private func pendingFilesExist(_ value: PendingUpdate) -> Bool {
        FileManager.default.fileExists(atPath: value.zipPath) && FileManager.default.fileExists(atPath: value.appPath)
    }

    private func findApp(in root: URL) throws -> URL {
        let children = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
        let apps = children.filter { $0.pathExtension == "app" }
        guard apps.count == 1, let app = apps.first, app.lastPathComponent == "余量 AI Quota Monitor.app" else { throw UpdateFailure.app }
        let values = try app.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw UpdateFailure.app }
        return app
    }

    private func verify(_ app: URL, manifest: UpdateManifest) throws {
        guard let bundle = Bundle(url: app), let info = bundle.infoDictionary,
            info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
            info["CFBundleShortVersionString"] as? String == manifest.version,
            Int(info["CFBundleVersion"] as? String ?? "") == manifest.build,
            FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/MacOS/RexQuota").path) else { throw UpdateFailure.app }
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode,
            SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), nil) == errSecSuccess else { throw UpdateFailure.signature }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
            let dict = information as? [String: Any],
            let team = dict[kSecCodeInfoTeamIdentifier as String] as? String,
            let currentTeam = teamIdentifier(of: Bundle.main.bundleURL),
            team == currentTeam else { throw UpdateFailure.signature }
    }

    private func teamIdentifier(of app: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, SecCSFlags(), &code) == errSecSuccess, let code else { return nil }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
            let dict = information as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    private func sha256(of file: URL) throws -> String {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func runDitto(arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        process.standardOutput = Pipe(); process.standardError = Pipe()
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateFailure.extract }
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        request.setValue("application/json, application/zip", forHTTPHeaderField: "Accept")
        return request
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15; config.timeoutIntervalForResource = 120
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpShouldSetCookies = false; config.urlCredentialStorage = nil
        let effectiveProxy = store?.proxy.isEmpty == false ? store?.proxy ?? "" : ProcessInfo.processInfo.environment["HTTPS_PROXY"] ?? ""
        if !effectiveProxy.isEmpty, let endpoint = URL(string: effectiveProxy), endpoint.scheme == "http", let host = endpoint.host, let port = endpoint.port {
            config.connectionProxyDictionary = [kCFNetworkProxiesHTTPEnable as String: 1, kCFNetworkProxiesHTTPProxy as String: host,
                kCFNetworkProxiesHTTPPort as String: port, kCFNetworkProxiesHTTPSEnable as String: 1,
                kCFNetworkProxiesHTTPSProxy as String: host, kCFNetworkProxiesHTTPSPort as String: port]
        }
        return URLSession(configuration: config, delegate: UpdateNoRedirects(), delegateQueue: nil)
    }

    private func allowedHost(_ host: String) -> Bool {
        host == "www.huanghao.ink" || (isLocalFeed(feedURLSafely()) && ["127.0.0.1", "localhost"].contains(host))
    }

    private func feedURLSafely() -> URL {
        (try? feedURL()) ?? Self.defaultFeed
    }

    private func isLocalFeed(_ url: URL) -> Bool {
        ["127.0.0.1", "localhost"].contains(url.host ?? "") && (try? feedURL()).map { $0.host == url.host } == true
    }
}

private final class UpdateNoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
