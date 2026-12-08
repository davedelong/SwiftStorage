//
//  LiveSnapshots.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import SQLiteSyntax

/// Takes the snapshots that a store's live queries load their values from.
internal final class LiveSnapshots {

    private struct Tracked {
        weak let source: LiveSource?
        let tables: Set<Name<Table>>
        let dataVersion: SQLiteValue?
    }

    private let location: Store.Location
    // unowned because it owns this
    private unowned let connection: Connection
    private var tracked = Array<Tracked>()

    private(set) var reader: SnapshotReader?

    init(location: Store.Location, connection: Connection) {
        self.location = location
        self.connection = connection
    }

    /// Other connections can't open an in-memory database.
    var areSupported: Bool {
        if case .file = location { return true }
        return false
    }

    /// Pins the version of the database that `executor` is reading, in a transaction.
    func pin(_ executor: any SQLExecutor) throws(SQLiteError) -> LiveSnapshot? {
        guard case .file(let url) = location else { return nil }
        // only another process can change this
        let dataVersion = try executor.query("PRAGMA data_version").first?.first
        let snapshot = try Snapshot(of: executor)
        let reader = if let existing = self.reader { existing } else { try SnapshotReader(url) }
        self.reader = reader
        return LiveSnapshot(pin: try reader.pin(snapshot), dataVersion: dataVersion)
    }

    /// `pin` needs something to have been written since the write-ahead log was last empty, such as when the file was opened.
    /// This writes something that makes no difference.
    func prepareToPin() throws(SQLiteError) {
        guard case .integer(let version)? = try connection.query("PRAGMA user_version").first?.first else { return }
        try connection.execute("PRAGMA user_version = \(version)")
    }

    /// Moves `source` to a newer snapshot after each commit, for as long as none changes any of `tables`.
    /// Otherwise the write-ahead log would keep growing.
    func track(_ source: LiveSource, tables: Set<Name<Table>>, from snapshot: LiveSnapshot) {
        tracked.append(Tracked(source: source, tables: tables, dataVersion: snapshot.dataVersion))
    }

    /// Called after each commit.
    func tablesChanged(_ tables: Set<Name<Table>>) {
        tracked.removeAll { $0.source == nil || $0.tables.isDisjoint(with: tables) == false }
        // failing is fine: they're all still at a version they can be loaded from
        guard tracked.isEmpty == false,
              let snapshot = try? connection.transaction(deferred: true, { try pin($0) }) else { return }

        // there's no telling what another process changed
        tracked.removeAll { $0.dataVersion != snapshot.dataVersion }
        for tracked in tracked { tracked.source?.move(to: snapshot.pin) }
    }
}

internal struct LiveSnapshot {
    let pin: PinnedSnapshot
    let dataVersion: SQLiteValue?
}
