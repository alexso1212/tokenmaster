import Foundation
import SQLite3

// MARK: - Error Type

enum SQLiteError: Error, LocalizedError {
    case openFailed(String)
    case queryFailed(String)

    var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "SQLite open failed: \(msg)"
        case .queryFailed(let msg): return "SQLite query failed: \(msg)"
        }
    }
}

// MARK: - Raw Data Structs

struct CostSummaryRaw: Sendable {
    var claudeToday: Double = 0
    var codexToday: Double = 0
    var claudeWeek: Double = 0
    var codexWeek: Double = 0
    var claudeMonth: Double = 0
    var codexMonth: Double = 0
}

struct ModelRowRaw: Sendable {
    var channel: String
    var costUsd: Double
}

struct SessionRowRaw: Sendable {
    var sessionId: String
    var cost: Double
    var turns: Int
    var lastTimestamp: Int64
    var channel: String
}

struct DailyCostRaw: Sendable {
    var dateString: String  // "2026-04-17" format
    var costUsd: Double
}

// MARK: - Actor

actor SQLiteReader {
    private var db: OpaquePointer?
    private let dbPath: String

    init(dbPath: String) {
        self.dbPath = dbPath
    }

    // MARK: - Lifecycle

    func open() throws {
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        let result = sqlite3_open_v2(dbPath, &db, flags, nil)
        guard result == SQLITE_OK else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error (code \(result))"
            throw SQLiteError.openFailed(msg)
        }
        sqlite3_busy_timeout(db, 250)
    }

    func close() {
        if db != nil {
            sqlite3_close(db)
            db = nil
        }
    }

    // MARK: - Queries

    func queryCostSummary() throws -> CostSummaryRaw {
        var summary = CostSummaryRaw()

        let todaySQL = """
            SELECT channel, SUM(cost_usd) FROM token_usage \
            WHERE timestamp >= cast(strftime('%s', 'now', 'start of day') as integer) \
            GROUP BY channel
            """

        let weekSQL = """
            SELECT channel, SUM(cost_usd) FROM token_usage \
            WHERE timestamp >= cast(strftime('%s', 'now', '-6 days', 'start of day') as integer) \
            GROUP BY channel
            """

        let monthSQL = """
            SELECT channel, SUM(cost_usd) FROM token_usage \
            WHERE timestamp >= cast(strftime('%s', 'now', 'start of month') as integer) \
            GROUP BY channel
            """

        // Today
        let todayRows = try executeQuery(todaySQL)
        for row in todayRows {
            guard let channel = row["channel"] as? String,
                  let cost = row["SUM(cost_usd)"] as? Double else { continue }
            if channel.hasPrefix("claude_") {
                summary.claudeToday += cost
            } else if channel.hasPrefix("codex_") {
                summary.codexToday += cost
            }
        }

        // This week
        let weekRows = try executeQuery(weekSQL)
        for row in weekRows {
            guard let channel = row["channel"] as? String,
                  let cost = row["SUM(cost_usd)"] as? Double else { continue }
            if channel.hasPrefix("claude_") {
                summary.claudeWeek += cost
            } else if channel.hasPrefix("codex_") {
                summary.codexWeek += cost
            }
        }

        // This month
        let monthRows = try executeQuery(monthSQL)
        for row in monthRows {
            guard let channel = row["channel"] as? String,
                  let cost = row["SUM(cost_usd)"] as? Double else { continue }
            if channel.hasPrefix("claude_") {
                summary.claudeMonth += cost
            } else if channel.hasPrefix("codex_") {
                summary.codexMonth += cost
            }
        }

        return summary
    }

    func querySessions(limit: Int = 25) throws -> [SessionRowRaw] {
        let sql = """
            SELECT session_id,
                   SUM(cost_usd) AS cost,
                   COUNT(*) AS turns,
                   MAX(timestamp) AS last_ts,
                   (SELECT channel FROM token_usage t2
                    WHERE t2.session_id = token_usage.session_id
                    ORDER BY timestamp DESC LIMIT 1) AS last_channel
            FROM token_usage
            WHERE timestamp >= cast(strftime('%s', 'now', '-6 days', 'start of day') as integer)
              AND cost_usd > 0
            GROUP BY session_id
            HAVING SUM(cost_usd) > 0.001
            ORDER BY last_ts DESC
            LIMIT \(limit)
            """

        let rows = try executeQuery(sql)
        return rows.compactMap { row -> SessionRowRaw? in
            guard let sessionId = row["session_id"] as? String,
                  let cost = row["cost"] as? Double else { return nil }
            let turns = (row["turns"] as? Double).map { Int($0) } ?? 0
            let lastTs = (row["last_ts"] as? Double).map { Int64($0) } ?? 0
            let channel = (row["last_channel"] as? String) ?? ""
            return SessionRowRaw(sessionId: sessionId, cost: cost, turns: turns,
                                 lastTimestamp: lastTs, channel: channel)
        }
    }

    func querySessionCosts(days: Int = 30) throws -> [(String, Double)] {
        let sql = """
            SELECT session_id, SUM(cost_usd) as cost FROM token_usage \
            WHERE timestamp >= cast(strftime('%s', 'now', '-\(days) days') as integer) \
            GROUP BY session_id HAVING cost > 0
            """
        let rows = try executeQuery(sql)
        return rows.compactMap { row -> (String, Double)? in
            guard let sid = row["session_id"] as? String,
                  let cost = row["cost"] as? Double else { return nil }
            return (sid, cost)
        }
    }

    func queryModelBreakdown(days: Int = 30) throws -> [ModelRowRaw] {
        let sql = """
            SELECT channel, SUM(cost_usd) as total FROM token_usage \
            WHERE timestamp >= cast(strftime('%s', 'now', '-\(days) days') as integer) \
            GROUP BY channel HAVING total > 0 ORDER BY total DESC
            """

        let rows = try executeQuery(sql)
        return rows.compactMap { row -> ModelRowRaw? in
            guard let channel = row["channel"] as? String,
                  let cost = row["total"] as? Double else { return nil }
            return ModelRowRaw(channel: channel, costUsd: cost)
        }
    }

    func queryDailyCosts(days: Int = 30) throws -> [DailyCostRaw] {
        let sql = """
            SELECT date(timestamp, 'unixepoch', 'localtime') as day,
                   SUM(cost_usd) as total
            FROM token_usage
            WHERE timestamp >= cast(strftime('%s', 'now', '-\(days) days', 'start of day') as integer)
            GROUP BY day
            ORDER BY day ASC
            """
        let rows = try executeQuery(sql)
        return rows.compactMap { row -> DailyCostRaw? in
            guard let day = row["day"] as? String,
                  let cost = row["total"] as? Double else { return nil }
            return DailyCostRaw(dateString: day, costUsd: cost)
        }
    }

    // MARK: - Private Helper

    private func executeQuery(_ sql: String) throws -> [[String: Any]] {
        guard let db else {
            throw SQLiteError.queryFailed("Database is not open")
        }

        var stmt: OpaquePointer?
        let prepResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepResult == SQLITE_OK, let stmt else {
            let msg = String(cString: sqlite3_errmsg(db))
            throw SQLiteError.queryFailed(msg)
        }
        defer { sqlite3_finalize(stmt) }

        var results: [[String: Any]] = []

        while sqlite3_step(stmt) == SQLITE_ROW {
            var row: [String: Any] = [:]
            let columnCount = sqlite3_column_count(stmt)
            for i in 0..<columnCount {
                let columnName = String(cString: sqlite3_column_name(stmt, i))
                let columnType = sqlite3_column_type(stmt, i)
                switch columnType {
                case SQLITE_TEXT:
                    if let text = sqlite3_column_text(stmt, i) {
                        row[columnName] = String(cString: text)
                    }
                case SQLITE_FLOAT:
                    row[columnName] = sqlite3_column_double(stmt, i)
                case SQLITE_INTEGER:
                    row[columnName] = Double(sqlite3_column_int64(stmt, i))
                case SQLITE_NULL:
                    break
                default:
                    // Fallback: try text representation
                    if let text = sqlite3_column_text(stmt, i) {
                        row[columnName] = String(cString: text)
                    }
                }
            }
            results.append(row)
        }

        return results
    }
}
