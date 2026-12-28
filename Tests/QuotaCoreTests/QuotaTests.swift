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
    func testFreshnessNeedsAFailedReadOrAFutureTime() throws {
        let p = ProviderSnapshot(id: "agy", name: "agy", status: "SNAPSHOT", source: "test", observedAt: 800)
        try expect(p.freshness(at: now) == "SNAPSHOT", "an age-only gap is the scheduler's next read, not a failure")
        try expect(p.freshness(at: Date(timeIntervalSince1970: 2000)) == "SNAPSHOT", "age alone never marks a value stale")
        var future = p; future.observedAt = 1010
        try expect(future.freshness(at: now) == "STALE", "source time ahead of the clock stays suspect")
        var issue = p; issue.refreshIssue = "offline"
        try expect(issue.freshness(at: now) == "STALE", "a failed read marks the retained value")
        try expect(issue.freshness(at: Date(timeIntervalSince1970: 2000)) == "STALE", "a failed read stays marked until a success")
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
        try expect(agy.windows.count == 3 && agy.primary == nil && agy.windows[2].usableRemaining(at: now) == nil, "disabled row is preserved, never selected as allowance")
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
        try expect(retained.observedAt == 1000 && retained.primary?.remainingPercent == 25 && retained.freshness(at: Date(timeIntervalSince1970: 1010)) == "STALE" && retained.refreshIssue == "offline", "failure preserves source time and marks the retained value")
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
    func testRegressionBugs1A3A3B() throws {
        // Bug 1A: reject newTime == oldTime across claude, codex, and grok.
        for id in ["claude", "codex", "grok"] {
            var ledger = RefreshLedger()
            let first = ProviderSnapshot(id: id, name: id, status: "LIVE", source: "test", observedAt: 1000,
                windows: [QuotaWindow(id: "5h", label: "5 小时", remainingPercent: 80, windowMinutes: 300, resetsAt: 5000)])
            try expect(ledger.accept(first, at: now), "\(id) initial reading accepted")
            var sameTime = first
            sameTime.windows[0].remainingPercent = 10
            try expect(!ledger.accept(sameTime, at: now.addingTimeInterval(30)), "Bug 1A: \(id) must reject equal observedAt")
            try expect(ledger.providers.first { $0.id == id }?.primary?.remainingPercent == 80, "Bug 1A: \(id) retains prior value on equal observedAt")
        }

        // Bug 3A: agy snapshot with agyActiveAccount == nil followed by transient ERROR within 30m retains last-good windows.
        var agyLedger = RefreshLedger()
        let agyLive = try QuotaParsing.agyCommand(Data(#"{"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","window":"5h","remaining_fraction":0.75,"reset_time":"1970-01-01T02:00:00Z"}]}]}}}"#.utf8), at: now)
        try expect(agyLive.agyActiveAccount == nil, "native agyCommand leaves agyActiveAccount nil")
        try expect(agyLedger.accept(agyLive, at: now), "initial native AGY accepted")
        let agyErr = QuotaParsing.unavailable("agy", status: "ERROR", note: "上游 503")
        try expect(!agyLedger.accept(agyErr, at: now.addingTimeInterval(60)), "transient AGY error rejected")
        let retainedAgy = agyLedger.providers.first { $0.id == "agy" }!
        try expect(retainedAgy.windows.count == 1 && retainedAgy.refreshIssue == "上游 503", "Bug 3A: nil-account AGY transient ERROR within 30m retains windows with refreshIssue")

        // Bug 3B: claude/codex/deepseek receiving NEEDS_AUTH after LIVE clears old values immediately.
        for id in ["claude", "codex"] {
            var ledger = RefreshLedger()
            let live = ProviderSnapshot(id: id, name: id, status: "LIVE", source: "test", observedAt: 1000,
                windows: [QuotaWindow(id: "5h", label: "5 小时", remainingPercent: 55, windowMinutes: 300, resetsAt: 5000)])
            try expect(ledger.accept(live, at: now), "\(id) LIVE accepted")
            _ = ledger.accept(QuotaParsing.unavailable(id, status: "NEEDS_AUTH", note: "login required"), at: now.addingTimeInterval(60))
            let afterAuth = ledger.providers.first { $0.id == id }!
            try expect(afterAuth.status == "NEEDS_AUTH" && afterAuth.windows.isEmpty, "Bug 3B: \(id) NEEDS_AUTH clears old LIVE windows immediately")
        }
        var dsLedger = RefreshLedger()
        let dsLive = ProviderSnapshot(id: "deepseek", name: "DeepSeek", status: "LIVE", source: "test", observedAt: 1000, balance: "19.00", currency: "CNY")
        try expect(dsLedger.accept(dsLive, at: now), "deepseek LIVE accepted")
        _ = dsLedger.accept(QuotaParsing.unavailable("deepseek", status: "NEEDS_AUTH", note: "login required"), at: now.addingTimeInterval(60))
        let afterDS = dsLedger.providers.first { $0.id == "deepseek" }!
        try expect(afterDS.status == "NEEDS_AUTH" && afterDS.balance == nil, "Bug 3B: deepseek NEEDS_AUTH clears old LIVE balance immediately")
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
        try expect(agy.primary == nil, "unverified grouping never supplies headline")
        try expect(agy.windows.count == 5, "disabled row and Argon row are both preserved")
        let argon = agy.windows.first { $0.bucketID == "gemini-argon-wtu-weekly" }
        try expect(argon?.label == "Gemini 4 Argon · 本周", "new model group keeps its own name and weekly period")
        try expect(argon?.remainingPercent == 0 && argon?.windowMinutes == 10080, "Argon fraction is remaining allowance, not usage")
        try expect(argon?.resetsAt == ISO8601DateFormatter().date(from: "2030-01-03T00:00:00Z")?.timeIntervalSince1970, "Argon reset time preserved")
        try expect(agy.note.contains("未确认对应额度") && !agy.note.contains("组间独立"), "unknown relationships are explicit")

        // Test currentModel selection and dynamic switching
        let claudeAgy = try QuotaParsing.agyCommand(Data(raw.utf8), at: now, currentModel: "Claude Sonnet 5.5 (High)")
        try expect(claudeAgy.primary == nil, "configured Claude does not prove quota binding")
        try expect(claudeAgy.note.contains("Claude Sonnet 5.5"), "note identifies active Claude model")

        let argonAgy = try QuotaParsing.agyCommand(Data(raw.utf8), at: now, currentModel: "gemini-4-argon-high")
        try expect(argonAgy.primary == nil, "configured Argon does not prove quota binding")

        let flashAgy = try QuotaParsing.agyCommand(Data(raw.utf8), at: now, currentModel: "Gemini 3.8 Flash (High)")
        try expect(flashAgy.primary == nil, "configured Flash does not prove quota binding")

        var dynamic = agy
        dynamic.updateAntigravityModel("claude-opus-5-5-high")
        try expect(dynamic.primary == nil && dynamic.agyModel == "claude-opus-5-5-high", "model context changes without guessed selection")
        dynamic.updateAntigravityModel("Gemini 4 Argon")
        try expect(dynamic.primary == nil, "Argon switch cannot revive a guessed selection")
        dynamic.updateAntigravityModel("gemini-3.8-flash-low")
        try expect(dynamic.primary == nil, "switch back cannot revive guessed selection")
        dynamic.updateAntigravityModel(nil)
        try expect(dynamic.agyModel == nil && dynamic.primaryWindowID == nil, "nil clears old model and selection")
    }
    func testIndependentBucketRaisesLowQuota() throws {
        let provider = ProviderSnapshot(id: "agy", name: "Antigravity", status: "LIVE", source: "fixture", observedAt: 990,
            windows: [
                QuotaWindow(id: "gemini-5h", label: "Gemini Models · 5 小时", remainingPercent: 97, windowMinutes: 300),
                QuotaWindow(id: "gemini-weekly", label: "Gemini Models · 本周", remainingPercent: 99, windowMinutes: 10080),
                QuotaWindow(id: "3p-weekly", label: "Claude and GPT models · 本周", remainingPercent: 0, windowMinutes: 10080),
                QuotaWindow(id: "gemini-argon-wtu-weekly", label: "Gemini 4 Argon · 本周", remainingPercent: 0, windowMinutes: 10080)
            ])
        try expect(!provider.hasLowQuota(at: now), "unknown model access/applicability is not a proactive warning")
        try expect(provider.windows.count == 4 && provider.lowWindows(at: now).isEmpty, "all reference rows remain without warning inference")
        let keys = LowQuota.keys(in: QuotaSnapshot(providers: [provider]), at: now)
        try expect(keys.isEmpty, "unverified AGY buckets cannot create proactive warning keys")
        var expired = provider; expired.windows[3].resetsAt = 999
        try expect(!expired.lowWindows(at: now).contains { $0.id == "gemini-argon-wtu-weekly" }, "reset-pending bucket is not current low quota")
        var healthy = provider; healthy.windows[3].remainingPercent = 12
        try expect(healthy.lowWindows(at: now).isEmpty, "reference percentages do not establish warning eligibility")
    }
    func testProviderLinks() throws {
        try expect(ProviderLinks.topUpURL(for: "deepseek")?.absoluteString == "https://platform.deepseek.com/top_up", "DeepSeek top-up uses the URL linked by the official FAQ")
        try expect(ProviderLinks.topUpURL(for: "wenqu_pool")?.host == "pool.huanghao.ink", "Canonical WenQuPool top-up points to pool.huanghao.ink")
        try expect(ProviderLinks.topUpURL(for: "wenyuan_pool")?.host == "pool.huanghao.ink", "Legacy wenyuan_pool alias still resolves to pool.huanghao.ink")
        try expect(ProviderLinks.redeemURL(for: "wenqu_pool")?.path == "/redeem", "WenQuPool redeem points to /redeem")
        try expect(ProviderLinks.wenquPoolDocs(from: "claude").path == "/docs", "Unconfigured failover points to /docs")
        try expect(ProviderLinks.wenquPoolFailover(from: "claude").query?.contains("trigger=low_quota_claude") == true, "Failover URL includes provider trigger")
        for id in ["claude", "codex", "agy", "grok", "unknown", ""] {
            try expect(ProviderLinks.topUpURL(for: id) == nil, "no guessed top-up URL for \(id)")
            try expect(ProviderLinks.redeemURL(for: id) == nil, "no redeem URL for \(id)")
        }
        try expect(WenQuFailoverState.evaluate(providers: []) == .unconfigured, "Empty providers is unconfigured")
        let funded = ProviderSnapshot(id: "wenqu_pool", name: "WenQuPool", status: "LIVE", source: "clhub", observedAt: 1000, note: "", windows: [], balance: "38.50", currency: "CNY")
        try expect(WenQuFailoverState.evaluate(providers: [funded]) == .healthy(balanceText: "¥38.50"), "Funded WenQuPool shows healthy balance")
        let low = ProviderSnapshot(id: "wenyuan_pool", name: "WenQuPool", status: "LIVE", source: "clhub", observedAt: 1000, note: "", windows: [], balance: "2.10", currency: "CNY")
        try expect(WenQuFailoverState.evaluate(providers: [low]) == .lowBalance, "Low balance legacy wenyuan_pool triggers lowBalance")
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
        try expect(QuotaFormatting.resetDescription(.nan, now: earlier, calendar: calendar) == "重置时间未提供", "NaN reset stays unknown")
        try expect(QuotaFormatting.resetDescription(.infinity, now: earlier, calendar: calendar) == "重置时间未提供", "infinite reset stays unknown")
        try expect(QuotaFormatting.resetDescription(earlier.timeIntervalSince1970 - 5, now: earlier, calendar: calendar) == "已到重置时间 · 等待确认", "past reset waits for confirmation")
        try expect(QuotaFormatting.resetDescription(earlier.timeIntervalSince1970 + 30, now: earlier, calendar: calendar) == "不足 1 分钟后重置", "sub-minute reset stays relative")
        try expect(QuotaFormatting.resetDescription(earlier.timeIntervalSince1970 + 1800, now: earlier, calendar: calendar) == "30 分钟后重置", "minute reset stays relative")
        try expect(QuotaFormatting.resetDescription(earlier.timeIntervalSince1970 + 3 * 3600 + 44 * 60, now: earlier, calendar: calendar) == "3 小时 44 分钟后重置", "hour reset stays relative")
        // 2026-10-25 is the next Sunday, seven days out, exactly like the real Argon reset
        // when read on 2026-10-18 (a Sunday). A weekday-only label read as today/past.
        let nextSunday = calendar.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: 2, minute: 8))!
        try expect(QuotaFormatting.resetDescription(nextSunday.timeIntervalSince1970, now: earlier, calendar: calendar) == "10月25日 02:08 重置", "week-out reset must carry its calendar date")
    }
    func testAgyObservationLifecycle() throws {
        let raw = #"{"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[{"name":"Same","buckets":[{"id":"local","window":"new-cycle","remaining_fraction":0.3},{"id":"local","window":"weekly","disabled":true,"remaining_fraction":1},{"id":"bad","window":"5h","remaining_fraction":true}]}]}}}"#
        let value = try QuotaParsing.agyCommand(Data(raw.utf8), at: now, currentModel: "request-start-A")
        try expect(value.windows.count == 2 && Set(value.windows.map(\.id)).count == 2, "duplicate local IDs retain separate presentation rows")
        try expect(value.windows[0].rawPeriod == "new-cycle" && value.windows[0].windowMinutes == nil, "unknown period stays literal")
        try expect(value.agyIssues?.count == 1 && value.windows[1].disabled == true, "partial and disabled preserved distinctly")
        for reset in ["2030-01-01T00:00:00Zx", "2030-01-01T00:00:00+24:00"] {
            let input: [String: Any] = ["status": "SUCCESS", "num_turns": 0, "command": ["name": "usage", "data": ["groups": [["name": "G", "buckets": [["id": "x", "window": "w", "reset_time": reset]]]]]]]
            let parsed = try QuotaParsing.agyCommand(JSONSerialization.data(withJSONObject: input), at: now)
            try expect(parsed.windows.isEmpty && parsed.agyIssues?.count == 1, "invalid reset cannot be normalized into a measurement")
        }
        var ledger = RefreshLedger(providers: [value])
        try expect(ledger.providers[0].observedAt == nil, "AGY persisted observations are not restored")
        ledger.updateAntigravityModel("latest-B")
        ledger.accept(value, at: now)
        try expect(ledger.providers[0].agyModel == "latest-B" && ledger.providers[0].primary == nil, "late response uses latest selection")
        ledger.updateAntigravityModel(nil)
        ledger.accept(value, at: now)
        try expect(ledger.providers[0].agyModel == nil, "late response cannot revive nil selection")
        let next = now.addingTimeInterval(1)
        let empty = try QuotaParsing.agyCommand(Data(#"{"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[]}}}"#.utf8), at: next)
        ledger.accept(empty, at: next)
        try expect(ledger.providers[0].windows.isEmpty && ledger.failures["agy"] == 0 && ledger.due["agy"] == 1061, "legal empty replaces rows without failure backoff")
        try expect(!ledger.accept(value, at: next), "older observation cannot repopulate a legal empty result")
        ledger.accept(value, at: Date(timeIntervalSince1970: 1121))
        try expect(ledger.providers[0].windows.isEmpty && ledger.providers[0].status == "ERROR", "stale relay cannot repopulate current AGY values")
        ledger.accept(QuotaParsing.unavailable("agy", status: "ERROR", note: "offline"), at: now)
        try expect(ledger.providers[0].windows.isEmpty && ledger.providers[0].observedAt == nil, "unknown account failure never refills old values")
    }
    /// A spend rate must come from balance drops only. A top-up is not negative
    /// consumption, and a single reading must not be reported as a rate.
    func testBalanceSpendSkipsTopUpsAndShortIntervals() throws {
        let day: TimeInterval = 86400
        let start = Date(timeIntervalSince1970: 1_000_000)
        func reading(_ days: Double, _ amount: Double) -> BalanceReading {
            BalanceReading(at: start.timeIntervalSince1970 + days * day, amount: amount)
        }

        try expect(BalanceHistory.spend([reading(0, 10)], at: start.addingTimeInterval(day)) == nil, "one reading is not a rate")
        try expect(BalanceHistory.spend([reading(0, 10), reading(1, 8)], at: start.addingTimeInterval(day))?.amountPerDay ?? 0 == 2, "two readings give a daily rate")

        // 10 -> 8 over a day, then a top-up back to 12: only the first drop counts.
        let withTopUp = [reading(0, 10), reading(1, 8), reading(2, 12)]
        let spend = BalanceHistory.spend(withTopUp, at: start.addingTimeInterval(2 * day))
        try expect(spend?.amountPerDay == 2, "top-up segment must be skipped, not counted as negative spend")
        try expect(spend?.skippedSegments == 1, "the top-up is reported as a skipped segment")

        // Two readings inside the sampling interval cannot prove a daily rate.
        let tooClose = [reading(0, 10), BalanceReading(at: start.timeIntervalSince1970 + 60, amount: 9)]
        try expect(BalanceHistory.spend(tooClose, at: start.addingTimeInterval(day)) == nil, "a short interval is not a rate")

        // Isolates the per-segment guard: a long span made only of short hops must not
        // count any of them, otherwise a burst of rapid readings skews the mean.
        let hops = (0...24).map { BalanceReading(at: start.timeIntervalSince1970 + Double($0) * 3600, amount: 100 - Double($0) * 0.1) }
        try expect(BalanceHistory.spend(hops, at: start.addingTimeInterval(day)) == nil, "short hops are not individually measurable")

        // A flat balance reads as "no movement", never as a confident zero rate.
        let flat = BalanceHistory.spend([reading(0, 10), reading(3, 10)], at: start.addingTimeInterval(3 * day))
        try expect(flat?.isFlat == true, "flat balance is flagged, not silently zero")
        try expect(flat.map { BalanceHistory.spendDescription($0, symbol: "¥") }?.contains("未变动") == true, "flat balance is described as unchanged")

        // Recording repeats within the sampling interval must not inflate the history.
        var history: [BalanceReading] = []
        history = BalanceHistory.appending(history, amount: 10, at: start)
        history = BalanceHistory.appending(history, amount: 10, at: start.addingTimeInterval(600))
        try expect(history.count == 1, "a repeated amount inside the interval is not recorded twice")
        // A cached value followed by a fresh one seconds later is one observation:
        // the newer amount replaces the older instead of becoming a second sample.
        history = BalanceHistory.appending(history, amount: 9.7, at: start.addingTimeInterval(601))
        try expect(history.count == 1 && history.first?.amount == 9.7, "a changed amount inside the interval replaces the stale one")
        history = BalanceHistory.appending(history, amount: 9, at: start.addingTimeInterval(day))
        try expect(history.count == 2, "a changed amount after the interval is recorded")
        // Replacing must not create a zero-length segment that a later read treats as spend:
        // the only measurable drop is the replaced 9.7 down to 9 over roughly a day.
        let clean = BalanceHistory.spend(history, at: start.addingTimeInterval(day))?.amountPerDay ?? -1
        try expect(abs(clean - 0.7) < 0.01, "replaced readings give one clean segment, got \(clean)")
    }

    /// Prints the user-facing spend strings so the copy can be reviewed, not just the math.
    func testBalanceSpendCopy() throws {
        let d: TimeInterval = 86400
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func r(_ days: Double, _ amount: Double) -> BalanceReading { BalanceReading(at: start.timeIntervalSince1970 + days * d, amount: amount) }
        func line(_ readings: [BalanceReading]) -> String {
            guard let s = BalanceHistory.spend(readings, at: start.addingTimeInterval(3 * d)) else { return "观察中" }
            return BalanceHistory.spendDescription(s, symbol: "¥")
        }
        print("copy single: \(line([r(0, 3.41)]))")
        print("copy steady: \(line([r(0, 5), r(2, 4.58)]))")
        print("copy flat:   \(line([r(0, 3.41), r(3, 3.41)]))")
    }

    func testAgySiteEvidence(_ file: String) throws {
        struct Evidence: Decodable {
            let evidenceKind: String
            let agy: ProviderSnapshot
        }
        let evidence = try JSONDecoder().decode(Evidence.self, from: Data(contentsOf: URL(fileURLWithPath: file)))
        try expect(evidence.evidenceKind == "sanitized-native-app-output-not-wire-response", "site evidence must not be represented as wire data")
        let provider = evidence.agy
        guard let observedAt = provider.observedAt else { throw CheckFailure(message: "site observation time missing") }
        let time = Date(timeIntervalSince1970: observedAt)
        let keys = LowQuota.keys(in: QuotaSnapshot(providers: [provider]), at: time).sorted()
        print("SITE_EVIDENCE primary=\(provider.primary?.id ?? "nil") warnings=\(keys)")
        var violations: [String] = []
        if provider.primary != nil { violations.append("unverified legacy AGY selection produces a headline") }
        if !keys.isEmpty { violations.append("unverified AGY applicability/access produces proactive warning candidates") }
        try expect(violations.isEmpty, violations.joined(separator: "; "))
    }
    func testDeepSeekRefreshInvalidation() throws {
        var ledger = RefreshLedger()
        let old = ProviderSnapshot(id: "deepseek", name: "DeepSeek", status: "LIVE", source: "synthetic", observedAt: 1000, balance: "19.00", currency: "CNY")
        ledger.accept(old, at: now)
        ledger.invalidateDeepSeek(at: now)
        ledger.accept(QuotaParsing.unavailable("deepseek", status: "NEEDS_AUTH", note: "synthetic"), at: now)
        try expect(ledger.providers.first { $0.id == "deepseek" }?.balance == nil, "new key failure cannot expose previous account balance")
        var revision = DeepSeekKeyRevision()
        let first = revision.value
        revision.didSave()
        try expect(!revision.accepts(first), "old response invalidated")
        try expect(revision.accepts(revision.value), "current revision accepted")
    }
    func testAgyHeadlineUsesTightestPeriod() throws {
        func agy(_ windows: [QuotaWindow]) -> ProviderSnapshot {
            ProviderSnapshot(id: "agy", name: "Antigravity", status: "LIVE", source: "synthetic", observedAt: now.timeIntervalSince1970, windows: windows)
        }
        func headline(_ snapshot: ProviderSnapshot) throws -> ProviderSnapshot.Headline {
            guard let value = snapshot.agyHeadline(at: now) else { throw CheckFailure(message: "expected an AGY headline") }
            return value
        }
        let five = QuotaWindow(id: "a", label: "Gemini Models · 5 小时", remainingPercent: 64, windowMinutes: 300, resetsAt: now.timeIntervalSince1970 + 600)
        let week = QuotaWindow(id: "b", label: "Gemini Models · 本周", remainingPercent: 34, windowMinutes: 10080, resetsAt: now.timeIntervalSince1970 + 86_400)
        let argon = QuotaWindow(id: "c", label: "Gemini 4 Argon · 本周", remainingPercent: 48, windowMinutes: 10080, resetsAt: now.timeIntervalSince1970 + 86_400)
        let weakest = try headline(agy([five, week, argon]))
        try expect(weakest.value == 34 && weakest.windowMinutes == 10080, "the tightest week bucket is the headline")
        try expect(agy([five, week, argon]).agyWeekly(at: now)?.value == 34, "the weekly pool is the display basis")
        try expect(agy([five, week, argon]).headlineRemaining(at: now) == 34, "the weekly pool drives the rail value")
        let tightFive = QuotaWindow(id: "d", label: "Gemini Models · 5 小时", remainingPercent: 11, windowMinutes: 300, resetsAt: now.timeIntervalSince1970 + 600)
        try expect(agy([tightFive, week]).agyHeadline(at: now)?.value == 11, "a tight short window wins")
        // The rail shows the weekly pool only: a nearly empty 5h window is reported on the
        // detail note but must not silently swap the number's meaning under the same label.
        try expect(agy([tightFive, week]).headlineRemaining(at: now) == 34, "the weekly pool, not the tightest period, feeds the rail")
        try expect(agy([tightFive]).headlineRemaining(at: now) == nil, "no weekly bucket means no weekly basis")
        // Per-period minimum first, then the tighter period: this is not a raw global minimum.
        let healthyFive = QuotaWindow(id: "e", label: "5 小时", remainingPercent: 90, windowMinutes: 300, resetsAt: now.timeIntervalSince1970 + 600)
        let weakFive = QuotaWindow(id: "g", label: "另一组 5 小时", remainingPercent: 40, windowMinutes: 300, resetsAt: now.timeIntervalSince1970 + 600)
        let weakWeek = QuotaWindow(id: "f", label: "本周", remainingPercent: 30, windowMinutes: 10080, resetsAt: now.timeIntervalSince1970 + 86_400)
        let combined = try headline(agy([healthyFive, weakFive, weakWeek]))
        try expect(combined.value == 30 && combined.windowMinutes == 10080, "period minimums are 40 and 30, so the week binds")
        let disabled = QuotaWindow(id: "h", label: "停用", remainingPercent: 0, windowMinutes: 10080, disabled: true)
        let expired = QuotaWindow(id: "i", label: "已过期", remainingPercent: 5, windowMinutes: 10080, resetsAt: now.timeIntervalSince1970 - 1)
        let missing = QuotaWindow(id: "j", label: "缺值", windowMinutes: 10080)
        try expect(agy([five, disabled, expired, missing]).agyHeadline(at: now)?.value == 64, "only usable buckets count")
        try expect(agy([]).agyHeadline(at: now) == nil && agy([]).headlineRemaining(at: now) == nil, "no buckets means no headline")
        try expect(agy([disabled]).agyHeadline(at: now) == nil, "a disabled-only observation has no headline")
        let unknown = QuotaWindow(id: "k", label: "周期未提供", remainingPercent: 20, rawPeriod: "new-cycle")
        try expect(agy([five, unknown]).agyHeadline(at: now)?.label == "周期未提供", "an unknown period can bind")
        let equalFive = QuotaWindow(id: "l", label: "5 小时", remainingPercent: 50, windowMinutes: 300, resetsAt: now.timeIntervalSince1970 + 600)
        let equalWeek = QuotaWindow(id: "m", label: "本周", remainingPercent: 50, windowMinutes: 10080, resetsAt: now.timeIntervalSince1970 + 86_400)
        try expect(agy([equalWeek, equalFive]).agyHeadline(at: now)?.windowMinutes == 300, "ties report the shorter period")
        let codex = ProviderSnapshot(id: "codex", name: "ChatGPT", status: "LIVE", source: "synthetic", observedAt: now.timeIntervalSince1970,
                                     windows: [QuotaWindow(id: "5h", label: "5 小时", remainingPercent: 42, windowMinutes: 300), week])
        try expect(codex.agyHeadline(at: now) == nil && codex.headlineRemaining(at: now) == 42, "non-AGY providers keep their primary window")
        try expect(QuotaFormatting.periodLabel(300) == "5 小时" && QuotaFormatting.periodLabel(10080) == "本周" && QuotaFormatting.periodLabel(2880) == "2 天", "period labels stay short")

        // Model switching after one group hits 0% must unstick the main headline immediately.
        let exhaustedThirdParty = QuotaWindow(id: "agy:1:0", label: "Claude and GPT models · 本周", remainingPercent: 0, windowMinutes: 10080, resetsAt: now.timeIntervalSince1970 + 86_400, bucketID: "3p-weekly", groupName: "Claude and GPT models")
        let geminiWeek = QuotaWindow(id: "agy:0:1", label: "Gemini Models · 本周", remainingPercent: 34, windowMinutes: 10080, resetsAt: now.timeIntervalSince1970 + 86_400, bucketID: "gemini-weekly", groupName: "Gemini Models")
        let geminiFive = QuotaWindow(id: "agy:0:0", label: "Gemini Models · 5 小时", remainingPercent: 64, windowMinutes: 300, resetsAt: now.timeIntervalSince1970 + 600, bucketID: "gemini-5h", groupName: "Gemini Models")
        let argonWeek = QuotaWindow(id: "agy:2:0", label: "Gemini 4 Argon · 本周", remainingPercent: 48, windowMinutes: 10080, resetsAt: now.timeIntervalSince1970 + 86_400, bucketID: "gemini-argon-wtu-weekly", groupName: "Gemini 4 Argon")
        var switched = agy([geminiFive, geminiWeek, exhaustedThirdParty, argonWeek])
        try expect(switched.headlineRemaining(at: now) == 34, "unconfigured model skips exhausted 0% group when other weekly groups remain > 0%")
        switched.updateAntigravityModel("Claude Sonnet 5.5 (High)")
        try expect(switched.headlineRemaining(at: now) == 0, "selected exhausted group accurately shows 0%")
        switched.updateAntigravityModel("Gemini 4 Argon (High)")
        try expect(switched.headlineRemaining(at: now) == 48, "switching terminal model to Argon updates main headline to 48%")
        switched.updateAntigravityModel("Gemini 4 Hydrogen (High)")
        try expect(switched.headlineRemaining(at: now) == 34, "Hydrogen falls back to Gemini Models when no separate Hydrogen group exists, never Argon")
        let hydrogenWeek = QuotaWindow(id: "agy:3:0", label: "Gemini 4 Hydrogen · 本周", remainingPercent: 82, windowMinutes: 10080, resetsAt: now.timeIntervalSince1970 + 86_400, bucketID: "gemini-hydrogen-weekly", groupName: "Gemini 4 Hydrogen")
        var withHydrogenGroup = agy([geminiFive, geminiWeek, exhaustedThirdParty, argonWeek, hydrogenWeek])
        withHydrogenGroup.updateAntigravityModel("Gemini 4 Hydrogen (High)")
        try expect(withHydrogenGroup.headlineRemaining(at: now) == 82, "dedicated Hydrogen group beats generic Gemini Models")
        let allZero = agy([
            QuotaWindow(id: "z1", label: "Gemini Models · 本周", remainingPercent: 0, windowMinutes: 10080, resetsAt: now.timeIntervalSince1970 + 86_400, groupName: "Gemini Models"),
            exhaustedThirdParty
        ])
        try expect(allZero.headlineRemaining(at: now) == 0, "all groups exhausted still shows 0%")
        var fiveHourOnlyGroup = agy([
            QuotaWindow(id: "f1", label: "Gemini Models · 5 小时", remainingPercent: 65, windowMinutes: 300, resetsAt: now.timeIntervalSince1970 + 600, bucketID: "gemini-5h", groupName: "Gemini Models"),
            exhaustedThirdParty
        ])
        fiveHourOnlyGroup.updateAntigravityModel("Gemini 3.8 Flash (High)")
        try expect(fiveHourOnlyGroup.agyDisplayHeadline(at: now)?.windowMinutes == 300 && fiveHourOnlyGroup.headlineRemaining(at: now) == 65, "matched 5h-only group falls back to 5h instead of borrowing another group")

        // Terminal-session model change without updating settings.json: if configured group is 0%
        // and another group starts dropping, RefreshLedger tracks the actively consuming group.
        var ledger = RefreshLedger()
        ledger.updateAntigravityModel("Claude Sonnet 5.5 (High)")
        let obs1 = ProviderSnapshot(id: "agy", name: "Antigravity", status: "LIVE", source: "fixture", observedAt: now.timeIntervalSince1970 - 5, windows: [
            QuotaWindow(id: "agy:0:0", label: "Gemini Models · 本周", remainingPercent: 64, windowMinutes: 10080, resetsAt: now.timeIntervalSince1970 + 86_400, bucketID: "gemini-weekly", groupName: "Gemini Models"),
            exhaustedThirdParty
        ])
        var firstObservation = obs1
        firstObservation.updateAntigravityModel("Claude Sonnet 5.5 (High)")
        ledger.accept(firstObservation, at: now)
        try expect(ledger.providers.first { $0.id == "agy" }?.headlineRemaining(at: now) == 0, "before any other group drops, configured 0% group stays 0%")
        let later = now.addingTimeInterval(30)
        var obs2 = ProviderSnapshot(id: "agy", name: "Antigravity", status: "LIVE", source: "fixture", observedAt: later.timeIntervalSince1970 - 2, windows: [
            QuotaWindow(id: "agy:0:0", label: "Gemini Models · 本周", remainingPercent: 61, windowMinutes: 10080, resetsAt: now.timeIntervalSince1970 + 86_400, bucketID: "gemini-weekly", groupName: "Gemini Models"),
            exhaustedThirdParty
        ])
        obs2.updateAntigravityModel("Claude Sonnet 5.5 (High)")
        ledger.accept(obs2, at: later)
        let selected = ledger.providers.first { $0.id == "agy" }?.agyDisplayHeadline(at: later)
        try expect(selected?.value == 61 && selected?.basis == .observedChange && selected?.matchedGroup == "Gemini Models", "a comparable drop selects the observed group with its provenance")
        let muchLater = later.addingTimeInterval(30)
        try expect(!ledger.accept(obs2, at: muchLater), "same-timestamp replay is not a new observation")
        let evidenceExpired = later.addingTimeInterval(119)
        try expect(ledger.providers.first { $0.id == "agy" }?.agyDisplayHeadline(at: evidenceExpired)?.basis == .configured, "replay cannot renew inference past the original evidence deadline")
        ledger.updateAntigravityModel("Gemini 4 Argon (High)")
        try expect(ledger.providers.first { $0.id == "agy" }?.inferredAgyGroup == nil, "explicit model change clears inferred group")
    }
    func testAgyRejectsCrossResetInference() throws {
        func observation(time: Double, other: Double, reset: Double) -> ProviderSnapshot {
            var snapshot = ProviderSnapshot(id: "agy", name: "Antigravity", status: "LIVE", source: "fixture", observedAt: time, windows: [
                QuotaWindow(id: "agy:0:0", label: "Claude and GPT models", remainingPercent: 0, windowMinutes: 10080, resetsAt: 9000, bucketID: "third", groupName: "Claude and GPT models"),
                QuotaWindow(id: "agy:1:0", label: "Gemini Models", remainingPercent: other, windowMinutes: 10080, resetsAt: reset, bucketID: "gemini", groupName: "Gemini Models")
            ])
            snapshot.updateAntigravityModel("Claude Sonnet")
            return snapshot
        }
        var ledger = RefreshLedger()
        ledger.updateAntigravityModel("Claude Sonnet")
        ledger.accept(observation(time: 1000, other: 64, reset: 9000), at: now)
        ledger.accept(observation(time: 1030, other: 61, reset: 9100), at: now.addingTimeInterval(30))
        try expect(ledger.providers.first { $0.id == "agy" }?.headlineRemaining(at: now.addingTimeInterval(30)) == 0, "AGY: changed reset cannot select a different group")
        let later = now.addingTimeInterval(30)
        var staleContext = RefreshLedger()
        staleContext.updateAntigravityModel("Claude Sonnet")
        var previous = observation(time: 1000, other: 64, reset: 9000)
        previous.updateAntigravityModel("Gemini 4 Argon")
        var current = observation(time: 1030, other: 61, reset: 9000)
        current.updateAntigravityModel("Claude Sonnet")
        staleContext.accept(previous, at: now)
        staleContext.accept(current, at: later)
        try expect(staleContext.providers.first { $0.id == "agy" }?.headlineRemaining(at: later) == 0, "AGY: response from previous model cannot seed inference for the current model")

        var competing = RefreshLedger()
        competing.updateAntigravityModel("Claude Sonnet")
        previous.updateAntigravityModel("Claude Sonnet")
        let argon = QuotaWindow(id: "agy:2:0", label: "Argon", remainingPercent: 1, windowMinutes: 10080, resetsAt: 9000,
                                bucketID: "argon-week", groupName: "Gemini 4 Argon")
        previous.windows.append(argon)
        var exhausted = argon
        exhausted.remainingPercent = 0
        current.windows.append(exhausted)
        competing.accept(previous, at: now)
        competing.accept(current, at: later)
        try expect(competing.providers.first { $0.id == "agy" }?.headlineRemaining(at: later) == 0, "AGY: a second dropping group still counts when it reaches zero")
    }
    func testDeepSeekTopUpIsNotFlat() throws {
        let samples = [BalanceReading(at: 1000, amount: 10), BalanceReading(at: 87400, amount: 20)]
        try expect(BalanceHistory.spend(samples, at: Date(timeIntervalSince1970: 87400)) == nil,
                   "DeepSeek: a top-up alone is not an unchanged balance")
    }
    func testDeepSeekSeriesIsolation() throws {
        let scope = UUID()
        let tomorrow = now.addingTimeInterval(86400)
        func balance(_ amount: String, at time: Date, currency: String = "CNY") throws -> ProviderSnapshot {
            try QuotaParsing.deepseek(Data("{\"balance_infos\":[{\"currency\":\"\(currency)\",\"total_balance\":\"\(amount)\"}]}".utf8), at: time)
        }
        let first = try balance("10", at: now)
        let later = try balance("8", at: tomorrow)
        guard let series = DeepSeekBalanceSeries.recording(first, accepted: true, scope: scope, previous: nil, at: now) else {
            throw CheckFailure(message: "first fresh observation must start a series")
        }
        try expect(series.spend(at: now) == nil, "one authentic sample is not a trend")
        let restored = try JSONDecoder().decode(DeepSeekBalanceSeries.self, from: JSONEncoder().encode(series))
        let updated = DeepSeekBalanceSeries.recording(later, accepted: true, scope: scope, previous: restored, at: tomorrow.addingTimeInterval(60))
        try expect(updated?.spend(at: tomorrow)?.amountPerDay == 2, "matched history uses observation time, not save time")
        try expect(DeepSeekBalanceSeries.recording(later, accepted: false, scope: scope, previous: restored, at: tomorrow) == nil, "ledger rejection never records")
        try expect(DeepSeekBalanceSeries.recording(later, accepted: true, scope: scope, previous: updated, at: tomorrow) == nil, "repeated response never records")
        try expect(DeepSeekBalanceSeries.recording(first, accepted: true, scope: scope, previous: restored, at: tomorrow) == nil, "stale response never records")
        var retained = later
        retained.refreshIssue = "offline"
        try expect(DeepSeekBalanceSeries.recording(retained, accepted: true, scope: scope, previous: restored, at: tomorrow) == nil, "retained LIVE snapshot after error never records")
        retained = later; retained.id = "codex"
        try expect(DeepSeekBalanceSeries.recording(retained, accepted: true, scope: scope, previous: restored, at: tomorrow) == nil, "unrelated completions never record")
        let changed = DeepSeekBalanceSeries.recording(later, accepted: true, scope: UUID(), previous: restored, at: tomorrow)
        let usd = try balance("8", at: tomorrow, currency: "USD")
        let changedCurrency = DeepSeekBalanceSeries.recording(usd, accepted: true, scope: scope, previous: restored, at: tomorrow)
        try expect(changed != nil && changedCurrency != nil && changed?.spend(at: tomorrow) == nil && changedCurrency?.spend(at: tomorrow) == nil, "credential and currency changes start a new series")
        let legacy = try JSONEncoder().encode([BalanceReading(at: 1000, amount: 10)])
        try expect((try? JSONDecoder().decode(DeepSeekBalanceSeries.self, from: legacy)) == nil, "legacy unscoped history cannot be restored")
    }
    func testAgyMultiAccountSnapshotCodable() throws {
        var snap = ProviderSnapshot(id: "agy", name: "Antigravity", status: "LIVE", source: "Antigravity CLI", observedAt: 1000, windows: [
            QuotaWindow(id: "agy:0:0", label: "Gemini · 本周", remainingPercent: 90, windowMinutes: 10080)
        ])
        snap.agyActiveAccount = "account2"
        snap.agyFailoverNote = "已自动切换至 account2 · default 冷却中，预计 10m 后恢复"
        snap.agyAccounts = [
            AgyAccountSnapshot(id: "default", status: "LIVE", source: "Antigravity CLI", observedAt: 1000, windows: [
                QuotaWindow(id: "agy:0:0", label: "Gemini · 本周", remainingPercent: 0, windowMinutes: 10080)
            ], cooldownUntil: 1600, isActive: false),
            AgyAccountSnapshot(id: "account2", status: "LIVE", source: "Antigravity CLI", observedAt: 1000, windows: [
                QuotaWindow(id: "agy:0:0", label: "Gemini · 本周", remainingPercent: 90, windowMinutes: 10080)
            ], cooldownUntil: nil, isActive: true)
        ]
        let encoded = try JSONEncoder().encode(snap)
        let decoded = try JSONDecoder().decode(ProviderSnapshot.self, from: encoded)
        try expect(decoded.agyActiveAccount == "account2", "agyActiveAccount should round-trip")
        try expect(decoded.agyAccounts?.count == 2, "agyAccounts count should round-trip")
        try expect(decoded.agyAccounts?.last?.isActive == true, "active flag should round-trip")
        try expect(decoded.agyFailoverNote?.contains("account2") == true, "failover note should round-trip")
    }
    // Real shape from an account that never used its Claude/GPT group (2026-11-24).
    func testAgyUntouchedGroupStaysVisible() throws {
        let raw = #"{"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.72,"reset_time":"1970-01-08T00:00:00Z"}]},{"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","window":"weekly","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"},{"id":"3p-5h","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}]}]}}}"#
        let agy = try QuotaParsing.agyCommand(Data(raw.utf8), at: now)
        try expect(agy.agyIssues?.isEmpty == true, "epoch-0 reset is not an invalid record")
        let third = agy.windows.filter { $0.groupName == "Claude and GPT models" }
        try expect(third.count == 2, "Claude/GPT rows must be kept")
        try expect(third.allSatisfy { $0.resetsAt == nil && $0.usableRemaining(at: now) == 100 }, "untouched window is fully usable with no reset")
        try expect(agy.freshness(at: now) == "LIVE", "an untouched window must not mark AGY reset-pending")
        try expect(agy.agyThirdPartyWeekly?.bucketID == "3p-weekly" && agy.agyThirdPartyWeekly?.usableRemaining(at: now) == 100, "Claude/GPT weekly row is found for the always-on line")
        try expect(ProviderSnapshot.agyThirdPartyWeekly(in: agy.windows.filter { $0.groupName == "Gemini Models" }) == nil, "Gemini is never reported as Claude/GPT")
    }
    // A cooldown of one model on the preferred account must not swap the account shown.
    func testAgyPreferredAccountIsShown() throws {
        let order = ["default", "account2"]
        try expect(AgyAccountRouting.activeAccount(ordered: order) == "default", "preferred account is first in bridge order")
        let cooling = ["default": ["gemini-4-hydrogen-medium": 1600.0], "account2": [:]]
        let note = AgyAccountRouting.note(active: "default", ordered: order, cooling: cooling, at: 1000)
        try expect(note.contains("gemini-4-hydrogen-medium") && note.contains("改用 account2"), "note names the cooling model and its route")
        try expect(AgyAccountRouting.note(active: "default", ordered: order, cooling: ["default": ["m": 900]], at: 1000).contains("冷却中") == false, "expired cooldown is ignored")

        var snap = ProviderSnapshot(id: "agy", name: "Antigravity", status: "LIVE", source: "Antigravity CLI", observedAt: 1000, windows: [
            QuotaWindow(id: "agy:0:0", label: "Gemini · 本周", remainingPercent: 72, windowMinutes: 10080)
        ])
        snap.agyObservation = true
        snap.agyActiveAccount = "account2"
        snap.agyAccounts = [
            AgyAccountSnapshot(id: "default", status: "LIVE", source: "Antigravity CLI", observedAt: 999, windows: [
                QuotaWindow(id: "agy:0:0", label: "Gemini · 本周", remainingPercent: 0, windowMinutes: 10080),
                QuotaWindow(id: "agy:1:0", label: "Claude and GPT models · 本周", remainingPercent: 80, windowMinutes: 10080)
            ], coolingModels: ["gemini-4-hydrogen-medium": 1600]),
            AgyAccountSnapshot(id: "account2", status: "LIVE", source: "Antigravity CLI", observedAt: 1000, windows: [
                QuotaWindow(id: "agy:0:0", label: "Gemini · 本周", remainingPercent: 72, windowMinutes: 10080)
            ], isActive: true)
        ]
        var ledger = RefreshLedger()
        try expect(ledger.accept(snap, at: now), "multi-account snapshot accepted")
        try expect(ledger.preferAgyAccount("default", at: now), "switch applies from rows already read")
        let shown = ledger.providers.first { $0.id == "agy" }!
        try expect(shown.agyActiveAccount == "default" && shown.windows.count == 2, "top-level rows follow the chosen account")
        try expect(shown.agyAccounts?.first(where: { $0.id == "default" })?.isActive == true, "chosen account marked active")
        try expect(shown.agyFailoverNote?.contains("改用 account2") == true, "note explains per-model fallback")
        try expect(ledger.ready(at: now).contains("agy"), "switch schedules a fresh read")
    }

    func testAgySharedSnapshotAndRotationSummary() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rex-quota-p2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let env: [String: String] = [
            "CLHUB_AGY_PREFERRED_FILE": dir.appendingPathComponent("preferred_account").path,
            "CLHUB_AGY_SNAPSHOT_FILE": dir.appendingPathComponent("usage-snapshot.json").path,
            "CLHUB_AGY_META_FILE": dir.appendingPathComponent("agy_accounts_meta.json").path,
            "CLHUB_AGY_ROTATION_RULES_FILE": dir.appendingPathComponent("rotation-rules.json").path,
            "CLHUB_AGY_ROTATION_AUDIT_FILE": dir.appendingPathComponent("rotation-audit.json").path
        ]

        // 1. Metadata read
        let metaJSON = #"{"version":1,"accounts":{"default":{"note":"主号","disabled":false},"account2":{"note":"备用号","disabled":false},"account3":{"note":"暂停","disabled":true}}}"#
        try Data(metaJSON.utf8).write(to: URL(fileURLWithPath: env["CLHUB_AGY_META_FILE"]!))
        let meta = AntigravitySharedState.readAccountMeta(environment: env)
        try expect(meta["account2"]?.note == "备用号" && meta["account3"]?.disabled == true, "account metadata decoded")

        // 2. Unified snapshot write (schema_version=1, 0600 permissions, buckets compatible with clhub)
        let accounts: [AgyAccountSnapshot] = [
            AgyAccountSnapshot(id: "default", status: "LIVE", source: "Antigravity CLI", observedAt: now.timeIntervalSince1970, windows: [
                QuotaWindow(id: "agy:0:0", label: "Gemini · 5 小时", remainingPercent: 12, windowMinutes: 300, resetsAt: now.timeIntervalSince1970 + 3600, rawPeriod: "5h", bucketID: "gemini-5h", groupName: "Gemini"),
                QuotaWindow(id: "agy:0:1", label: "Gemini · 本周", remainingPercent: 48, windowMinutes: 10080, resetsAt: now.timeIntervalSince1970 + 86400, rawPeriod: "weekly", bucketID: "gemini-weekly", groupName: "Gemini")
            ], isActive: true, labelNote: "主号", disabled: false),
            AgyAccountSnapshot(id: "account2", status: "LIVE", source: "Antigravity CLI", observedAt: now.timeIntervalSince1970, windows: [
                QuotaWindow(id: "agy:0:0", label: "Gemini · 5 小时", remainingPercent: 86, windowMinutes: 300, resetsAt: now.timeIntervalSince1970 + 3600, rawPeriod: "5h", bucketID: "gemini-5h", groupName: "Gemini"),
                QuotaWindow(id: "agy:0:1", label: "Gemini · 本周", remainingPercent: 92, windowMinutes: 10080, resetsAt: now.timeIntervalSince1970 + 86400, rawPeriod: "weekly", bucketID: "gemini-weekly", groupName: "Gemini")
            ], isActive: false, labelNote: "备用号", disabled: false),
            AgyAccountSnapshot(id: "account3", status: "LIVE", source: "Antigravity CLI", observedAt: now.timeIntervalSince1970, windows: [
                QuotaWindow(id: "agy:0:0", label: "Gemini · 5 小时", remainingPercent: 99, windowMinutes: 300, resetsAt: now.timeIntervalSince1970 + 3600, rawPeriod: "5h", bucketID: "gemini-5h", groupName: "Gemini")
            ], isActive: false, labelNote: "暂停", disabled: true)
        ]
        AntigravitySharedState.writeUnifiedSnapshot(accounts: accounts, preferred: "default", now: now, environment: env)
        let snapURL = URL(fileURLWithPath: env["CLHUB_AGY_SNAPSHOT_FILE"]!)
        let attrs = try FileManager.default.attributesOfItem(atPath: snapURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        try expect(perms == 0o600, "usage-snapshot.json must be mode 0600")
        let snapObj = try JSONSerialization.jsonObject(with: Data(contentsOf: snapURL)) as? [String: Any]
        try expect((snapObj?["schema_version"] as? Int) == 1 && (snapObj?["preferred"] as? String) == "default", "snapshot header matches clhub schema")
        let accsObj = snapObj?["accounts"] as? [String: Any]
        let acc2Obj = accsObj?["account2"] as? [String: Any]
        try expect((acc2Obj?["gemini_5h_pct"] as? Int) == 86 && (acc2Obj?["note"] as? String) == "备用号", "snapshot account fields match clhub schema")

        // 3. Rotation summary recommends account2 (skipping disabled account3) + reads last audit swap
        let rulesJSON = #"{"schema_version":1,"rules":[{"id":"gemini-low-watermark","enabled":true,"group":"gemini","window":"any","trigger_remaining_lte":15,"target_remaining_gte":25,"selector":"fullest","mode":"confirm","guards":{"min_margin_pct":10}}]}"#
        let auditJSON = #"{"schema_version":1,"entries":[{"timestamp":1700000000,"rule_id":"gemini-low-watermark","from_account":"account2","to_account":"default","outcome":"swapped"}]}"#
        try Data(rulesJSON.utf8).write(to: URL(fileURLWithPath: env["CLHUB_AGY_ROTATION_RULES_FILE"]!))
        try Data(auditJSON.utf8).write(to: URL(fileURLWithPath: env["CLHUB_AGY_ROTATION_AUDIT_FILE"]!))

        let rot = AntigravitySharedState.readRotationSummary(accounts: accounts, activeID: "default", now: now, environment: env)
        try expect(rot?.mode == "confirm" && rot?.thresholdPct == 15, "rotation rule mode and threshold parsed")
        try expect(rot?.suggestedTarget == "account2", "rotation skips disabled account3 and suggests account2")
        try expect(rot?.lastSwapText?.contains("account2 → default") == true, "last swap audit formatted")

        // 4. Switching preferred account also updates usage-snapshot.json preferred field
        try AntigravityAccountControl.setPreferredAccount("account2", environment: env)
        let updatedObj = try JSONSerialization.jsonObject(with: Data(contentsOf: snapURL)) as? [String: Any]
        try expect((updatedObj?["preferred"] as? String) == "account2", "setPreferredAccount keeps snapshot preferred in sync")

        // 5. Transient ERROR read must not wipe existing valid buckets in usage-snapshot.json
        let transientErrAccounts: [AgyAccountSnapshot] = [
            AgyAccountSnapshot(id: "default", status: "ERROR", source: "Antigravity CLI", observedAt: now.timeIntervalSince1970 + 60, note: "502", windows: [], isActive: false, labelNote: "主号", disabled: false),
            AgyAccountSnapshot(id: "account2", status: "ERROR", source: "Antigravity CLI", observedAt: now.timeIntervalSince1970 + 60, note: "502", windows: [], isActive: true, labelNote: "备用号", disabled: false)
        ]
        AntigravitySharedState.writeUnifiedSnapshot(accounts: transientErrAccounts, preferred: "account2", now: now.addingTimeInterval(60), environment: env)
        let afterErrObj = try JSONSerialization.jsonObject(with: Data(contentsOf: snapURL)) as? [String: Any]
        let afterErrAccs = afterErrObj?["accounts"] as? [String: Any]
        let afterErrAcc2 = afterErrAccs?["account2"] as? [String: Any]
        try expect((afterErrAcc2?["gemini_5h_pct"] as? Int) == 86, "transient ERROR preserves previously cached buckets in usage-snapshot.json")
    }

    func testAgySameAccountTransientFailureRetentionAndBackoff() throws {
        var live = try QuotaParsing.agyCommand(Data(#"{"status":"SUCCESS","num_turns":0,"command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","window":"5h","remaining_fraction":0.8,"reset_time":"1970-01-01T02:00:00Z"},{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.5,"reset_time":"1970-01-02T00:00:00Z"}]}]}}}"#.utf8), at: now)
        live.agyActiveAccount = "default"
        var ledger = RefreshLedger(providers: [live])
        try expect(ledger.accept(live, at: now), "initial live AGY observation accepted")

        // 1. Transient ERROR on same known account retains previous values + marks STALE, with backoff capped at 120s
        var err1 = QuotaParsing.unavailable("agy", status: "ERROR", note: "上游 502")
        err1.agyActiveAccount = "default"
        let t1 = now.addingTimeInterval(60)
        try expect(!ledger.accept(err1, at: t1), "first transient AGY failure rejected")
        try expect(ledger.providers[0].windows.count == 2 && ledger.providers[0].refreshIssue == "上游 502", "same-account transient failure retains last valid rows")
        try expect(ledger.providers[0].freshness(at: t1) == "STALE", "retained AGY failure renders STALE")
        try expect(ledger.due["agy"] == t1.timeIntervalSince1970 + 60, "first AGY backoff is 60s")

        let t2 = t1.addingTimeInterval(60)
        _ = ledger.accept(err1, at: t2)
        try expect(ledger.due["agy"] == t2.timeIntervalSince1970 + 120, "second AGY backoff is 120s")

        let t3 = t2.addingTimeInterval(120)
        _ = ledger.accept(err1, at: t3)
        try expect(ledger.due["agy"] == t3.timeIntervalSince1970 + 120, "third AGY backoff stays capped at 120s")
        try expect(ledger.providers[0].windows.count == 2, "still retains values within 30m window")

        // 2. Outage beyond 30 minutes clears stale values
        let tLate = now.addingTimeInterval(1801)
        _ = ledger.accept(err1, at: tLate)
        try expect(ledger.providers[0].windows.isEmpty && ledger.providers[0].status == "ERROR", "long outage (>30m) clears old AGY values")

        // 3. Re-seed live, then verify account switch / unknown account / NEEDS_AUTH all clear immediately
        var live2 = live
        live2.observedAt = tLate.timeIntervalSince1970 + 10
        live2.agyActiveAccount = "default"
        try expect(ledger.accept(live2, at: tLate.addingTimeInterval(10)), "recovery after outage accepted")

        var otherAcctErr = QuotaParsing.unavailable("agy", status: "ERROR", note: "502")
        otherAcctErr.agyActiveAccount = "account2"
        _ = ledger.accept(otherAcctErr, at: tLate.addingTimeInterval(70))
        try expect(ledger.providers[0].windows.isEmpty, "different account failure never retains previous account values")

        var live3 = live
        live3.observedAt = tLate.timeIntervalSince1970 + 80
        live3.agyActiveAccount = "default"
        try expect(ledger.accept(live3, at: tLate.addingTimeInterval(80)), "re-seeded live")

        var authErr = QuotaParsing.unavailable("agy", status: "NEEDS_AUTH", note: "需要重新登录")
        authErr.agyActiveAccount = "default"
        _ = ledger.accept(authErr, at: tLate.addingTimeInterval(140))
        try expect(ledger.providers[0].windows.isEmpty && ledger.due["agy"] == tLate.timeIntervalSince1970 + 140 + 600, "NEEDS_AUTH clears immediately and backs off 600s")
    }

    static func main() async throws {
        let checks = QuotaTests()
        let arguments = CommandLine.arguments
        if arguments.contains("--agy-regression") {
            do { try checks.testAgyRejectsCrossResetInference() }
            catch let error as CheckFailure { print("FAIL: \(error.message)"); exit(1) }
            return
        }
        if arguments.contains("--deepseek-regression") {
            do { try checks.testDeepSeekTopUpIsNotFlat() }
            catch let error as CheckFailure { print("FAIL: \(error.message)"); exit(1) }
            return
        }
        if arguments.contains("--usage-regression") {
            do {
                try checks.testLocalUsageAndBurnRate()
                print("PASS: local usage SQLite store, 7 adapters (Claude/Codex/Gemini/DSH/OpenCode/GrokBuild/GrokBot), Burn Rate & Spike Attribution.")
            } catch let error as CheckFailure {
                print("FAIL: \(error.message)")
                exit(1)
            }
            return
        }
        if arguments.contains("--kernel-regression") {
            do {
                try await checks.testKernelDiscoveryAndSidecarContract()
                print("PASS: KernelDiscoveryClient loopback guard, Schema v2 HUD snapshot decode, ProviderSnapshot bridge, sidecar fallback, schema downgrade guard, and live clhub upgrade handoff.")
            } catch let error as CheckFailure {
                print("FAIL: \(error.message)")
                exit(1)
            }
            return
        }
        if let index = arguments.firstIndex(of: "--agy-parity"), arguments.indices.contains(index + 1) {
            let data = try Data(contentsOf: URL(fileURLWithPath: arguments[index + 1]))
            do {
                let value = arguments.contains("--relay") ? try QuotaParsing.agyRelay(data, at: checks.now) : try QuotaParsing.agyCommand(data, at: checks.now)
                let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
                print(String(decoding: try encoder.encode(value), as: UTF8.self))
            } catch is QuotaFailure { print("{\"rejected\":true}") }
            return
        }
        if let index = arguments.firstIndex(of: "--agy-site-evidence") {
            guard arguments.indices.contains(index + 1) else { throw CheckFailure(message: "fixture path required") }
            do {
                try checks.testAgySiteEvidence(arguments[index + 1])
                print("AGY site-evidence check passed (not a historical incident reproduction).")
            } catch let error as CheckFailure {
                print("FAIL: \(error.message)")
                exit(1)
            }
            return
        }
        try checks.testExpiredWindowNeverInventsFullAllowance()
        try checks.testMissingOrInvalidValueIsNotZeroOrOneHundred()
        try checks.testFiveHourChosenByDurationNotPosition()
        try checks.testFreshnessNeedsAFailedReadOrAFutureTime()
        try checks.testCurrencyCannotBeConfusedWithAllowance()
        try checks.testBalanceSpendSkipsTopUpsAndShortIntervals()
        try checks.testBalanceSpendCopy()
        try checks.testNativeParsers()
        try checks.testAgyGemini4ArgonGroup()
        try checks.testAgyObservationLifecycle()
        try checks.testIndependentBucketRaisesLowQuota()
        try checks.testProviderLinks()
        try checks.testAgyHeadlineUsesTightestPeriod()
        try checks.testDeepSeekRefreshInvalidation()
        try checks.testDeepSeekSeriesIsolation()
        try checks.testDeepSeekTopUpIsNotFlat()
        try checks.testAgyRejectsCrossResetInference()
        try checks.testResetDescriptionBeyondADayCarriesDate()
        try checks.testUpdateManifest()
        try checks.testRefreshLedger()
        try checks.testDockingAndWarnings()
        try await checks.testTransport()
        try checks.testAgyMultiAccountSnapshotCodable()
        try checks.testAgyUntouchedGroupStaysVisible()
        try checks.testAgyPreferredAccountIsShown()
        try checks.testAgySharedSnapshotAndRotationSummary()
        try checks.testAgySameAccountTransientFailureRetentionAndBackoff()
        try checks.testRegressionBugs1A3A3B()
        try checks.testLocalUsageAndBurnRate()
        try await checks.testKernelDiscoveryAndSidecarContract()
        print("30 Swift check groups passed (domain, parsers, AGY overview/lifecycle/multi-account/shared-snapshot/rotation/transient-retention, untouched groups, preferred account and inference, provider links, DeepSeek key flow and scoped balance history, reset format, updates, ledger, warnings, child transport, local usage store/7 adapters/burn rate/spike attribution, kernel discovery & readonly sidecar contract).")
    }
}
