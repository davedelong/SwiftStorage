//
//  SQLiteError.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//


import Foundation
import SQLite3
import SQLiteSyntax

/// An error reported by SQLite.
public struct SQLiteError: Error, CustomStringConvertible {
    /// The SQLite result code, e.g. `SQLITE_CANTOPEN`.
    public let code: Int32
    public let message: String

    public var description: String { "SQLite error \(code): \(message)" }
    
    internal init(code: Int32?, message: String?, handle: OpaquePointer?) {
        let resolvedCode = code ?? handle.map { sqlite3_errcode($0) } ?? SQLITE_ERROR
        let resolvedMsg = message ?? handle.map { String(cString: sqlite3_errmsg($0)) } ?? String(cString: sqlite3_errstr(resolvedCode))
        
        self.code = resolvedCode
        self.message = resolvedMsg
    }
}
