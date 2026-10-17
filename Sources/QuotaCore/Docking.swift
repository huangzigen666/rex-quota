import Foundation
import CoreGraphics

public enum RailDock: String, Sendable {
    case floating, left, right, top

    public static func target(frame: CGRect, screen: CGRect, visible: CGRect, threshold: CGFloat = 14) -> RailDock {
        if frame.maxY >= visible.maxY - threshold { return .top }
        if frame.minX <= screen.minX + threshold { return .left }
        if frame.maxX >= screen.maxX - threshold { return .right }
        return .floating
    }

    public func panelFrame(size: CGSize, screen: CGRect, visible: CGRect, centerY: CGFloat, collapsed: Bool) -> CGRect {
        let width: CGFloat = collapsed ? 14 : size.width
        let height: CGFloat = collapsed ? 44 : size.height
        let x = self == .left ? screen.minX + (collapsed ? 0 : 8) : screen.maxX - width - (collapsed ? 0 : 8)
        let y = min(max(centerY - height / 2, visible.minY + 8), max(visible.minY + 8, visible.maxY - height - 8))
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

public enum LowQuota {
    public static let threshold: Double = 10
    public static let balanceThreshold: Double = 5
    // Each bucket is an independent warning: a low week must not be masked by a healthy 5h bucket.
    public static func keys(in snapshot: QuotaSnapshot, at now: Date) -> Set<String> {
        var keys = Set<String>()
        for provider in snapshot.providers {
            guard ["LIVE", "SNAPSHOT"].contains(provider.status), provider.refreshIssue == nil,
                  let observed = provider.observedAt, observed <= now.timeIntervalSince1970 + 5,
                  now.timeIntervalSince1970 - observed <= 120 else { continue }
            for window in provider.lowWindows(at: now) {
                keys.insert(provider.id + ":" + window.id)
            }
            if provider.currency == "CNY", let raw = provider.balance, let balance = Double(raw),
               balance.isFinite, balance >= 0, balance < balanceThreshold {
                keys.insert(provider.id + ":balance")
            }
        }
        return keys
    }
}

public struct QuotaWarningLatch: Sendable {
    private var acknowledged = Set<String>()
    public init() {}
    public mutating func update(snapshot: QuotaSnapshot, at now: Date) -> Bool {
        let low = LowQuota.keys(in: snapshot, at: now)
        // Only a fresh, valid recovery clears acknowledgement; offline/stale data is not recovery.
        for provider in snapshot.providers {
            guard ["LIVE", "SNAPSHOT"].contains(provider.status), provider.refreshIssue == nil,
                  let observed = provider.observedAt, observed <= now.timeIntervalSince1970 + 5,
                  now.timeIntervalSince1970 - observed <= 120 else { continue }
            for window in provider.windows {
                if let value = window.usableRemaining(at: now), value >= LowQuota.threshold {
                    acknowledged.remove(provider.id + ":" + window.id)
                }
            }
            if provider.currency == "CNY", let raw = provider.balance, let value = Double(raw), value.isFinite, value >= LowQuota.balanceThreshold {
                acknowledged.remove(provider.id + ":balance")
            }
        }
        let newWarning = !low.subtracting(acknowledged).isEmpty
        acknowledged.formUnion(low)
        return newWarning
    }
}
