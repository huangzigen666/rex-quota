import Foundation

public enum ProviderVisibilityMode: String, Codable, CaseIterable, Sendable {
    case auto
    case pinned
    case hidden

    public var label: String {
        switch self {
        case .auto: return "自动"
        case .pinned: return "置顶"
        case .hidden: return "隐藏"
        }
    }
}

public enum ProviderVisibilityPolicy {
    public static let disconnectedStatuses: Set<String> = [
        "NOT_CONNECTED",
        "UNSUPPORTED",
        "NEEDS_AUTH",
        "BLOCKED_INPUT",
        "BLOCKED_PERMISSION"
    ]

    public static func resolveVisibleProviders(
        _ providers: [ProviderSnapshot],
        modes: [String: ProviderVisibilityMode],
        autoHideDisconnected: Bool,
        recentActiveProviderIDs: Set<String> = [],
        alertProviderIDs: Set<String> = []
    ) -> [ProviderSnapshot] {
        guard !providers.isEmpty else { return [] }

        var pinned: [ProviderSnapshot] = []
        var autoVisible: [ProviderSnapshot] = []
        var nonHidden: [ProviderSnapshot] = []

        for provider in providers {
            let mode = modes[provider.id] ?? .auto
            if mode == .hidden {
                continue
            }
            nonHidden.append(provider)
            if mode == .pinned {
                pinned.append(provider)
                continue
            }
            if !autoHideDisconnected {
                autoVisible.append(provider)
                continue
            }
            let isDisconnected = disconnectedStatuses.contains(provider.status) && provider.observedAt == nil
            let hasActivity = recentActiveProviderIDs.contains(provider.id)
            let hasAlert = alertProviderIDs.contains(provider.id)
            if !isDisconnected || hasActivity || hasAlert {
                autoVisible.append(provider)
            }
        }

        let combined = pinned + autoVisible
        if !combined.isEmpty {
            return combined
        }
        return nonHidden.isEmpty ? providers : nonHidden
    }
}
