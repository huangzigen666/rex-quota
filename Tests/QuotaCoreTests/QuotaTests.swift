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
    static func main() throws {
        let checks = QuotaTests()
        try checks.testExpiredWindowNeverInventsFullAllowance()
        try checks.testMissingOrInvalidValueIsNotZeroOrOneHundred()
        try checks.testFiveHourChosenByDurationNotPosition()
        try checks.testSnapshotBecomesStaleEvenWithoutUIRefresh()
        try checks.testCurrencyCannotBeConfusedWithAllowance()
        print("5 Swift domain checks passed.")
    }
}
