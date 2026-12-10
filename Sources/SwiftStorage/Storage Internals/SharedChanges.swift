//
//  SharedChanges.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLiteSyntax

/// Finds out what other processes have changed in a store's file.
///
/// Each transaction records which tables it changed in a table of its own, so it's always as up to date as the rest of the file.
/// A change that isn't recorded there, such as one made with another SQLite tool, could be to anything.
///
/// Like the connection it's part of, it's not thread-safe.
internal final class SharedChanges {

    static let tableName = "SwiftStorage_changes"
    private static var table: Name<Table> { Name(tableName) }

    private struct Found {
        var version: Int64
        let dataVersion: SQLiteValue?
        /// The tables changed by other processes.
        let tables: Set<Name<Table>>
    }

    /// Every table that matters.
    private let tables: Set<Name<Table>>
    /// The last recorded change that's been seen.
    private var version: Int64
    /// The connection's data version as of the last time it looked for changes.
    private(set) var dataVersion: SQLiteValue?
    /// What's been found by a transaction that hasn't been committed yet.
    private var pending: Found?

    init(tables: Set<Name<Table>>, executor: any SQLExecutor) throws(SQLiteError) {
        // rows of a table without rowids aren't reported as changes
        var create = Table.Create(name: SharedChanges.table, ifNotExists: true)
        create.columns = [
            ColumnDefinition(name: "name", typeName: .text, constraints: [.notNull, .primaryKey]),
            ColumnDefinition("version", type: .integer, canBeNull: false),
        ]
        create.options = [.strict, .withoutRowid]
        try executor.execute(create)
        self.tables = tables
        // first, in case there's a change between the two
        self.dataVersion = try executor.dataVersion
        self.version = 0
        self.version = try rows(executor).map(\.version).max() ?? 0
    }

    private func rows(_ executor: any SQLExecutor) throws(SQLiteError) -> Array<(name: Name<Table>, version: Int64)> {
        let select = Select.columns(["name", "version"], from: SharedChanges.table,
                                    where: SQLiteSyntax.Expression.column("version") > .boundValue)
        return try executor.query(select, [.integer(version)]).compactMap { row in
            guard case .text(let name) = row[0], case .integer(let version) = row[1] else { return nil }
            return (Name(name), version)
        }
    }

    /// What other processes have changed since the last time. This must be in a transaction.
    private func find(_ executor: any SQLExecutor) throws(SQLiteError) -> Found {
        // first, since it's only up to date once something's been read
        let rows = try rows(executor)
        let dataVersion = try executor.dataVersion
        var changed = Set<Name<Table>>()
        if dataVersion != self.dataVersion {
            changed = rows.isEmpty ? tables : Set(rows.map(\.name))
        }
        return Found(version: rows.map(\.version).max() ?? version, dataVersion: dataVersion, tables: changed)
    }

    private func finish(_ found: Found) -> Set<Name<Table>> {
        version = found.version
        dataVersion = found.dataVersion
        return found.tables
    }

    /// The tables that other processes have changed since the last time.
    func check(_ executor: any SQLExecutor) throws -> Set<Name<Table>> {
        finish(try executor.transaction(deferred: true) { try find($0) })
    }

    // MARK: - Committing

    /// Records the tables changed by a transaction that's about to be committed.
    func willCommit(_ tables: Set<String>, _ executor: any SQLExecutor) throws(SQLiteError) {
        // nothing else can be committed until this is, so this is everything up until then
        var found = try find(executor)
        found.version += 1
        try executor.query(SharedChanges.recordChange, each: tables.sorted().map { [.text($0), .integer(found.version)] })
        pending = found
    }

    /// `INSERT INTO … VALUES (?1, ?2) ON CONFLICT (name) DO UPDATE SET version = ?2`
    private static var recordChange: InsertStatement {
        let name = SQLiteSyntax.Expression.bindParameter(.nth(1))
        let version = SQLiteSyntax.Expression.bindParameter(.nth(2))
        let conflict = Upsert.ClausesElement.OnConflict(indexedColumns: [IndexedColumn(target: .columnName("name"))])
        let update = Upsert.ClausesElement.Do.UpdateSetElement(target: .columnName("version"), expression: version)
        let upsert: Upsert = [Upsert.ClausesElement(onConflict: conflict, do: .updateSet(updateSet: [update]))]
        let row = SQLiteSyntax.Values.ValuesElement(expressions: [name, version])
        return InsertStatement(action: .insert(), tableName: table,
                               source: .rows(values: .values(SQLiteSyntax.Values(values: [row])), upsert: upsert))
    }

    /// Returns the tables that other processes had changed before that.
    func didCommit() -> Set<Name<Table>> {
        guard let pending else { return [] }
        self.pending = nil
        return finish(pending)
    }

    func didRollBack() {
        pending = nil
    }
}
