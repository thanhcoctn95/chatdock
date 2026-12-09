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

/// Local history of every notification the accounts produced, searchable without diacritics.
final class InboxStore {
    private let db: SQLiteDatabase
    private(set) var hasFullTextSearch = false

    init(url: URL) {
        db = SQLiteDatabase(url: url)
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
        return ok ? db.lastInsertID : 0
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
            SELECT \(Self.entryColumns), picture FROM entries
            \(filter) ORDER BY time DESC LIMIT ?
            """,
            binds
        ) { stmt in
            if let entry = Self.entry(stmt, picture: true) { entries.append(entry) }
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
            "SELECT \(Self.entryColumns) FROM entries WHERE id > ? ORDER BY id LIMIT ?",
            [id, limit]
        ) { stmt in
            if let entry = Self.entry(stmt, picture: false) { entries.append(entry) }
        }
        return entries
    }

    private static let entryColumns = "id, account_id, service_id, time, title, body, notification_id, is_read"

    /// A row selected with `entryColumns`, followed by `picture` when asked for.
    private static func entry(_ stmt: OpaquePointer, picture: Bool) -> InboxEntry? {
        guard let account = UUID(uuidString: text(stmt, 1)) else { return nil }
        return InboxEntry(
            id: sqlite3_column_int64(stmt, 0),
            accountID: account,
            serviceID: text(stmt, 2),
            time: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3)),
            title: text(stmt, 4),
            body: text(stmt, 5),
            notificationID: text(stmt, 6),
            isRead: sqlite3_column_int(stmt, 7) != 0,
            picture: picture ? blob(stmt, 8) : nil
        )
    }

    /// Distinct notification titles per account since `since`, most recent first. A recent `since` keeps it
    /// to a range of the time index instead of the whole table.
    func recentTitles(limit: Int, since: Date = .distantPast) -> [(accountID: UUID, title: String)] {
        var result: [(accountID: UUID, title: String)] = []
        run(
            "SELECT account_id, title FROM entries WHERE time > ? AND title != '' GROUP BY account_id, title ORDER BY MAX(time) DESC LIMIT ?",
            [since.timeIntervalSince1970, limit]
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

    /// Unread entries per account, for accounts that have any.
    func unreadCounts() -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        run("SELECT account_id, COUNT(*) FROM entries WHERE is_read = 0 GROUP BY account_id") { stmt in
            guard let account = UUID(uuidString: Self.text(stmt, 0)) else { return }
            counts[account] = Int(sqlite3_column_int64(stmt, 1))
        }
        return counts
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

    private static func text(_ stmt: OpaquePointer, _ column: Int32) -> String { SQLiteDatabase.text(stmt, column) }
    private static func blob(_ stmt: OpaquePointer, _ column: Int32) -> Data? { SQLiteDatabase.blob(stmt, column) }

    @discardableResult
    private func run(_ sql: String, _ binds: [Any] = [], row: ((OpaquePointer) -> Void)? = nil) -> Bool {
        db.run(sql, binds, row: row)
    }
}

/// Append-only event log. Never stores message titles or bodies. Safe from any thread: the file is
/// only touched on its own serial queue.
final class DiagnosticsLog: @unchecked Sendable {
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
