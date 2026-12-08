import Foundation
import SQLite3

/// Normalized single-turn or single-request usage event across local Coding CLIs.
public struct UsageEvent: Codable, Equatable, Sendable {
    public var dedupKey: String
    public var ts: Double
    public var cli: String
    public var project: String
    public var sessionID: String
    public var isSubagent: Bool
    public var model: String
    public var freshInput: Int
    public var cacheRead: Int
    public var cacheWrite: Int
    public var billableOutput: Int
    public var costUSDMicros: Int?
    public var weightedUnits: Double
    public var rawMetaJSON: String?

    public init(
        dedupKey: String,
        ts: Double,
        cli: String,
        project: String = "unknown",
        sessionID: String,
        isSubagent: Bool = false,
        model: String,
        freshInput: Int,
        cacheRead: Int = 0,
        cacheWrite: Int = 0,
        billableOutput: Int,
        costUSDMicros: Int? = nil,
        weightedUnits: Double? = nil,
        rawMetaJSON: String? = nil
    ) {
        self.dedupKey = dedupKey
        self.ts = ts
        self.cli = cli
        self.project = project.isEmpty ? "unknown" : project
        self.sessionID = sessionID
        self.isSubagent = isSubagent
        self.model = model.isEmpty ? cli : model
        self.freshInput = max(0, freshInput)
        self.cacheRead = max(0, cacheRead)
        self.cacheWrite = max(0, cacheWrite)
        self.billableOutput = max(0, billableOutput)
        self.costUSDMicros = costUSDMicros
        self.weightedUnits = weightedUnits ?? Self.defaultWeightedUnits(
            freshInput: self.freshInput,
            cacheRead: self.cacheRead,
            cacheWrite: self.cacheWrite,
            billableOutput: self.billableOutput
        )
        self.rawMetaJSON = rawMetaJSON
    }

    public static func defaultWeightedUnits(
        freshInput: Int,
        cacheRead: Int,
        cacheWrite: Int,
        billableOutput: Int
    ) -> Double {
        Double(freshInput) * 1.0
            + Double(cacheWrite) * 1.25
            + Double(cacheRead) * 0.10
            + Double(billableOutput) * 5.0
    }
}

public struct SourceCursor: Codable, Equatable, Sendable {
    public var sourceKey: String
    public var cli: String
    public var inode: Int64?
    public var byteOffset: Int64
    public var watermarkMs: Int64
    public var stateJSON: String?
    public var updatedAt: Double

    public init(
        sourceKey: String,
        cli: String,
        inode: Int64? = nil,
        byteOffset: Int64 = 0,
        watermarkMs: Int64 = 0,
        stateJSON: String? = nil,
        updatedAt: Double = Date().timeIntervalSince1970
    ) {
        self.sourceKey = sourceKey
        self.cli = cli
        self.inode = inode
        self.byteOffset = byteOffset
        self.watermarkMs = watermarkMs
        self.stateJSON = stateJSON
        self.updatedAt = updatedAt
    }
}

/// Account-level quota pool reading (used for Grok Bot weekly pools and subscription windows).
public struct PoolSnapshot: Codable, Equatable, Sendable {
    public var provider: String
    public var ts: Double
    public var usedPercent: Double
    public var remainingPercent: Double
    public var resetsAt: Double?
    public var windowSeconds: Int?
    public var sourceStatus: String

    public init(
        provider: String,
        ts: Double,
        usedPercent: Double,
        remainingPercent: Double? = nil,
        resetsAt: Double? = nil,
        windowSeconds: Int? = nil,
        sourceStatus: String = "ok"
    ) {
        let clampedUsed = min(100, max(0, usedPercent))
        self.provider = provider
        self.ts = ts
        self.usedPercent = clampedUsed
        self.remainingPercent = remainingPercent.map { min(100, max(0, $0)) } ?? max(0, 100 - clampedUsed)
        self.resetsAt = resetsAt
        self.windowSeconds = windowSeconds
        self.sourceStatus = sourceStatus
    }
}

