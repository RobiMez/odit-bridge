import Foundation
import SQLite3

public enum ChatDBError: Error, Equatable {
    /// No Messages database on this Mac.
    case notFound
    /// macOS refused: the app has no Full Disk Access.
    case noAccess
    case unreadable(String)
}

/// One SMS as Messages stores it.
public struct ChatRow: Equatable, Sendable {
    public let rowId: Int64
    public let guid: String?
    public let handleId: Int64
    public let address: String
    /// Nil when Messages kept a body this app can't decode.
    public let body: String?
    public let dateNanos: Int64
    public let isFromMe: Bool
    public let isRead: Bool

    public var epochMs: Int64 {
        // Nanoseconds since January 1, 2001 UTC. The server tells texts apart
        // by this number, so it has to come out the same as in 0.2.0.
        dateNanos / 1_000_000 + 978_307_200_000
    }

    public var date: Date { Date(timeIntervalSince1970: TimeInterval(epochMs) / 1000) }
}

/// The Messages database, opened to read only.
public struct ChatDB: Sendable {
    public let path: String

    public static var userPath: String {
        FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Messages/chat.db"
    }

    public init(path: String = ChatDB.userPath) {
        self.path = path
    }

    public func open() throws -> Connection {
        // Asked of the file itself: macOS answers EPERM without Full Disk
        // Access, which FileManager can't tell from a file that isn't there.
        let file = Darwin.open(path, O_RDONLY)
        guard file >= 0 else {
            switch errno {
            case ENOENT, ENOTDIR: throw ChatDBError.notFound
            case EPERM, EACCES: throw ChatDBError.noAccess
            default: throw ChatDBError.unreadable(String(cString: strerror(errno)))
            }
        }
        close(file)

        // Messages writes new texts to chat.db-wal and moves them into chat.db
        // later. 0.2.0 opened with immutable=1, which skips that file, so the
        // newest texts were missing until Messages tidied up. readonly_shm
        // reads them without touching Messages' folder.
        do {
            return try Connection(path: path, options: "mode=ro&readonly_shm=1")
        } catch ChatDBError.unreadable {
            // Refused when chat.db-shm isn't there. With nothing in the wal,
            // chat.db is the whole story; otherwise SQLite's normal way in.
            let wal = (try? FileManager.default.attributesOfItem(atPath: path + "-wal")[.size] as? Int) ?? 0
            return try Connection(path: path, options: wal == 0 ? "mode=ro&immutable=1" : "mode=ro")
        }
    }

    public final class Connection {
        private var db: OpaquePointer?

        fileprivate init(path: String, options: String) throws {
            let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
            let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
            guard sqlite3_open_v2("file:\(encoded)?\(options)", &db, flags, nil) == SQLITE_OK else {
                throw failure()
            }
            sqlite3_busy_timeout(db, 3000)
            // Opening is lazy: a wal that can't be read only shows here.
            _ = try highestRowId()
        }

        deinit { sqlite3_close(db) }

        public func highestRowId() throws -> Int64 {
            try query("SELECT max(ROWID) FROM message") { sqlite3_column_int64($0, 0) }.first ?? 0
        }

        /// The highest row id ever given out, deleted messages included. Lower
        /// than where we stopped means Messages rebuilt its database.
        public func highestRowIdEver() throws -> Int64 {
            let used = try highestRowId()
            let counted = try? query("SELECT seq FROM sqlite_sequence WHERE name = 'message'") {
                sqlite3_column_int64($0, 0)
            }.first
            return max(used, (counted ?? nil) ?? 0)
        }

        public func guid(at rowId: Int64) throws -> String? {
            try query("SELECT guid FROM message WHERE ROWID = ?", bind: [rowId]) { Self.text($0, 0) }.first ?? nil
        }

        /// SMS after `rowId`, up to and including `last`, oldest first. Rows
        /// whose body can't be read come back too, so paging always moves on.
        public func sms(after rowId: Int64, through last: Int64, limit: Int) throws -> [ChatRow] {
            try query("""
                SELECT m.ROWID, m.guid, h.ROWID, h.id, m.text, m.attributedBody, m.date, m.is_from_me, m.is_read
                FROM message m
                JOIN handle h ON m.handle_id = h.ROWID
                WHERE m.ROWID > ? AND m.ROWID <= ?
                  AND (m.text IS NOT NULL OR m.attributedBody IS NOT NULL)
                  AND m.service = 'SMS'
                ORDER BY m.ROWID ASC
                LIMIT ?
                """, bind: [rowId, last, Int64(limit)]) { row in
                // Newer macOS leaves `text` empty and keeps the words only in
                // attributedBody.
                var body = Self.text(row, 4)
                if body?.isEmpty != false {
                    body = Self.blob(row, 5).flatMap(AttributedBody.text)
                }
                return ChatRow(
                    rowId: sqlite3_column_int64(row, 0),
                    guid: Self.text(row, 1),
                    handleId: sqlite3_column_int64(row, 2),
                    address: Self.text(row, 3) ?? "",
                    body: body,
                    dateNanos: sqlite3_column_int64(row, 6),
                    isFromMe: sqlite3_column_int(row, 7) == 1,
                    isRead: sqlite3_column_int(row, 8) == 1
                )
            }
        }

        private func query<T>(_ sql: String, bind: [Int64] = [], _ read: (OpaquePointer) -> T) throws -> [T] {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
            defer { sqlite3_finalize(statement) }
            for (i, value) in bind.enumerated() { sqlite3_bind_int64(statement, Int32(i + 1), value) }
            var out: [T] = []
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW: out.append(read(statement))
                case SQLITE_DONE: return out
                // Stopping quietly here would count unread texts as uploaded.
                default: throw failure()
                }
            }
        }

        private func failure() -> ChatDBError {
            .unreadable(db.map { String(cString: sqlite3_errmsg($0)) } ?? "SQLite didn't open")
        }

        /// By length, not up to the first NUL: Abay Bank pads its texts with
        /// NULs. They are dropped, as the server does.
        private static func text(_ row: OpaquePointer, _ column: Int32) -> String? {
            guard let bytes = sqlite3_column_text(row, column) else { return nil }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, column)))
            return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\0", with: "")
        }

        private static func blob(_ row: OpaquePointer, _ column: Int32) -> Data? {
            guard let bytes = sqlite3_column_blob(row, column) else { return nil }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, column)))
        }
    }
}
