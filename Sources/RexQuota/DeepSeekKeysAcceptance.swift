import AppKit
import SwiftUI
import WebKit
import QuotaCore

@MainActor
enum DeepSeekKeysFixture {
    static var savedKeys: [String] = []
    static var failNext = false
    /// Milliseconds each synthetic read holds before answering. Longer than the wait a
    /// save needs to replace the key lets the acceptance observe a read already in flight.
    static var readDelay = 30
    static func save(_ key: String) -> Bool {
        if failNext { failNext = false; return false }
        savedKeys.append(key); return true
    }
    static func reader(_ id: String) async -> ProviderSnapshot {
        try? await Task.sleep(for: .milliseconds(readDelay))
        return ProviderSnapshot(id: id, name: "DeepSeek", status: "LIVE", source: "synthetic", observedAt: Date().timeIntervalSince1970, balance: "12.34", currency: "CNY")
    }
}

struct DeepSeekAcceptanceFailure: Error, CustomStringConvertible { let description: String }


@MainActor
final class ReadProbe {
    let store: QuotaStore
    private let savedKeys: SavedKeys
    var reads: [String] = []
    var saved: [String] { savedKeys.snapshot() }
    var otherIds: [String] { reads.filter { $0 != "deepseek" } }
    private let hold: HoldBox
    private let recorder: RecordedReads
    init(stateDirectory: URL, reader: @escaping @Sendable (String) async -> ProviderSnapshot, save: @escaping @MainActor (String) -> Bool) {
        let recorder = RecordedReads(); self.recorder = recorder
        let hold = HoldBox(); self.hold = hold
        let savedKeys = SavedKeys(); self.savedKeys = savedKeys
        store = QuotaStore(keyCheckDirectory: stateDirectory,
                           reader: { id in
                               await recorder.append(id)
                               if let delay = await hold.value() { try? await Task.sleep(for: .milliseconds(delay)) }
                               return await reader(id)
                           },
                           save: { key in
                               guard save(key) else { return false }
                               savedKeys.append(key); return true
                           })
    }
    func setHold(_ milliseconds: Int) async { await hold.set(milliseconds) }
    // The page's main actor stays busy while keys are saved; a suspended assertion would starve it.
    func waitForReads(_ count: Int) async -> Bool {
        for _ in 0..<450 {
            reads = await recorder.snapshot()
            if reads.count >= count { return true }
            await drain()
        }
        return false
    }
    func waitForBalance(_ value: String) async -> Bool {
        for _ in 0..<450 {
            reads = await recorder.snapshot()
            if store.snapshot.providers.first(where: { $0.id == "deepseek" })?.balance == value { return true }
            await drain()
        }
        return false
    }
    func wait(milliseconds: Int) async {
        let deadline = Date().addingTimeInterval(Double(milliseconds) / 1000)
        while Date() < deadline { await drain() }
        reads = await recorder.snapshot()
    }
    private func drain() async {
        try? await Task.sleep(for: .milliseconds(10))
    }
}

final class SavedKeys {
    private var keys: [String] = []
    func append(_ key: String) { keys.append(key) }
    func snapshot() -> [String] { keys }
}
actor RecordedReads {
    private var ids: [String] = []
    func append(_ id: String) { ids.append(id) }
    func snapshot() -> [String] { ids }
}
actor HoldBox {
    private var milliseconds = 0
    func set(_ value: Int) { milliseconds = value }
    func value() -> Int? { milliseconds > 0 ? milliseconds : nil }
}

