// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RexQuota",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "RexQuota", targets: ["RexQuota"]), .executable(name: "QuotaCoreChecks", targets: ["QuotaCoreChecks"])],
    targets: [
        .target(name: "QuotaCore"),
        .executableTarget(name: "RexQuota", dependencies: ["QuotaCore"]),
        .executableTarget(name: "QuotaCoreChecks", dependencies: ["QuotaCore"], path: "Tests/QuotaCoreTests")
    ]
)
