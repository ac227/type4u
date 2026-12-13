import Foundation
import SQLite3

public enum MemoryStoreError: Error, LocalizedError {
    case open(String)
    case sqlite(String)
    case missingSchema

    public var errorDescription: String? {
        switch self {
        case .open(let message): return "无法打开记忆数据库：\(message)"
        case .sqlite(let message): return "数据库错误：\(message)"
        case .missingSchema: return "缺少 schema.sql"
        }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Long-term memory backed by the local SQLite database.
///
/// This type is deliberately not thread-safe. It is owned by `EngineService`
/// (an actor) and must only be used from there, except in single-threaded tests.
public final class MemoryStore {
    private var db: OpaquePointer?
    public let path: String

    public init(path: String) throws {
        self.path = path
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            if let handle { sqlite3_close_v2(handle) }
            throw MemoryStoreError.open(message)
        }
        self.db = handle
        sqlite3_busy_timeout(handle, 2_000)

        guard let schemaURL = CoreResources.url(forResource: "schema", withExtension: "sql") else {
            throw MemoryStoreError.missingSchema
        }
        let schema = try String(contentsOf: schemaURL, encoding: .utf8)
        try execute(schema)
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
    }

    // MARK: - Low-level helpers

    private func execute(_ sql: String) throws {
        guard let db else { throw MemoryStoreError.sqlite("database is closed") }
        var errorMessage: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(db, sql, nil, nil, &errorMessage)
        if result != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) } ?? "unknown SQLite error"
            sqlite3_free(errorMessage)
            throw MemoryStoreError.sqlite(message)
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        guard let db else { throw MemoryStoreError.sqlite("database is closed") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw MemoryStoreError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        return statement
    }

    private func bindText(_ statement: OpaquePointer, _ index: Int32, _ value: String) {
        sqlite3_bind_text(statement, index, value, -1, SQLITE_TRANSIENT)
    }

