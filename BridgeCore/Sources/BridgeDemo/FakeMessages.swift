#if DEBUG
import Foundation
import SQLite3

/// A chat.db of our own making, with the tables and columns the app reads.
/// The connection stays open so new texts sit in chat.db-wal, as they do
/// while Messages is running.
public final class FakeMessages {
    public let path: String
    private var db: OpaquePointer?

    public init(folder: URL, name: String = "chat.db") {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        path = folder.appending(path: name).path
        sqlite3_open(path, &db)
        run("PRAGMA journal_mode = WAL")
        run("""
            CREATE TABLE IF NOT EXISTS handle (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT NOT NULL, service TEXT);
            CREATE TABLE IF NOT EXISTS message (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, guid TEXT UNIQUE NOT NULL,
                text TEXT, handle_id INTEGER DEFAULT 0, attributedBody BLOB, service TEXT, date INTEGER,
                is_from_me INTEGER DEFAULT 0, is_read INTEGER DEFAULT 0);
            """)
    }

    deinit { close() }

    public func close() {
        sqlite3_close(db)
        db = nil
    }

    @discardableResult
    public func add(_ body: String?, from sender: String, at date: Date = Date(timeIntervalSince1970: 1_780_000_000),
                    service: String = "SMS", fromMe: Bool = false, read: Bool = true, attributed: Data? = nil,
                    guid: String = UUID().uuidString) -> Int64 {
        run("INSERT INTO handle (id, service) SELECT ?1, ?2 WHERE NOT EXISTS (SELECT 1 FROM handle WHERE id = ?1)",
            [sender, service])
        run("""
            INSERT INTO message (guid, text, handle_id, attributedBody, service, date, is_from_me, is_read)
            VALUES (?, ?, (SELECT ROWID FROM handle WHERE id = ?), ?, ?, ?, ?, ?)
            """, [guid, body, sender, attributed, service,
                  Int64((date.timeIntervalSince1970 * 1000).rounded() - 978_307_200_000) * 1_000_000,
                  Int64(fromMe ? 1 : 0), Int64(read ? 1 : 0)])
        return sqlite3_last_insert_rowid(db)
    }

    public func delete(_ rowId: Int64) { run("DELETE FROM message WHERE ROWID = ?", [rowId]) }

    /// Moves everything into chat.db, as Messages does now and then.
    public func checkpoint() { run("PRAGMA wal_checkpoint(TRUNCATE)") }

    private func run(_ sql: String, _ values: [Any?] = []) {
        guard !values.isEmpty else {
            sqlite3_exec(db, sql, nil, nil, nil)
            return
        }
        let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            fatalError(String(cString: sqlite3_errmsg(db)))
        }
        for (i, value) in values.enumerated() {
            let at = Int32(i + 1)
            switch value {
            case let text as String: sqlite3_bind_text(statement, at, text, Int32(text.utf8.count), copied)
            case let number as Int64: sqlite3_bind_int64(statement, at, number)
            case let data as Data: _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, at, $0.baseAddress, Int32(data.count), copied) }
            default: sqlite3_bind_null(statement, at)
            }
        }
        guard sqlite3_step(statement) == SQLITE_DONE else { fatalError(String(cString: sqlite3_errmsg(db))) }
        sqlite3_finalize(statement)
    }
}
#endif
