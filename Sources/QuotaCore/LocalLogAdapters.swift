import Foundation
import SQLite3

/// Pure, read-only local log adapters for Claude Code, Codex CLI, Gemini CLI,
/// OpenCode, Grok Build CLI, DeepSeek Harness (`dsh`), and Grok Bot pool snapshots.
///
/// Invariant: no adapter ever modifies, creates, or locks external CLI configs or logs.
public enum LocalLogAdapters {
    private static func parseTimestamp(_ value: Any?) -> Double {
        if let num = value as? Double, num.isFinite {
            return num > 1_000_000_000_000 ? num / 1000.0 : num
        }
        if let num = value as? Int {
            let d = Double(num)
            return d > 1_000_000_000_000 ? d / 1000.0 : d
        }
        if let str = value as? String {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = iso.date(from: str) { return date.timeIntervalSince1970 }
            iso.formatOptions = [.withInternetDateTime]
            if let date = iso.date(from: str) { return date.timeIntervalSince1970 }
        }
        return 0
    }

    private static func intValue(_ value: Any?) -> Int {
        if let i = value as? Int { return i }
        if let d = value as? Double, d.isFinite { return Int(d) }
        return 0
    }

    private static func readJSONLines(from url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).map(String.init)
    }

    // MARK: - 1. Claude Code (`~/.claude/projects/<encoded-path>/<uuid>.jsonl`)

    public static func parseClaudeJSONL(at url: URL, project: String? = nil) -> [UsageEvent] {
        let resolvedProject = project ?? url.deletingLastPathComponent().lastPathComponent
        let sessionID = url.deletingPathExtension().lastPathComponent
        var events: [UsageEvent] = []
        for line in readJSONLines(from: url) {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (obj["type"] as? String) == "assistant",
                  let msg = obj["message"] as? [String: Any],
                  let msgID = msg["id"] as? String, !msgID.isEmpty,
                  let usage = msg["usage"] as? [String: Any] else { continue }
            events.append(UsageEvent(
                dedupKey: "claude:\(msgID)",
                ts: parseTimestamp(obj["timestamp"]),
                cli: "claude",
                project: resolvedProject,
                sessionID: sessionID,
                model: (msg["model"] as? String) ?? "claude",
                freshInput: intValue(usage["input_tokens"]),
                cacheRead: intValue(usage["cache_read_input_tokens"]),
                cacheWrite: intValue(usage["cache_creation_input_tokens"]),
                billableOutput: intValue(usage["output_tokens"])
            ))
        }
        return events
    }

    // MARK: - 2. Codex CLI (`~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`)

    public static func parseCodexJSONL(at url: URL, project: String = "unknown") -> [UsageEvent] {
        let sessionID = url.deletingPathExtension().lastPathComponent
        var events: [UsageEvent] = []
        var isFork = false
        var passedForkBoundary = true
        var prevInput = 0
        var prevCached = 0
        var prevCacheWrite = 0
        var prevOutput = 0
        var hasBaseline = false

        for (offset, line) in readJSONLines(from: url).enumerated() {
            let lineNo = offset + 1
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

            let topType = obj["type"] as? String
            let payload = obj["payload"] as? [String: Any]
            let payloadType = payload?["type"] as? String

            if topType == "session_meta" {
                let forked = (payload?["forked_from_id"] as? String)?.isEmpty == false
                let subagent = (payload?["thread_source"] as? String) == "subagent"
                if forked || subagent {
                    isFork = true
                    passedForkBoundary = false
                }
                continue
            }

            if isFork && !passedForkBoundary {
                if topType == "task_started" || payloadType == "task_started" {
                    passedForkBoundary = true
                }
                if topType == "event_msg", payloadType == "token_count",
                   let info = payload?["info"] as? [String: Any],
                   let total = info["total_token_usage"] as? [String: Any] {
                    prevInput = intValue(total["input_tokens"])
                    prevCached = intValue(total["cached_input_tokens"])
                    prevCacheWrite = intValue(total["cache_write_input_tokens"])
                    prevOutput = intValue(total["output_tokens"])
                    hasBaseline = true
                }
                continue
            }

            guard topType == "event_msg", payloadType == "token_count",
                  let info = payload?["info"] as? [String: Any],
                  let total = info["total_token_usage"] as? [String: Any] else { continue }

            let curInput = intValue(total["input_tokens"])
            let curCached = intValue(total["cached_input_tokens"])
            let curCacheWrite = intValue(total["cache_write_input_tokens"])
            let curOutput = intValue(total["output_tokens"])

            let dInput = hasBaseline ? max(0, curInput - prevInput) : curInput
            let dCached = hasBaseline ? max(0, curCached - prevCached) : curCached
            let dCacheWrite = hasBaseline ? max(0, curCacheWrite - prevCacheWrite) : curCacheWrite
            let dOutput = hasBaseline ? max(0, curOutput - prevOutput) : curOutput

            prevInput = curInput
            prevCached = curCached
            prevCacheWrite = curCacheWrite
            prevOutput = curOutput
            hasBaseline = true

            guard dInput + dCached + dCacheWrite + dOutput > 0 else { continue }
            let fresh = max(0, dInput - dCached - dCacheWrite)
            events.append(UsageEvent(
                dedupKey: "codex:\(sessionID):\(lineNo)",
                ts: parseTimestamp(obj["timestamp"]),
                cli: "codex",
                project: project,
                sessionID: sessionID,
                isSubagent: isFork,
                model: (payload?["model"] as? String) ?? "codex",
                freshInput: fresh,
                cacheRead: dCached,
                cacheWrite: dCacheWrite,
                billableOutput: dOutput
            ))
        }
        return events
    }

    // MARK: - 3. Gemini CLI (`~/.gemini/tmp/<project>/chats/session-*.{json,jsonl}`)

    public static func parseGeminiSession(at url: URL, project: String = "unknown") -> [UsageEvent] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let sessionID = url.deletingPathExtension().lastPathComponent

        // Sniff single-document JSON (legacy <= 0.38) first.
        if let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let messages = doc["messages"] as? [[String: Any]] {
            return extractGeminiMessages(messages, sessionID: sessionID, project: project)
        }

        // Modern incremental JSONL (including `$set` update lines).
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        var messages: [[String: Any]] = []
        for line in text.split(whereSeparator: \.isNewline) {
            guard let lineData = String(line).data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }
            if let setObj = obj["$set"] as? [String: Any] {
                if let msg = setObj["message"] as? [String: Any] {
                    messages.append(msg)
                } else if let list = setObj["messages"] as? [[String: Any]] {
                    messages = list
                }
                continue
            }
            messages.append(obj)
        }
        return extractGeminiMessages(messages, sessionID: sessionID, project: project)
    }

    private static func extractGeminiMessages(
        _ messages: [[String: Any]],
        sessionID: String,
        project: String
    ) -> [UsageEvent] {
        var events: [UsageEvent] = []
        for (idx, msg) in messages.enumerated() {
            let role = (msg["type"] as? String) ?? (msg["role"] as? String) ?? ""
            guard role == "gemini" || role == "model" || role == "assistant",
                  let tokens = msg["tokens"] as? [String: Any] else { continue }
            let rawInput = intValue(tokens["input"])
            let cached = intValue(tokens["cached"])
            let output = intValue(tokens["output"])
            let thoughts = intValue(tokens["thoughts"])
            guard rawInput + output + thoughts > 0 else { continue }
            let msgID = (msg["id"] as? String) ?? "\(idx)"
            events.append(UsageEvent(
                dedupKey: "gemini:\(sessionID):\(msgID)",
                ts: parseTimestamp(msg["timestamp"]),
                cli: "gemini",
                project: project,
                sessionID: sessionID,
                model: (msg["model"] as? String) ?? "gemini",
                freshInput: max(0, rawInput - cached),
                cacheRead: cached,
                cacheWrite: 0,
                billableOutput: output + thoughts
            ))
        }
        return events
    }

    // MARK: - 4. OpenCode (`~/.local/share/opencode/opencode.db`, read-only SQLite)

    public static func pollOpenCodeDB(at dbURL: URL, watermarkMs: Int64 = 0) throws -> [UsageEvent] {
        var db: OpaquePointer?
        let uri = "file:\(dbURL.path)?mode=ro"
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(uri, &db, flags, nil) == SQLITE_OK, let db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "failed to open opencode.db"
            if let db { sqlite3_close(db) }
            throw LocalUsageStoreError.openFailed(msg)
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 500)

        let sql = """
        SELECT
            m.id,
            m.session_id,
            COALESCE(s.directory, 'unknown'),
            CASE WHEN s.parent_id IS NOT NULL THEN 1 ELSE 0 END,
            COALESCE(json_extract(m.data, '$.modelID'), 'opencode'),
            COALESCE(json_extract(m.data, '$.time.created'), 0),
            COALESCE(json_extract(m.data, '$.tokens.input'), 0),
            COALESCE(json_extract(m.data, '$.tokens.output'), 0),
            COALESCE(json_extract(m.data, '$.tokens.reasoning'), 0),
            COALESCE(json_extract(m.data, '$.tokens.cache.read'), 0),
            COALESCE(json_extract(m.data, '$.tokens.cache.write'), 0),
            json_extract(m.data, '$.cost')
        FROM message m
        LEFT JOIN session s ON s.id = m.session_id
        WHERE json_valid(m.data)
          AND json_extract(m.data, '$.role') = 'assistant'
          AND COALESCE(json_extract(m.data, '$.time.created'), 0) > ?
          AND COALESCE(json_extract(m.data, '$.tokens.input'), 0) > 0;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw LocalUsageStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, watermarkMs)

        var events: [UsageEvent] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let mid = String(cString: sqlite3_column_text(stmt, 0))
            let sid = String(cString: sqlite3_column_text(stmt, 1))
            let dir = String(cString: sqlite3_column_text(stmt, 2))
            let isSub = sqlite3_column_int(stmt, 3) != 0
            let model = String(cString: sqlite3_column_text(stmt, 4))
            let createdMs = sqlite3_column_double(stmt, 5)
            let inp = Int(sqlite3_column_int64(stmt, 6))
            let outp = Int(sqlite3_column_int64(stmt, 7))
            let reasoning = Int(sqlite3_column_int64(stmt, 8))
            let cRead = Int(sqlite3_column_int64(stmt, 9))
            let cWrite = Int(sqlite3_column_int64(stmt, 10))
            let costMicros: Int? = sqlite3_column_type(stmt, 11) == SQLITE_NULL
                ? nil
                : Int((sqlite3_column_double(stmt, 11) * 1_000_000.0).rounded())

            let project = dir == "unknown" ? "unknown" : URL(fileURLWithPath: dir).lastPathComponent
            events.append(UsageEvent(
                dedupKey: "opencode:\(mid)",
                ts: parseTimestamp(createdMs),
                cli: "opencode",
                project: project,
                sessionID: sid,
                isSubagent: isSub,
                model: model,
                freshInput: inp,
                cacheRead: cRead,
                cacheWrite: cWrite,
                billableOutput: outp + reasoning,
                costUSDMicros: costMicros
            ))
        }
        return events
    }

    // MARK: - 5. Grok Build CLI (`~/.grok/sessions/<cwd>/<uuid>/updates.jsonl`)

    public static func parseGrokBuildJSONL(at url: URL, project: String = "unknown") -> [UsageEvent] {
        let sessionID = url.deletingLastPathComponent().lastPathComponent
        var events: [UsageEvent] = []
        for line in readJSONLines(from: url) {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (obj["method"] as? String) == "_x.ai/session/update",
                  let params = obj["params"] as? [String: Any],
                  let update = params["update"] as? [String: Any],
                  (update["sessionUpdate"] as? String) == "turn_completed",
                  let usage = update["usage"] as? [String: Any] else { continue }

            let promptID = (update["prompt_id"] as? String) ?? "turn"
            let ts = parseTimestamp(obj["timestamp"])
            let perModel: [String: [String: Any]]
            if let modelUsage = usage["modelUsage"] as? [String: [String: Any]], !modelUsage.isEmpty {
                perModel = modelUsage
            } else {
                perModel = ["grok": usage]
            }

            for (modelName, bucket) in perModel.sorted(by: { $0.key < $1.key }) {
                let rawInput = intValue(bucket["inputTokens"])
                let cRead = intValue(bucket["cachedReadTokens"])
                let cWrite = intValue(bucket["cacheCreationTokens"])
                // reasoningTokens is already included in outputTokens; never add twice.
                let outp = intValue(bucket["outputTokens"])
                let ticks = (bucket["costUsdTicks"] as? Int) ?? (bucket["costUsdTicks"] as? Double).map { Int($0) }
                let costMicros = ticks.map { $0 / 10_000 }
                events.append(UsageEvent(
                    dedupKey: "grok_cli:\(sessionID):\(promptID):\(modelName)",
                    ts: ts,
                    cli: "grok_cli",
                    project: project,
                    sessionID: sessionID,
                    model: modelName,
                    freshInput: max(0, rawInput - cRead - cWrite),
                    cacheRead: cRead,
                    cacheWrite: cWrite,
                    billableOutput: outp,
                    costUSDMicros: costMicros
                ))
            }
        }
        return events
    }

    // MARK: - 6. DeepSeek Harness (`~/.dsh/sessions/<project>/<id>/session[.v<N>].jsonl[.zstd]`)

    public static func parseDeepSeekHarnessSessionDir(at dirURL: URL, project: String? = nil) -> [UsageEvent] {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var candidates: [(version: Int, mtime: Double, url: URL)] = []
        for file in files {
            if let version = dshGenerationVersion(file.lastPathComponent) {
                let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
                candidates.append((version, mtime, file))
            }
        }
        guard let newest = candidates.max(by: { lhs, rhs in
            lhs.version != rhs.version ? lhs.version < rhs.version : lhs.mtime < rhs.mtime
        }) else { return [] }

        let lines = readDSHLines(from: newest.url)
        let sessionID = dirURL.lastPathComponent
        let resolvedProject = project ?? dirURL.deletingLastPathComponent().lastPathComponent
        var events: [UsageEvent] = []

        for (idx, line) in lines.enumerated() {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let eventData = obj["data"] as? [String: Any],
                  let usage = eventData["usage"] as? [String: Any] else { continue }

            let seq = (obj["seq"] as? Int).map(String.init)
                ?? (obj["id"] as? String)
                ?? "\(idx + 1)"
            let fresh = intValue(usage["uncachedInputTokens"] ?? usage["input_tokens"])
            let cRead = intValue(usage["cacheReadTokens"] ?? usage["cache_read_tokens"])
            let cWrite = intValue(usage["cacheWriteTokens"] ?? usage["cache_write_tokens"])
            let outp = intValue(usage["outputTokens"] ?? usage["output_tokens"])
            guard fresh + cRead + cWrite + outp > 0 else { continue }

            events.append(UsageEvent(
                dedupKey: "dsh:\(sessionID):\(seq)",
                ts: parseTimestamp(obj["timestamp"]),
                cli: "dsh",
                project: resolvedProject,
                sessionID: sessionID,
                model: (eventData["model"] as? String) ?? "deepseek",
                freshInput: fresh,
                cacheRead: cRead,
                cacheWrite: cWrite,
                billableOutput: outp
            ))
        }
        return events
    }

    private static func dshGenerationVersion(_ name: String) -> Int? {
        var stem = name
        if stem.hasSuffix(".zstd") { stem = String(stem.dropLast(5)) }
        guard stem.hasSuffix(".jsonl") else { return nil }
        stem = String(stem.dropLast(6))
        if stem == "session" { return 0 }
        guard stem.hasPrefix("session.v"), let ver = Int(stem.dropFirst("session.v".count)) else { return nil }
        return ver
    }

    private static func readDSHLines(from url: URL) -> [String] {
        guard url.pathExtension == "zstd" else {
            return readJSONLines(from: url)
        }
        // Stream via system/homebrew zstd if installed; tolerate non-zero exit from torn trailing frame.
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["zstd", "-dc", "--", url.path]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        proc.environment = env
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard let text = String(data: data, encoding: .utf8) else { return [] }
            return text.split(whereSeparator: \.isNewline).map(String.init)
        } catch {
            return []
        }
    }
}

/// Coarse pool-based burn rate estimator for hosted weekly pools (such as Grok Bot),
/// skipping upward pool resets just as `BalanceHistory` skips balance top-ups.
public struct PoolBurnEstimate: Equatable, Sendable {
    public var percentPerHour: Double
    public var estimatedTimeToEmpty: TimeInterval?
    public var resetsAt: Double?

    public init(percentPerHour: Double, estimatedTimeToEmpty: TimeInterval?, resetsAt: Double?) {
        self.percentPerHour = percentPerHour
        self.estimatedTimeToEmpty = estimatedTimeToEmpty
        self.resetsAt = resetsAt
    }
}

public enum GrokBotPoolEstimator {
    public static func estimate(from snapshots: [PoolSnapshot]) -> PoolBurnEstimate? {
        let valid = snapshots.filter { $0.sourceStatus == "ok" && $0.remainingPercent.isFinite }
            .sorted { $0.ts < $1.ts }
        guard valid.count >= 2, let latest = valid.last else { return nil }
        var totalDrop = 0.0
        var totalSeconds = 0.0
        for (prev, curr) in zip(valid, valid.dropFirst()) {
            let dt = curr.ts - prev.ts
            guard dt >= 60 else { continue }
            let drop = prev.remainingPercent - curr.remainingPercent
            if drop > 0 {
                totalDrop += drop
                totalSeconds += dt
            }
        }
        guard totalSeconds > 0, totalDrop > 0 else {
            return PoolBurnEstimate(percentPerHour: 0, estimatedTimeToEmpty: nil, resetsAt: latest.resetsAt)
        }
        let perHour = totalDrop / (totalSeconds / 3600.0)
        let tte = perHour > 0 ? (latest.remainingPercent / perHour) * 3600.0 : nil
        return PoolBurnEstimate(percentPerHour: perHour, estimatedTimeToEmpty: tte, resetsAt: latest.resetsAt)
    }
}
