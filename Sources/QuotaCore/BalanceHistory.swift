import Foundation

/// One recorded DeepSeek balance reading.
public struct BalanceReading: Codable, Equatable, Sendable {
    public var at: Double
    public var amount: Double
    public init(at: Double, amount: Double) {
        self.at = at
        self.amount = amount
    }
}

/// A spend estimate derived from consecutive balance readings.
///
/// Balance movements are the only spend evidence this app has: the official
/// balance endpoint reports a total, never tokens or per-request cost. A top-up
/// raises the balance, and that segment carries no spend information, so it is
/// skipped instead of being read as negative consumption.
public struct BalanceSpend: Equatable, Sendable {
    public var amountPerDay: Double
    public var observedDays: Double
    public var readingCount: Int
    /// Readings dropped because the balance rose are not evidence of zero use.
    public var skippedSegments: Int
    /// A balance that did not move cannot distinguish "no usage" from "not read".
    public var isFlat: Bool

    public init(amountPerDay: Double, observedDays: Double, readingCount: Int, skippedSegments: Int, isFlat: Bool) {
        self.amountPerDay = amountPerDay
        self.observedDays = observedDays
        self.readingCount = readingCount
        self.skippedSegments = skippedSegments
        self.isFlat = isFlat
    }
}

/// Local history is scoped by a random credential revision, never by a secret.
public struct DeepSeekBalanceSeries: Codable, Equatable, Sendable {
    private let schema = 1
    public let scope: UUID
    public let currency: String
    private var readings: [BalanceReading]
    private var lastObservedAt: Double

    private enum CodingKeys: String, CodingKey { case schema, scope, currency, readings, lastObservedAt }
    public init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        let version = try data.decode(Int.self, forKey: .schema)
        guard version == 1 else { throw QuotaFailure.invalidResponse }
        scope = try data.decode(UUID.self, forKey: .scope)
        currency = try data.decode(String.self, forKey: .currency)
        readings = try data.decode([BalanceReading].self, forKey: .readings)
        lastObservedAt = try data.decode(Double.self, forKey: .lastObservedAt)
        guard ["CNY", "USD"].contains(currency), lastObservedAt.isFinite, readings.count <= 128,
              readings.allSatisfy({ $0.at.isFinite && $0.at > 0 && $0.at <= lastObservedAt && $0.amount.isFinite && $0.amount >= 0 }),
              zip(readings, readings.dropFirst()).allSatisfy({ $0.at < $1.at }) else { throw QuotaFailure.invalidResponse }
    }

    private init(scope: UUID, currency: String) {
        self.scope = scope; self.currency = currency; readings = []; lastObservedAt = 0
    }

    public static func recording(_ result: ProviderSnapshot, accepted: Bool, scope: UUID,
                                 previous: Self?, at now: Date) -> Self? {
        let time = now.timeIntervalSince1970
        guard accepted, result.id == "deepseek", result.status == "LIVE", result.source == "GET /user/balance",
              result.refreshIssue == nil, let observed = result.observedAt, observed > 0, observed <= time, time - observed <= 120,
              let currency = result.currency, ["CNY", "USD"].contains(currency),
              let raw = result.balance, let amount = Double(raw), amount.isFinite, amount >= 0 else { return nil }
        var series = previous.flatMap { $0.scope == scope && $0.currency == currency ? $0 : nil }
            ?? Self(scope: scope, currency: currency)
        guard observed > series.lastObservedAt else { return nil }
        series.readings = BalanceHistory.appending(series.readings, amount: amount, at: Date(timeIntervalSince1970: observed))
        series.lastObservedAt = observed
        return series
    }

    public func spend(at now: Date) -> BalanceSpend? {
        let cutoff = now.timeIntervalSince1970 - BalanceHistory.retention
        return BalanceHistory.spend(readings.filter { $0.at >= cutoff }, at: now)
    }
}

public enum BalanceHistory {
    /// Keep a bounded window so the file cannot grow without limit on a long-running app.
    public static let retention: TimeInterval = 30 * 24 * 60 * 60
    /// Below this interval a single dip (for example a refunded failed call) dominates the mean.
    public static let minimumSampleInterval: TimeInterval = 6 * 60 * 60

    /// Append a reading, replacing (not stacking) a previous reading that falls
    /// inside the sampling interval. Two refreshes seconds apart — a cached value
    /// followed by a fresh one — are one observation, not two samples.
    public static func appending(_ readings: [BalanceReading], amount: Double, at now: Date,
                                 minimumInterval: TimeInterval = minimumSampleInterval,
                                 retention: TimeInterval = retention) -> [BalanceReading] {
        guard amount.isFinite, amount >= 0 else { return readings }
        var kept = readings.filter { $0.at <= now.timeIntervalSince1970 && $0.amount.isFinite && $0.amount >= 0 }
        kept.sort { $0.at < $1.at }
        if let last = kept.last, now.timeIntervalSince1970 - last.at < minimumInterval {
            if last.amount == amount { return trimming(kept, at: now, retention: retention) }
            kept.removeLast()
        }
        kept.append(BalanceReading(at: now.timeIntervalSince1970, amount: amount))
        return trimming(kept, at: now, retention: retention)
    }

    private static func trimming(_ readings: [BalanceReading], at now: Date, retention: TimeInterval) -> [BalanceReading] {
        let cutoff = now.timeIntervalSince1970 - retention
        return readings.filter { $0.at >= cutoff }
    }

    /// Spend per day over the observed window. Returns nil while every segment is
    /// either a top-up or too short to measure, so the UI can say "观察中" instead
    /// of inventing a rate.
    public static func spend(_ readings: [BalanceReading], at now: Date,
                             minimumInterval: TimeInterval = minimumSampleInterval) -> BalanceSpend? {
        let sorted = readings.filter { $0.at <= now.timeIntervalSince1970 && $0.amount.isFinite && $0.amount >= 0 }.sorted { $0.at < $1.at }
        guard sorted.count >= 2, let first = sorted.first, let last = sorted.last else { return nil }
        var spend: Double = 0
        var spendSeconds: TimeInterval = 0
        var observedSeconds: TimeInterval = 0
        var skipped = 0
        var counted = 0
        for (previous, current) in zip(sorted, sorted.dropFirst()) {
            let delta = current.at - previous.at
            guard delta >= minimumInterval else { continue }
            observedSeconds += delta
            let drop = previous.amount - current.amount
            if drop > 0 {
                spend += drop
                spendSeconds += delta
                counted += 1
            } else if drop < 0 {
                skipped += 1
                observedSeconds -= delta
            }
        }
        // A top-up alone does not establish an unchanged balance.
        guard observedSeconds >= minimumInterval else { return nil }
        // The rate divides by the time that actually produced the drops, not by the
        // whole observation window: a top-up gap must not dilute the daily average.
        let days = (spendSeconds > 0 ? spendSeconds : observedSeconds) / 86400
        let perDay = spend / days
        return BalanceSpend(amountPerDay: perDay, observedDays: (last.at - first.at) / 86400,
                            readingCount: sorted.count, skippedSegments: skipped,
                            isFlat: counted == 0 || perDay == 0)
    }

    /// Display string for a spend rate. Money keeps two decimals so a small daily
    /// spend does not round to a misleading "¥0.00".
    public static func spendDescription(_ spend: BalanceSpend, symbol: String) -> String {
        if spend.isFlat { return "近 \(Int(spend.observedDays.rounded())) 天未变动" }
        let rate = String(format: "%.2f", spend.amountPerDay)
        return "\(symbol)\(rate)/天"
    }
}
