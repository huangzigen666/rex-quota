import Foundation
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
    static func main() async throws {
        let checks = QuotaTests()
        try checks.testExpiredWindowNeverInventsFullAllowance()
        try checks.testMissingOrInvalidValueIsNotZeroOrOneHundred()
        try checks.testFiveHourChosenByDurationNotPosition()
        try checks.testSnapshotBecomesStaleEvenWithoutUIRefresh()
        try checks.testCurrencyCannotBeConfusedWithAllowance()
        try checks.testNativeParsers()
        try checks.testRefreshLedger()
        try await checks.testTransport()
        print("8 Swift check groups passed (domain, native parsers, refresh ledger, real child transport).")
    }
}
