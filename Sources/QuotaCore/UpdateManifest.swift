import Foundation

/// Version metadata served by the public site. The updater treats this as a
/// hint: the downloaded app is only accepted after SHA-256, bundle identity,
/// version and code-signature checks.
public struct UpdateManifest: Codable, Equatable, Sendable {
    public let schema: Int
    public let version: String
    public let build: Int
    public let minOS: String?
    public let url: URL
    public let sha256: String
    public let size: Int
    public let publishedAt: String?
    public let notes: String?

    public init(schema: Int, version: String, build: Int, minOS: String?, url: URL, sha256: String, size: Int, publishedAt: String?, notes: String?) {
        self.schema = schema; self.version = version; self.build = build; self.minOS = minOS
        self.url = url; self.sha256 = sha256; self.size = size; self.publishedAt = publishedAt; self.notes = notes
    }

    public func isStructurallyValid(allowInsecureLocalhost: Bool = false) -> Bool {
        let scheme = url.scheme?.lowercased()
        let isLocalHTTP = allowInsecureLocalhost && scheme == "http" && ["127.0.0.1", "localhost"].contains(url.host ?? "")
        guard schema == 1, !version.isEmpty, build > 0, size > 0,
            scheme == "https" || isLocalHTTP, url.host != nil,
            sha256.count == 64,
            sha256.allSatisfy({ $0.isHexDigit }) else { return false }
        return true
    }

    /// Build numbers are authoritative; semver is the fallback when a feed
    /// omits or repeats build numbers.
    public func isNewer(thanVersion currentVersion: String, build currentBuild: Int) -> Bool {
        if build != currentBuild { return build > currentBuild }
        return Self.compareVersions(version, currentVersion) > 0
    }

    public func supports(macOS current: OperatingSystemVersion) -> Bool {
        guard let minOS, !minOS.isEmpty else { return true }
        let parts = minOS.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty else { return false }
        let required = OperatingSystemVersion(majorVersion: parts[0], minorVersion: parts.count > 1 ? parts[1] : 0, patchVersion: parts.count > 2 ? parts[2] : 0)
        if current.majorVersion != required.majorVersion { return current.majorVersion > required.majorVersion }
        if current.minorVersion != required.minorVersion { return current.minorVersion > required.minorVersion }
        return current.patchVersion >= required.patchVersion
    }

    public static func compareVersions(_ lhs: String, _ rhs: String) -> Int {
        let left = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let right = rhs.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(left.count, right.count)
        for index in 0..<count {
            let l = index < left.count ? left[index] : 0
            let r = index < right.count ? right[index] : 0
            if l != r { return l < r ? -1 : 1 }
        }
        return 0
    }
}
