import Foundation
import CoreGraphics
import QuotaCore

struct CheckFailure: Error { let message: String }
func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw CheckFailure(message: message) }
}

@main
struct QuotaTests {
    let now = Date(timeIntervalSince1970: 1000)
    func testExpiredWindowNeverInventsFullAllowance() throws {
        let expired = QuotaWindow(id: "5h", label: "5 小时", remainingPercent: 12, windowMinutes: 300, resetsAt: 999)
        try expect(expired.usableRemaining(at: now) == nil, "expired value must be unknown")
        let p = ProviderSnapshot(id: "claude", name: "Claude", status: "LIVE", source: "test", observedAt: 990, windows: [expired])
        try expect(p.freshness(at: now) == "RESET_PENDING", "expired reset must await confirmation")
    }
    func testMissingOrInvalidValueIsNotZeroOrOneHundred() throws {
        for value in [nil, -1, 101, Double.nan, Double.infinity] as [Double?] {
            try expect(QuotaWindow(id: "x", label: "x", remainingPercent: value).usableRemaining(at: now) == nil, "invalid values fail closed")
        }
        try expect(QuotaWindow(id: "x", label: "x", remainingPercent: 0).usableRemaining(at: now) == 0, "zero is a valid observed value")
    }
    func testFiveHourChosenByDurationNotPosition() throws {
        let week = QuotaWindow(id: "primary", label: "本周", remainingPercent: 60, windowMinutes: 10080)
        let five = QuotaWindow(id: "secondary", label: "5 小时", remainingPercent: 20, windowMinutes: 300)
        let p = ProviderSnapshot(id: "codex", name: "Codex", status: "LIVE", source: "test", windows: [week, five])
        try expect(p.primary?.id == "secondary", "identify duration instead of position")
        let weeklyOnly = ProviderSnapshot(id: "codex", name: "Codex", status: "LIVE", source: "test", windows: [week])
        try expect(weeklyOnly.primary?.label == "本周", "weekly-only remains weekly")
    }
    func testSnapshotBecomesStaleEvenWithoutUIRefresh() throws {
        let p = ProviderSnapshot(id: "agy", name: "agy", status: "SNAPSHOT", source: "test", observedAt: 800)
        try expect(p.freshness(at: now) == "STALE", "source time determines freshness")
    }
    func testCurrencyCannotBeConfusedWithAllowance() throws {
        let json = #"{"generatedAt":1000,"providers":[{"id":"deepseek","name":"DeepSeek","status":"LIVE","source":"balance","note":"","windows":[],"balance":"26.80","currency":"CNY"}]}"#
        let value = try JSONDecoder().decode(QuotaSnapshot.self, from: Data(json.utf8))
        try expect(value.providers.first?.primary == nil, "currency has no quota window")
        try expect(value.providers.first?.balance == "26.80", "preserve decimal currency")
    }
    func testNativeParsers() throws {
        let week = try QuotaParsing.codex(Data(#"{"rateLimits":{"primary":{"usedPercent":10,"windowDurationMins":10080,"resetsAt":2000}}}"#.utf8), at: now)
        try expect(week.primary?.windowMinutes == 10080 && week.primary?.remainingPercent == 90, "native Codex weekly-only is not 5h")
        let both = try QuotaParsing.codex(Data(#"{"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":5,"windowDurationMins":10080},"secondary":{"usedPercent":80,"windowDurationMins":300}}},"rateLimits":{"primary":{"usedPercent":5,"windowDurationMins":10080}}}"#.utf8), at: now)
        try expect(both.windows.count == 2 && both.primary?.remainingPercent == 20, "no duplicate shared bucket")
        let multi = try QuotaParsing.codex(Data(#"{"rateLimitsByLimitId":{"codex":{"limitId":"codex","primary":{"usedPercent":10,"windowDurationMins":10080}},"codex_bengalfox":{"limitId":"codex_bengalfox","limitName":"GPT-5.3-Codex-Spark","primary":{"usedPercent":90,"windowDurationMins":300}}},"rateLimits":{"limitId":"codex","primary":{"usedPercent":10,"windowDurationMins":10080}}}"#.utf8), at: now)
        try expect(multi.windows.count == 2, "all Codex pools are kept")
        try expect(multi.primary?.id == "codex:primary" && multi.primary?.remainingPercent == 90, "model bucket must not replace the main pool")
        try expect(multi.windows.contains { $0.id == "codex:primary" && $0.label == "Codex · 本周" }, "main pool keeps a readable bucket name")
        try expect(multi.windows.contains { $0.id == "codex_bengalfox:primary" && $0.label == "GPT-5.3-Codex-Spark · 5 小时" }, "model pool keeps its backend display name")
        try expect(multi.name == "ChatGPT" && multi.note.hasPrefix("Codex 额度"), "display name and scope stay accurate")
        for invalid in ["true", "-1", "101", "\"50\""] {
            do {
                _ = try QuotaParsing.codex(Data("{\"rateLimits\":{\"primary\":{\"usedPercent\":\(invalid)}}}".utf8), at: now)
                throw CheckFailure(message: "native parser accepted invalid percent")
            } catch is QuotaFailure { }
        }
        let claude = try QuotaParsing.claude(Data(#"{"rate_limits":{"five_hour":{"used_percentage":32,"resets_at":"2030-01-01T00:00:00.123Z"},"seven_day":{"utilization":80}}}"#.utf8), at: now, relay: true)
        try expect(claude.primary?.remainingPercent == 68 && claude.windows.count == 2 && claude.status == "SNAPSHOT", "Claude supports native relay without upgrading to live")
        let agy = try QuotaParsing.agyCommand(Data(#"{"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.04},{"id":"gemini-5h","window":"5h","remaining_fraction":0.73},{"id":"disabled-5h","window":"5h","remaining_fraction":0.9,"disabled":true}]}]}}}"#.utf8), at: now)
        try expect(agy.windows.count == 2 && agy.primary?.remainingPercent == 73, "disabled quota is never available allowance")
        try expect(agy.name == "Antigravity" && QuotaSnapshot.demo(at: now).providers.first { $0.id == "agy" }?.name == "Antigravity", "full capitalized display name in live and preview")
        do {
            _ = try QuotaParsing.agyCommand(Data(#"{"status":"SUCCESS","num_turns":1,"command":{"name":"usage","data":{"groups":[]}}}"#.utf8), at: now)
            throw CheckFailure(message: "agent turn must not qualify as a quota command")
        } catch is QuotaFailure { }
        let models = Data(#"{"models":[{"remaining_fraction":1}]}"#.utf8)
        do { _ = try QuotaParsing.agyCommand(models); throw CheckFailure(message: "catalog is not a measurement") } catch is QuotaFailure { }
        let money = try QuotaParsing.deepseek(Data(#"{"balance_infos":[{"currency":"CNY","total_balance":"23.480000"}]}"#.utf8), at: now)
        try expect(money.balance == "23.480000" && money.primary == nil, "preserve balance precision, no invented denominator")
    }
    func testRefreshLedger() throws {
        var ledger = RefreshLedger()
        let good = ProviderSnapshot(id: "codex", name: "Codex", status: "LIVE", source: "test", observedAt: 1000,
            windows: [QuotaWindow(id: "5h", label: "5 小时", remainingPercent: 25, windowMinutes: 300, resetsAt: 1030)])
        ledger.accept(good, at: now)
        try expect(ledger.due["codex"] == 1031, "schedule server-confirmed reset check")
        ledger.accept(QuotaParsing.unavailable("codex", status: "ERROR", note: "offline"), at: Date(timeIntervalSince1970: 1010))
        let retained = ledger.providers.first { $0.id == "codex" }!
        try expect(retained.observedAt == 1000 && retained.primary?.remainingPercent == 25 && retained.freshness(at: Date(timeIntervalSince1970: 1010)) == "STALE", "failure preserves source time and visibly stale data")
        try expect(ledger.due["codex"] == 1070, "first failure bounded retry")
        ledger.accept(QuotaParsing.unavailable("codex", status: "ERROR", note: "offline"), at: Date(timeIntervalSince1970: 1070))
        try expect(ledger.due["codex"] == 1190, "retry backs off")
        var newer = good; newer.observedAt = 1080; newer.windows[0].resetsAt = 2000
        ledger.accept(newer, at: Date(timeIntervalSince1970: 1080))
        ledger.accept(good, at: Date(timeIntervalSince1970: 1081))
        try expect(ledger.providers.first { $0.id == "codex" }!.observedAt == 1080 && ledger.failures["codex"] == 0, "older relay cannot overwrite recovered value")
        ledger.accept(QuotaParsing.unavailable("claude", status: "NEEDS_AUTH", note: "login"), at: now)
        try expect(ledger.due["claude"] == 1600, "missing auth must not be hammered")
        var future = good; future.observedAt = 9000
        ledger.accept(future, at: now)
        try expect(ledger.providers.first { $0.id == "codex" }!.observedAt == 1080, "reject future source time")
    }
    func testTransport() async throws {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let environment = ProcessInfo.processInfo.environment
        let raw = try await ChildCommand().run(executable: URL(fileURLWithPath: "/usr/bin/env"), arguments: ["node", "Tests/fixtures/mock-codex.mjs"], directory: cwd, environment: environment, codexRPC: true)
        let p = try QuotaParsing.codex(raw)
        try expect(p.primary?.remainingPercent == 87, "native transport completes split JSON-RPC handshake")
        let start = ProcessInfo.processInfo.systemUptime
        do {
            _ = try await ChildCommand().run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], directory: cwd, environment: environment, timeout: 0.2)
            throw CheckFailure(message: "timeout did not fire")
        } catch QuotaFailure.timeout { }
        try expect(ProcessInfo.processInfo.systemUptime - start < 2, "timeout cleanup is bounded")
        let child = ChildCommand()
        let task = Task { try await child.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], directory: cwd, environment: environment) }
        try await Task.sleep(for: .milliseconds(100)); task.cancel()
        do { _ = try await task.value; throw CheckFailure(message: "cancellation ignored") } catch QuotaFailure.cancelled { }
    }
    func testDockingAndWarnings() throws {
        // A second display may have negative coordinates and a side Dock changes visibleFrame.
        let screen = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: -1440, y: 60, width: 1380, height: 816)
        try expect(RailDock.target(frame: CGRect(x: -1440, y: 200, width: 88, height: 528), screen: screen, visible: visible) == .left, "left physical edge docks")
        try expect(RailDock.target(frame: CGRect(x: -88, y: 200, width: 88, height: 528), screen: screen, visible: visible) == .right, "right physical edge docks")
        try expect(RailDock.target(frame: CGRect(x: -700, y: 350, width: 88, height: 528), screen: screen, visible: visible) == .top, "top takes menu bar inset into account")
        try expect(RailDock.target(frame: CGRect(x: -700, y: 200, width: 88, height: 528), screen: screen, visible: visible) == .floating, "ordinary desktop move does not dock")
        let tab = RailDock.right.panelFrame(size: CGSize(width: 88, height: 528), screen: screen, visible: visible, centerY: 850, collapsed: true)
        try expect(tab.maxX == screen.maxX && tab.width == 14 && tab.height == 44 && tab.maxY <= visible.maxY, "pull tab stays accessible on physical edge")
        var provider = ProviderSnapshot(id: "codex", name: "Codex", status: "LIVE", source: "fixture", observedAt: 1000,
            windows: [QuotaWindow(id: "5h", label: "5h", remainingPercent: 70), QuotaWindow(id: "week", label: "week", remainingPercent: 9.9)])
        func snapshot(_ value: ProviderSnapshot) -> QuotaSnapshot { QuotaSnapshot(providers: [value]) }
        var latch = QuotaWarningLatch()
        try expect(latch.update(snapshot: snapshot(provider), at: now), "low secondary bucket triggers warning")
        try expect(!latch.update(snapshot: snapshot(provider), at: now), "same low quota never repeatedly pops out")
        var stale = provider; stale.refreshIssue = "offline"
        try expect(!latch.update(snapshot: snapshot(stale), at: now), "failed refresh cannot pop out or reset acknowledgement")
        try expect(!latch.update(snapshot: snapshot(provider), at: now), "reconnecting with same low value is not a new warning")
        provider.windows[1].remainingPercent = 10
        try expect(!latch.update(snapshot: snapshot(provider), at: now), "exactly 10 percent is not below threshold")
        provider.windows[1].remainingPercent = 0
        try expect(latch.update(snapshot: snapshot(provider), at: now), "recovery then a new dip rearms warning")
        for status in ["DEMO", "ERROR", "NOT_CONNECTED"] {
            provider.status = status
            try expect(LowQuota.keys(in: snapshot(provider), at: now).isEmpty, "unverified or demo data never warns")
        }
        provider.status = "LIVE"; provider.observedAt = 800
        try expect(LowQuota.keys(in: snapshot(provider), at: now).isEmpty, "old source never warns")
        provider.observedAt = 1000; provider.windows[1].resetsAt = 999
        try expect(LowQuota.keys(in: snapshot(provider), at: now).isEmpty, "reset-pending bucket never warns")
        var money = ProviderSnapshot(id: "deepseek", name: "DeepSeek", status: "LIVE", source: "fixture", observedAt: 1000, balance: "4.99", currency: "CNY")
        try expect(!LowQuota.keys(in: snapshot(money), at: now).isEmpty, "CNY below five warns")
        for value in ["5.00", "NaN", "-1", "unknown"] {
            money.balance = value
            try expect(LowQuota.keys(in: snapshot(money), at: now).isEmpty, "boundary or invalid money never warns")
        }
        money.balance = "4.99"; money.currency = "USD"
        try expect(LowQuota.keys(in: snapshot(money), at: now).isEmpty, "five yuan must not become five dollars")
    }
    func testAgyGemini4ArgonGroup() throws {
        // Shape observed from agy 1.4.1 `/usage` on 2026-10-18; values are synthetic.
        // Argon joined as a third group whose weekly bucket is separate from the shared pools.
        let raw = #"{"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.99,"reset_time":"2030-01-01T00:00:00Z"},{"id":"gemini-5h","window":"5h","remaining_fraction":0.97,"reset_time":"2030-01-01T00:00:00Z"}]},{"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","window":"weekly","remaining_fraction":0,"reset_time":"2030-01-02T00:00:00Z"},{"id":"3p-5h","window":"5h","disabled":true,"remaining_fraction":1}]},{"name":"Gemini 4 Argon","buckets":[{"id":"gemini-argon-wtu-weekly","window":"weekly","remaining_fraction":0,"reset_time":"2030-01-03T00:00:00Z"}]}]}}}"#
        let agy = try QuotaParsing.agyCommand(Data(raw.utf8), at: now)
        try expect(agy.primary?.id == "gemini-5h", "shared 5h remains the primary ring value")
        try expect(agy.windows.count == 4, "disabled 5h is dropped and the Argon bucket joins the list")
        let argon = agy.windows.first { $0.id == "gemini-argon-wtu-weekly" }
        try expect(argon?.label == "Gemini 4 Argon · 本周", "new model group keeps its own name and weekly period")
        try expect(argon?.remainingPercent == 0 && argon?.windowMinutes == 10080, "Argon fraction is remaining allowance, not usage")
        try expect(argon?.resetsAt == ISO8601DateFormatter().date(from: "2030-01-03T00:00:00Z")?.timeIntervalSince1970, "Argon reset time preserved")
        try expect(agy.note.contains("组内共享，组间独立"), "note does not claim one shared pool across independent groups")

        // Test currentModel selection and dynamic switching
        let claudeAgy = try QuotaParsing.agyCommand(Data(raw.utf8), at: now, currentModel: "Claude Sonnet 5.5 (High)")
        try expect(claudeAgy.primary?.id == "3p-weekly", "Claude model switches primary ring to 3p-weekly")
        try expect(claudeAgy.note.contains("Claude Sonnet 5.5"), "note identifies active Claude model")

        let argonAgy = try QuotaParsing.agyCommand(Data(raw.utf8), at: now, currentModel: "gemini-4-argon-high")
        try expect(argonAgy.primary?.id == "gemini-argon-wtu-weekly", "Argon model switches primary ring to argon bucket")

        let flashAgy = try QuotaParsing.agyCommand(Data(raw.utf8), at: now, currentModel: "Gemini 3.8 Flash (High)")
        try expect(flashAgy.primary?.id == "gemini-5h", "Flash model selects 5h gemini bucket")

        var dynamic = agy
        dynamic.updateAntigravityModel("claude-opus-5-5-high")
        try expect(dynamic.primary?.id == "3p-weekly", "in-memory switch to Claude takes effect immediately")
        dynamic.updateAntigravityModel("Gemini 4 Argon")
        try expect(dynamic.primary?.id == "gemini-argon-wtu-weekly", "in-memory switch to Argon takes effect immediately")
        dynamic.updateAntigravityModel("gemini-3.8-flash-low")
        try expect(dynamic.primary?.id == "gemini-5h", "in-memory switch back to Gemini takes effect immediately")
    }
    func testIndependentBucketRaisesLowQuota() throws {
        let provider = ProviderSnapshot(id: "agy", name: "Antigravity", status: "LIVE", source: "fixture", observedAt: 990,
            windows: [
                QuotaWindow(id: "gemini-5h", label: "Gemini Models · 5 小时", remainingPercent: 97, windowMinutes: 300),
                QuotaWindow(id: "gemini-weekly", label: "Gemini Models · 本周", remainingPercent: 99, windowMinutes: 10080),
                QuotaWindow(id: "3p-weekly", label: "Claude and GPT models · 本周", remainingPercent: 0, windowMinutes: 10080),
                QuotaWindow(id: "gemini-argon-wtu-weekly", label: "Gemini 4 Argon · 本周", remainingPercent: 0, windowMinutes: 10080)
            ])
        try expect(provider.hasLowQuota(at: now), "independent Argon bucket is not masked by a healthy 5h pool")
        try expect(provider.lowWindows(at: now).map(\.id) == ["3p-weekly", "gemini-argon-wtu-weekly"], "each exhausted bucket stays separate")
        let keys = LowQuota.keys(in: QuotaSnapshot(providers: [provider]), at: now)
        try expect(keys == ["agy:3p-weekly", "agy:gemini-argon-wtu-weekly"], "warning keys use bucket ids, not only the primary window")
        var expired = provider; expired.windows[3].resetsAt = 999
        try expect(!expired.lowWindows(at: now).contains { $0.id == "gemini-argon-wtu-weekly" }, "reset-pending bucket is not current low quota")
        var healthy = provider; healthy.windows[3].remainingPercent = 12
        try expect(healthy.lowWindows(at: now).map(\.id) == ["3p-weekly"], "12 percent is not below the 10 percent threshold")
    }
    func testProviderLinks() throws {
        try expect(ProviderLinks.topUpURL(for: "deepseek")?.absoluteString == "https://platform.deepseek.com/top_up", "DeepSeek top-up uses the URL linked by the official FAQ")
        for id in ["claude", "codex", "agy", "grok", "unknown", ""] {
            try expect(ProviderLinks.topUpURL(for: id) == nil, "no guessed top-up URL for \(id)")
        }
    }
    func testUpdateManifest() throws {
        let url = URL(string: "https://www.huanghao.ink/downloads/AI-Quota-Monitor-v0.5.1-macos-universal.zip")!
        let manifest = UpdateManifest(schema: 1, version: "0.5.1", build: 15, minOS: "14.0", url: url, sha256: String(repeating: "a", count: 64), size: 123, publishedAt: "2026-10-27", notes: "test")
        try expect(manifest.isStructurallyValid(), "valid manifest must pass structural checks")
        try expect(manifest.isNewer(thanVersion: "0.5.0", build: 14), "higher build is newer")
        try expect(!manifest.isNewer(thanVersion: "0.5.1", build: 15), "same build/version is not newer")
        try expect(UpdateManifest.compareVersions("0.5.10", "0.5.9") == 1, "semver compares numerically")
        try expect(manifest.supports(macOS: OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)), "macOS 14 is supported")
        try expect(!manifest.supports(macOS: OperatingSystemVersion(majorVersion: 13, minorVersion: 9, patchVersion: 0)), "macOS 13 is rejected")
        let badSchema = UpdateManifest(schema: 2, version: "0.5.1", build: 15, minOS: nil, url: url, sha256: String(repeating: "a", count: 64), size: 123, publishedAt: nil, notes: nil)
        try expect(!badSchema.isStructurallyValid(), "unknown schema is rejected")
        let badHash = UpdateManifest(schema: 1, version: "0.5.1", build: 15, minOS: nil, url: url, sha256: "abc", size: 123, publishedAt: nil, notes: nil)
        try expect(!badHash.isStructurallyValid(), "short hash is rejected")
        let http = UpdateManifest(schema: 1, version: "0.5.1", build: 15, minOS: nil, url: URL(string: "http://www.huanghao.ink/x.zip")!, sha256: String(repeating: "a", count: 64), size: 123, publishedAt: nil, notes: nil)
        try expect(!http.isStructurallyValid(), "non-HTTPS URL is rejected")
    }
    func testResetDescriptionBeyondADayCarriesDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let earlier = calendar.date(from: DateComponents(year: 2026, month: 10, day: 18, hour: 6, minute: 26))!
        try expect(QuotaFormatting.resetDescription(nil, now: earlier, calendar: calendar) == "重置时间未提供", "missing reset stays unknown")
        try expect(QuotaFormatting.resetDescription(earlier.timeIntervalSince1970 - 5, now: earlier, calendar: calendar) == "已到重置时间 · 等待确认", "past reset waits for confirmation")
        try expect(QuotaFormatting.resetDescription(earlier.timeIntervalSince1970 + 30, now: earlier, calendar: calendar) == "不足 1 分钟后重置", "sub-minute reset stays relative")
        try expect(QuotaFormatting.resetDescription(earlier.timeIntervalSince1970 + 1800, now: earlier, calendar: calendar) == "30 分钟后重置", "minute reset stays relative")
        try expect(QuotaFormatting.resetDescription(earlier.timeIntervalSince1970 + 3 * 3600 + 44 * 60, now: earlier, calendar: calendar) == "3 小时 44 分钟后重置", "hour reset stays relative")
        // 2026-10-25 is the next Sunday, seven days out, exactly like the real Argon reset
        // when read on 2026-10-18 (a Sunday). A weekday-only label read as today/past.
        let nextSunday = calendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 2, minute: 8))!
        try expect(QuotaFormatting.resetDescription(nextSunday.timeIntervalSince1970, now: earlier, calendar: calendar) == "10月25日 02:08 重置", "week-out reset must carry its calendar date")
    }
    static func main() async throws {
        let checks = QuotaTests()
        try checks.testExpiredWindowNeverInventsFullAllowance()
        try checks.testMissingOrInvalidValueIsNotZeroOrOneHundred()
        try checks.testFiveHourChosenByDurationNotPosition()
        try checks.testSnapshotBecomesStaleEvenWithoutUIRefresh()
        try checks.testCurrencyCannotBeConfusedWithAllowance()
        try checks.testNativeParsers()
        try checks.testAgyGemini4ArgonGroup()
        try checks.testIndependentBucketRaisesLowQuota()
        try checks.testProviderLinks()
        try checks.testResetDescriptionBeyondADayCarriesDate()
        try checks.testUpdateManifest()
        try checks.testRefreshLedger()
        try checks.testDockingAndWarnings()
        try await checks.testTransport()
        print("14 Swift check groups passed (domain, native parsers, Argon group, independent low quota, provider links, reset format, update manifest, refresh ledger, docking/warnings, real child transport).")
    }
}
