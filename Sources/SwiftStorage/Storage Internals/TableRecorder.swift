//
//  TableRecorder.swift
//  ORM
//
//  Created by Dave DeLong on 12/9/26.
//

import SQLiteSyntax
import Synchronization

/// The tables that each statement a store has run reads, so that SQLite doesn't have to prepare it again to find out.
internal final class TablesReadCache: Sendable {

    // the same filter always makes the same SQL, but ones with lists of values make SQL for each length of list
    private static let limit = 256

    private let tables = Mutex(Dictionary<String, Set<Name<Table>>>())

    /// How many statements' tables are kept.
    var count: Int { tables.withLock { $0.count } }

    func tables(readBy sql: String, using executor: any SQLExecutor) throws(SQLiteError) -> Set<Name<Table>> {
        if let known = tables.withLock({ $0[sql] }) { return known }
        let read = try executor.tablesRead(by: sql)
        tables.withLock { cached in
            if cached.count >= Self.limit { cached.removeAll() }
            cached[sql] = read
        }
        return read
    }
}

/// Collects the tables that a read's fetches depend on, so it can be done again when any of them change.
// Only used by the read it's part of.
internal final class TableRecorder {

    private(set) var tables = Set<Name<Table>>()

    private let cache: TablesReadCache

    init(cache: TablesReadCache) {
        self.cache = cache
    }

    /// Records what fetching `query` reads: the tables its filter and sort read, and if `values`, the tables holding its values.
    func record<T>(_ query: Query<T>, values: Bool, using operations: StoreOperations) throws(StoreError) {
        // counting reads the same tables as fetching, apart from sorting and the values themselves
        let select = try operations.schema.idSelect(values ? query : Query(matching: query.filter))
        do {
            tables.formUnion(try cache.tables(readBy: select.sql, using: operations.executor))
        } catch {
            throw .init(error)
        }
        if values { record(valuesOf: T.self, in: operations.schema) }
    }

    /// Records the tables holding values of `type`.
    func record<T>(valuesOf type: T.Type, in schema: Schema) {
        tables.formUnion(schema.tables(holding: TypeDescriptor.for(type)))
    }
}
