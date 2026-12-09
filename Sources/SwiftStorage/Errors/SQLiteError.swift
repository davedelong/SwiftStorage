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

    /// What the system said was wrong, such as `EPERM`, if it was a problem with a file.
    internal let systemError: Int32?
    /// The file that can't be used because it's protected.
    internal private(set) var protectedFile: URL?
    /// Whether it's because the connection was closed, which only happens when its store is destroyed.
    internal private(set) var isClosed = false

    /// The connection was closed.
    internal static var closed: SQLiteError {
        var error = SQLiteError(code: SQLITE_MISUSE, message: "the store was destroyed", handle: nil)
        error.isClosed = true
        return error
    }

    public var description: String { "SQLite error \(code): \(message)" }
    
    internal init(code: Int32?, message: String?, handle: OpaquePointer?) {
        let resolvedCode = code ?? handle.map { sqlite3_errcode($0) } ?? SQLITE_ERROR
        let resolvedMsg = message ?? handle.map { String(cString: sqlite3_errmsg($0)) } ?? String(cString: sqlite3_errstr(resolvedCode))
        
        self.code = resolvedCode
        self.message = resolvedMsg
        
        switch resolvedCode & 0xff {
            case SQLITE_IOERR, SQLITE_CANTOPEN: self.systemError = handle.map { sqlite3_system_errno($0) }
            default: self.systemError = nil
        }
    }
    
    /// The protection of `file` couldn't be changed.
    internal init(protecting file: URL, _ error: any Error) {
        self.code = SQLITE_CANTOPEN
        self.message = error.localizedDescription
        let cause = (error as NSError).underlyingErrors.first { ($0 as NSError).domain == NSPOSIXErrorDomain }
        self.systemError = cause.map { Int32(truncatingIfNeeded: ($0 as NSError).code) }
        if systemError == EPERM { protectedFile = file }
    }
    
    /// Decides whether this is because `file`, which is `nil` if it doesn't have any protection, can't be used while the device is locked.
    internal func checkingProtection(of file: URL?) -> SQLiteError {
        // a file that's protected isn't permitted to be opened or read, and SQLite can call that either of these
        guard let file, code & 0xff == SQLITE_AUTH || systemError == EPERM else { return self }
        var error = self
        error.protectedFile = file
        return error
    }
}
