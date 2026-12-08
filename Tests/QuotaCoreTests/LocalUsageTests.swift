import Foundation
import CryptoKit
import SQLite3
import QuotaCore

extension QuotaTests {
    private func directoryDigest(at root: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else { return result }
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values.isRegularFile == true else { continue }
            let data = try Data(contentsOf: fileURL)
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let rel = fileURL.path.replacingOccurrences(of: root.path + "/", with: "")
            result[rel] = hash
        }
        return result
    }

    func testLocalUsageAndBurnRate() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rex-quota-usage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try LocalUsageStore(url: dir.appendingPathComponent("quota.db"))
        defer { store.close() }

        // 1. Claude streaming multi-line dedup (same message.id keeps max per field).
        let claudeFile = dir.appendingPathComponent("claude-session.jsonl")
        let claudeLines = [
            #"{"type":"assistant","timestamp":"2026-12-08T10:00:01Z","message":{"id":"msg_01","model":"claude-sonnet-4","usage":{"input_tokens":1000,"output_tokens":120,"cache_read_input_tokens":5000,"cache_creation_input_tokens":200}}}"#,
            #"{"type":"assistant","timestamp":"2026-12-08T10:00:02Z","message":{"id":"msg_01","model":"claude-sonnet-4","usage":{"input_tokens":1000,"output_tokens":380,"cache_read_input_tokens":5000,"cache_creation_input_tokens":200}}}"#,
            #"{"type":"assistant","timestamp":"2026-12-08T10:00:03Z","message":{"id":"msg_01","model":"claude-sonnet-4","usage":{"input_tokens":1000,"output_tokens":510,"cache_read_input_tokens":5000,"cache_creation_input_tokens":200}}}"#
        ]
        try Data(claudeLines.joined(separator: "\n").utf8).write(to: claudeFile)
        try store.upsertEvents(LocalLogAdapters.parseClaudeJSONL(at: claudeFile, project: "wenlu"))
        let claudeRows = try store.fetchEvents(cli: "claude")
        try expect(claudeRows.count == 1 && claudeRows[0].freshInput == 1000 && claudeRows[0].billableOutput == 510,
                   "Claude streaming dedup must collapse to 1 row with max output_tokens=510")

        // 2. Codex fork replay skip before task_started + cumulative delta + cache strip.
        let codexFile = dir.appendingPathComponent("rollout-fork.jsonl")
        var codexLines: [String] = [
            #"{"type":"session_meta","payload":{"forked_from_id":"parent_01"}}"#
        ]
        for i in 1...5 {
            codexLines.append(#"{"type":"event_msg","timestamp":"2026-12-08T10:00:0\#(i)Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\#(i * 10000),"cached_input_tokens":\#(i * 8000),"cache_write_input_tokens":0,"output_tokens":\#(i * 200)}}}}"#)
        }
        codexLines.append(#"{"type":"task_started","timestamp":"2026-12-08T10:01:00Z"}"#)
        codexLines.append(#"{"type":"event_msg","timestamp":"2026-12-08T10:01:10Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":55000,"cached_input_tokens":43000,"cache_write_input_tokens":500,"output_tokens":1300}}}}"#)
        codexLines.append(#"{"type":"event_msg","timestamp":"2026-12-08T10:01:20Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":60000,"cached_input_tokens":47000,"cache_write_input_tokens":500,"output_tokens":1800}}}}"#)
        try Data(codexLines.joined(separator: "\n").utf8).write(to: codexFile)
        try store.upsertEvents(LocalLogAdapters.parseCodexJSONL(at: codexFile, project: "clhub"))
        let codexRows = try store.fetchEvents(cli: "codex")
        let codexFresh = codexRows.reduce(0) { $0 + $1.freshInput }
        let codexCached = codexRows.reduce(0) { $0 + $1.cacheRead }
        let codexWrite = codexRows.reduce(0) { $0 + $1.cacheWrite }
        let codexOut = codexRows.reduce(0) { $0 + $1.billableOutput }
        try expect(codexRows.count == 2 && codexFresh == 2500 && codexCached == 7000 && codexWrite == 500 && codexOut == 800,
                   "Codex fork replay must skip pre-task_started history and compute exact cache-stripped deltas")

        // 3. Gemini CLI (both single-JSON legacy and JSONL $set + cached strip + thoughts as output).
        let geminiFile = dir.appendingPathComponent("session-2026-12-08-abc12345.jsonl")
        let geminiLines = [
            #"{"$set":{"message":{"id":"g1","type":"gemini","model":"gemini-3.6-pro","timestamp":"2026-12-08T10:02:00Z","tokens":{"input":20000,"cached":15000,"output":400,"thoughts":600}}}}"#
        ]
        try Data(geminiLines.joined(separator: "\n").utf8).write(to: geminiFile)
        try store.upsertEvents(LocalLogAdapters.parseGeminiSession(at: geminiFile, project: "quota"))
        let geminiRows = try store.fetchEvents(cli: "gemini")
        try expect(geminiRows.count == 1 && geminiRows[0].freshInput == 5000 && geminiRows[0].cacheRead == 15000 && geminiRows[0].billableOutput == 1000,
                   "Gemini CLI must carve cached out of input and fold thoughts into billableOutput")

        // 4. DeepSeek Harness (dsh): newest generation only + compaction additive + torn trailing line.
        let dshDir = dir.appendingPathComponent("dsh_sess_01", isDirectory: true)
        try FileManager.default.createDirectory(at: dshDir, withIntermediateDirectories: true)
        try Data(#"{"seq":1,"timestamp":1796720000,"data":{"usage":{"uncachedInputTokens":99999,"outputTokens":99999}}}"#.utf8)
            .write(to: dshDir.appendingPathComponent("session.jsonl"))
        let dshV2 = [
            #"{"seq":1,"timestamp":1796720100,"data":{"model":"deepseek-v4","usage":{"uncachedInputTokens":1200,"cacheReadTokens":8000,"outputTokens":300}}}"#,
            #"{"seq":2,"type":"compaction/summary","timestamp":1796720200,"data":{"model":"deepseek-v4","usage":{"uncachedInputTokens":500,"cacheReadTokens":4000,"outputTokens":200}}}"#,
            #"{"seq":3,"data":{"usag"#
        ].joined(separator: "\n")
        try Data(dshV2.utf8).write(to: dshDir.appendingPathComponent("session.v2.jsonl"))
        try store.upsertEvents(LocalLogAdapters.parseDeepSeekHarnessSessionDir(at: dshDir, project: "quota"))
        let dshRows = try store.fetchEvents(cli: "dsh")
        try expect(dshRows.count == 2
                   && dshRows.reduce(0) { $0 + $1.freshInput } == 1700
                   && dshRows.reduce(0) { $0 + $1.billableOutput } == 500,
                   "DSH must read only newest generation, add compaction/summary, and tolerate torn tail")

        // 5. OpenCode read-only SQLite under concurrent WAL write lock + corrupted JSON skip.
        let ocURL = dir.appendingPathComponent("opencode.db")
        var ocDB: OpaquePointer?
        try expect(sqlite3_open_v2(ocURL.path, &ocDB, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, "create mock opencode.db")
        defer { if let ocDB { sqlite3_close(ocDB) } }
        let setupSQL = """
        PRAGMA journal_mode=WAL;
        CREATE TABLE session (id TEXT PRIMARY KEY, directory TEXT, parent_id TEXT);
        CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, data TEXT);
        INSERT INTO session VALUES ('s1', '/Users/demo/wenlu', NULL);
        INSERT INTO message VALUES ('m1', 's1', '{"role":"assistant","modelID":"gpt-5","time":{"created":1796720000000},"tokens":{"input":4000,"output":600,"reasoning":200,"cache":{"read":1000,"write":0}},"cost":0.012}');
        INSERT INTO message VALUES ('m_bad', 's1', '{corrupted_json');
        """
        try expect(sqlite3_exec(ocDB, setupSQL, nil, nil, nil) == SQLITE_OK, "seed mock opencode.db")
        try expect(sqlite3_exec(ocDB, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK, "hold concurrent write lock")
        let ocEvents: [UsageEvent]
        do {
            ocEvents = try LocalLogAdapters.pollOpenCodeDB(at: ocURL, watermarkMs: 0)
            _ = sqlite3_exec(ocDB, "ROLLBACK;", nil, nil, nil)
        } catch {
            _ = sqlite3_exec(ocDB, "ROLLBACK;", nil, nil, nil)
            throw error
        }
        try store.upsertEvents(ocEvents)
        let ocRows = try store.fetchEvents(cli: "opencode")
        try expect(ocRows.count == 1 && ocRows[0].freshInput == 4000 && ocRows[0].billableOutput == 800 && ocRows[0].costUSDMicros == 12_000,
                   "OpenCode read-only poll must succeed during WAL write lock and skip malformed JSON")

        // 6. Grok Build CLI cache & reasoning strip + costUsdTicks conversion.
        let grokDir = dir.appendingPathComponent("grok_sess_01", isDirectory: true)
        try FileManager.default.createDirectory(at: grokDir, withIntermediateDirectories: true)
        let grokFile = grokDir.appendingPathComponent("updates.jsonl")
        let grokLine = #"{"timestamp":1796720500,"method":"_x.ai/session/update","params":{"update":{"sessionUpdate":"turn_completed","prompt_id":"p_01","usage":{"modelUsage":{"grok-4.7-build":{"inputTokens":100000,"cachedReadTokens":80000,"cacheCreationTokens":5000,"outputTokens":2000,"reasoningTokens":1500,"costUsdTicks":12340000}}}}}}"#
        try Data((grokLine + "\n").utf8).write(to: grokFile)
        try store.upsertEvents(LocalLogAdapters.parseGrokBuildJSONL(at: grokFile, project: "quota"))
        let grokRows = try store.fetchEvents(cli: "grok_cli")
        try expect(grokRows.count == 1
                   && grokRows[0].freshInput == 15_000
                   && grokRows[0].cacheRead == 80_000
                   && grokRows[0].cacheWrite == 5_000
                   && grokRows[0].billableOutput == 2_000
                   && grokRows[0].costUSDMicros == 1_234,
                   "Grok Build CLI must strip cache, not double-count reasoningTokens, and convert costUsdTicks")

        // 7. Grok Bot pool estimator skips upward weekly pool reset.
        let poolSnaps = [
            PoolSnapshot(provider: "grok_bot", ts: 1000, usedPercent: 20, resetsAt: 100_000),
            PoolSnapshot(provider: "grok_bot", ts: 4600, usedPercent: 30, resetsAt: 100_000),
            PoolSnapshot(provider: "grok_bot", ts: 8200, usedPercent: 5, resetsAt: 700_000) // weekly reset
        ]
        for s in poolSnaps { try store.recordPoolSnapshot(s) }
        let storedSnaps = try store.recentPoolSnapshots(provider: "grok_bot")
        let est = GrokBotPoolEstimator.estimate(from: storedSnaps)
        try expect(est != nil && abs((est?.percentPerHour ?? 0) - 10.0) < 0.01,
                   "Grok Bot pool estimator must measure 10%/h and skip upward pool reset")

        // 8. BurnRateEngine: dual-window rate + 4-class Spike Attribution (RETRY_LOOP, CONTEXT_BLOAT, PARALLEL_BURST).
        let baseNow = Date(timeIntervalSince1970: 1_800_021_600)
        let nowTs = baseNow.timeIntervalSince1970
        // Seed 5 calm baseline 5-minute buckets (~10k units each).
        var synth: [UsageEvent] = []
        for b in 1...5 {
            synth.append(UsageEvent(
                dedupKey: "base:\(b)",
                ts: nowTs - Double(b) * 3600,
                cli: "claude",
                project: "wenlu",
                sessionID: "calm",
                model: "claude-sonnet-4",
                freshInput: 5000,
                billableOutput: 1000 // weighted = 10,000
            ))
        }
        // Trigger RETRY_LOOP: 8 rapid calls in 3m with short output (<400) & rising context.
        for i in 0..<8 {
            synth.append(UsageEvent(
                dedupKey: "retry:\(i)",
                ts: nowTs - 120 + Double(i) * 15,
                cli: "claude",
                project: "wenlu",
                sessionID: "stuck_sess",
                model: "claude-sonnet-4",
                freshInput: 10_000 + i * 2000,
                cacheRead: 20_000,
                billableOutput: 150
            ))
        }
        let retryReport = BurnRateEngine.evaluate(
            events: synth,
            remainingUnits: 200_000,
            remainingPercent: 40,
            resetRemainingSeconds: 3600,
            now: baseNow
        )
        try expect(retryReport.status == .burn && retryReport.spike?.reason == .retryLoop,
                   "BurnRateEngine must flag BURN and classify 8 rapid short-output calls as RETRY_LOOP")

        // Trigger CONTEXT_BLOAT: 3 consecutive turns >= 120K rising.
        var bloatEvents = Array(synth.prefix(5))
        for i in 0..<3 {
            bloatEvents.append(UsageEvent(
                dedupKey: "bloat:\(i)",
                ts: nowTs - 90 + Double(i) * 30,
                cli: "codex",
                project: "rex-quota",
                sessionID: "huge_sess",
                model: "codex",
                freshInput: 20_000 + i * 10_000,
                cacheRead: 110_000 + i * 10_000,
                billableOutput: 2000
            ))
        }
        let bloatReport = BurnRateEngine.evaluate(events: bloatEvents, now: baseNow)
        try expect(bloatReport.spike?.reason == .contextBloat,
                   "BurnRateEngine must classify 3 rising >=120K turns as CONTEXT_BLOAT")

        // Trigger PARALLEL_BURST: 3 distinct sessions active in 5m.
        var burstEvents = Array(synth.prefix(5))
        for (i, cli) in ["claude", "codex", "dsh"].enumerated() {
            burstEvents.append(UsageEvent(
                dedupKey: "burst:\(i)",
                ts: nowTs - 60 + Double(i) * 10,
                cli: cli,
                project: "proj\(i)",
                sessionID: "par_\(i)",
                model: cli,
                freshInput: 25_000,
                billableOutput: 2000
            ))
        }
        let burstReport = BurnRateEngine.evaluate(events: burstEvents, now: baseNow)
        try expect(burstReport.spike?.reason == .parallelBurst && burstReport.cliShares.count >= 3,
                   "BurnRateEngine must classify 3 concurrent sessions as PARALLEL_BURST")
        try expect(burstReport.detail(forProviderID: "deepseek")?.cli == "dsh"
                   && burstReport.detail(forProviderID: "deepseek")?.topProject == "proj2"
                   && burstReport.detail(forProviderID: "deepseek")?.requestCount == 1
                   && burstReport.detail(forProviderID: "grok") == nil,
                   "provider detail mapping must isolate each provider to its own CLI and return nil when unused")
        try expect(burstReport.dailyTrend7d.count == 7 && burstReport.dailyTrend7d.last?.isToday == true
                   && (burstReport.dailyTrend7d.last?.weightedUnits ?? 0) > 0,
                   "BurnRateEngine must emit 7 ordered local-calendar daily buckets ending with today")

        // 9. Zero external side effects: external home snapshot hashes strictly unchanged.
        let extRoot = dir.appendingPathComponent("external_homes", isDirectory: true)
        try FileManager.default.createDirectory(at: extRoot, withIntermediateDirectories: true)
        let extConfig = extRoot.appendingPathComponent(".claude.json")
        try Data(#"{"primaryApiKey":"never-touch"}"#.utf8).write(to: extConfig)
        let extLog = extRoot.appendingPathComponent("s.jsonl")
        try Data((claudeLines[0] + "\n").utf8).write(to: extLog)
        let before = try directoryDigest(at: extRoot)
        _ = LocalLogAdapters.parseClaudeJSONL(at: extLog)
        let after = try directoryDigest(at: extRoot)
        try expect(before == after, "adapters must have zero external file side effects")
    }
}
