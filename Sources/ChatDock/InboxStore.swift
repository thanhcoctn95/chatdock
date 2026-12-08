import Foundation
import SQLite3

struct InboxEntry: Identifiable, Hashable {
    let id: Int64
    let accountID: UUID
    let serviceID: String
    let time: Date
    let title: String
    let body: String
    let notificationID: String
    var isRead: Bool
    var picture: Data? = nil
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Local history of every notification the accounts produced, searchable without diacritics.
final class InboxStore {
    private var db: OpaquePointer?
    private(set) var hasFullTextSearch = false

    init(url: URL) {
        if sqlite3_open(url.path, &db) != SQLITE_OK {
            sqlite3_close(db)
            db = nil
            return
        }
        run("PRAGMA journal_mode=WAL")
        run("""
            CREATE TABLE IF NOT EXISTS entries (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              account_id TEXT NOT NULL,
              service_id TEXT NOT NULL,
              time REAL NOT NULL,
              title TEXT NOT NULL DEFAULT '',
              body TEXT NOT NULL DEFAULT '',
              folded TEXT NOT NULL DEFAULT '',
              notification_id TEXT NOT NULL DEFAULT '',
              is_read INTEGER NOT NULL DEFAULT 0
            )
            """)
        // Added after the first release; fails harmlessly once the column exists.
        run("ALTER TABLE entries ADD COLUMN picture BLOB")
        run("CREATE INDEX IF NOT EXISTS entries_time ON entries(time DESC)")
        run("CREATE INDEX IF NOT EXISTS entries_account ON entries(account_id, is_read)")
        setUpFullTextSearch()
    }

    /// Trigram FTS5 keeps substring matching ("chao" finds "Xin chào bạn") without scanning every
    /// row. Falls back to LIKE if this SQLite build lacks FTS5.
    private func setUpFullTextSearch() {
        var existed = false
        run("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'entries_fts'") { _ in existed = true }
        guard run("""
            CREATE VIRTUAL TABLE IF NOT EXISTS entries_fts
            USING fts5(folded, content='entries', content_rowid='id', tokenize='trigram')
            """)
        else { return }
        run("""
            CREATE TRIGGER IF NOT EXISTS entries_fts_insert AFTER INSERT ON entries BEGIN
              INSERT INTO entries_fts(rowid, folded) VALUES (new.id, new.folded);
            END
            """)
        run("""
            CREATE TRIGGER IF NOT EXISTS entries_fts_delete AFTER DELETE ON entries BEGIN
              INSERT INTO entries_fts(entries_fts, rowid, folded) VALUES ('delete', old.id, old.folded);
            END
            """)
        run("""
            CREATE TRIGGER IF NOT EXISTS entries_fts_update AFTER UPDATE OF folded ON entries BEGIN
              INSERT INTO entries_fts(entries_fts, rowid, folded) VALUES ('delete', old.id, old.folded);
              INSERT INTO entries_fts(rowid, folded) VALUES (new.id, new.folded);
            END
            """)
        if !existed { run("INSERT INTO entries_fts(entries_fts) VALUES ('rebuild')") }
        hasFullTextSearch = true
    }

