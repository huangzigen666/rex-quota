import Foundation
import QuotaCore
import QuotaRuntime

private struct UsageCLIOutput: Codable {
    let generatedAt: Double
    let stateDirectory: String
    let lookbackDays: Int
    let report: BurnRateReport
    let diagnostics: [CLISourceDiagnostic]
}

@main
struct QuotaNativeProbe {
    static func main() async throws {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--usage") {
            try runUsageReport(args: args)
            return
        }
        guard let index = args.firstIndex(of: "--state-directory"), args.indices.contains(index + 1) else {
            print("""
            Usage:
              QuotaNativeProbe --state-directory <owned test directory> [--providers codex,agy] [--proxy http://host:port]
              QuotaNativeProbe --usage [--state-directory <dir>] [--days 7] [--json]
            """)
            return
        }
        let directory = URL(fileURLWithPath: args[index + 1], isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let proxyIndex = args.firstIndex(of: "--proxy")
        let proxy = proxyIndex.flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } ?? ""
        let ids = args.firstIndex(of: "--providers").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1].split(separator: ",").map(String.init) : nil }
            ?? QuotaSnapshot.disconnected.providers.map(\.id)
        let client = ProviderClient(stateDirectory: directory, proxy: proxy)
        let values = await withTaskGroup(of: ProviderSnapshot.self, returning: [ProviderSnapshot].self) { group in
            for id in ids { group.addTask { await client.read(id) } }
            var values: [ProviderSnapshot] = []; for await value in group { values.append(value) }; return values.sorted { $0.id < $1.id }
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(QuotaSnapshot(providers: values))
        let file = directory.appendingPathComponent("live-check.json")
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        print(String(decoding: data, as: UTF8.self))
    }

    private static func runUsageReport(args: [String]) throws {
        let directory: URL = {
            if let index = args.firstIndex(of: "--state-directory"), args.indices.contains(index + 1) {
                return URL(fileURLWithPath: args[index + 1], isDirectory: true)
            }
            return FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/RexQuota", isDirectory: true)
        }()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let days: Int = {
            if let index = args.firstIndex(of: "--days"), args.indices.contains(index + 1),
               let parsed = Int(args[index + 1]), (1...30).contains(parsed) {
                return parsed
            }
            return 7
        }()
        let now = Date()
        let scanner = LocalUsageScanner(stateDirectory: directory)
        guard let result = scanner.scanWithDiagnostics(now: now, lookbackDays: days) else {
            fputs("Error: failed to open local-usage.db under \(directory.path)\n", stderr)
            exit(1)
        }
        if args.contains("--json") {
            let payload = UsageCLIOutput(
                generatedAt: now.timeIntervalSince1970,
                stateDirectory: directory.path,
                lookbackDays: days,
                report: result.report,
                diagnostics: result.diagnostics
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(payload)
            print(String(decoding: data, as: UTF8.self))
            return
        }
        printHumanReport(result.report, diagnostics: result.diagnostics, lookbackDays: days)
    }

    private static func formatTokens(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000.0) }
        if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000.0) }
        return "\(count)"
    }

    private static func statusLabel(_ status: BurnRateStatus) -> String {
        switch status {
        case .burn: return "消耗偏高"
        case .watch: return "偏快"
        case .safe: return "平稳"
        case .idle: return "静默"
        }
    }

    private static func cliLabel(_ cli: String) -> String {
        switch cli {
        case "claude": return "Claude"
        case "codex": return "Codex"
        case "gemini": return "Gemini"
        case "opencode": return "OpenCode"
        case "grok_cli": return "Grok CLI"
        case "dsh": return "DeepSeek"
        default: return cli
        }
    }

    private static func printHumanReport(_ report: BurnRateReport, diagnostics: [CLISourceDiagnostic], lookbackDays: Int) {
        print("余量 · 本机 CLI 用量报告（近 24h / \(lookbackDays)d）  状态：\(statusLabel(report.status))")
        if report.totalRequests24h > 0 {
            let hitPart = report.overallCacheHitPercent.map { " · 缓存命中 \(Int($0.rounded()))%" } ?? ""
            print("24h 汇总：净输入 \(formatTokens(report.totalFreshInput24h)) · 输出 \(formatTokens(report.totalOutput24h))\(hitPart) · 共 \(report.totalRequests24h) 次")
        } else {
            print("24h 汇总：暂无新调用")
        }
        if !report.cliShares.isEmpty {
            let shares = report.cliShares.map { "\(cliLabel($0.cli)) \(Int($0.sharePercent.rounded()))%" }.joined(separator: " | ")
            print("跨 CLI 占比：\(shares)")
        }
        if !report.topProjects24h.isEmpty {
            let projects = report.topProjects24h.map { "\($0.project) (\(cliLabel($0.cli)) \($0.requestCount)次)" }.joined(separator: ", ")
            print("活跃项目 Top \(report.topProjects24h.count)：\(projects)")
        }
        if !report.dailyTrend7d.isEmpty {
            let trend = report.dailyTrend7d.map { "\($0.dayLabel):\($0.requestCount)" }.joined(separator: "  ")
            print("近 7 天调用：\(trend)")
        }
        if let spike = report.spike {
            print("⚠ 异常爆量：近 5m 激增 \(String(format: "%.1f", spike.multiplier))x · \(cliLabel(spike.topCLI)) @ \(spike.topProject) · \(spike.summary)")
        }
        print("")
        print("6 端只读日志诊断：")
        for item in diagnostics {
            let state: String
            if !item.exists { state = "未检测到目录" }
            else if item.events24h > 0 { state = "24h \(item.events24h)次 / 7d \(item.events7d)次" }
            else if item.events7d > 0 { state = "7d \(item.events7d)次 (24h 静默)" }
            else if item.recentFileCount > 0 { state = "\(item.recentFileCount)个日志 / 无新用量" }
            else { state = "近 7 天无新日志" }
            print("  - \(item.displayName): \(state)  [\(item.rootPath)]")
        }
    }
}
