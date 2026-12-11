import Foundation
import QuotaCore

public struct LocalUsageScanResult: Sendable {
    public let report: BurnRateReport
    public let diagnostics: [CLISourceDiagnostic]

    public init(report: BurnRateReport, diagnostics: [CLISourceDiagnostic]) {
        self.report = report
        self.diagnostics = diagnostics
    }
}

/// Read-only periodic scanner that discovers local Coding CLI session logs,
/// ingests incremental usage into `LocalUsageStore` under `stateDirectory`,
/// and computes a cross-CLI `BurnRateReport` + per-source discovery diagnostics.
///
/// Invariant: strictly read-only on all external CLI directories; never touches
/// credentials or modifies external config files.
public struct LocalUsageScanner: Sendable {
    public let stateDirectory: URL
    public let environment: [String: String]

    public init(
        stateDirectory: URL,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.stateDirectory = stateDirectory
        self.environment = environment
    }

    public var databaseURL: URL {
        stateDirectory.appendingPathComponent("local-usage.db")
    }

    private var homeDirectory: URL {
        if let home = environment["HOME"], !home.isEmpty {
            return URL(fileURLWithPath: home, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    private func shortenPath(_ url: URL) -> String {
        let home = homeDirectory.path
        if url.path.hasPrefix(home + "/") {
            return "~" + url.path.dropFirst(home.count)
        }
        return url.path
    }

    public func scan(now: Date = Date(), lookbackDays: Int = 7) -> BurnRateReport? {
        scanWithDiagnostics(now: now, lookbackDays: lookbackDays)?.report
    }

    public func scanWithDiagnostics(now: Date = Date(), lookbackDays: Int = 7) -> LocalUsageScanResult? {
        guard let store = try? LocalUsageStore(url: databaseURL) else { return nil }
        defer { store.close() }

        let nowTs = now.timeIntervalSince1970
        let cutoffTs = nowTs - Double(max(1, lookbackDays)) * 86_400

        let rawMeta: [(cli: String, name: String, path: String, exists: Bool, recentFiles: Int)] = [
            scanClaude(store: store, cutoffTs: cutoffTs),
            scanCodex(store: store, cutoffTs: cutoffTs),
            scanGemini(store: store, cutoffTs: cutoffTs),
            scanOpenCode(store: store, nowTs: nowTs),
            scanGrokBuild(store: store, cutoffTs: cutoffTs),
            scanDeepSeekHarness(store: store, cutoffTs: cutoffTs)
        ]

        // Rolling 30-day retention cleanup.
        _ = try? store.pruneOlderThan(cutoff: nowTs - 30 * 86_400)

        guard let events = try? store.fetchEvents(since: cutoffTs, until: nowTs) else { return nil }
        let report = BurnRateEngine.evaluate(events: events, now: now)

        let win24hCutoff = nowTs - 86_400
        let diagnostics = rawMeta.map { item -> CLISourceDiagnostic in
            let cli7d = events.filter { $0.cli == item.cli }
            let cli24h = cli7d.filter { $0.ts > win24hCutoff }
            return CLISourceDiagnostic(
                cli: item.cli,
                displayName: item.name,
                rootPath: item.path,
                exists: item.exists,
                recentFileCount: item.recentFiles,
                events24h: cli24h.count,
                events7d: cli7d.count
            )
        }
        return LocalUsageScanResult(report: report, diagnostics: diagnostics)
    }

    // MARK: - File discovery & cursor skip helper

    private struct FileFingerprint {
        let inode: Int64
        let size: Int64
        let mtime: Double
    }

    private func fingerprint(of url: URL) -> FileFingerprint? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.int64Value ?? 0
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return FileFingerprint(inode: inode, size: size, mtime: mtime)
    }

    private func shouldParse(
        sourceKey: String,
        fingerprint fp: FileFingerprint,
        store: LocalUsageStore
    ) -> Bool {
        guard let cursor = (try? store.loadCursor(for: sourceKey)) ?? nil else { return true }
        return cursor.inode != fp.inode || cursor.byteOffset != fp.size || fp.mtime > cursor.updatedAt + 0.5
    }

    private func recordFileCursor(
        sourceKey: String,
        cli: String,
        fingerprint fp: FileFingerprint,
        store: LocalUsageStore
    ) {
        _ = try? store.saveCursor(SourceCursor(
            sourceKey: sourceKey,
            cli: cli,
            inode: fp.inode,
            byteOffset: fp.size,
            watermarkMs: 0,
            stateJSON: nil,
            updatedAt: fp.mtime
        ))
    }

    private func recentFiles(
        under root: URL,
        cutoffTs: Double,
        matching predicate: (URL) -> Bool
    ) -> [URL] {
        guard FileManager.default.fileExists(atPath: root.path),
              let enumerator = FileManager.default.enumerator(
                  at: root,
                  includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                  options: [.skipsHiddenFiles]
              ) else { return [] }
        var out: [URL] = []
        for case let url as URL in enumerator {
            guard predicate(url),
                  let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  vals.isRegularFile == true,
                  let mtime = vals.contentModificationDate?.timeIntervalSince1970,
                  mtime >= cutoffTs else { continue }
            out.append(url)
        }
        return out
    }

    // MARK: - 1. Claude Code

    private func scanClaude(store: LocalUsageStore, cutoffTs: Double) -> (String, String, String, Bool, Int) {
        let roots: [URL] = {
            if let override = environment["CLAUDE_CONFIG_DIR"], !override.isEmpty {
                return [URL(fileURLWithPath: override, isDirectory: true).appendingPathComponent("projects", isDirectory: true)]
            }
            var found: [URL] = [homeDirectory.appendingPathComponent(".claude/projects", isDirectory: true)]
            if let entries = try? FileManager.default.contentsOfDirectory(
                at: homeDirectory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            ) {
                for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    let name = entry.lastPathComponent
                    guard name.hasPrefix(".claude-"),
                          let isDir = try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory,
                          isDir == true else { continue }
                    let projectsDir = entry.appendingPathComponent("projects", isDirectory: true)
                    if FileManager.default.fileExists(atPath: projectsDir.path) {
                        found.append(projectsDir)
                    }
                }
            }
            return found
        }()
        let exists = roots.contains { FileManager.default.fileExists(atPath: $0.path) }
        var totalFiles = 0
        for root in roots {
            let files = recentFiles(under: root, cutoffTs: cutoffTs, matching: { $0.pathExtension == "jsonl" })
            totalFiles += files.count
            for file in files {
                guard let fp = fingerprint(of: file) else { continue }
                let key = "claude:\(file.path)"
                guard shouldParse(sourceKey: key, fingerprint: fp, store: store) else { continue }
                let rawFolder = file.deletingLastPathComponent().lastPathComponent
                let project = rawFolder.split(separator: "-").last.map(String.init) ?? rawFolder
                let events = LocalLogAdapters.parseClaudeJSONL(at: file, project: project)
                _ = try? store.upsertEvents(events)
                recordFileCursor(sourceKey: key, cli: "claude", fingerprint: fp, store: store)
            }
        }
        return ("claude", "Claude Code", shortenPath(roots[0]), exists, totalFiles)
    }

    // MARK: - 2. Codex CLI

    private func scanCodex(store: LocalUsageStore, cutoffTs: Double) -> (String, String, String, Bool, Int) {
        let root: URL = {
            if let override = environment["CODEX_HOME"], !override.isEmpty {
                return URL(fileURLWithPath: override, isDirectory: true).appendingPathComponent("sessions", isDirectory: true)
            }
            return homeDirectory.appendingPathComponent(".codex/sessions", isDirectory: true)
        }()
        let exists = FileManager.default.fileExists(atPath: root.path)
        let files = recentFiles(under: root, cutoffTs: cutoffTs, matching: {
            $0.pathExtension == "jsonl" && $0.lastPathComponent.hasPrefix("rollout-")
        })
        for file in files {
            guard let fp = fingerprint(of: file) else { continue }
            let key = "codex:\(file.path)"
            guard shouldParse(sourceKey: key, fingerprint: fp, store: store) else { continue }
            let events = LocalLogAdapters.parseCodexJSONL(at: file, project: "codex")
            _ = try? store.upsertEvents(events)
            recordFileCursor(sourceKey: key, cli: "codex", fingerprint: fp, store: store)
        }
        return ("codex", "Codex CLI", shortenPath(root), exists, files.count)
    }

    // MARK: - 3. Gemini CLI

    private func scanGemini(store: LocalUsageStore, cutoffTs: Double) -> (String, String, String, Bool, Int) {
        let roots: [URL] = {
            if let override = environment["GEMINI_DATA_DIR"], !override.isEmpty {
                return override.split(separator: ",").map { URL(fileURLWithPath: String($0).trimmingCharacters(in: .whitespaces), isDirectory: true) }
            }
            return [homeDirectory.appendingPathComponent(".gemini/tmp", isDirectory: true)]
        }()
        let exists = roots.contains { FileManager.default.fileExists(atPath: $0.path) }
        var totalRecent = 0
        for root in roots {
            let files = recentFiles(under: root, cutoffTs: cutoffTs, matching: {
                let ext = $0.pathExtension
                return (ext == "json" || ext == "jsonl") && $0.path.contains("/chats/")
            })
            totalRecent += files.count
            for file in files {
                guard let fp = fingerprint(of: file) else { continue }
                let key = "gemini:\(file.path)"
                guard shouldParse(sourceKey: key, fingerprint: fp, store: store) else { continue }
                let events = LocalLogAdapters.parseGeminiSession(at: file, project: "gemini")
                _ = try? store.upsertEvents(events)
                recordFileCursor(sourceKey: key, cli: "gemini", fingerprint: fp, store: store)
            }
        }
        return ("gemini", "Gemini CLI", shortenPath(roots[0]), exists, totalRecent)
    }

    // MARK: - 4. OpenCode (read-only SQLite)

    private func scanOpenCode(store: LocalUsageStore, nowTs: Double) -> (String, String, String, Bool, Int) {
        let dbURL: URL = {
            if let override = environment["OPENCODE_DATA"], !override.isEmpty {
                return URL(fileURLWithPath: override, isDirectory: true).appendingPathComponent("opencode.db")
            }
            if let xdg = environment["XDG_DATA_HOME"], !xdg.isEmpty {
                return URL(fileURLWithPath: xdg, isDirectory: true).appendingPathComponent("opencode/opencode.db")
            }
            return homeDirectory.appendingPathComponent(".local/share/opencode/opencode.db")
        }()
        let exists = FileManager.default.fileExists(atPath: dbURL.path)
        if exists {
            let key = "opencode:\(dbURL.path)"
            let prevWatermark = ((try? store.loadCursor(for: key)) ?? nil)?.watermarkMs ?? 0
            if let events = try? LocalLogAdapters.pollOpenCodeDB(at: dbURL, watermarkMs: prevWatermark), !events.isEmpty {
                _ = try? store.upsertEvents(events)
                let maxTsMs = events.map { Int64(($0.ts * 1000.0).rounded()) }.max() ?? prevWatermark
                _ = try? store.saveCursor(SourceCursor(
                    sourceKey: key,
                    cli: "opencode",
                    inode: nil,
                    byteOffset: 0,
                    watermarkMs: max(prevWatermark, maxTsMs),
                    stateJSON: nil,
                    updatedAt: nowTs
                ))
            }
        }
        return ("opencode", "OpenCode", shortenPath(dbURL), exists, exists ? 1 : 0)
    }

    // MARK: - 5. Grok Build CLI

    private func scanGrokBuild(store: LocalUsageStore, cutoffTs: Double) -> (String, String, String, Bool, Int) {
        let root: URL = {
            if let override = environment["GROK_HOME"], !override.isEmpty {
                return URL(fileURLWithPath: override, isDirectory: true).appendingPathComponent("sessions", isDirectory: true)
            }
            return homeDirectory.appendingPathComponent(".grok/sessions", isDirectory: true)
        }()
        let exists = FileManager.default.fileExists(atPath: root.path)
        let files = recentFiles(under: root, cutoffTs: cutoffTs, matching: { $0.lastPathComponent == "updates.jsonl" })
        for file in files {
            guard let fp = fingerprint(of: file) else { continue }
            let key = "grok_cli:\(file.path)"
            guard shouldParse(sourceKey: key, fingerprint: fp, store: store) else { continue }
            let cwdEncoded = file.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
            let decoded = cwdEncoded.removingPercentEncoding ?? cwdEncoded
            let project = URL(fileURLWithPath: decoded).lastPathComponent
            let events = LocalLogAdapters.parseGrokBuildJSONL(at: file, project: project)
            _ = try? store.upsertEvents(events)
            recordFileCursor(sourceKey: key, cli: "grok_cli", fingerprint: fp, store: store)
        }
        return ("grok_cli", "Grok Build CLI", shortenPath(root), exists, files.count)
    }

    // MARK: - 6. DeepSeek Harness (`dsh`)

    private func scanDeepSeekHarness(store: LocalUsageStore, cutoffTs: Double) -> (String, String, String, Bool, Int) {
        let roots: [URL] = {
            if let override = environment["DSH_HOME"], !override.isEmpty {
                return override.split(separator: ",").map {
                    URL(fileURLWithPath: String($0).trimmingCharacters(in: .whitespaces), isDirectory: true)
                        .appendingPathComponent("sessions", isDirectory: true)
                }
            }
            return [homeDirectory.appendingPathComponent(".dsh/sessions", isDirectory: true)]
        }()
        let exists = roots.contains { FileManager.default.fileExists(atPath: $0.path) }
        var sessionCount = 0
        for root in roots {
            let matchingFiles = recentFiles(under: root, cutoffTs: cutoffTs, matching: {
                let name = $0.lastPathComponent
                return name.hasPrefix("session") && (name.hasSuffix(".jsonl") || name.hasSuffix(".jsonl.zstd"))
            })
            var dirsByPath: [String: (dir: URL, newestMtime: Double, totalSize: Int64)] = [:]
            for file in matchingFiles {
                guard let fp = fingerprint(of: file) else { continue }
                let dir = file.deletingLastPathComponent()
                let existing = dirsByPath[dir.path]
                dirsByPath[dir.path] = (
                    dir: dir,
                    newestMtime: max(existing?.newestMtime ?? 0, fp.mtime),
                    totalSize: (existing?.totalSize ?? 0) + fp.size
                )
            }
            sessionCount += dirsByPath.count
            for (_, entry) in dirsByPath {
                let fp = FileFingerprint(inode: 0, size: entry.totalSize, mtime: entry.newestMtime)
                let key = "dsh:\(entry.dir.path)"
                guard shouldParse(sourceKey: key, fingerprint: fp, store: store) else { continue }
                let events = LocalLogAdapters.parseDeepSeekHarnessSessionDir(at: entry.dir)
                _ = try? store.upsertEvents(events)
                recordFileCursor(sourceKey: key, cli: "dsh", fingerprint: fp, store: store)
            }
        }
        return ("dsh", "DeepSeek Harness", shortenPath(roots[0]), exists, sessionCount)
    }
}
