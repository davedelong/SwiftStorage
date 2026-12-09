//
//  Connection.swift
//  ORM
//
//  Created by Dave DeLong on 11/28/26.
//

import Foundation
import SQLite3
import SQLiteSyntax

/// Called with the SQL of each statement as it starts, with its parameters left as `?`. It mustn't use the connection.
typealias StatementTracer = (String) -> Void

/// A registered `StatementTracer`.
typealias StatementTracerID = UUID

protocol SQLExecutor {
    var maximumParameterCount: Int { get }
    func withHandle<T>(_ perform: (OpaquePointer) throws -> T) throws(SQLiteError) -> T
    /// Calls `tracer` for every statement, until it's unregistered.
    func register(_ tracer: @escaping StatementTracer) -> StatementTracerID
    /// Does nothing if the tracer is already unregistered.
    func unregister(_ id: StatementTracerID)
    /// Called just before a transaction is committed.
    func willCommit() throws(SQLiteError)
}

extension SQLExecutor {
    func willCommit() throws(SQLiteError) { }
}

/// An open `sqlite3` database handle.
///
/// Not thread-safe: it is opened with `SQLITE_OPEN_NOMUTEX`, and relies on its owner
/// (the `Store` actor) to serialize access.
internal final class Connection: SQLExecutor {
    
    /// nil once it's closed.
    private var handle: OpaquePointer?
    
    let maximumParameterCount: Int
    
    /// The flags it was opened with.
    let openFlags: Int32
    
    /// The file it's of, if it was opened with any protection.
    private let protectedFile: URL?
    
    /// The file a store has open. It's released after `deinit` closes the handle.
    var file: OpenFile?
    
    /// What other processes change; nil if none of them can.
    var sharedChanges: SharedChanges?
    
    /// Called after each commit, with the tables it changed, along with any that another process had. It may use the connection.
    var onCommit: ((Set<Name<Table>>) -> Void)?
    
    // the tables changed by the current transaction
    private var changedTables = Set<String>()
    
    // in the order they were registered
    private var tracers = Array<(id: StatementTracerID, trace: StatementTracer)>()
    
    /// A `readOnly` connection can only open a file that a store already has open.
    init(location: Store.Location, readOnly: Bool = false) throws(SQLiteError) {
        let path: String
        var protection: Store.FileProtection?
        var protectedFile: URL?
        switch location {
            case .memory:
                path = ":memory:"
            case .file(let url, let requested):
                path = url.path(percentEncoded: false)
                protection = requested
                if let requested, requested != .unprotected { protectedFile = url }
        }
        
        if readOnly == false, let protection, case .file(let url, _) = location {
            do {
                try protection.apply(to: url)
            } catch {
                throw SQLiteError(protecting: url, error)
            }
        }
        
        var handle: OpaquePointer?
        let flags = (protection?.openFlag ?? 0) | (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) | SQLITE_OPEN_NOMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        
        guard rc == SQLITE_OK, let handle else {
            // sqlite3_open_v2 usually returns a handle even on failure, purely so the error can be read from it
            let error = SQLiteError(code: rc, message: nil, handle: handle).checkingProtection(of: protectedFile)
            sqlite3_close_v2(handle)
            throw error
        }
        
        self.maximumParameterCount = Int(sqlite3_limit(handle, SQLITE_LIMIT_VARIABLE_NUMBER, -1))
        self.handle = handle
        self.openFlags = flags
        self.protectedFile = protectedFile
        sqlite3_extended_result_codes(handle, 1)
        // another process could be writing, and a checkpoint can briefly get in the way of opening a snapshot
        sqlite3_busy_timeout(handle, 5000)
        
        for register in [FilterRegex.register(on:), FilterFunction.register(on:)] {
            let registered = register(handle)
            guard registered == SQLITE_OK else { throw SQLiteError(code: registered, message: nil, handle: handle) }
        }
        
        if readOnly {
            // a connection can't open a snapshot until it's read something, which is when it finds out the file uses WAL
            try query("SELECT count(*) FROM sqlite_schema")
            return
        }
        
        // foreign key enforcement is off by default, per connection
        try execute("PRAGMA foreign_keys = ON")
        // a cleanup trigger deleting a nested value cascades into the same join table, which needs the trigger to fire again
        try execute("PRAGMA recursive_triggers = ON")
        // this is the first to read the file, and unlike `execute`, `query` doesn't log if it's not a database
        try query("PRAGMA journal_mode = WAL")
        
        startTrackingChanges()
    }
    
