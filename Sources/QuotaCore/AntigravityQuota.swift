import Foundation
import CoreFoundation

extension QuotaParsing {
    static func agyObservation(groups: [[String: Any]], at now: Date, relay: Bool, model: String?) throws -> ProviderSnapshot {
        guard groups.count <= 128 else { throw QuotaFailure.invalidResponse }
        var rows: [QuotaWindow] = []
        var issues: [String] = []
        var count = 0
        for (groupIndex, group) in groups.enumerated() {
            guard let name = group["name"] as? String, !name.isEmpty, name.utf16.count <= 512,
                  let buckets = group["buckets"] as? [[String: Any]] else { throw QuotaFailure.invalidResponse }
            count += buckets.count
            guard count <= 512 else { throw QuotaFailure.invalidResponse }
            for (bucketIndex, bucket) in buckets.enumerated() {
                // Presentation identity is local to this observation, not a resource/pool identity.
                let rowID = "agy:\(groupIndex):\(bucketIndex)"
                do {
                    guard let id = bucket["id"] as? String, !id.isEmpty, id.utf16.count <= 512 else { throw QuotaFailure.invalidResponse }
                    var disabled: Bool?
                    if let raw = bucket["disabled"] {
                        guard let value = raw as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { throw QuotaFailure.invalidResponse }
                        disabled = value.boolValue
                    }
                    var fraction: Double?
                    if let raw = bucket["remaining_fraction"], !(raw is NSNull) {
                        guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                              value.doubleValue.isFinite, (0...1).contains(value.doubleValue) else { throw QuotaFailure.invalidResponse }
                        fraction = value.doubleValue
                    }
                    let period: String
                    let minutes: Int?
                    if relay {
                        if let raw = bucket["window_duration_minutes"], !(raw is NSNull) {
                            guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                                  value.doubleValue.isFinite, value.doubleValue > 0, value.doubleValue <= 525600,
                                  value.doubleValue.rounded() == value.doubleValue else { throw QuotaFailure.invalidResponse }
                            minutes = value.intValue
                            period = "\(value.intValue) 分钟窗口"
                        } else { minutes = nil; period = "周期未提供" }
                    } else {
                        guard let raw = bucket["window"] as? String, !raw.isEmpty, raw.utf16.count <= 128 else { throw QuotaFailure.invalidResponse }
                        period = raw
                        minutes = raw == "5h" ? 300 : raw == "weekly" ? 10080 : nil
                    }
                    var reset: Double?
                    if let raw = bucket["reset_time"], !(raw is NSNull) {
                        if let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() { reset = value.doubleValue }
                        else if let value = raw as? String {
                            let pattern = #"\A[0-9]{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12][0-9]|3[01])T(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]+)?(?:Z|[+-](?:[01][0-9]|2[0-3]):?[0-5][0-9])\z"#
                            guard value.range(of: pattern, options: .regularExpression) != nil else { throw QuotaFailure.invalidResponse }
                            let formatter = ISO8601DateFormatter()
                            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                            reset = (formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value))?.timeIntervalSince1970
                        }
                        guard let value = reset, value.isFinite, value >= 0 else { throw QuotaFailure.invalidResponse }
                        // Upstream reports an untouched window (for example an account that never used
                        // its Claude/GPT group) as 100% with reset 1970-01-01T00:00:00Z: no reset is
                        // scheduled. Rejecting it silently hid that whole group.
                        if value == 0 { reset = nil }
                    }
                    let periodLabel = minutes == 300 ? "5 小时" : minutes == 10080 ? "本周" : period
                    rows.append(QuotaWindow(id: rowID, label: name + " · " + (relay ? id + " · " : "") + periodLabel,
                        remainingPercent: fraction.map { $0 * 100 }, windowMinutes: minutes, resetsAt: reset,
                        disabled: disabled, rawPeriod: period, bucketID: id, groupName: name))
                } catch {
                    issues.append("\(rowID)：记录格式无效，未采用")
                }
            }
        }
        var result = ProviderSnapshot(id: "agy", name: "Antigravity", status: relay ? "SNAPSHOT" : "LIVE",
            source: relay ? "Antigravity 状态栏" : "Antigravity CLI /usage · 只读命令", observedAt: now.timeIntervalSince1970, windows: rows)
        result.agyObservation = true
        result.agyIssues = issues
        result.updateAntigravityModel(model)
        return result
    }
}