@MainActor
func verifyDeepSeekKeys(store: QuotaStore) async throws {
    func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw DeepSeekAcceptanceFailure(description: message) }
    }
    func attempt(_ condition: Bool, _ message: String) throws {
        if !condition { throw DeepSeekAcceptanceFailure(description: message) }
    }
    // Keeps the main actor yielding so injected reads and their delivery can progress.
    func waitForStore(_ target: QuotaStore, deepSeekBalance: String? = nil, deepSeekBusy: Bool = false) async -> Bool {
        for _ in 0..<600 {
            let provider = target.snapshot.providers.first { $0.id == "deepseek" }
            if let deepSeekBalance, provider?.balance == deepSeekBalance { return true }
            if deepSeekBusy, target.busy { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }
    var events: [[String: Any]] = []

    // Same pure decisions the production delegate uses.
    let browser = DeepSeekBrowserDelegate(synthetic: false)
    var statuses: [String] = []; browser.status = { statuses.append($0) }
    func classify(_ text: String, popup: Bool = false) -> DeepSeekBrowserDelegate.Action {
        browser.decision(url: URL(string: text), isDownload: false, isPopup: popup)
    }
    if case .allow = classify("https://platform.deepseek.com/api_keys") {} else { throw DeepSeekAcceptanceFailure(description: "official page must load") }
    for blocked in ["https://platform.deepseek.com.evil.test/", "http://platform.deepseek.com/api_keys",
                    "https://user@platform.deepseek.com/", "file:///etc/passwd", "javascript:alert(1)"] {
        if case .allow = classify(blocked) { throw DeepSeekAcceptanceFailure(description: "must cancel \(blocked)") }
    }
    if case .allow = classify("https://platform.deepseek.com/api_keys", popup: true) { throw DeepSeekAcceptanceFailure(description: "popup must be cancelled") }
    if case .allow = browser.decision(url: URL(string: "https://platform.deepseek.com/"), isDownload: true, isPopup: false) { throw DeepSeekAcceptanceFailure(description: "download must be cancelled") }
    if case .allow = browser.decision(url: URL(string: "https://platform.deepseek.com/"), showable: true, contentType: "attachment; filename=x", statusCode: 200) { throw DeepSeekAcceptanceFailure(description: "attachment must be cancelled") }
    if case .allow = browser.decision(url: URL(string: "https://platform.deepseek.com/"), showable: true, contentType: "inline; filename=x; dispo=attachment", statusCode: 200) { throw DeepSeekAcceptanceFailure(description: "multi-valued attachment must be cancelled") }
    if case .allow = browser.decision(url: URL(string: "https://platform.deepseek.com/"), showable: false, contentType: nil, statusCode: 200) { throw DeepSeekAcceptanceFailure(description: "unshowable response must be cancelled") }
    if case .allow = DeepSeekBrowserDelegate.serverTrustDecision(host: "evil.test", method: NSURLAuthenticationMethodServerTrust) { throw DeepSeekAcceptanceFailure(description: "certificate of another host must be cancelled") }
    if case .cancel = DeepSeekBrowserDelegate.serverTrustDecision(host: "platform.deepseek.com", method: NSURLAuthenticationMethodServerTrust) { throw DeepSeekAcceptanceFailure(description: "official certificate uses default handling") }
    if case .allow = DeepSeekBrowserDelegate.serverTrustDecision(host: "platform.deepseek.com", method: NSURLAuthenticationMethodDefault) { throw DeepSeekAcceptanceFailure(description: "web credentials are never stored") }
    for encoded in ["https://platform.deepseek.com%2f@evil.test/", "https://evil.test%2f@platform.deepseek.com/"] {
        if case .allow = browser.decision(url: URL(string: encoded), isDownload: false, isPopup: false) { throw DeepSeekAcceptanceFailure(description: "encoded delimiter must be cancelled: \(encoded)") }
    }
    if case .allow = browser.decision(url: URL(string: "https://platform.deepseek.com/"), showable: true, contentType: nil, statusCode: 429) { throw DeepSeekAcceptanceFailure(description: "429 must not auto-retry") }
    if case .allow = browser.decision(url: URL(string: "https://platform.deepseek.com/"), showable: true, contentType: nil, statusCode: 200) {} else { throw DeepSeekAcceptanceFailure(description: "official response allowed") }
    let offlineBrowser = DeepSeekBrowserDelegate(synthetic: true)
    if case .allow = offlineBrowser.decision(url: URL(string: "https://platform.deepseek.com/api_keys"), isDownload: false, isPopup: false) { throw DeepSeekAcceptanceFailure(description: "synthetic mode cannot reach real site") }
    var externalOpens = 0

    // One window; closing disposes the session rather than reusing another.
    let controller = DeepSeekKeysWindowController()
    let page = "<html><body><h1>synthetic official page</h1></body></html>"
    controller.show(localPage: page, save: { _ in true }, external: { externalOpens += 1; return true })
    guard let model = controller.model, let window = controller.window else { throw DeepSeekAcceptanceFailure(description: "window not created") }
    try require(!model.webView.configuration.websiteDataStore.isPersistent, "website data must be non-persistent")
    try require(model.webView.configuration.preferences.javaScriptCanOpenWindowsAutomatically == false, "automatic popups disabled")
    model.openExternal()
    try require(externalOpens == 1, "explicit external fallback wired")
    controller.show(localPage: page, save: { _ in true }, external: { true })
    try require(controller.window === window, "reopen must focus the same window")
    window.close()
    try require(controller.window == nil && controller.model == nil, "close must release the session")

    // Pure state rules (no store, no timers).
    var revision = DeepSeekKeyRevision()
    let first = revision.value
    revision.didStart(accepting: first)
    try require(!revision.pending, "a refresh that started accepts its own key and clears pending")
    revision.didSave()
    let second = revision.value
    try require(!revision.accepts(first) && revision.pending, "a save invalidates the in-flight key")
    revision.didStart(accepting: second)
    try require(!revision.pending, "new key refresh clears pending when it starts")
    var olderSave = DeepSeekKeyRevision()
    let stale = olderSave.value
    olderSave.didSave()
    olderSave.didStart(accepting: stale)
    try require(olderSave.pending, "a stale revision never clears the pending flag")

    // Save + targeted refresh, observed outside the store through the injected reader.
    // The sandbox store keeps its live read in flight long enough for the key below to
    // be replaced while that read is still running.
    DeepSeekKeysFixture.readDelay = 1500
    store.start()
    try attempt(await waitForStore(store, deepSeekBusy: true), "sandbox refresh is in flight")
    let inFlight = store.saveDeepSeekKey("sk-synthetic-replaced-in-flight")
    try require((try? inFlight.get()) != nil, "save while a read is in flight succeeds")
    // The read already running belongs to the replaced key. Landing it would show a
    // balance for a key that is no longer in use, so it must stay hidden while it releases
    // and only the replacement key's own read may fill the row.
    for _ in 0..<30 {
        try require(store.snapshot.providers.first { $0.id == "deepseek" }?.balance == nil, "the replaced key's read is never shown")
        try? await Task.sleep(for: .milliseconds(100))
    }
    try attempt(await waitForStore(store, deepSeekBalance: "12.34"), "the replacement key's read is accepted")
    store.stop()
    DeepSeekKeysFixture.readDelay = 30

    let probe = ReadProbe(stateDirectory: store.stateDirectory.appendingPathComponent("probe", isDirectory: true),
                          reader: DeepSeekKeysFixture.reader, save: DeepSeekKeysFixture.save)
    let store2 = probe.store
    let before = probe.saved.count
    try require((try? store2.saveDeepSeekKey("sk-synthetic-acceptance-key").get()) != nil, "synthetic save succeeds")
    try require(probe.saved.count == before + 1, "exact key reaches storage once")
    try require(store2.snapshot.providers.first { $0.id == "deepseek" }?.balance == nil, "old balance cleared before refresh: \(String(describing: store2.snapshot.providers.first { $0.id == "deepseek" }?.balance))")
    try require((try? store2.saveDeepSeekKey("short").get()) == nil, "invalid key rejected")
    DeepSeekKeysFixture.failNext = true
    try require((try? store2.saveDeepSeekKey("sk-synthetic-second-key").get()) == nil, "storage failure surfaced")
    try attempt(await probe.waitForReads(1), "save triggers a read")
    try require(probe.reads == ["deepseek"], "only DeepSeek is read after a save")
    try attempt(await probe.waitForBalance("12.34"), "new key balance read")

    // Busy: saves during an in-flight refresh coalesce into exactly one more DeepSeek-only read.
    // Start the in-flight refresh from the main actor so the following saves land while it is busy.
    await probe.setHold(2000)
    store2.start()
    store2.suspend()
    try require((try? store2.saveDeepSeekKey("sk-synthetic-seventh-key").get()) != nil, "saved key while asleep")
    store2.resume()
    try attempt(await probe.waitForReads(2), "resume refresh starts")
    try require((try? store2.saveDeepSeekKey("sk-synthetic-third-key").get()) != nil, "second save succeeds")
    try require((try? store2.saveDeepSeekKey("sk-synthetic-fourth-key").get()) != nil, "third save succeeds")
    try require((try? store2.saveDeepSeekKey("sk-synthetic-sixth-key").get()) != nil, "fourth save succeeds")
    await probe.wait(milliseconds: 2600)
    try require(probe.reads == ["deepseek", "deepseek", "deepseek"], "busy saves coalesce into one refresh")

    // Demo and sleep keep the refresh pending; resuming reads exactly once.
    await probe.setHold(0)
    store2.demo = true
    try require((try? store2.saveDeepSeekKey("sk-synthetic-fifth-key").get()) != nil, "save during demo succeeds")
    await probe.wait(milliseconds: 150)
    try require(probe.reads.count == 3, "demo mode defers the refresh")
    store2.suspend()
    store2.demo = false
    await probe.wait(milliseconds: 150)
    try require(probe.reads.count == 3, "sleep defers the refresh")
    store2.resume()
    try require(probe.reads.count <= 4, "resume reads at most once")
    try attempt(await probe.waitForReads(4), "resume reads only the pending DeepSeek key")
    await probe.wait(milliseconds: 150)
    try require(probe.reads == ["deepseek", "deepseek", "deepseek", "deepseek"], "resume refreshes DeepSeek once")
    try require(probe.otherIds.isEmpty, "no unrelated provider is read")

    events.append(["navigationStatuses": statuses.count, "verified": true])
    try JSONSerialization.data(withJSONObject: events, options: [.prettyPrinted, .sortedKeys])
        .write(to: store.stateDirectory.appendingPathComponent("events.json"))
    print("PASS: DeepSeek keys offline checks")
}
