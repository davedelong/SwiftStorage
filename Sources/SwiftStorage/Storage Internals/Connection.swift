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

/// Called with the SQL of each statement once it's finished, as for `StatementTracer`, and how long it took.
typealias StatementProfiler = (String, Duration) -> Void

/// A registered tracer, which is what `Store.unregister(_:)` takes.
public typealias StatementTracerID = UUID

/// A registered profiler, which is what `Store.unregister(_:)` takes.
public typealias StatementProfilerID = UUID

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
    
    /// Sets a pragma, ignoring any row it produces.
    func pragma(_ name: String, set value: PragmaValue) throws(SQLiteError) {
        // `query` rather than `execute`: some (like `journal_mode`) return a row, and `query` doesn't log if the file isn't a database
        try query(PragmaStatement(pragmaName: Name(value: name), value: .assignment(value)))
    }
    
    /// The pragma's current value; `.null` if it produces no row.
    func pragma(_ name: String) throws(SQLiteError) -> SQLiteValue {
        try query(PragmaStatement(pragmaName: Name(value: name), value: nil)).first?.first ?? .null
    }
    
    /// Every row a pragma that takes an argument produces, such as `foreign_key_check`.
    func pragma(_ name: String, _ argument: PragmaValue) throws(SQLiteError) -> Array<Array<SQLiteValue>> {
        try query(PragmaStatement(pragmaName: Name(value: name), value: .call(argument)))
    }
}

extension PragmaValue {
    // not a keyword, so it's written as a bare name
    static var off: PragmaValue { .name(Name(value: "OFF")) }
    
    static func integer(_ value: Int64) -> PragmaValue {
        .signedNumber(SignedNumber(numericLiteral: .integer(value)))
    }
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
    
    private let location: Store.Location
    
    /// What keeps its file from being deleted until it's closed; nil if nothing does.
    var registration: OpenFiles.Registration?
    
    /// What other processes change; nil until `startNotifying()`, or if no other process can use its database.
    private(set) var sharedChanges: SharedChanges?
    
    /// What's told about each commit; nil until `startNotifying()`, and once it's closed.
    private var notifier: StoreChangeNotifier?
    
    // the tables changed by the current transaction
    private var changedTables = Set<String>()
    
    // in the order they were registered
    private var tracers = Array<(id: StatementTracerID, trace: StatementTracer)>()
    private var profilers = Array<(id: StatementProfilerID, profile: StatementProfiler)>()
    
    /// The store's tracers and profilers, which it calls after its own.
    private let hooks: StatementHooks?
    /// The `hooks` it's using, and the version of them.
    private var hooksGeneration = 0
    private var storeHooks = StatementHooks.State()
    /// What SQLite is reporting to it.
    private var traceMask: UInt32 = 0
    /// When each statement that's running started, for profilers.
    // SQLite measures in whole milliseconds, which is too coarse to be of much use
    private var started = Dictionary<OpaquePointer, ContinuousClock.Instant>()
    
    /// A `readOnly` connection can only open a file that a store already has open.
    init(location: Store.Location, readOnly: Bool = false, hooks: StatementHooks? = nil, registration: OpenFiles.Registration? = nil) throws(SQLiteError) {
        self.location = location
        self.hooks = hooks
        self.registration = registration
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
            try query(Select.schemaCount)
            return
        }
        
        // foreign key enforcement is off by default, per connection
        try pragma("foreign_keys", set: .on)
        // a cleanup trigger deleting a nested value cascades into the same join table, which needs the trigger to fire again
        try pragma("recursive_triggers", set: .on)
        // this is the first to read the file
        try pragma("journal_mode", set: .name(Name(value: "WAL")))
        