public enum SpikeReason: String, Codable, Equatable, Sendable {
    case retryLoop = "RETRY_LOOP"
    case cacheMiss = "CACHE_MISS"
    case contextBloat = "CONTEXT_BLOAT"
    case parallelBurst = "PARALLEL_BURST"
}

public struct SpikeAlert: Codable, Equatable, Sendable {
    public var windowStart: Double
    public var windowEnd: Double
    public var multiplier: Double
    public var topCLI: String
    public var topProject: String
    public var topSessionID: String?
    public var reason: SpikeReason
    public var summary: String
    public var dismissed: Bool

    public init(
        windowStart: Double,
        windowEnd: Double,
        multiplier: Double,
        topCLI: String,
        topProject: String,
        topSessionID: String? = nil,
        reason: SpikeReason,
        summary: String,
        dismissed: Bool = false
    ) {
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.multiplier = multiplier
        self.topCLI = topCLI
        self.topProject = topProject
        self.topSessionID = topSessionID
        self.reason = reason
        self.summary = summary
        self.dismissed = dismissed
    }
}

public enum LocalUsageStoreError: Error, Equatable, Sendable {
    case openFailed(String)
    case executeFailed(String)
    case prepareFailed(String)
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Zero-dependency local SQLite store (WAL mode) for cross-CLI usage events, cursors,
/// pool snapshots, and spike alerts.
public final class LocalUsageStore: @unchecked Sendable {
    private let lock = NSLock()
    private var db: OpaquePointer?
    public let url: URL

    private static let schemaSQL = """
    CREATE TABLE IF NOT EXISTS source_cursors (
        source_key      TEXT PRIMARY KEY,
        cli             TEXT NOT NULL,
        inode           INTEGER,
        byte_offset     INTEGER NOT NULL DEFAULT 0,
        watermark_ms    INTEGER NOT NULL DEFAULT 0,
        state_json      TEXT,
        updated_at      REAL NOT NULL
    );

    CREATE TABLE IF NOT EXISTS usage_events (
        id                  INTEGER PRIMARY KEY AUTOINCREMENT,
        dedup_key           TEXT NOT NULL UNIQUE,
        ts                  REAL NOT NULL,
        cli                 TEXT NOT NULL,
        project             TEXT NOT NULL,
        session_id          TEXT NOT NULL,
        is_subagent         INTEGER NOT NULL DEFAULT 0,
        model               TEXT NOT NULL,
        fresh_input         INTEGER NOT NULL DEFAULT 0,
        cache_read          INTEGER NOT NULL DEFAULT 0,
        cache_write         INTEGER NOT NULL DEFAULT 0,
        billable_output     INTEGER NOT NULL DEFAULT 0,
        cost_usd_micros     INTEGER,
        weighted_units      REAL NOT NULL,
        raw_meta_json       TEXT
    );
    CREATE INDEX IF NOT EXISTS idx_usage_ts ON usage_events(ts);
    CREATE INDEX IF NOT EXISTS idx_usage_cli_ts ON usage_events(cli, ts);
    CREATE INDEX IF NOT EXISTS idx_usage_session_ts ON usage_events(session_id, ts);

    CREATE TABLE IF NOT EXISTS pool_snapshots (
        id              INTEGER PRIMARY KEY AUTOINCREMENT,
        provider        TEXT NOT NULL,
        ts              REAL NOT NULL,
        used_pct        REAL NOT NULL,
        remain_pct      REAL NOT NULL,
        resets_at       REAL,
        window_sec      INTEGER,
        source_status   TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_pool_provider_ts ON pool_snapshots(provider, ts DESC);

    CREATE TABLE IF NOT EXISTS spike_alerts (
        id              INTEGER PRIMARY KEY AUTOINCREMENT,
        window_start    REAL NOT NULL,
        window_end      REAL NOT NULL,
        multiplier      REAL NOT NULL,
        top_cli         TEXT NOT NULL,
        top_project     TEXT NOT NULL,
        top_session_id  TEXT,
        reason_code     TEXT NOT NULL,
        summary         TEXT NOT NULL,
        dismissed       INTEGER NOT NULL DEFAULT 0
    );
    """

