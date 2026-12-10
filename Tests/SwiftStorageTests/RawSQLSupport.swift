//
//  RawSQLSupport.swift
//  ORM
//

import SQLite3
@testable import SwiftStorage

// SQL text, for tests to set up and inspect a database with. SwiftStorage itself only runs SQL that SQLiteSyntax built.

extension SQLExecutor {

    /// Executes one or more statements that produce no results.
    func execute(_ sql: String) throws(SQLiteError) {
        try withHandle { handle in
            var errorMessage: UnsafeMutablePointer<CChar>?
            let rc = sqlite3_exec(handle, sql, nil, nil, &errorMessage)
            guard rc == SQLITE_OK else {
                let message = errorMessage.map { String(cString: $0) }
                sqlite3_free(errorMessage)
                throw SQLiteError(code: rc, message: message, handle: handle)
            }
        }
    }

    /// Runs a single statement with `bindings` as its parameters, returning every row it produces.
    @discardableResult
    func query(_ sql: String, _ bindings: Array<SQLiteValue> = []) throws(SQLiteError) -> Array<Array<SQLiteValue>> {
        try withHandle { handle in
            var prepared: OpaquePointer?
            var rc = sqlite3_prepare_v2(handle, sql, -1, &prepared, nil)
            guard rc == SQLITE_OK, let statement = prepared else { throw SQLiteError(code: rc, message: nil, handle: handle) }
            defer { sqlite3_finalize(statement) }
            for (offset, value) in bindings.enumerated() {
                rc = value.bind(to: statement, at: Int32(offset + 1))
                guard rc == SQLITE_OK else { throw SQLiteError(code: rc, message: nil, handle: handle) }
            }
            let columnCount = sqlite3_column_count(statement)
            var results = Array<Array<SQLiteValue>>()
            rc = sqlite3_step(statement)
            while rc == SQLITE_ROW {
                results.append((0 ..< columnCount).map { SQLiteValue(column: $0, of: statement) })
                rc = sqlite3_step(statement)
            }
            guard rc == SQLITE_DONE else { throw SQLiteError(code: rc, message: nil, handle: handle) }
            return results
        }
    }
}

extension Store {

    func execute(_ sql: String) throws(StoreError) {
        do {
            try connection.execute(sql)
        } catch {
            throw .sqlite(error)
        }
    }

    /// Every row `sql` produces.
    func rows(_ sql: String, _ bindings: Array<SQLiteValue> = []) throws(StoreError) -> Array<Array<SQLiteValue>> {
        do {
            return try connection.query(sql, bindings)
        } catch {
            throw .sqlite(error)
        }
    }
}
