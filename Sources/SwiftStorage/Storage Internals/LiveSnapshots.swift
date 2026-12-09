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
        let dataVersion: SQLiteValue?
    }

    private struct State {
        var tracked = Array<Tracked>()
        var reader: SnapshotReader?
        /// What the store's own connection last said. Only another process can change this.
        var dataVersion: SQLiteValue?
    }

    /// When some rows were about to be read.
    struct Start {
        /// The version of the store.
        let version: Int
        fileprivate let dataVersion: SQLiteValue?
    }

    private let location: Store.Location
    private let changes: ChangeLog
    private let state: Mutex<State>

    var reader: SnapshotReader? { state.withLock { $0.reader } }

    init(location: Store.Location, changes: ChangeLog, connection: Connection) throws(SQLiteError) {
        self.location = location
        self.changes = changes
        self.state = Mutex(State(dataVersion: try connection.dataVersion))
    }

    /// Other connections can't open an in-memory database.
    var areSupported: Bool {
        if case .file = location { return true }
        return false
    }

    /// The store is about to be read.
    func start() -> Start {
        state.withLock { Start(version: changes.version, dataVersion: $0.dataVersion) }
    }

    /// Pins the version of the database that `executor` is reading, in a transaction.
    func pin(_ executor: any SQLExecutor) throws -> PinnedSnapshot? {
        guard case .file(let url) = location else { return nil }
        let snapshot = try Snapshot(of: executor)
        let reader = try state.withLock { state in
            let reader = if let existing = state.reader { existing } else { try SnapshotReader(url) }
            state.reader = reader
            return reader
        }
        return try reader.pin(snapshot)
    }

    /// `pin` needs something to have been written since the write-ahead log was last empty, such as when the file was opened.
    /// This writes something that makes no difference.
    func prepareToPin(_ connection: Connection) throws(SQLiteError) {
        guard case .integer(let version)? = try connection.query("PRAGMA user_version").first?.first else { return }
        try connection.execute("PRAGMA user_version = \(version)")
    }

    /// Moves `source` to a newer snapshot after each commit, for as long as none changes any of `tables`.
    /// Otherwise the write-ahead log would keep growing.
    ///
    /// - Parameter start: From before its first snapshot.
    func track(_ source: LiveSource, tables: Set<Name<Table>>, since start: Start) {
        state.withLock { state in
            // it might be too late. Commits are recorded before `tablesChanged` is called, so one that isn't yet will still get there
            guard changes.version(of: tables) <= start.version else { return }
            state.tracked.append(Tracked(source: source, tables: tables, dataVersion: start.dataVersion))
        }
    }

    /// Called after each commit has been recorded, with the connection that made it.
    func tablesChanged(_ tables: Set<Name<Table>>, _ connection: Connection) {
        // anything that's tracked after this could be from a later version than the snapshot that's about to be taken
        let tracked = state.withLock { state in
            state.tracked.removeAll { $0.source == nil || $0.tables.isDisjoint(with: tables) == false }
            return state.tracked
        }
        // failing is fine: they're all still at a version they can be loaded from
        guard tracked.isEmpty == false,
              let (dataVersion, snapshot) = try? connection.transaction(deferred: true, { (try $0.dataVersion, try pin($0)) }),
              let snapshot else { return }

        // there's no telling what another process changed
        for tracked in tracked where tracked.dataVersion == dataVersion { tracked.source?.move(to: snapshot) }
        state.withLock { state in
            state.dataVersion = dataVersion
            state.tracked.removeAll { $0.dataVersion != dataVersion }
        }
    }
}

extension SQLExecutor {
    /// Changes when another connection, such as another process's, changes the database.
    var dataVersion: SQLiteValue? {
        get throws(SQLiteError) { try query("PRAGMA data_version").first?.first }
    }
}