    deinit {
        sqlite3_close_v2(handle)
    }
    
    /// Closes the handle, after which using the connection throws `SQLiteError.closed`. Does nothing if it's already closed.
    ///
    /// `file` is kept, so that no other store can open the file until it's released.
    func close() {
        guard let handle else { return }
        // any transaction is rolled back, and the hooks that refer to this go away with the handle
        sqlite3_close_v2(handle)
        self.handle = nil
        tracers.removeAll()
        changedTables.removeAll()
        onCommit = nil
        sharedChanges = nil
    }
    
    var isClosed: Bool { handle == nil }
    
    func withHandle<T>(_ perform: (OpaquePointer) throws -> T) throws(SQLiteError) -> T {
        guard let handle else { throw SQLiteError.closed }
        defer { reportChanges() }
        do {
            return try perform(handle)
        } catch let err as SQLiteError {
            throw err.checkingProtection(of: protectedFile)
        } catch {
            throw .init(code: SQLITE_ERROR, message: "\(error)", handle: nil)
        }
    }
    
    func register(_ tracer: @escaping StatementTracer) -> StatementTracerID {
        let id = UUID()
        tracers.append((id, tracer))
        if tracers.count == 1 { startTracing() }
        return id
    }
    
    func unregister(_ id: StatementTracerID) {
        tracers.removeAll { $0.id == id }
        if tracers.isEmpty, let handle { sqlite3_trace_v2(handle, 0, nil, nil) }
    }
    
    /// SQLite only allows one trace per connection, so this one calls every tracer.
    private func startTracing() {
        guard let handle else { return }
        // unretained, because the connection closes the handle before it goes away
        let context = Unmanaged.passUnretained(self).toOpaque()
        sqlite3_trace_v2(handle, UInt32(SQLITE_TRACE_STMT), { _, context, _, sql in
            guard let context, let sql else { return 0 }
            let connection = Unmanaged<Connection>.fromOpaque(context).takeUnretainedValue()
            let text = String(cString: sql.assumingMemoryBound(to: CChar.self))
            for tracer in connection.tracers { tracer.trace(text) }
            return 0
        }, context)
    }
    
    private func startTrackingChanges() {
        guard let handle else { return }
        // unretained, as for tracing
        let context = Unmanaged.passUnretained(self).toOpaque()
        // called for every row, including ones changed by triggers and foreign keys
        sqlite3_update_hook(handle, { context, _, _, table, _ in
            guard let context, let table else { return }
            Unmanaged<Connection>.fromOpaque(context).takeUnretainedValue().changedTables.insert(String(cString: table))
        }, context)
        sqlite3_rollback_hook(handle, { context in
            guard let context else { return }
            let connection = Unmanaged<Connection>.fromOpaque(context).takeUnretainedValue()
            connection.changedTables.removeAll()
            connection.sharedChanges?.didRollBack()
        }, context)
    }
    
    func willCommit() throws(SQLiteError) {
        guard changedTables.isEmpty == false else { return }
        try sharedChanges?.willCommit(changedTables, self)
    }
    
    private func reportChanges() {
        // a rollback forgets the changes, so if there are any and the transaction is over, they were committed
        guard changedTables.isEmpty == false, let handle, sqlite3_get_autocommit(handle) != 0 else { return }
        let tables = Set(changedTables.map { Name<Table>($0) })
        changedTables.removeAll()
        let others = sharedChanges?.didCommit() ?? []
        onCommit?(tables.union(others))
    }
    
}

extension SQLExecutor {
    
