//
//  ChangeLog.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLite3
import SQLiteSyntax
import Synchronization

/// When each of a store's tables last changed.
internal final class ChangeLog: Sendable {

    private struct Waiter {
        let tables: Set<Name<Table>>
        let continuation: CheckedContinuation<Void, Never>
    }

    private struct State {
        var version = 0
        var versions = Dictionary<Name<Table>, Int>()
        var waiters = Dictionary<UUID, Waiter>()

        func version(of tables: Set<Name<Table>>) -> Int {
            tables.reduce(0) { max($0, versions[$1] ?? 0) }
        }
    }

    private let state = Mutex(State())

    /// The number of commits that have changed something.
    var version: Int { state.withLock { $0.version } }

    /// How many tasks are waiting for a change.
    var waiterCount: Int { state.withLock { $0.waiters.count } }

    /// Records a commit that changed `tables`.
    func record(_ tables: Set<Name<Table>>) {
        let continuations = state.withLock { state in
            state.version += 1
            for table in tables { state.versions[table] = state.version }
            let affected = state.waiters.filter { $0.value.tables.isDisjoint(with: tables) == false }
            for id in affected.keys { state.waiters[id] = nil }
            return affected.values.map(\.continuation)
        }
        for continuation in continuations { continuation.resume() }
    }

    /// Returns once there's been a commit after `version` that changed any of `tables`, or the task is cancelled.
    func waitForChange(to tables: Set<Name<Table>>, after version: Int) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let isWaiting = state.withLock { state in
                    guard state.version(of: tables) <= version else { return false }
                    state.waiters[id] = Waiter(tables: tables, continuation: continuation)
                    return true
                }
                if isWaiting == false {
                    continuation.resume()
                } else if Task.isCancelled {
                    // it might have been cancelled before there was anything to stop
                    stopWaiting(id)
                }
            }
        } onCancel: {
            stopWaiting(id)
        }
    }

    /// Does nothing if it's already stopped.
    private func stopWaiting(_ id: UUID) {
        state.withLock { $0.waiters.removeValue(forKey: id) }?.continuation.resume()
    }

    /// The version of the last commit that changed any of `tables`; 0 if none has.
    func version(of tables: Set<Name<Table>>) -> Int {
        state.withLock { $0.version(of: tables) }
    }

    /// The tables changed by commits after `version`.
    func tables(changedSince version: Int) -> Set<Name<Table>> {
        state.withLock { Set($0.versions.filter { $0.value > version }.keys) }
    }
}

// MARK: - What a query depends on

extension SQLExecutor {

    /// The tables that running `sql` would read, including ones it only uses in joins and subqueries.
    func tablesRead(by sql: String) throws(SQLiteError) -> Set<Name<Table>> {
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
            let rc = sqlite3_prepare_v3(handle, sql, -1, UInt32(SQLITE_PREPARE_DONT_LOG), &statement, nil)
            sqlite3_finalize(statement)
            guard rc == SQLITE_OK else { throw SQLiteError(code: rc, message: nil, handle: handle) }
        }
        return withExtendedLifetime(reads) { reads.tables }
    }
}

private final class TablesRead {
    var tables = Set<Name<Table>>()
}

extension Schema {

    /// The tables holding values of `type`: its own, its relationships' and collections', and those of every type it refers to.
    func tables(holding type: TypeDescriptor) -> Set<Name<Table>> {
        var tables = Set<Name<Table>>()
        var seen = Set<TypeDescriptor.ID>()
        var queue = [type.resolvedTypeDescriptor]

        while let next = queue.popLast() {
            guard seen.insert(next.id).inserted, let table = directTable(for: next.id) else { continue }
            tables.insert(table.tableName)

            for related in multiValueTables(for: next.id) {
                tables.insert(related.tableName)
                for case .foreignKey("value", let target, _) in related.columns { queue.append(target) }
            }
        }
        return tables
    }
}
