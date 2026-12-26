import Foundation
import SQLite3

final class SQLite {
    enum Value {
        case text(String)
        case blob(Data)
        case integer(Int)
        case real(Double)
    }

    private let connection: OpaquePointer
    private let decoder = JSONDecoder()

    convenience init(_ url: URL, readOnly: Bool = false) throws {
        try self.init(url, readOnly: readOnly, usesWAL: !readOnly)
    }

    private init(_ url: URL, readOnly: Bool, usesWAL: Bool) throws {
        var handle: OpaquePointer?
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? url.lastPathComponent
            sqlite3_close(handle)
            throw DataStoreError.sqlite(message)
        }
        connection = handle
        sqlite3_busy_timeout(connection, 1000)
        try execute("PRAGMA foreign_keys = ON")
        if usesWAL {
            try execute("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL")
        }
    }

    deinit { sqlite3_close(connection) }

    func execute(_ sql: String) throws {
        try check(sqlite3_exec(connection, sql, nil, nil, nil))
    }

    func execute(_ sql: String, _ values: [Value]) throws {
        try query(sql, values) { _, _ in }
    }

    private func query(_ sql: String, _ values: [Value] = [], row: (OpaquePointer, inout Bool) throws -> Void) throws {
        try withStatement(sql) { statement in
            try bind(values, to: statement)
            var stop = false
            var status = sqlite3_step(statement)
            while status == SQLITE_ROW {
                try row(statement, &stop)
                if stop { return }
                status = sqlite3_step(statement)
            }
            if status != SQLITE_DONE { try check(status) }
        }
    }

    func withPreparedWrite(_ sql: String, _ body: (([Value]) throws -> Void) throws -> Void) throws {
        try withStatement(sql) { statement in
            try body { values in
                defer {
                    sqlite3_reset(statement)
                    sqlite3_clear_bindings(statement)
                }
                try bind(values, to: statement)
                let status = sqlite3_step(statement)
                if status != SQLITE_DONE { try check(status) }
            }
        }
    }

    private func withStatement(_ sql: String, _ body: (OpaquePointer) throws -> Void) throws {
        var rawStatement: OpaquePointer?
        try check(sqlite3_prepare_v2(connection, sql, -1, &rawStatement, nil))
        guard let statement = rawStatement else { return }
        defer { sqlite3_finalize(statement) }
        try body(statement)
    }

    private func bind(_ values: [Value], to statement: OpaquePointer) throws {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let .text(text):
                try check(sqlite3_bind_text(statement, index, text, -1, transient))
            case let .blob(data):
                try check(data.withUnsafeBytes {
                    sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), transient)
                })
            case let .integer(number):
                try check(sqlite3_bind_int64(statement, index, Int64(number)))
            case let .real(number):
                try check(sqlite3_bind_double(statement, index, number))
            }
        }
    }

    func decodeRows<T: Decodable>(_ type: T.Type, _ sql: String, _ values: [Value] = []) throws -> [T] {
        var result: [T] = []
        try query(sql, values) { statement, _ in
            result.append(try decode(type, from: statement))
        }
        return result
    }

    func decodeFirst<T: Decodable>(
        _ type: T.Type, _ sql: String, _ values: [Value] = [], where matches: (T) -> Bool = { _ in true }
    ) throws -> T? {
        var result: T?
        try query(sql, values) { statement, stop in
            let value = try decode(type, from: statement)
            if matches(value) {
                result = value
                stop = true
            }
        }
        return result
    }

    private func decode<T: Decodable>(_ type: T.Type, from row: OpaquePointer) throws -> T {
        guard let bytes = sqlite3_column_blob(row, 0) else {
            throw DataStoreError.sqlite("数据库记录缺少内容。")
        }
        let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, 0)))
        return try decoder.decode(type, from: data)
    }

    func integer(_ sql: String) throws -> Int {
        var value = 0
        try query(sql) { row, _ in value = Int(sqlite3_column_int64(row, 0)) }
        return value
    }

    func tableColumns() throws -> Set<String> {
        var columns = Set<String>()
        try query("""
            SELECT lower(t.name || '.' || c.name)
            FROM sqlite_schema AS t, pragma_table_info(t.name) AS c
            WHERE t.type = 'table' AND t.name NOT GLOB 'sqlite_*'
            """) { row, _ in
                columns.insert(String(cString: sqlite3_column_text(row, 0)))
            }
        return columns
    }

    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func backup(to url: URL) throws {
        _ = try snapshot(at: url)
    }

    func restore(from source: SQLite) throws {
        let pageSize = try integer("PRAGMA page_size")
        if try source.integer("PRAGMA page_size") == pageSize {
            try source.backup(to: self)
            return
        }

        // SQLite requires matching page sizes when the destination is in WAL mode.
        let temporary = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let copy = try source.snapshot(at: temporary)
        try copy.execute("PRAGMA page_size = \(pageSize); VACUUM")
        try copy.backup(to: self)
    }

    private func snapshot(at url: URL) throws -> SQLite {
        let snapshot = try SQLite(url, readOnly: false, usesWAL: false)
        try backup(to: snapshot)
        // The copied database header may still mark it as WAL.
        try snapshot.execute("PRAGMA journal_mode = DELETE")
        return snapshot
    }

    private func backup(to destination: SQLite) throws {
        guard let backup = sqlite3_backup_init(destination.connection, "main", connection, "main")
        else { throw destination.error }
        let status = sqlite3_backup_step(backup, -1)
        let finish = sqlite3_backup_finish(backup)
        if status != SQLITE_DONE { try destination.check(status) }
        try destination.check(finish)
    }

    private func check(_ status: Int32) throws {
        guard status == SQLITE_OK else { throw error }
    }

    private var error: DataStoreError {
        .sqlite(String(cString: sqlite3_errmsg(connection)))
    }
}