        startTrackingChanges()
    }
    
    deinit {
        // the registration is released after this
        sqlite3_close_v2(handle)
    }
    
    /// Closes the handle, after which using the connection throws `SQLiteError.closed`. Does nothing if it's already closed.
    func close() {
        guard let handle else { return }
        // before the handle, because only the last connection to the file can clean up the write-ahead log
        notifier?.close()
        notifier = nil
        // any transaction is rolled back, and the hooks that refer to this go away with the handle
        sqlite3_close_v2(handle)
        self.handle = nil
        tracers.removeAll()
        profilers.removeAll()
        started.removeAll()
        storeHooks = StatementHooks.State()
        changedTables.removeAll()
        sharedChanges = nil
        // last, because the file can be deleted without it
        registration = nil
    }
    
    var isClosed: Bool { handle == nil }
    
    func withHandle<T>(_ perform: (OpaquePointer) throws -> T) throws(SQLiteError) -> T {
        guard let handle else { throw SQLiteError.closed }
        syncHooks()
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
        updateTracing()
        return id
    }
    
    func register(profiler: @escaping StatementProfiler) -> StatementProfilerID {
        let id = UUID()
        profilers.append((id, profiler))
        updateTracing()
        return id
    }
    
    /// Unregisters a tracer or a profiler.
    func unregister(_ id: UUID) {
        tracers.removeAll { $0.id == id }
        profilers.removeAll { $0.id == id }
        updateTracing()
    }
    
    /// Picks up changes to the store's tracers and profilers.
    private func syncHooks() {
        guard let hooks else { return }
        let generation = hooks.currentGeneration
        guard generation != hooksGeneration else { return }
        hooksGeneration = generation
        storeHooks = hooks.current
        updateTracing()
    }
    
    /// SQLite only allows one trace per connection, so this one calls every tracer and profiler, and asks for only what they need.
    private func updateTracing() {
        guard let handle else { return }
        var mask: UInt32 = 0
        if tracers.isEmpty == false || storeHooks.tracers.isEmpty == false { mask |= UInt32(SQLITE_TRACE_STMT) }
        // profiling needs to know when statements start too
        if profilers.isEmpty == false || storeHooks.profilers.isEmpty == false { mask |= UInt32(SQLITE_TRACE_STMT | SQLITE_TRACE_PROFILE) }
        if mask & UInt32(SQLITE_TRACE_PROFILE) == 0 { started.removeAll() }
        guard mask != traceMask else { return }
        traceMask = mask
        guard mask != 0 else {
            sqlite3_trace_v2(handle, 0, nil, nil)
            return
        }
        // unretained, because the connection closes the handle before it goes away
        let context = Unmanaged.passUnretained(self).toOpaque()
        sqlite3_trace_v2(handle, mask, { kind, context, statement, detail in
            guard let context else { return 0 }
            let connection = Unmanaged<Connection>.fromOpaque(context).takeUnretainedValue()
            switch Int32(kind) {
                case SQLITE_TRACE_STMT:
                    let now = ContinuousClock.now
                    if connection.traceMask & UInt32(SQLITE_TRACE_PROFILE) != 0, let statement {
                        // it's reported again as each trigger it fires starts
                        let key = OpaquePointer(statement)
                        if connection.started[key] == nil { connection.started[key] = now }
                    }
                    guard let detail, connection.tracers.isEmpty == false || connection.storeHooks.tracers.isEmpty == false else { return 0 }
                    let text = String(cString: detail.assumingMemoryBound(to: CChar.self))
                    // copied, so that one can unregister itself
                    for tracer in connection.tracers { tracer.trace(text) }
                    for tracer in connection.storeHooks.tracers { tracer.trace(text) }
                case SQLITE_TRACE_PROFILE:
                    let now = ContinuousClock.now
                    guard let statement, let detail, let sql = sqlite3_sql(OpaquePointer(statement)) else { return 0 }
                    let text = String(cString: sql)
                    let measured = connection.started.removeValue(forKey: OpaquePointer(statement)).map { now - $0 }
                    let duration = measured ?? .nanoseconds(detail.assumingMemoryBound(to: Int64.self).pointee)
                    for profiler in connection.profilers { profiler.profile(text, duration) }
                    for profiler in connection.storeHooks.profilers { profiler.profile(text, duration) }
                default:
                    break
            }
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
    
    /// Starts keeping track of what's changed, for the store that's going to use it. Only for a connection that can write.
    ///
    /// It isn't part of `init` because it can add a table, and a file that can't be migrated has to be left as it was.
    @discardableResult
    func startNotifying() throws(SQLiteError) -> StoreChangeNotifier {
        // nothing else can use a database in memory, and one that's only read has another connection that does this
        if case .file = location, openFlags & SQLITE_OPEN_READONLY == 0 { sharedChanges = try SharedChanges(executor: self) }
        let notifier = StoreChangeNotifier(noticeName: registration?.file.noticeName, location: location, hooks: hooks, registration: registration)
        self.notifier = notifier
        return notifier
    }
    
    /// Called by the store that's going to use it, after `startNotifying()`.
    func setOwner(_ store: Store) {
        // as soon as the registration has the store, whatever deletes the file can close this on another thread
        let notifier = notifier
        registration?.update { $0.store = store }
        notifier?.start { [weak store] in
            guard let store else { return }
            await Connection.findOtherChanges(for: store)
        }
    }
    
    /// Only the store's actor can use its connection.
    private static func findOtherChanges(for store: isolated Store) {
        store.connection.findOtherChanges()
    }
    
    /// Finds out whether another store or process has changed the database. Does nothing if it's closed.
    func findOtherChanges() {
        notifier?.checkOthers(self)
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
        notifier?.didCommit(tables.union(others), self)
    }
    
}

/// A statement's SQL, as SQLiteSyntax built it. It's the only SQL an executor runs.
///
/// Building it is the slow part, so it can be kept and run again.
internal struct SQL: Hashable, Sendable, CustomStringConvertible {

    fileprivate let text: String

    init(_ statement: some Syntax) throws(SQLiteError) {
        do {
            text = try statement.sql()
        } catch {
            throw SQLiteError(code: SQLITE_ERROR, message: "\(error)", handle: nil)
        }
    }

    var description: String { text }
}

extension SQLExecutor {
    
    /// Executes a statement that produces no results.
    func execute(_ statement: some Syntax) throws(SQLiteError) {
        try execute(try SQL(statement))
    }
    
    func execute(_ sql: SQL) throws(SQLiteError) {
        try execute(text: sql.text)
    }
    
    /// Runs a single statement with `bindings` as its parameters, returning every row it produces.
    @discardableResult
    func query(_ statement: some Syntax, _ bindings: Array<SQLiteValue> = []) throws(SQLiteError) -> Array<Array<SQLiteValue>> {
        try query(try SQL(statement), bindings)
    }
    
    @discardableResult
    func query(_ sql: SQL, _ bindings: Array<SQLiteValue> = []) throws(SQLiteError) -> Array<Array<SQLiteValue>> {
        try query(text: sql.text, bindings)
    }
    
    /// Runs a single statement that produces no rows, once with each of `bindings`.
    func query(_ statement: some Syntax, each bindings: Array<Array<SQLiteValue>>) throws(SQLiteError) {
        try query(try SQL(statement), each: bindings)
    }
    
    func query(_ sql: SQL, each bindings: Array<Array<SQLiteValue>>) throws(SQLiteError) {
        try query(text: sql.text, each: bindings)
    }
    
    /// Runs `body` inside a transaction, committing if it succeeds and rolling back if it throws.
    ///
    /// `deferred` is for reads: it takes no lock until the first statement, so a read-only body never holds the write lock.
    func transaction<T>(deferred: Bool = false, _ body: (borrowing SQLExecutor) throws -> T) throws -> T {
        try execute(BeginStatement.transaction(deferred: deferred))
        do {
            let result = try body(self)
            try willCommit()
            try execute(CommitStatement.transaction)
            return result
        } catch {
            try? execute(RollbackStatement.transaction)
            throw error
        }
    }

    /// Runs `body` inside a transaction that's already open, undoing just what `body` did if it throws.
    func savepoint<T>(_ body: () throws -> T) throws -> T {
        // an error like a full disk can end the whole transaction, after which a savepoint would start (and commit) another one
        let isOpen = try withHandle { sqlite3_get_autocommit($0) == 0 }
        guard isOpen else { throw SQLiteError(code: SQLITE_ABORT, message: "the transaction was already rolled back", handle: nil) }

        let name: Name<Savepoint> = "operation"
        try execute(SavepointStatement(savepointName: name))
        do {
            let result = try body()
            try execute(ReleaseStatement.savepoint(name))
            return result
        } catch {
            try? execute(RollbackStatement.to(name))
            try? execute(ReleaseStatement.savepoint(name))
            throw error
        }
    }

    // MARK: - SQL text
    
    // Only for SQL that SQLiteSyntax built, which is why these are private.
    
    private func withStatement<T>(_ sql: String, perform: (OpaquePointer, OpaquePointer) throws -> T) throws(SQLiteError) -> T {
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
    
    private func execute(text sql: String) throws(SQLiteError) {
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
    
    private func query(text sql: String, _ bindings: Array<SQLiteValue>) throws(SQLiteError) -> Array<Array<SQLiteValue>> {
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

    private func query(text sql: String, each bindings: Array<Array<SQLiteValue>>) throws(SQLiteError) {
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

    // MARK: - What a query depends on

    /// The tables that running `statement` would read, including ones it only uses in joins and subqueries.
    func tablesRead(by statement: some Syntax) throws(SQLiteError) -> Set<Name<Table>> {
        try tablesRead(by: try SQL(statement))
    }

    func tablesRead(by sql: SQL) throws(SQLiteError) -> Set<Name<Table>> {
        let reads = TablesRead()
        try withHandle { handle in
            // SQLite asks for permission to read each column as it prepares a statement
            sqlite3_set_authorizer(handle, { context, action, table, _, _, _ in
                if action == SQLITE_READ, let context, let table {
                    let name = Name<Table>(String(cString: table))
                    let readContent = Unmanaged<TablesRead>.fromOpaque(context).takeUnretainedValue()
                    readContent.tables.insert(name)
                }
                return SQLITE_OK
            }, Unmanaged.passUnretained(reads).toOpaque())
            defer { sqlite3_set_authorizer(handle, nil, nil) }

            var statement: OpaquePointer?
            // the error is thrown, so SQLite does not need to log it too
            let rc = sqlite3_prepare_v3(handle, sql.text, -1, UInt32(SQLITE_PREPARE_DONT_LOG), &statement, nil)
            sqlite3_finalize(statement)
            guard rc == SQLITE_OK else { throw SQLiteError(code: rc, message: nil, handle: handle) }
        }
        return withExtendedLifetime(reads) { reads.tables }
    }
    
    /// The `CREATE TABLE` text of each table in the database, keyed by lowercased table name.
    /// SQLite's internal tables (like `sqlite_sequence`) are excluded, and so is the one that isn't for storing values.
    var tableDefinitions: Dictionary<Name<Table>, String> {
        get throws(SQLiteError) {
            var definitions = Dictionary<Name<Table>, String>()
            let tables = Select.columns(["name", "sql"], from: "sqlite_schema", where: SQLiteSyntax.Expression.column("type") == "table")
            for row in try rows(tables) {
                guard let name = row[0], let sql = row[1], name.hasPrefix("sqlite_") == false, name != SharedChanges.tableName else { continue }
                definitions[Name(name)] = sql
            }
            return definitions
        }
    }
    
    /// Every column of each row `statement` produces, as text (`nil` for NULL).
    private func rows(_ statement: some Syntax) throws(SQLiteError) -> Array<Array<String?>> {
        try query(statement).map { $0.map(\.string) }
    }
}

private final class TablesRead {
    var tables = Set<Name<Table>>()
}