    func withStatement<T>(_ sql: String, perform: (OpaquePointer, OpaquePointer) throws -> T) throws(SQLiteError) -> T {
        return try withHandle { handle in
            var prepared: OpaquePointer?
            // the error is thrown, so SQLite doesn't need to log it too (versions that don't know the flag ignore it)
            let rc = sqlite3_prepare_v3(handle, sql, -1, UInt32(SQLITE_PREPARE_DONT_LOG), &prepared, nil)
            guard rc == SQLITE_OK, let statement = prepared else {
                throw SQLiteError(code: rc, message: nil, handle: handle)
            }
            defer { sqlite3_finalize(statement) }
            return try perform(handle, statement)
        }
    }
    
    /// Executes one or more SQL statements that produce no results.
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
    
    /// Runs `body` inside a transaction, committing if it succeeds and rolling back if it throws.
    ///
    /// `deferred` is for reads: it takes no lock until the first statement, so a read-only body never holds the write lock.
    func transaction<T>(deferred: Bool = false, _ body: (borrowing SQLExecutor) throws -> T) throws -> T {
        try execute(deferred ? "BEGIN DEFERRED TRANSACTION" : "BEGIN IMMEDIATE TRANSACTION")
        do {
            let result = try body(self)
            try willCommit()
            try execute("COMMIT TRANSACTION")
            return result
        } catch {
            try? execute("ROLLBACK TRANSACTION")
            throw error
        }
    }

    /// Runs `body` inside a transaction that's already open, undoing just what `body` did if it throws.
    func savepoint<T>(_ body: () throws -> T) throws -> T {
        // an error like a full disk can end the whole transaction, after which a savepoint would start (and commit) another one
        let isOpen = try withHandle { sqlite3_get_autocommit($0) == 0 }
        guard isOpen else { throw SQLiteError(code: SQLITE_ABORT, message: "the transaction was already rolled back", handle: nil) }

        try execute("SAVEPOINT operation")
        do {
            let result = try body()
            try execute("RELEASE SAVEPOINT operation")
            return result
        } catch {
            try? execute("ROLLBACK TO SAVEPOINT operation")
            try? execute("RELEASE SAVEPOINT operation")
            throw error
        }
    }

    /// Runs a single statement with `bindings` as its parameters, returning every row it produces.
    @discardableResult
    func query(_ sql: String, _ bindings: Array<SQLiteValue> = []) throws(SQLiteError) -> Array<Array<SQLiteValue>> {
        return try withStatement(sql) { handle, statement in
            var rc = SQLITE_OK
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

    /// Runs a single statement that produces no rows, once with each of `bindings`.
    func query(_ sql: String, each bindings: Array<Array<SQLiteValue>>) throws(SQLiteError) {
        try withStatement(sql) { handle, statement in
            for values in bindings {
                for (offset, value) in values.enumerated() {
                    let rc = value.bind(to: statement, at: Int32(offset + 1))
                    guard rc == SQLITE_OK else { throw SQLiteError(code: rc, message: nil, handle: handle) }
                }
                let rc = sqlite3_step(statement)
                guard rc == SQLITE_DONE else { throw SQLiteError(code: rc, message: nil, handle: handle) }
                sqlite3_reset(statement)
            }
        }
    }

    /// The `CREATE TABLE` text of each table in the database, keyed by lowercased table name.
    /// SQLite's internal tables (like `sqlite_sequence`) are excluded, and so is the one that isn't for storing values.
    var tableDefinitions: Dictionary<Name<Table>, String> {
        get throws(SQLiteError) {
            var definitions = Dictionary<Name<Table>, String>()
            for row in try rows("SELECT name, sql FROM sqlite_schema WHERE type = 'table'") {
                guard let name = row[0], let sql = row[1], name.hasPrefix("sqlite_") == false, name != SharedChanges.tableName else { continue }
                definitions[Name(name)] = sql
            }
            return definitions
        }
    }
    
    /// Every column of each row `sql` produces, as text (`nil` for NULL).
    private func rows(_ sql: String) throws(SQLiteError) -> Array<Array<String?>> {
        try query(sql).map { $0.map(\.string) }
    }
}
