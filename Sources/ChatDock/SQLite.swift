import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// One SQLite file in WAL mode with the few calls ChatDock's stores need. Not thread-safe.
final class SQLiteDatabase {
    private var db: OpaquePointer?

    init(url: URL) {
        if sqlite3_open(url.path, &db) != SQLITE_OK {
            sqlite3_close(db)
            db = nil
            return
        }
        run("PRAGMA journal_mode=WAL")
    }

    deinit { sqlite3_close(db) }

    var lastInsertID: Int64 { db.map(sqlite3_last_insert_rowid) ?? 0 }

    /// Binds String, Double, Int, Int64, Bool and Data; anything else binds NULL.
    @discardableResult
    func run(_ sql: String, _ binds: [Any] = [], row: ((OpaquePointer) -> Void)? = nil) -> Bool {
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

    static func text(_ stmt: OpaquePointer, _ column: Int32) -> String {
        guard let raw = sqlite3_column_text(stmt, column) else { return "" }
        return String(cString: raw)
    }

    static func blob(_ stmt: OpaquePointer, _ column: Int32) -> Data? {
        let count = Int(sqlite3_column_bytes(stmt, column))
        guard count > 0, let bytes = sqlite3_column_blob(stmt, column) else { return nil }
        return Data(bytes: bytes, count: count)
    }

    static func optionalDouble(_ stmt: OpaquePointer, _ column: Int32) -> Double? {
        sqlite3_column_type(stmt, column) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, column)
    }
}
