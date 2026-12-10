//
//  LiveSnapshots.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLiteSyntax
import Synchronization

/// Takes the snapshots that a store's live queries load their values from.
internal final class LiveSnapshots: Sendable {

    private struct Tracked {
        weak let source: LiveSource?
        let tables: Set<Name<Table>>
    }

    private struct State {
        var tracked = Array<Tracked>()
        var reader: SnapshotReader?
        var isClosed = false
    }

    private let location: Store.Location
    private let changes: ChangeLog
    private let hooks: StatementHooks?
    // weak, because live queries can keep this after the store is gone
    private weak let registration: OpenFiles.Registration?
    private let state = Mutex(State())

    var reader: SnapshotReader? { state.withLock { $0.reader } }

    init(location: Store.Location, changes: ChangeLog, hooks: StatementHooks? = nil, registration: OpenFiles.Registration? = nil) {
        self.location = location
        self.changes = changes
        self.hooks = hooks
        self.registration = registration
    }

    /// Other connections can't open an in-memory database.
    var areSupported: Bool {
        if case .file = location { return true }
        return false
    }

    /// Pins the version of the database that `executor` is reading, in a transaction.
    func pin(_ executor: any SQLExecutor) throws -> PinnedSnapshot? {
        guard case .file(let url, let protection) = location else { return nil }
        let snapshot = try Snapshot(of: executor)
        let reader = try state.withLock { state in
            if state.isClosed { throw SQLiteError.closed }
            let reader = if let existing = state.reader { existing } else {
                try SnapshotReader(url, protection: protection, hooks: hooks, registration: registration)
            }
            state.reader = reader
            return reader
        }
        return try reader.pin(snapshot)
    }

    /// Closes the connections that snapshots are read with, after which they can't be pinned or loaded.
    func close() {
        let reader = state.withLock { state in
            state.isClosed = true
            state.tracked.removeAll()
            defer { state.reader = nil }
            return state.reader
        }
        reader?.close()
    }

    /// `pin` needs something to have been written since the write-ahead log was last empty, such as when the file was opened.
    /// This writes something that makes no difference.
    func prepareToPin(_ connection: Connection) throws(SQLiteError) {
        guard case .integer(let version) = try connection.pragma("user_version") else { return }
        try connection.pragma("user_version", set: .integer(version))
    }

    /// Moves `source` to a newer snapshot after each commit, for as long as none changes any of `tables`.
    /// Otherwise the write-ahead log would keep growing.
    ///
    /// - Parameter version: The version of the store, from before its first snapshot.
    func track(_ source: LiveSource, tables: Set<Name<Table>>, since version: Int) {
        state.withLock { state in
            // it might be too late. Commits are recorded before `tablesChanged` is called, so one that isn't yet will still get there
            guard changes.version(of: tables) <= version else { return }
            state.tracked.append(Tracked(source: source, tables: tables))
        }
    }

    /// Called after each commit has been recorded, with the store's connection.
    ///
    /// - Parameter dataVersion: The connection's data version when everything that other processes had changed was recorded.
    func tablesChanged(_ tables: Set<Name<Table>>, dataVersion: SQLiteValue?, _ connection: Connection) {
        // anything that's tracked after this could be from a later version than the snapshot that's about to be taken
        let tracked = state.withLock { state in
            state.tracked.removeAll { $0.source == nil || $0.tables.isDisjoint(with: tables) == false }
            return state.tracked
        }
        // failing is fine: they're all still at a version they can be loaded from.
        // if another process has changed something since, then there will be another chance once it's known what
        guard tracked.isEmpty == false,
              let (current, snapshot) = try? connection.transaction(deferred: true, { executor in
                  // the data version is only up to date once something's been read
                  let snapshot = try executor.query(Select.schemaCount).isEmpty ? nil : try pin(executor)
                  return (try executor.dataVersion, snapshot)
              }),
              let snapshot, current == dataVersion else { return }

        for tracked in tracked { tracked.source?.move(to: snapshot) }
    }
}

extension SQLExecutor {
    /// Changes when another connection, such as another process's, changes the database.
    var dataVersion: SQLiteValue? {
        get throws(SQLiteError) { try pragma("data_version") }
    }
}
