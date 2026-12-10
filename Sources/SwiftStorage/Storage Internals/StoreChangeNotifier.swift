//
//  StoreChangeNotifier.swift
//  ORM
//
//  Created by Dave DeLong on 12/10/26.
//

import Foundation
import SQLiteSyntax

/// Keeps track of what's changed in a store's database, whether it was the store, another store in this process, or another process,
/// and tells whatever's waiting for those changes.
///
/// It belongs to the store's connection, but other things wait on it from outside the store's actor, so it never uses the connection
/// on its own: the connection passes itself in, and is asked to look for other processes' changes through `checkOthers`.
internal final class StoreChangeNotifier: Sendable {

    private let log = ChangeLog()
    /// Nil if no other store can use the same database.
    private let notice: ChangeNotice?
    /// Owned here because which live queries can move to a newer snapshot depends on what's changed.
    let snapshots: LiveSnapshots

    /// - Parameter noticeName: The name of the notice that's posted when the database changes, which is the same for every store
    ///   that has it open; nil if no other store can.
    init(noticeName: String?, location: Store.Location, hooks: StatementHooks? = nil, registration: OpenFiles.Registration? = nil) {
        self.notice = noticeName.map(ChangeNotice.init)
        self.snapshots = LiveSnapshots(location: location, changes: log, hooks: hooks, registration: registration)
    }

    /// Calls `checkOthers` when another store or process might have changed the database, until `stop()`.
    ///
    /// It's separate from `init` so that `checkOthers` can refer to the store, which isn't initialized until it has the notifier.
    func start(checkOthers: @escaping @Sendable () async -> Void) {
        notice?.listen { Task { await checkOthers() } }
    }

    /// Stops calling `checkOthers` for good.
    func stop() {
        notice?.stop()
    }

    /// Stops for good, and closes the connections that snapshots are read with.
    func close() {
        stop()
        snapshots.close()
    }

    // MARK: - Changes

    /// Called with the store's connection after each of its commits that changed something.
    func didCommit(_ tables: Set<Name<Table>>, _ connection: Connection) {
        log.record(tables)
        snapshots.tablesChanged(tables, dataVersion: connection.sharedChanges?.dataVersion, connection)
        guard let notice else { return }
        notice.post()
        // another process's notice may have been combined with this one, and ignored as this process's own
        checkOthers(connection)
    }

    /// Records whatever other stores and processes have changed since the last time. Called with the store's connection.
    func checkOthers(_ connection: Connection) {
        guard let shared = connection.sharedChanges, let tables = try? shared.check(connection), tables.isEmpty == false else { return }
        log.record(tables)
        snapshots.tablesChanged(tables, dataVersion: shared.dataVersion, connection)
    }

    // MARK: - Waiting

    /// The number of commits that have changed something.
    var version: Int { log.version }

    /// Returns once there's been a commit after `version` that changed any of `tables`, or the task is cancelled.
    func waitForChange(to tables: Set<Name<Table>>, after version: Int) async {
        await log.waitForChange(to: tables, after: version)
    }

    /// The tables changed by commits after `version`.
    func tables(changedSince version: Int) -> Set<Name<Table>> {
        log.tables(changedSince: version)
    }

    /// How many tasks are waiting for a change.
    var waiterCount: Int { log.waiterCount }

    /// Whether other stores and processes are told about changes.
    var isShared: Bool { notice != nil }
}