    deinit { sqlite3_close(db) }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "đ", with: "d")
    }

    @discardableResult
    func insert(
        accountID: UUID, serviceID: String, title: String, body: String, notificationID: String, isRead: Bool,
        picture: Data? = nil, time: Date = Date()
    ) -> Int64 {
        let ok = run(
            "INSERT INTO entries (account_id, service_id, time, title, body, folded, notification_id, is_read, picture) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            [accountID.uuidString, serviceID, time.timeIntervalSince1970, title, body,
             Self.fold(title + "\n" + body), notificationID, isRead, picture as Any]
        )
        return ok ? sqlite3_last_insert_rowid(db) : 0
    }

    /// Every word must appear somewhere in the title or body, in any order, ignoring accents.
    func list(search: String, unreadOnly: Bool, limit: Int = 500) -> [InboxEntry] {
        let terms = Self.fold(search).split(whereSeparator: \.isWhitespace).map(String.init)
        var conditions: [String] = []
        var binds: [Any] = []
        // Trigrams need at least three characters; shorter words are matched with LIKE.
        let indexed = hasFullTextSearch ? terms.filter { $0.count >= 3 } : []
        if !indexed.isEmpty {
            conditions.append("id IN (SELECT rowid FROM entries_fts WHERE entries_fts MATCH ?)")
            binds.append(indexed.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " "))
        }
        for term in terms where !indexed.contains(term) {
            let escaped = term
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "%", with: "\\%")
                .replacingOccurrences(of: "_", with: "\\_")
            conditions.append("folded LIKE ? ESCAPE '\\'")
            binds.append("%" + escaped + "%")
        }
        if unreadOnly { conditions.append("is_read = 0") }
        binds.append(limit)
        let filter = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
        var entries: [InboxEntry] = []
        run(
            """
            SELECT id, account_id, service_id, time, title, body, notification_id, is_read, picture FROM entries
            \(filter) ORDER BY time DESC LIMIT ?
            """,
            binds
        ) { stmt in
            guard let account = UUID(uuidString: Self.text(stmt, 1)) else { return }
            entries.append(InboxEntry(
                id: sqlite3_column_int64(stmt, 0),
                accountID: account,
                serviceID: Self.text(stmt, 2),
                time: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3)),
                title: Self.text(stmt, 4),
                body: Self.text(stmt, 5),
                notificationID: Self.text(stmt, 6),
                isRead: sqlite3_column_int(stmt, 7) != 0,
                picture: Self.blob(stmt, 8)
            ))
        }
        return entries
    }

    /// Ids only grow (AUTOINCREMENT), so the newest id works as a cursor for new entries.
    func latestID() -> Int64 {
        var id: Int64 = 0
        run("SELECT COALESCE(MAX(id), 0) FROM entries") { id = sqlite3_column_int64($0, 0) }
        return id
    }

    /// Entries newer than `id`, oldest first, without pictures.
    func entries(after id: Int64, limit: Int) -> [InboxEntry] {
        var entries: [InboxEntry] = []
        run(
            "SELECT id, account_id, service_id, time, title, body, notification_id, is_read FROM entries WHERE id > ? ORDER BY id LIMIT ?",
            [id, limit]
        ) { stmt in
            guard let account = UUID(uuidString: Self.text(stmt, 1)) else { return }
            entries.append(InboxEntry(
                id: sqlite3_column_int64(stmt, 0),
                accountID: account,
                serviceID: Self.text(stmt, 2),
                time: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3)),
                title: Self.text(stmt, 4),
                body: Self.text(stmt, 5),
                notificationID: Self.text(stmt, 6),
                isRead: sqlite3_column_int(stmt, 7) != 0
            ))
        }
        return entries
    }

    /// Distinct notification titles per account, most recent first.
    func recentTitles(limit: Int) -> [(accountID: UUID, title: String)] {
        var result: [(accountID: UUID, title: String)] = []
        run(
            "SELECT account_id, title FROM entries WHERE title != '' GROUP BY account_id, title ORDER BY MAX(time) DESC LIMIT ?",
            [limit]
        ) { stmt in
            guard let account = UUID(uuidString: Self.text(stmt, 0)) else { return }
            result.append((account, Self.text(stmt, 1)))
        }
        return result
    }

    func unreadCount() -> Int {
        var count = 0
        run("SELECT COUNT(*) FROM entries WHERE is_read = 0") { count = Int(sqlite3_column_int64($0, 0)) }
        return count
    }

    func markRead(id: Int64) { run("UPDATE entries SET is_read = 1 WHERE id = ?", [id]) }
    func markRead(account: UUID) { run("UPDATE entries SET is_read = 1 WHERE account_id = ? AND is_read = 0", [account.uuidString]) }
    func markAllRead() { run("UPDATE entries SET is_read = 1 WHERE is_read = 0") }
    func delete(id: Int64) { run("DELETE FROM entries WHERE id = ?", [id]) }
    func deleteAll() { run("DELETE FROM entries") }
    func deleteRead() { run("DELETE FROM entries WHERE is_read = 1") }
    func delete(account: UUID) { run("DELETE FROM entries WHERE account_id = ?", [account.uuidString]) }

    func prune(keepDays: Int) {
        guard keepDays > 0 else { return }
        run("DELETE FROM entries WHERE time < ?", [Date().addingTimeInterval(-Double(keepDays) * 86_400).timeIntervalSince1970])
    }

    private static func blob(_ stmt: OpaquePointer, _ column: Int32) -> Data? {
        let count = Int(sqlite3_column_bytes(stmt, column))
        guard count > 0, let bytes = sqlite3_column_blob(stmt, column) else { return nil }
        return Data(bytes: bytes, count: count)
    }

    private static func text(_ stmt: OpaquePointer, _ column: Int32) -> String {
        guard let raw = sqlite3_column_text(stmt, column) else { return "" }
        return String(cString: raw)
    }

    @discardableResult
    private func run(_ sql: String, _ binds: [Any] = [], row: ((OpaquePointer) -> Void)? = nil) -> Bool {
        guard let db else { return false }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let stmt = statement else {
            sqlite3_finalize(statement)
            return false
        }
        defer { sqlite3_finalize(stmt) }
        for (offset, value) in binds.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let value as String: sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT)
            case let value as Double: sqlite3_bind_double(stmt, index, value)
            case let value as Int64: sqlite3_bind_int64(stmt, index, value)
            case let value as Int: sqlite3_bind_int64(stmt, index, Int64(value))
            case let value as Bool: sqlite3_bind_int(stmt, index, value ? 1 : 0)
            case let value as Data:
                _ = value.withUnsafeBytes { sqlite3_bind_blob(stmt, index, $0.baseAddress, Int32(value.count), SQLITE_TRANSIENT) }
            default: sqlite3_bind_null(stmt, index)
            }
        }
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_ROW {
                row?(stmt)
            } else {
                return code == SQLITE_DONE
            }
        }
    }
}

/// Append-only event log. Never stores message titles or bodies.
final class DiagnosticsLog {
    private let url: URL
    private let queue = DispatchQueue(label: "chatdock.diagnostics")
    private let formatter = ISO8601DateFormatter()

    init(url: URL) { self.url = url }

    func write(_ event: String, _ fields: [String: Any] = [:]) {
        var object = fields
        object["event"] = event
        object["time"] = formatter.string(from: Date())
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        data.append(0x0A)
        let url = url
        queue.async {
            let manager = FileManager.default
            if let size = (try? manager.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 2_000_000 {
                let old = url.appendingPathExtension("old")
                try? manager.removeItem(at: old)
                try? manager.moveItem(at: url, to: old)
            }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }
}