    private func bindText(_ statement: OpaquePointer, _ index: Int32, _ value: String?) {
        if let value {
            bindText(statement, index, value)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    private func text(_ statement: OpaquePointer, _ column: Int32) -> String? {
        guard let pointer = sqlite3_column_text(statement, column) else { return nil }
        return String(cString: pointer)
    }

    private func entry(from statement: OpaquePointer) -> Entry {
        Entry(
            id: sqlite3_column_int64(statement, 0),
            content: text(statement, 1) ?? "",
            language: text(statement, 2) ?? "mixed",
            frequency: sqlite3_column_int64(statement, 3),
            lastSeen: sqlite3_column_int64(statement, 4),
            source: text(statement, 5) ?? "learned"
        )
    }

    private static func now() -> Int64 {
        Int64(Date().timeIntervalSince1970)
    }

    // MARK: - Entries

    public func upsertEntry(_ content: String, language: String, source: String) throws {
        let statement = try prepare(
            """
            INSERT INTO entries (content, language, frequency, last_seen, source)
            VALUES (?1, ?2, 1, ?3, ?4)
            ON CONFLICT(content) DO UPDATE SET
               frequency = frequency + 1,
               last_seen = ?3
            """
        )
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, content)
        bindText(statement, 2, language)
        sqlite3_bind_int64(statement, 3, Self.now())
        bindText(statement, 4, source)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw MemoryStoreError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func boost(_ content: String, delta: Int64) throws {
        let statement = try prepare(
            "UPDATE entries SET frequency = frequency + ?1, last_seen = ?2 WHERE content = ?3"
        )
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, delta)
        sqlite3_bind_int64(statement, 2, Self.now())
        bindText(statement, 3, content)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw MemoryStoreError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func allEntries() throws -> [Entry] {
        let statement = try prepare(
            "SELECT id, content, language, frequency, last_seen, source FROM entries"
        )
        defer { sqlite3_finalize(statement) }
        var entries: [Entry] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            entries.append(entry(from: statement))
        }
        return entries
    }

    public func topEntries(_ limit: Int) throws -> [Entry] {
        let statement = try prepare(
            """
            SELECT id, content, language, frequency, last_seen, source
            FROM entries ORDER BY frequency DESC LIMIT ?1
            """
        )
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, Int64(limit))
        var entries: [Entry] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            entries.append(entry(from: statement))
        }
        return entries
    }

    public func recentEntries(_ limit: Int) throws -> [Entry] {
        let statement = try prepare(
            """
            SELECT id, content, language, frequency, last_seen, source
            FROM entries ORDER BY last_seen DESC LIMIT ?1
            """
        )
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, Int64(limit))
        var entries: [Entry] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            entries.append(entry(from: statement))
        }
        return entries
    }

    public func prefixEntries(_ prefix: String, limit: Int) throws -> [Entry] {
        if prefix.isEmpty { return [] }
        let escaped = prefix
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let pattern = escaped + "%"
        let statement = try prepare(
            """
            SELECT id, content, language, frequency, last_seen, source
            FROM entries WHERE content LIKE ?1 ESCAPE '\\' COLLATE NOCASE
            ORDER BY frequency DESC LIMIT ?2
            """
        )
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, pattern)
        sqlite3_bind_int64(statement, 2, Int64(limit))
        var entries: [Entry] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            entries.append(entry(from: statement))
        }
        return entries
    }

    public func findEntry(_ content: String) throws -> Entry? {
        let statement = try prepare(
            """
            SELECT id, content, language, frequency, last_seen, source
            FROM entries WHERE content = ?1
            """
        )
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, content)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return entry(from: statement)
    }

    @discardableResult
    public func forgetEntry(_ content: String) throws -> Bool {
        let statement = try prepare("DELETE FROM entries WHERE content = ?1")
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, content)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw MemoryStoreError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        return sqlite3_changes(db) > 0
    }

    public func bulkUpsert(_ words: [String], language: String, source: String) throws -> ImportResult {
        var inserted = 0
        var skipped = 0
        let timestamp = Self.now()

        try execute("BEGIN IMMEDIATE")
        do {
            let exists = try prepare("SELECT id FROM entries WHERE content = ?1")
            defer { sqlite3_finalize(exists) }
            let insert = try prepare(
                """
                INSERT INTO entries (content, language, frequency, last_seen, source)
                VALUES (?1, ?2, 1, ?3, ?4)
                """
            )
            defer { sqlite3_finalize(insert) }

            for word in words {
                let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }

                sqlite3_reset(exists)
                sqlite3_clear_bindings(exists)
                bindText(exists, 1, trimmed)
                if sqlite3_step(exists) == SQLITE_ROW {
                    skipped += 1
                    continue
                }

                sqlite3_reset(insert)
                sqlite3_clear_bindings(insert)
                bindText(insert, 1, trimmed)
                bindText(insert, 2, language)
                sqlite3_bind_int64(insert, 3, timestamp)
                bindText(insert, 4, source)
                guard sqlite3_step(insert) == SQLITE_DONE else {
                    throw MemoryStoreError.sqlite(String(cString: sqlite3_errmsg(db)))
                }
                inserted += 1
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }

        return ImportResult(inserted: inserted, skipped: skipped)
    }

    public func exportEntries() throws -> [Entry] {
        try allEntries()
    }

    // MARK: - Inputs / feedback

    public func recordInput(
        sessionID: String,
        context: String?,
        typed: String?,
        chosen: String?,
        source: String?
    ) throws {
        let statement = try prepare(
            """
            INSERT INTO input_history (session_id, context, typed, chosen, source, timestamp)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6)
            """
        )
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, sessionID)
        bindText(statement, 2, context)
        bindText(statement, 3, typed)
        bindText(statement, 4, chosen)
        bindText(statement, 5, source)
        sqlite3_bind_int64(statement, 6, Self.now())
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw MemoryStoreError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func recordFeedback(prefix: String, candidate: String, accepted: Bool) throws {
        let statement = try prepare(
            """
            INSERT INTO candidate_feedback (input_prefix, candidate, accepted, timestamp)
            VALUES (?1, ?2, ?3, ?4)
            """
        )
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, prefix)
        bindText(statement, 2, candidate)
        sqlite3_bind_int(statement, 3, accepted ? 1 : 0)
        sqlite3_bind_int64(statement, 4, Self.now())
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw MemoryStoreError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func feedbackAcceptance(prefix: String, candidate: String) throws -> Float {
        let statement = try prepare(
            """
            SELECT COALESCE(SUM(accepted), 0), COUNT(*)
            FROM candidate_feedback
            WHERE input_prefix = ?1 AND candidate = ?2
            """
        )
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, prefix)
        bindText(statement, 2, candidate)
        guard sqlite3_step(statement) == SQLITE_ROW else { return 0.5 }
        let accepted = sqlite3_column_int64(statement, 0)
        let total = sqlite3_column_int64(statement, 1)
        return total == 0 ? 0.5 : Float(accepted) / Float(total)
    }

    public func recentHistory(_ limit: Int) throws -> [HistoryRow] {
        let statement = try prepare(
            """
            SELECT id, session_id, context, typed, chosen, source, timestamp
            FROM input_history ORDER BY timestamp DESC LIMIT ?1
            """
        )
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, Int64(limit))
        var rows: [HistoryRow] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append(
                HistoryRow(
                    id: sqlite3_column_int64(statement, 0),
                    sessionID: text(statement, 1) ?? "",
                    context: text(statement, 2),
                    typed: text(statement, 3),
                    chosen: text(statement, 4),
                    source: text(statement, 5),
                    timestamp: sqlite3_column_int64(statement, 6)
                )
            )
        }
        return rows
    }

    // MARK: - Counts / config

    public func totalInputs() throws -> Int64 {
        try scalar("SELECT COUNT(*) FROM input_history")
    }

    public func todayInputs() throws -> Int64 {
        // Rolling 24h window, matching the previous implementation.
        try scalar("SELECT COUNT(*) FROM input_history WHERE timestamp >= ?1", Self.now() - 86_400)
    }

    public func totalEntries() throws -> Int64 {
        try scalar("SELECT COUNT(*) FROM entries")
    }

    private func scalar(_ sql: String, _ value: Int64? = nil) throws -> Int64 {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        if let value {
            sqlite3_bind_int64(statement, 1, value)
        }
        guard sqlite3_step(statement) == SQLITE_ROW else { return 0 }
        return sqlite3_column_int64(statement, 0)
    }

    public func getConfig(_ key: String) throws -> String? {
        let statement = try prepare("SELECT value FROM config WHERE key = ?1")
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, key)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return text(statement, 0)
    }

    public func setConfig(_ key: String, value: String) throws {
        let statement = try prepare(
            """
            INSERT INTO config (key, value) VALUES (?1, ?2)
            ON CONFLICT(key) DO UPDATE SET value = ?2
            """
        )
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, key)
        bindText(statement, 2, value)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw MemoryStoreError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
    }
}