    private static let upsertEventSQL = """
    INSERT INTO usage_events (
        dedup_key, ts, cli, project, session_id, is_subagent, model,
        fresh_input, cache_read, cache_write, billable_output,
        cost_usd_micros, weighted_units, raw_meta_json
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(dedup_key) DO UPDATE SET
        fresh_input     = MAX(usage_events.fresh_input, excluded.fresh_input),
        cache_read      = MAX(usage_events.cache_read, excluded.cache_read),
        cache_write     = MAX(usage_events.cache_write, excluded.cache_write),
        billable_output = MAX(usage_events.billable_output, excluded.billable_output),
        cost_usd_micros = COALESCE(
            MAX(usage_events.cost_usd_micros, excluded.cost_usd_micros),
            excluded.cost_usd_micros,
            usage_events.cost_usd_micros
        ),
        weighted_units  = MAX(usage_events.weighted_units, excluded.weighted_units),
        ts              = MAX(usage_events.ts, excluded.ts);
    """

    public init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed"
            if let handle { sqlite3_close(handle) }
            throw LocalUsageStoreError.openFailed(msg)
        }
        self.db = handle
        sqlite3_busy_timeout(handle, 5000)
        try executeLocked("PRAGMA journal_mode=WAL;")
        try executeLocked("PRAGMA synchronous=NORMAL;")
        try executeLocked(Self.schemaSQL)
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        if let db {
            sqlite3_close(db)
            self.db = nil
        }
    }

    private func executeLocked(_ sql: String) throws {
        guard let db else { throw LocalUsageStoreError.executeFailed("database closed") }
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let message = errMsg.map { String(cString: $0) } ?? "unknown sqlite error"
            sqlite3_free(errMsg)
            throw LocalUsageStoreError.executeFailed(message)
        }
    }

    private func bindText(_ stmt: OpaquePointer, index: Int32, value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    @discardableResult
    public func upsertEvents(_ events: [UsageEvent]) throws -> Int {
        guard !events.isEmpty else { return 0 }
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw LocalUsageStoreError.executeFailed("database closed") }

        try executeLocked("BEGIN IMMEDIATE;")
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, Self.upsertEventSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            let msg = String(cString: sqlite3_errmsg(db))
            _ = try? executeLocked("ROLLBACK;")
            throw LocalUsageStoreError.prepareFailed(msg)
        }
        defer { sqlite3_finalize(stmt) }

        do {
            for e in events {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                bindText(stmt, index: 1, value: e.dedupKey)
                sqlite3_bind_double(stmt, 2, e.ts)
                bindText(stmt, index: 3, value: e.cli)
                bindText(stmt, index: 4, value: e.project)
                bindText(stmt, index: 5, value: e.sessionID)
                sqlite3_bind_int(stmt, 6, e.isSubagent ? 1 : 0)
                bindText(stmt, index: 7, value: e.model)
                sqlite3_bind_int64(stmt, 8, Int64(e.freshInput))
                sqlite3_bind_int64(stmt, 9, Int64(e.cacheRead))
                sqlite3_bind_int64(stmt, 10, Int64(e.cacheWrite))
                sqlite3_bind_int64(stmt, 11, Int64(e.billableOutput))
                if let micros = e.costUSDMicros {
                    sqlite3_bind_int64(stmt, 12, Int64(micros))
                } else {
                    sqlite3_bind_null(stmt, 12)
                }
                sqlite3_bind_double(stmt, 13, e.weightedUnits)
                bindText(stmt, index: 14, value: e.rawMetaJSON)

                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    throw LocalUsageStoreError.executeFailed(String(cString: sqlite3_errmsg(db)))
                }
            }
            try executeLocked("COMMIT;")
            return events.count
        } catch {
            _ = try? executeLocked("ROLLBACK;")
            throw error
        }
    }

    public func fetchEvents(since: Double? = nil, until: Double? = nil, cli: String? = nil) throws -> [UsageEvent] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw LocalUsageStoreError.executeFailed("database closed") }

        var clauses: [String] = []
        if since != nil { clauses.append("ts >= ?") }
        if until != nil { clauses.append("ts <= ?") }
        if cli != nil { clauses.append("cli = ?") }
        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let sql = """
        SELECT dedup_key, ts, cli, project, session_id, is_subagent, model,
               fresh_input, cache_read, cache_write, billable_output,
               cost_usd_micros, weighted_units, raw_meta_json
        FROM usage_events
        \(whereSQL)
        ORDER BY ts ASC, id ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw LocalUsageStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        var idx: Int32 = 1
        if let since { sqlite3_bind_double(stmt, idx, since); idx += 1 }
        if let until { sqlite3_bind_double(stmt, idx, until); idx += 1 }
        if let cli { bindText(stmt, index: idx, value: cli) }

        var out: [UsageEvent] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let costMicros: Int? = sqlite3_column_type(stmt, 11) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, 11))
            let rawMeta: String? = sqlite3_column_type(stmt, 13) == SQLITE_NULL ? nil : String(cString: sqlite3_column_text(stmt, 13))
            out.append(UsageEvent(
                dedupKey: String(cString: sqlite3_column_text(stmt, 0)),
                ts: sqlite3_column_double(stmt, 1),
                cli: String(cString: sqlite3_column_text(stmt, 2)),
                project: String(cString: sqlite3_column_text(stmt, 3)),
                sessionID: String(cString: sqlite3_column_text(stmt, 4)),
                isSubagent: sqlite3_column_int(stmt, 5) != 0,
                model: String(cString: sqlite3_column_text(stmt, 6)),
                freshInput: Int(sqlite3_column_int64(stmt, 7)),
                cacheRead: Int(sqlite3_column_int64(stmt, 8)),
                cacheWrite: Int(sqlite3_column_int64(stmt, 9)),
                billableOutput: Int(sqlite3_column_int64(stmt, 10)),
                costUSDMicros: costMicros,
                weightedUnits: sqlite3_column_double(stmt, 12),
                rawMetaJSON: rawMeta
            ))
        }
        return out
    }

    public func saveCursor(_ cursor: SourceCursor) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw LocalUsageStoreError.executeFailed("database closed") }
        let sql = """
        INSERT INTO source_cursors (source_key, cli, inode, byte_offset, watermark_ms, state_json, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(source_key) DO UPDATE SET
            cli          = excluded.cli,
            inode        = excluded.inode,
            byte_offset  = excluded.byte_offset,
            watermark_ms = excluded.watermark_ms,
            state_json   = excluded.state_json,
            updated_at   = excluded.updated_at;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw LocalUsageStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: cursor.sourceKey)
        bindText(stmt, index: 2, value: cursor.cli)
        if let inode = cursor.inode { sqlite3_bind_int64(stmt, 3, inode) } else { sqlite3_bind_null(stmt, 3) }
        sqlite3_bind_int64(stmt, 4, cursor.byteOffset)
        sqlite3_bind_int64(stmt, 5, cursor.watermarkMs)
        bindText(stmt, index: 6, value: cursor.stateJSON)
        sqlite3_bind_double(stmt, 7, cursor.updatedAt)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LocalUsageStoreError.executeFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func loadCursor(for sourceKey: String) throws -> SourceCursor? {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw LocalUsageStoreError.executeFailed("database closed") }
        let sql = "SELECT source_key, cli, inode, byte_offset, watermark_ms, state_json, updated_at FROM source_cursors WHERE source_key = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw LocalUsageStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: sourceKey)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        let inode: Int64? = sqlite3_column_type(stmt, 2) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 2)
        let stateJSON: String? = sqlite3_column_type(stmt, 5) == SQLITE_NULL ? nil : String(cString: sqlite3_column_text(stmt, 5))
        return SourceCursor(
            sourceKey: String(cString: sqlite3_column_text(stmt, 0)),
            cli: String(cString: sqlite3_column_text(stmt, 1)),
            inode: inode,
            byteOffset: sqlite3_column_int64(stmt, 3),
            watermarkMs: sqlite3_column_int64(stmt, 4),
            stateJSON: stateJSON,
            updatedAt: sqlite3_column_double(stmt, 6)
        )
    }

    public func recordPoolSnapshot(_ snapshot: PoolSnapshot) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw LocalUsageStoreError.executeFailed("database closed") }
        let sql = """
        INSERT INTO pool_snapshots (provider, ts, used_pct, remain_pct, resets_at, window_sec, source_status)
        VALUES (?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw LocalUsageStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: snapshot.provider)
        sqlite3_bind_double(stmt, 2, snapshot.ts)
        sqlite3_bind_double(stmt, 3, snapshot.usedPercent)
        sqlite3_bind_double(stmt, 4, snapshot.remainingPercent)
        if let r = snapshot.resetsAt { sqlite3_bind_double(stmt, 5, r) } else { sqlite3_bind_null(stmt, 5) }
        if let w = snapshot.windowSeconds { sqlite3_bind_int(stmt, 6, Int32(w)) } else { sqlite3_bind_null(stmt, 6) }
        bindText(stmt, index: 7, value: snapshot.sourceStatus)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LocalUsageStoreError.executeFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func recentPoolSnapshots(provider: String, limit: Int = 64) throws -> [PoolSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw LocalUsageStoreError.executeFailed("database closed") }
        let sql = """
        SELECT provider, ts, used_pct, remain_pct, resets_at, window_sec, source_status
        FROM pool_snapshots
        WHERE provider = ?
        ORDER BY ts ASC
        LIMIT ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw LocalUsageStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: provider)
        sqlite3_bind_int(stmt, 2, Int32(max(1, limit)))
        var out: [PoolSnapshot] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let resetsAt: Double? = sqlite3_column_type(stmt, 4) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 4)
            let windowSec: Int? = sqlite3_column_type(stmt, 5) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 5))
            out.append(PoolSnapshot(
                provider: String(cString: sqlite3_column_text(stmt, 0)),
                ts: sqlite3_column_double(stmt, 1),
                usedPercent: sqlite3_column_double(stmt, 2),
                remainingPercent: sqlite3_column_double(stmt, 3),
                resetsAt: resetsAt,
                windowSeconds: windowSec,
                sourceStatus: String(cString: sqlite3_column_text(stmt, 6))
            ))
        }
        return out
    }

    public func recordSpikeAlert(_ alert: SpikeAlert) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw LocalUsageStoreError.executeFailed("database closed") }
        let sql = """
        INSERT INTO spike_alerts (window_start, window_end, multiplier, top_cli, top_project, top_session_id, reason_code, summary, dismissed)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw LocalUsageStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, alert.windowStart)
        sqlite3_bind_double(stmt, 2, alert.windowEnd)
        sqlite3_bind_double(stmt, 3, alert.multiplier)
        bindText(stmt, index: 4, value: alert.topCLI)
        bindText(stmt, index: 5, value: alert.topProject)
        bindText(stmt, index: 6, value: alert.topSessionID)
        bindText(stmt, index: 7, value: alert.reason.rawValue)
        bindText(stmt, index: 8, value: alert.summary)
        sqlite3_bind_int(stmt, 9, alert.dismissed ? 1 : 0)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw LocalUsageStoreError.executeFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func pruneOlderThan(cutoff: Double) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let db else { throw LocalUsageStoreError.executeFailed("database closed") }
        for table in ["usage_events", "pool_snapshots"] {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "DELETE FROM \(table) WHERE ts < ?;", -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw LocalUsageStoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, cutoff)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw LocalUsageStoreError.executeFailed(String(cString: sqlite3_errmsg(db)))
            }
        }
    }
}
