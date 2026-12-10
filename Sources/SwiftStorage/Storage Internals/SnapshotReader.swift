//
//  SnapshotReader.swift
//  ORM
//
//  Created by Dave DeLong on 12/8/26.
//

import Foundation
import SQLite3
import SQLiteSyntax
import Synchronization

/// Reads a store's file as it was at some point in the past.
internal final class SnapshotReader: Sendable {

    private struct Holder {
        let connection: Connection
        /// The snapshots in use. They're numbered in the order they were pinned, which might not be the order they were taken.
        var pinned = Dictionary<Int, Snapshot>()
        var nextNumber = 0
        /// The number of the snapshot that `connection` has a read transaction open on.
        var held: Int?

        mutating func hold(_ snapshot: Snapshot, number: Int, insteadOf old: Snapshot? = nil) throws(SQLiteError) {
            // reopening the same version could lose it: nothing stops SQLite from starting the log over if it's already checkpointed
            if let old, old.isSameVersion(as: snapshot) {
                held = number
                return
            }
            if held == nil { try connection.execute(BeginStatement.transaction(deferred: true)) }
            do {
                // if there's already a transaction, this moves it without ever letting go of both
                try snapshot.open(on: connection)
            } catch {
                if held == nil { try? connection.execute(RollbackStatement.transaction) }
                throw error
            }
            held = number
        }
    }

    private let loader: Mutex<Connection>
    // separate, so that pinning doesn't wait for loading
    private let holder: Mutex<Holder>

    init(_ url: URL, protection: Store.FileProtection? = nil, hooks: StatementHooks? = nil,
         registration: OpenFiles.Registration? = nil) throws(SQLiteError) {
        // only the loader runs the store's statements; the other just holds snapshots open
        self.loader = Mutex(try Connection(location: .file(url, protection: protection), readOnly: true, hooks: hooks, registration: registration))
        self.holder = Mutex(Holder(connection: try Connection(location: .file(url, protection: protection), readOnly: true, registration: registration)))
        registration?.update { $0.snapshots = self }
    }

    /// Closes its connections. Snapshots that are still pinned can't be loaded any more.
    func close() {
        loader.withLock { $0.close() }
        holder.withLock { holder in
            holder.connection.close()
            holder.held = nil
        }
    }

    var isClosed: Bool { loader.withLock { $0.isClosed } && holder.withLock { $0.connection.isClosed } }

    /// The flags that its connections were opened with.
    var openFlags: Array<Int32> { [loader.withLock { $0.openFlags }, holder.withLock { $0.connection.openFlags }] }

    /// The snapshots in use.
    var pinCount: Int { holder.withLock { $0.pinned.count } }

    /// Keeps `snapshot` readable for as long as the result exists.
    ///
    /// The transaction it was taken in must still be open.
    func pin(_ snapshot: Snapshot) throws(SQLiteError) -> PinnedSnapshot {
        do {
            let number = try holder.withLock { holder in
                // holding the oldest one is enough: it stops SQLite from checkpointing anything newer
                if let held = holder.held.flatMap({ holder.pinned[$0] }) {
                    if snapshot.isOlder(than: held) { try holder.hold(snapshot, number: holder.nextNumber) }
                } else {
                    try holder.hold(snapshot, number: holder.nextNumber)
                }
                let number = holder.nextNumber
                holder.pinned[number] = snapshot
                holder.nextNumber += 1
                return number
            }
            return PinnedSnapshot(number: number, snapshot: snapshot, reader: self)
        } catch {
            throw error as? SQLiteError ?? SQLiteError(code: SQLITE_ERROR, message: "\(error)", handle: nil)
        }
    }

    fileprivate func unpin(_ number: Int) {
        holder.withLock { holder in
            let snapshot = holder.pinned.removeValue(forKey: number)
            guard holder.held == number else { return }

            if let oldest = holder.pinned.min(by: { $0.value.isOlder(than: $1.value) }) {
                // if this fails, then it's still holding an even older snapshot, which is just as safe
                do {
                    try holder.hold(oldest.value, number: oldest.key, insteadOf: snapshot)
                } catch {
                    holder.held = oldest.key
                }
            } else {
                try? holder.connection.execute(CommitStatement.transaction)
                holder.held = nil
            }
        }
    }

    fileprivate func load(_ type: TypeDescriptor, ids: Array<SQLiteValue>, schema: Schema, at snapshot: Snapshot) throws -> StoredRows {
        try loader.withLock { connection in
            try connection.transaction(deferred: true) { executor in
                try snapshot.open(on: executor)
                var fetcher = ValueFetcher(schema: schema, executor: executor)
                try fetcher.load(type, ids: ids)
                return fetcher.rows
            }
        }
    }
}

/// A version of the database.
// Unchecked because of the pointer, which never changes.
internal final class Snapshot: @unchecked Sendable {

    private let pointer: UnsafeMutablePointer<sqlite3_snapshot>

    /// The version that `executor` is reading, in a transaction.
    init(of executor: any SQLExecutor) throws(SQLiteError) {
        self.pointer = try executor.withHandle { handle in
            var snapshot: UnsafeMutablePointer<sqlite3_snapshot>?
            let rc = sqlite3_snapshot_get(handle, "main", &snapshot)
            guard rc == SQLITE_OK, let snapshot else { throw SQLiteError(code: rc, message: nil, handle: handle) }
            return snapshot
        }
    }

    deinit {
        sqlite3_snapshot_free(pointer)
    }

    /// Makes `executor`, which is in a transaction, read this version.
    fileprivate func open(on executor: any SQLExecutor) throws(SQLiteError) {
        try executor.withHandle { handle in
            let rc = sqlite3_snapshot_open(handle, "main", pointer)
            guard rc == SQLITE_OK else { throw SQLiteError(code: rc, message: nil, handle: handle) }
        }
    }

    func isOlder(than other: Snapshot) -> Bool { sqlite3_snapshot_cmp(pointer, other.pointer) < 0 }
    fileprivate func isSameVersion(as other: Snapshot) -> Bool { sqlite3_snapshot_cmp(pointer, other.pointer) == 0 }
}

/// A version of the database that can be read until this is deallocated.
internal final class PinnedSnapshot: Sendable {

    private let number: Int
    private let snapshot: Snapshot
    private let reader: SnapshotReader

    fileprivate init(number: Int, snapshot: Snapshot, reader: SnapshotReader) {
        self.number = number
        self.snapshot = snapshot
        self.reader = reader
    }

    deinit {
        reader.unpin(number)
    }

    /// The rows the values of `type` with these ids were saved as.
    func load(_ type: TypeDescriptor, ids: Array<SQLiteValue>, schema: Schema) throws -> StoredRows {
        try reader.load(type, ids: ids, schema: schema, at: snapshot)
    }
}
