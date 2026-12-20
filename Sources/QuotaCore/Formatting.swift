import Foundation

/// Shared display formatting for quota values so every surface renders the same thing.
public enum QuotaFormatting {
    /// A reset further out than a day must carry a calendar date. A weekday-only
    /// label such as "周日 02:08" for next week's reset reads as today (already
    /// past) whenever the window's weekday equals the current weekday, which is
    /// exactly the case for weekly buckets read close to their reset moment.
    public static func resetDescription(_ epoch: Double?, now: Date, calendar: Calendar = .current) -> String {
        guard let epoch, epoch.isFinite, epoch > 0 else { return "重置时间未提供" }
        let delta = epoch - now.timeIntervalSince1970
        guard delta > 0 else { return "已到重置时间 · 等待确认" }
        if delta < 60 { return "不足 1 分钟后重置" }
        let minutes = Int(ceil(delta / 60))
        if minutes < 60 { return "\(minutes) 分钟后重置" }
        if minutes < 1440 { return "\(minutes / 60) 小时 \(minutes % 60) 分钟后重置" }
        let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: Date(timeIntervalSince1970: epoch))
        guard let month = parts.month, let day = parts.day, let hour = parts.hour, let minute = parts.minute else {
            return "重置时间未提供"
        }
        return "\(month)月\(day)日 " + String(format: "%02d:%02d", hour, minute) + " 重置"
    }

    public static func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.0f%%", value)
    }

    /// Short period name for a bucket window, used beside a constrained value.
    public static func periodLabel(_ minutes: Int) -> String {
        switch minutes {
        case 300: return "5 小时"
        case 1440: return "每日"
        case 10080: return "本周"
        default:
            if minutes >= 1440 { return "\(minutes / 1440) 天" }
            if minutes >= 60 { return "\(minutes / 60) 小时" }
            return "\(minutes) 分钟"
        }
    }
}
