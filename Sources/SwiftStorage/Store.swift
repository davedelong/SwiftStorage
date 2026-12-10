//
//  Store.swift
//  ORM
//
//  Created by Dave DeLong on 11/25/26.
//

import Foundation
import SQLiteSyntax
import SQLite3
import Synchronization

public actor Store {

    public enum Location: Sendable {
        /// A private, temporary database that is discarded when the store is deallocated.
        case memory
        /// A database file, which is created if it doesn't already exist.
        ///
        /// `protection` is when the file can be used while the device is locked. Without it, that's up to the system, and an existing file isn't changed.
        case file(URL, protection: FileProtection? = nil)

        /// A database file in the user's Application Support folder, in a folder of its own named for the app.
        ///
        /// It's the same file every time, so an app's data is there the next time it's launched. It's named for the app's
        /// bundle identifier, or if it doesn't have one, such as a command-line tool, for its process.
        public static var `default`: Location { .file(defaultURL) }

        /// The same file as `default`, which can be used when `protection` says.
        public static func `default`(protection: FileProtection) -> Location { .file(defaultURL, protection: protection) }

        internal static var defaultURL: URL {
            url(in: applicationSupport, bundleIdentifier: Bundle.main.bundleIdentifier, processName: ProcessInfo.processInfo.processName)
        }

        /// So that tests don't use the real one.
        @TaskLocal internal static var applicationSupport = URL.applicationSupportDirectory

        internal static func url(in folder: URL, bundleIdentifier: String?, processName: String) -> URL {
            var name = processName
            if let bundleIdentifier, bundleIdentifier.isEmpty == false { name = bundleIdentifier }
            return folder.appending(path: name, directoryHint: .isDirectory).appending(path: name + ".sqlite", directoryHint: .notDirectory)
        }
    }

    internal let schema: Schema
    public let location: Location

    private let tables: Array<StoredTable>
    /// Reads the file without waiting for the actor; nil if it can't be read by more than one connection.
    // before the connection, so that it's closed first: only the connection can clean up the write-ahead log
    nonisolated internal let readers: ReaderPool?
    internal let connection: Connection
    nonisolated internal let changes: ChangeLog
    nonisolated internal let snapshots: LiveSnapshots
    /// Tells other processes about changes; nil if none of them can use the same database.
    nonisolated internal let notice: ChangeNotice?
    /// The tracers and profilers, which every connection calls.
    nonisolated private let hooks = StatementHooks()
    
    internal struct LiveOptions {
        /// How many values a live query loads at a time.
        var batchSize = 50
        /// How long a live query's old results can keep loading values as they're needed, before loading the rest of them.
        var oldResultsDelay = Duration.seconds(1)
    }
    nonisolated internal let liveOptions = Mutex(LiveOptions())
    /// The tables that statements the store has run read.
    nonisolated internal let tablesReadCache = TablesReadCache()
    
    private let migrator: any StoreMigrator
    
    private var isDestroyed = false

    /// What a store does when its database file has tables that are incompatible with its schema.
    public enum IncompatibleSchemaAction: Sendable {
        /// Throw `StoreError.incompatibleTable`, leaving the file as it was.
        case `throw`
        /// Delete the database and start over with an empty one.
        ///
        /// Only do this if no other process can be using the file, as with `destroy()`. If another store in this process has it
        /// open, opening throws `StoreError.cannotResetOpenFile` instead.
        case reset
    }

    /// Whether opening the store reset its database, because it was incompatible with the schema.
    nonisolated public let wasReset: Bool
    
    internal var sqlTableNames: Set<Name<Table>> {
        get throws {
            let tables = try connection.tableDefinitions
            return Set(tables.keys)
        }
    }
    
    /// Opens (or creates) a database that stores values of these types, and of the types they refer to.
    ///
    /// Without a `location`, it's a file for the app that's kept in Application Support; see `Location.default`.
    public init(storing first: any Any.Type, _ others: any Any.Type..., location: Location = .default,
                onIncompatibleSchema: IncompatibleSchemaAction = .throw) throws(StoreError) {
        do {
            let types = [first] + others
            let schema = try Schema(types: types)
            try self.init(schema: schema, location: location, onIncompatibleSchema: onIncompatibleSchema)
        } catch {
            throw StoreError(error)
        }
    }

    /// Opens (or creates) the database at `location` and creates any of the schema's tables that don't exist yet.
    ///
    /// Any number of stores can have the same file open, in this process or others, and each sees what the others change.
    ///
    /// If the file has a table that can't be migrated to the schema, `onIncompatibleSchema` says whether to throw or start over.
    /// An in-memory location always starts out empty.
    internal init(schema: Schema, location: Location = .default, onIncompatibleSchema: IncompatibleSchemaAction = .throw) throws(StoreError) {
        self.schema = schema
        self.location = location
        self.tables = schema.storedTables
        self.migrator = DefaultMigrator()

        do {
            var connection = try OpenFile.connect(to: location, hooks: hooks)
            do {
                try migrator.migrate(to: schema, using: connection)
                wasReset = false
            } catch StoreError.incompatibleTable(let table, let problems) {
                guard onIncompatibleSchema == .reset, case .file(let url, _) = location else {
                    throw StoreError.incompatibleTable(table, problems)
                }
                try OpenFile.reset(connection, at: url)
                connection = try OpenFile.connect(to: location, hooks: hooks)
                try migrator.migrate(to: schema, using: connection)
                wasReset = true
            }
            self.connection = connection
            let changes = ChangeLog()
            self.changes = changes
            let snapshots = LiveSnapshots(location: location, changes: changes, hooks: hooks)
            self.snapshots = snapshots
            if case .file(let url, let protection) = location, try connection.query("PRAGMA journal_mode") == [[.text("wal")]] {
                self.readers = ReaderPool(url, protection: protection, hooks: hooks)
            } else {
                self.readers = nil
            }
            
            if let file = connection.file {
                connection.sharedChanges = try SharedChanges(tables: Set(tables.map(\.tableName)), executor: connection)
                notice = ChangeNotice(file.noticeName)
            } else {
                notice = nil
            }
            connection.onCommit = { [unowned connection, notice] tables in
                changes.record(tables)
                snapshots.tablesChanged(tables, dataVersion: connection.sharedChanges?.dataVersion, connection)
                if let notice {
                    notice.post()
                    Store.findOtherChanges(connection, changes, snapshots)
                }
            }
        } catch {
            throw .init(error)
        }
        
        connection.file?.store = self
        notice?.listen { [weak self] in
            guard let self else { return }
            Task { await self.findOtherChanges() }
        }
    }

    // MARK: - Destroying

    /// Deletes the database at `location`: its file, and the ones SQLite keeps beside it.
    ///
    /// Every store in this process that has the file open is destroyed first, as `destroy()` would be; stores in other processes aren't.
    /// It's fine if there isn't a file. An in-memory location has nothing to delete.
    public static func destroy(at location: Location) async throws(StoreError) {
        guard case .file(let url, _) = location else { return }
        try await OpenFile.delete(url)
    }

    /// Closes the store and deletes its database, as `destroy(at:)` does, along with every other store in this process that has it open.
    ///
    /// Afterwards, using any of those stores throws `StoreError.destroyed`, and their observed queries stop updating. A new store can be
    /// opened at the same location, and starts out empty. Destroying a store again does nothing.
    public func destroy() async throws(StoreError) {
        guard isDestroyed == false else { return }
        close()
        try await Store.destroy(at: location)
    }

    /// Closes the store for good, before its database is deleted.
    internal func close() {
        guard isDestroyed == false else { return }
        isDestroyed = true

        notice?.stop()
        hooks.removeAll()
        // the connections to the file are closed before it's deleted, and the store's last, since it could still be writing the log
        readers?.close()
        snapshots.close()
        connection.close()
        // so the file can be deleted
        connection.file = nil
    }

    /// Updates live queries if another process has changed what they're of.
    internal func findOtherChanges() {
        guard isDestroyed == false else { return }
        Store.findOtherChanges(connection, changes, snapshots)
    }

    private static func findOtherChanges(_ connection: Connection, _ changes: ChangeLog, _ snapshots: LiveSnapshots) {
        guard let shared = connection.sharedChanges, let tables = try? shared.check(connection), tables.isEmpty == false else { return }
        changes.record(tables)
        snapshots.tablesChanged(tables, dataVersion: shared.dataVersion, connection)
    }

    internal var operations: StoreOperations { StoreOperations(schema: schema, executor: connection) }

    /// Runs `body` in a transaction that doesn't change anything, without waiting for whatever else the store is doing if possible.
    ///
    /// Nothing in its result can be part of the store.
    @concurrent nonisolated internal func readOperations<R>(_ body: @Sendable (StoreOperations) throws -> R) async throws(StoreError) -> sending R {
        guard let readers else { return try await readFromActor(body) }
        do {
            return try await readers.read { [schema] connection in
                nonisolated(unsafe) let result = try connection.transaction(deferred: true) { _ in
                    try body(StoreOperations(schema: schema, executor: connection))
                }
                return result
            }
        } catch {
            throw .init(error)
        }
    }

    private func readFromActor<R>(_ body: @Sendable (StoreOperations) throws -> R) throws(StoreError) -> sending R {
        do {
            nonisolated(unsafe) let result = try connection.transaction(deferred: true) { _ in try body(operations) }
            return result
        } catch {
            throw .init(error)
        }
    }

    /// Runs `body` in a transaction, which is rolled back if it throws.
    internal func write<R>(_ body: (StoreOperations) throws -> R) throws(StoreError) -> R {
        do {
            return try connection.transaction { _ in try body(operations) }
        } catch {
            throw .init(error)
        }
    }

    // MARK: - Tracing and profiling

    /// Calls `tracer` with the SQL of every statement the store runs as it starts, until it's unregistered.
    ///
    /// ```swift
    /// let tracer = store.trace { sql in print(sql) }
    /// ```
    ///
    /// The SQL has its parameters left as `?`. Statements that read can run at the same time, so `tracer` can be called on
    /// several threads at once, and it mustn't use the store.
    nonisolated public func trace(_ tracer: @escaping @Sendable (String) -> Void) -> StatementTracerID {
        hooks.register(tracer: tracer)
    }

    /// Calls `profiler` with the SQL of every statement the store runs once it's finished, and how long it took, until it's unregistered.
    ///
    /// The SQL is as it is for a tracer, and `profiler` is called the same way.
    ///
    /// ```swift
    /// let profiler = store.profile { sql, duration in print(duration, sql) }
    /// ```
    nonisolated public func profile(_ profiler: @escaping @Sendable (String, Duration) -> Void) -> StatementProfilerID {
        hooks.register(profiler: profiler)
    }

    /// Stops calling a tracer or profiler. Does nothing if it's already unregistered.
    nonisolated public func unregister(_ id: UUID) {
        hooks.unregister(id)
    }
    
    internal func execute(_ sql: String) throws(StoreError) {
        do {
            return try connection.execute(sql)
        } catch {
            throw .sqlite(error)
        }
    }

    /// Every row `sql` produces. For tests and debugging.
    internal func rows(_ sql: String, _ bindings: Array<SQLiteValue> = []) throws(StoreError) -> Array<Array<SQLiteValue>> {
        do {
            return try connection.query(sql, bindings)
        } catch {
            throw .sqlite(error)
        }
    }
}
