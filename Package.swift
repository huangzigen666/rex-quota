// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RexQuota",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "RexQuota", targets: ["RexQuota"]), .executable(name: "QuotaCoreChecks", targets: ["QuotaCoreChecks"]), .executable(name: "QuotaNativeProbe", targets: ["QuotaNativeProbe"])],
    targets: [
        .target(name: "QuotaCore"),
        .target(name: "QuotaRuntime", dependencies: ["QuotaCore"]),
        .executableTarget(name: "RexQuota", dependencies: ["QuotaCore", "QuotaRuntime"], resources: [.process("Resources")]),
        .executableTarget(name: "QuotaNativeProbe", dependencies: ["QuotaCore", "QuotaRuntime"]),
        .executableTarget(name: "QuotaRuntimeChecks", dependencies: ["QuotaRuntime"], path: "Tests/QuotaRuntimeChecks"),
        .executableTarget(name: "QuotaCoreChecks", dependencies: ["QuotaCore"], path: "Tests/QuotaCoreTests")
    ]
)
